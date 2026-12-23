import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'api_exception.dart';
import 'connectivity_service.dart';
import 'token_service.dart';
import 'package:http_parser/http_parser.dart';

/// Central HTTP client for all BNX Mail API calls.
///
/// Features:
/// - Reads BASE_URL from flutter_dotenv
/// - Automatically injects Authorization header
/// - 401 → auto refreshes token → retries once
/// - Uniform error parsing into [ApiException]
/// - 15-second timeout on all requests
class ApiClient {
  static String get baseUrl => _base;

  static String get _base {
    try {
      return dotenv.env['BASE_URL'] ?? 'https://api.bnxmail.com';
    } catch (_) {
      return 'https://api.bnxmail.com';
    }
  }

  static const Duration _timeout = Duration(seconds: 15);
  static final http.Client _client = http.Client();

  /// Debug-only logging so release builds do not spend CPU/string building on
  /// every request/response.
  static void _log(String message) {
    if (kDebugMode) {
      print(message);
    }
  }

  // ── Low-level helpers ───────────────────────────────────────────────────

  static Future<Map<String, String>> _headers({
    bool auth = true,
    String? tempToken,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Accept-Encoding': 'gzip',
    };
    if (auth) {
      final token = tempToken ?? await TokenService.getAccessToken();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    }
    return headers;
  }

  static Map<String, dynamic> _decodeJsonBody(String rawBody) {
    try {
      final decoded = json.decode(rawBody);
      if (decoded is Map<String, dynamic>) return decoded;
      return {'data': decoded};
    } catch (_) {
      return {'message': rawBody};
    }
  }

  static Map<String, dynamic> _parseBody(http.Response response) =>
      _decodeJsonBody(response.body);

  /// Offloads large JSON response decoding to a background isolate so the UI
  /// thread stays responsive during heavy mailbox syncs.
  static Future<Map<String, dynamic>> _parseBodyAsync(
    http.Response response,
  ) async {
    final rawBody = response.body;
    if (!kIsWeb && rawBody.length > 16384) {
      return Isolate.run(() => _decodeJsonBody(rawBody));
    }
    return _decodeJsonBody(rawBody);
  }

  static ApiException _toException(http.Response r) {
    final body = _parseBody(r);
    final msg =
        body['message']?.toString() ??
        body['error']?.toString() ??
        'Request failed (${r.statusCode})';
    return ApiException(statusCode: r.statusCode, message: msg);
  }

  static void _assertOk(http.Response r) {
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw _toException(r);
    }
  }

  // ── Token refresh ───────────────────────────────────────────────────────

  static Future<bool>? _inFlightRefresh;

  /// True only when the backend explicitly rejected the refresh token
  /// (401/403 from /api/auth/refresh). Transient failures (offline, timeout,
  /// 5xx) must never cause a full logout or registry wipe.
  static bool lastRefreshTokenRejected = false;

  /// Silently refreshes the access token using `/api/auth/refresh`.
  /// Concurrent calls share the same in-flight request to protect rotated tokens.
  static Future<bool> refreshSessionSilently() {
    final active = _inFlightRefresh;
    if (active != null) return active;

    final future = _performSilentRefresh().whenComplete(() {
      _inFlightRefresh = null;
    });
    _inFlightRefresh = future;
    return future;
  }

  static Future<bool> _performSilentRefresh() async {
    lastRefreshTokenRejected = false;
    final refresh = await TokenService.getRefreshToken();
    // No refresh token means there is no session to refresh. This is not a
    // "rejected" token, so keep any registry entries intact.
    if (refresh == null || refresh.isEmpty) return false;
    try {
      final r = await _client
          .post(
            Uri.parse('$_base/api/auth/refresh'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: json.encode({'refreshToken': refresh}),
          )
          .timeout(_timeout);
      if (r.statusCode == 200) {
        final body = _parseBody(r);
        final data = body['data'] as Map<String, dynamic>? ?? body;
        final newAccess = data['accessToken']?.toString() ?? '';
        final newRefresh = data['refreshToken']?.toString() ?? refresh;
        if (newAccess.isNotEmpty) {
          await TokenService.saveTokens(
            accessToken: newAccess,
            refreshToken: newRefresh,
          );
          final email = await TokenService.getUserEmail();
          if (email != null && email.trim().isNotEmpty) {
            final name = await TokenService.getUserName() ?? '';
            await TokenService.saveAccountToRegistry(
              email: email,
              name: name,
              accessToken: newAccess,
              refreshToken: newRefresh,
            );
          }
          return true;
        }
      } else if (r.statusCode == 401 || r.statusCode == 403) {
        // The backend explicitly says the refresh token is invalid/revoked.
        lastRefreshTokenRejected = true;
      }
      // Other non-200 statuses are transient — do not mark as rejected.
    } catch (_) {
      // Offline / timeout: transient, never a token revocation.
    }
    return false;
  }

  static Future<bool> _tryRefresh() => refreshSessionSilently();

  /// Handles a failed authenticated request after a refresh attempt.
  ///
  /// Only clears the *active* session when the refresh token was explicitly
  /// rejected. A transient failure (offline/5xx/timeout) keeps the saved
  /// account registry so the user is not logged out of every account because
  /// of one bad network moment on cold start.
  static Future<void> _handleAuthFailure() async {
    if (lastRefreshTokenRejected) {
      await TokenService.clearActiveSessionPreservingAccounts();
    }
  }

  /// Resets the rejected-token latch after a fresh login so the background
  /// refresh timer resumes for the new session.
  static void resetRefreshState() {
    lastRefreshTokenRejected = false;
    _inFlightRefresh = null;
  }

  /// Masks credential-bearing fields before a request body is printed.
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
              .map(
                (v) => v is Map<String, dynamic> ? _redactBody(v) : v,
              )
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

  /// Redacts credential-bearing fields from a raw JSON response string before
  /// it is printed (login/refresh responses contain access & refresh tokens).
  static String _logResponseBody(String body) {
    if (!kDebugMode) return '<hidden>';
    try {
      final decoded = json.decode(body);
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
      return '<non-json body, ${body.length} chars>';
    }
  }

  static String _trimLog(String value) =>
      value.length > 300 ? '${value.substring(0, 300)}...' : value;

  /// Sends binary/multipart requests with the same 401-refresh-and-retry policy
  /// used by the JSON helpers. The builder is invoked again for the retry so a
  /// fresh multipart stream is always used.
  static Future<http.Response> _sendBinaryWithRetry({
    required Uri uri,
    required Future<http.MultipartRequest> Function() multipartBuilder,
    required String method,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    http.Response response;
    try {
      final req = await multipartBuilder();
      final streamed = await _client.send(req).timeout(timeout);
      response = await http.Response.fromStream(streamed);
    } on SocketException {
      ConnectivityService.instance.markOffline();
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException {
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }
    ConnectivityService.instance.markOnline();
    _log('[API RESPONSE] $method $uri | Status: ${response.statusCode}');

    if (response.statusCode == 401) {
      final refreshed = await _tryRefresh();
      if (refreshed) {
        try {
          final retryReq = await multipartBuilder();
          final retryStreamed = await _client.send(retryReq).timeout(timeout);
          response = await http.Response.fromStream(retryStreamed);
          _log(
            '[API RESPONSE RETRY] $method $uri | Status: ${response.statusCode}',
          );
        } on SocketException {
          ConnectivityService.instance.markOffline();
          throw const ApiException(
            statusCode: 0,
            message: 'No internet connection',
          );
        } on TimeoutException {
          throw const ApiException(
            statusCode: 408,
            message: 'Request timed out',
          );
        }
      } else {
        await _handleAuthFailure();
        throw const ApiException(
          statusCode: 401,
          message: 'Session expired. Please log in again.',
        );
      }
    }
    _assertOk(response);
    return response;
  }

  /// GETs raw bytes with the shared 401-refresh-and-retry policy.
  static Future<http.Response> getRaw(
    String path, {
    Map<String, String>? queryParams,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final uri = Uri.parse('$_base$path').replace(queryParameters: queryParams);
    final headers = await _headers(auth: true);
    http.Response response;
    try {
      response = await _client.get(uri, headers: headers).timeout(timeout);
    } on SocketException {
      ConnectivityService.instance.markOffline();
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException {
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }
    ConnectivityService.instance.markOnline();

    if (response.statusCode == 401) {
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: true);
        try {
          response = await _client
              .get(uri, headers: retryHeaders)
              .timeout(timeout);
        } on SocketException {
          ConnectivityService.instance.markOffline();
          throw const ApiException(
            statusCode: 0,
            message: 'No internet connection',
          );
        } on TimeoutException {
          throw const ApiException(
            statusCode: 408,
            message: 'Request timed out',
          );
        }
      } else {
        await _handleAuthFailure();
        throw const ApiException(
          statusCode: 401,
          message: 'Session expired. Please log in again.',
        );
      }
    }
    _assertOk(response);
    return response;
  }

  /// Uploads multipart/form-data with the shared 401-refresh-and-retry policy.
  static Future<http.Response> uploadMultipart(
    String path, {
    required Future<http.MultipartRequest> Function() requestBuilder,
    Duration timeout = const Duration(seconds: 60),
  }) {
    return _sendBinaryWithRetry(
      uri: Uri.parse('$_base$path'),
      multipartBuilder: requestBuilder,
      method: 'POST',
      timeout: timeout,
    );
  }

  // ── Public API methods ──────────────────────────────────────────────────

  /// GET request. Retries once on 401 after token refresh.
  static Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParams,
    bool auth = true,
    String? tempToken,
  }) async {
    final uri = Uri.parse('$_base$path').replace(queryParameters: queryParams);
    final headers = await _headers(auth: auth, tempToken: tempToken);
    final loggedHeaders = Map<String, String>.from(headers)
      ..remove('Authorization');

    // Using simple print/debugPrint to fulfill requirement: 'Add comprehensive logging for every API request and response'
    _log('[API REQUEST] GET $uri | Headers: $loggedHeaders');

    http.Response r;
    try {
      r = await _client.get(uri, headers: headers).timeout(_timeout);
      ConnectivityService.instance.markOnline();
      _log(
        '[API RESPONSE] GET $uri | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseBody(r.body))}',
      );
    } on SocketException catch (e) {
      ConnectivityService.instance.markOffline();
      _log('[API ERROR] GET $uri | SocketException: $e');
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException catch (e) {
      _log('[API ERROR] GET $uri | TimeoutException: $e');
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }

    if (r.statusCode == 401 && auth) {
      _log('[API INFO] GET $uri returned 401. Attempting token refresh...');
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: auth);
        try {
          r = await _client.get(uri, headers: retryHeaders).timeout(_timeout);
          _log(
            '[API RESPONSE RETRY] GET $uri | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseBody(r.body))}',
          );
        } catch (e) {
          _log('[API ERROR RETRY] GET $uri | Exception: $e');
          throw const ApiException(
            statusCode: 401,
            message: 'Session expired. Please log in again.',
          );
        }
      } else {
        _log('[API ERROR] Token refresh failed. Clearing active session only (registry preserved).');
        await _handleAuthFailure();
        throw const ApiException(
          statusCode: 401,
          message: 'Session expired. Please log in again.',
        );
      }
    }

    _assertOk(r);
    return _parseBodyAsync(r);
  }

  /// POST request. Retries once on 401 after token refresh.
  static Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    bool auth = true,
    String? tempToken,
  }) async {
    final uri = Uri.parse('$_base$path').replace(queryParameters: queryParams);
    final headers = await _headers(auth: auth, tempToken: tempToken);
    final loggedHeaders = Map<String, String>.from(headers)
      ..remove('Authorization');

    _log('[API REQUEST] POST $uri | Headers: $loggedHeaders | Body: ${_logBody(body)}');

    http.Response r;
    try {
      r = await _client
          .post(uri, headers: headers, body: json.encode(body ?? {}))
          .timeout(_timeout);
      ConnectivityService.instance.markOnline();
      _log(
        '[API RESPONSE] POST $uri | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseBody(r.body))}',
      );
    } on SocketException catch (e) {
      ConnectivityService.instance.markOffline();
      _log('[API ERROR] POST $uri | SocketException: $e');
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException catch (e) {
      _log('[API ERROR] POST $uri | TimeoutException: $e');
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }

    if (r.statusCode == 401 && auth) {
      _log('[API INFO] POST $uri returned 401. Attempting token refresh...');
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: auth);
        try {
          r = await _client
              .post(uri, headers: retryHeaders, body: json.encode(body ?? {}))
              .timeout(_timeout);
          _log(
            '[API RESPONSE RETRY] POST $uri | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseBody(r.body))}',
          );
        } catch (e) {
          _log('[API ERROR RETRY] POST $uri | Exception: $e');
          throw const ApiException(
            statusCode: 401,
            message: 'Session expired. Please log in again.',
          );
        }
      } else {
        _log('[API ERROR] Token refresh failed. Clearing active session only (registry preserved).');
        await _handleAuthFailure();
        throw const ApiException(
          statusCode: 401,
          message: 'Session expired. Please log in again.',
        );
      }
    }

    _assertOk(r);
    return _parseBodyAsync(r);
  }

  /// PUT request.
  static Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    String? tempToken,
  }) async {
    final uri = Uri.parse('$_base$path');
    final headers = await _headers(auth: auth, tempToken: tempToken);
    final loggedHeaders = Map<String, String>.from(headers)
      ..remove('Authorization');

    _log('[API REQUEST] PUT $uri | Headers: $loggedHeaders | Body: ${_logBody(body)}');

    http.Response r;
    try {
      r = await _client
          .put(uri, headers: headers, body: json.encode(body ?? {}))
          .timeout(_timeout);
      ConnectivityService.instance.markOnline();
      _log(
        '[API RESPONSE] PUT $uri | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseBody(r.body))}',
      );
    } on SocketException catch (e) {
      ConnectivityService.instance.markOffline();
      _log('[API ERROR] PUT $uri | SocketException: $e');
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException catch (e) {
      _log('[API ERROR] PUT $uri | TimeoutException: $e');
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }

    if (r.statusCode == 401 && auth) {
      _log('[API INFO] PUT $uri returned 401. Attempting token refresh...');
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: auth);
        r = await _client
            .put(uri, headers: retryHeaders, body: json.encode(body ?? {}))
            .timeout(_timeout);
        _log(
          '[API RESPONSE RETRY] PUT $uri | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseBody(r.body))}',
        );
      } else {
        _log('[API ERROR] Token refresh failed. Clearing active session only (registry preserved).');
        await _handleAuthFailure();
        throw const ApiException(statusCode: 401, message: 'Session expired.');
      }
    }
    _assertOk(r);
    return _parseBodyAsync(r);
  }

  /// PATCH request.
  static Future<Map<String, dynamic>> patch(
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
  }) async {
    final uri = Uri.parse('$_base$path');
    final headers = await _headers(auth: auth);
    final loggedHeaders = Map<String, String>.from(headers)
      ..remove('Authorization');

    _log('[API REQUEST] PATCH $uri | Headers: $loggedHeaders | Body: ${_logBody(body)}');

    http.Response r;
    try {
      r = await _client
          .patch(uri, headers: headers, body: json.encode(body ?? {}))
          .timeout(_timeout);
      ConnectivityService.instance.markOnline();
      _log(
        '[API RESPONSE] PATCH $uri | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseBody(r.body))}',
      );
    } on SocketException catch (e) {
      ConnectivityService.instance.markOffline();
      _log('[API ERROR] PATCH $uri | SocketException: $e');
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException catch (e) {
      _log('[API ERROR] PATCH $uri | TimeoutException: $e');
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }

    if (r.statusCode == 401 && auth) {
      _log('[API INFO] PATCH $uri returned 401. Attempting token refresh...');
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: auth);
        r = await _client
            .patch(uri, headers: retryHeaders, body: json.encode(body ?? {}))
            .timeout(_timeout);
        _log(
          '[API RESPONSE RETRY] PATCH $uri | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseBody(r.body))}',
        );
      } else {
        _log('[API ERROR] Token refresh failed. Clearing active session only (registry preserved).');
        await _handleAuthFailure();
        throw const ApiException(statusCode: 401, message: 'Session expired.');
      }
    }
    _assertOk(r);
    return _parseBodyAsync(r);
  }

  /// DELETE request.
  static Future<Map<String, dynamic>> delete(
    String path, {
    Map<String, String>? queryParams,
    bool auth = true,
  }) async {
    final uri = Uri.parse('$_base$path').replace(queryParameters: queryParams);
    final headers = await _headers(auth: auth);
    final loggedHeaders = Map<String, String>.from(headers)
      ..remove('Authorization');

    _log('[API REQUEST] DELETE $uri | Headers: $loggedHeaders');

    http.Response r;
    try {
      r = await _client.delete(uri, headers: headers).timeout(_timeout);
      ConnectivityService.instance.markOnline();
      _log(
        '[API RESPONSE] DELETE $uri | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseBody(r.body))}',
      );
    } on SocketException catch (e) {
      ConnectivityService.instance.markOffline();
      _log('[API ERROR] DELETE $uri | SocketException: $e');
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException catch (e) {
      _log('[API ERROR] DELETE $uri | TimeoutException: $e');
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }

    if (r.statusCode == 401 && auth) {
      _log('[API INFO] DELETE $uri returned 401. Attempting token refresh...');
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: auth);
        r = await _client.delete(uri, headers: retryHeaders).timeout(_timeout);
        _log(
          '[API RESPONSE RETRY] DELETE $uri | Status: ${r.statusCode} | Body: ${_trimLog(_logResponseBody(r.body))}',
        );
      } else {
        _log('[API ERROR] Token refresh failed. Clearing active session only (registry preserved).');
        await _handleAuthFailure();
        throw const ApiException(statusCode: 401, message: 'Session expired.');
      }
    }
    _assertOk(r);
    return _parseBodyAsync(r);
  }

  /// Uploads attachment to draft via multipart/form-data.
  static Future<void> uploadAttachment(String draftId, String filePath) async {
    Future<http.MultipartRequest> buildRequest() async {
      final headers = await _headers(auth: true);
      headers.remove('Content-Type');
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$_base/api/mail/drafts/$draftId/attachments'),
      );
      request.headers.addAll(headers);
      request.files.add(await http.MultipartFile.fromPath('file', filePath));
      return request;
    }

    await uploadMultipart(
      '/api/mail/drafts/$draftId/attachments',
      requestBuilder: buildRequest,
    );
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
    final mediaType = MediaType('image', ext == 'png' ? 'png' : 'jpeg');

    Future<List<http.MultipartFile>> buildFiles() async {
      if (bytes != null && bytes.isNotEmpty) {
        return [
          http.MultipartFile.fromBytes(
            'file',
            bytes,
            filename: resolvedFilename,
            contentType: mediaType,
          ),
        ];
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
        return [
          http.MultipartFile.fromBytes(
            'file',
            base64Decode(base64Str.trim()),
            filename: resolvedFilename,
            contentType: mediaType,
          ),
        ];
      }
      final file = File(filePath);
      if (file.existsSync()) {
        return [
          await http.MultipartFile.fromPath(
            'file',
            filePath,
            filename: resolvedFilename,
            contentType: mediaType,
          ),
        ];
      }
      try {
        return [
          http.MultipartFile.fromBytes(
            'file',
            base64Decode(filePath.trim()),
            filename: resolvedFilename,
            contentType: mediaType,
          ),
        ];
      } catch (_) {
        throw ApiException(
          statusCode: 400,
          message: 'Invalid image file path or data: $filePath',
        );
      }
    }

    Future<http.MultipartRequest> buildRequest() async {
      final headers = await _headers(auth: true);
      headers.remove('Content-Type');
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$_base/api/users/profile-picture'),
      );
      request.headers.addAll(headers);
      request.files.addAll(await buildFiles());
      return request;
    }

    _log(
      '[API REQUEST] POST $_base/api/users/profile-picture (multipart/form-data, file: $resolvedFilename)',
    );
    final response = await uploadMultipart(
      '/api/users/profile-picture',
      requestBuilder: buildRequest,
      timeout: const Duration(seconds: 45),
    );
    _log(
      '[API RESPONSE] POST /api/users/profile-picture | Status: ${response.statusCode} | Body: ${_trimLog(_logResponseBody(response.body))}',
    );
    return _parseBody(response);
  }
}
