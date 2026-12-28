import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'account_switch_coordinator.dart';
import 'api_client.dart';
import 'connectivity_service.dart';
import 'token_service.dart';

/// Singleton Riverpod provider for the configured [Dio] HTTP client.
final dioProvider = Provider<Dio>((ref) => DioClient.instance);

/// Centralized [Dio] instance with gzip compression, sensible timeouts,
/// async Bearer token injection, and single-flight 401 token refresh + retry.
class DioClient {
  DioClient._();

  static final Dio instance = _createDio();

  /// Dedicated unauthenticated [Dio] client for `/api/auth/refresh` so
  /// refresh calls never recurse through the authenticated interceptor.
  static final Dio refreshClient = Dio(
    BaseOptions(
      baseUrl: ApiClient.baseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      headers: const <String, dynamic>{
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'Accept-Encoding': 'gzip',
      },
    ),
  );

  static Dio _createDio() {
    final dio = Dio(
      BaseOptions(
        baseUrl: ApiClient.baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        headers: const <String, dynamic>{
          'Accept': 'application/json',
          'Accept-Encoding': 'gzip',
        },
      ),
    );

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          // Keep baseUrl synced in case dotenv loaded after first frame.
          options.baseUrl = ApiClient.baseUrl;

          final bool useAuth = options.extra['auth'] != false;
          final String? tempToken = options.extra['tempToken'] as String?;
          // Stamp each authenticated request with the switch epoch and account
          // that originated it so a late 401 never triggers refresh/logout for
          // a newly switched account.
          if (useAuth && tempToken == null) {
            options.extra.putIfAbsent(
              '_switchEpoch',
              () => AccountSwitchCoordinator.instance.epoch,
            );
            options.extra.putIfAbsent(
              '_requestAccount',
              () => AccountSwitchCoordinator.instance.activeAccountKey,
            );
          }
          if (useAuth &&
              !options.headers.containsKey('Authorization')) {
            final token = tempToken ?? await TokenService.getAccessToken();
            if (token != null && token.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          handler.next(options);
        },
        onResponse: (response, handler) {
          ConnectivityService.instance.markOnline();
          handler.next(response);
        },
        onError: (err, handler) async {
          if (err.type == DioExceptionType.connectionError ||
              err.error is SocketException) {
            ConnectivityService.instance.markOffline();
          }

          final req = err.requestOptions;
          final bool useAuth = req.extra['auth'] != false;
          final bool alreadyRetried = req.extra['_retried'] == true;
          final bool isFormData = req.data is FormData;
          final bool isTempToken = req.extra['tempToken'] != null;
          final int? reqEpoch = req.extra['_switchEpoch'] as int?;
          final String? reqAccount = req.extra['_requestAccount'] as String?;
          final bool staleRequest =
              !isTempToken &&
              reqEpoch != null &&
              !AccountSwitchCoordinator.instance.isCurrent(
                reqEpoch,
                reqAccount,
              );

          if (err.response?.statusCode == 401 &&
              useAuth &&
              !alreadyRetried &&
              !isFormData &&
              !staleRequest) {
            final refreshed = await ApiClient.refreshSessionSilently();
            // Re-check epoch after async refresh so a superseded account's
            // request NEVER retries using the newly active account's token.
            if (reqEpoch != null &&
                !isTempToken &&
                !AccountSwitchCoordinator.instance.isCurrent(
                  reqEpoch,
                  reqAccount,
                )) {
              return handler.next(err);
            }
            if (refreshed) {
              final newToken = await TokenService.getAccessToken();
              if (newToken != null && newToken.isNotEmpty) {
                req.headers['Authorization'] = 'Bearer $newToken';
              }
              req.extra['_retried'] = true;
              try {
                // The retry must be able to reach onError while this handler
                // is still waiting for its result.
                final retryResponse = await dio.fetch<dynamic>(req);
                return handler.resolve(retryResponse);
              } on DioException catch (retryErr) {
                return handler.next(retryErr);
              }
            } else if (isTempToken ||
                reqEpoch == null ||
                AccountSwitchCoordinator.instance.isCurrent(
                  reqEpoch,
                  reqAccount,
                )) {
              await ApiClient.handleAuthFailure();
            }
          }

          handler.next(err);
        },
      ),
    );

    return dio;
  }
}
