import 'dart:async';
import 'dart:convert';
import 'dart:io';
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

  // ── Low-level helpers ───────────────────────────────────────────────────

  static Future<Map<String, String>> _headers({
    bool auth = true,
    String? tempToken,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    if (auth) {
      final token = tempToken ?? await TokenService.getAccessToken();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    }
    return headers;
  }

  static Map<String, dynamic> _parseBody(http.Response response) {
    try {
      final decoded = json.decode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
      return {'data': decoded};
    } catch (_) {
      return {'message': response.body};
    }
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
    final refresh = await TokenService.getRefreshToken();
    if (refresh == null || refresh.isEmpty) return false;
    try {
      final r = await http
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
      }
    } catch (_) {}
    return false;
  }

  static Future<bool> _tryRefresh() => refreshSessionSilently();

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
      final streamed = await multipartBuilder()
          .then((r) => r.send())
          .timeout(timeout);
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
    print('[API RESPONSE] $method $uri | Status: ${response.statusCode}');

    if (response.statusCode == 401) {
      final refreshed = await _tryRefresh();
      if (refreshed) {
        try {
          final retryStreamed = await multipartBuilder()
              .then((r) => r.send())
              .timeout(timeout);
          response = await http.Response.fromStream(retryStreamed);
          print(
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
        await TokenService.clearAll();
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
      response = await http.get(uri, headers: headers).timeout(timeout);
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
          response = await http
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
        await TokenService.clearAll();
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
    print('[API REQUEST] GET $uri | Headers: $loggedHeaders');

    http.Response r;
    try {
      r = await http.get(uri, headers: headers).timeout(_timeout);
      ConnectivityService.instance.markOnline();
      print(
        '[API RESPONSE] GET $uri | Status: ${r.statusCode} | Body: ${r.body.length > 300 ? "${r.body.substring(0, 300)}..." : r.body}',
      );
    } on SocketException catch (e) {
      ConnectivityService.instance.markOffline();
      print('[API ERROR] GET $uri | SocketException: $e');
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException catch (e) {
      print('[API ERROR] GET $uri | TimeoutException: $e');
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }

    if (r.statusCode == 401 && auth) {
      print('[API INFO] GET $uri returned 401. Attempting token refresh...');
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: auth);
        try {
          r = await http.get(uri, headers: retryHeaders).timeout(_timeout);
          print(
            '[API RESPONSE RETRY] GET $uri | Status: ${r.statusCode} | Body: ${r.body.length > 300 ? "${r.body.substring(0, 300)}..." : r.body}',
          );
        } catch (e) {
          print('[API ERROR RETRY] GET $uri | Exception: $e');
          throw const ApiException(
            statusCode: 401,
            message: 'Session expired. Please log in again.',
          );
        }
      } else {
        print('[API ERROR] Token refresh failed. Clearing tokens.');
        await TokenService.clearAll();
        throw const ApiException(
          statusCode: 401,
          message: 'Session expired. Please log in again.',
        );
      }
    }

    _assertOk(r);
    return _parseBody(r);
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

    print('[API REQUEST] POST $uri | Headers: $loggedHeaders | Body: $body');

    http.Response r;
    try {
      r = await http
          .post(uri, headers: headers, body: json.encode(body ?? {}))
          .timeout(_timeout);
      ConnectivityService.instance.markOnline();
      print(
        '[API RESPONSE] POST $uri | Status: ${r.statusCode} | Body: ${r.body.length > 300 ? "${r.body.substring(0, 300)}..." : r.body}',
      );
    } on SocketException catch (e) {
      ConnectivityService.instance.markOffline();
      print('[API ERROR] POST $uri | SocketException: $e');
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException catch (e) {
      print('[API ERROR] POST $uri | TimeoutException: $e');
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }

    if (r.statusCode == 401 && auth) {
      print('[API INFO] POST $uri returned 401. Attempting token refresh...');
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: auth);
        try {
          r = await http
              .post(uri, headers: retryHeaders, body: json.encode(body ?? {}))
              .timeout(_timeout);
          print(
            '[API RESPONSE RETRY] POST $uri | Status: ${r.statusCode} | Body: ${r.body.length > 300 ? "${r.body.substring(0, 300)}..." : r.body}',
          );
        } catch (e) {
          print('[API ERROR RETRY] POST $uri | Exception: $e');
          throw const ApiException(
            statusCode: 401,
            message: 'Session expired. Please log in again.',
          );
        }
      } else {
        print('[API ERROR] Token refresh failed. Clearing tokens.');
        await TokenService.clearAll();
        throw const ApiException(
          statusCode: 401,
          message: 'Session expired. Please log in again.',
        );
      }
    }

    _assertOk(r);
    return _parseBody(r);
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

    print('[API REQUEST] PUT $uri | Headers: $loggedHeaders | Body: $body');

    http.Response r;
    try {
      r = await http
          .put(uri, headers: headers, body: json.encode(body ?? {}))
          .timeout(_timeout);
      ConnectivityService.instance.markOnline();
      print(
        '[API RESPONSE] PUT $uri | Status: ${r.statusCode} | Body: ${r.body.length > 300 ? "${r.body.substring(0, 300)}..." : r.body}',
      );
    } on SocketException catch (e) {
      ConnectivityService.instance.markOffline();
      print('[API ERROR] PUT $uri | SocketException: $e');
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException catch (e) {
      print('[API ERROR] PUT $uri | TimeoutException: $e');
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }

    if (r.statusCode == 401 && auth) {
      print('[API INFO] PUT $uri returned 401. Attempting token refresh...');
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: auth);
        r = await http
            .put(uri, headers: retryHeaders, body: json.encode(body ?? {}))
            .timeout(_timeout);
        print(
          '[API RESPONSE RETRY] PUT $uri | Status: ${r.statusCode} | Body: ${r.body.length > 300 ? "${r.body.substring(0, 300)}..." : r.body}',
        );
      } else {
        print('[API ERROR] Token refresh failed. Clearing tokens.');
        await TokenService.clearAll();
        throw const ApiException(statusCode: 401, message: 'Session expired.');
      }
    }
    _assertOk(r);
    return _parseBody(r);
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

    print('[API REQUEST] PATCH $uri | Headers: $loggedHeaders | Body: $body');

    http.Response r;
    try {
      r = await http
          .patch(uri, headers: headers, body: json.encode(body ?? {}))
          .timeout(_timeout);
      ConnectivityService.instance.markOnline();
      print(
        '[API RESPONSE] PATCH $uri | Status: ${r.statusCode} | Body: ${r.body.length > 300 ? "${r.body.substring(0, 300)}..." : r.body}',
      );
    } on SocketException catch (e) {
      ConnectivityService.instance.markOffline();
      print('[API ERROR] PATCH $uri | SocketException: $e');
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException catch (e) {
      print('[API ERROR] PATCH $uri | TimeoutException: $e');
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }

    if (r.statusCode == 401 && auth) {
      print('[API INFO] PATCH $uri returned 401. Attempting token refresh...');
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: auth);
        r = await http
            .patch(uri, headers: retryHeaders, body: json.encode(body ?? {}))
            .timeout(_timeout);
        print(
          '[API RESPONSE RETRY] PATCH $uri | Status: ${r.statusCode} | Body: ${r.body.length > 300 ? "${r.body.substring(0, 300)}..." : r.body}',
        );
      } else {
        print('[API ERROR] Token refresh failed. Clearing tokens.');
        await TokenService.clearAll();
        throw const ApiException(statusCode: 401, message: 'Session expired.');
      }
    }
    _assertOk(r);
    return _parseBody(r);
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

    print('[API REQUEST] DELETE $uri | Headers: $loggedHeaders');

    http.Response r;
    try {
      r = await http.delete(uri, headers: headers).timeout(_timeout);
      ConnectivityService.instance.markOnline();
      print(
        '[API RESPONSE] DELETE $uri | Status: ${r.statusCode} | Body: ${r.body.length > 300 ? "${r.body.substring(0, 300)}..." : r.body}',
      );
    } on SocketException catch (e) {
      ConnectivityService.instance.markOffline();
      print('[API ERROR] DELETE $uri | SocketException: $e');
      throw const ApiException(
        statusCode: 0,
        message: 'No internet connection',
      );
    } on TimeoutException catch (e) {
      print('[API ERROR] DELETE $uri | TimeoutException: $e');
      throw const ApiException(statusCode: 408, message: 'Request timed out');
    }

    if (r.statusCode == 401 && auth) {
      print('[API INFO] DELETE $uri returned 401. Attempting token refresh...');
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retryHeaders = await _headers(auth: auth);
        r = await http.delete(uri, headers: retryHeaders).timeout(_timeout);
        print(
          '[API RESPONSE RETRY] DELETE $uri | Status: ${r.statusCode} | Body: ${r.body.length > 300 ? "${r.body.substring(0, 300)}..." : r.body}',
        );
      } else {
        print('[API ERROR] Token refresh failed. Clearing tokens.');
        await TokenService.clearAll();
        throw const ApiException(statusCode: 401, message: 'Session expired.');
      }
    }
    _assertOk(r);
    return _parseBody(r);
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

    print(
      '[API REQUEST] POST $_base/api/users/profile-picture (multipart/form-data, file: $resolvedFilename)',
    );
    final response = await uploadMultipart(
      '/api/users/profile-picture',
      requestBuilder: buildRequest,
      timeout: const Duration(seconds: 45),
    );
    print(
      '[API RESPONSE] POST /api/users/profile-picture | Status: ${response.statusCode} | Body: ${response.body}',
    );
    return _parseBody(response);
  }
}
