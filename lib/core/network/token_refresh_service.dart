import 'dart:async';
import 'package:flutter/widgets.dart';
import 'api_client.dart';
import 'connectivity_service.dart';
import 'session_coordinator.dart';

/// Resumes authenticated Inbox work through its normal request path. Dio
/// checks credentials before dispatch, including when mobile timers were paused.
class TokenRefreshService with WidgetsBindingObserver {
  TokenRefreshService._();
  static final TokenRefreshService instance = TokenRefreshService._();

  Future<void> Function(AccountSession)? _syncInbox;
  bool _foreground = true;
  final Set<AccountSession> _syncing = {};

  void start(Future<void> Function(AccountSession) syncInbox) {
    if (_syncInbox == null) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
      WidgetsBinding.instance.addObserver(this);
      ConnectivityService.instance.isOffline.addListener(_onConnectivityChange);
    }
    _syncInbox = syncInbox;
  }

  void stop() {
    if (_syncInbox == null) return;
    _syncInbox = null;
    WidgetsBinding.instance.removeObserver(this);
    ConnectivityService.instance.isOffline.removeListener(
      _onConnectivityChange,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _resumeInbox('APP_RESUME_AUTH_CHECK');
  }

  void _onConnectivityChange() {
    if (_foreground && !ConnectivityService.instance.isOffline.value) {
      _resumeInbox('AUTH_CONNECTIVITY_RECOVERED');
    }
  }

  void _resumeInbox(String event) {
    final syncInbox = _syncInbox;
    final manager = AccountSessionManager.instance;
    final session = manager.activeSession;
    if (syncInbox == null ||
        session == null ||
        !manager.owns(session) ||
        !_syncing.add(session)) {
      return;
    }
    ApiClient.authLog(event, session.email, 'epoch=${session.epoch}');
    unawaited(
      manager.runBound(session, () async {
        try {
          await syncInbox(session);
        } finally {
          _syncing.remove(session);
        }
      }),
    );
  }
}
