import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/network/session_coordinator.dart';
import '../core/network/token_service.dart';
import '../models/email_model.dart';
import 'repositories/mail_repository.dart';

class AllInboxesState {
  final List<EmailModel> emails;
  final bool isLoading;
  final bool hasLoadedOnce;
  final String? error;
  final Set<String> failedAccounts;

  const AllInboxesState({
    this.emails = const [],
    this.isLoading = false,
    this.hasLoadedOnce = false,
    this.error,
    this.failedAccounts = const {},
  });

  /// True until the very first synchronization completes with a definite result.
  /// Prevents flashing the empty state before initial sync finishes.
  bool get isInitialSyncPending =>
      !hasLoadedOnce || (isLoading && emails.isEmpty);

  AllInboxesState copyWith({
    List<EmailModel>? emails,
    bool? isLoading,
    bool? hasLoadedOnce,
    String? error,
    Set<String>? failedAccounts,
    bool clearError = false,
  }) => AllInboxesState(
    emails: emails ?? this.emails,
    isLoading: isLoading ?? this.isLoading,
    hasLoadedOnce: hasLoadedOnce ?? this.hasLoadedOnce,
    error: clearError ? null : (error ?? this.error),
    failedAccounts: failedAccounts ?? this.failedAccounts,
  );
}

class AllInboxesNotifier extends StateNotifier<AllInboxesState> {
  Timer? _autoRefreshTimer;
  bool _isFetching = false;
  int _fetchGeneration = 0;

  AllInboxesNotifier() : super(const AllInboxesState()) {
    // Start background auto-refresh timer every 45 seconds to reduce network
    // and battery overhead while keeping multi-account inboxes fresh.
    _startAutoRefresh();
  }

  void _startAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (mounted && state.emails.isNotEmpty) {
        loadAllInboxes(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _fetchGeneration++;
    _autoRefreshTimer?.cancel();
    super.dispose();
  }

  /// Merges Inbox emails from all logged-in accounts into a single sorted virtual inbox list.
  /// - Preserves valid existing [state.emails] during refresh and on transient errors.
  /// - Sets `isLoading = true` synchronously before any `await` on initial load
  ///   so the UI renders a loading state instead of flashing an empty list.
  /// - Uses a monotonic [_fetchGeneration] + [SessionCoordinator.epoch] guard so
  ///   outdated responses can NEVER overwrite newer state.
  Future<void> loadAllInboxes({
    bool forceRefresh = false,
    bool silent = false,
  }) async {
    if (_isFetching && !forceRefresh) return;

    final int gen = ++_fetchGeneration;
    final int startEpoch = SessionCoordinator.instance.epoch;
    _isFetching = true;

    bool isCurrent() =>
        mounted &&
        gen == _fetchGeneration &&
        SessionCoordinator.instance.epoch == startEpoch;

    // Flip loading synchronously before any async call when we have no cached
    // emails yet, eliminating the 1-frame empty-state flicker.
    if (state.emails.isEmpty && !silent && mounted) {
      state = state.copyWith(isLoading: true, clearError: true);
    } else if (!silent && mounted) {
      state = state.copyWith(isLoading: true, clearError: true);
    }

    try {
      // Cold-start guard: this aggregates authenticated accounts.
      if (!await TokenService.hasActiveSession()) {
        if (isCurrent()) {
          state = state.copyWith(isLoading: false);
        }
        return;
      }
      if (!isCurrent()) return;

      final savedRegistry = await TokenService.getSavedAccountsFromRegistry();
      final activeEmail = await TokenService.getUserEmail();
      final activeToken = await TokenService.getAccessToken();
      if (!isCurrent()) return;

      final accountsMap = <String, String>{};

      // 1. Include current active account session
      if (activeEmail != null &&
          activeEmail.isNotEmpty &&
          activeToken != null &&
          activeToken.isNotEmpty) {
        accountsMap[activeEmail.trim().toLowerCase()] = activeToken;
      }

      // 2. Include all saved registry accounts
      for (final acc in savedRegistry) {
        final email = acc['email']?.toString().trim().toLowerCase() ?? '';
        final token = acc['accessToken']?.toString() ?? '';
        if (email.isNotEmpty && token.isNotEmpty) {
          accountsMap[email] = token;
        }
      }

      if (accountsMap.isEmpty) {
        if (isCurrent()) {
          state = state.copyWith(
            isLoading: false,
            hasLoadedOnce: true,
            emails: const [],
            clearError: true,
          );
        }
        return;
      }

      print(
        '[ALL INBOXES AUTO-SYNC] [epoch=$startEpoch gen=$gen] Fetching Inbox in parallel for ${accountsMap.length} accounts: ${accountsMap.keys.toList()}',
      );

      final failedAccounts = <String>{};
      final entries = accountsMap.entries.toList();

      // Parallel execution across all logged-in accounts
      final results = await Future.wait(
        entries.map((entry) async {
          try {
            final list = await MailRepository.fetchFolderWithToken(
              entry.value,
              'Inbox',
              limit: silent ? 50 : 100,
              ownerEmail: entry.key,
              throwOnError: true,
            );
            return MapEntry(entry.key, list);
          } catch (e) {
            print(
              '[ALL INBOXES WARNING] Failed to fetch Inbox for account "${entry.key}": $e',
            );
            failedAccounts.add(entry.key);
            return MapEntry(entry.key, <EmailModel>[]);
          }
        }),
      );

      if (!isCurrent()) {
        print(
          '[ALL INBOXES STALE DROPPED] Ignoring outdated response [epoch=$startEpoch gen=$gen currentGen=$_fetchGeneration currentEpoch=${SessionCoordinator.instance.epoch}]',
        );
        return;
      }

      final mergedMap = <String, EmailModel>{};

      for (final result in results) {
        final ownerEmail = result.key;
        final folderList = result.value;
        for (final email in folderList) {
          final ownedEmail =
              email.ownerEmail == null || email.ownerEmail!.isEmpty
              ? email.copyWith(ownerEmail: ownerEmail)
              : email;
          final key = '${ownedEmail.ownerEmail}_${ownedEmail.canonicalKey}';
          mergedMap[key] = ownedEmail;
        }
      }

      final mergedList = mergedMap.values.toList()
        ..sort((a, b) => b.date.compareTo(a.date));

      print(
        '[ALL INBOXES SYNC COMPLETE] [epoch=$startEpoch gen=$gen] Total merged emails: ${mergedList.length} across ${accountsMap.length} accounts (failed: ${failedAccounts.length}).',
      );

      // Preserve existing valid emails if ALL accounts failed during a refresh.
      final bool allFailed =
          failedAccounts.length == accountsMap.length && mergedList.isEmpty;
      final List<EmailModel> nextEmails =
          (allFailed && state.emails.isNotEmpty) ? state.emails : mergedList;

      state = state.copyWith(
        emails: nextEmails,
        isLoading: false,
        hasLoadedOnce: true,
        failedAccounts: failedAccounts,
        clearError: !allFailed,
      );
    } catch (e) {
      print('[ALL INBOXES ERROR] [epoch=$startEpoch gen=$gen] Failed to load all inboxes: $e');
      if (isCurrent()) {
        // Keep valid existing emails intact on transient failure.
        state = state.copyWith(
          isLoading: false,
          hasLoadedOnce: true,
          error: e.toString(),
        );
      }
    } finally {
      if (gen == _fetchGeneration) {
        _isFetching = false;
      }
    }
  }

  void updateEmail(EmailModel target, EmailModel Function(EmailModel) update) {
    final updatedList = state.emails.map((email) {
      final matches =
          email.ownerEmail == target.ownerEmail &&
          email.canonicalKey == target.canonicalKey;
      return matches ? update(email) : email;
    }).toList();
    state = state.copyWith(emails: updatedList);
  }

  void removeEmail(String id) {
    state = state.copyWith(
      emails: state.emails.where((e) => e.id != id).toList(),
    );
  }

  void clear() {
    _fetchGeneration++;
    _isFetching = false;
    state = const AllInboxesState();
  }
}

final allInboxesProvider =
    StateNotifierProvider<AllInboxesNotifier, AllInboxesState>((ref) {
      return AllInboxesNotifier();
    });
