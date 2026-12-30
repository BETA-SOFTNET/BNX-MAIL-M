import 'session_coordinator.dart';

export 'session_coordinator.dart'
    show
        AccountSessionNotifier,
        AccountSessionState,
        SessionChangedEvent,
        SessionCoordinator,
        SessionGuardMixin,
        SessionSnapshot,
        accountSessionProvider;

/// Backward-compatible alias delegating directly to [SessionCoordinator] so
/// existing callers and new code share the exact same monotonic `sessionEpoch`,
/// active account email, and Dio `CancelToken` registry.
class AccountSwitchCoordinator {
  AccountSwitchCoordinator._();
  static SessionCoordinator get instance => SessionCoordinator.instance;

  static String normalizeKey(String key) => SessionCoordinator.normalizeKey(key);
}
