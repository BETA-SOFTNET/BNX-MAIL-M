import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'account_vault.dart';
import 'api_exception.dart';
import 'connectivity_service.dart';
import 'dio_client.dart';
import 'session_coordinator.dart';
import 'token_service.dart';
import 'request_coordinator.dart';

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
    if (e.error case final ApiException failure) return failure;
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
      final body = _normalizeSync(r.data, statusCode: status);
      final msg =
          body['message']?.toString() ??
          body['error']?.toString() ??
          (status == 401
              ? 'Authentication rejected'
              : 'Request failed ($status)');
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

  static final _requests = RequestCoordinator<Map<String, dynamic>>();
  static final _refreshes = RequestCoordinator<bool>();
  static final Map<String, int> _rejectedRefreshVersions = {};

  @visibleForTesting
  static void resetInFlightDedupe() => _requests.clear();

  static String buildDedupeKey({
    required String accountEmail,
    required int epoch,
    required String method,
    required String path,
    Map<String, String>? queryParams,
  }) => RequestCoordinator.canonicalJson([
    accountEmail,
    epoch,
    method,
    Uri.parse(path).normalizePath().toString(),
    queryParams,
  ]);

  @visibleForTesting
  static DateTime Function() authClock = DateTime.now;

  static DateTime authNow() => authClock();

  static const _refreshWindow = Duration(seconds: 60);
  static const _reauthenticationRequired = ApiException(
    statusCode: 401,
    message: 'Session expired. Please log in again.',
  );
  static const _renewalUnavailable = ApiException(
    statusCode: 503,
    message: 'Could not renew your session. Please try again.',
  );

  static String? authenticationErrorCode(dynamic body) =>
      _normalizeSync(body)['errorCode']?.toString();

  static void authLog(String event, String email, [String details = '']) {
    if (kDebugMode) {
      debugPrint(
        '[$event] account=${email.hashCode.toRadixString(16)} $details',
      );
    }
  }

  /// Resolves credentials for this exact session. A refresh can update its
  /// vault record without changing the session epoch or remounting providers.
  static Future<String> accessTokenForRequest(
    AccountSession session, {
    String? rejectedAccessToken,
    bool checkExpiry = true,
  }) async {
    try {
      _verify(session);
      final record = await TokenService.vault.getAccount(session.email);
      _verify(session);
      if (record == null ||
          _rejectedRefreshVersions[session.email] ==
              session.credentialVersion) {
        throw _reauthenticationRequired;
      }
      final expiry = record.accessTokenExpiry;
      final needsRefresh =
          checkExpiry &&
          expiry != null &&
          !expiry.isAfter(authClock().add(_refreshWindow));
      final pending = _refreshes.pending(
        _refreshKey(session.email, session.credentialVersion),
      );
      if (pending != null || needsRefresh || rejectedAccessToken != null) {
        if (pending != null) {
          authLog('TOKEN_REFRESH_COALESCED', session.email);
        } else {
          authLog(
            'AUTH_TOKEN_CHECK',
            session.email,
            'epoch=${session.epoch} reason=${rejectedAccessToken == null ? 'near_expiry' : 'rejected'}',
          );
        }
        final renewed =
            await (pending ??
                _refresh(
                  session.email,
                  session.credentialVersion,
                  rejectedAccessToken ?? record.accessToken,
                ));
        _verify(session);
        if (!renewed) throw _cancelled;
        final current = await TokenService.vault.getAccount(session.email);
        _verify(session);
        if (current == null) throw _reauthenticationRequired;
        return current.accessToken;
      }
      return record.accessToken;
    } on ApiException catch (failure) {
      _verify(session);
      if (identical(failure, _reauthenticationRequired)) {
        authLog('REAUTHENTICATION_REQUIRED', session.email);
        await AccountSessionManager.instance.expireSession(session);
      }
      rethrow;
    }
  }

  static Future<bool> refreshSessionSilently({
    String? targetEmail,
    String? rejectedAccessToken,
  }) async {
    final email = AccountSessionManager.normalizeKey(
      targetEmail ?? AccountSessionManager.instance.requestSession?.email ?? '',
    );
    if (email.isEmpty) return false;
    try {
      return await _refresh(
        email,
        TokenService.vault.credentialVersion(email),
        rejectedAccessToken,
      );
    } on ApiException {
      return false;
    }
  }

  static String _refreshKey(String email, int version) =>
      RequestCoordinator.canonicalJson([email, version]);

  static Future<bool> _refresh(
    String email,
    int version,
    String? rejectedToken,
  ) {
    final vault = TokenService.vault;
    final key = _refreshKey(email, version);
    return _refreshes.run(key, () async {
      try {
        final record = await vault.getAccount(email);
        if (record == null || vault.credentialVersion(email) != version) {
          return false;
        }
        if (_rejectedRefreshVersions[email] == version ||
            record.refreshToken.isEmpty) {
          throw _reauthenticationRequired;
        }
        if (rejectedToken != null && record.accessToken != rejectedToken) {
          return true;
        }
        authLog('TOKEN_REFRESH_START', email);
        final started = authClock();
        final response = await DioClient.refreshClient.post<dynamic>(
          '$_base/api/auth/refresh',
          data: {'refreshToken': record.refreshToken},
          options: Options(
            contentType: Headers.jsonContentType,
            validateStatus: (code) => code != null && code < 500,
          ),
        );
        if (vault.credentialVersion(email) != version) return false;
        final body = _normalizeSync(response.data);
        final code = authenticationErrorCode(body);
        if ((response.statusCode == 401 && code == 'REFRESH_TOKEN_INVALID') ||
            (response.statusCode == 403 &&
                code == 'ACCOUNT_SUSPENDED_OR_MISMATCH')) {
          _rejectedRefreshVersions[email] = version;
          throw _reauthenticationRequired;
        }
        if (response.statusCode != 200 || body['success'] == false) {
          throw _renewalUnavailable;
        }
        final data = body['data'] is Map<String, dynamic>
            ? body['data'] as Map<String, dynamic>
            : body;
        final accessToken = data['accessToken']?.toString() ?? '';
        if (accessToken.trim().isEmpty) throw _renewalUnavailable;
        final replacement = data['refreshToken']?.toString() ?? '';
        if (replacement.trim().isEmpty) throw _renewalUnavailable;
        final saved = await vault.updateAccountTokens(
          email: email,
          expectedVersion: version,
          expectedRefreshToken: record.refreshToken,
          accessToken: accessToken,
          refreshToken: replacement,
          accessTokenExpiresAt: AccountRecord.accessTokenExpiresAt(
            data,
            started,
          ),
        );
        if (saved) {
          authLog(
            'TOKEN_REFRESH_SUCCESS',
            email,
            'persisted=true rotated=${replacement.isNotEmpty && replacement != record.refreshToken}',
          );
        }
        return saved;
      } on ApiException catch (failure) {
        if (identical(failure, _renewalUnavailable)) {
          authLog('TOKEN_REFRESH_TEMPORARY_FAILURE', email);
        }
        rethrow;
      } on DioException catch (failure) {
        authLog(
          'TOKEN_REFRESH_TEMPORARY_FAILURE',
          email,
          'type=${failure.type.name}',
        );
        throw failure.response == null
            ? _fromDioException(failure)
            : _renewalUnavailable;
      } catch (_) {
        authLog(
          'TOKEN_REFRESH_TEMPORARY_FAILURE',
          email,
          'reason=credential_storage',
        );
        throw _renewalUnavailable;
      }
    }, onJoin: () => authLog('TOKEN_REFRESH_COALESCED', email));
  }

  static const _cancelled = ApiException(
    statusCode: 499,
    message: 'Request cancelled',
    isStale: true,
    suppressToast: true,
  );

  static void _verify(AccountSession? session) {
    if (session != null && !AccountSessionManager.instance.owns(session)) {
      throw _cancelled;
    }
  }

  static AccountSession? _binding({
    bool auth = true,
    String? tempToken,
    String? accountEmail,
    int? switchEpoch,
  }) {
    if (!auth || tempToken != null) return null;
    final manager = AccountSessionManager.instance;
    final session = manager.requestSession;
    _verify(session);
    if (session != null &&
        ((switchEpoch != null && switchEpoch != session.epoch) ||
            (accountEmail != null &&
                accountEmail.trim().isNotEmpty &&
                AccountSessionManager.normalizeKey(accountEmail) !=
                    session.email))) {
      throw _cancelled;
    }
    if (session == null && (accountEmail?.trim().isNotEmpty ?? false)) {
      throw _cancelled;
    }
    return session;
  }

  static Future<Uint8List> getRawBytes(
    String path, {
    Map<String, String>? queryParams,
    Duration timeout = const Duration(seconds: 60),
    CancelToken? cancelToken,
  }) async {
    final session = _binding();
    if (cancelToken != null) session?.track(cancelToken);
    try {
      final response = await dio.get<List<int>>(
        path,
        queryParameters: queryParams,
        cancelToken: cancelToken ?? session?.cancelToken,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: timeout,
          extra: {'_session': session},
        ),
      );
      _verify(session);
      return Uint8List.fromList(response.data ?? const <int>[]);
    } on DioException catch (e) {
      _verify(session);
      throw _fromDioException(e);
    } finally {
      if (cancelToken != null) session?.untrack(cancelToken);
    }
  }

  static Future<Map<String, dynamic>> uploadFormData(
    String path, {
    required Future<FormData> Function() formDataBuilder,
    Duration timeout = const Duration(seconds: 60),
    CancelToken? cancelToken,
  }) async {
    final session = _binding();
    final form = await formDataBuilder();
    _verify(session);
    if (cancelToken != null) session?.track(cancelToken);
    try {
      final response = await dio.post<dynamic>(
        path,
        data: form,
        cancelToken: cancelToken ?? session?.cancelToken,
        options: Options(
          sendTimeout: timeout,
          receiveTimeout: timeout,
          extra: {'_session': session},
        ),
      );
      final result = await _normalizeAsync(
        response.data,
        statusCode: response.statusCode,
      );
      _verify(session);
      return result;
    } on DioException catch (e) {
      _verify(session);
      throw _fromDioException(e);
    } finally {
      if (cancelToken != null) session?.untrack(cancelToken);
    }
  }

  static Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    bool auth = true,
    String? tempToken,
    CancelToken? cancelToken,
    String? accountEmail,
    int? switchEpoch,
    bool dedupe = true,
  }) async {
    final session = _binding(
      auth: auth,
      tempToken: tempToken,
      accountEmail: accountEmail,
      switchEpoch: switchEpoch,
    );
    final delivered = method == 'POST' && path == '/api/casbox/delivered';
    final coalesce =
        auth && tempToken == null && (delivered || (method == 'GET' && dedupe));

    Future<Map<String, dynamic>> execute() async {
      final directToken = coalesce ? null : cancelToken;
      if (directToken != null) session?.track(directToken);
      try {
        final response = await dio.request<dynamic>(
          path,
          data: (method == 'POST' || method == 'PUT' || method == 'PATCH')
              ? body ?? const <String, dynamic>{}
              : null,
          queryParameters: queryParams,
          cancelToken: directToken ?? session?.cancelToken,
          options: Options(
            method: method,
            responseType: delivered ? ResponseType.plain : null,
            contentType:
                body != null ||
                    method == 'POST' ||
                    method == 'PUT' ||
                    method == 'PATCH'
                ? Headers.jsonContentType
                : null,
            extra: {'auth': auth, 'tempToken': tempToken, '_session': session},
          ),
        );
        final result = await _normalizeAsync(
          response.data,
          statusCode: response.statusCode,
        );
        _verify(session);
        final declaredOwner = result['accountEmail'];
        if (session != null &&
            declaredOwner is String &&
            AccountSessionManager.normalizeKey(declaredOwner) !=
                session.email) {
          throw const ApiException(
            statusCode: 502,
            message: 'Unexpected response account',
          );
        }
        if (!delivered && result.containsKey('rawBody')) {
          throw const ApiException(
            statusCode: 502,
            message: 'Invalid API response',
          );
        }
        return result;
      } on DioException catch (e) {
        _verify(session);
        throw _fromDioException(e);
      } finally {
        if (directToken != null) session?.untrack(directToken);
      }
    }

    if (!coalesce) return execute();
    final key = buildDedupeKey(
      accountEmail: session?.email ?? '',
      epoch: session?.epoch ?? 0,
      method: method,
      path: Uri.parse(dio.options.baseUrl).resolve(path).toString(),
      queryParams: queryParams,
    );
    final shared = _requests.run(
      delivered ? '$key|${RequestCoordinator.canonicalJson(body)}' : key,
      execute,
    );
    if (cancelToken == null) return shared;
    return Future.any([
      shared,
      cancelToken.whenCancel.then((_) => throw _cancelled),
    ]);
  }

  static Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParams,
    bool auth = true,
    String? tempToken,
    CancelToken? cancelToken,
    String? accountEmail,
    int? switchEpoch,
    bool dedupe = true,
  }) => _send(
    'GET',
    path,
    queryParams: queryParams,
    auth: auth,
    tempToken: tempToken,
    cancelToken: cancelToken,
    accountEmail: accountEmail,
    switchEpoch: switchEpoch,
    dedupe: dedupe,
  );

  static Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    bool auth = true,
    String? tempToken,
    CancelToken? cancelToken,
    String? accountEmail,
    int? switchEpoch,
  }) => _send(
    'POST',
    path,
    body: body,
    queryParams: queryParams,
    auth: auth,
    tempToken: tempToken,
    cancelToken: cancelToken,
    accountEmail: accountEmail,
    switchEpoch: switchEpoch,
  );

  static Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    String? tempToken,
    String? accountEmail,
    int? switchEpoch,
  }) => _send(
    'PUT',
    path,
    body: body,
    auth: auth,
    tempToken: tempToken,
    accountEmail: accountEmail,
    switchEpoch: switchEpoch,
  );

  static Future<Map<String, dynamic>> patch(
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    String? accountEmail,
    int? switchEpoch,
  }) => _send(
    'PATCH',
    path,
    body: body,
    auth: auth,
    accountEmail: accountEmail,
    switchEpoch: switchEpoch,
  );

  static Future<Map<String, dynamic>> delete(
    String path, {
    Map<String, String>? queryParams,
    bool auth = true,
    String? accountEmail,
    int? switchEpoch,
    String? tempToken,
  }) => _send(
    'DELETE',
    path,
    queryParams: queryParams,
    auth: auth,
    accountEmail: accountEmail,
    switchEpoch: switchEpoch,
    tempToken: tempToken,
  );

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

    return uploadFormData(
      '/api/users/profile-picture',
      formDataBuilder: () async => FormData.fromMap({
        'file': await buildMultipartFile(),
      }),
      timeout: const Duration(seconds: 45),
    );
  }
}
