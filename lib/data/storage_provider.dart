import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/network/account_switch_coordinator.dart';
import '../../core/network/token_service.dart';
import 'repositories/storage_repository.dart';
import 'account_provider.dart';

class StorageQuotaNotifier extends StateNotifier<AsyncValue<StorageQuota>> {
  static StorageQuotaNotifier? instance;

  // Guards are set synchronously (before any await) so multiple triggers in
  // the same tick — constructor, login, account-switch and the email listener
  // — coalesce into a single HTTP request.
  bool _isFetching = false;
  bool _pendingRefresh = false;
  int _fetchGeneration = 0;
  String? _loadedEmail;

  StorageQuotaNotifier() : super(const AsyncValue.loading()) {
    instance = this;
    // Defer the initial fetch off the first frame so startup is not blocked.
    scheduleMicrotask(() {
      if (mounted) fetchQuota();
    });
  }

  @override
  void dispose() {
    if (instance == this) instance = null;
    super.dispose();
  }

  /// Resolves the active account and fetches its quota once per account.
  Future<void> fetchQuota({bool force = false}) async {
    if (_isFetching) {
      if (force) {
        _fetchGeneration++;
        _pendingRefresh = true;
      }
      return;
    }
    _isFetching = true;
    final gen = ++_fetchGeneration;
    final switchEpoch = AccountSwitchCoordinator.instance.epoch;
    try {
      // Cold-start guard: never hit the protected quota endpoint before login.
      if (!await TokenService.hasActiveSession()) return;
      final email = (await TokenService.getUserEmail() ?? '')
          .trim()
          .toLowerCase();
      if (email.isEmpty) return;
      if (!mounted ||
          gen != _fetchGeneration ||
          !AccountSwitchCoordinator.instance.isCurrent(switchEpoch, email)) {
        return;
      }

      // Already displaying this account's data — skip the duplicate request.
      if (!force && _loadedEmail == email && state.hasValue) return;

      if (state.hasValue && state.valueOrNull != null) {
        state = AsyncLoading<StorageQuota>().copyWithPrevious(state);
      } else {
        state = const AsyncValue.loading();
      }

      final quota = await StorageRepository.fetchStorageQuota();
      final activeEmail = (await TokenService.getUserEmail() ?? '')
          .trim()
          .toLowerCase();
      if (!mounted ||
          gen != _fetchGeneration ||
          activeEmail != email ||
          !AccountSwitchCoordinator.instance.isCurrent(switchEpoch, email)) {
        return;
      }
      state = AsyncValue.data(quota);
      _loadedEmail = email;
    } catch (e, st) {
      if (mounted &&
          gen == _fetchGeneration &&
          AccountSwitchCoordinator.instance.isCurrent(switchEpoch)) {
        state = AsyncValue.error(e, st);
      }
    } finally {
      _isFetching = false;
      // An account switch landed while a fetch was in flight — refetch for the
      // latest account instead of leaving stale data on screen.
      if (_pendingRefresh) {
        _pendingRefresh = false;
        if (mounted) unawaited(fetchQuota(force: true));
      }
    }
  }

  /// Explicit user refresh: bypass the "already loaded" check but still
  /// respect an in-flight request.
  Future<void> refresh() => fetchQuota(force: true);

  /// Coalesced entry point for the many login / account-switch / listener
  /// triggers. All callers funnel through [fetchQuota]'s synchronous guard.
  Future<void> onAccountSwitched() {
    _loadedEmail = null;
    state = const AsyncValue.loading();
    return fetchQuota(force: true);
  }
}

final storageQuotaProvider =
    StateNotifierProvider<StorageQuotaNotifier, AsyncValue<StorageQuota>>((ref) {
  final notifier = StorageQuotaNotifier();

  // Automatically refresh quota when the active account's email changes.
  // Duplicate triggers are coalesced inside [onAccountSwitched].
  ref.listen<String>(
    activeAccountProvider.select((a) => a.email),
    (previous, next) {
      if (previous != next && next.isNotEmpty) {
        notifier.onAccountSwitched();
      }
    },
  );

  return notifier;
});
