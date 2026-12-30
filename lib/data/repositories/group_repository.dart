import '../../core/network/api_exception.dart';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import '../../core/network/api_client.dart';
import '../../core/network/session_coordinator.dart';
import '../../core/network/token_service.dart';
import '../../models/attachment_model.dart';
import '../colab_provider.dart';

/// Repository for all Group/Chat (Colab) backend API calls.
/// 
/// Strictly maps to official endpoints:
/// 1.1 POST   /api/chat/group
/// 1.2 GET    /api/chat/user/{email}
/// 1.3 GET    /api/chat/{chatId}/messages
/// 1.4 POST   /api/chat/message
/// 1.5 POST   /api/chat/{chatId}/members
/// 1.6 GET    /api/chat/{chatId}/members
/// 1.7 GET    /api/chat/invitations
///     POST   /api/chat/invitations/{id}/accept
///     POST   /api/chat/invitations/{id}/reject
/// 1.8 POST   /api/chat/{chatId}/broadcast
///     GET    /api/chat/{chatId}/broadcasts
/// 1.9 POST   /api/chat/{id}/leave
///     DELETE /api/chat/{id}
///     PATCH  /api/chat/{id}/name
class GroupRepository {
  /// Parses a server ISO-8601 timestamp, treating timezone-less strings as UTC
  /// and converting to local time.
  static DateTime parseServerTimestamp(dynamic rawDate) {
    if (rawDate == null) return DateTime.now();
    var str = rawDate.toString().trim();
    if (str.isEmpty) return DateTime.now();
    if (str.contains(' ') && !str.contains('T')) {
      str = str.replaceAll(' ', 'T');
    }
    if (!str.endsWith('Z') &&
        !str.contains('+') &&
        !RegExp(r'-\d{2}:?\d{2}$').hasMatch(str)) {
      str = '${str}Z';
    }
    return (DateTime.tryParse(str) ?? DateTime.now()).toLocal();
  }

  /// Safely parses attachments JSON or List into AttachmentModel list
  static List<AttachmentModel> parseAttachments(dynamic rawJson) {
    if (rawJson == null) return [];
    try {
      final List<dynamic> list;
      if (rawJson is List) {
        list = rawJson;
      } else if (rawJson is String && rawJson.trim().isNotEmpty) {
        list = jsonDecode(rawJson) as List;
      } else {
        list = [];
      }
      return list.map((item) {
        if (item is Map<String, dynamic>) return AttachmentModel.fromJson(item);
        if (item is Map) return AttachmentModel.fromJson(item.cast<String, dynamic>());
        return AttachmentModel(
          fileName: item.toString(),
          fileType: 'FILE',
          fileSize: '',
        );
      }).toList();
    } catch (e) {
      return [];
    }
  }
  // ── Helper ─────────────────────────────────────────────────────────────────

  static List<dynamic> _extractList(dynamic json) {
    if (json is List) return json;
    if (json is Map) {
      final listKeys = [
        'emails', 'messages', 'threads', 'items', 'content', 'data',
        'list', 'mailboxes', 'tickets', 'conversations', 'chats', 'invitations',
        'broadcasts', 'members', 'results', 'payload'
      ];
      for (final key in listKeys) {
        if (json.containsKey(key)) {
          final val = json[key];
          if (val is List) return val;
          if (val is Map) {
            final nested = _extractList(val);
            if (nested.isNotEmpty) return nested;
          }
        }
      }
      for (final val in json.values) {
        if (val is List) return val;
        if (val is Map) {
          final nested = _extractList(val);
          if (nested.isNotEmpty) return nested;
        }
      }
    }
    return [];
  }

  // ── 1.2 Get User Conversations List ────────────────────────────────────────

  /// GET /api/chat/user/{email}
  /// Only executes once the target account's token is active and matches
  /// [userEmail] so switching accounts can never fire a 403 token mismatch.
  static Future<List<ColabGroup>> fetchGroups([
    String? userEmail,
    int? switchEpoch,
  ]) async {
    final coordinator = AccountSessionManager.instance;
    final int epoch =
        switchEpoch ?? coordinator.requestSession?.epoch ?? coordinator.epoch;
    final activeEmail = (await TokenService.getUserEmail() ?? '')
        .trim()
        .toLowerCase();
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : activeEmail;

    if (email.isEmpty) {
      print('[GROUP FETCH] Error: User email is empty. Returning empty list.');
      return [];
    }
    if (activeEmail.isNotEmpty && activeEmail != email) {
      if (kDebugMode) debugPrint('[GROUP_FETCH]');
      return [];
    }
    final boundToken = await TokenService.getAccessTokenForAccount(email);
    if (boundToken == null || boundToken.isEmpty) {
      if (kDebugMode) debugPrint('[GROUP_FETCH]');
      return [];
    }
    if (!coordinator.isCurrent(epoch, email)) {
      return [];
    }

    final encodedEmail = Uri.encodeComponent(email);
    if (kDebugMode) debugPrint('[GROUP_FETCH]');

    try {
      final dynamic res = await ApiClient.get(
        '/api/chat/user/$encodedEmail',
        accountEmail: email,
        switchEpoch: epoch,
      );
      if (!coordinator.isCurrent(epoch, email)) {
        return [];
      }
      if (kDebugMode) debugPrint('[GROUP_FETCH]');

      final rawList = _extractList(res);
      final List<ColabGroup> groups = [];
      for (final raw in rawList) {
        if (raw is Map<String, dynamic>) {
          groups.add(_parseGroup(raw));
        }
      }
      print('[GROUP FETCH] Parsed ${groups.length} groups.');
      return groups;
    } catch (e) {
      if (kDebugMode) debugPrint('[GROUP_FETCH_ERROR]');
      return [];
    }
  }

  // ── 1.1 Create Group Chat ──────────────────────────────────────────────────

  /// POST /api/chat/group
  /// Body: { "name": "...", "members": ["email1", "email2"] }
  static Future<ColabGroup> createGroup(
    String name, [
    List<String> members = const [],
  ]) async {
    final cleanMembers = members
        .map((m) => m.trim())
        .where((m) => m.isNotEmpty)
        .toList();
    if (kDebugMode) debugPrint('[GROUP_CREATE]');

    final body = {
      'name': name,
      'members': cleanMembers,
    };

    final dynamic res = await ApiClient.post('/api/chat/group', body: body);
    if (kDebugMode) debugPrint('[GROUP_CREATE]');

    final Map<String, dynamic> data = (res is Map<String, dynamic> && res.containsKey('data') && res['data'] is Map<String, dynamic>)
        ? res['data'] as Map<String, dynamic>
        : (res is Map<String, dynamic> ? res : {});

    return _parseGroup(data);
  }

  // ── 1.3 Get Chat Message History ──────────────────────────────────────────

  /// GET /api/chat/{chatId}/messages
  static Future<List<Map<String, dynamic>>> fetchMessageHistory(
    dynamic chatId,
  ) async {
    if (kDebugMode) debugPrint('[GROUP_MESSAGES]');
    try {
      final dynamic res = await ApiClient.get('/api/chat/$chatId/messages');
      if (kDebugMode) debugPrint('[GROUP_MESSAGES]');

      final rawList = _extractList(res);
      return rawList.whereType<Map<String, dynamic>>().toList();
    } on ApiException catch (e) {
      if (e.isCancelled) rethrow;
      if (kDebugMode) debugPrint('[GROUP_MESSAGES_ERROR]');
      return [];
    }
  }

  // ── 1.4 Send Message via HTTP REST ─────────────────────────────────────────

  /// POST /api/chat/message
  /// Body: { "chatId": 12, "sender": "...", "message": "...", "attachmentsJson": "[]" }
  static Future<Map<String, dynamic>> sendChatMessage({
    required dynamic chatId,
    required String sender,
    required String message,
    String attachmentsJson = '[]',
  }) async {
    final parsedChatId = int.tryParse(chatId.toString()) ?? chatId;
    final body = {
      'chatId': parsedChatId,
      'sender': sender,
      'message': message,
      'attachmentsJson': attachmentsJson,
    };

    if (kDebugMode) debugPrint('[GROUP_SEND_MESSAGE]');
    final dynamic res = await ApiClient.post('/api/chat/message', body: body);
    if (kDebugMode) debugPrint('[GROUP_SEND_MESSAGE]');
    return (res is Map<String, dynamic>) ? res : {};
  }

  // ── 1.5 Add Members to Group Chat ──────────────────────────────────────────

  /// POST /api/chat/{chatId}/members
  /// Body: { "emails": ["newjoiner@bnxmail.com"] }
  static Future<void> addMembers(dynamic chatId, List<String> emails) async {
    final cleanEmails = emails
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (kDebugMode) debugPrint('[GROUP_ADD_MEMBERS]');

    final body = {'emails': cleanEmails};
    await ApiClient.post('/api/chat/$chatId/members', body: body);
    if (kDebugMode) debugPrint('[GROUP_ADD_MEMBERS]');
  }

  // ── 1.6 List Group Members ─────────────────────────────────────────────────

  /// GET /api/chat/{chatId}/members
  static Future<List<String>> fetchGroupMembers(dynamic chatId) async {
    if (kDebugMode) debugPrint('[GROUP_MEMBERS]');
    try {
      final dynamic res = await ApiClient.get('/api/chat/$chatId/members');
      if (kDebugMode) debugPrint('[GROUP_MEMBERS]');

      final rawList = _extractList(res);
      return rawList.map((item) {
        if (item is Map) {
          return item['email']?.toString() ?? item['username']?.toString() ?? item.toString();
        }
        return item.toString();
      }).toList();
    } catch (e) {
      if (kDebugMode) debugPrint('[GROUP_MEMBERS_ERROR]');
      return [];
    }
  }

  // ── 1.7 Manage Pending Invitations ─────────────────────────────────────────

  /// GET /api/chat/invitations
  static Future<List<ColabInvitation>> fetchInvitations({
    String? accountEmail,
    int? switchEpoch,
  }) async {
    final coordinator = AccountSessionManager.instance;
    final int epoch =
        switchEpoch ?? coordinator.requestSession?.epoch ?? coordinator.epoch;
    final email = (accountEmail != null && accountEmail.trim().isNotEmpty)
        ? accountEmail.trim().toLowerCase()
        : (await TokenService.getUserEmail() ?? '').trim().toLowerCase();
    if (kDebugMode) debugPrint('[GROUP_INVITATIONS]');
    try {
      final dynamic res = await ApiClient.get(
        '/api/chat/invitations',
        accountEmail: email.isNotEmpty ? email : null,
        switchEpoch: epoch,
      );
      if (!coordinator.isCurrent(epoch, email.isNotEmpty ? email : null)) {
        return [];
      }
      if (kDebugMode) debugPrint('[GROUP_INVITATIONS]');

      final rawList = _extractList(res);
      return rawList
          .whereType<Map<String, dynamic>>()
          .map((raw) => ColabInvitation(
                id: raw['id']?.toString() ?? '',
                groupName: raw['chatName']?.toString() ??
                    raw['groupName']?.toString() ??
                    raw['name']?.toString() ??
                    'Unknown Group',
                invitedBy: raw['inviterEmail']?.toString() ??
                    raw['invitedBy']?.toString() ??
                    raw['from']?.toString() ??
                    raw['sender']?.toString() ??
                    '',
                timestamp: parseServerTimestamp(
                  raw['createdAt'] ?? raw['timestamp'],
                ),
              ))
          .where((inv) => inv.id.isNotEmpty)
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('[GROUP_INVITATIONS_ERROR]');
      return [];
    }
  }

  /// POST /api/chat/invitations/{id}/accept
  static Future<void> acceptInvitation(dynamic id) async {
    print('[GROUP INVITATION ACCEPT] POST /api/chat/invitations/$id/accept');
    await ApiClient.post('/api/chat/invitations/$id/accept');
    if (kDebugMode) debugPrint('[GROUP_INVITATION_ACCEPT]');
  }

  /// POST /api/chat/invitations/{id}/reject
  static Future<void> rejectInvitation(dynamic id) async {
    print('[GROUP INVITATION REJECT] POST /api/chat/invitations/$id/reject');
    await ApiClient.post('/api/chat/invitations/$id/reject');
    if (kDebugMode) debugPrint('[GROUP_INVITATION_REJECT]');
  }

  // ── 1.8 Send / Get Broadcasts ──────────────────────────────────────────────

  /// POST /api/chat/{chatId}/broadcast
  /// Body: { "subject": "...", "body": "...", "attachmentsJson": "[]" }
  static Future<void> sendBroadcast(
    dynamic chatId,
    String subject,
    String bodyContent, {
    String attachmentsJson = '[]',
  }) async {
    if (kDebugMode) debugPrint('[GROUP_BROADCAST_SEND]');
    final body = {
      'subject': subject,
      'body': bodyContent,
      'attachmentsJson': attachmentsJson,
    };
    await ApiClient.post('/api/chat/$chatId/broadcast', body: body);
    if (kDebugMode) debugPrint('[GROUP_BROADCAST_SEND]');
  }

  /// GET /api/chat/{chatId}/broadcasts
  static Future<List<ColabBroadcast>> fetchBroadcasts(dynamic chatId) async {
    if (kDebugMode) debugPrint('[GROUP_BROADCASTS]');
    try {
      final dynamic res = await ApiClient.get('/api/chat/$chatId/broadcasts');
      if (kDebugMode) debugPrint('[GROUP_BROADCASTS]');

      final rawList = _extractList(res);
      return rawList
          .whereType<Map<String, dynamic>>()
          .map((raw) => ColabBroadcast(
                sender: raw['from']?.toString() ?? raw['sender']?.toString() ?? '',
                subject: raw['subject']?.toString() ?? '(No Subject)',
                body: raw['body']?.toString() ?? raw['content']?.toString() ?? '',
                timestamp: parseServerTimestamp(
                  raw['sentDate'] ?? raw['timestamp'],
                ),
                attachments: parseAttachments(raw['attachmentsJson'] ?? raw['attachments']),
              ))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('[GROUP_BROADCASTS_ERROR]');
      return [];
    }
  }

  // ── 1.9 Manage Group Settings ──────────────────────────────────────────────

  /// POST /api/chat/{id}/leave
  static Future<void> leaveGroup(dynamic chatId) async {
    if (kDebugMode) debugPrint('[GROUP_LEAVE]');
    await ApiClient.post('/api/chat/$chatId/leave');
    if (kDebugMode) debugPrint('[GROUP_LEAVE]');
  }

  /// DELETE /api/chat/{id}
  static Future<void> deleteGroup(dynamic chatId) async {
    if (kDebugMode) debugPrint('[GROUP_DELETE]');
    await ApiClient.delete('/api/chat/$chatId');
    if (kDebugMode) debugPrint('[GROUP_DELETE]');
  }

  /// PATCH /api/chat/{id}/name
  /// Body: { "name": "New Name" }
  static Future<void> renameGroup(dynamic chatId, String newName) async {
    if (kDebugMode) debugPrint('[GROUP_RENAME]');
    await ApiClient.patch('/api/chat/$chatId/name', body: {'name': newName});
    if (kDebugMode) debugPrint('[GROUP_RENAME]');
  }

  // ── Parsing Helper ─────────────────────────────────────────────────────────

  static ColabGroup _parseGroup(Map<String, dynamic> raw) {
    final id = raw['id']?.toString() ?? raw['chatId']?.toString() ?? raw['_id']?.toString() ?? '';
    final name = raw['name']?.toString() ?? raw['groupName']?.toString() ?? 'Unnamed Group';
    final type = raw['type']?.toString() ?? raw['chatType']?.toString() ?? 'GROUP';
    final creatorEmail = raw['creatorEmail']?.toString() ?? raw['inviterEmail']?.toString() ?? '';
    final lastMessage = raw['lastMessage']?.toString() ?? '';
    final lastMessageTime = raw['lastMessageTime']?.toString() ?? '';
    final unreadCount = (raw['unreadCount'] is num) ? (raw['unreadCount'] as num).toInt() : 0;

    List<String> memberEmails = [];
    if (raw['memberEmails'] is List) {
      memberEmails = (raw['memberEmails'] as List).map((e) => e.toString()).toList();
    } else if (raw['members'] is List) {
      memberEmails = (raw['members'] as List).map((e) {
        if (e is Map) return e['email']?.toString() ?? e.toString();
        return e.toString();
      }).toList();
    }

    final isStarred = raw['isStarred'] == true ||
        raw['starred'] == true ||
        raw['is_starred'] == true;
    final isArchived = raw['isArchived'] == true ||
        raw['archived'] == true ||
        raw['is_archived'] == true;

    return ColabGroup(
      id: id,
      name: name,
      desc: raw['description']?.toString() ?? '',
      type: type,
      members: memberEmails,
      activeCount: memberEmails.length,
      unread: unreadCount > 0,
      unreadCount: unreadCount,
      lastMessage: lastMessage,
      lastMessageTime: lastMessageTime,
      creatorEmail: creatorEmail,
      isStarred: isStarred,
      isArchived: isArchived,
    );
  }
}
