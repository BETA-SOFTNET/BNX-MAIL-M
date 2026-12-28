import 'package:dio/dio.dart';

/// Single global coordinator for multi-account switching.
///
/// Guarantees that rapid/continuous switches (e.g. A -> B -> C -> D -> A -> C):
/// 1. Advance a monotonic [_switchEpoch] so every late response from an earlier
///    switch is deterministically dropped.
/// 2. Cancel the previous switch's [CancelToken] and allocate a brand-new one
///    for the incoming account (never reusing a cancelled token).
/// 3. Keep [_activeAccountKey] aligned with the latest intended switch so
///    background hydrators, 401 refresh handlers, and caches never bleed data
///    across accounts.
class AccountSwitchCoordinator {
  AccountSwitchCoordinator._();
  static final AccountSwitchCoordinator instance = AccountSwitchCoordinator._();

  int _switchEpoch = 0;
  String? _activeAccountKey;
  CancelToken? _activeCancelToken;
  bool _isSwitching = false;

  int get epoch => _switchEpoch;
  String? get activeAccountKey => _activeAccountKey;
  CancelToken? get activeCancelToken => _activeCancelToken;
  bool get isSwitching => _isSwitching;

  /// Normalizes an account identifier/email for consistent map/equality checks.
  static String normalizeKey(String key) => key.trim().toLowerCase();

  /// Begins a new account switch, cancelling the previous switch's
  /// [CancelToken] and allocating a fresh token for this epoch.
  ({int epoch, CancelToken cancelToken, String accountKey}) beginSwitch(
    String targetKey,
  ) {
    final normalized = normalizeKey(targetKey);
    final previousToken = _activeCancelToken;
    _switchEpoch++;
    _activeAccountKey = normalized;
    _isSwitching = true;
    final nextToken = CancelToken();
    _activeCancelToken = nextToken;

    if (previousToken != null && !previousToken.isCancelled) {
      previousToken.cancel('Superseded by switch to $normalized (epoch $_switchEpoch)');
    }
    return (epoch: _switchEpoch, cancelToken: nextToken, accountKey: normalized);
  }

  /// Synchronizes the coordinator with a known signed-in account (e.g. on
  /// cold start or login) without triggering a cancel.
  void syncActiveAccount(String accountKey) {
    final normalized = normalizeKey(accountKey);
    if (normalized.isEmpty) return;
    _activeAccountKey = normalized;
  }

  /// Returns true only if [epoch] is still the latest switch epoch and
  /// (when provided) [accountKey] matches the active account key.
  bool isCurrent(int epoch, [String? accountKey]) {
    if (epoch != _switchEpoch) return false;
    if (accountKey != null && _activeAccountKey != null) {
      return normalizeKey(accountKey) == _activeAccountKey;
    }
    return true;
  }

  /// Marks the switch completed if [epoch] is still current.
  void finishSwitch(int epoch) {
    if (epoch == _switchEpoch) {
      _isSwitching = false;
    }
  }

  /// Cancels any active switch requests and resets coordinator state (e.g. on
  /// full logout).
  void reset() {
    final previousToken = _activeCancelToken;
    _switchEpoch++;
    _activeAccountKey = null;
    _activeCancelToken = null;
    _isSwitching = false;
    if (previousToken != null && !previousToken.isCancelled) {
      previousToken.cancel('Coordinator reset');
    }
  }
}
