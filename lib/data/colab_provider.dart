import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/attachment_model.dart';
import '../models/email_model.dart';
import 'repositories/casbox_repository.dart';
import 'repositories/group_repository.dart';
import 'repositories/mail_repository.dart';
import '../core/network/session_coordinator.dart';
import '../core/network/token_service.dart';
import '../core/network/api_client.dart';

// ── Collab Models ─────────────────────────────────────────────────────────

class ColabComment {
  final String sender;
  final String message;
  final DateTime timestamp;
  final List<AttachmentModel> attachments;

  ColabComment({
    required this.sender,
    required this.message,
    required this.timestamp,
    this.attachments = const [],
  });
}

class ColabBroadcast {
  final String sender;
  final String subject;
  final String body;
  final DateTime timestamp;
  final List<AttachmentModel> attachments;

  ColabBroadcast({
    required this.sender,
    required this.subject,
    required this.body,
    required this.timestamp,
    this.attachments = const [],
  });
}

class ColabGroup {
  final String id;
  final String name;
  final String desc;
  final String type;
  final List<String> members;
  final int activeCount;
  final bool unread;
  final int unreadCount;
  final String lastMessage;
  final String lastMessageTime;
  final String creatorEmail;
  final List<ColabBroadcast> broadcasts;
  final List<ColabComment> comments;
  final bool isArchived;
  final bool isStarred;

  ColabGroup({
    required this.id,
    required this.name,
    this.desc = '',
    this.type = 'GROUP',
    required this.members,
    this.activeCount = 0,
    this.unread = false,
    this.unreadCount = 0,
    this.lastMessage = '',
    this.lastMessageTime = '',
    this.creatorEmail = '',
    this.broadcasts = const [],
    this.comments = const [],
    this.isArchived = false,
    this.isStarred = false,
  });

  ColabGroup copyWith({
    String? id,
    String? name,
    String? desc,
    String? type,
    List<String>? members,
    int? activeCount,
    bool? unread,
    int? unreadCount,
    String? lastMessage,
    String? lastMessageTime,
    String? creatorEmail,
    List<ColabBroadcast>? broadcasts,
    List<ColabComment>? comments,
    bool? isArchived,
    bool? isStarred,
  }) {
    return ColabGroup(
      id: id ?? this.id,
      name: name ?? this.name,
      desc: desc ?? this.desc,
      type: type ?? this.type,
      members: members ?? this.members,
      activeCount: activeCount ?? this.activeCount,
      unread: unread ?? this.unread,
      unreadCount: unreadCount ?? this.unreadCount,
      lastMessage: lastMessage ?? this.lastMessage,
      lastMessageTime: lastMessageTime ?? this.lastMessageTime,
      creatorEmail: creatorEmail ?? this.creatorEmail,
      broadcasts: broadcasts ?? this.broadcasts,
      comments: comments ?? this.comments,
      isArchived: isArchived ?? this.isArchived,
      isStarred: isStarred ?? this.isStarred,
    );
  }
}

// ── Collab Invitation Model ───────────────────────────────────────────────

class ColabInvitation {
  final String id;
  final String groupName;
  final String invitedBy;
  final DateTime timestamp;

  ColabInvitation({
    required this.id,
    required this.groupName,
    required this.invitedBy,
    required this.timestamp,
  });
}

// ── Groups Provider ───────────────────────────────────────────────────────

/// Tracks group IDs whose broadcasts have been fetched at least once (top-level for easy UI access)
final Set<String> broadcastsLoadedIds = {};
/// Tracks group IDs whose messages have been fetched at least once (top-level for easy UI access)
final Set<String> messagesLoadedIds = {};

class ColabListNotifier extends StateNotifier<List<ColabGroup>>
    with SessionGuardMixin<List<ColabGroup>> {
  ColabListNotifier() : super([]) {
    loadGroups();
  }

  bool _loading = false;
  bool get isLoading => _loading;
  final Set<String> _fetchingMessages = {};
  final Set<String> _fetchingBroadcasts = {};
  final Map<String, List<ColabGroup>> _accountCaches = {};
  String _currentAccountId = '';

  void setGroupsForTesting(List<ColabGroup> groups) {
    state = groups;
  }

  void clear() {
    state = [];
    broadcastsLoadedIds.clear();
    messagesLoadedIds.clear();
    _fetchingMessages.clear();
    _fetchingBroadcasts.clear();
    _archivedGroupIds.clear();
    _unarchivedGroupIds.clear();
    _starredGroupIds.clear();
    _unstarredGroupIds.clear();
    _accountCaches.clear();
    _currentAccountId = '';
  }

  Future<void> switchAccountContext(String accountId) async {
    final cleanId = SessionCoordinator.normalizeKey(accountId);
    if (_currentAccountId.isNotEmpty && _currentAccountId != cleanId) {
      _accountCaches[_currentAccountId] = state;
    }
    _currentAccountId = cleanId;
    _loading = false;
    _archivedGroupIds.clear();
    _unarchivedGroupIds.clear();
    _starredGroupIds.clear();
    _unstarredGroupIds.clear();
    _fetchingMessages.clear();
    _fetchingBroadcasts.clear();
    if (_accountCaches.containsKey(cleanId)) {
      state = _accountCaches[cleanId]!;
    } else {
      state = [];
    }
    await loadGroups(cleanId);
  }

  final Set<String> _archivedGroupIds = {};
  final Set<String> _unarchivedGroupIds = {};
  final Set<String> _starredGroupIds = {};
  final Set<String> _unstarredGroupIds = {};

  /// Fetch all groups from GET /api/chat/user/{email}
  Future<void> loadGroups([String? userEmail]) async {
    if (!await TokenService.hasActiveSession()) return;
    final activeEmail = (await TokenService.getUserEmail() ?? '')
        .trim()
        .toLowerCase();
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? SessionCoordinator.normalizeKey(userEmail)
        : activeEmail;
    if (email.isEmpty) return;
    if (activeEmail.isNotEmpty && activeEmail != email) {
      print(
        '[COLLAB PROVIDER] Skipping mismatched loadGroups (requested=$email active=$activeEmail)',
      );
      return;
    }
    if (_loading && _currentAccountId == email) return;
    final session = captureSession(email);
    _currentAccountId = email;
    _loading = true;
    print('[COLLAB PROVIDER] [epoch=${session.epoch} account=$email] Loading groups from backend...');
    try {
      final results = await Future.wait<dynamic>([
        TokenService.getArchivedColabGroupIds(email),
        TokenService.getUnarchivedColabGroupIds(email),
        TokenService.getStarredColabGroupIds(email),
        TokenService.getUnstarredColabGroupIds(email),
        GroupRepository.fetchGroups(email, session.epoch),
      ]);
      if (!isSessionCurrent(session)) {
        print('[COLLAB PROVIDER] Discarding stale groups response [epoch=${session.epoch} account=$email]');
        return;
      }
      final persistentArchived = results[0] as Set<String>;
      final persistentUnarchived = results[1] as Set<String>;
      final persistentStarred = results[2] as Set<String>;
      final persistentUnstarred = results[3] as Set<String>;
      final fetchedGroups = results[4] as List<ColabGroup>;

      _archivedGroupIds.addAll(persistentArchived);
      _unarchivedGroupIds.addAll(persistentUnarchived);
      _starredGroupIds.addAll(persistentStarred);
      _unstarredGroupIds.addAll(persistentUnstarred);

      // Preserve existing comments & broadcasts for groups already in state to avoid message reset glitches
      final Map<String, ColabGroup> existingMap = {
        for (final g in state) g.id: g
      };

      final updatedGroups = <ColabGroup>[];
      final seenIds = <String>{};

      for (final newG in fetchedGroups) {
        seenIds.add(newG.id);
        final existing = existingMap[newG.id];
        
        bool isArchived = newG.isArchived;
        if (_unarchivedGroupIds.contains(newG.id)) {
          isArchived = false;
        } else if (_archivedGroupIds.contains(newG.id)) {
          isArchived = true;
        }

        bool isStarred = newG.isStarred;
        if (_unstarredGroupIds.contains(newG.id)) {
          isStarred = false;
        } else if (_starredGroupIds.contains(newG.id)) {
          isStarred = true;
        } else if (existing?.isStarred == true) {
          isStarred = true;
        }

        if (existing != null) {
          updatedGroups.add(newG.copyWith(
            comments: existing.comments.isNotEmpty ? existing.comments : newG.comments,
            broadcasts: existing.broadcasts.isNotEmpty ? existing.broadcasts : newG.broadcasts,
            members: newG.members.isNotEmpty ? newG.members : existing.members,
            isArchived: isArchived,
            isStarred: isStarred,
          ));
        } else {
          updatedGroups.add(newG.copyWith(isArchived: isArchived, isStarred: isStarred));
        }
      }

      // Preserve any groups currently in state that weren't returned by this fetch
      for (final g in state) {
        if (!seenIds.contains(g.id)) {
          bool isArchived = g.isArchived;
          if (_unarchivedGroupIds.contains(g.id)) {
            isArchived = false;
          } else if (_archivedGroupIds.contains(g.id)) {
            isArchived = true;
          }

          bool isStarred = g.isStarred;
          if (_unstarredGroupIds.contains(g.id)) {
            isStarred = false;
          } else if (_starredGroupIds.contains(g.id)) {
            isStarred = true;
          }

          updatedGroups.add(g.copyWith(isArchived: isArchived, isStarred: isStarred));
        }
      }

      state = updatedGroups;
      print('[COLLAB PROVIDER] Groups loaded. Count: ${updatedGroups.length}');

      // Prefetch messages & broadcasts for top groups in background so opening a chat is instant
      final toPrefetch = updatedGroups
          .where((g) => !g.isArchived && !messagesLoadedIds.contains(g.id))
          .take(6)
          .toList();
      if (toPrefetch.isNotEmpty) {
        unawaited(
          Future.wait(
            toPrefetch.expand((g) => [
              fetchMessagesForGroup(g.id),
              fetchBroadcastsForGroup(g.id),
            ]),
          ),
        );
      }
    } catch (e) {
      print('[COLLAB ERROR] Failed to load groups: $e');
    } finally {
      _loading = false;
    }
  }

  /// Toggle archive status for a Colab group
  Future<void> toggleArchiveGroup(String groupId) async {
    final strId = groupId.toString();
    final currentGroup = state.firstWhere(
      (g) => g.id == strId,
      orElse: () => ColabGroup(id: strId, name: '', members: const []),
    );
    final willArchive = !currentGroup.isArchived;
    if (willArchive) {
      _archivedGroupIds.add(strId);
      _unarchivedGroupIds.remove(strId);
    } else {
      _archivedGroupIds.remove(strId);
      _unarchivedGroupIds.add(strId);
    }
    state = state.map((g) {
      if (g.id == strId) {
        return g.copyWith(isArchived: willArchive);
      }
      return g;
    }).toList();
    final userEmail = await TokenService.getUserEmail() ?? '';
    await TokenService.saveArchivedColabGroupIds(_archivedGroupIds, userEmail);
    await TokenService.saveUnarchivedColabGroupIds(_unarchivedGroupIds, userEmail);
    print('[COLAB ARCHIVE] Toggled archive for group $strId, willArchive=$willArchive. Total archived groups: ${_archivedGroupIds.length}');
  }

  /// Toggle star status for a Colab group
  Future<void> toggleStarGroup(String groupId) async {
    final strId = groupId.toString();
    final currentGroup = state.firstWhere(
      (g) => g.id == strId,
      orElse: () => ColabGroup(id: strId, name: '', members: const []),
    );
    final willStar = !currentGroup.isStarred;
    if (willStar) {
      _starredGroupIds.add(strId);
      _unstarredGroupIds.remove(strId);
    } else {
      _starredGroupIds.remove(strId);
      _unstarredGroupIds.add(strId);
    }
    state = state.map((g) {
      if (g.id == strId) {
        return g.copyWith(isStarred: willStar);
      }
      return g;
    }).toList();
    final userEmail = await TokenService.getUserEmail() ?? '';
    await TokenService.saveStarredColabGroupIds(_starredGroupIds, userEmail);
    await TokenService.saveUnstarredColabGroupIds(_unstarredGroupIds, userEmail);
    print('[COLAB STAR] Toggled star for group $strId, willStar=$willStar. Total starred groups: ${_starredGroupIds.length}');

    // End-to-end API sync per COMPLETE_API_DOCUMENTATION.md Section 3.5 & casbox section
    try {
      await MailRepository.toggleStar(strId, 'inbox', willStar);
    } catch (_) {}
    try {
      await ApiClient.patch('/api/casbox/$strId/star', body: {'starred': willStar});
    } catch (_) {}
  }

  /// Create a group via POST /api/chat/group
  Future<ColabGroup> addGroup({
    required String name,
    String desc = '',
    List<String> members = const [],
  }) async {
    final cleanMembers = members.map((m) => m.trim()).where((m) => m.isNotEmpty).toList();
    print('[COLLAB PROVIDER] Creating group: name="$name", members=$cleanMembers');
    final createdGroup = await GroupRepository.createGroup(name, cleanMembers);
    print('[COLLAB PROVIDER] Group created with server id=${createdGroup.id}');

    state = [...state, createdGroup];
    return createdGroup;
  }

  /// Fetch members for a group via GET /api/chat/{id}/members
  Future<void> fetchMembersForGroup(String groupId) async {
    print('[COLLAB PROVIDER] Fetching members for group $groupId');
    try {
      final memberEmails = await GroupRepository.fetchGroupMembers(groupId);
      state = state.map((g) {
        if (g.id == groupId) {
          return g.copyWith(members: memberEmails, activeCount: memberEmails.length);
        }
        return g;
      }).toList();
      print('[COLLAB PROVIDER] Members updated for group $groupId: ${memberEmails.length}');
    } catch (e) {
      print('[COLLAB ERROR] Error fetching members for $groupId: $e');
    }
  }

  /// Add members via POST /api/chat/{id}/members
  Future<void> addMembers(String groupId, List<String> newMembers) async {
    final clean = newMembers.map((m) => m.trim()).where((m) => m.isNotEmpty).toList();
    if (clean.isEmpty) return;

    print('[COLLAB PROVIDER] Adding members to group $groupId: $clean');
    await GroupRepository.addMembers(groupId, clean);
    await fetchMembersForGroup(groupId);
  }

  /// Fetch broadcasts for a group via GET /api/chat/{id}/broadcasts
  Future<void> fetchBroadcastsForGroup(String groupId) async {
    if (_fetchingBroadcasts.contains(groupId)) return;
    _fetchingBroadcasts.add(groupId);
    print('[COLLAB PROVIDER] Fetching broadcasts for group $groupId');
    try {
      final broadcasts = await GroupRepository.fetchBroadcasts(groupId);
      state = state.map((g) {
        if (g.id == groupId) {
          if (g.broadcasts.length == broadcasts.length &&
              g.broadcasts.isNotEmpty &&
              g.broadcasts.last.subject == broadcasts.last.subject) {
            return g;
          }
          return g.copyWith(broadcasts: broadcasts);
        }
        return g;
      }).toList();
      broadcastsLoadedIds.add(groupId);
      print('[COLLAB PROVIDER] Loaded ${broadcasts.length} broadcasts for group $groupId');
    } catch (e) {
      broadcastsLoadedIds.add(groupId); // Mark as loaded even on error to stop spinner
      print('[COLLAB ERROR] Error fetching broadcasts for $groupId: $e');
    } finally {
      _fetchingBroadcasts.remove(groupId);
    }
  }

  /// Send broadcast via POST /api/chat/{id}/broadcast
  Future<void> addBroadcast(
    String groupId, {
    required String sender,
    required String subject,
    required String body,
    List<AttachmentModel> attachments = const [],
  }) async {
    print('[COLLAB PROVIDER] Sending broadcast to group $groupId | subject="$subject"');
    await GroupRepository.sendBroadcast(groupId, subject, body);
    print('[COLLAB PROVIDER] Broadcast sent successfully.');
    await fetchBroadcastsForGroup(groupId);
  }

  /// Leave group via POST /api/chat/{chatId}/leave
  /// On success, removes group from state. Throws on failure.
  Future<void> leaveGroup(String groupId) async {
    print('[COLLAB PROVIDER] Leaving group $groupId');
    // Call backend — throws on failure
    await GroupRepository.leaveGroup(groupId);
    state = state.where((group) => group.id != groupId).toList();
    print('[COLLAB PROVIDER] Left group $groupId');
  }

  /// Delete group via DELETE /api/chat/{chatId}
  /// On success, removes group from state. Throws on failure.
  Future<void> deleteGroup(String groupId) async {
    print('[COLLAB PROVIDER] Deleting group $groupId');
    // Call backend — throws on failure
    await GroupRepository.deleteGroup(groupId);
    state = state.where((group) => group.id != groupId).toList();
    print('[COLLAB PROVIDER] Deleted group $groupId');
  }

  /// Rename group via PATCH /api/chat/{chatId}/name
  /// On success, updates group name in state. Throws on failure.
  Future<void> renameGroup(String groupId, String newName) async {
    print('[COLLAB PROVIDER] Renaming group $groupId to "$newName"');
    // Call backend — throws on failure
    await GroupRepository.renameGroup(groupId, newName);
    state = state.map((group) {
      if (group.id == groupId) {
        return group.copyWith(name: newName);
      }
      return group;
    }).toList();
    print('[COLLAB PROVIDER] Renamed group $groupId');
  }

  /// Fetch chat messages/comments for a group via GET /api/chat/{id}/messages
  Future<void> fetchMessagesForGroup(String groupId) async {
    if (_fetchingMessages.contains(groupId)) return;
    _fetchingMessages.add(groupId);
    print('[COLLAB PROVIDER] Fetching messages for group $groupId');
    try {
      final rawList = await GroupRepository.fetchMessageHistory(groupId);
      final comments = rawList.map((raw) {
        final sender = raw['sender']?.toString() ?? raw['from']?.toString() ?? 'Unknown';
        final message = raw['content']?.toString() ?? raw['message']?.toString() ?? '';
        final timestamp = GroupRepository.parseServerTimestamp(
          raw['timestamp'] ?? raw['createdAt'],
        );
        final rawAtt = raw['attachmentsJson'] ?? raw['attachments'];
        final attachments = GroupRepository.parseAttachments(rawAtt);
        return ColabComment(
          sender: sender,
          message: message,
          timestamp: timestamp,
          attachments: attachments,
        );
      }).toList();

      state = state.map((g) {
        if (g.id == groupId) {
          // If length and last message match, don't re-emit state unnecessarily to avoid glitching
          if (g.comments.length == comments.length &&
              g.comments.isNotEmpty &&
              g.comments.last.message == comments.last.message &&
              g.comments.last.sender == comments.last.sender &&
              g.comments.last.attachments.length == comments.last.attachments.length) {
            return g;
          }
          return g.copyWith(comments: comments);
        }
        return g;
      }).toList();
      messagesLoadedIds.add(groupId);
      print('[COLLAB PROVIDER] Loaded ${comments.length} messages for group $groupId');
    } catch (e) {
      messagesLoadedIds.add(groupId); // Mark as loaded even on error to stop spinner
      print('[COLLAB ERROR] Error fetching messages for $groupId: $e');
    } finally {
      _fetchingMessages.remove(groupId);
    }
  }

  /// Send chat message to group via POST /api/chat/message
  Future<void> sendChatMessage(
    String groupId,
    String senderEmail,
    String text, {
    List<AttachmentModel> attachments = const [],
  }) async {
    print('[COLLAB PROVIDER] Sending chat message to group $groupId | sender=$senderEmail | attachments=${attachments.length}');
    try {
      final jsonStr = jsonEncode(attachments.map((a) => a.toJson()).toList());
      await GroupRepository.sendChatMessage(
        chatId: groupId,
        sender: senderEmail,
        message: text,
        attachmentsJson: jsonStr,
      );
      // Refresh message history from server after sending
      await fetchMessagesForGroup(groupId);
    } catch (e) {
      print('[COLLAB ERROR] Failed to send message to $groupId: $e');
      addComment(groupId, senderEmail, text);
      rethrow;
    }
  }

  /// Local-only: mark group as read (no backend call needed)
  void markAsRead(String groupId) {
    state = state.map((group) {
      if (group.id == groupId) {
        return group.copyWith(unread: false);
      }
      return group;
    }).toList();
  }

  /// Local-only: add comment (no backend endpoint for comments)
  void addComment(String groupId, String sender, String message) {
    state = state.map((group) {
      if (group.id == groupId) {
        return group.copyWith(
          comments: [
            ...group.comments,
            ColabComment(
              sender: sender,
              message: message,
              timestamp: DateTime.now(),
            ),
          ],
        );
      }
      return group;
    }).toList();
  }
}

// ── Invitations Provider ──────────────────────────────────────────────────

class ColabInvitationsNotifier extends StateNotifier<List<ColabInvitation>>
    with SessionGuardMixin<List<ColabInvitation>> {
  ColabInvitationsNotifier() : super([]) {
    loadInvitations();
  }

  bool _loading = false;
  bool get isLoading => _loading;
  String? _loadedForEmail;
  final Map<String, List<ColabInvitation>> _accountCaches = {};
  String _currentAccountId = '';

  void clear() {
    state = [];
    _accountCaches.clear();
    _loadedForEmail = null;
    _currentAccountId = '';
  }

  Future<void> switchAccountContext(String accountId) async {
    final cleanId = SessionCoordinator.normalizeKey(accountId);
    if (_currentAccountId.isNotEmpty && _currentAccountId != cleanId) {
      _accountCaches[_currentAccountId] = state;
    }
    _currentAccountId = cleanId;
    _loadedForEmail = null;
    _loading = false;
    if (_accountCaches.containsKey(cleanId)) {
      state = _accountCaches[cleanId]!;
    } else {
      state = [];
    }
    await loadInvitations(force: true);
  }

  /// Fetch invitations from GET /api/chat/invitations.
  /// Coalesces duplicate triggers (constructor / login / splash / colab tab)
  /// and skips re-fetching the same account unless [force] is set.
  Future<void> loadInvitations({bool force = false}) async {
    if (_loading) return;
    _loading = true; // synchronous guard, set before any await
    SessionSnapshot? session;
    try {
      if (!await TokenService.hasActiveSession()) return;
      final email = (await TokenService.getUserEmail() ?? '')
          .trim()
          .toLowerCase();
      if (email.isEmpty) return;
      if (!force && _loadedForEmail == email) return;

      session = captureSession(email);
      print('[COLLAB PROVIDER] [epoch=${session.epoch} account=$email] Loading invitations...');
      final invitations = await GroupRepository.fetchInvitations(
        accountEmail: email,
        switchEpoch: session.epoch,
      );
      if (!isSessionCurrent(session)) return;
      final changed =
          state.length != invitations.length ||
          List.generate(
            invitations.length,
            (i) => state[i].id != invitations[i].id,
          ).any((diff) => diff);
      if (changed) {
        state = invitations;
      }
      _loadedForEmail = email;
      _accountCaches[email] = state;
      print('[COLLAB PROVIDER] Invitations loaded. Count: ${invitations.length}');
    } catch (e) {
      print('[COLLAB ERROR] Failed to load invitations: $e');
    } finally {
      if (session == null || isSessionCurrent(session)) {
        _loading = false;
      }
    }
  }

  /// Accept invitation via POST /api/chat/invitations/{id}/accept
  /// On success, removes it immediately and force-refreshes invitations.
  Future<void> acceptInvitation(String invitationId) async {
    print('[COLLAB PROVIDER] Accepting invitation $invitationId');
    // Call backend — throws on failure
    await GroupRepository.acceptInvitation(invitationId);
    print('[COLLAB PROVIDER] Invitation $invitationId accepted.');
    state = state.where((inv) => inv.id != invitationId).toList();
    // Force-refresh invitations from server
    await loadInvitations(force: true);
  }

  /// Reject invitation via POST /api/chat/invitations/{id}/reject
  /// On success, removes it immediately and force-refreshes invitations.
  Future<void> rejectInvitation(String invitationId) async {
    print('[COLLAB PROVIDER] Rejecting invitation $invitationId');
    // Call backend — throws on failure
    await GroupRepository.rejectInvitation(invitationId);
    print('[COLLAB PROVIDER] Invitation $invitationId rejected.');
    state = state.where((inv) => inv.id != invitationId).toList();
    // Force-refresh invitations from server
    await loadInvitations(force: true);
  }
}

// ── Provider Declarations ─────────────────────────────────────────────────

final colabListProvider =
    StateNotifierProvider<ColabListNotifier, List<ColabGroup>>((ref) {
      return ColabListNotifier();
    });

final selectedColabIdProvider = StateProvider<String?>((ref) => null);
final selectedCasboxThreadProvider = StateProvider<String?>((ref) => null);

final colabInvitationsProvider =
    StateNotifierProvider<ColabInvitationsNotifier, List<ColabInvitation>>((ref) {
      return ColabInvitationsNotifier();
    });


// ── Casbox Message Models & Notifiers (UNTOUCHED) ──────────────────────────

class CasboxMessage {
  final String id;
  final String sender;
  final String to;
  final String subject;
  final String body;
  final DateTime timestamp;
  final bool isStarred;
  final bool isRead;
  final String status;
  final List<AttachmentModel> attachments;
  final bool isArchived;
  final bool isEdited;
  final String? contactDisplayName;
  final String? contactUsername;

  CasboxMessage({
    required this.id,
    required this.sender,
    required this.to,
    required this.subject,
    required this.body,
    required this.timestamp,
    this.isStarred = false,
    this.isRead = false,
    this.status = 'PENDING',
    this.attachments = const [],
    this.isArchived = false,
    this.isEdited = false,
    this.contactDisplayName,
    this.contactUsername,
  });

  bool get isPendingRequest =>
      const {'PENDING', 'REQUEST'}.contains(status.trim().toUpperCase());

  bool isSentBy(String email) {
    final from = sender.trim().toLowerCase();
    final account = email.trim().toLowerCase();
    return from == 'me' ||
        id.startsWith('local_') ||
        (account.isNotEmpty &&
            (from == account ||
                (!from.contains('@') && from == account.split('@').first)));
  }

  CasboxMessage copyWith({
    String? id,
    String? sender,
    String? to,
    String? subject,
    String? body,
    DateTime? timestamp,
    bool? isStarred,
    bool? isRead,
    String? status,
    List<AttachmentModel>? attachments,
    bool? isArchived,
    bool? isEdited,
    String? contactDisplayName,
    String? contactUsername,
  }) {
    return CasboxMessage(
      id: id ?? this.id,
      sender: sender ?? this.sender,
      to: to ?? this.to,
      subject: subject ?? this.subject,
      body: body ?? this.body,
      timestamp: timestamp ?? this.timestamp,
      isStarred: isStarred ?? this.isStarred,
      isRead: isRead ?? this.isRead,
      status: status ?? this.status,
      attachments: attachments ?? this.attachments,
      isArchived: isArchived ?? this.isArchived,
      isEdited: isEdited ?? this.isEdited,
      contactDisplayName: contactDisplayName ?? this.contactDisplayName,
      contactUsername: contactUsername ?? this.contactUsername,
    );
  }

  static String? _parseEmailString(dynamic val) {
    if (val == null) return null;
    if (val is Map) {
      return val['email']?.toString() ?? val['username']?.toString() ?? val['name']?.toString() ?? val.toString();
    }
    if (val is List && val.isNotEmpty) {
      return _parseEmailString(val.first);
    }
    return val.toString();
  }

  static DateTime _parseTimestamp(dynamic rawDate) {
    if (rawDate == null) return DateTime.now();

    if (rawDate is num) {
      final int val = rawDate.toInt();
      if (val > 100000000000) {
        return DateTime.fromMillisecondsSinceEpoch(val, isUtc: true).toLocal();
      } else if (val > 100000000) {
        return DateTime.fromMillisecondsSinceEpoch(val * 1000, isUtc: true).toLocal();
      }
    }

    String str = rawDate.toString().trim();
    if (str.isEmpty) return DateTime.now();

    final numVal = num.tryParse(str);
    if (numVal != null) {
      final int val = numVal.toInt();
      if (val > 100000000000) {
        return DateTime.fromMillisecondsSinceEpoch(val, isUtc: true).toLocal();
      } else if (val > 100000000) {
        return DateTime.fromMillisecondsSinceEpoch(val * 1000, isUtc: true).toLocal();
      }
    }

    if (str.contains(' ') && !str.contains('T')) {
      str = str.replaceAll(' ', 'T');
    }

    if (!str.endsWith('Z') && !str.contains('+') && !RegExp(r'-\d{2}:?\d{2}$').hasMatch(str)) {
      str = '${str}Z';
    }

    final parsed = DateTime.tryParse(str);
    if (parsed != null) {
      return parsed.toLocal();
    }

    final fallback = DateTime.tryParse(rawDate.toString().trim());
    if (fallback != null) {
      return fallback.toLocal();
    }

    return DateTime.now();
  }

  factory CasboxMessage.fromJson(Map<String, dynamic> json, [String? currentUserEmail]) {
    final rawDate = json['timestamp'] ??
        json['createdAt'] ??
        json['createdDate'] ??
        json['date'] ??
        json['sentAt'] ??
        json['sentDate'] ??
        json['time'] ??
        json['updatedAt'];
    final date = _parseTimestamp(rawDate);

    List<AttachmentModel> attachments = [];
    if (json['attachmentsJson'] != null) {
      final rawAttachJson = json['attachmentsJson'].toString().trim();
      if (rawAttachJson.isNotEmpty && rawAttachJson != 'null') {
        try {
          final decoded = jsonDecode(rawAttachJson);
          if (decoded is List) {
            attachments = decoded
                .whereType<Map>()
                .map((a) =>
                    AttachmentModel.fromJson(Map<String, dynamic>.from(a)))
                .toList();
          }
        } catch (_) {}
      }
    }
    if (attachments.isEmpty) {
      final raw = json['attachments'];
      final rawAttachments = raw is List ? raw : const [];
      attachments = rawAttachments
          .whereType<Map>()
          .map((a) =>
              AttachmentModel.fromJson(Map<String, dynamic>.from(a)))
          .toList();
    }

    bool toBool(dynamic v) {
      if (v == null) return false;
      if (v is bool) return v;
      if (v is num) return v != 0;
      final s = v.toString().trim().toLowerCase();
      return s == 'true' || s == '1';
    }

    final rawStatus = (json['status']?.toString() ?? 'SENT').trim().toUpperCase();
    final isReadMsg = toBool(json['isRead']) ||
        rawStatus == 'SEEN' ||
        rawStatus == 'READ' ||
        rawStatus == 'ACCEPTED';

    final sEmail = _parseEmailString(json['senderEmail'] ?? json['sender'] ?? json['contactEmail'] ?? json['from'] ?? json['userEmail'])?.toLowerCase().trim() ?? '';
    final rEmail = _parseEmailString(json['receiverEmail'] ?? json['to'] ?? json['recipient'] ?? json['contactEmail'])?.toLowerCase().trim() ?? '';
    final curEmail = (currentUserEmail ?? json['currentUserEmail'] ?? json['currentEmail'])?.toString().toLowerCase().trim() ?? '';

    final sHandle = sEmail.contains('@') ? sEmail.split('@').first : sEmail;
    final rHandle = rEmail.contains('@') ? rEmail.split('@').first : rEmail;
    final curHandle = curEmail.contains('@') ? curEmail.split('@').first : curEmail;

    final isSender =
        curEmail.isNotEmpty &&
        (curEmail == sEmail || (!sEmail.contains('@') && curHandle == sHandle));
    final isReceiver =
        curEmail.isNotEmpty &&
        (curEmail == rEmail || (!rEmail.contains('@') && curHandle == rHandle));

    final senderArchivedVal = json['senderArchived'] ?? json['sender_archived'];
    final receiverArchivedVal = json['receiverArchived'] ?? json['receiver_archived'];
    final hasSenderArchived = senderArchivedVal != null;
    final hasReceiverArchived = receiverArchivedVal != null;

    final bool isArchivedMsg;
    if (isSender && hasSenderArchived) {
      isArchivedMsg = toBool(senderArchivedVal);
    } else if (isReceiver && hasReceiverArchived) {
      isArchivedMsg = toBool(receiverArchivedVal);
    } else if (curEmail.isNotEmpty && (hasSenderArchived || hasReceiverArchived)) {
      if (json.containsKey('isArchived') && json['isArchived'] != null) {
        isArchivedMsg = toBool(json['isArchived']);
      } else if (json.containsKey('is_archived') && json['is_archived'] != null) {
        isArchivedMsg = toBool(json['is_archived']);
      } else {
        isArchivedMsg = toBool(senderArchivedVal) || toBool(receiverArchivedVal);
      }
    } else if (hasSenderArchived && hasReceiverArchived) {
      if (toBool(senderArchivedVal) && toBool(receiverArchivedVal)) {
        isArchivedMsg = true;
      } else if (json.containsKey('isArchived') && json['isArchived'] != null) {
        isArchivedMsg = toBool(json['isArchived']);
      } else if (json.containsKey('is_archived') && json['is_archived'] != null) {
        isArchivedMsg = toBool(json['is_archived']);
      } else {
        isArchivedMsg = toBool(senderArchivedVal) || toBool(receiverArchivedVal);
      }
    } else if (json.containsKey('isArchived') && json['isArchived'] != null) {
      isArchivedMsg = toBool(json['isArchived']);
    } else if (json.containsKey('is_archived') && json['is_archived'] != null) {
      isArchivedMsg = toBool(json['is_archived']);
    } else if (json.containsKey('archived') && json['archived'] != null) {
      isArchivedMsg = toBool(json['archived']);
    } else {
      isArchivedMsg = false;
    }

    return CasboxMessage(
      id:
          json['id']?.toString() ??
          json['threadId']?.toString() ??
          json['_id']?.toString() ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      sender:
          _parseEmailString(json['senderEmail'] ?? json['sender'] ?? json['contactEmail'] ?? json['from'] ?? json['userEmail']) ??
          'Support',
      to: _parseEmailString(json['receiverEmail'] ?? json['to'] ?? json['recipient'] ?? json['contactEmail']) ?? '',
      subject: json['subject']?.toString() ?? '(No Subject)',
      body:
          json['body']?.toString() ??
          json['message']?.toString() ??
          json['content']?.toString() ??
          json['text']?.toString() ??
          '',
      timestamp: date,
      isStarred: toBool(json['isStarred'] ?? json['starred'] ?? json['is_starred']),
      isRead: isReadMsg,
      status: rawStatus,
      attachments: attachments,
      isArchived: isArchivedMsg,
      isEdited: toBool(json['isEdited']) || toBool(json['edited']),
      contactDisplayName: json['contactDisplayName']?.toString() ??
          json['customName']?.toString() ??
          json['senderDisplayName']?.toString() ??
          json['receiverDisplayName']?.toString(),
      contactUsername: json['contactUsername']?.toString() ??
          json['senderUsername']?.toString() ??
          json['receiverUsername']?.toString(),
    );
  }

  factory CasboxMessage.fromEmailModel(EmailModel e) {
    return CasboxMessage(
      id: e.id,
      sender: e.senderEmail.isNotEmpty ? e.senderEmail : e.senderName,
      to: e.recipient,
      subject: e.subject.isEmpty ? '(No Subject)' : e.subject,
      body: e.body,
      timestamp: e.date,
      isStarred: e.isStarred,
      isRead: e.isRead,
      status: e.isSent ? 'SENT' : 'PENDING',
      attachments: e.attachments,
    );
  }
}

class CasboxMessagesNotifier extends StateNotifier<List<CasboxMessage>> {
  CasboxMessagesNotifier() : super(const []) {
    // Show the last known Casbox messages immediately on cold start while the
    // normal network refresh (triggered by splash / login / Casbox screen) runs.
    // No eager network request here: it used to fire before the active account
    // context was ready and duplicated the startup /api/casbox call.
    unawaited(hydrateFromCache());
  }

  bool isLoading = false;
  bool hasSyncedOnce = false;
  bool lastFetchFailed = false;
  final Set<String> _readIds = {};
  final Set<String> _explicitlyArchivedIds = {};
  final Set<String> _explicitlyUnarchivedIds = {};
  final Map<String, List<CasboxMessage>> _accountCaches = {};
  String _currentAccountId = 'default';

  void setMessagesForTesting(List<CasboxMessage> msgs) {
    state = msgs;
  }

  int _accountRevision = 0;
  Future<void>? _inFlightFetch;
  Future<void>? _messagesReady;
  Future<void>? _cacheHydration;
  DateTime? _lastDeliveredMarkAt;
  static const Duration _deliveredMarkInterval = Duration(minutes: 1);
  Set<String> _serverApprovedSenders = {};

  void _resetAccountState() {
    _accountRevision++;
    _inFlightFetch = null;
    _messagesReady = null;
    _cacheHydration = null;
    _lastDeliveredMarkAt = null;
    _serverApprovedSenders = {};
    isLoading = false;
    hasSyncedOnce = false;
    lastFetchFailed = false;
    _readIds.clear();
    _explicitlyArchivedIds.clear();
    _explicitlyUnarchivedIds.clear();
  }

  void clear() {
    _resetAccountState();
    state = const [];
    _accountCaches.clear();
  }

  Future<void> switchAccountContext(String accountId) async {
    _accountCaches[_currentAccountId] = state;
    _currentAccountId = accountId;
    _resetAccountState();
    state = _accountCaches[accountId] ?? const [];
    unawaited(hydrateFromCache());
    await fetchMessages();
  }

  /// Populates Casbox state from the versioned on-disk cache (no network call).
  /// Safe to call multiple times; never throws and never overwrites live data.
  Future<void> hydrateFromCache() {
    final existing = _cacheHydration;
    if (existing != null) return existing;
    final future = _hydrateFromCacheImpl(_accountRevision);
    _cacheHydration = future;
    return future;
  }

  Future<void> _hydrateFromCacheImpl(int revision) async {
    try {
      if (!await TokenService.hasActiveSession()) return;
      final userEmail = await TokenService.getUserEmail() ?? '';
      if (!mounted || revision != _accountRevision || state.isNotEmpty) return;
      final cached = await CasboxRepository.readCachedCasbox(userEmail);
      if (!mounted ||
          revision != _accountRevision ||
          state.isNotEmpty ||
          cached.isEmpty) {
        return;
      }
      final (
        read,
        archivedIds,
        unarchivedIds,
        starredIds,
        unstarredIds,
        classified,
      ) = await (
        TokenService.getReadCasboxIds(),
        TokenService.getArchivedCasboxIds(userEmail),
        TokenService.getUnarchivedCasboxIds(userEmail),
        TokenService.getStarredCasboxIds(userEmail),
        TokenService.getUnstarredCasboxIds(userEmail),
        _classifyRequests(cached, userEmail),
      ).wait;
      if (!mounted || revision != _accountRevision || state.isNotEmpty) return;
      final readIds = read.toSet();
      state = classified.map((message) {
        final id = message.id;
        final isRead =
            message.isRead || readIds.contains(id) || _readIds.contains(id);
        final isArchived =
            !_explicitlyUnarchivedIds.contains(id) &&
            !unarchivedIds.contains(id) &&
            (message.isArchived ||
                _explicitlyArchivedIds.contains(id) ||
                archivedIds.contains(id));
        final isStarred =
            !unstarredIds.contains(id) &&
            (message.isStarred || starredIds.contains(id));
        return message.copyWith(
          isRead: isRead,
          isArchived: isArchived,
          isStarred: isStarred,
        );
      }).toList()..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    } catch (_) {
      // Disk cache is a pure startup optimization — ignore all failures.
    }
  }

  Future<void> fetchMessages([List<EmailModel>? mailboxEmails]) {
    if (_inFlightFetch != null) return _inFlightFetch!;
    unawaited(hydrateFromCache());
    final revision = _accountRevision;
    final ready = Completer<void>();
    _messagesReady = ready.future;
    final future = _fetchMessagesImpl(mailboxEmails, revision, ready)
        .whenComplete(() {
          if (_accountRevision != revision) return;
          _inFlightFetch = null;
          _messagesReady = null;
        });
    _inFlightFetch = future;
    return future;
  }

  /// Waits for the message list. Contact metadata can finish in the background.
  Future<void> loadMessagesForDisplay([List<EmailModel>? mailboxEmails]) {
    final refresh = fetchMessages(mailboxEmails);
    return _messagesReady ?? refresh;
  }

  Future<List<CasboxMessage>> _classifyRequests(
    Iterable<CasboxMessage> messages,
    String userEmail,
  ) async {
    final (accepted, rejectedSenders, acceptedIds, rejected) = await (
      TokenService.getAcceptedCasboxSenders(),
      TokenService.getRejectedCasboxSenders(),
      TokenService.getAcceptedCasboxIds(),
      TokenService.getRejectedCasboxIds(),
    ).wait;
    final approvedSenders = <String>{..._serverApprovedSenders, ...accepted};
    final approvedIds = acceptedIds.toSet();
    final rejectedIds = rejected.toSet();
    String senderOf(CasboxMessage message) =>
        message.sender.trim().toLowerCase();
    String handleOf(String emailOrHandle) {
      final clean = emailOrHandle.trim().toLowerCase();
      final at = clean.indexOf('@');
      return at > 0 ? clean.substring(0, at) : clean;
    }
    final approvedHandles = approvedSenders.map(handleOf).toSet();
    for (final message in messages) {
      if (!message.isSentBy(userEmail)) {
        if (const {
              'ACCEPTED',
              'RESOLVED',
            }.contains(message.status.toUpperCase()) ||
            approvedIds.contains(message.id)) {
          final s = senderOf(message);
          approvedSenders.add(s);
          approvedHandles.add(handleOf(s));
        }
      } else {
        // Any peer the current user has already messaged/replied to is an
        // established conversation, not an unaccepted request.
        final peer = message.to.trim().toLowerCase();
        if (peer.isNotEmpty) {
          approvedSenders.add(peer);
          approvedHandles.add(handleOf(peer));
        }
      }
    }
    return messages
        .where(
          (message) =>
              !rejectedIds.contains(message.id) &&
              message.status.toUpperCase() != 'REJECTED' &&
              (message.isSentBy(userEmail) ||
                  !rejectedSenders.contains(senderOf(message))),
        )
        .map((message) {
          if (message.isSentBy(userEmail)) return message;
          final s = senderOf(message);
          final approved =
              approvedSenders.contains(s) ||
              approvedHandles.contains(handleOf(s));
          if (!approved) return message.copyWith(status: 'PENDING');
          return message.isPendingRequest
              ? message.copyWith(status: 'ACCEPTED')
              : message;
        })
        .toList();
  }

  Future<void> _fetchMessagesImpl(
    List<EmailModel>? mailboxEmails,
    int revision,
    Completer<void> ready,
  ) async {
    isLoading = true;
    try {
      // Cold-start guard: never hit protected Casbox endpoints before login.
      if (!await TokenService.hasActiveSession()) return;
      final userEmail = await TokenService.getUserEmail() ?? '';
      if (!mounted || revision != _accountRevision) return;
      final session = SessionCoordinator.instance.captureSession(userEmail);
      final fetchedFuture = CasboxRepository.fetchCasbox(
        userEmail,
        session.epoch,
      );
      final approvalsFuture = CasboxRepository.fetchAuthorizedContacts(
        userEmail,
        session.epoch,
      );
      final connectionsFuture = CasboxRepository.getAcceptedConnections(
        accountEmail: userEmail,
        switchEpoch: session.epoch,
      ).catchError((_) => const <Map<String, dynamic>>[]);
      // POST /api/casbox/delivered only needs to run once per minute, not on
      // every 4s poll; also swallow errors so it can never become an unhandled
      // async exception.
      final now = DateTime.now();
      if (_lastDeliveredMarkAt == null ||
          now.difference(_lastDeliveredMarkAt!) >= _deliveredMarkInterval) {
        _lastDeliveredMarkAt = now;
        unawaited(
          CasboxRepository.markAllDelivered(
            accountEmail: userEmail,
            switchEpoch: session.epoch,
          ).catchError((_) {}),
        );
      }
      final (
        fetched,
        read,
        archivedIds,
        unarchivedIds,
        starredIds,
        unstarredIds,
        approvals,
        connections,
      ) = await (
        fetchedFuture,
        TokenService.getReadCasboxIds(),
        TokenService.getArchivedCasboxIds(userEmail),
        TokenService.getUnarchivedCasboxIds(userEmail),
        TokenService.getStarredCasboxIds(userEmail),
        TokenService.getUnstarredCasboxIds(userEmail),
        approvalsFuture,
        connectionsFuture,
      ).wait;
      if (!mounted || revision != _accountRevision) return;
      final readIds = read.toSet();

      final mergedApprovals = <String>{...?approvals};
      for (final conn in connections) {
        final rawStatus = (conn['status'] ?? 'CONNECTED')
            .toString()
            .trim()
            .toUpperCase();
        if (rawStatus == 'DISCONNECTED' || rawStatus == 'BLOCKED') continue;
        final peer = (conn['email'] ??
                conn['contactEmail'] ??
                conn['username'] ??
                conn['handle'] ??
                '')
            .toString()
            .trim()
            .toLowerCase();
        if (peer.isNotEmpty) {
          mergedApprovals.add(peer);
        }
      }
      if (approvals != null || mergedApprovals.isNotEmpty) {
        _serverApprovedSenders = mergedApprovals;
      }

      Future<void> publishClassified() async {
        final candidates = <String, CasboxMessage>{
          for (final message in state) message.id: message,
          if (fetched.isEmpty)
            for (final email in mailboxEmails ?? const <EmailModel>[])
              if (email.labels.any((label) => label.toLowerCase() == 'casbox') ||
                  email.memberOfFolders.contains('Casbox'))
                email.id: CasboxMessage.fromEmailModel(email),
          for (final message in fetched) message.id: message,
        };
        final classified = await _classifyRequests(candidates.values, userEmail);
        if (!mounted || revision != _accountRevision) return;
        state = classified.map((message) {
          final id = message.id;
          final isRead =
              message.isRead || readIds.contains(id) || _readIds.contains(id);
          final isArchived =
              !_explicitlyUnarchivedIds.contains(id) &&
              !unarchivedIds.contains(id) &&
              (message.isArchived ||
                  _explicitlyArchivedIds.contains(id) ||
                  archivedIds.contains(id));
          final isStarred =
              !unstarredIds.contains(id) &&
              (message.isStarred || starredIds.contains(id));
          return message.copyWith(
            isRead: isRead,
            isArchived: isArchived,
            isStarred: isStarred,
          );
        }).toList()..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      }

      await publishClassified();
      if (revision == _accountRevision) {
        isLoading = false;
        hasSyncedOnce = true;
        lastFetchFailed = false;
      }
      ready.complete();
    } catch (_) {
      if (!ready.isCompleted && revision == _accountRevision) {
        lastFetchFailed = true;
      }
    } finally {
      if (revision == _accountRevision) {
        isLoading = false;
      }
      if (!ready.isCompleted) ready.complete();
    }
  }

  Future<void> fetchThreadMessages(String contactEmail) async {
    final revision = _accountRevision;
    final userEmail = await TokenService.getUserEmail() ?? '';
    final threadMsgs = await CasboxRepository.fetchThread(contactEmail, userEmail);
    final persistentArchived = await TokenService.getArchivedCasboxIds(userEmail);
    final persistentUnarchived = await TokenService.getUnarchivedCasboxIds(userEmail);
    final persistentStarred = await TokenService.getStarredCasboxIds(userEmail);
    final persistentUnstarred = await TokenService.getUnstarredCasboxIds(userEmail);
    print('[DIAGNOSTIC] fetchThreadMessages($contactEmail) retrieved ${threadMsgs.length} messages.');
    
    if (!mounted || revision != _accountRevision) return;
    final merged = <String, CasboxMessage>{};
    for (final m in state) {
      merged[m.id] = m;
    }

    for (final rawM in threadMsgs) {
      final matchedLocal = state.firstWhere(
        (local) => local.id.startsWith('local_') && 
                   local.body == rawM.body && 
                   local.to.toLowerCase().trim() == rawM.to.toLowerCase().trim(),
        orElse: () => rawM,
      );
      if (matchedLocal.id.startsWith('local_')) {
        merged.remove(matchedLocal.id);
      }

      bool isArchived = rawM.isArchived;
      if (_explicitlyUnarchivedIds.contains(rawM.id) || persistentUnarchived.contains(rawM.id)) {
        isArchived = false;
      } else if (_explicitlyArchivedIds.contains(rawM.id) || persistentArchived.contains(rawM.id) || (merged[rawM.id]?.isArchived ?? false)) {
        isArchived = true;
      }

      bool isStarred = rawM.isStarred || (merged[rawM.id]?.isStarred ?? false);
      if (persistentUnstarred.contains(rawM.id)) {
        isStarred = false;
      } else if (persistentStarred.contains(rawM.id)) {
        isStarred = true;
      }

      final m = rawM.copyWith(isArchived: isArchived, isStarred: isStarred);
      merged[m.id] = m;
    }

    final classified = await _classifyRequests(merged.values, userEmail);
    if (!mounted || revision != _accountRevision) return;
    state = classified..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    print('[DIAGNOSTIC] fetchThreadMessages($contactEmail) updated state. Total stored messages: ${state.length}');
  }

  Future<void> addMessage({
    required String to,
    required String subject,
    required String body,
    List<AttachmentModel> attachments = const [],
    bool keepFailedMessage = true,
  }) async {
    final revision = _accountRevision;
    final now = DateTime.now();
    final tempId = 'local_${now.microsecondsSinceEpoch}';
    final userName = await TokenService.getUserName() ?? 'Me';
    final userEmail = await TokenService.getUserEmail() ?? '';
    if (!mounted || revision != _accountRevision) return;

    final localMessage = CasboxMessage(
      id: tempId,
      sender: userEmail.isNotEmpty ? userEmail : userName,
      to: to,
      subject: subject.isEmpty ? '(No Subject)' : subject,
      body: body,
      timestamp: now,
      attachments: attachments,
    );
    state = [localMessage, ...state];

    final Map<String, dynamic> response;
    try {
      response = await CasboxRepository.sendCasboxMessage(
        contactEmail: to,
        message: body,
        subject: subject,
        attachments: attachments,
      );
    } catch (_) {
      if (mounted && revision == _accountRevision) {
        state = [
          for (final message in state)
            if (message.id != tempId)
              message
            else if (keepFailedMessage)
              message.copyWith(status: 'FAILED'),
        ];
      }
      rethrow;
    }
    if (!mounted || revision != _accountRevision) return;

    final serverId =
        response['id']?.toString() ?? response['messageId']?.toString();
    state = [
      for (final message in state)
        if (message.id == tempId)
          message.copyWith(id: serverId, status: 'SENT')
        else if (serverId == null || message.id != serverId)
          message,
    ];
    // Sync full inbox & thread in the background without blocking callers
    // (local state already reflects the sent message immediately).
    unawaited(
      Future.wait([
        fetchMessages(),
        fetchThreadMessages(to),
      ]).catchError((Object error) {
        print('[CASBOX] Message sent, but refresh failed: $error');
        return <void>[];
      }),
    );
  }

  Future<void> updateStatus(dynamic threadId, String status) async {
    state = state.map((m) {
      if (m.id == threadId.toString()) {
        return m.copyWith(status: status);
      }
      return m;
    }).toList();
    try {
      await CasboxRepository.updateStatus(threadId, status);
    } catch (e) {
      print('[CASBOX WARNING] updateStatus failed: $e');
    }
  }

  Future<void> acceptRequest(dynamic threadId, {String? contactEmail}) async {
    final id = threadId.toString();
    final revision = _accountRevision;
    final target = state.where((message) => message.id == id).firstOrNull;
    final userEmail = (await TokenService.getUserEmail() ?? '').trim().toLowerCase();
    String sender = (contactEmail ?? '').trim().toLowerCase();
    if (sender.isEmpty && target != null) {
      sender = target.isSentBy(userEmail)
          ? target.to.trim().toLowerCase()
          : target.sender.trim().toLowerCase();
    }
    if (sender.isEmpty) return;

    final senderHandle = sender.contains('@') ? sender.split('@').first : sender;
    bool matchesSender(CasboxMessage m) {
      final mSender = m.sender.trim().toLowerCase();
      final mHandle = mSender.contains('@') ? mSender.split('@').first : mSender;
      return mSender == sender || mHandle == senderHandle;
    }

    // Optimistically remove from Requests & update local state immediately
    // so the UI responds instantaneously and never waits on network round-trips.
    _serverApprovedSenders = {..._serverApprovedSenders, sender};
    state = [
      for (final message in state)
        if (message.isPendingRequest && matchesSender(message))
          message.copyWith(status: 'ACCEPTED')
        else
          message,
    ];
    await TokenService.saveAcceptedCasboxSender(sender);
    await TokenService.saveAcceptedCasboxId(id);

    final approved = await CasboxRepository.fetchAuthorizedContacts();
    if (approved == null) throw StateError('Could not load approved contacts');
    if (!mounted || revision != _accountRevision) return;
    if (!approved.contains(sender)) {
      await CasboxRepository.updateAuthorizedContacts([
        ...approved,
        sender,
      ], reportFailure: true);
    }
    if (!mounted || revision != _accountRevision) return;
    _serverApprovedSenders = {...approved, sender};
    unawaited(CasboxRepository.updateStatus(id, 'ACCEPTED'));
  }

  Future<void> rejectRequest(dynamic threadId) async {
    final id = threadId.toString();
    final revision = _accountRevision;
    final target = state.where((message) => message.id == id).firstOrNull;
    if (target == null) return;
    final sender = target.sender.trim().toLowerCase();
    if (sender.isNotEmpty) {
      await TokenService.saveRejectedCasboxSender(sender);
    }
    await TokenService.saveRejectedCasboxId(id);
    if (!mounted || revision != _accountRevision) return;
    state = state
        .where(
          (message) =>
              message.id != id &&
              (!message.isPendingRequest ||
                  message.sender.trim().toLowerCase() != sender),
        )
        .toList();
  }

  Future<void> markDelivered(dynamic messageId) async {
    await CasboxRepository.markDelivered(messageId);
  }

  void deleteMessage(String id) {
    state = state.where((m) => m.id != id).toList();
  }

  void markAsRead(dynamic messageId) {
    final strId = messageId.toString();
    _readIds.add(strId);
    TokenService.markCasboxRead(strId);
    state = state.map((m) {
      if (m.id == strId) {
        return m.copyWith(isRead: true);
      }
      return m;
    }).toList();
    if (state.any(
      (message) => message.id == strId && !message.isPendingRequest,
    )) {
      unawaited(CasboxRepository.updateStatus(strId, 'SEEN'));
    }
  }

  void markThreadAsSeen(String contactEmail) {
    final cleanContact = contactEmail.trim().toLowerCase();
    final idsToMark = <dynamic>[];
    state = state.map((m) {
      final isFromContact = m.sender.trim().toLowerCase() == cleanContact;
      if (isFromContact && !m.isPendingRequest && !m.isRead) {
        idsToMark.add(m.id);
        _readIds.add(m.id);
        TokenService.markCasboxRead(m.id);
        return m.copyWith(isRead: true);
      }
      return m;
    }).toList();

    if (idsToMark.isNotEmpty) {
      try {
        CasboxRepository.updateMessagesStatus(idsToMark, 'SEEN');
      } catch (e) {
        print('[CASBOX WARNING] markThreadAsSeen failed: $e');
      }
    }
  }

  Future<void> archiveMessage(dynamic messageId, [bool archived = true]) async {
    final strId = messageId.toString();
    final userEmail = await TokenService.getUserEmail() ?? '';
    if (archived) {
      _explicitlyArchivedIds.add(strId);
      _explicitlyUnarchivedIds.remove(strId);
      await TokenService.saveArchivedCasboxId(strId, userEmail);
    } else {
      _explicitlyUnarchivedIds.add(strId);
      _explicitlyArchivedIds.remove(strId);
      await TokenService.removeArchivedCasboxId(strId, userEmail);
    }

    // 1. Optimistic update
    state = state.map((m) {
      if (m.id == strId) {
        return m.copyWith(isArchived: archived);
      }
      return m;
    }).toList();

    // 2. Seamlessly call backend API
    try {
      await CasboxRepository.archiveMessage(messageId, archived);
      print('[CASBOX NOTIFIER] archiveMessage backend call completed for $messageId (archived=$archived)');
    } catch (e) {
      print('[CASBOX NOTIFIER ERROR] archiveMessage backend call failed: $e');
    }

    // 3. Immediately retrieve fresh state from the backend API each time
    await fetchMessages();
  }

  Future<void> batchArchiveMessages(List<dynamic> messageIds, [bool archived = true]) async {
    if (messageIds.isEmpty) return;
    final strIds = messageIds.map((id) => id.toString()).toSet();
    final userEmail = await TokenService.getUserEmail() ?? '';
    if (archived) {
      _explicitlyArchivedIds.addAll(strIds);
      _explicitlyUnarchivedIds.removeAll(strIds);
      for (final id in strIds) {
        await TokenService.saveArchivedCasboxId(id, userEmail);
      }
    } else {
      _explicitlyUnarchivedIds.addAll(strIds);
      _explicitlyArchivedIds.removeAll(strIds);
      for (final id in strIds) {
        await TokenService.removeArchivedCasboxId(id, userEmail);
      }
    }

    // 1. Optimistic update
    state = state.map((m) {
      if (strIds.contains(m.id)) {
        return m.copyWith(isArchived: archived);
      }
      return m;
    }).toList();

    // 2. Seamlessly call backend API
    try {
      await CasboxRepository.batchArchiveMessages(messageIds, archived);
      print('[CASBOX NOTIFIER] batchArchiveMessages backend call completed for ${messageIds.length} msgs (archived=$archived)');
    } catch (e) {
      print('[CASBOX NOTIFIER ERROR] batchArchiveMessages backend call failed: $e');
    }

    // 3. Immediately retrieve fresh state from the backend API each time
    await fetchMessages();
  }

  Future<void> deleteConversation(String contactEmail) async {
    final clean = contactEmail.trim().toLowerCase();
    state = state.where((m) =>
      m.sender.trim().toLowerCase() != clean &&
      m.to.trim().toLowerCase() != clean
    ).toList();
    try {
      await CasboxRepository.deleteConversation(contactEmail);
    } catch (e) {
      print('[CASBOX WARNING] deleteConversation failed: $e');
    }
  }

  Future<void> editMessage(dynamic messageId, String newBody) async {
    final strId = messageId.toString();
    state = state.map((m) {
      if (m.id == strId) {
        return m.copyWith(body: newBody);
      }
      return m;
    }).toList();
    try {
      await CasboxRepository.editMessage(messageId, newBody);
    } catch (e) {
      print('[CASBOX WARNING] editMessage failed: $e');
    }
  }

  Future<void> toggleStar(String id) async {
    final strId = id.toString();
    final target = state.firstWhere(
      (m) => m.id == strId,
      orElse: () => CasboxMessage(
        id: strId,
        sender: '',
        to: '',
        subject: '',
        body: '',
        timestamp: DateTime.now(),
      ),
    );
    final willStar = !target.isStarred;

    // Collect all companion messages in the same conversation thread
    final targetIds = state
        .where((m) =>
            m.id == strId ||
            (target.subject.trim().isNotEmpty &&
                m.subject.trim().toLowerCase() == target.subject.trim().toLowerCase()) ||
            (target.sender.isNotEmpty &&
                target.to.isNotEmpty &&
                ((m.sender == target.sender && m.to == target.to) ||
                    (m.sender == target.to && m.to == target.sender))))
        .map((m) => m.id)
        .toSet();
    if (!targetIds.contains(strId)) {
      targetIds.add(strId);
    }

    // 1. Optimistic update
    state = state.map((m) {
      if (targetIds.contains(m.id)) {
        return m.copyWith(isStarred: willStar);
      }
      return m;
    }).toList();

    // 2. Persist in TokenService
    final userEmail = await TokenService.getUserEmail() ?? '';
    for (final tid in targetIds) {
      await TokenService.toggleStarredCasboxId(tid, willStar, userEmail);
    }
    print('[CASBOX STAR] Toggled star for messages $targetIds, willStar=$willStar');

    // 3. Backend sync per COMPLETE_API_DOCUMENTATION.md Section 3.5 & Recent_cashbox_api_reference.md
    for (final tid in targetIds) {
      try {
        await MailRepository.toggleStar(tid, 'inbox', willStar);
      } catch (_) {
        try {
          await ApiClient.patch('/api/casbox/$tid/star', body: {'starred': willStar});
        } catch (_) {}
      }
    }
  }
}

final casboxMessagesProvider =
    StateNotifierProvider<CasboxMessagesNotifier, List<CasboxMessage>>((ref) {
      return CasboxMessagesNotifier();
    });

// ── Contact Safety & Blocked Contacts Provider ────────────────────────────

class CasboxBlockedContactsNotifier extends StateNotifier<List<String>>
    with SessionGuardMixin<List<String>> {
  CasboxBlockedContactsNotifier() : super(const []) {
    fetchBlockedContacts();
  }

  bool isLoading = false;
  bool hasSyncedOnce = false;
  String? _loadedForEmail;
  final Map<String, List<String>> _accountCaches = {};

  void switchAccountContext(String accountEmail) {
    final clean = SessionCoordinator.normalizeKey(accountEmail);
    if (_loadedForEmail != null && _loadedForEmail != clean) {
      _accountCaches[_loadedForEmail!] = state;
    }
    _loadedForEmail = null;
    isLoading = false;
    state = _accountCaches[clean] ?? const [];
    unawaited(fetchBlockedContacts(force: true));
  }

  Future<void> fetchBlockedContacts({bool force = false}) async {
    if (isLoading) return;
    isLoading = true; // synchronous guard, set before any await
    SessionSnapshot? session;
    try {
      if (!await TokenService.hasActiveSession()) return;
      final email = (await TokenService.getUserEmail() ?? '')
          .trim()
          .toLowerCase();
      if (email.isEmpty) return;
      if (!force && _loadedForEmail == email) return;

      session = captureSession(email);
      final contacts = await CasboxRepository.getBlockedContacts();
      if (!isSessionCurrent(session)) return;
      state = contacts.toSet().toList();
      _loadedForEmail = email;
      _accountCaches[email] = state;
    } catch (e) {
      print('[BLOCKED CONTACTS] fetch error: $e');
    } finally {
      if (session == null || isSessionCurrent(session)) {
        isLoading = false;
      }
    }
  }

  Future<void> loadBlockedContacts({bool force = false}) =>
      fetchBlockedContacts(force: force);

  Future<void> blockContact(String email, {String reason = 'Spam'}) async {
    final clean = email.trim().toLowerCase();
    if (clean.isEmpty) return;
    if (!state.contains(clean)) {
      state = [...state, clean];
    }
    try {
      await CasboxRepository.blockContact(clean, reason: reason);
    } catch (e) {
      print('[BLOCKED CONTACTS] block error: $e');
    }
  }

  Future<void> unblockContact(String email) async {
    final clean = email.trim().toLowerCase();
    if (clean.isEmpty) return;
    final cleanHandle = clean.contains('@') ? clean.split('@').first : clean;
    state = state.where((e) {
      final entry = e.trim().toLowerCase();
      final entryHandle = entry.contains('@') ? entry.split('@').first : entry;
      return entry != clean && entryHandle != cleanHandle;
    }).toList();
    try {
      await CasboxRepository.unblockContact(clean);
    } catch (e) {
      print('[BLOCKED CONTACTS] unblock error: $e');
    }
  }
}

final casboxBlockedContactsProvider =
    StateNotifierProvider<CasboxBlockedContactsNotifier, List<String>>((ref) {
  return CasboxBlockedContactsNotifier();
});

// ── Connections Provider ──────────────────────────────────────────────────

class CasboxConnectionsNotifier
    extends StateNotifier<List<Map<String, dynamic>>>
    with SessionGuardMixin<List<Map<String, dynamic>>> {
  CasboxConnectionsNotifier() : super(const []) {
    fetchConnections();
  }

  bool isLoading = false;
  bool hasSyncedOnce = false;
  String? _loadedForEmail;
  final Map<String, List<Map<String, dynamic>>> _accountCaches = {};

  void switchAccountContext(String accountEmail) {
    final clean = SessionCoordinator.normalizeKey(accountEmail);
    if (_loadedForEmail != null && _loadedForEmail != clean) {
      _accountCaches[_loadedForEmail!] = state;
    }
    _loadedForEmail = null;
    isLoading = false;
    state = _accountCaches[clean] ?? const [];
    unawaited(fetchConnections(clean, true));
  }

  Future<void> fetchConnections([String? userEmail, bool force = false]) async {
    if (isLoading) return;
    isLoading = true; // synchronous guard, set before any await
    SessionSnapshot? session;
    try {
      if (!await TokenService.hasActiveSession()) return;
      final myEmail = (userEmail ?? await TokenService.getUserEmail() ?? '')
          .trim()
          .toLowerCase();
      if (myEmail.isEmpty) return;
      if (!force && _loadedForEmail == myEmail) return;
      final myHandle = myEmail.contains('@') ? myEmail.split('@').first.toLowerCase() : myEmail;

      session = captureSession(myEmail);
      // API 12: GET /api/connections/accepted - exactly matching web Casbox.jsx
      final accepted = await CasboxRepository.getAcceptedConnections(
        accountEmail: myEmail,
        switchEpoch: session.epoch,
      );
      if (!isSessionCurrent(session)) return;
      final savedAccounts = await TokenService.getSavedAccountsFromRegistry();
      final merged = <String, Map<String, dynamic>>{};

      for (final c in accepted) {
        final uEmail = (c['userEmail'] ?? c['senderEmail'] ?? '').toString().trim().toLowerCase();
        final cEmail = (c['connectedUserEmail'] ?? c['receiverEmail'] ?? c['contactEmail'] ?? c['email'] ?? '').toString().trim().toLowerCase();
        final uHandle = uEmail.contains('@') ? uEmail.split('@').first.toLowerCase() : uEmail;
        final cHandle = cEmail.contains('@') ? cEmail.split('@').first.toLowerCase() : cEmail;

        String peerEmail = '';
        String peerName = '';
        dynamic peerUserId;
        bool isSender = false;

        if (myEmail.isNotEmpty && (uEmail == myEmail || uHandle == myHandle)) {
          isSender = true;
          peerEmail = cEmail;
          peerName = (c['connectedUserName'] ?? c['receiverName'] ?? c['name'] ?? '').toString();
          peerUserId = c['connectedUserId'];
        } else if (myEmail.isNotEmpty && (cEmail == myEmail || cHandle == myHandle)) {
          isSender = false;
          peerEmail = uEmail;
          peerName = (c['userName'] ?? c['senderName'] ?? c['name'] ?? '').toString();
          peerUserId = c['userId'];
        } else {
          peerEmail = cEmail.isNotEmpty ? cEmail : uEmail;
          peerName = (c['connectedUserName'] ?? c['userName'] ?? c['name'] ?? '').toString();
          peerUserId = c['connectedUserId'] ?? c['userId'];
        }

        if (peerEmail.isEmpty) continue;

        final rawHandle = peerEmail.contains('@') ? peerEmail.split('@').first : peerEmail;
        final normHandle = rawHandle.toLowerCase();

        // Never list the authenticated user as a contact to themselves!
        if (myHandle.isNotEmpty && normHandle == myHandle) continue;
        if (myEmail.isNotEmpty && peerEmail == myEmail) continue;

        final rawStatus = c['status']?.toString().toUpperCase() ?? 'CONNECTED';
        final displayName = (c['customName'] ?? peerName).toString().trim();

        // Check avatar from connection record
        String? avatarUrl;
        final rawAvatar = (isSender
                ? (c['connectedUserProfilePictureUrl'] ??
                    c['connectedUserProfilePicture'] ??
                    c['connectedUserAvatarUrl'] ??
                    c['connectedUserAvatar'] ??
                    c['receiverProfilePictureUrl'] ??
                    c['receiverAvatarUrl'])
                : (c['userProfilePictureUrl'] ??
                    c['userProfilePicture'] ??
                    c['userAvatarUrl'] ??
                    c['userAvatar'] ??
                    c['senderProfilePictureUrl'] ??
                    c['senderAvatarUrl'])) ??
            c['avatarUrl'] ??
            c['avatar'] ??
            c['profilePictureUrl'] ??
            c['profilePicture'] ??
            c['photoUrl'];

        if (rawAvatar != null &&
            rawAvatar.toString().trim().isNotEmpty &&
            rawAvatar.toString() != 'null') {
          avatarUrl = rawAvatar.toString().trim();
        }

        // Check locally saved user avatar
        if (avatarUrl == null || avatarUrl.isEmpty) {
          final localAvatar = await TokenService.getUserAvatar(peerEmail) ??
              await TokenService.getUserAvatar(normHandle);
          if (localAvatar != null &&
              localAvatar.trim().isNotEmpty &&
              localAvatar.trim() != 'null') {
            avatarUrl = localAvatar.trim();
          }
        }

        // Check saved accounts registry
        if (avatarUrl == null || avatarUrl.isEmpty) {
          for (final acc in savedAccounts) {
            final accEmail =
                (acc['email'] ?? '').toString().trim().toLowerCase();
            final accHandle =
                accEmail.contains('@') ? accEmail.split('@').first : accEmail;
            if (accEmail == peerEmail || accHandle == normHandle) {
              final av =
                  (acc['avatarUrl'] ?? acc['avatar'] ?? '').toString().trim();
              if (av.isNotEmpty && av != 'null') {
                avatarUrl = av;
                break;
              }
            }
          }
        }

        // Fallback to server user profile picture endpoint
        avatarUrl ??= '/api/users/profile-picture/$normHandle';

        // Key by normHandle so chandran123 and chandran123@bnxmail.com NEVER produce duplicates!
        final existing = merged[normHandle];
        merged[normHandle] = {
          'id': c['id'] ?? existing?['id'],
          'connectionId': c['id'] ?? existing?['connectionId'],
          'email': peerEmail,
          'contactEmail': peerEmail,
          'name': displayName.isNotEmpty ? displayName : (existing?['name'] ?? rawHandle),
          'handle': '@$rawHandle',
          'letter': rawHandle.isNotEmpty ? rawHandle[0].toUpperCase() : 'U',
          'status': rawStatus,
          'contactUserId': peerUserId ?? existing?['contactUserId'],
          'avatarUrl': avatarUrl,
          'isPhoto': avatarUrl.isNotEmpty,
        };
      }

      // If accepted connections returned empty, fallback to authorized contacts
      if (merged.isEmpty) {
        final authorized = await CasboxRepository.getAuthorizedContacts();
        for (final authEmail in authorized) {
          final clean = authEmail.trim().toLowerCase();
          if (clean.isEmpty) continue;
          final rawHandle = clean.contains('@') ? clean.split('@').first : clean;
          final normHandle = rawHandle.toLowerCase();
          if (myHandle.isNotEmpty && normHandle == myHandle) continue;
          if (myEmail.isNotEmpty && clean == myEmail) continue;

          String? avatarUrl = await TokenService.getUserAvatar(clean) ??
              await TokenService.getUserAvatar(normHandle);
          if (avatarUrl == null || avatarUrl.isEmpty) {
            for (final acc in savedAccounts) {
              final accEmail =
                  (acc['email'] ?? '').toString().trim().toLowerCase();
              final accHandle =
                  accEmail.contains('@') ? accEmail.split('@').first : accEmail;
              if (accEmail == clean || accHandle == normHandle) {
                final av =
                    (acc['avatarUrl'] ?? acc['avatar'] ?? '').toString().trim();
                if (av.isNotEmpty && av != 'null') {
                  avatarUrl = av;
                  break;
                }
              }
            }
          }
          avatarUrl ??= '/api/users/profile-picture/$normHandle';

          merged[normHandle] = {
            'id': null,
            'connectionId': null,
            'email': clean,
            'contactEmail': clean,
            'name': rawHandle,
            'handle': '@$rawHandle',
            'letter': rawHandle.isNotEmpty ? rawHandle[0].toUpperCase() : 'U',
            'status': 'CONNECTED',
            'avatarUrl': avatarUrl,
            'isPhoto': avatarUrl.isNotEmpty,
          };
        }
      }

      if (isSessionCurrent(session)) {
        state = merged.values.toList();
        _loadedForEmail = myEmail;
        _accountCaches[myEmail] = state;
        print('[CASBOX CONNECTIONS] fetchConnections loaded ${state.length} unique connections (no duplicates)');
      }
    } catch (e) {
      print('[CASBOX CONNECTIONS] fetch error: $e');
    } finally {
      if (mounted && (session == null || isSessionCurrent(session))) {
        isLoading = false;
      }
    }
  }

  Future<void> updateConnectionStatus(
      dynamic connectionIdOrEmail, String status) async {
    final strTarget = connectionIdOrEmail.toString().trim().toLowerCase();
    final newStatus = status.toUpperCase();
    dynamic numericId;
    String? contactEmail;

    state = state.map((c) {
      final cId = c['id']?.toString() ?? c['connectionId']?.toString();
      final cEmail = c['email']?.toString().toLowerCase().trim() ?? '';
      final matchesId = cId != null && cId == strTarget;
      final matchesEmail = cEmail.isNotEmpty &&
          (cEmail == strTarget ||
              (strTarget.contains('@') && cEmail == strTarget.split('@').first) ||
              (!strTarget.contains('@') && cEmail.startsWith('$strTarget@')));

      if (matchesId || matchesEmail) {
        numericId = c['id'] ?? c['connectionId'];
        contactEmail = cEmail;
        return {...c, 'status': newStatus};
      }
      return c;
    }).toList();

    if (numericId == null && int.tryParse(strTarget) != null) {
      numericId = int.parse(strTarget);
    }
    contactEmail ??= strTarget;

    if (numericId != null && int.tryParse(numericId.toString()) != null) {
      try {
        await CasboxRepository.updateConnectionStatus(numericId, newStatus);
      } catch (e) {
        print('[CASBOX CONNECTIONS] update error: $e');
      }
    }

    try {
      final currentAuth = await CasboxRepository.getAuthorizedContacts();
      final clean = contactEmail!.toLowerCase().trim();
      final updated = List<String>.from(currentAuth);
      if (newStatus == 'CONNECTED') {
        if (!updated.contains(clean)) {
          updated.add(clean);
        }
      } else {
        updated.remove(clean);
        if (clean.contains('@')) {
          updated.remove(clean.split('@').first);
        }
      }
      await CasboxRepository.updateAuthorizedContacts(updated);
    } catch (e) {
      print('[CASBOX CONNECTIONS] authorized contacts update error: $e');
    }
  }
}

final casboxConnectionsProvider =
    StateNotifierProvider<CasboxConnectionsNotifier, List<Map<String, dynamic>>>((ref) {
  return CasboxConnectionsNotifier();
});

// ── Contact Aliases Provider ──────────────────────────────────────────────

class CasboxAliasesNotifier extends StateNotifier<Map<String, String>>
    with SessionGuardMixin<Map<String, String>> {
  CasboxAliasesNotifier() : super(const {}) {
    fetchAliases();
  }

  bool _isFetching = false;
  String? _loadedForEmail;
  final Map<String, Map<String, String>> _accountCaches = {};

  void switchAccountContext(String accountEmail) {
    final clean = SessionCoordinator.normalizeKey(accountEmail);
    if (_loadedForEmail != null && _loadedForEmail != clean) {
      _accountCaches[_loadedForEmail!] = state;
    }
    _loadedForEmail = null;
    _isFetching = false;
    state = _accountCaches[clean] ?? const {};
    unawaited(fetchAliases(force: true));
  }

  Future<void> fetchAliases({bool force = false}) async {
    if (_isFetching) return;
    _isFetching = true; // synchronous guard, set before any await
    SessionSnapshot? session;
    try {
      if (!await TokenService.hasActiveSession()) return;
      final email = (await TokenService.getUserEmail() ?? '')
          .trim()
          .toLowerCase();
      if (email.isEmpty) return;
      if (!force && _loadedForEmail == email) return;

      session = captureSession(email);
      final aliases = await CasboxRepository.getContactAliases();
      if (!isSessionCurrent(session)) return;
      state = Map<String, String>.from(aliases);
      _loadedForEmail = email;
      _accountCaches[email] = state;
    } catch (e) {
      print('[CASBOX ALIASES] fetch error: $e');
    } finally {
      if (session == null || isSessionCurrent(session)) {
        _isFetching = false;
      }
    }
  }

  Future<void> setAlias(dynamic contactUserId, String customName) async {
    final key = contactUserId.toString();
    state = {...state, key: customName};
    try {
      await CasboxRepository.setContactAlias(contactUserId, customName);
    } catch (e) {
      print('[CASBOX ALIASES] set error: $e');
    }
  }

  Future<void> deleteAlias(dynamic contactUserId) async {
    final key = contactUserId.toString();
    final updated = Map<String, String>.from(state)..remove(key);
    state = updated;
    try {
      await CasboxRepository.deleteContactAlias(contactUserId);
    } catch (e) {
      print('[CASBOX ALIASES] delete error: $e');
    }
  }
}

final casboxAliasesProvider =
    StateNotifierProvider<CasboxAliasesNotifier, Map<String, String>>((ref) {
  return CasboxAliasesNotifier();
});
