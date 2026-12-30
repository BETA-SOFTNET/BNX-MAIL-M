import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_exceptions.dart';

/// Callback signature allowing host application to supply its current auth token.
typedef BitToolTokenProvider = Future<String?> Function();

/// Central HTTP Client for making API requests across Bit Tool modules.
///
/// Powered by a shared [Dio] client with gzip compression and connection pooling.
/// Authentication tokens are provided dynamically by the host application through
/// [tokenProvider] or [staticToken].
class BitToolApiClient {
  final Dio _dio;
  final BitToolTokenProvider? _tokenProvider;
  final String? _staticToken;
  final Duration _timeout;
  final Set<String>? _authorizedOrigins;
  final bool Function()? _isCurrent;

  BitToolApiClient({
    Dio? dio,
    BitToolTokenProvider? tokenProvider,
    String? staticToken,
    Duration timeout = const Duration(seconds: 15),
    Set<String>? authorizedOrigins,
    bool Function()? isCurrent,
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: timeout,
                receiveTimeout: timeout,
                headers: const <String, dynamic>{
                  'Content-Type': 'application/json',
                  'Accept': 'application/json',
                  'Accept-Encoding': 'gzip',
                },
                validateStatus: (_) => true,
              ),
            ),
        _tokenProvider = tokenProvider,
        _staticToken = staticToken,
        _timeout = timeout,
        _authorizedOrigins = authorizedOrigins,
        _isCurrent = isCurrent;

  /// Resolves the current authentication token from static token or provider callback.
  Future<String?> _resolveToken({String? overrideToken}) async {
    if (overrideToken != null && overrideToken.trim().isNotEmpty) {
      return overrideToken.trim();
    }
    final staticToken = _staticToken;
    if (staticToken != null && staticToken.trim().isNotEmpty) {
      return staticToken.trim();
    }
    final tokenProvider = _tokenProvider;
    if (tokenProvider != null) {
      try {
        final token = await tokenProvider();
        return token?.trim();
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[BitToolApiClient] Error resolving token from provider: $e');
        }
      }
    }
    return null;
  }

  /// Builds standard headers including Authorization if token exists.
  Future<Map<String, String>> _buildHeaders({
    required bool auth,
    String? overrideToken,
    Map<String, String>? extraHeaders,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Accept-Encoding': 'gzip',
    };

    final token =
        auth ? await _resolveToken(overrideToken: overrideToken) : null;
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }

    if (extraHeaders != null) {
      headers.addAll(extraHeaders);
      if (!auth) {
        headers.removeWhere((key, _) => key.toLowerCase() == 'authorization');
      }
    }

    return headers;
  }

  Future<dynamic> _request(
    String method,
    Uri uri, {
    dynamic body,
    String? token,
    Map<String, String>? extraHeaders,
  }) async {
    final auth = _authorizedOrigins?.contains(uri.origin) ?? true;
    void verify() {
      if (_isCurrent?.call() == false) {
        throw const BitToolApiException('Account session ended');
      }
    }

    verify();
    final headers = await _buildHeaders(
      auth: auth,
      overrideToken: token,
      extraHeaders: extraHeaders,
    );

    verify();
    if (kDebugMode) debugPrint('[BITTOOL_REQUEST] method=$method');

    try {
      final response = await _dio.requestUri<dynamic>(
        uri,
        data: body,
        options: Options(
          method: method,
          headers: headers,
          sendTimeout: _timeout,
          receiveTimeout: _timeout,
          responseType: ResponseType.plain,
          followRedirects: !headers.containsKey('Authorization'),
          validateStatus: (_) => true,
        ),
      );
      verify();
      final statusCode = response.statusCode ?? 0;
      final rawBody = response.data?.toString() ?? '';
      if (kDebugMode) {
        debugPrint('[BITTOOL_RESPONSE] method=$method status=$statusCode');
      }
      return _handleResponse(statusCode, rawBody);
    } on DioException catch (e) {
      verify();
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        throw const BitToolTimeoutException();
      }
      if (e.type == DioExceptionType.connectionError) {
        throw BitToolNetworkException('Connection failed: ${e.message}');
      }
      final statusCode = e.response?.statusCode;
      if (statusCode != null) {
        return _handleResponse(
          statusCode,
          e.response?.data?.toString() ?? '',
        );
      }
      throw BitToolNetworkException('Connection failed: ${e.message}');
    } on FormatException catch (e) {
      throw BitToolInvalidResponseException('Malformed JSON: ${e.message}');
    } catch (e) {
      if (e is BitToolApiException) rethrow;
      final msg = e.toString();
      if (msg.contains('SocketException') ||
          msg.contains('Failed host lookup') ||
          msg.contains('Network is unreachable')) {
        throw const BitToolNetworkException();
      }
      throw BitToolApiException(msg);
    }
  }

  /// Executes an HTTP GET request.
  Future<dynamic> get(
    Uri uri, {
    String? token,
    Map<String, String>? extraHeaders,
  }) =>
      _request('GET', uri, token: token, extraHeaders: extraHeaders);

  /// Executes an HTTP POST request.
  Future<dynamic> post(
    Uri uri, {
    dynamic body,
    String? token,
    Map<String, String>? extraHeaders,
  }) =>
      _request('POST', uri, body: body, token: token, extraHeaders: extraHeaders);

  /// Executes an HTTP PUT request.
  Future<dynamic> put(
    Uri uri, {
    dynamic body,
    String? token,
    Map<String, String>? extraHeaders,
  }) =>
      _request('PUT', uri, body: body, token: token, extraHeaders: extraHeaders);

  /// Executes an HTTP DELETE request.
  Future<dynamic> delete(
    Uri uri, {
    dynamic body,
    String? token,
    Map<String, String>? extraHeaders,
  }) =>
      _request('DELETE', uri, body: body, token: token, extraHeaders: extraHeaders);

  /// Standardized response validator and decoder.
  dynamic _handleResponse(int code, String rawBody) {
    final body = rawBody.trim();

    if (code == 204 || (body.isEmpty && code >= 200 && code < 300)) {
      return {'success': true, 'statusCode': code};
    }

    dynamic decoded;
    if (body.isNotEmpty) {
      try {
        decoded = jsonDecode(body);
      } catch (_) {
        if (code >= 200 && code < 300) {
          return body;
        }
        throw BitToolInvalidResponseException(
          'Server returned status $code with non-JSON body: $body',
        );
      }
    }

    if (code >= 200 && code < 300) {
      return decoded;
    }

    String errorMsg = 'HTTP $code';
    if (decoded is Map) {
      errorMsg = decoded['message']?.toString() ??
          decoded['error']?.toString() ??
          decoded['msg']?.toString() ??
          'HTTP $code Error';
    }

    switch (code) {
      case 401:
        throw BitToolUnauthorizedException(errorMsg);
      case 403:
        throw BitToolForbiddenException(errorMsg);
      case 404:
        throw BitToolNotFoundException(errorMsg);
      case 400:
      case 422:
        throw BitToolValidationException(
          errorMsg,
          statusCode: code,
          responseBody: body,
        );
      default:
        if (code >= 500) {
          throw BitToolServerException(
            errorMsg,
            statusCode: code,
            responseBody: body,
          );
        }
        throw BitToolApiException(
          errorMsg,
          statusCode: code,
          responseBody: body,
        );
    }
  }
}
