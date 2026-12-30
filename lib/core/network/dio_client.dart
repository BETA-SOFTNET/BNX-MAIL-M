import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api_client.dart';
import 'connectivity_service.dart';
import 'session_coordinator.dart';
import 'token_service.dart';

/// Singleton Riverpod provider for the configured [Dio] HTTP client.
final dioProvider = Provider<Dio>((ref) => DioClient.instance);

/// Centralized [Dio] instance with gzip compression, sensible timeouts,
/// epoch/account-bound Authorization injection, stale-epoch 401/403 isolation,
/// and per-account single-flight 401 token refresh + retry.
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

  /// Public factory so unit tests can attach mock [HttpClientAdapter]s to an
  /// isolated [Dio] instance using the exact same production interceptor.
  static Dio createConfiguredDio({String? baseUrl}) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl ?? ApiClient.baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        headers: const <String, dynamic>{
          'Accept': 'application/json',
          'Accept-Encoding': 'gzip',
        },
      ),
    );
    attachSessionInterceptor(dio);
    return dio;
  }

  /// Attaches the atomic session, auth binding, and stale 401/403 interceptor
  /// to [dio].
  static void attachSessionInterceptor(Dio dio) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          // Keep baseUrl synced in case dotenv loaded after first frame.
          if (options.baseUrl.isEmpty) {
            options.baseUrl = ApiClient.baseUrl;
          }

          final bool useAuth = options.extra['auth'] != false;
          final String? tempToken = options.extra['tempToken'] as String?;
          final coordinator = SessionCoordinator.instance;

          // Bind every authenticated request to its originating epoch and
          // accountEmail so a late response or 401/403 can NEVER cross-contaminate
          // a newly switched account.
          if (useAuth && tempToken == null) {
            final int boundEpoch =
                (options.extra['_requestEpoch'] as int?) ??
                (options.extra['_switchEpoch'] as int?) ??
                coordinator.epoch;
            final String boundAccount = SessionCoordinator.normalizeKey(
              (options.extra['_requestAccount'] as String?) ??
                  coordinator.activeAccountEmail,
            );
            options.extra['_requestEpoch'] = boundEpoch;
            options.extra['_switchEpoch'] = boundEpoch;
            if (boundAccount.isNotEmpty) {
              options.extra['_requestAccount'] = boundAccount;
            }

            // If this request was already superseded before dispatch, abort
            // immediately instead of sending mismatched account/token headers.
            if (!coordinator.isCurrent(
              boundEpoch,
              boundAccount.isEmpty ? null : boundAccount,
            )) {
              options.extra['_staleEpochError'] = true;
              options.extra['_suppressErrorToast'] = true;
              return handler.reject(
                DioException.requestCancelled(
                  requestOptions: options,
                  reason:
                      'Aborted stale request before dispatch (epoch $boundEpoch, account $boundAccount)',
                ),
              );
            }
          }

          if (useAuth && !options.headers.containsKey('Authorization')) {
            final String? boundAccount =
                options.extra['_requestAccount'] as String?;
            final int? boundEpoch = options.extra['_requestEpoch'] as int?;
            final token = tempToken ??
                ((boundAccount != null && boundAccount.isNotEmpty)
                    ? await TokenService.getAccessTokenForAccount(boundAccount)
                    : await TokenService.getAccessToken());

            // Re-check after async token lookup so a switch occurring mid-lookup
            // cannot dispatch the request with a mismatched token.
            if (tempToken == null &&
                boundEpoch != null &&
                !coordinator.isCurrent(
                  boundEpoch,
                  (boundAccount != null && boundAccount.isNotEmpty)
                      ? boundAccount
                      : null,
                )) {
              options.extra['_staleEpochError'] = true;
              options.extra['_suppressErrorToast'] = true;
              return handler.reject(
                DioException.requestCancelled(
                  requestOptions: options,
                  reason:
                      'Aborted stale request after token lookup (epoch $boundEpoch, account $boundAccount)',
                ),
              );
            }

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
          final int? reqEpoch =
              (req.extra['_requestEpoch'] as int?) ??
              (req.extra['_switchEpoch'] as int?);
          final String? reqAccount = req.extra['_requestAccount'] as String?;
          final coordinator = SessionCoordinator.instance;
          final bool staleRequest =
              !isTempToken &&
              reqEpoch != null &&
              !coordinator.isCurrent(
                reqEpoch,
                (reqAccount != null && reqAccount.isNotEmpty)
                    ? reqAccount
                    : null,
              );

          final int? statusCode = err.response?.statusCode;
          final bool isAuthOrForbidden =
              statusCode == 401 || statusCode == 403;

          // Suppress stale-epoch 401/403 completely: no token refresh, no
          // overwriting new account tokens, no logout, no UI error toast.
          if (staleRequest && (isAuthOrForbidden || err.type == DioExceptionType.cancel)) {
            req.extra['_staleEpochError'] = true;
            req.extra['_suppressErrorToast'] = true;
            return handler.next(err);
          }

          // Also guard against a 403/401 arriving after active email changed
          // in TokenService even before an epoch listener finished firing.
          if (!isTempToken && isAuthOrForbidden && reqAccount != null && reqAccount.isNotEmpty) {
            final currentActive = SessionCoordinator.normalizeKey(
              coordinator.activeAccountEmail,
            );
            if (currentActive.isNotEmpty && currentActive != reqAccount) {
              req.extra['_staleEpochError'] = true;
              req.extra['_suppressErrorToast'] = true;
              return handler.next(err);
            }
          }

          if (statusCode == 401 &&
              useAuth &&
              !alreadyRetried &&
              !isFormData &&
              !staleRequest) {
            final refreshed = await ApiClient.refreshSessionSilently(
              targetEmail: reqAccount,
            );
            // Re-check epoch after async refresh so a superseded account's
            // request NEVER retries using the newly active account's token.
            if (reqEpoch != null &&
                !isTempToken &&
                !coordinator.isCurrent(
                  reqEpoch,
                  (reqAccount != null && reqAccount.isNotEmpty)
                      ? reqAccount
                      : null,
                )) {
              req.extra['_staleEpochError'] = true;
              req.extra['_suppressErrorToast'] = true;
              return handler.next(err);
            }
            if (refreshed) {
              final newToken = (reqAccount != null && reqAccount.isNotEmpty)
                  ? await TokenService.getAccessTokenForAccount(reqAccount)
                  : await TokenService.getAccessToken();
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
                coordinator.isCurrent(
                  reqEpoch,
                  (reqAccount != null && reqAccount.isNotEmpty)
                      ? reqAccount
                      : null,
                )) {
              await ApiClient.handleAuthFailure();
            }
          }

          handler.next(err);
        },
      ),
    );
  }

  static Dio _createDio() {
    final dio = createConfiguredDio(baseUrl: ApiClient.baseUrl);
    return dio;
  }
}
