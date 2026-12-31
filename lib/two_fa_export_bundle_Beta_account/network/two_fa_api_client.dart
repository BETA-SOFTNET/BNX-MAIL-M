import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class TwoFaApiResponse {
  final bool success;
  final String message;
  final dynamic data;
  final int statusCode;

  TwoFaApiResponse({
    required this.success,
    required this.message,
    this.data,
    this.statusCode = 200,
  });

  factory TwoFaApiResponse.fromJson(
    Map<String, dynamic> json, {
    int statusCode = 200,
  }) {
    return TwoFaApiResponse(
      success:
          json['success'] as bool? ?? (statusCode >= 200 && statusCode < 300),
      message:
          json['message'] as String? ??
          json['error'] as String? ??
          (statusCode >= 200 && statusCode < 300
              ? 'Success'
              : 'API Request Failed ($statusCode)'),
      data: json['data'] ?? json,
      statusCode: statusCode,
    );
  }
}

class TwoFaApiClient {
  /// Optional override for unit/widget tests.
  @visibleForTesting
  static http.Client Function()? debugClientFactory;

  /// Optional single-flight refresh callback returning a fresh Bearer token on 401.
  static Future<String?> Function()? onTokenRefresh;
  static Completer<String?>? _refreshCompleter;

  static http.Client _createClient() =>
      debugClientFactory?.call() ?? http.Client();

  static Map<String, String> _buildHeaders({String? token}) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  static Future<String?> _singleFlightRefresh() async {
    final hook = onTokenRefresh;
    if (hook == null) return null;

    final existing = _refreshCompleter;
    if (existing != null) return existing.future;

    final completer = Completer<String?>();
    _refreshCompleter = completer;
    try {
      final newToken = await hook();
      completer.complete(newToken);
      return newToken;
    } catch (_) {
      completer.complete(null);
      return null;
    } finally {
      if (identical(_refreshCompleter, completer)) {
        _refreshCompleter = null;
      }
    }
  }

  static Future<http.Response> _dispatch(
    http.Client client,
    String method,
    Uri uri,
    Map<String, String> headers,
    String? bodyStr,
  ) {
    switch (method) {
      case 'POST':
        return client.post(uri, headers: headers, body: bodyStr);
      case 'DELETE':
        return client.delete(uri, headers: headers);
      case 'GET':
      default:
        return client.get(uri, headers: headers);
    }
  }

  static Future<TwoFaApiResponse> _send(
    String method,
    String url, {
    Map<String, dynamic>? body,
    String? token,
  }) async {
    final client = _createClient();
    try {
      final uri = Uri.parse(url);
      final bodyStr = body != null ? jsonEncode(body) : null;

      var response = await _dispatch(
        client,
        method,
        uri,
        _buildHeaders(token: token),
        bodyStr,
      ).timeout(const Duration(seconds: 15));

      if (response.statusCode == 401 && token != null && token.isNotEmpty) {
        final refreshedToken = await _singleFlightRefresh();
        if (refreshedToken != null && refreshedToken.isNotEmpty) {
          response = await _dispatch(
            client,
            method,
            uri,
            _buildHeaders(token: refreshedToken),
            bodyStr,
          ).timeout(const Duration(seconds: 15));
        }
      }

      dynamic parsed;
      try {
        parsed = jsonDecode(response.body);
      } catch (_) {
        parsed = {'message': response.body};
      }

      if (parsed is Map<String, dynamic>) {
        return TwoFaApiResponse.fromJson(
          parsed,
          statusCode: response.statusCode,
        );
      }
      return TwoFaApiResponse(
        success: response.statusCode >= 200 && response.statusCode < 300,
        message: response.statusCode >= 200 && response.statusCode < 300
            ? 'Success'
            : response.body,
        data: parsed,
        statusCode: response.statusCode,
      );
    } catch (e) {
      return TwoFaApiResponse(
        success: false,
        message: 'Network connection error: $e',
        statusCode: 500,
      );
    } finally {
      client.close();
    }
  }

  static Future<TwoFaApiResponse> get(String url, {String? token}) =>
      _send('GET', url, token: token);

  static Future<TwoFaApiResponse> post(
    String url, {
    Map<String, dynamic>? body,
    String? token,
  }) =>
      _send('POST', url, body: body, token: token);

  static Future<TwoFaApiResponse> delete(String url, {String? token}) =>
      _send('DELETE', url, token: token);
}
