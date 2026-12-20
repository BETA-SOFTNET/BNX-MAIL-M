import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'api_client.dart';

/// Monitors live internet reachability across the app and exposes [isOffline].
/// Combines fast foreground DNS/socket checks with reactive updates from [ApiClient].
class ConnectivityService with WidgetsBindingObserver {
  ConnectivityService._();
  static final ConnectivityService instance = ConnectivityService._();

  final ValueNotifier<bool> isOffline = ValueNotifier<bool>(false);

  static const Duration _pollInterval = Duration(seconds: 3);
  static const Duration _probeTimeout = Duration(seconds: 2);

  Timer? _timer;
  bool _started = false;
  bool _isForeground = true;
  bool _checking = false;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    unawaited(checkNow());
    _startTimer();
  }

  void stop() {
    if (!_started) return;
    _started = false;
    WidgetsBinding.instance.removeObserver(this);
    _stopTimer();
  }

  void markOffline() {
    if (!isOffline.value) {
      isOffline.value = true;
    }
  }

  void markOnline() {
    if (isOffline.value) {
      isOffline.value = false;
    }
  }

  Future<bool> checkNow() async {
    if (kIsWeb || _checking) return !isOffline.value;
    _checking = true;
    try {
      final host = Uri.tryParse(ApiClient.baseUrl)?.host;
      final targetHost = (host != null && host.isNotEmpty)
          ? host
          : 'api.bnxmail.com';
      final result = await InternetAddress.lookup(targetHost)
          .timeout(_probeTimeout);
      final online = result.isNotEmpty && result.first.rawAddress.isNotEmpty;
      if (online) {
        markOnline();
      } else {
        markOffline();
      }
      return online;
    } on SocketException catch (_) {
      markOffline();
      return false;
    } on TimeoutException catch (_) {
      markOffline();
      return false;
    } catch (_) {
      return !isOffline.value;
    } finally {
      _checking = false;
    }
  }

  void _startTimer() {
    _stopTimer();
    if (!_started || !_isForeground) return;
    _timer = Timer.periodic(_pollInterval, (_) => unawaited(checkNow()));
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      unawaited(checkNow());
      _startTimer();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _isForeground = false;
      _stopTimer();
    }
  }
}
