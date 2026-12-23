import 'dart:async';
import 'package:flutter/widgets.dart';
import 'api_client.dart';
import 'connectivity_service.dart';
import 'token_service.dart';

/// Periodically refreshes the active session token in the background every 10 seconds
/// while the app is in the foreground and a refresh token is present.
class TokenRefreshService with WidgetsBindingObserver {
  TokenRefreshService._();
  static final TokenRefreshService instance = TokenRefreshService._();

  static const Duration refreshInterval = Duration(seconds: 10);

  Timer? _timer;
  bool _started = false;
  bool _isForeground = true;
  bool _isTickRunning = false;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _startTimer();
  }

  void stop() {
    if (!_started) return;
    _started = false;
    WidgetsBinding.instance.removeObserver(this);
    _stopTimer();
  }

  void _startTimer() {
    _stopTimer();
    if (!_started || !_isForeground) return;
    _timer = Timer.periodic(refreshInterval, (_) => _tick());
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _tick() async {
    if (!_started || !_isForeground || _isTickRunning) return;
    _isTickRunning = true;
    try {
      // If the backend explicitly rejected the refresh token, stop hammering
      // /api/auth/refresh every 10s. The latch is reset on the next login.
      if (ApiClient.lastRefreshTokenRejected) return;
      // Avoid 15s timeout refreshes while offline or before login resolves.
      if (ConnectivityService.instance.isOffline.value) return;
      if (!await TokenService.hasActiveSession()) return;
      final refreshToken = await TokenService.getRefreshToken();
      if (refreshToken == null || refreshToken.isEmpty) return;
      await ApiClient.refreshSessionSilently();
    } catch (_) {
      // Silent background refresh must never disrupt UI
    } finally {
      _isTickRunning = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      _startTimer();
      unawaited(_tick());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _isForeground = false;
      _stopTimer();
    }
  }
}
