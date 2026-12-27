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

  static Map<String, dynamic> _decodeJsonString(String rawBody) {
    try {
      final decoded = json.decode(rawBody);
      if (decoded is Map<String, dynamic>) return decoded;
      return {'data': decoded};
    } catch (_) {
      return {'message': rawBody};
    }
  }

  static Map<String, dynamic> _normalizeSync(dynamic data) {
    if (data == null) return <String, dynamic>{};
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String) {
      if (data.trim().isEmpty) return <String, dynamic>{};
      return _decodeJsonString(data);
    }
    return {'data': data};
  }

  static Future<Map<String, dynamic>> _normalizeAsync(dynamic data) async {
    if (data is String && !kIsWeb && data.length > 16384) {
      return Isolate.run(() => _decodeJsonString(data));
    }
    return _normalizeSync(data);
  }

  static ApiException _fromDioException(DioException e) {
    if (e.type == DioExceptionType.cancel) {
      return const ApiException(statusCode: 499, message: 'Request cancelled');
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return const ApiException(statusCode: 408, message: 'Request timed out');
    }
    if (e.type == DioExceptionType.connectionError ||
        e.error is SocketException) {
      ConnectivityService.instance.markOffline();
      return const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    }
    final r = e.response;
    if (r != null) {
      final status = r.statusCode ?? 500;
      if (status == 401) {
        return const ApiException(
          statusCode: 401,
          message: 'Session expired. Please log in again.',
        );
      }
      final body = _normalizeSync(r.data);
      final msg =
          body['message']?.toString() ??
          body['error']?.toString() ??
          'Request failed ($status)';
      return ApiException(statusCode: status, message: msg);
    }
    return ApiException(
      statusCode: 0,
      message: e.message ?? 'Network request failed',
    );
  }

  // ── Token refresh ───────────────────────────────────────────────────────

  static final Map<String, Future<bool>> _inFlightRefreshes = {};

  /// True only when the backend explicitly rejected our refresh token (401/403).
  static bool lastRefreshTokenRejected = false;

  /// Silently refreshes the access token using `/api/auth/refresh`, isolated
  /// per account so rapid account switching can NEVER cross-contaminate tokens
  /// between Account A and Account B.
  static Future<bool> refreshSessionSilently() async {
    final accountKey = (await TokenService.getUserEmail() ?? '')
        .trim()
        .toLowerCase();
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

  /// GET request. Retries once on 401 after token refresh.
  static Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParams,
    bool auth = true,
    String? tempToken,
    CancelToken? cancelToken,
  }) async {
    _log('[API REQUEST] GET $_base$path | Params: $queryParams');
    try {
      final r = await dio.get<dynamic>(
        path,
        queryParameters: queryParams,
        cancelToken: cancelToken,
        options: Options(
          extra: <String, dynamic>{
            'auth': auth,
            'tempToken': ?tempToken,
          },
        ),
      );
      _log(
        '[API RESPONSE] GET $_base$path | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseData(r.data))}',
      );
      return await _normalizeAsync(r.data);
    } on DioException catch (e) {
      _log('[API ERROR] GET $_base$path | $e');
      throw _fromDioException(e);
    }
  }

  /// POST request. Retries once on 401 after token refresh.
  static Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    bool auth = true,
    String? tempToken,
    CancelToken? cancelToken,
  }) async {
    _log('[API REQUEST] POST $_base$path | Body: ${_logBody(body)}');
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
          },
        ),
      );
      _log(
        '[API RESPONSE] POST $_base$path | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseData(r.data))}',
      );
      return await _normalizeAsync(r.data);
    } on DioException catch (e) {
      _log('[API ERROR] POST $_base$path | $e');
      throw _fromDioException(e);
    }
  }

  /// PUT request. Retries once on 401 after token refresh.
  static Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    String? tempToken,
  }) async {
    _log('[API REQUEST] PUT $_base$path | Body: ${_logBody(body)}');
    try {
      final r = await dio.put<dynamic>(
        path,
        data: body ?? const <String, dynamic>{},
        options: Options(
          headers: const <String, dynamic>{'Content-Type': 'application/json'},
          extra: <String, dynamic>{
            'auth': auth,
            'tempToken': ?tempToken,
          },
        ),
      );
      _log(
        '[API RESPONSE] PUT $_base$path | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseData(r.data))}',
      );
      return await _normalizeAsync(r.data);
    } on DioException catch (e) {
      _log('[API ERROR] PUT $_base$path | $e');
      throw _fromDioException(e);
    }
  }

  /// PATCH request. Retries once on 401 after token refresh.
  static Future<Map<String, dynamic>> patch(
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
  }) async {
    _log('[API REQUEST] PATCH $_base$path | Body: ${_logBody(body)}');
    try {
      final r = await dio.patch<dynamic>(
        path,
        data: body ?? const <String, dynamic>{},
        options: Options(
          headers: const <String, dynamic>{'Content-Type': 'application/json'},
          extra: <String, dynamic>{'auth': auth},
        ),
      );
      _log(
        '[API RESPONSE] PATCH $_base$path | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseData(r.data))}',
      );
      return await _normalizeAsync(r.data);
    } on DioException catch (e) {
      _log('[API ERROR] PATCH $_base$path | $e');
      throw _fromDioException(e);
    }
  }

  /// DELETE request. Retries once on 401 after token refresh.
  static Future<Map<String, dynamic>> delete(
    String path, {
    Map<String, String>? queryParams,
    bool auth = true,
  }) async {
    _log('[API REQUEST] DELETE $_base$path');
    try {
      final r = await dio.delete<dynamic>(
        path,
        queryParameters: queryParams,
        options: Options(extra: <String, dynamic>{'auth': auth}),
      );
      _log(
        '[API RESPONSE] DELETE $_base$path | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseData(r.data))}',
      );
      return await _normalizeAsync(r.data);
    } on DioException catch (e) {
      _log('[API ERROR] DELETE $_base$path | $e');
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
