import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'api_exception.dart';
import 'connectivity_service.dart';
import 'dio_client.dart';
import 'session_coordinator.dart';
import 'token_service.dart';

/// Central HTTP client for all BNX Mail API calls, backed by [Dio].
///
/// Features:
/// - Reads BASE_URL from flutter_dotenv
/// - Automatically injects Authorization header via [DioClient]
/// - 401 → auto refreshes token → retries once
/// - Uniform error parsing into [ApiException]
/// - Gzip compression & background isolate JSON decoding for large payloads
class ApiClient {
  static String get baseUrl => _base;

  static String get _base {
    try {
      return dotenv.env['BASE_URL'] ?? 'https://api.bnxmail.com';
    } catch (_) {
      return 'https://api.bnxmail.com';
    }
  }

  static Dio get dio => DioClient.instance;

  /// Debug-only logging so release builds do not spend CPU/string building on
  /// every request/response.
  static void _log(String message) {
    if (kDebugMode) {
      print(message);
    }
  }

  // ── Low-level helpers ───────────────────────────────────────────────────

  static Map<String, dynamic> _decodeJsonString(
    String rawBody, {
    int? statusCode,
  }) {
    try {
      final decoded = json.decode(rawBody);
      if (decoded is Map<String, dynamic>) return decoded;
      return {'data': decoded};
    } catch (_) {
      final isSuccess =
          statusCode != null && statusCode >= 200 && statusCode < 300;
      if (isSuccess) {
        return <String, dynamic>{
          'success': true,
          'rawBody': rawBody,
          'message': '',
        };
      }
      return <String, dynamic>{'message': rawBody};
    }
  }

  static Map<String, dynamic> _normalizeSync(
    dynamic data, {
    int? statusCode,
  }) {
    final isSuccess =
        statusCode != null && statusCode >= 200 && statusCode < 300;
    if (data == null) {
      return isSuccess
          ? <String, dynamic>{'success': true}
          : <String, dynamic>{};
    }
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String) {
      if (data.trim().isEmpty) {
        return isSuccess
            ? <String, dynamic>{'success': true}
            : <String, dynamic>{};
      }
      return _decodeJsonString(data, statusCode: statusCode);
    }
    return isSuccess
        ? <String, dynamic>{'success': true, 'data': data}
        : <String, dynamic>{'data': data};
  }

  static Future<Map<String, dynamic>> _normalizeAsync(
    dynamic data, {
    int? statusCode,
  }) async {
    if (data is String && !kIsWeb && data.length > 16384) {
      return Isolate.run(
        () => _decodeJsonString(data, statusCode: statusCode),
      );
    }
    return _normalizeSync(data, statusCode: statusCode);
  }

  /// Exposed helper for unit tests verifying safe handling of non-JSON 200
  /// responses without throwing [FormatException].
  @visibleForTesting
  static Future<Map<String, dynamic>> normalizeResponseForTesting(
    dynamic data, {
    int? statusCode = 200,
  }) => _normalizeAsync(data, statusCode: statusCode);

  static ApiException _fromDioException(DioException e) {
    final bool isStale = e.requestOptions.extra['_staleEpochError'] == true;
    final bool suppressToast =
        isStale || e.requestOptions.extra['_suppressErrorToast'] == true;
    if (e.type == DioExceptionType.cancel) {
      return ApiException(
        statusCode: 499,
        message: 'Request cancelled',
        isStale: isStale,
        suppressToast: true,
      );
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return ApiException(
        statusCode: 408,
        message: 'Request timed out',
        isStale: isStale,
        suppressToast: suppressToast,
      );
    }
    if (e.type == DioExceptionType.connectionError ||
        e.error is SocketException) {
      ConnectivityService.instance.markOffline();
      return ApiException(
        statusCode: 0,
        message: 'No internet connection',
        isStale: isStale,
        suppressToast: suppressToast,
      );
    }
    final r = e.response;
    if (r != null) {
      final status = r.statusCode ?? 500;
      if (status == 401) {
        return ApiException(
          statusCode: 401,
          message: isStale
              ? 'Superseded session request'
              : 'Session expired. Please log in again.',
          isStale: isStale,
          suppressToast: suppressToast,
        );
      }
      final body = _normalizeSync(r.data, statusCode: status);
      final msg =
          body['message']?.toString() ??
          body['error']?.toString() ??
          'Request failed ($status)';
      return ApiException(
        statusCode: status,
        message: msg,
        isStale: isStale,
        suppressToast: suppressToast,
      );
    }
    return ApiException(
      statusCode: 0,
      message: e.message ?? 'Network request failed',
      isStale: isStale,
      suppressToast: suppressToast,
    );
  }

  // ── In-flight Request Deduplication ─────────────────────────────────────

  static final Map<String, Future<Map<String, dynamic>>> _inFlightGets = {};
  static final Map<String, Future<Map<String, dynamic>>>
      _inFlightCasboxDelivered = {};

  /// Canonical key for per-`(accountEmail, epoch, method, path, query)` GET
  /// coalescing.
  static String buildDedupeKey({
    required String accountEmail,
    required int epoch,
    required String method,
    required String path,
    Map<String, String>? queryParams,
  }) {
    final sortedQuery = (queryParams == null || queryParams.isEmpty)
        ? ''
        : (queryParams.entries.toList()
              ..sort((a, b) => a.key.compareTo(b.key)))
            .map((e) => '${e.key}=${e.value}')
            .join('&');
    return '${SessionCoordinator.normalizeKey(accountEmail)}|e$epoch|${method.toUpperCase()}|$path|$sortedQuery';
  }

  /// Clears in-flight coalescing tables (e.g. on logout or in unit tests).
  static void resetInFlightDedupe() {
    _inFlightGets.clear();
    _inFlightCasboxDelivered.clear();
  }

  static String _resolveRequestAccount(String? explicitAccount) {
    if (explicitAccount != null && explicitAccount.trim().isNotEmpty) {
      return SessionCoordinator.normalizeKey(explicitAccount);
    }
    return SessionCoordinator.instance.activeAccountEmail;
  }

  static String _ctxTag(int epoch, String account) =>
      '[epoch=$epoch account=${account.isEmpty ? "none" : account}]';

  // ── Token refresh ───────────────────────────────────────────────────────

  static final Map<String, Future<bool>> _inFlightRefreshes = {};

  /// True only when the backend explicitly rejected our refresh token (401/403).
  static bool lastRefreshTokenRejected = false;

  /// Silently refreshes the access token using `/api/auth/refresh`, isolated
  /// per account so rapid account switching can NEVER cross-contaminate tokens
  /// between Account A and Account B.
  static Future<bool> refreshSessionSilently({String? targetEmail}) async {
    final fallbackEmail = (await TokenService.getUserEmail() ?? '')
        .trim()
        .toLowerCase();
    final accountKey = (targetEmail != null && targetEmail.trim().isNotEmpty)
        ? targetEmail.trim().toLowerCase()
        : fallbackEmail;
    final active = _inFlightRefreshes[accountKey];
    if (active != null) return active;

    final future = _performSilentRefresh(accountKey).whenComplete(() {
      _inFlightRefreshes.remove(accountKey);
    });
    _inFlightRefreshes[accountKey] = future;
    return future;
  }

  static Future<bool> _performSilentRefresh(String startEmail) async {
    lastRefreshTokenRejected = false;
    final activeEmail = (await TokenService.getUserEmail() ?? '')
        .trim()
        .toLowerCase();
    // Never read another account's refresh token from the active slot.
    if (startEmail.isNotEmpty &&
        activeEmail.isNotEmpty &&
        activeEmail != startEmail) {
      return false;
    }
    final refresh = await TokenService.getRefreshToken();
    if (refresh == null || refresh.isEmpty) return false;
    try {
      DioClient.refreshClient.options.baseUrl = _base;
      final r = await DioClient.refreshClient.post<dynamic>(
        '/api/auth/refresh',
        data: <String, dynamic>{'refreshToken': refresh},
        options: Options(
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      if (r.statusCode == 200) {
        final body = _normalizeSync(r.data);
        final data = body['data'] as Map<String, dynamic>? ?? body;
        final newAccess = data['accessToken']?.toString() ?? '';
        final newRefresh = data['refreshToken']?.toString() ?? refresh;
        if (newAccess.isNotEmpty) {
          final currentEmail = (await TokenService.getUserEmail() ?? '')
              .trim()
              .toLowerCase();
          // Always persist the refreshed tokens under the ORIGINAL account
          // that initiated the refresh — never under a newly switched account.
          if (startEmail.isNotEmpty) {
            final savedName = currentEmail == startEmail
                ? (await TokenService.getUserName() ?? '')
                : '';
            await TokenService.saveAccountToRegistry(
              email: startEmail,
              name: savedName,
              accessToken: newAccess,
              refreshToken: newRefresh,
            );
          }
          // Only overwrite the active session tokens if the active account
          // has NOT changed while the refresh request was in flight.
          if (startEmail.isEmpty || currentEmail == startEmail) {
            await TokenService.saveTokens(
              accessToken: newAccess,
              refreshToken: newRefresh,
            );
          } else {
            return false;
          }
          return true;
        }
      } else if (r.statusCode == 401 || r.statusCode == 403) {
        lastRefreshTokenRejected = true;
      }
    } catch (_) {
      // Offline / timeout: transient, never a token revocation.
    }
    return false;
  }

  static Future<void> handleAuthFailure() async {
    if (lastRefreshTokenRejected) {
      await TokenService.clearActiveSessionPreservingAccounts();
    }
  }

  static void resetRefreshState() {
    lastRefreshTokenRejected = false;
    _inFlightRefreshes.clear();
  }

  static Map<String, dynamic> _redactBody(Map<String, dynamic>? body) {
    if (body == null) return {};
    const sensitive = {
      'password',
      'newPassword',
      'currentPassword',
      'refreshToken',
      'accessToken',
      'deviceToken',
      'token',
      'otp',
    };
    return body.map((key, value) {
      if (sensitive.contains(key.toLowerCase())) {
        return MapEntry(key, value == null ? null : '<redacted>');
      }
      if (value is Map<String, dynamic>) {
        return MapEntry(key, _redactBody(value));
      }
      if (value is List) {
        return MapEntry(
          key,
          value
              .map((v) => v is Map<String, dynamic> ? _redactBody(v) : v)
              .toList(),
        );
      }
      return MapEntry(key, value);
    });
  }

  static String _logBody(Map<String, dynamic>? body) {
    if (!kDebugMode) return '<hidden>';
    return _redactBody(body).toString();
  }

  static String _logResponseData(dynamic data) {
    if (!kDebugMode) return '<hidden>';
    try {
      final dynamic decoded = data is String ? json.decode(data) : data;
      if (decoded is Map<String, dynamic>) {
        return _redactBody(decoded).toString();
      }
      if (decoded is List) {
        return decoded
            .map((v) => v is Map<String, dynamic> ? _redactBody(v) : v)
            .toList()
            .toString();
      }
      return decoded.toString();
    } catch (_) {
      return '<non-json body>';
    }
  }

  static String _trimLog(String value) =>
      value.length > 300 ? '${value.substring(0, 300)}...' : value;

  // ── Binary / Multipart helpers ──────────────────────────────────────────

  /// GETs raw bytes with the shared 401-refresh-and-retry policy.
  static Future<Uint8List> getRawBytes(
    String path, {
    Map<String, String>? queryParams,
    Duration timeout = const Duration(seconds: 60),
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await dio.get<List<int>>(
        path,
        queryParameters: queryParams,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: timeout,
        ),
      );
      return Uint8List.fromList(response.data ?? const <int>[]);
    } on DioException catch (e) {
      throw _fromDioException(e);
    }
  }

  /// Uploads multipart/form-data with automatic 401 refresh + fresh FormData retry.
  static Future<Map<String, dynamic>> uploadFormData(
    String path, {
    required Future<FormData> Function() formDataBuilder,
    Duration timeout = const Duration(seconds: 60),
    CancelToken? cancelToken,
  }) async {
    Future<Response<dynamic>> sendOnce({bool retried = false}) async {
      final formData = await formDataBuilder();
      return dio.post<dynamic>(
        path,
        data: formData,
        cancelToken: cancelToken,
        options: Options(
          sendTimeout: timeout,
          receiveTimeout: timeout,
          extra: <String, dynamic>{'_retried': retried},
        ),
      );
    }

    try {
      final res = await sendOnce();
      _log('[API RESPONSE] POST $_base$path | Status: ${res.statusCode}');
      return await _normalizeAsync(res.data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        final refreshed = await refreshSessionSilently();
        if (refreshed) {
          try {
            final retryRes = await sendOnce(retried: true);
            _log(
              '[API RESPONSE RETRY] POST $_base$path | Status: ${retryRes.statusCode}',
            );
            return await _normalizeAsync(retryRes.data);
          } on DioException catch (retryErr) {
            throw _fromDioException(retryErr);
          }
        } else {
          await handleAuthFailure();
        }
      }
      throw _fromDioException(e);
    }
  }

  // ── Public API methods ──────────────────────────────────────────────────

  /// GET request. Retries once on 401 after token refresh, binds the request
  /// to `(epoch, accountEmail)`, and coalesces concurrent identical GETs per
  /// `(accountEmail, epoch, method, path, query)`.
  static Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParams,
    bool auth = true,
    String? tempToken,
    CancelToken? cancelToken,
    String? accountEmail,
    int? switchEpoch,
    bool dedupe = true,
  }) async {
    final int reqEpoch = switchEpoch ?? SessionCoordinator.instance.epoch;
    final String reqAccount = auth && tempToken == null
        ? _resolveRequestAccount(accountEmail)
        : '';
    final String tag = _ctxTag(reqEpoch, reqAccount);

    final bool canDedupe =
        dedupe &&
        auth &&
        tempToken == null &&
        cancelToken == null;
    final String? dedupeKey = canDedupe
        ? buildDedupeKey(
            accountEmail: reqAccount,
            epoch: reqEpoch,
            method: 'GET',
            path: path,
            queryParams: queryParams,
          )
        : null;

    if (dedupeKey != null) {
      final existing = _inFlightGets[dedupeKey];
      if (existing != null) {
        _log('[API REQUEST] $tag DEDUPE GET $_base$path | Params: $queryParams');
        return existing;
      }
    }

    Future<Map<String, dynamic>> execute() async {
      _log('[API REQUEST] $tag GET $_base$path | Params: $queryParams');
      try {
        final r = await dio.get<dynamic>(
          path,
          queryParameters: queryParams,
          cancelToken: cancelToken,
          options: Options(
            extra: <String, dynamic>{
              'auth': auth,
              'tempToken': ?tempToken,
              if (auth && tempToken == null) '_requestEpoch': reqEpoch,
              if (auth && tempToken == null) '_switchEpoch': reqEpoch,
              if (auth && tempToken == null && reqAccount.isNotEmpty)
                '_requestAccount': reqAccount,
            },
          ),
        );
        _log(
          '[API RESPONSE] $tag GET $_base$path | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseData(r.data))}',
        );
        return await _normalizeAsync(r.data, statusCode: r.statusCode);
      } on DioException catch (e) {
        _log('[API ERROR] $tag GET $_base$path | $e');
        throw _fromDioException(e);
      }
    }

    if (dedupeKey == null) {
      return execute();
    }

    final future = execute();
    _inFlightGets[dedupeKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightGets[dedupeKey], future)) {
        _inFlightGets.remove(dedupeKey);
      }
    }
  }

  /// POST request. Retries once on 401 after token refresh, binds the request
  /// to `(epoch, accountEmail)`, and applies an in-flight guard for
  /// `POST /api/casbox/delivered`.
  static Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    bool auth = true,
    String? tempToken,
    CancelToken? cancelToken,
    String? accountEmail,
    int? switchEpoch,
  }) async {
    final int reqEpoch = switchEpoch ?? SessionCoordinator.instance.epoch;
    final String reqAccount = auth && tempToken == null
        ? _resolveRequestAccount(accountEmail)
        : '';
    final String tag = _ctxTag(reqEpoch, reqAccount);

    final bool isCasboxDelivered =
        path == '/api/casbox/delivered' && cancelToken == null && auth;
    final String deliveredKey = '$reqAccount|e$reqEpoch';
    if (isCasboxDelivered) {
      final existing = _inFlightCasboxDelivered[deliveredKey];
      if (existing != null) {
        _log('[API REQUEST] $tag DEDUPE POST $_base$path');
        return existing;
      }
    }

    Future<Map<String, dynamic>> execute() async {
      _log('[API REQUEST] $tag POST $_base$path | Body: ${_logBody(body)}');
      try {
        final r = await dio.post<dynamic>(
          path,
          data: body ?? const <String, dynamic>{},
          queryParameters: queryParams,
          cancelToken: cancelToken,
          options: Options(
            headers: const <String, dynamic>{'Content-Type': 'application/json'},
            extra: <String, dynamic>{
              'auth': auth,
              'tempToken': ?tempToken,
              if (auth && tempToken == null) '_requestEpoch': reqEpoch,
              if (auth && tempToken == null) '_switchEpoch': reqEpoch,
              if (auth && tempToken == null && reqAccount.isNotEmpty)
                '_requestAccount': reqAccount,
            },
          ),
        );
        _log(
          '[API RESPONSE] $tag POST $_base$path | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseData(r.data))}',
        );
        return await _normalizeAsync(r.data, statusCode: r.statusCode);
      } on DioException catch (e) {
        _log('[API ERROR] $tag POST $_base$path | $e');
        throw _fromDioException(e);
      }
    }

    if (!isCasboxDelivered) {
      return execute();
    }

    final future = execute();
    _inFlightCasboxDelivered[deliveredKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightCasboxDelivered[deliveredKey], future)) {
        _inFlightCasboxDelivered.remove(deliveredKey);
      }
    }
  }

  /// PUT request. Retries once on 401 after token refresh.
  static Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    String? tempToken,
    String? accountEmail,
    int? switchEpoch,
  }) async {
    final int reqEpoch = switchEpoch ?? SessionCoordinator.instance.epoch;
    final String reqAccount = auth && tempToken == null
        ? _resolveRequestAccount(accountEmail)
        : '';
    final String tag = _ctxTag(reqEpoch, reqAccount);
    _log('[API REQUEST] $tag PUT $_base$path | Body: ${_logBody(body)}');
    try {
      final r = await dio.put<dynamic>(
        path,
        data: body ?? const <String, dynamic>{},
        options: Options(
          headers: const <String, dynamic>{'Content-Type': 'application/json'},
          extra: <String, dynamic>{
            'auth': auth,
            'tempToken': ?tempToken,
            if (auth && tempToken == null) '_requestEpoch': reqEpoch,
            if (auth && tempToken == null) '_switchEpoch': reqEpoch,
            if (auth && tempToken == null && reqAccount.isNotEmpty)
              '_requestAccount': reqAccount,
          },
        ),
      );
      _log(
        '[API RESPONSE] $tag PUT $_base$path | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseData(r.data))}',
      );
      return await _normalizeAsync(r.data, statusCode: r.statusCode);
    } on DioException catch (e) {
      _log('[API ERROR] $tag PUT $_base$path | $e');
      throw _fromDioException(e);
    }
  }

  /// PATCH request. Retries once on 401 after token refresh.
  static Future<Map<String, dynamic>> patch(
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    String? accountEmail,
    int? switchEpoch,
  }) async {
    final int reqEpoch = switchEpoch ?? SessionCoordinator.instance.epoch;
    final String reqAccount = auth ? _resolveRequestAccount(accountEmail) : '';
    final String tag = _ctxTag(reqEpoch, reqAccount);
    _log('[API REQUEST] $tag PATCH $_base$path | Body: ${_logBody(body)}');
    try {
      final r = await dio.patch<dynamic>(
        path,
        data: body ?? const <String, dynamic>{},
        options: Options(
          headers: const <String, dynamic>{'Content-Type': 'application/json'},
          extra: <String, dynamic>{
            'auth': auth,
            if (auth) '_requestEpoch': reqEpoch,
            if (auth) '_switchEpoch': reqEpoch,
            if (auth && reqAccount.isNotEmpty) '_requestAccount': reqAccount,
          },
        ),
      );
      _log(
        '[API RESPONSE] $tag PATCH $_base$path | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseData(r.data))}',
      );
      return await _normalizeAsync(r.data, statusCode: r.statusCode);
    } on DioException catch (e) {
      _log('[API ERROR] $tag PATCH $_base$path | $e');
      throw _fromDioException(e);
    }
  }

  /// DELETE request. Retries once on 401 after token refresh.
  static Future<Map<String, dynamic>> delete(
    String path, {
    Map<String, String>? queryParams,
    bool auth = true,
    String? accountEmail,
    int? switchEpoch,
  }) async {
    final int reqEpoch = switchEpoch ?? SessionCoordinator.instance.epoch;
    final String reqAccount = auth ? _resolveRequestAccount(accountEmail) : '';
    final String tag = _ctxTag(reqEpoch, reqAccount);
    _log('[API REQUEST] $tag DELETE $_base$path');
    try {
      final r = await dio.delete<dynamic>(
        path,
        queryParameters: queryParams,
        options: Options(
          extra: <String, dynamic>{
            'auth': auth,
            if (auth) '_requestEpoch': reqEpoch,
            if (auth) '_switchEpoch': reqEpoch,
            if (auth && reqAccount.isNotEmpty) '_requestAccount': reqAccount,
          },
        ),
      );
      _log(
        '[API RESPONSE] $tag DELETE $_base$path | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseData(r.data))}',
      );
      return await _normalizeAsync(r.data, statusCode: r.statusCode);
    } on DioException catch (e) {
      _log('[API ERROR] $tag DELETE $_base$path | $e');
      throw _fromDioException(e);
    }
  }

  /// Uploads attachment to draft via multipart/form-data and returns server metadata.
  static Future<Map<String, dynamic>?> uploadAttachment(
    String draftId,
    String filePath,
  ) async {
    final res = await uploadFormData(
      '/api/mail/drafts/$draftId/attachments',
      formDataBuilder: () async => FormData.fromMap({
        'file': await MultipartFile.fromFile(
          filePath,
          filename: filePath.split(Platform.pathSeparator).last,
        ),
      }),
    );
    final data = res['data'];
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return null;
  }

  /// Uploads user profile picture via multipart/form-data.
  /// Supports either [filePath] or raw [bytes] (with optional [filename]).
  static Future<Map<String, dynamic>> uploadProfilePicture(
    String? filePath, {
    Uint8List? bytes,
    String? filename,
  }) async {
    final resolvedFilename =
        filename ??
        (filePath != null && filePath.contains('.')
            ? filePath.split(kIsWeb ? '/' : Platform.pathSeparator).last
            : 'avatar.jpg');
    final ext = resolvedFilename.split('.').last.toLowerCase();
    final mediaType = DioMediaType('image', ext == 'png' ? 'png' : 'jpeg');

    Future<MultipartFile> buildMultipartFile() async {
      if (bytes != null && bytes.isNotEmpty) {
        return MultipartFile.fromBytes(
          bytes,
          filename: resolvedFilename,
          contentType: mediaType,
        );
      }
      if (filePath == null || filePath.isEmpty) {
        throw const ApiException(
          statusCode: 400,
          message: 'No image data or file provided for profile picture upload.',
        );
      }
      if (filePath.startsWith('data:image/') || filePath.contains(';base64,')) {
        final commaIndex = filePath.indexOf(',');
        final base64Str = commaIndex != -1
            ? filePath.substring(commaIndex + 1)
            : filePath;
        return MultipartFile.fromBytes(
          base64Decode(base64Str.trim()),
          filename: resolvedFilename,
          contentType: mediaType,
        );
      }
      final file = File(filePath);
      if (file.existsSync()) {
        return MultipartFile.fromFile(
          filePath,
          filename: resolvedFilename,
          contentType: mediaType,
        );
      }
      try {
        return MultipartFile.fromBytes(
          base64Decode(filePath.trim()),
          filename: resolvedFilename,
          contentType: mediaType,
        );
      } catch (_) {
        throw ApiException(
          statusCode: 400,
          message: 'Invalid image file path or data: $filePath',
        );
      }
    }

    _log(
      '[API REQUEST] POST $_base/api/users/profile-picture (multipart/form-data, file: $resolvedFilename)',
    );
    return uploadFormData(
      '/api/users/profile-picture',
      formDataBuilder: () async => FormData.fromMap({
        'file': await buildMultipartFile(),
      }),
      timeout: const Duration(seconds: 45),
    );
  }
}
