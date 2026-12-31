import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api_client.dart';
import 'connectivity_service.dart';
import 'session_coordinator.dart';

final dioProvider = Provider<Dio>((ref) => DioClient.instance);

/// Each HTTP operation carries an immutable owner in RequestOptions.extra.
class DioClient {
  static final Dio instance = createConfiguredDio();
  static final Dio refreshClient = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      followRedirects: false,
    ),
  );
  static int _requestId = 0;

  static Dio createConfiguredDio({String? baseUrl}) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl ?? ApiClient.baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        headers: const {
          'Accept': 'application/json',
          'Accept-Encoding': 'gzip',
        },
      ),
    );
    attachSessionInterceptor(dio);
    return dio;
  }

  static DioException _stale(RequestOptions options) {
    options.extra['_staleEpochError'] = true;
    options.extra['_suppressErrorToast'] = true;
    return DioException.requestCancelled(
      requestOptions: options,
      reason: 'Superseded account request',
    );
  }

  static void attachSessionInterceptor(Dio dio) {
    final manager = AccountSessionManager.instance;
    bool owns(RequestOptions options) {
      final session = options.extra['_session'] as AccountSession?;
      return session == null || manager.owns(session);
    }

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          try {
            final auth = options.extra['auth'] != false;
            final suppliedToken = options.extra['tempToken'] as String?;
            final session = options.extra.containsKey('_session')
                ? options.extra['_session'] as AccountSession?
                : auth && suppliedToken == null
                ? manager.requestSession
                : null;
            options.extra['_session'] = session;
            options.extra['_requestEpoch'] = session?.epoch;
            options.extra['_sessionId'] = session?.id;
            options.extra['_requestAccount'] = session?.email;
            options.extra['_requestId'] ??= ++_requestId;
            options.extra['_operationType'] = options.method;
            if (!owns(options)) return handler.reject(_stale(options));
            final base = Uri.parse(dio.options.baseUrl);
            final trusted =
                options.uri.hasAuthority &&
                base.hasAuthority &&
                options.uri.origin == base.origin;
            final headers = <String, dynamic>{
              for (final entry in options.headers.entries)
                if (entry.key.toLowerCase() != 'authorization')
                  entry.key: entry.value,
            };
            if (auth && trusted) {
              options.followRedirects = false;
              options.cancelToken ??= session?.cancelToken;
              final token =
                  suppliedToken ??
                  (session == null
                      ? null
                      : await ApiClient.accessTokenForRequest(
                          session,
                          checkExpiry: options.extra['_retried'] != true,
                        ));
              if (!owns(options)) return handler.reject(_stale(options));
              if (options.cancelToken?.cancelError case final cancellation?) {
                return handler.reject(cancellation);
              }
              if (token != null && token.isNotEmpty) {
                headers['Authorization'] = 'Bearer $token';
              }
            }
            options.headers = headers;
            if (kDebugMode) {
              debugPrint(
                '[API_REQUEST] epoch=${session?.epoch} '
                'requestId=${options.extra['_requestId']} method=${options.method}',
              );
            }
            handler.next(options);
          } catch (error, stack) {
            if (!owns(options)) return handler.reject(_stale(options));
            handler.reject(
              DioException(
                requestOptions: options,
                error: error,
                stackTrace: stack,
              ),
            );
          }
        },
        onResponse: (response, handler) {
          final req = response.requestOptions;
          if (!owns(req)) return handler.reject(_stale(req));
          final session = req.extra['_session'] as AccountSession?;
          if (req.extra['_retried'] == true && session != null) {
            ApiClient.authLog(
              'AUTH_REQUEST_SUCCESS',
              session.email,
              'epoch=${session.epoch} requestId=${req.extra['_requestId']} status=${response.statusCode}',
            );
          }
          ConnectivityService.instance.markOnline();
          if (kDebugMode) {
            debugPrint(
              '[API_RESPONSE] epoch=${req.extra['_requestEpoch']} '
              'requestId=${req.extra['_requestId']} status=${response.statusCode}',
            );
          }
          handler.next(response);
        },
        onError: (error, handler) async {
          final req = error.requestOptions;
          if (!owns(req)) return handler.next(_stale(req));
          if (error.type == DioExceptionType.connectionError ||
              error.error is SocketException) {
            ConnectivityService.instance.markOffline();
          }
          final session = req.extra['_session'] as AccountSession?;
          if (session == null ||
              req.extra['_retried'] == true ||
              error.response?.statusCode != 401 ||
              req.headers['Authorization'] == null) {
            return handler.next(error);
          }
          final code = ApiClient.authenticationErrorCode(error.response?.data);
          final rejectedBeforeProcessing = code == 'TOKEN_EXPIRED';
          final safeRead = req.method == 'GET' || req.method == 'HEAD';
          final recoverable =
              rejectedBeforeProcessing ||
              code == 'TOKEN_INVALID' ||
              code == 'SESSION_REVOKED' ||
              code == 'SESSION_INVALIDATED';
          if (!recoverable) return handler.next(error);
          try {
            await ApiClient.accessTokenForRequest(
              session,
              rejectedAccessToken: (req.headers['Authorization'] as String)
                  .substring(7),
            );
            if (!owns(req)) return handler.next(_stale(req));
            if (req.cancelToken?.cancelError case final cancellation?) {
              return handler.next(cancellation);
            }
            // Only the documented JWT-filter expiry rejection proves that a
            // write did not reach its controller. Never replay a raw stream.
            if ((safeRead || rejectedBeforeProcessing) && req.data is! Stream) {
              final retry = req.copyWith(
                data: req.data is FormData
                    ? (req.data as FormData).clone()
                    : req.data,
                extra: {...req.extra, '_retried': true},
              );
              ApiClient.authLog(
                'AUTH_REQUEST_RETRY',
                session.email,
                'epoch=${session.epoch} requestId=${req.extra['_requestId']} attempt=1',
              );
              final response = await dio.fetch<dynamic>(retry);
              if (!owns(req)) return handler.next(_stale(req));
              return handler.resolve(response);
            }
          } on DioException catch (retryError) {
            return handler.next(retryError);
          } catch (failure, stack) {
            if (!owns(req)) return handler.next(_stale(req));
            return handler.next(
              DioException(
                requestOptions: req,
                error: failure,
                stackTrace: stack,
              ),
            );
          }
          handler.next(error);
        },
      ),
    );
  }
}
