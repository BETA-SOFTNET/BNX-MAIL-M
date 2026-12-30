import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/email_model.dart';
import '../models/attachment_model.dart';
import 'repositories/mail_repository.dart';
import 'repositories/label_repository.dart';
import '../models/label_model.dart';
import '../core/network/account_switch_coordinator.dart';
import '../core/network/local_cache_service.dart';
import '../core/network/token_service.dart';
import '../core/notifications/notification_service.dart';
import '../core/notifications/notification_model.dart';
import '../core/network/api_exception.dart';

// ── State ─────────────────────────────────────────────────────────────────────

class EmailState {
  final List<EmailModel> emails;
  final bool isLoading;
  final String? error;
  final Set<String> loadedFolders;

  const EmailState({
    this.emails = const [],
    this.isLoading = false,
    this.error,
    this.loadedFolders = const {},
  });

  EmailState copyWith({
    List<EmailModel>? emails,
    bool? isLoading,
    String? error,
    Set<String>? loadedFolders,
  }) => EmailState(
    emails: emails ?? this.emails,
    isLoading: isLoading ?? this.isLoading,
    error: error, // null clears the error
    loadedFolders: loadedFolders ?? this.loadedFolders,
  );
}

// ── Notifier ──────────────────────────────────────────────────────────────────

class EmailNotifier extends StateNotifier<EmailState> {
  final Map<String, EmailState> _accountCaches = {};
  String _currentAccountId = 'default';
  int _accountRevision = 0;

  EmailNotifier() : super(const EmailState()) {
    _startPolling();
  }

  Timer? _pollingTimer;
  bool _isDispatchingScheduled = false;
  final Set<String> _dispatchingIds = {};
  final Map<String, DateTime> _snoozeGraceKeys = {};
  final Map<String, DateTime> _unsnoozeGraceKeys = {};
  final Map<String, ({bool isRead, DateTime expiresAt})> _readGraceKeys = {};
  final Map<String, ({bool isStarred, DateTime expiresAt})> _starGraceKeys = {};
  static final Set<String> _knownStaleUids = {};
  Future<void>? _inFlightInitialLoad;
  CancelToken? _folderCancelToken;

  bool _hasActiveGrace(Map<String, DateTime> map, EmailModel e) {
    final now = DateTime.now();
    map.removeWhere((_, exp) => !exp.isAfter(now));
    return map.containsKey(e.canonicalKey) ||
        map.containsKey(MailRepository.cleanUid(e.id));
  }

  bool _effectiveIsRead(EmailModel e, bool serverIsRead) {
    final now = DateTime.now();
    _readGraceKeys.removeWhere((_, entry) => !entry.expiresAt.isAfter(now));
    final grace =
        _readGraceKeys[e.canonicalKey] ??
        _readGraceKeys[MailRepository.cleanUid(e.id)];
    return grace != null ? grace.isRead : serverIsRead;
  }

  bool _effectiveIsStarred(EmailModel e, bool fallbackIsStarred) {
    final now = DateTime.now();
    _starGraceKeys.removeWhere((_, entry) => !entry.expiresAt.isAfter(now));
    final grace = _starGraceKeys[e.canonicalKey] ?? _starGraceKeys[e.id];
    return grace != null ? grace.isStarred : fallbackIsStarred;
  }

  void clear() {
    _accountRevision++;
    _pollingTimer?.cancel();
    _folderCancelToken?.cancel('Cleared');
    _folderCancelToken = null;
    _inFlightInitialLoad = null;
    _isSyncing = false;
    _pendingFolderMutation = false;
    _readGraceKeys.clear();
    _starGraceKeys.clear();
    _knownStaleUids.clear();
    _currentAccountId = 'default';
    state = const EmailState();
    _accountCaches.clear();
    MailRepository.serverFolderCounts.clear();
    unawaited(LocalCacheService.instance.clear());
  }

  /// Immediately cancels Account A's in-flight requests and clears in-memory
  /// email state so the UI stays in a clean skeleton shimmer with zero flash of
  /// stale emails during an account switch.
  void beginAccountSwitch(String accountId, {CancelToken? cancelToken}) {
    final cleanId = accountId.trim().toLowerCase();
    _accountRevision++;
    _pollingTimer?.cancel();
    MailRepository.serverFolderCounts.clear();
    _folderCancelToken?.cancel('Account switched');
    _folderCancelToken = cancelToken ?? CancelToken();
    _inFlightInitialLoad = null;
    _isSyncing = false;
    _pendingFolderMutation = false;
    _readGraceKeys.clear();
    _starGraceKeys.clear();
    _knownStaleUids.clear();
    // Never overwrite a valid cached account snapshot with an empty loading
    // state during rapid back-and-forth switching (e.g. A -> B -> C).
    if (_currentAccountId.isNotEmpty &&
        _currentAccountId != 'default' &&
        !state.isLoading &&
        state.emails.isNotEmpty) {
      _accountCaches[_currentAccountId] = state;
    }
    _currentAccountId = cleanId;
    state = const EmailState(isLoading: true);
  }

  /// Step 5A of atomic account switching: fetches only Primary Inbox
  /// (`limit=30`) first to unlock the skeleton quickly, then kicks off
  /// secondary folder hydration and polling in the background.
  Future<void> loadPrimaryInboxForSwitch(
    String accountId, {
    int? switchEpoch,
    CancelToken? cancelToken,
    String? tempToken,
  }) async {
    final cleanId = accountId.trim().toLowerCase();
    if (_currentAccountId != cleanId) {
      beginAccountSwitch(cleanId, cancelToken: cancelToken);
    } else if (cancelToken != null) {
      _folderCancelToken = cancelToken;
    }
    final revision = _accountRevision;
    final token = cancelToken ?? (_folderCancelToken ??= CancelToken());

    bool isCurrent() {
      if (!mounted || revision != _accountRevision || _currentAccountId != cleanId) {
        return false;
      }
      if (switchEpoch != null &&
          !AccountSwitchCoordinator.instance.isCurrent(switchEpoch, cleanId)) {
        return false;
      }
      return true;
    }

    try {
      final fastInboxList = await MailRepository.fetchFolder(
        'Inbox',
        limit: 30,
        expandPagination: false,
        cancelToken: token,
        expectedAccountEmail: cleanId,
        switchEpoch: switchEpoch,
        tempToken: tempToken,
      ).timeout(const Duration(seconds: 12));
      if (!isCurrent()) return;

      await _mergeInbox(fastInboxList, revision: revision);
      if (!isCurrent()) return;

      state = state.copyWith(isLoading: false, error: null);
      _startPolling();

      // Step 5B background wave hydration (small batches of 2), passing the
      // switch epoch's CancelToken and pinned token so superseding switches
      // immediately abort pending background waves from earlier accounts.
      const remainingFolders = [
        'Unread',
        'Important',
        'Sent',
        'Draft',
        'Starred',
        'Archive',
        'Spam',
        'Trash',
        'Snoozed',
        'Scheduled',
      ];
      unawaited(() async {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!isCurrent()) return;
        for (int i = 0; i < remainingFolders.length; i += 2) {
          if (!isCurrent()) return;
          final end = (i + 2 <= remainingFolders.length)
              ? i + 2
              : remainingFolders.length;
          await Future.wait(
            remainingFolders.sublist(i, end).map((folderName) async {
              if (!isCurrent()) return;
              try {
                final list = await MailRepository.fetchFolder(
                  folderName,
                  limit: 50,
                  expandPagination: false,
                  cancelToken: token,
                  expectedAccountEmail: cleanId,
                  switchEpoch: switchEpoch,
                  tempToken: tempToken,
                );
                if (!isCurrent()) return;
                if (list.isNotEmpty) {
                  _mergeFolderResults(folderName, list);
                }
              } catch (_) {}
            }),
          );
          if (!isCurrent()) return;
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
      }());
    } catch (e) {
      if (!isCurrent()) return;
      if (e is ApiException && (e.isStale || e.suppressToast)) {
        state = state.copyWith(isLoading: false);
        return;
      }
      state = state.copyWith(isLoading: false, error: _friendlyError(e));
    }
  }

  Future<void> switchAccountContext(String accountId) async {
    final cleanId = accountId.trim().toLowerCase();
    _accountRevision++;
    MailRepository.serverFolderCounts.clear();
    _folderCancelToken?.cancel('Account switched');
    _folderCancelToken = null;
    _inFlightInitialLoad = null;
    _isSyncing = false;
    _pendingFolderMutation = false;
    _readGraceKeys.clear();
    _starGraceKeys.clear();
    _knownStaleUids.clear();
    if (_currentAccountId.isNotEmpty && _currentAccountId != 'default') {
      _accountCaches[_currentAccountId] = state;
    }
    _currentAccountId = cleanId;
    if (_accountCaches.containsKey(cleanId)) {
      state = _accountCaches[cleanId]!;
      initialLoad(background: true);
    } else {
      state = const EmailState(isLoading: true);
      initialLoad();
    }
  }

  // ── Initial load (called right after successful login) ──────────────────

  /// Fetches all folders in parallel so sidebar badge counts work.
  /// Fetches Inbox immediately so user sees Primary Inbox in <150ms, then hydrates remaining folders in background.
  Future<void> initialLoad({bool background = false}) {
    final active = _inFlightInitialLoad;
    if (active != null) return active;
    final future = _initialLoadImpl(background: background).whenComplete(() {
      _inFlightInitialLoad = null;
    });
    _inFlightInitialLoad = future;
    return future;
  }

  Future<void> _initialLoadImpl({bool background = false}) async {
    final revision = _accountRevision;
    // Cold-start guard: never hit protected mail endpoints until the user
    // session (access token + email) has resolved.
    if (!await TokenService.hasActiveSession()) return;
    if (!mounted || revision != _accountRevision) return;
    final accountEmail = (await TokenService.getUserEmail() ?? '').trim().toLowerCase();
    if (!mounted || revision != _accountRevision) return;
    if (_currentAccountId == 'default' && accountEmail.isNotEmpty) {
      _currentAccountId = accountEmail;
    }

    // Cache-first cold start: show the last known Inbox immediately (offline
    // safe), then let the normal network fetch refresh/merge into the same state.
    bool cacheHydrated = false;
    if (state.emails.isEmpty) {
      final cachedRaw = await LocalCacheService.instance.readRawFolder(
        accountEmail,
        'Inbox',
      );
      if (!mounted || revision != _accountRevision) return;
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        final cachedList = await MailRepository.parseEmailsFromRawAsync(
          cachedRaw,
          'Inbox',
          accountEmail: accountEmail,
        );
        if (!mounted || revision != _accountRevision) return;
        if (cachedList.isNotEmpty) {
          await _mergeInbox(cachedList, revision: revision);
          if (!mounted || revision != _accountRevision) return;
          cacheHydrated = true;
        }
      }
    }

    // Do not show a blocking spinner when cached emails are already on screen.
    if (!background && !cacheHydrated) {
      state = state.copyWith(isLoading: true, error: null);
    }
    try {
      print('[FAST LOAD] Fetching first 30 Primary Inbox emails...');
      final fastInboxList = await MailRepository.fetchFolder(
        'Inbox',
        limit: 30,
        expandPagination: false,
      ).catchError((_) => <EmailModel>[]);
      if (!mounted || revision != _accountRevision) return;

      await _mergeInbox(fastInboxList, revision: revision);
      if (!mounted || revision != _accountRevision) return;

      print(
        '[FAST LOAD] Primary Inbox rendered (${fastInboxList.length} emails). Hydrating full Inbox & secondary folders in background...',
      );

      // Hydrate remaining folders (and full Inbox if >30) in small waves of 2
      // so they do not saturate the mobile connection while Inbox & Casbox load.
      const remainingFolders = [
        'Inbox',
        'Unread',
        'Important',
        'Sent',
        'Draft',
        'Starred',
        'Archive',
        'Spam',
        'Trash',
        'Snoozed',
        'Scheduled',
      ];

      Future<void> hydrateWave(List<String> folders) async {
        if (!mounted || revision != _accountRevision) return;
        await Future.wait(
          folders.map((folderName) async {
            if (!mounted || revision != _accountRevision) return;
            try {
              final list = await MailRepository.fetchFolder(
                folderName,
                limit: 50,
                expandPagination: false,
              );
              if (!mounted || revision != _accountRevision) return;
              if (list.isNotEmpty) {
                _mergeFolderResults(folderName, list);
              }
            } catch (_) {}
          }),
        );
      }

      unawaited(() async {
        // Give Casbox & Profile a short head start before hydrating secondary
        // mail folders in small batches of 2 so mobile bandwidth isn't choked.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (!mounted || revision != _accountRevision) return;
        for (int i = 0; i < remainingFolders.length; i += 2) {
          if (!mounted || revision != _accountRevision) return;
          final end = (i + 2 <= remainingFolders.length)
              ? i + 2
              : remainingFolders.length;
          await hydrateWave(remainingFolders.sublist(i, end));
          if (!mounted || revision != _accountRevision) return;
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        print('[FAST LOAD] All secondary folders hydrated successfully.');
      }());

      _startPolling();
    } catch (e) {
      print('[INITIAL LOAD ERROR] $e');
      state = state.copyWith(isLoading: false);
    }
  }

  /// Merges an Inbox result (live or disk-cached) into the current state.
  Future<void> _mergeInbox(List<EmailModel> inboxList, {int? revision}) async {
    if (!mounted || (revision != null && revision != _accountRevision)) return;
    final merged = <String, EmailModel>{};
    for (final e in state.emails) {
      merged[e.canonicalKey] = e;
    }
    for (final e in inboxList) {
      final key = e.canonicalKey;
      if (merged.containsKey(key)) {
        final existing = merged[key]!;
        final updatedFolders = existing.memberOfFolders.union(
          e.memberOfFolders.isEmpty ? {'Inbox'} : e.memberOfFolders,
        );
        merged[key] = e.copyWith(memberOfFolders: updatedFolders);
      } else {
        merged[key] = e.copyWith(
          memberOfFolders: e.memberOfFolders.isEmpty
              ? {'Inbox'}
              : e.memberOfFolders,
        );
      }
    }

    final savedLabelsMap = await TokenService.getAssignedEmailLabels(
      _currentAccountId != 'default' ? _currentAccountId : null,
    );
    if (!mounted || (revision != null && revision != _accountRevision)) return;
    if (savedLabelsMap.isNotEmpty) {
      for (final entry in merged.entries) {
        final e = entry.value;
        final stored =
            savedLabelsMap[e.id] ??
            (e.messageId != null ? savedLabelsMap[e.messageId] : null);
        if (stored != null && stored.isNotEmpty) {
          final combined = Set<String>.from(e.labels)..addAll(stored);
          merged[entry.key] = e.copyWith(labels: combined.toList());
        }
      }
    }

    // Render Primary Inbox IMMEDIATELY!
    state = state.copyWith(
      emails: merged.values.toList()
        ..sort((a, b) => b.date.compareTo(a.date)),
      isLoading: false,
      loadedFolders: {'Inbox'},
    );
  }

  void _mergeFolderResults(String folderName, List<EmailModel> folderList) {
    final merged = <String, EmailModel>{};
    for (final e in state.emails) {
      merged[e.canonicalKey] = e;
    }

    if (folderName == 'Important') {
      _reconcileImportantFolder(merged, folderList);
    }

    for (final e in folderList) {
      final key = e.canonicalKey;
      if (merged.containsKey(key)) {
        final existing = merged[key]!;
        final bool isArchivedInState =
            existing.isArchive || existing.memberOfFolders.contains('Archive');
        final updatedFolders = existing.memberOfFolders.union(
          e.memberOfFolders.isEmpty ? {folderName} : e.memberOfFolders,
        );
        if (isArchivedInState) {
          updatedFolders.remove('Inbox');
        }

        final bool isNowStarred = _effectiveIsStarred(
          existing,
          existing.isStarred || e.isStarred || folderName == 'Starred',
        );
        if (isNowStarred) {
          updatedFolders.add('Starred');
        } else {
          updatedFolders.remove('Starred');
        }

        final bool isSnoozedNow =
            !_hasActiveGrace(_unsnoozeGraceKeys, existing) &&
            (existing.isSnoozed ||
                e.isSnoozed ||
                folderName == 'Snoozed' ||
                _hasActiveGrace(_snoozeGraceKeys, existing));
        if (isSnoozedNow) {
          updatedFolders.add('Snoozed');
          updatedFolders.remove('Inbox');
        }

        merged[key] = existing.copyWith(
          body: e.body.isNotEmpty ? e.body : existing.body,
          htmlBody: e.htmlBody.isNotEmpty ? e.htmlBody : existing.htmlBody,
          isStarred: isNowStarred,
          isSnoozed: isSnoozedNow,
          snoozeUntil: isSnoozedNow ? (e.snoozeUntil ?? existing.snoozeUntil) : null,
          isScheduled:
              existing.isScheduled ||
              e.isScheduled ||
              folderName == 'Scheduled',
          cc: e.cc.isNotEmpty ? e.cc : existing.cc,
          bcc: e.bcc.isNotEmpty ? e.bcc : existing.bcc,
          labels: (existing.labels.toSet()..addAll(e.labels)).toList(),
          isSent: existing.isSent || (folderName == 'Sent' || e.isSent),
          isDraft: existing.isDraft || (folderName == 'Draft' || e.isDraft),
          isTrash: existing.isTrash || (folderName == 'Trash' || e.isTrash),
          isArchive:
              isArchivedInState || (folderName == 'Archive' || e.isArchive),
          isSpam: existing.isSpam || (folderName == 'Spam' || e.isSpam),
          memberOfFolders: updatedFolders,
        );
      } else {
        merged[key] = e.copyWith(
          memberOfFolders: e.memberOfFolders.isEmpty
              ? {folderName}
              : e.memberOfFolders,
        );
      }
    }

    _deduplicateDrafts(merged);
    _deduplicateSent(merged);

    final updatedLoaded = Set<String>.from(state.loadedFolders)
      ..add(folderName);
    state = state.copyWith(
      emails: merged.values.toList()..sort((a, b) => b.date.compareTo(a.date)),
      loadedFolders: updatedLoaded,
    );
  }

  // ── Periodic automatic Inbox & Scheduled Email synchronization ───────────

  bool _isSyncing = false;

  /// Set by any local folder mutation (archive/unarchive/trash/restore/spam/...)
  /// so the next auto-sync performs a full reconciliation instead of skipping
  /// the state rebuild when only folder membership changed on the server.
  bool _pendingFolderMutation = false;

  void _markFolderMutationPending() {
    _pendingFolderMutation = true;
  }

  void _startPolling() {
    _pollingTimer?.cancel();
    // Synchronize inbox & auto-dispatch due scheduled mails every 30 seconds
    _pollingTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      syncInbox();
      checkAndDispatchScheduledMails();
    });
  }

  /// Automatic background Inbox synchronization.
  /// Runs without modifying UI loading state or interrupting user interaction.
  Future<void> syncInbox() async {
    if (_isSyncing) {
      print(
        '[AUTO-SYNC] Previous sync cycle still running. Skipping to prevent race conditions.',
      );
      return;
    }

    final revision = _accountRevision;
    _isSyncing = true;
    try {
      final fetched = await MailRepository.fetchFolder(
        'Inbox',
        limit: 50,
        expandPagination: false,
      );
      if (!mounted || revision != _accountRevision) return;
      if (fetched.isEmpty) {
        return;
      }

      // A recent folder mutation means the server may have moved an existing
      // email into/out of Inbox without changing any of the fields we normally
      // diff (date/read/star/snooze). Force a full reconciliation once.
      final bool forceRebuild = _pendingFolderMutation;
      _pendingFolderMutation = false;

      bool hasChanges = false;
      final merged = <String, EmailModel>{};
      for (final e in state.emails) {
        merged[e.canonicalKey] = e;
      }

      final now = DateTime.now();

      for (final e in fetched) {
        final key = e.canonicalKey;
        if (merged.containsKey(key)) {
          final existing = merged[key]!;
          final DateTime effectiveDate =
              (e.isDateFallback && !existing.isDateFallback)
              ? existing.date
              : e.date;

          final bool effectiveRead = _effectiveIsRead(e, e.isRead);
          final bool dateChanged = effectiveDate != existing.date;
          final bool readChanged = effectiveRead != existing.isRead;
          final bool starredChanged =
              _effectiveIsStarred(
                existing,
                existing.isStarred || e.isStarred,
              ) !=
              existing.isStarred;

          final bool inSnoozeGrace = _hasActiveGrace(_snoozeGraceKeys, existing);
          final bool inUnsnoozeGrace =
              _hasActiveGrace(_unsnoozeGraceKeys, existing);
          final bool isNowSnoozed = inUnsnoozeGrace
              ? false
              : (inSnoozeGrace || existing.isSnoozed || e.isSnoozed);

          // The server just returned this email from Inbox: any stale
          // Archive/Trash/Spam tag in local state must be cleared, otherwise
          // the email stays invisible in Inbox and the auto-sync diff sees
          // "no changes" forever.
          final bool wasOutsideInbox =
              existing.isArchive ||
              existing.isTrash ||
              existing.isSpam ||
              !existing.memberOfFolders.contains('Inbox');
          final syncedFolders = Set<String>.from(existing.memberOfFolders);
          if (!isNowSnoozed) {
            syncedFolders.add('Inbox');
            syncedFolders.remove('Archive');
            syncedFolders.remove('Trash');
            syncedFolders.remove('Spam');
          } else {
            syncedFolders.add('Snoozed');
            syncedFolders.remove('Inbox');
          }
          final bool folderChanged = wasOutsideInbox && !isNowSnoozed;

          // UID can change when an email moves folders (e.g. Archive id 11 ->
          // Inbox uid 7). Keep the server's current UID for future API calls.
          final bool uidChanged =
              (wasOutsideInbox || forceRebuild) &&
              e.id.isNotEmpty &&
              e.id != existing.id;

          if (dateChanged ||
              readChanged ||
              starredChanged ||
              folderChanged ||
              uidChanged ||
              forceRebuild ||
              isNowSnoozed != existing.isSnoozed) {
            hasChanges = true;
            if (dateChanged) {
              print(
                '[SYNC DIAGNOSTIC] Email timestamp updated for ID ${e.id}: '
                'OldDate=${existing.date.toIso8601String()}, '
                'NewDate=${e.date.toIso8601String()}, '
                'Fallback=${e.isDateFallback}, CurrentLocalTime=${now.toIso8601String()}',
              );
            }
            if (folderChanged || uidChanged) {
              print(
                '[AUTO-SYNC] Reconciled folder/UID for ID ${existing.id} -> ${e.id}: '
                'wasOutsideInbox=$wasOutsideInbox, uidChanged=$uidChanged',
              );
            }
            merged[key] = existing.copyWith(
              id: uidChanged ? e.id : existing.id,
              isStarred: _effectiveIsStarred(
                existing,
                existing.isStarred || e.isStarred,
              ),
              isRead: effectiveRead,
              isSnoozed: isNowSnoozed,
              snoozeUntil: isNowSnoozed ? (existing.snoozeUntil ?? e.snoozeUntil) : null,
              isArchive: isNowSnoozed ? existing.isArchive : false,
              isTrash: isNowSnoozed ? existing.isTrash : false,
              isSpam: isNowSnoozed ? existing.isSpam : false,
              memberOfFolders: syncedFolders,
              date: effectiveDate,
              isDateFallback: e.isDateFallback && existing.isDateFallback,
            );
          }
        } else {
          // New incoming email!
          hasChanges = true;
          print(
            '[SYNC DIAGNOSTIC] New Email Synced! ID: ${e.id}, Subject: "${e.subject}", '
            'Sender: "${e.senderEmail}", ServerDate: ${e.date.toIso8601String()}, '
            'IsDateFallback: ${e.isDateFallback}, LocalDeviceTime: ${now.toIso8601String()}',
          );
          merged[key] = e;

          // Trigger System Notification pop-up for newly synced emails
          if (!e.isSent) {
            NotificationService.instance.showNotification(
              NotificationEvent(
                type: 'new_email',
                emailId: e.id,
                senderName: e.senderName.isNotEmpty
                    ? e.senderName
                    : e.senderEmail,
                senderEmail: e.senderEmail,
                subject: e.subject.isNotEmpty ? e.subject : 'New Email',
                preview: e.body.isNotEmpty
                    ? e.body
                    : 'You have received a new email.',
                timestamp: e.date,
              ),
            );
          }
        }
      }

      if (hasChanges) {
        final sortedList = merged.values.toList()
          ..sort((a, b) => b.date.compareTo(a.date));
        state = state.copyWith(emails: sortedList);
        print(
          '[AUTO-SYNC] State updated smoothly with new/updated emails. Total count: ${sortedList.length}',
        );
      } else {
        print(
          '[AUTO-SYNC] No new emails or field changes detected. Skipping state rebuild.',
        );
      }
    } catch (e) {
      print('[AUTO-SYNC ERROR] Silent background sync failure: $e');
    } finally {
      _isSyncing = false;
    }
  }

  // ── Load a specific folder (lazy) ───────────────────────────────────────

  void _reconcileDraftFolder(
    Map<String, EmailModel> merged,
    List<EmailModel> fetched,
  ) {
    final fetchedKeys = fetched.map((e) => e.canonicalKey).toSet();
    final idsToRemove = <String>[];
    for (final entry in merged.entries) {
      if (!fetchedKeys.contains(entry.key)) {
        final e = entry.value;
        if (e.isDraft || e.memberOfFolders.contains('Draft')) {
          final newFolders = Set<String>.from(e.memberOfFolders)
            ..remove('Draft');
          if (newFolders.isEmpty) {
            idsToRemove.add(entry.key);
          } else {
            merged[entry.key] = e.copyWith(
              isDraft: false,
              memberOfFolders: newFolders,
            );
          }
        }
      }
    }
    for (final key in idsToRemove) {
      merged.remove(key);
    }
  }

  void _reconcileImportantFolder(
    Map<String, EmailModel> merged,
    List<EmailModel> fetched,
  ) {
    final fetchedKeys = fetched.map((e) => e.canonicalKey).toSet();
    for (final entry in merged.entries) {
      if (!fetchedKeys.contains(entry.key)) {
        final e = entry.value;
        if (e.memberOfFolders.contains('Important')) {
          final newFolders = Set<String>.from(e.memberOfFolders)
            ..remove('Important');
          merged[entry.key] = e.copyWith(memberOfFolders: newFolders);
        }
      }
    }
  }

  void _reconcileUnreadFolder(
    Map<String, EmailModel> merged,
    List<EmailModel> fetched,
  ) {
    final fetchedKeys = fetched.map((e) => e.canonicalKey).toSet();
    for (final entry in merged.entries) {
      if (!fetchedKeys.contains(entry.key)) {
        final e = entry.value;
        final effectiveRead = _effectiveIsRead(e, true);
        if (!e.isRead && effectiveRead) {
          final newFolders = Set<String>.from(e.memberOfFolders)
            ..remove('Unread');
          merged[entry.key] = e.copyWith(
            isRead: true,
            memberOfFolders: newFolders,
          );
        }
      }
    }
  }

  Future<void> loadFolder(String folder, {bool background = false}) async {
    if (MailRepository.nonMailFolders.contains(folder)) return;
    if (folder == 'Storage') return;
    if (folder != 'Unread' &&
        state.loadedFolders.contains(folder) &&
        !background) {
      return;
    }
    if (state.isLoading && !background) return;

    final revision = _accountRevision;
    if (!background) {
      _folderCancelToken?.cancel('Switched folder to $folder');
      _folderCancelToken = CancelToken();
      state = state.copyWith(isLoading: true, error: null);
    }
    try {
      final fetched = await MailRepository.fetchFolder(
        folder,
        limit: 100,
        expandPagination: false,
        cancelToken: background ? null : _folderCancelToken,
      );
      if (!mounted || revision != _accountRevision) return;
      final merged = <String, EmailModel>{};
      for (final e in state.emails) {
        merged[e.canonicalKey] = e;
      }

      if (folder == 'Starred') {
        // Authoritative Starred list: clear stale isStarred for emails not returned by server
        // (respecting active optimistic star/unstar grace windows).
        final fetchedKeys = fetched.map((e) => e.canonicalKey).toSet();
        for (final entry in merged.entries) {
          if (!fetchedKeys.contains(entry.key)) {
            final e = entry.value;
            final desired = _effectiveIsStarred(e, false);
            if (!desired &&
                (e.isStarred || e.memberOfFolders.contains('Starred'))) {
              final newFolders = Set<String>.from(e.memberOfFolders)
                ..remove('Starred');
              merged[entry.key] = e.copyWith(
                isStarred: false,
                memberOfFolders: newFolders,
              );
            }
          }
        }
      } else if (folder == 'Snoozed') {
        _clearStaleSnoozedEntries(merged, fetched);
      } else if (folder == 'Unread') {
        _reconcileUnreadFolder(merged, fetched);
      } else if (folder == 'Important') {
        _reconcileImportantFolder(merged, fetched);
      } else if (folder == 'Draft') {
        _reconcileDraftFolder(merged, fetched);
      }

      final Set<String> seenBatchKeys = {};
      for (final e in fetched) {
        if (_knownStaleUids.contains(MailRepository.cleanUid(e.id))) {
          if (kDebugMode && folder == 'Important') {
            print(
              '[IMPORTANT MERGE EXCLUDED] reason=staleUid id=${e.id} subject="${e.subject}"',
            );
          }
          continue;
        }
        final key = e.canonicalKey;
        if (!seenBatchKeys.add(key) && kDebugMode && folder == 'Important') {
          print(
            '[IMPORTANT MERGE EXCLUDED] reason=duplicateCanonicalKey key="$key" id=${e.id} subject="${e.subject}"',
          );
        }
        if (merged.containsKey(key)) {
          final existing = merged[key]!;
          final DateTime effectiveDate =
              (e.isDateFallback && !existing.isDateFallback)
              ? existing.date
              : e.date;
          final updatedFolders = existing.memberOfFolders.union(
            e.memberOfFolders.isEmpty ? {folder} : e.memberOfFolders,
          );
          final bool isNowStarred = _effectiveIsStarred(
            existing,
            folder == 'Starred' ? true : (existing.isStarred || e.isStarred),
          );
          if (isNowStarred) {
            updatedFolders.add('Starred');
          } else {
            updatedFolders.remove('Starred');
          }
          final bool isNowSnoozed = _resolveMergedSnoozeState(
            folder: folder,
            existing: existing,
            incoming: e,
            updatedFolders: updatedFolders,
          );
          merged[key] = existing.copyWith(
            isStarred: isNowStarred,
            isSnoozed: isNowSnoozed,
            snoozeUntil: isNowSnoozed ? (e.snoozeUntil ?? existing.snoozeUntil) : null,
            isScheduled: existing.isScheduled || e.isScheduled,
            cc: e.cc.isNotEmpty ? e.cc : existing.cc,
            bcc: e.bcc.isNotEmpty ? e.bcc : existing.bcc,
            labels: (existing.labels.toSet()..addAll(e.labels)).toList(),
            isSent: folder == 'Sent' ? true : existing.isSent,
            isDraft: folder == 'Draft' ? true : existing.isDraft,
            isTrash: folder == 'Trash' ? true : existing.isTrash,
            isArchive: folder == 'Archive' ? true : existing.isArchive,
            isSpam: folder == 'Spam' ? true : existing.isSpam,
            date: effectiveDate,
            isDateFallback: e.isDateFallback && existing.isDateFallback,
            isRead: _effectiveIsRead(e, e.isRead),
            memberOfFolders: updatedFolders,
          );
        } else {
          merged[key] = e.copyWith(
            memberOfFolders: e.memberOfFolders.isEmpty
                ? {folder}
                : e.memberOfFolders,
          );
        }
      }
      _deduplicateDrafts(merged);
      final updated = Set<String>.from(state.loadedFolders)..add(folder);
      state = state.copyWith(
        emails: merged.values.toList()
          ..sort((a, b) => b.date.compareTo(a.date)),
        isLoading: false,
        loadedFolders: updated,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: _friendlyError(e));
    }
  }

  /// Force-reloads a folder, bypassing the cache guard.
  Future<void> forceRefreshFolder(
    String folder, {
    bool throwOnError = false,
  }) async {
    if (MailRepository.nonMailFolders.contains(folder)) return;
    if (folder == 'Storage') return;
    final revision = _accountRevision;
    try {
      _folderCancelToken?.cancel('Refreshing folder $folder');
      _folderCancelToken = CancelToken();
      final fetched = await MailRepository.fetchFolder(
        folder,
        limit: 100,
        expandPagination: false,
        cancelToken: _folderCancelToken,
      );
      if (!mounted || revision != _accountRevision) return;
      final merged = <String, EmailModel>{};

      // Keep all existing emails in state to preserve multi-folder tags
      for (final e in state.emails) {
        merged[e.canonicalKey] = e;
      }

      if (folder == 'Starred') {
        // Authoritative Starred list: clear stale isStarred for emails not returned by server
        // (respecting active optimistic star/unstar grace windows).
        final fetchedKeys = fetched.map((e) => e.canonicalKey).toSet();
        for (final entry in merged.entries) {
          if (!fetchedKeys.contains(entry.key)) {
            final e = entry.value;
            final desired = _effectiveIsStarred(e, false);
            if (!desired &&
                (e.isStarred || e.memberOfFolders.contains('Starred'))) {
              final newFolders = Set<String>.from(e.memberOfFolders)
                ..remove('Starred');
              merged[entry.key] = e.copyWith(
                isStarred: false,
                memberOfFolders: newFolders,
              );
            }
          }
        }
      } else if (folder == 'Snoozed') {
        _clearStaleSnoozedEntries(merged, fetched);
      } else if (folder == 'Unread') {
        _reconcileUnreadFolder(merged, fetched);
      } else if (folder == 'Important') {
        _reconcileImportantFolder(merged, fetched);
      } else if (folder == 'Draft') {
        _reconcileDraftFolder(merged, fetched);
      }

      // Add/merge freshly fetched emails (track excluded/duplicate items for Important)
      final Set<String> seenBatchKeys = {};
      for (final e in fetched) {
        if (_knownStaleUids.contains(MailRepository.cleanUid(e.id))) {
          if (kDebugMode && folder == 'Important') {
            print(
              '[IMPORTANT MERGE EXCLUDED] reason=staleUid id=${e.id} subject="${e.subject}"',
            );
          }
          continue;
        }
        final key = e.canonicalKey;
        if (!seenBatchKeys.add(key) && kDebugMode && folder == 'Important') {
          print(
            '[IMPORTANT MERGE EXCLUDED] reason=duplicateCanonicalKey key="$key" id=${e.id} subject="${e.subject}"',
          );
        }
        if (merged.containsKey(key)) {
          final existing = merged[key]!;
          final DateTime effectiveDate =
              (e.isDateFallback && !existing.isDateFallback)
              ? existing.date
              : e.date;

          final updatedFolders = existing.memberOfFolders.union(
            e.memberOfFolders.isEmpty ? {folder} : e.memberOfFolders,
          );
          final bool isNowStarred = _effectiveIsStarred(
            existing,
            folder == 'Starred' ? true : (existing.isStarred || e.isStarred),
          );
          if (isNowStarred) {
            updatedFolders.add('Starred');
          } else {
            updatedFolders.remove('Starred');
          }
          final bool isNowSnoozed = _resolveMergedSnoozeState(
            folder: folder,
            existing: existing,
            incoming: e,
            updatedFolders: updatedFolders,
          );
          // The server is authoritative on a forced refresh. IMAP UIDs are
          // mailbox-scoped, so the same message can have a different id in the
          // folder we just fetched (e.g. Archive id 11 -> Inbox uid 7). Keep the
          // freshly fetched id so later API calls target the correct folder.
          final String effectiveId =
              e.id.isNotEmpty && e.id != existing.id ? e.id : existing.id;
          merged[key] = existing.copyWith(
            id: effectiveId,
            isStarred: isNowStarred,
            isSnoozed: isNowSnoozed,
            snoozeUntil: isNowSnoozed ? (e.snoozeUntil ?? existing.snoozeUntil) : null,
            isScheduled: existing.isScheduled || e.isScheduled,
            cc: e.cc.isNotEmpty ? e.cc : existing.cc,
            bcc: e.bcc.isNotEmpty ? e.bcc : existing.bcc,
            labels: (existing.labels.toSet()..addAll(e.labels)).toList(),
            isSent: existing.isSent || e.isSent || folder == 'Sent',
            isDraft: existing.isDraft || e.isDraft || folder == 'Draft',
            isTrash: existing.isTrash || e.isTrash || folder == 'Trash',
            isArchive: existing.isArchive || e.isArchive || folder == 'Archive',
            isSpam: existing.isSpam || e.isSpam || folder == 'Spam',
            date: effectiveDate,
            isDateFallback: e.isDateFallback && existing.isDateFallback,
            isRead: _effectiveIsRead(e, e.isRead),
            memberOfFolders: updatedFolders,
          );
        } else {
          merged[key] = e.copyWith(
            memberOfFolders: e.memberOfFolders.isEmpty
                ? {folder}
                : e.memberOfFolders,
          );
        }
      }

      _deduplicateDrafts(merged);
      _deduplicateSent(merged);
      final updated = Set<String>.from(state.loadedFolders)..add(folder);
      state = state.copyWith(
        emails: merged.values.toList()
          ..sort((a, b) => b.date.compareTo(a.date)),
        loadedFolders: updated,
      );
    } catch (_) {
      if (throwOnError) rethrow;
      // Silent on background refresh
    }
  }

  void _deduplicateDrafts(Map<String, EmailModel> merged) {
    final Set<String> idsToRemove = {};
    final Map<String, EmailModel> seenFingerprints = {};

    for (final email in merged.values) {
      final isDraftCandidate =
          email.isDraft || email.memberOfFolders.contains('Draft');
      if (!isDraftCandidate) continue;

      if (email.isScheduled || email.memberOfFolders.contains('Scheduled')) {
        idsToRemove.add(email.id);
        continue;
      }

      final recipientKey = email.recipient.trim().toLowerCase();
      final subjectKey = email.subject.trim().toLowerCase();
      final bodySnippet = email.body.trim().length > 40
          ? email.body.trim().substring(0, 40).toLowerCase()
          : email.body.trim().toLowerCase();

      final fingerprint = '${recipientKey}_${subjectKey}_$bodySnippet';

      if (seenFingerprints.containsKey(fingerprint)) {
        final existing = seenFingerprints[fingerprint]!;
        if (email.id.startsWith('local_') &&
            !existing.id.startsWith('local_')) {
          idsToRemove.add(email.id);
        } else if (!email.id.startsWith('local_') &&
            existing.id.startsWith('local_')) {
          idsToRemove.add(existing.id);
          seenFingerprints[fingerprint] = email;
        } else {
          if (email.date.isAfter(existing.date)) {
            idsToRemove.add(existing.id);
            seenFingerprints[fingerprint] = email;
          } else {
            idsToRemove.add(email.id);
          }
        }
      } else {
        seenFingerprints[fingerprint] = email;
      }
    }

    for (final id in idsToRemove) {
      merged.remove(id);
    }
  }

  // ── Pull-to-refresh (reload current + important folders) ────────────────

  Future<void> refresh(String currentFolder) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final foldersToRefresh = <String>{
        currentFolder,
        'Inbox',
        'Important',
        'Sent',
        'Draft',
        'Starred',
      };

      final results = await Future.wait(
        foldersToRefresh.map(
          (f) => MailRepository.fetchFolder(
            f,
            limit: f == currentFolder || f == 'Inbox' ? 100 : 50,
            expandPagination: false,
          ),
        ),
      );

      final merged = <String, EmailModel>{};
      // 1. Pre-populate merged map with existing emails to prevent temporary list clearing or timestamp loss
      for (final e in state.emails) {
        merged[e.canonicalKey] = e;
      }

      // 2. Merge freshly fetched emails from server
      for (int i = 0; i < results.length; i++) {
        final folderName = foldersToRefresh.elementAt(i);
        if (folderName == 'Important') {
          _reconcileImportantFolder(merged, results[i]);
        } else if (folderName == 'Draft') {
          _reconcileDraftFolder(merged, results[i]);
        }
        for (final e in results[i]) {
          if (_knownStaleUids.contains(MailRepository.cleanUid(e.id))) continue;
          final key = e.canonicalKey;
          if (merged.containsKey(key)) {
            final existing = merged[key]!;
            final DateTime effectiveDate =
                (e.isDateFallback && !existing.isDateFallback)
                ? existing.date
                : e.date;

            final bool effectiveIsTrash = existing.isTrash || e.isTrash;
            final bool effectiveIsDraft =
                !effectiveIsTrash && (existing.isDraft || e.isDraft);

            final updatedFolders = (existing.memberOfFolders.union(
              e.memberOfFolders.isEmpty ? {folderName} : e.memberOfFolders,
            ));
            if (effectiveIsTrash) {
              updatedFolders.remove('Draft');
              updatedFolders.remove('Inbox');
              updatedFolders.add('Trash');
            }

            merged[key] = existing.copyWith(
              isStarred: _effectiveIsStarred(
                existing,
                existing.isStarred || e.isStarred,
              ),
              isSnoozed: existing.isSnoozed || e.isSnoozed,
              labels: (existing.labels.toSet()..addAll(e.labels)).toList(),
              isSent: existing.isSent || e.isSent,
              isDraft: effectiveIsDraft,
              isTrash: effectiveIsTrash,
              isArchive: existing.isArchive || e.isArchive,
              isSpam: existing.isSpam || e.isSpam,
              date: effectiveDate,
              isDateFallback: e.isDateFallback && existing.isDateFallback,
              isRead: e.isRead,
              memberOfFolders: updatedFolders,
            );
          } else {
            merged[key] = e.copyWith(
              memberOfFolders: e.memberOfFolders.isEmpty
                  ? {folderName}
                  : e.memberOfFolders,
            );
          }
        }
      }

      _deduplicateDrafts(merged);
      _deduplicateSent(merged);

      // Update loadedFolders to include all refreshed
      final updatedFolders = Set<String>.from(state.loadedFolders)
        ..addAll(foldersToRefresh);

      state = state.copyWith(
        emails: merged.values.toList()
          ..sort((a, b) => b.date.compareTo(a.date)),
        isLoading: false,
        loadedFolders: updatedFolders,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: _friendlyError(e));
    }
  }

  // ── Clear all data (on logout) ───────────────────────────────────────────

  void clearAll() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
    state = const EmailState();
  }

  Future<void> toggleEmailLabel(
    String emailId,
    String labelName, {
    List<LabelModel>? allLabels,
    String folder = 'Inbox',
  }) async {
    bool isApplying = false;
    state = state.copyWith(
      emails: state.emails.map((e) {
        if (e.id == emailId) {
          final labels = List<String>.from(e.labels);
          if (labels.any(
            (l) => l.trim().toLowerCase() == labelName.trim().toLowerCase(),
          )) {
            labels.removeWhere(
              (l) => l.trim().toLowerCase() == labelName.trim().toLowerCase(),
            );
            isApplying = false;
          } else {
            labels.add(labelName);
            isApplying = true;
          }
          return e.copyWith(labels: labels);
        }
        return e;
      }).toList(),
    );

    String labelId = labelName;
    List<LabelModel> availableLabels = allLabels ?? [];
    if (availableLabels.isEmpty) {
      availableLabels = await LabelRepository.fetchLabels();
    }
    final foundLabel = availableLabels.firstWhere(
      (l) =>
          l.name.trim().toLowerCase() == labelName.trim().toLowerCase() ||
          l.id == labelName,
      orElse: () => LabelModel(
        id: labelName,
        name: labelName,
        color: const Color(0xFF2563EB),
      ),
    );
    labelId = foundLabel.id;

    if (isApplying) {
      await TokenService.saveAssignedEmailLabel(emailId, labelName);
      await LabelRepository.applyLabel(emailId, labelId, folder: folder);
    } else {
      await TokenService.removeAssignedEmailLabel(emailId, labelName);
      await LabelRepository.removeLabel(emailId, labelId, folder: folder);
    }
  }

  Future<void> bulkApplyLabel(
    List<String> emailIds,
    String labelName, {
    List<LabelModel>? allLabels,
    String folder = 'Inbox',
  }) async {
    for (final id in emailIds) {
      await toggleEmailLabel(
        id,
        labelName,
        allLabels: allLabels,
        folder: folder,
      );
    }
  }

  Future<void> onLabelDeleted(String labelId, String labelName) async {
    final targetName = labelName.trim().toLowerCase();
    final targetId = labelId.trim().toLowerCase();

    state = state.copyWith(
      emails: state.emails.map((e) {
        if (e.labels.any(
          (l) =>
              l.trim().toLowerCase() == targetName ||
              l.trim().toLowerCase() == targetId,
        )) {
          final updatedLabels = e.labels
              .where(
                (l) =>
                    l.trim().toLowerCase() != targetName &&
                    l.trim().toLowerCase() != targetId,
              )
              .toList();
          return e.copyWith(labels: updatedLabels);
        }
        return e;
      }).toList(),
    );

    await TokenService.removeLabelFromAllEmails(labelName);
    if (labelId.isNotEmpty && labelId != labelName) {
      await TokenService.removeLabelFromAllEmails(labelId);
    }
  }

  Future<void> fetchCategory(String category) async {
    final name = EmailModel.categoryName(category);
    if (name == null) return;
    final revision = _accountRevision;
    final account = _currentAccountId;
    final results = await LabelRepository.fetchCategory(name.toLowerCase());
    if (!mounted ||
        revision != _accountRevision ||
        account != _currentAccountId ||
        results == null) {
      return;
    }

    final merged = <String, EmailModel>{
      for (final email in state.emails)
        email.canonicalKey: email.memberOfFolders.contains(name)
            ? email.copyWith(
                memberOfFolders: {...email.memberOfFolders}..remove(name),
              )
            : email,
    };
    for (final email in results) {
      final existing = merged[email.canonicalKey];
      merged[email.canonicalKey] = existing == null
          ? email
          : existing.copyWith(
              labels: {...email.labels, ...existing.labels}.toList(),
              memberOfFolders: {
                ...existing.memberOfFolders.where(
                  (folder) => EmailModel.categoryName(folder) == null,
                ),
                ...email.memberOfFolders.where((folder) => folder != 'Inbox'),
              },
            );
    }
    state = state.copyWith(
      emails: merged.values.toList()..sort((a, b) => b.date.compareTo(a.date)),
      loadedFolders: {...state.loadedFolders, name},
    );
  }

  void toggleStar(String emailId, String folder) {
    EmailModel? target;
    for (final e in state.emails) {
      if (e.id == emailId) {
        target = e;
        break;
      }
    }
    final bool nextStarred = !(target?.isStarred ?? false);

    // Resolve virtual tabs/views (Primary, Unread, Starred, Important, All Mail)
    // to the email's real IMAP/backend mailbox folder so star/unstar hits the
    // correct message instead of failing with 400/404.
    const virtualFolders = {
      'primary',
      'unread',
      'starred',
      'important',
      'all mail',
      'all inboxes',
      'notifications',
      'bulk mail',
      'labels',
    };
    String apiFolder = folder;
    if (target != null &&
        virtualFolders.contains(folder.trim().toLowerCase())) {
      if (target.isSent) {
        apiFolder = 'Sent';
      } else if (target.isDraft) {
        apiFolder = 'Drafts';
      } else if (target.isArchive) {
        apiFolder = 'Archive';
      } else if (target.isTrash) {
        apiFolder = 'Trash';
      } else if (target.isSpam) {
        apiFolder = 'Spam';
      } else {
        apiFolder = 'Inbox';
      }
    }

    final graceExp = DateTime.now().add(const Duration(seconds: 10));
    final graceKey = target?.canonicalKey ?? emailId;
    _starGraceKeys[graceKey] = (isStarred: nextStarred, expiresAt: graceExp);
    _starGraceKeys[emailId] = (isStarred: nextStarred, expiresAt: graceExp);

    void applyStarState(bool starred) {
      state = state.copyWith(
        emails: state.emails.map((e) {
          final matches =
              e.id == emailId ||
              (target != null && e.canonicalKey == target.canonicalKey);
          if (!matches) return e;
          final newFolders = Set<String>.from(e.memberOfFolders);
          if (starred) {
            newFolders.add('Starred');
          } else {
            newFolders.remove('Starred');
          }
          return e.copyWith(isStarred: starred, memberOfFolders: newFolders);
        }).toList(),
      );
    }

    applyStarState(nextStarred);
    final callRevision = _accountRevision;
    MailRepository.toggleStar(emailId, apiFolder, nextStarred)
        .then((_) {
          if (mounted && callRevision == _accountRevision) {
            unawaited(forceRefreshFolder('Starred'));
          }
        })
        .catchError((_) {
          // Rollback only if still mounted on the same account.
          if (!mounted || callRevision != _accountRevision) return;
          _starGraceKeys.remove(graceKey);
          _starGraceKeys.remove(emailId);
          applyStarState(!nextStarred);
        });
  }

  void toggleRead(
    String emailId,
    String folder, {
    bool? forceValue,
    String? tempToken,
  }) {
    final cleanTargetId = MailRepository.cleanUid(emailId);
    EmailModel? target;
    try {
      target = state.emails.firstWhere(
        (e) =>
            e.id == emailId ||
            (cleanTargetId.isNotEmpty &&
                MailRepository.cleanUid(e.id) == cleanTargetId),
      );
    } catch (_) {}

    final bool newVal = forceValue ?? !(target?.isRead ?? false);

    final graceExp = DateTime.now().add(const Duration(seconds: 15));
    if (cleanTargetId.isNotEmpty) {
      _readGraceKeys[cleanTargetId] = (isRead: newVal, expiresAt: graceExp);
    }
    if (target != null) {
      _readGraceKeys[target.canonicalKey] = (isRead: newVal, expiresAt: graceExp);
    }

    final targetFingerprint =
        (target != null &&
            (target.isDraft || target.memberOfFolders.contains('Draft')))
        ? '${target.recipient.trim().toLowerCase()}_${target.subject.trim().toLowerCase()}'
        : null;

    EmailModel? original;
    state = state.copyWith(
      emails: state.emails.map((e) {
        final matchesTarget =
            e.id == emailId ||
            (cleanTargetId.isNotEmpty &&
                MailRepository.cleanUid(e.id) == cleanTargetId) ||
            (target != null && e.canonicalKey == target.canonicalKey);
        if (matchesTarget) {
          original ??= e;
          final updatedFolders = Set<String>.from(e.memberOfFolders);
          if (newVal) {
            updatedFolders.remove('Unread');
          } else {
            updatedFolders.add('Unread');
          }
          return e.copyWith(isRead: newVal, memberOfFolders: updatedFolders);
        }
        if (targetFingerprint != null &&
            (e.isDraft || e.memberOfFolders.contains('Draft'))) {
          final fp =
              '${e.recipient.trim().toLowerCase()}_${e.subject.trim().toLowerCase()}';
          if (fp == targetFingerprint) {
            return e.copyWith(isRead: newVal);
          }
        }
        return e;
      }).toList(),
    );
    final callRevision = _accountRevision;
    (newVal
            ? MailRepository.markRead(emailId, folder, tempToken: tempToken)
            : MailRepository.markUnread(emailId, folder, tempToken: tempToken))
        .then((_) {
          if (mounted &&
              callRevision == _accountRevision &&
              tempToken == null) {
            unawaited(forceRefreshFolder('Unread'));
          }
        })
        .catchError((_) {
          if (cleanTargetId.isNotEmpty) _readGraceKeys.remove(cleanTargetId);
          if (target != null) _readGraceKeys.remove(target.canonicalKey);
          if (original != null) {
            _updateLocal(emailId, (_) => original!);
          }
        });
  }

  void _deduplicateSent(Map<String, EmailModel> merged) {
    final Set<String> idsToRemove = {};

    for (final email in merged.values) {
      if ((email.isSent || email.memberOfFolders.contains('Sent')) &&
          email.id.startsWith('local_')) {
        final recipientKey = email.recipient.trim().toLowerCase();
        final subjectKey = email.subject.trim().toLowerCase();
        final bodySnippet = email.body.trim().length > 30
            ? email.body.trim().substring(0, 30).toLowerCase()
            : email.body.trim().toLowerCase();

        final fingerprint = '${recipientKey}_${subjectKey}_$bodySnippet';

        for (final existing in merged.values) {
          if (existing.id != email.id &&
              !existing.id.startsWith('local_') &&
              (existing.isSent || existing.memberOfFolders.contains('Sent'))) {
            final exRecipient = existing.recipient.trim().toLowerCase();
            final exSubject = existing.subject.trim().toLowerCase();
            final exBodySnippet = existing.body.trim().length > 30
                ? existing.body.trim().substring(0, 30).toLowerCase()
                : existing.body.trim().toLowerCase();
            final exFp = '${exRecipient}_${exSubject}_$exBodySnippet';

            if (exFp == fingerprint) {
              idsToRemove.add(email.id);
              break;
            }
          }
        }
      }
    }

    for (final id in idsToRemove) {
      merged.remove(id);
    }
  }

  Future<bool> deleteEmail(String emailId, String folder) async {
    EmailModel? target;
    for (final e in state.emails) {
      if (e.id == emailId) {
        target = e;
        break;
      }
    }

    final bool isAlreadyTrash =
        (folder == 'Trash') ||
        (target != null &&
            (target.isTrash || target.memberOfFolders.contains('Trash')));

    if (isAlreadyTrash) {
      return permanentlyDeleteEmail(emailId, folder: 'Trash');
    }

    String effectiveFolder = folder;
    if (target != null) {
      if (target.isDraft || target.memberOfFolders.contains('Draft')) {
        effectiveFolder = 'Draft';
      } else if ((folder == 'Inbox' ||
              folder == 'Primary' ||
              folder == 'Labels' ||
              folder == 'All Mail' ||
              folder == 'All Inboxes') &&
          !target.memberOfFolders.contains('Inbox')) {
        if (target.isSent || target.memberOfFolders.contains('Sent')) {
          effectiveFolder = 'Sent';
        } else if (target.isArchive ||
            target.memberOfFolders.contains('Archive')) {
          effectiveFolder = 'Archive';
        } else if (target.isSpam || target.memberOfFolders.contains('Spam')) {
          effectiveFolder = 'Spam';
        } else if (target.isSnoozed ||
            target.memberOfFolders.contains('Snoozed')) {
          effectiveFolder = 'Snoozed';
        } else if (target.isScheduled ||
            target.memberOfFolders.contains('Scheduled')) {
          effectiveFolder = 'Scheduled';
        }
      }
    }

    final previous = state.emails;
    _updateLocal(emailId, (e) {
      final updatedFolders = Set<String>.from(e.memberOfFolders)
        ..add('Trash')
        ..remove('Inbox')
        ..remove('Draft')
        ..remove(folder);
      return e.copyWith(
        isTrash: true,
        isDraft: false,
        memberOfFolders: updatedFolders,
      );
    });

    _markFolderMutationPending();
    final cleanId = MailRepository.cleanUid(emailId);
    try {
      await MailRepository.trashEmail(cleanId, effectiveFolder);
      return true;
    } catch (err) {
      print(
        '[DELETE EMAIL ERROR] trashEmail failed for $cleanId ($effectiveFolder): $err',
      );
      // Roll back optimistic move and expose error; do not rethrow to avoid
      // unhandled exceptions from UI gesture callbacks.
      state = state.copyWith(emails: previous, error: err.toString());
      return false;
    }
  }

  Future<bool> permanentlyDeleteEmail(String emailId, {String folder = 'Trash'}) async {
    final previous = state.emails;
    state = state.copyWith(
      emails: state.emails.where((e) => e.id != emailId).toList(),
    );
    _markFolderMutationPending();
    final cleanId = MailRepository.cleanUid(emailId);
    try {
      await MailRepository.permanentlyDeleteEmail(cleanId, folder: folder);
      return true;
    } catch (err) {
      print(
        '[PERMANENT DELETE ERROR] permanentlyDeleteEmail failed for $cleanId ($folder): $err',
      );
      // Roll back optimistic removal and expose error without crashing UI.
      state = state.copyWith(emails: previous, error: err.toString());
      return false;
    }
  }

  Future<void> fetchFullEmailDetails(
    String emailId,
    String folder, {
    String? messageKey,
    bool handleNotFound = true,
    void Function(String message)? onStaleEmail,
  }) async {
    final accountId = _currentAccountId;
    final cleanId = MailRepository.cleanUid(emailId);
    try {
      final fullEmail = await MailRepository.fetchEmail(
        cleanId,
        folder: folder,
      );
      if (!mounted || accountId != _currentAccountId) return;
      if (fullEmail != null) {
        _updateLocal(emailId, (existing) {
          if (messageKey != null && existing.canonicalKey != messageKey) {
            return existing;
          }
          // Safety guard: never overwrite an email with a mismatched detail
          // response (e.g. backend returning an Inbox Bit Tool Reminder that
          // shares the same numeric IMAP UID as a Sent email).
          final existingSubj = existing.subject.trim().toLowerCase();
          final incomingSubj = fullEmail.subject.trim().toLowerCase();
          if (existingSubj.isNotEmpty &&
              incomingSubj.isNotEmpty &&
              existingSubj != '(no subject)' &&
              incomingSubj != '(no subject)' &&
              existingSubj != incomingSubj) {
            print(
              '[DETAIL MISMATCH GUARD] Dropped detail for UID $cleanId ($folder): '
              'expected "$existingSubj", got "$incomingSubj"',
            );
            return existing;
          }
          final mergedAttachments = (existing.attachments.isNotEmpty)
              ? existing.attachments
              : fullEmail.attachments;
          return existing.copyWith(
            attachments: mergedAttachments,
            recipient: fullEmail.recipient.isNotEmpty
                ? fullEmail.recipient
                : existing.recipient,
            cc: fullEmail.cc.isNotEmpty ? fullEmail.cc : existing.cc,
            bcc: fullEmail.bcc.isNotEmpty ? fullEmail.bcc : existing.bcc,
            body: fullEmail.body.isNotEmpty ? fullEmail.body : existing.body,
            htmlBody: fullEmail.htmlBody.isNotEmpty
                ? fullEmail.htmlBody
                : existing.htmlBody,
            hasAttachment:
                existing.hasAttachment ||
                fullEmail.hasAttachment ||
                mergedAttachments.isNotEmpty,
          );
        });
      }
    } on ApiException catch (e) {
      if (!mounted || accountId != _currentAccountId) return;
      if (e.isNotFound && handleNotFound) {
        _knownStaleUids.add(cleanId);
        print(
          '[STALE EMAIL] Email with UID $cleanId is no longer present on server ($folder).',
        );
        state = state.copyWith(
          emails: state.emails
              .where((m) => m.id != emailId && MailRepository.cleanUid(m.id) != cleanId)
              .toList(),
        );
        forceRefreshFolder(folder);
        if (onStaleEmail != null) {
          onStaleEmail(
            'This email is no longer available. Refreshing $folder...',
          );
        }
      } else {
        print(
          '[FETCH EMAIL DETAILS ERROR] fetchFullEmailDetails failed for $cleanId: $e',
        );
      }
    } catch (e) {
      print(
        '[FETCH EMAIL DETAILS WARNING] fetchFullEmailDetails failed for $cleanId: $e',
      );
    }
  }

  Future<bool> restoreEmail(String emailId) async {
    final previous = state.emails.where((email) => email.id == emailId).firstOrNull;
    _updateLocal(emailId, (e) {
      final targetFolder = e.isDraft ? 'Draft' : 'Inbox';
      final updatedFolders = Set<String>.from(e.memberOfFolders)
        ..remove('Trash')
        ..add(targetFolder);
      return e.copyWith(isTrash: false, memberOfFolders: updatedFolders);
    });
    _markFolderMutationPending();
    final cleanId = MailRepository.cleanUid(emailId);
    try {
      await MailRepository.restoreFromTrash(cleanId);
      return true;
    } catch (err) {
      print('[RESTORE EMAIL ERROR] restoreFromTrash failed for $cleanId: $err');
      if (previous != null) _updateLocal(emailId, (_) => previous);
      return false;
    }
  }

  /// Moves an email to Archive, updates local state optimistically, then
  /// reconciles both Archive and the source folder with the server.
  Future<bool> archiveEmail(String emailId, String folder) async {
    EmailModel? previous;
    try {
      previous = state.emails.firstWhere(
        (e) =>
            e.id == emailId ||
            MailRepository.cleanUid(e.id) == MailRepository.cleanUid(emailId),
      );
    } catch (_) {}

    _updateLocal(emailId, (e) {
      final updatedFolders = Set<String>.from(e.memberOfFolders)
        ..add('Archive')
        ..remove('Inbox')
        ..remove(folder);
      return e.copyWith(isArchive: true, memberOfFolders: updatedFolders);
    });
    _markFolderMutationPending();

    try {
      await MailRepository.archiveEmail(emailId, folder);
      await _reconcileFoldersAfterMove({folder, 'Archive', 'Inbox'});
      return true;
    } catch (err) {
      print('[ARCHIVE WARNING] Backend archive failed for $emailId: $err');
      if (previous != null) {
        _updateLocal(emailId, (_) => previous!);
      }
      return false;
    }
  }

  /// Restores an email from Archive back to Inbox, updates local state
  /// optimistically, then forces a real reconciliation of Archive and Inbox so
  /// the item cannot remain invisible in either folder.
  Future<bool> unarchiveEmail(String emailId) async {
    EmailModel? previous;
    try {
      previous = state.emails.firstWhere(
        (e) =>
            e.id == emailId ||
            MailRepository.cleanUid(e.id) == MailRepository.cleanUid(emailId),
      );
    } catch (_) {}

    _updateLocal(emailId, (e) {
      final updatedFolders = Set<String>.from(e.memberOfFolders)
        ..remove('Archive')
        ..remove('Trash')
        ..remove('Spam')
        ..add('Inbox');
      return e.copyWith(
        isArchive: false,
        isTrash: false,
        isSpam: false,
        memberOfFolders: updatedFolders,
      );
    });
    _markFolderMutationPending();

    try {
      await MailRepository.unarchiveEmail(emailId);
      await _reconcileFoldersAfterMove({'Archive', 'Inbox'});
      return true;
    } catch (err) {
      print('[UNARCHIVE WARNING] Backend unarchive failed for $emailId: $err');
      if (previous != null) {
        _updateLocal(emailId, (_) => previous!);
      }
      return false;
    }
  }

  /// Refreshes the given folders one after another (never in parallel: each
  /// refresh merges into [state] and a parallel write would drop earlier work).
  Future<void> _reconcileFoldersAfterMove(Set<String> folders) async {
    for (final folder in folders) {
      if (folder.isEmpty || MailRepository.nonMailFolders.contains(folder)) {
        continue;
      }
      await forceRefreshFolder(folder);
    }
  }

  Future<bool> markSpam(String emailId, String folder) async {
    final previous = state.emails.where((email) => email.id == emailId).firstOrNull;
    _updateLocal(emailId, (email) {
      final updatedFolders = Set<String>.from(email.memberOfFolders)
        ..remove(folder)
        ..remove('Inbox')
        ..add('Spam');
      return email.copyWith(isSpam: true, memberOfFolders: updatedFolders);
    });
    _markFolderMutationPending();
    try {
      await MailRepository.markSpam(emailId, folder);
      return true;
    } catch (_) {
      if (previous != null) _updateLocal(emailId, (_) => previous);
      return false;
    }
  }

  /// Restores an email from Spam back to Inbox, updates local state
  /// optimistically, then reconciles Spam and Inbox.
  Future<bool> restoreFromSpam(String emailId) async {
    final previous = state.emails
        .where(
          (e) =>
              e.id == emailId ||
              MailRepository.cleanUid(e.id) == MailRepository.cleanUid(emailId),
        )
        .firstOrNull;
    _updateLocal(emailId, (email) {
      final updatedFolders = Set<String>.from(email.memberOfFolders)
        ..remove('Spam')
        ..add('Inbox');
      return email.copyWith(isSpam: false, memberOfFolders: updatedFolders);
    });
    _markFolderMutationPending();
    try {
      await MailRepository.restoreFromSpam(emailId);
      await _reconcileFoldersAfterMove({'Spam', 'Inbox'});
      return true;
    } catch (_) {
      if (previous != null) _updateLocal(emailId, (_) => previous);
      return false;
    }
  }

  Future<bool> snoozeEmail(String emailId, DateTime until, String folder) async {
    final prev = state.emails.firstWhere(
      (e) => e.id == emailId,
      orElse: () => EmailModel(
        id: '',
        senderName: '',
        senderEmail: '',
        recipient: '',
        subject: '',
        body: '',
        date: DateTime.now(),
      ),
    );
    final graceExpiry = DateTime.now().add(const Duration(seconds: 20));
    final cleanId = MailRepository.cleanUid(emailId);
    _snoozeGraceKeys[cleanId] = graceExpiry;
    if (prev.id.isNotEmpty) {
      _snoozeGraceKeys[prev.canonicalKey] = graceExpiry;
      _unsnoozeGraceKeys.remove(prev.canonicalKey);
    }
    _unsnoozeGraceKeys.remove(cleanId);

    print(
      '[PROVIDER SNOOZE] Optimistically moving id=$emailId to Snoozed until=${until.toUtc().toIso8601String()} from folder="$folder"',
    );
    _updateLocal(emailId, (e) {
      final folders = Set<String>.from(e.memberOfFolders)
        ..add('Snoozed')
        ..remove('Inbox')
        ..remove('INBOX');
      return e.copyWith(
        isSnoozed: true,
        snoozeUntil: until,
        memberOfFolders: folders,
      );
    });
    try {
      await MailRepository.snoozeEmail(emailId, until, folder);
      print('[PROVIDER SNOOZE SUCCESS] Server confirmed snooze for id=$emailId');
      _markFolderMutationPending();
      final foldersToRefresh = <String>{'Snoozed', 'Inbox'};
      if (folder == 'Sent' ||
          folder == 'Archive' ||
          folder == 'Draft' ||
          folder == 'Spam' ||
          folder == 'Trash') {
        foldersToRefresh.add(folder);
      }
      await _reconcileFoldersAfterMove(foldersToRefresh);
      return true;
    } catch (err) {
      print('[PROVIDER SNOOZE ERROR] Failed to snooze id=$emailId: $err — rolling back');
      _snoozeGraceKeys.remove(cleanId);
      if (prev.id.isNotEmpty) {
        _snoozeGraceKeys.remove(prev.canonicalKey);
        _updateLocal(emailId, (_) => prev);
      } else {
        _updateLocal(
          emailId,
          (e) {
            final folders = Set<String>.from(e.memberOfFolders)
              ..remove('Snoozed')
              ..add('Inbox');
            return e.copyWith(
              isSnoozed: false,
              snoozeUntil: null,
              memberOfFolders: folders,
            );
          },
        );
      }
      return false;
    }
  }

  Future<bool> unsnoozeEmail(
    String emailId, {
    String folder = 'Snoozed',
  }) async {
    final prev = state.emails.firstWhere(
      (e) => e.id == emailId,
      orElse: () => EmailModel(
        id: '',
        senderName: '',
        senderEmail: '',
        recipient: '',
        subject: '',
        body: '',
        date: DateTime.now(),
      ),
    );
    final graceExpiry = DateTime.now().add(const Duration(seconds: 20));
    final cleanId = MailRepository.cleanUid(emailId);
    _unsnoozeGraceKeys[cleanId] = graceExpiry;
    if (prev.id.isNotEmpty) {
      _unsnoozeGraceKeys[prev.canonicalKey] = graceExpiry;
      _snoozeGraceKeys.remove(prev.canonicalKey);
    }
    _snoozeGraceKeys.remove(cleanId);

    print('[PROVIDER UNSNOOZE] Optimistically moving id=$emailId back to Inbox');
    _updateLocal(emailId, (e) {
      final folders = Set<String>.from(e.memberOfFolders)
        ..remove('Snoozed')
        ..add('Inbox');
      final labels = e.labels
          .where((l) => l.trim().toLowerCase() != 'snoozed')
          .toList();
      return e.copyWith(
        isSnoozed: false,
        snoozeUntil: null,
        memberOfFolders: folders,
        labels: labels,
      );
    });
    try {
      await MailRepository.unsnoozeEmail(emailId, folder: folder);
      print('[PROVIDER UNSNOOZE SUCCESS] Server confirmed unsnooze for id=$emailId');
      _markFolderMutationPending();
      await _reconcileFoldersAfterMove({'Snoozed', 'Inbox'});
      return true;
    } catch (err) {
      print('[PROVIDER UNSNOOZE ERROR] Failed to unsnooze id=$emailId: $err — rolling back');
      _unsnoozeGraceKeys.remove(cleanId);
      if (prev.id.isNotEmpty) {
        _unsnoozeGraceKeys.remove(prev.canonicalKey);
        _updateLocal(emailId, (_) => prev);
      }
      return false;
    }
  }

  void toggleSnooze(String emailId, {bool? forceValue}) {
    _updateLocal(
      emailId,
      (e) => e.copyWith(isSnoozed: forceValue ?? !e.isSnoozed),
    );
  }

  void markAllAsRead() {
    state = state.copyWith(
      emails: state.emails.map((e) => e.copyWith(isRead: true)).toList(),
    );
  }

  void sortByDate() {
    final sorted = List<EmailModel>.from(state.emails)
      ..sort((a, b) => b.date.compareTo(a.date));
    state = state.copyWith(emails: sorted);
  }

  void sortBySender() {
    final sorted = List<EmailModel>.from(state.emails)
      ..sort((a, b) => a.senderName.compareTo(b.senderName));
    state = state.copyWith(emails: sorted);
  }

  /// Sends an email via API and then fetches the Sent folder from the
  /// server to get the real server-assigned ID — this ensures the sent
  /// mail persists across logouts.
  Future<EmailModel?> composeEmail({
    String? draftUid,
    required String to,
    required String subject,
    required String body,
    String? cc,
    String? bcc,
    List<String> labels = const [],
    bool isDraft = false,
    bool isHtml = false,
    DateTime? scheduledAt,
    List<AttachmentModel> attachments = const [],
  }) async {
    if (isDraft) {
      final plainBody = body
          .replaceAll(RegExp(r'<[^>]*>|&nbsp;'), '')
          .trim();
      final isEmptyDraft =
          to.trim().isEmpty &&
          (cc == null || cc.trim().isEmpty) &&
          (bcc == null || bcc.trim().isEmpty) &&
          subject.trim().isEmpty &&
          plainBody.isEmpty &&
          attachments.isEmpty;
      if (isEmptyDraft) {
        return null;
      }

      final savedDraft = await MailRepository.saveDraft(
        uid: draftUid,
        to: to,
        subject: subject,
        content: body,
        cc: cc,
        bcc: bcc,
        isHtml: isHtml,
        attachments: attachments,
      );

      if (savedDraft != null) {
        final updatedEmails = state.emails
            .where(
              (e) =>
                  e.id != savedDraft.id &&
                  e.canonicalKey != savedDraft.canonicalKey &&
                  (draftUid == null || e.id != draftUid),
            )
            .toList();
        state = state.copyWith(
          emails: [savedDraft, ...updatedEmails]
            ..sort((a, b) => b.date.compareTo(a.date)),
        );
      }

      await forceRefreshFolder('Draft');
      return savedDraft;
    }
    final isScheduled = scheduledAt != null;
    // 1. Generate local optimistic copy and add to state immediately
    final userName = await TokenService.getUserName() ?? 'Me';
    final userEmail = await TokenService.getUserEmail() ?? '';
    final tempId = 'local_${DateTime.now().millisecondsSinceEpoch}';
    final newEmail = EmailModel(
      id: tempId,
      senderName: userName,
      senderEmail: userEmail,
      recipient: to,
      cc: cc ?? '',
      bcc: bcc ?? '',
      subject: subject.isEmpty ? '(No Subject)' : subject,
      body: body,
      htmlBody: isHtml ? body : '',
      date: scheduledAt ?? DateTime.now(),
      isRead: true,
      isDraft: false,
      isSent: !isScheduled,
      isScheduled: isScheduled,
      labels: labels,
      attachments: attachments,
      hasAttachment: attachments.isNotEmpty,
      memberOfFolders: {
        if (!isScheduled) 'Sent',
        if (isScheduled) 'Scheduled',
      },
    );

    print('[INFO] Adding optimistic local email tile: $tempId');
    state = state.copyWith(emails: [newEmail, ...state.emails]);

    // 2. Perform server API send/schedule save. Surface failures so UI can show them.
    try {
      if (isScheduled) {
        final scheduled = await MailRepository.scheduleEmail(
          to: to,
          subject: subject.isEmpty ? '(No Subject)' : subject,
          content: body,
          scheduledAt: scheduledAt,
          isHtml: isHtml,
          cc: cc,
          bcc: bcc,
          attachments: attachments,
        );
        // Promote optimistic local item to server ID/timestamp immediately so
        // it never disappears while waiting for forceRefreshFolder('Scheduled').
        if (scheduled.id != null && scheduled.id!.isNotEmpty) {
          final confirmed = newEmail.copyWith(
            id: scheduled.id!,
            date: scheduled.scheduledAt ?? scheduledAt,
            isScheduled: true,
            isSent: false,
            memberOfFolders: const {'Scheduled'},
          );
          state = state.copyWith(
            emails: [
              confirmed,
              ...state.emails.where(
                (e) => e.id != tempId && e.id != confirmed.id,
              ),
            ]..sort((a, b) => b.date.compareTo(a.date)),
          );
        }
      } else {
        await MailRepository.sendEmail(
          to: to,
          subject: subject.isEmpty ? '(No Subject)' : subject,
          content: body,
          isHtml: isHtml,
          cc: cc,
          bcc: bcc,
          attachments: attachments,
        );
      }
    } catch (e) {
      // Roll back optimistic item on failure so state stays truthful.
      state = state.copyWith(
        emails: state.emails.where((e) => e.id != tempId).toList(),
      );
      rethrow;
    }

    // 3. Refresh affected folders so local state matches server state.
    if (isScheduled) {
      await forceRefreshFolder('Scheduled');
    } else {
      await forceRefreshFolder('Sent');
      await forceRefreshFolder('Inbox');
      await forceRefreshFolder('Draft');
    }
    return null;
  }

  // ── Scheduled Email Actions ───────────────────────────────────────────────

  /// Reschedules an existing scheduled email to a new date & time.
  Future<void> rescheduleScheduledEmail(
    String emailId,
    DateTime newScheduledAt,
  ) async {
    final existing = state.emails.firstWhere(
      (e) => e.id == emailId,
      orElse: () => EmailModel(
        id: emailId,
        senderName: '',
        senderEmail: '',
        recipient: '',
        subject: '',
        body: '',
        date: DateTime.now(),
      ),
    );

    // Optimistic update
    _updateLocal(emailId, (e) => e.copyWith(date: newScheduledAt));

    try {
      final hasHtml = existing.htmlBody.isNotEmpty;
      await MailRepository.scheduleEmail(
        to: existing.recipient,
        cc: existing.cc,
        bcc: existing.bcc,
        subject: existing.subject,
        content: hasHtml ? existing.htmlBody : existing.body,
        isHtml: hasHtml,
        scheduledAt: newScheduledAt,
        attachments: existing.attachments,
      );
    } catch (err) {
      print('[ERROR] rescheduleScheduledEmail API call failed: $err');
    }

    await forceRefreshFolder('Scheduled');
  }

  /// Sends a scheduled email immediately, moving it from Scheduled to Sent.
  Future<void> sendScheduledEmailNow(EmailModel email) async {
    final cleanId = MailRepository.cleanUid(email.id);

    // Optimistic update: move to Sent folder
    _updateLocal(
      email.id,
      (e) => e.copyWith(
        isScheduled: false,
        isSent: true,
        memberOfFolders: {'Sent'},
      ),
    );

    try {
      await MailRepository.sendEmail(
        to: email.recipient,
        cc: email.cc,
        bcc: email.bcc,
        subject: email.subject,
        content: email.body,
        attachments: email.attachments,
      );
      try {
        await MailRepository.permanentDelete(cleanId);
      } catch (_) {}
    } catch (err) {
      print('[ERROR] sendScheduledEmailNow API call failed: $err');
    }

    await forceRefreshFolder('Scheduled');
    await forceRefreshFolder('Sent');
  }

  /// Cancels a scheduled email, removing it from Scheduled folder.
  Future<void> cancelScheduledEmail(String emailId) async {
    final cleanId = MailRepository.cleanUid(emailId);

    // Optimistic update: remove from list
    state = state.copyWith(
      emails: state.emails.where((e) => e.id != emailId).toList(),
    );

    try {
      await MailRepository.cancelScheduledEmail(cleanId);
    } catch (err) {
      print('[ERROR] cancelScheduledEmail API call failed: $err');
      // Fallback to trash so a scheduled item is never orphaned.
      try {
        await MailRepository.trashEmail(cleanId, 'Scheduled');
      } catch (_) {}
    }

    await forceRefreshFolder('Scheduled');
    await forceRefreshFolder('Trash');
  }

  /// Empties Trash on the server and clears local trash emails.
  Future<bool> emptyTrash() async {
    try {
      await MailRepository.emptyTrash();
      state = state.copyWith(
        emails: state.emails.where((e) {
          final inTrash = e.isTrash || e.memberOfFolders.contains('Trash');
          return !inTrash;
        }).toList(),
      );
      await forceRefreshFolder('Trash');
      return true;
    } catch (e) {
      print('[ERROR] emptyTrash failed: $e');
      return false;
    }
  }

  // ── Private helpers ──────────────────────────────────────────────────────

  void _clearStaleSnoozedEntries(
    Map<String, EmailModel> merged,
    List<EmailModel> fetched,
  ) {
    final fetchedKeys = fetched.map((e) => e.canonicalKey).toSet();
    for (final entry in merged.entries) {
      if (!fetchedKeys.contains(entry.key)) {
        final e = entry.value;
        if (_hasActiveGrace(_snoozeGraceKeys, e)) continue;
        if (e.isSnoozed || e.memberOfFolders.contains('Snoozed')) {
          final newFolders = Set<String>.from(e.memberOfFolders)
            ..remove('Snoozed');
          merged[entry.key] = e.copyWith(
            isSnoozed: false,
            snoozeUntil: null,
            memberOfFolders: newFolders,
          );
        }
      }
    }
  }

  bool _resolveMergedSnoozeState({
    required String folder,
    required EmailModel existing,
    required EmailModel incoming,
    required Set<String> updatedFolders,
  }) {
    if (_hasActiveGrace(_unsnoozeGraceKeys, existing)) {
      updatedFolders.remove('Snoozed');
      updatedFolders.add('Inbox');
      return false;
    }
    final bool snoozed = folder == 'Snoozed' ||
        _hasActiveGrace(_snoozeGraceKeys, existing) ||
        existing.isSnoozed ||
        incoming.isSnoozed;
    if (snoozed) {
      updatedFolders.add('Snoozed');
      updatedFolders.remove('Inbox');
    } else {
      updatedFolders.remove('Snoozed');
    }
    return snoozed;
  }

  void _updateLocal(String id, EmailModel Function(EmailModel) updater) {
    state = state.copyWith(
      emails: state.emails
          .map(
            (e) => (e.id == id || e.canonicalKey == id) ? updater(e) : e,
          )
          .toList(),
    );
  }

  String _friendlyError(Object e) {
    final msg = e.toString();
    if (msg.contains('No internet')) {
      return 'No internet connection. Pull to refresh.';
    }
    if (msg.contains('timed out')) {
      return 'Connection timed out. Pull to refresh.';
    }
    if (msg.contains('401')) return 'Session expired. Please log in again.';
    return 'Something went wrong. Pull to refresh.';
  }

  /// Automatic background execution dispatcher for due scheduled emails (scheduledAt <= now).
  /// Dispatches due emails automatically via SMTP / backend API as soon as their scheduled date & time arrives.
  Future<void> checkAndDispatchScheduledMails() async {
    if (_isDispatchingScheduled) return;
    _isDispatchingScheduled = true;

    try {
      final now = DateTime.now();

      // 1. Gather all scheduled emails from local Riverpod state
      final dueMails = <EmailModel>[];
      for (final e in state.emails) {
        final isSched =
            e.isScheduled || e.memberOfFolders.contains('Scheduled');
        if (isSched && !_dispatchingIds.contains(e.id)) {
          if (e.date.isBefore(now) || e.date.isAtSameMomentAs(now)) {
            dueMails.add(e);
          }
        }
      }

      // 2. Fetch latest server Scheduled folder items only if scheduled emails are tracked
      // or pending in state to avoid redundant repeated GET requests
      final hasScheduled = state.emails.any(
        (e) => e.isScheduled || e.memberOfFolders.contains('Scheduled'),
      );
      if (hasScheduled) {
        try {
          final serverScheduled = await MailRepository.fetchFolder(
            'Scheduled',
            limit: 1000,
          );
          for (final e in serverScheduled) {
            if (!_dispatchingIds.contains(e.id)) {
              if (e.date.isBefore(now) || e.date.isAtSameMomentAs(now)) {
                if (!dueMails.any((m) => m.id == e.id)) {
                  dueMails.add(e);
                }
              }
            }
          }
        } catch (_) {}
      }

      // 3. Dispatch each due email automatically
      if (dueMails.isNotEmpty) {
        print(
          '[SCHEDULED DISPATCH] Found ${dueMails.length} due scheduled email(s) for delivery.',
        );

        for (final mail in dueMails) {
          _dispatchingIds.add(mail.id);
          try {
            print(
              '[SCHEDULED DISPATCH] Dispatching mail "${mail.subject}" to ${mail.recipient}...',
            );
            await sendScheduledEmailNow(mail);
            print(
              '[SCHEDULED DISPATCH SUCCESS] Mail "${mail.subject}" sent to ${mail.recipient} successfully.',
            );
          } catch (err) {
            print(
              '[SCHEDULED DISPATCH ERROR] Failed to send scheduled mail ${mail.id}: $err',
            );
          } finally {
            _dispatchingIds.remove(mail.id);
          }
        }
      }
    } catch (e) {
      print(
        '[SCHEDULED DISPATCH ERROR] Error in checkAndDispatchScheduledMails: $e',
      );
    } finally {
      _isDispatchingScheduled = false;
    }
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    super.dispose();
  }
}

// ── Provider ──────────────────────────────────────────────────────────────────

final emailProvider = StateNotifierProvider<EmailNotifier, EmailState>((ref) {
  return EmailNotifier();
});

// ── Convenience providers consumed by the UI ──────────────────────────────────

/// Flat list of all loaded emails — drop-in replacement for the old `List<EmailModel>` provider.
final emailListProvider = Provider<List<EmailModel>>((ref) {
  final emails = ref.watch(emailProvider).emails;
  if (kDebugMode) {
    print(
      '[DIAGNOSTIC] emailListProvider exposing ${emails.length} emails to the UI.',
    );
  }
  return emails;
});

/// Stale-while-revalidate Riverpod AsyncNotifier for the Inbox list.
/// Immediately emits cached emails as AsyncData while silently syncing
/// fresh data from the backend via [emailProvider].
class InboxAsyncNotifier extends AsyncNotifier<List<EmailModel>> {
  @override
  Future<List<EmailModel>> build() async {
    final emails = ref.watch(emailListProvider);
    if (emails.isNotEmpty) return emails;

    final accountEmail = await TokenService.getUserEmail() ?? '';
    if (accountEmail.isNotEmpty) {
      final cachedRaw = await LocalCacheService.instance.readRawFolder(
        accountEmail,
        'Inbox',
      );
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        final cached = await MailRepository.parseEmailsFromRawAsync(
          cachedRaw,
          'Inbox',
          accountEmail: accountEmail,
        );
        if (cached.isNotEmpty) {
          unawaited(
            ref.read(emailProvider.notifier).initialLoad(background: true),
          );
          return cached;
        }
      }
    }

    await ref.read(emailProvider.notifier).initialLoad();
    return ref.read(emailListProvider);
  }
}

final inboxAsyncProvider =
    AsyncNotifierProvider<InboxAsyncNotifier, List<EmailModel>>(
      InboxAsyncNotifier.new,
    );

final emailLoadingProvider = Provider<bool>(
  (ref) => ref.watch(emailProvider).isLoading,
);
final emailErrorProvider = Provider<String?>(
  (ref) => ref.watch(emailProvider).error,
);
