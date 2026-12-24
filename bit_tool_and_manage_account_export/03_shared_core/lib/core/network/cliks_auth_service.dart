import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'account_vault.dart';
import 'token_service.dart';

typedef BnxTokenProvider = Future<String?> Function(String? accountEmail);
typedef CliksTokenProvider = Future<String?> Function(String? accountEmail);

class CliksUser {
  final int id;
  final String name;
  final String email;
  final String role;
  final bool isPrimary;

  const CliksUser({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    required this.isPrimary,
  });

  factory CliksUser.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final parsedId = rawId is int ? rawId : (int.tryParse('$rawId') ?? 0);
    final rawPrimary = json['is_primary'] ?? json['isPrimary'];
    return CliksUser(
      id: parsedId,
      name: (json['name'] ?? json['fullName'] ?? '').toString().trim(),
      email: (json['email'] ?? '').toString().trim().toLowerCase(),
      role: (json['role'] ?? 'USER').toString().trim(),
      isPrimary: rawPrimary == true || rawPrimary?.toString() == 'true',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'role': role,
        'is_primary': isPrimary,
      };
}

class CliksSsoResult {
  final String accessToken;
  final String refreshToken;
  final CliksUser? user;

  const CliksSsoResult({
    required this.accessToken,
    required this.refreshToken,
    this.user,
  });
}

class CliksAuthException implements Exception {
  final int statusCode;
  final String message;
  final String errorCode;
  final bool isSessionExpired;

  const CliksAuthException({
    required this.statusCode,
    required this.message,
    this.errorCode = 'AUTH_ERROR',
    this.isSessionExpired = false,
  });

  bool get isUnauthorized => statusCode == 401;
  bool get isForbidden => statusCode == 403;

  @override
  String toString() =>
      'CliksAuthException(status: $statusCode, code: $errorCode, message: $message)';
}

enum SessionRestoreStatus {
  authenticated,
  degradedOffline,
  reauthRequired,
  noSession,
}

class SessionRestoreOutcome {
  final SessionRestoreStatus status;
  final AccountKey? accountKey;
  final CliksUser? user;
  final String? reason;

  const SessionRestoreOutcome({
    required this.status,
    this.accountKey,
    this.user,
    this.reason,
  });

  bool get canEnterApp =>
      status == SessionRestoreStatus.authenticated ||
      status == SessionRestoreStatus.degradedOffline;
}

/// Centralized authentication, SSO exchange, token refresh, and authorized
/// request coordinator for Cliks Business (`https://api.cliksbusiness.com/api/v1`).
///
/// Strictly separated from BNX Mail (`https://api.bnxmail.com`) authentication:
/// - Exchanges `bnxToken` ONLY at `POST /auth/sso` with `appType: "BUSINESS"`.
/// - Attaches `Authorization: Bearer <cliksAccessToken>` + `x-branch-id`.
/// - Performs single-flight automatic refresh at `POST /auth/refresh` on HTTP 401
///   with at most one retry per request.
/// - Excludes `/auth/sso` and `/auth/refresh` from refresh interception.
/// - Never logs JWTs, refresh tokens, or Authorization header values.
class CliksAuthService {
  static const String defaultBaseUrl = String.fromEnvironment(
    'CLIKS_BOOKS_API_URL',
    defaultValue: 'https://api.cliksbusiness.com/api/v1',
  );

  static const String bnxBaseUrl = String.fromEnvironment(
    'BNX_MAIL_API_URL',
    defaultValue: 'https://api.bnxmail.com',
  );

  static const String appType = 'BUSINESS';

  static final CliksAuthService instance = CliksAuthService();

  final String baseUrl;
  final http.Client _client;
  final BnxTokenProvider? _customBnxTokenProvider;
  final Duration timeout;

  /// Callback invoked when refresh fails / session is revoked or expired.
  void Function(String message)? onSessionExpired;

  /// Callback invoked when a specific account requires re-authentication.
  void Function(AccountKey key, String reason)? onAccountReauthRequired;

  /// Callback invoked when a specific account enters degraded offline mode.
  void Function(AccountKey key)? onAccountDegradedOffline;

  /// Callback invoked whenever `/auth/sso` or `/auth/me` resolves a user.
  void Function(CliksUser user)? onUserUpdated;

  /// Optional provider returning the currently selected branch scope.
  String? Function()? branchIdProvider;

  // Single-flight concurrency locks and in-memory token mirrors per account key.
  final Map<String, Future<CliksSsoResult>> _inFlightSso = {};
  final Map<String, Future<String?>> _inFlightRefresh = {};
  final Map<String, Future<CliksUser?>> _inFlightMe = {};
  final Map<String, String> _memoryAccessTokens = {};
  final Map<String, String> _memoryRefreshTokens = {};
  final Map<String, CliksUser> _memoryUsers = {};
  int _authGeneration = 0;
  String? _currentBranchId;

  CliksAuthService({
    String? baseUrl,
    http.Client? client,
    BnxTokenProvider? bnxTokenProvider,
    this.timeout = const Duration(seconds: 25),
    this.onSessionExpired,
    this.onUserUpdated,
    this.branchIdProvider,
  })  : baseUrl = _normalizeBaseUrl(baseUrl ?? defaultBaseUrl),
        _client = client ?? http.Client(),
        _customBnxTokenProvider = bnxTokenProvider;

  static String _normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return defaultBaseUrl;
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  /// Strips an accidental leading `Bearer ` prefix and trims whitespace.
  static String normalizeBearerToken(String? rawToken) {
    var t = (rawToken ?? '').trim();
    if (t.toLowerCase().startsWith('bearer ')) {
      t = t.substring(7).trim();
    }
    return t;
  }

  /// Sanitizes branch/showroom scope before mapping to `x-branch-id`.
  static String? sanitizeBranchId(String? branchId) {
    final raw = (branchId ?? '').trim();
    if (raw.isEmpty) return null;
    final lower = raw.toLowerCase();
    if (lower == 'all' ||
        lower == 'all showrooms' ||
        lower.startsWith('all showrooms') ||
        lower == 'none' ||
        lower == 'null') {
      return null;
    }
    return raw;
  }

  void setCurrentBranchId(String? branchId) {
    _currentBranchId = sanitizeBranchId(branchId);
  }

  String? resolveEffectiveBranchId(String? overrideBranchId) {
    if (overrideBranchId != null) {
      return sanitizeBranchId(overrideBranchId);
    }
    final fromProvider = branchIdProvider?.call();
    if (fromProvider != null) {
      return sanitizeBranchId(fromProvider);
    }
    return sanitizeBranchId(_currentBranchId);
  }

  /// Checks whether a JWT's `exp` claim is expired (with clock skew buffer).
  /// Non-JWT tokens return `false` so callers rely on server 401 checks.
  static bool isJwtExpired(
    String token, {
    Duration skew = const Duration(seconds: 30),
  }) {
    final clean = normalizeBearerToken(token);
    final parts = clean.split('.');
    if (parts.length != 3) return false;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final payload = json.decode(utf8.decode(base64Url.decode(normalized)));
      if (payload is Map && payload['exp'] is num) {
        final expSeconds = (payload['exp'] as num).toInt();
        final expTime = DateTime.fromMillisecondsSinceEpoch(
          expSeconds * 1000,
          isUtc: true,
        );
        return DateTime.now().toUtc().add(skew).isAfter(expTime);
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  static bool isAuthEndpoint(String pathOrUrl) {
    final lower = pathOrUrl.toLowerCase();
    return lower.contains('/auth/sso') || lower.contains('/auth/refresh');
  }

  Future<String> _resolveLockKey(String? accountEmail) async {
    var normalized = (accountEmail ?? '').trim().toLowerCase();
    if (normalized.isEmpty || normalized == 'loading') {
      normalized =
          (await TokenService.getUserEmail() ?? '').trim().toLowerCase();
    }
    return normalized.isEmpty ? '__default__' : normalized;
  }

  Future<void> invalidateCache([String? accountEmail]) async {
    _authGeneration++;
    final clean = (accountEmail ?? '').trim().toLowerCase();
    if (clean.isNotEmpty && clean != 'loading') {
      _inFlightSso.remove(clean);
      _inFlightRefresh.remove(clean);
      _inFlightMe.remove(clean);
      _memoryAccessTokens.remove(clean);
      _memoryRefreshTokens.remove(clean);
      _memoryUsers.remove(clean);
    } else {
      _inFlightSso.clear();
      _inFlightRefresh.clear();
      _inFlightMe.clear();
      _memoryAccessTokens.clear();
      _memoryRefreshTokens.clear();
      _memoryUsers.clear();
    }
  }

  /// Clears in-memory and securely persisted Cliks session tokens (without
  /// touching BNX Mail tokens unless caller clears them explicitly).
  Future<void> clearCliksSession([String? accountEmail]) async {
    await invalidateCache(accountEmail);
    final clean = (accountEmail ?? '').trim().toLowerCase();
    await TokenService.clearCliksSession(
      (clean.isEmpty || clean == 'loading') ? null : clean,
    );
  }

  Future<String?> _readStoredBnxToken(String lockKey) async {
    if (_customBnxTokenProvider != null) {
      final raw = await _customBnxTokenProvider(
        lockKey == '__default__' ? null : lockKey,
      );
      final clean = normalizeBearerToken(raw);
      return TokenService.isValidJwt(clean) ? clean : null;
    }
    final tok = await TokenService.getBnxToken(
      lockKey == '__default__' ? null : lockKey,
    );
    final clean = normalizeBearerToken(tok);
    return TokenService.isValidJwt(clean) ? clean : null;
  }

  /// Step 2 of SSO Flow: Exchanges an authenticated BNX Mail JWT for a
  /// Cliks Business session (`accessToken`, `refreshToken`, `user`).
  ///
  /// Single-flight per account; excluded from automatic 401 refresh interception.
  Future<CliksSsoResult> exchangeBnxTokenForSession({
    String? bnxToken,
    String? accountEmail,
    bool force = false,
  }) async {
    final lockKey = await _resolveLockKey(accountEmail);

    final active = _inFlightSso[lockKey];
    if (active != null && !force) {
      return active;
    }

    final future = _performSsoExchange(
      lockKey: lockKey,
      explicitBnxToken: bnxToken,
      capturedGen: _authGeneration,
    );
    _inFlightSso[lockKey] = future;

    try {
      return await future;
    } finally {
      if (identical(_inFlightSso[lockKey], future)) {
        _inFlightSso.remove(lockKey);
      }
    }
  }

  Future<CliksSsoResult> _performSsoExchange({
    required String lockKey,
    String? explicitBnxToken,
    required int capturedGen,
  }) async {
    final rawBnx = explicitBnxToken ?? await _readStoredBnxToken(lockKey);
    final cleanBnx = normalizeBearerToken(rawBnx);
    if (cleanBnx.isEmpty || !TokenService.isValidJwt(cleanBnx)) {
      debugPrint(
        '[CLIKS AUTH] POST $baseUrl/auth/sso | Aborted: missing/malformed BNX token',
      );
      throw const CliksAuthException(
        statusCode: 401,
        message: 'Valid BNX Mail authentication token is required for Cliks Business SSO.',
        errorCode: 'MISSING_OR_MALFORMED_BNX_TOKEN',
      );
    }

    final uri = Uri.parse('$baseUrl/auth/sso');
    debugPrint('[CLIKS AUTH] POST $uri | auth_state=exchanging_bnx_sso');

    http.Response res;
    try {
      res = await _client
          .post(
            uri,
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: json.encode({
              'bnxToken': cleanBnx,
              'appType': appType,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      debugPrint('[CLIKS AUTH] POST $uri | Status: 408 | Timeout');
      throw const CliksAuthException(
        statusCode: 408,
        message: 'SSO authentication timed out. Please try again.',
        errorCode: 'TIMEOUT',
      );
    } on SocketException {
      debugPrint('[CLIKS AUTH] POST $uri | Status: 0 | Network error');
      throw const CliksAuthException(
        statusCode: 0,
        message: 'Unable to reach Cliks Business authentication server.',
        errorCode: 'NETWORK_ERROR',
      );
    } catch (e) {
      debugPrint('[CLIKS AUTH] POST $uri | Client error: $e');
      final webCorsHint = kIsWeb
          ? ' Browser blocked the request (CORS). Run on an allowed origin such as --web-port=3000 (or 5173 / 8000).'
          : '';
      throw CliksAuthException(
        statusCode: 0,
        message: 'SSO network request failed.$webCorsHint',
        errorCode: 'CLIENT_ERROR',
      );
    }

    debugPrint('[CLIKS AUTH] POST $uri | Status: ${res.statusCode}');
    final parsed = _parseAuthPayload(res);

    final data = parsed['data'] is Map
        ? Map<String, dynamic>.from(parsed['data'] as Map)
        : parsed;

    final accessToken = normalizeBearerToken(
      (data['accessToken'] ?? data['access_token'] ?? data['token'])
          ?.toString(),
    );
    final refreshToken =
        (data['refreshToken'] ?? data['refresh_token'])?.toString().trim() ??
            '';

    if (accessToken.isEmpty ||
        !TokenService.isValidJwt(accessToken) ||
        refreshToken.isEmpty) {
      debugPrint(
        '[CLIKS AUTH] POST $uri | Error: malformed or incomplete SSO token payload',
      );
      throw const CliksAuthException(
        statusCode: 401,
        message: 'Cliks Business SSO returned invalid or incomplete session tokens.',
        errorCode: 'MALFORMED_SSO_TOKENS',
      );
    }

    CliksUser? user;
    final rawUser = data['user'];
    if (rawUser is Map) {
      user = CliksUser.fromJson(Map<String, dynamic>.from(rawUser));
    }

    final emailKey = (user?.email.isNotEmpty == true)
        ? user!.email
        : (lockKey == '__default__'
            ? (TokenService.getEmailFromJwt(accessToken) ?? '')
            : lockKey);

    if (capturedGen == _authGeneration) {
      final targetKey = emailKey.isNotEmpty ? emailKey : lockKey;
      _memoryAccessTokens[targetKey] = accessToken;
      _memoryRefreshTokens[targetKey] = refreshToken;
      if (lockKey != targetKey) {
        _memoryAccessTokens[lockKey] = accessToken;
        _memoryRefreshTokens[lockKey] = refreshToken;
      }
      if (user != null) {
        _memoryUsers[targetKey] = user;
        _memoryUsers[lockKey] = user;
      }
      await TokenService.saveCliksSession(
        accessToken: accessToken,
        refreshToken: refreshToken,
        user: user?.toJson(),
        email: emailKey.isNotEmpty ? emailKey : null,
      );
      if (emailKey.isNotEmpty) {
        final accKey = AccountKey.fromEmail(emailKey);
        final existing = await MultiAccountVault.getAccount(accKey);
        final deviceId = await MultiAccountVault.getOrCreateDeviceId();
        final exp = MultiAccountVault.computeAccessExpiry(jwt: accessToken);
        await MultiAccountVault.saveAccount(
          VaultAccountRecord(
            key: accKey,
            accessToken: accessToken,
            accessExpiresAt: exp,
            refreshToken: refreshToken,
            bnxAccessToken: existing?.bnxAccessToken,
            bnxRefreshToken: existing?.bnxRefreshToken,
            deviceId: deviceId,
            summary: AccountSummary(
              userId: user?.id.toString() ?? existing?.summary.userId ?? '',
              email: emailKey,
              name: user?.name.isNotEmpty == true
                  ? user!.name
                  : (existing?.summary.name ?? emailKey.split('@').first),
              avatarUrl: existing?.summary.avatarUrl,
              role: user?.role ?? existing?.summary.role ?? 'USER',
              tenantId: existing?.summary.tenantId,
            ),
            status: AccountSessionStatus.authenticated,
            cliksUser: user ?? existing?.cliksUser,
          ),
          setAsActive: true,
        );
      }
      if (user != null) {
        onUserUpdated?.call(user);
      }
    }

    debugPrint('[CLIKS AUTH] POST $uri | auth_state=authenticated');
    return CliksSsoResult(
      accessToken: accessToken,
      refreshToken: refreshToken,
      user: user,
    );
  }

  /// Resolves a valid, non-expired Cliks Business access token.
  ///
  /// Order:
  /// 1. If a refresh is currently in flight, await it cleanly.
  /// 2. If a non-expired Cliks access token exists in memory/secure storage, use it.
  /// 3. If stored Cliks access token is expired and a refresh token exists, call
  ///    `POST /auth/refresh`.
  /// 4. If no Cliks session exists, exchange valid stored `bnxToken` at `POST /auth/sso`.
  /// Never returns a raw `bnxToken` as the Cliks access token.
  Future<String?> ensureValidCliksToken({String? accountEmail}) async {
    final lockKey = await _resolveLockKey(accountEmail);
    final emailArg = lockKey == '__default__' ? null : lockKey;

    final pendingRefresh = _inFlightRefresh[lockKey];
    if (pendingRefresh != null) {
      return pendingRefresh;
    }

    final pendingSso = _inFlightSso[lockKey];
    if (pendingSso != null) {
      try {
        final ssoRes = await pendingSso;
        return ssoRes.accessToken;
      } catch (_) {
        return null;
      }
    }

    // 1. Check in-memory access token
    final memTok = _memoryAccessTokens[lockKey];
    if (memTok != null &&
        TokenService.isValidJwt(memTok) &&
        !isJwtExpired(memTok)) {
      return memTok;
    }

    // 2. Check secure storage access token
    final storedTok = normalizeBearerToken(
      await TokenService.getCliksAccessToken(emailArg),
    );
    if (TokenService.isValidJwt(storedTok)) {
      if (!isJwtExpired(storedTok)) {
        _memoryAccessTokens[lockKey] = storedTok;
        return storedTok;
      }
      // Stored token is expired -> try refresh first before SSO
      debugPrint(
        '[CLIKS AUTH] Access token expired in storage; refreshing session',
      );
      final refreshed = await refreshCliksSession(accountEmail: emailArg);
      if (refreshed != null && refreshed.isNotEmpty) {
        return refreshed;
      }
      return null;
    }

    // 3. No access token, check if refresh token exists
    final storedRefresh = await TokenService.getCliksRefreshToken(emailArg);
    if (storedRefresh != null && storedRefresh.trim().isNotEmpty) {
      _memoryRefreshTokens[lockKey] = storedRefresh.trim();
      final refreshed = await refreshCliksSession(accountEmail: emailArg);
      if (refreshed != null && refreshed.isNotEmpty) {
        return refreshed;
      }
      return null;
    }

    // 4. First-time or post-login SSO exchange using stored BNX token
    final bnxToken = await _readStoredBnxToken(lockKey);
    if (bnxToken == null) {
      return null;
    }

    try {
      final result = await exchangeBnxTokenForSession(
        bnxToken: bnxToken,
        accountEmail: emailArg,
      );
      return result.accessToken;
    } catch (_) {
      return null;
    }
  }

  /// Single-flight Cliks Business access token refresh via `POST /auth/refresh`.
  ///
  /// Concurrent 401 callers for the same account share ONE refresh request.
  /// Excluded from recursive 401 refresh interception.
  /// When the backend rejects the refresh token (expired/revoked/invalid),
  /// clears ONLY the Cliks session and invokes `onSessionExpired`.
  Future<String?> refreshCliksSession({String? accountEmail}) async {
    final lockKey = await _resolveLockKey(accountEmail);
    final emailArg = lockKey == '__default__' ? null : lockKey;

    final existing = _inFlightRefresh[lockKey];
    if (existing != null) {
      return existing;
    }

    final completer = Completer<String?>();
    _inFlightRefresh[lockKey] = completer.future;
    final capturedGen = _authGeneration;

    () async {
      try {
        final storedRefresh = _memoryRefreshTokens[lockKey] ??
            await TokenService.getCliksRefreshToken(emailArg);
        final refreshToken = (storedRefresh ?? '').trim();

        if (refreshToken.isEmpty) {
          debugPrint(
            '[CLIKS AUTH] POST $baseUrl/auth/refresh | Failed: missing refresh token',
          );
          await _handleTerminalRefreshFailure(
            emailArg,
            'Your session has expired. Please sign in again.',
          );
          completer.complete(null);
          return;
        }

        final uri = Uri.parse('$baseUrl/auth/refresh');
        debugPrint(
          '[CLIKS AUTH] POST $uri | auth_state=refreshing_access_token',
        );

        final deviceId = await MultiAccountVault.getOrCreateDeviceId();
        final res = await _client
            .post(
              uri,
              headers: const {
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: json.encode({
                'refreshToken': refreshToken,
                'deviceId': deviceId,
              }),
            )
            .timeout(timeout);

        debugPrint('[CLIKS AUTH] POST $uri | Status: ${res.statusCode}');

        if (res.statusCode >= 200 && res.statusCode < 300) {
          final parsed = _parseAuthPayload(res);
          final data = parsed['data'] is Map
              ? Map<String, dynamic>.from(parsed['data'] as Map)
              : parsed;
          final newAccess = normalizeBearerToken(
            (data['accessToken'] ?? data['access_token'] ?? data['token'])
                ?.toString(),
          );
          final newRefresh =
              (data['refreshToken'] ?? data['refresh_token'])?.toString().trim();
          final effectiveRefresh =
              (newRefresh != null && newRefresh.isNotEmpty)
                  ? newRefresh
                  : refreshToken;

          if (TokenService.isValidJwt(newAccess)) {
            if (capturedGen == _authGeneration) {
              _memoryAccessTokens[lockKey] = newAccess;
              _memoryRefreshTokens[lockKey] = effectiveRefresh;
              await TokenService.saveCliksSession(
                accessToken: newAccess,
                refreshToken: effectiveRefresh,
                email: emailArg,
              );
              if (emailArg != null && emailArg.isNotEmpty) {
                final accKey = AccountKey.fromEmail(emailArg);
                final existing = await MultiAccountVault.getAccount(accKey);
                if (existing != null) {
                  await MultiAccountVault.saveAccount(
                    existing.copyWith(
                      accessToken: newAccess,
                      accessExpiresAt: MultiAccountVault.computeAccessExpiry(
                        jwt: newAccess,
                        expiresInSeconds:
                            int.tryParse('${data['expiresIn'] ?? ''}'),
                      ),
                      refreshToken: effectiveRefresh,
                      status: AccountSessionStatus.authenticated,
                      clearReauthReason: true,
                    ),
                    setAsActive: false,
                  );
                }
              }
            }
            debugPrint('[CLIKS AUTH] Refresh succeeded | auth_state=authenticated');
            completer.complete(newAccess);
            return;
          }
          // 2xx with malformed payload: treat as transient server issue, preserve tokens
          if (emailArg != null && emailArg.isNotEmpty) {
            final accKey = AccountKey.fromEmail(emailArg);
            await MultiAccountVault.updateStatus(
              accKey,
              AccountSessionStatus.degradedOffline,
            );
            onAccountDegradedOffline?.call(accKey);
          }
          completer.complete(null);
          return;
        }

        // Transient server / rate-limit errors: NEVER wipe tokens
        if (res.statusCode >= 500 || res.statusCode == 429) {
          debugPrint(
            '[CLIKS AUTH] Refresh transient HTTP ${res.statusCode} (preserving tokens)',
          );
          if (emailArg != null && emailArg.isNotEmpty) {
            final accKey = AccountKey.fromEmail(emailArg);
            await MultiAccountVault.updateStatus(
              accKey,
              AccountSessionStatus.degradedOffline,
            );
            onAccountDegradedOffline?.call(accKey);
          }
          completer.complete(null);
          return;
        }

        // Explicit server token rejection (401, or 400/403 token-invalid)
        String failureMsg = 'Your session has expired. Please sign in again.';
        String errorCode = '';
        try {
          final decoded = json.decode(res.body);
          if (decoded is Map) {
            if (decoded['message'] != null) {
              final serverMsg = decoded['message'].toString().trim();
              if (serverMsg.isNotEmpty) {
                failureMsg = serverMsg;
              }
            }
            errorCode = (decoded['code'] ?? decoded['error'] ?? '')
                .toString()
                .toUpperCase();
          }
        } catch (_) {}

        final isExplicitRejection = res.statusCode == 401 ||
            res.statusCode == 403 ||
            (res.statusCode == 400 &&
                (errorCode.contains('TOKEN') ||
                    errorCode.contains('REVOKED') ||
                    errorCode.contains('EXPIRED') ||
                    failureMsg.toLowerCase().contains('token') ||
                    failureMsg.toLowerCase().contains('expired')));

        if (!isExplicitRejection) {
          debugPrint(
            '[CLIKS AUTH] Refresh non-terminal HTTP ${res.statusCode} (preserving tokens)',
          );
          completer.complete(null);
          return;
        }

        debugPrint(
          '[CLIKS AUTH] Refresh rejected (HTTP ${res.statusCode}) | Marking account reauthRequired',
        );
        await _handleTerminalRefreshFailure(emailArg, failureMsg);
        completer.complete(null);
      } on SocketException {
        debugPrint('[CLIKS AUTH] Refresh network error (preserving tokens)');
        if (emailArg != null && emailArg.isNotEmpty) {
          final accKey = AccountKey.fromEmail(emailArg);
          await MultiAccountVault.updateStatus(
            accKey,
            AccountSessionStatus.degradedOffline,
          );
          onAccountDegradedOffline?.call(accKey);
        }
        completer.complete(null);
      } on TimeoutException {
        debugPrint('[CLIKS AUTH] Refresh timeout (preserving tokens)');
        if (emailArg != null && emailArg.isNotEmpty) {
          final accKey = AccountKey.fromEmail(emailArg);
          await MultiAccountVault.updateStatus(
            accKey,
            AccountSessionStatus.degradedOffline,
          );
          onAccountDegradedOffline?.call(accKey);
        }
        completer.complete(null);
      } on http.ClientException {
        debugPrint('[CLIKS AUTH] Refresh client error (preserving tokens)');
        if (emailArg != null && emailArg.isNotEmpty) {
          final accKey = AccountKey.fromEmail(emailArg);
          await MultiAccountVault.updateStatus(
            accKey,
            AccountSessionStatus.degradedOffline,
          );
          onAccountDegradedOffline?.call(accKey);
        }
        completer.complete(null);
      } catch (e) {
        debugPrint('[CLIKS AUTH] Refresh error: $e');
        if (e is CliksAuthException && e.isSessionExpired) {
          await _handleTerminalRefreshFailure(emailArg, e.message);
        }
        completer.complete(null);
      } finally {
        if (identical(_inFlightRefresh[lockKey], completer.future)) {
          _inFlightRefresh.remove(lockKey);
        }
      }
    }();

    return completer.future;
  }

  Future<void> _handleTerminalRefreshFailure(
    String? accountEmail,
    String message,
  ) async {
    await clearCliksSession(accountEmail);
    final activeEmail = (await TokenService.getUserEmail() ?? '').trim().toLowerCase();
    final targetEmail = (accountEmail ?? activeEmail).trim().toLowerCase();
    if (targetEmail.isNotEmpty) {
      final accKey = AccountKey.fromEmail(targetEmail);
      await MultiAccountVault.updateStatus(
        accKey,
        AccountSessionStatus.reauthRequired,
        reauthReason: message,
      );
      onAccountReauthRequired?.call(accKey, message);
    }
    if (targetEmail.isEmpty || activeEmail.isEmpty || targetEmail == activeEmail) {
      onSessionExpired?.call(message);
    }
  }

  /// Restores or refreshes the Cliks Business session on app startup.
  /// Returns true for both `authenticated` and `degradedOffline` so offline
  /// restarts never kick a signed-in user to the login screen.
  Future<bool> restoreOrEstablishSession({String? accountEmail}) async {
    final outcome = await restoreOrEstablishSessionDetailed(
      accountEmail: accountEmail,
    );
    return outcome.canEnterApp;
  }

  /// Detailed cold-start restoration returning exact session status.
  Future<SessionRestoreOutcome> restoreOrEstablishSessionDetailed({
    String? accountEmail,
  }) async {
    final lockKey = await _resolveLockKey(accountEmail);
    final emailArg = lockKey == '__default__' ? null : lockKey;
    final accKey = emailArg != null ? AccountKey.fromEmail(emailArg) : null;

    final storedAccess = normalizeBearerToken(
      await TokenService.getCliksAccessToken(emailArg),
    );
    final storedRefresh =
        (await TokenService.getCliksRefreshToken(emailArg) ?? '').trim();

    if (TokenService.isValidJwt(storedAccess) && !isJwtExpired(storedAccess)) {
      _memoryAccessTokens[lockKey] = storedAccess;
      if (storedRefresh.isNotEmpty) {
        _memoryRefreshTokens[lockKey] = storedRefresh;
      }
      CliksUser? cachedUser;
      final cachedUserMap = await TokenService.getCliksUser(emailArg);
      if (cachedUserMap != null) {
        cachedUser = CliksUser.fromJson(cachedUserMap);
        _memoryUsers[lockKey] = cachedUser;
        onUserUpdated?.call(cachedUser);
      }
      try {
        final fetched = await fetchCurrentUser(accountEmail: emailArg);
        return SessionRestoreOutcome(
          status: SessionRestoreStatus.authenticated,
          accountKey: accKey,
          user: fetched ?? cachedUser,
        );
      } on CliksAuthException catch (e) {
        if (e.isSessionExpired || e.isUnauthorized) {
          return SessionRestoreOutcome(
            status: SessionRestoreStatus.reauthRequired,
            accountKey: accKey,
            reason: e.message,
          );
        }
        // Transient network/5xx issue with valid local JWT -> degradedOffline
        return SessionRestoreOutcome(
          status: SessionRestoreStatus.degradedOffline,
          accountKey: accKey,
          user: cachedUser,
        );
      } catch (_) {
        return SessionRestoreOutcome(
          status: SessionRestoreStatus.degradedOffline,
          accountKey: accKey,
          user: cachedUser,
        );
      }
    }

    if (storedRefresh.isNotEmpty) {
      _memoryRefreshTokens[lockKey] = storedRefresh;
      final refreshed = await refreshCliksSession(accountEmail: emailArg);
      if (refreshed != null && refreshed.isNotEmpty) {
        CliksUser? user;
        try {
          user = await fetchCurrentUser(accountEmail: emailArg);
        } catch (_) {}
        return SessionRestoreOutcome(
          status: SessionRestoreStatus.authenticated,
          accountKey: accKey,
          user: user,
        );
      }

      // Check if tokens were preserved (meaning offline / 5xx) vs cleared (explicit rejection)
      final stillHasRefresh =
          (await TokenService.getCliksRefreshToken(emailArg) ?? '')
              .trim()
              .isNotEmpty;
      if (stillHasRefresh) {
        final cachedUserMap = await TokenService.getCliksUser(emailArg);
        final cachedUser =
            cachedUserMap != null ? CliksUser.fromJson(cachedUserMap) : null;
        return SessionRestoreOutcome(
          status: SessionRestoreStatus.degradedOffline,
          accountKey: accKey,
          user: cachedUser,
        );
      }

      return SessionRestoreOutcome(
        status: SessionRestoreStatus.reauthRequired,
        accountKey: accKey,
        reason: 'Your session has expired. Please sign in again.',
      );
    }

    final bnxToken = await _readStoredBnxToken(lockKey);
    if (bnxToken == null) {
      return SessionRestoreOutcome(
        status: SessionRestoreStatus.noSession,
        accountKey: accKey,
      );
    }

    try {
      final sso = await exchangeBnxTokenForSession(
        bnxToken: bnxToken,
        accountEmail: emailArg,
      );
      return SessionRestoreOutcome(
        status: SessionRestoreStatus.authenticated,
        accountKey: accKey,
        user: sso.user,
      );
    } on CliksAuthException catch (e) {
      if (e.statusCode == 0 || e.statusCode == 408 || e.statusCode >= 500) {
        return SessionRestoreOutcome(
          status: SessionRestoreStatus.degradedOffline,
          accountKey: accKey,
        );
      }
      return SessionRestoreOutcome(
        status: SessionRestoreStatus.reauthRequired,
        accountKey: accKey,
        reason: e.message,
      );
    } catch (_) {
      return SessionRestoreOutcome(
        status: SessionRestoreStatus.degradedOffline,
        accountKey: accKey,
      );
    }
  }

  /// Calls `GET https://api.cliksbusiness.com/api/v1/auth/me` using the
  /// authenticated Cliks access token (auto-refreshes once on HTTP 401).
  Future<CliksUser?> fetchCurrentUser({
    String? accountEmail,
    bool forceRefresh = false,
  }) async {
    final lockKey = await _resolveLockKey(accountEmail);
    final emailArg = lockKey == '__default__' ? null : accountEmail;

    if (!forceRefresh && _inFlightMe[lockKey] != null) {
      return _inFlightMe[lockKey];
    }

    final completer = Completer<CliksUser?>();
    _inFlightMe[lockKey] = completer.future;

    () async {
      try {
        final response = await sendAuthorized(
          method: 'GET',
          endpoint: '/auth/me',
          accountEmail: emailArg,
        );
        final parsed = _parseAuthPayload(response);
        final data = parsed['data'] is Map
            ? Map<String, dynamic>.from(parsed['data'] as Map)
            : parsed;
        final user = CliksUser.fromJson(data);
        _memoryUsers[lockKey] = user;
        final curAccess = _memoryAccessTokens[lockKey] ??
            await TokenService.getCliksAccessToken(emailArg);
        if (curAccess != null && curAccess.isNotEmpty) {
          await TokenService.saveCliksSession(
            accessToken: curAccess,
            refreshToken: _memoryRefreshTokens[lockKey] ??
                await TokenService.getCliksRefreshToken(emailArg),
            user: user.toJson(),
            email: user.email.isNotEmpty ? user.email : emailArg,
          );
        }
        onUserUpdated?.call(user);
        completer.complete(user);
      } catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      } finally {
        if (identical(_inFlightMe[lockKey], completer.future)) {
          _inFlightMe.remove(lockKey);
        }
      }
    }();

    return completer.future;
  }

  /// Calls `POST https://api.cliksbusiness.com/api/v1/auth/logout` with
  /// `{"refreshToken": "..."}` and clears the Cliks session tokens cleanly
  /// even if offline. Keeps BNX Mail session intact.
  Future<void> logout({String? accountEmail}) async {
    final lockKey = await _resolveLockKey(accountEmail);
    final emailArg = lockKey == '__default__' ? null : accountEmail;
    final refreshToken = (_memoryRefreshTokens[lockKey] ??
            await TokenService.getCliksRefreshToken(emailArg) ??
            '')
        .trim();

    if (refreshToken.isNotEmpty) {
      final uri = Uri.parse('$baseUrl/auth/logout');
      final deviceId = await MultiAccountVault.getOrCreateDeviceId();
      debugPrint('[CLIKS AUTH] POST $uri | auth_state=logging_out');
      try {
        final access = _memoryAccessTokens[lockKey] ??
            await TokenService.getCliksAccessToken(emailArg);
        final res = await _client
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'Accept': 'application/json',
                if (access != null && access.isNotEmpty)
                  'Authorization': 'Bearer ${normalizeBearerToken(access)}',
              },
              body: json.encode({
                'refreshToken': refreshToken,
                'deviceId': deviceId,
              }),
            )
            .timeout(const Duration(seconds: 6));
        debugPrint('[CLIKS AUTH] POST $uri | Status: ${res.statusCode}');
      } catch (e) {
        debugPrint(
          '[CLIKS AUTH] POST $uri | Remote logout queued for retry (offline): $e',
        );
        await MultiAccountVault.enqueuePendingRevocation(
          refreshToken: refreshToken,
          deviceId: deviceId,
          endpoint: uri.toString(),
        );
      }
    }

    await clearCliksSession(emailArg);
    debugPrint('[CLIKS AUTH] Cliks session cleared | auth_state=logged_out');
  }

  /// Best-effort revocation of all saved accounts (`POST /auth/logout-all`
  /// with per-account fallback), non-blocking if offline.
  Future<void> logoutAll(List<String> accountEmails) async {
    final deviceId = await MultiAccountVault.getOrCreateDeviceId();
    for (final rawEmail in accountEmails) {
      final clean = rawEmail.trim().toLowerCase();
      if (clean.isEmpty) continue;
      final refresh = (_memoryRefreshTokens[clean] ??
              await TokenService.getCliksRefreshToken(clean) ??
              '')
          .trim();
      final access = _memoryAccessTokens[clean] ??
          await TokenService.getCliksAccessToken(clean);
      if (refresh.isNotEmpty) {
        final uri = Uri.parse('$baseUrl/auth/logout-all');
        try {
          await _client
              .post(
                uri,
                headers: {
                  'Content-Type': 'application/json',
                  'Accept': 'application/json',
                  if (access != null && access.isNotEmpty)
                    'Authorization': 'Bearer ${normalizeBearerToken(access)}',
                },
                body: json.encode({
                  'refreshToken': refresh,
                  'deviceId': deviceId,
                }),
              )
              .timeout(const Duration(seconds: 5));
        } catch (_) {
          await MultiAccountVault.enqueuePendingRevocation(
            refreshToken: refresh,
            deviceId: deviceId,
            endpoint: uri.toString(),
          );
        }
      }
      await clearCliksSession(clean);
    }
  }

  /// Executes an authenticated Cliks Business HTTP request with automatic
  /// `Authorization: Bearer <cliksAccessToken>`, `x-branch-id`, single-flight
  /// 401 refresh, and at most ONE retry.
  Future<http.Response> sendAuthorized({
    required String method,
    required String endpoint,
    Object? body,
    Map<String, String>? queryParameters,
    String? branchId,
    String? accountEmail,
    Map<String, String>? extraHeaders,
    Duration? requestTimeout,
  }) async {
    final uri = _buildUri(endpoint, queryParameters);
    final lockKey = await _resolveLockKey(accountEmail);
    final emailArg = lockKey == '__default__' ? null : accountEmail;
    final effectiveTimeout = requestTimeout ?? timeout;

    var token = await ensureValidCliksToken(accountEmail: emailArg);
    if (token == null || token.isEmpty) {
      debugPrint(
        '[CLIKS API] $method $uri | auth_state=unauthenticated | retry_count=0',
      );
      throw const CliksAuthException(
        statusCode: 401,
        message: 'Session expired. Please sign in again.',
        errorCode: 'UNAUTHENTICATED',
        isSessionExpired: true,
      );
    }

    var retryCount = 0;
    var response = await _dispatchHttp(
      method: method,
      uri: uri,
      token: token,
      branchId: branchId,
      extraHeaders: extraHeaders,
      body: body,
      timeoutDuration: effectiveTimeout,
      retryCount: retryCount,
    );

    if (response.statusCode == 401 &&
        !isAuthEndpoint(uri.path) &&
        extraHeaders?['X-Retry-Attempted'] != '1') {
      debugPrint(
        '[CLIKS API] $method $uri | Status: 401 | auth_state=token_rejected | triggering refresh for $lockKey',
      );
      final newToken = await refreshCliksSession(accountEmail: emailArg);
      if (newToken == null || newToken.isEmpty) {
        // Distinguish offline/transient from explicit session revocation
        final stillHasRefresh =
            (await TokenService.getCliksRefreshToken(emailArg) ?? '')
                .trim()
                .isNotEmpty;
        if (stillHasRefresh) {
          throw const CliksAuthException(
            statusCode: 503,
            message: 'Unable to refresh session right now. Please try again.',
            errorCode: 'REFRESH_TRANSIENT_FAILURE',
            isSessionExpired: false,
          );
        }
        throw const CliksAuthException(
          statusCode: 401,
          message: 'Your session has expired. Please sign in again.',
          errorCode: 'REFRESH_FAILED',
          isSessionExpired: true,
        );
      }

      retryCount = 1;
      response = await _dispatchHttp(
        method: method,
        uri: uri,
        token: newToken,
        branchId: branchId,
        extraHeaders: {
          ...?extraHeaders,
          'X-Retry-Attempted': '1',
        },
        body: body,
        timeoutDuration: effectiveTimeout,
        retryCount: retryCount,
      );

      if (response.statusCode == 401) {
        await _handleTerminalRefreshFailure(
          emailArg,
          'Your session has expired. Please sign in again.',
        );
      }
    }

    return response;
  }

  Future<http.Response> _dispatchHttp({
    required String method,
    required Uri uri,
    required String token,
    required Duration timeoutDuration,
    required int retryCount,
    String? branchId,
    Map<String, String>? extraHeaders,
    Object? body,
  }) async {
    final effectiveBranch = resolveEffectiveBranchId(branchId);
    final headers = <String, String>{
      'Authorization': 'Bearer ${normalizeBearerToken(token)}',
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'x-branch-id': ?effectiveBranch,
      ...?extraHeaders,
    };
    final encodedBody = body == null
        ? null
        : (body is String ? body : json.encode(body));

    debugPrint(
      '[CLIKS API REQUEST] $method $uri | auth_state=authenticated${effectiveBranch != null ? ' | branch=$effectiveBranch' : ''} | retry_count=$retryCount',
    );

    try {
      late http.Response res;
      switch (method.toUpperCase()) {
        case 'GET':
          res = await _client.get(uri, headers: headers).timeout(timeoutDuration);
          break;
        case 'POST':
          res = await _client
              .post(uri, headers: headers, body: encodedBody)
              .timeout(timeoutDuration);
          break;
        case 'PUT':
          res = await _client
              .put(uri, headers: headers, body: encodedBody)
              .timeout(timeoutDuration);
          break;
        case 'PATCH':
          res = await _client
              .patch(uri, headers: headers, body: encodedBody)
              .timeout(timeoutDuration);
          break;
        case 'DELETE':
          res = await _client
              .delete(uri, headers: headers, body: encodedBody)
              .timeout(timeoutDuration);
          break;
        default:
          throw CliksAuthException(
            statusCode: 400,
            message: 'Unsupported HTTP method: $method',
            errorCode: 'UNSUPPORTED_METHOD',
          );
      }
      debugPrint(
        '[CLIKS API RESPONSE] $method $uri | Status: ${res.statusCode} | retry_count=$retryCount',
      );
      return res;
    } on TimeoutException {
      debugPrint(
        '[CLIKS API ERROR] $method $uri | Status: 408 | Timeout | retry_count=$retryCount',
      );
      throw const CliksAuthException(
        statusCode: 408,
        message: 'Request timed out. Please try again.',
        errorCode: 'TIMEOUT',
      );
    } on SocketException {
      debugPrint(
        '[CLIKS API ERROR] $method $uri | Status: 0 | Network unavailable | retry_count=$retryCount',
      );
      throw const CliksAuthException(
        statusCode: 0,
        message: 'Network unavailable. Check your internet connection.',
        errorCode: 'NETWORK_ERROR',
      );
    } on http.ClientException catch (e) {
      debugPrint(
        '[CLIKS API ERROR] $method $uri | Status: 0 | ClientException: ${e.message} | retry_count=$retryCount',
      );
      throw CliksAuthException(
        statusCode: 0,
        message: 'Network error: ${e.message}',
        errorCode: 'CLIENT_ERROR',
      );
    }
  }

  Uri _buildUri(String endpoint, [Map<String, String>? queryParameters]) {
    final trimmed = endpoint.trim();
    final Uri uri;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      uri = Uri.parse(trimmed);
    } else {
      final cleanPath = trimmed.startsWith('/') ? trimmed : '/$trimmed';
      uri = Uri.parse('$baseUrl$cleanPath');
    }
    if (queryParameters == null || queryParameters.isEmpty) return uri;
    final filtered = <String, String>{};
    queryParameters.forEach((k, v) {
      if (v.trim().isNotEmpty) filtered[k] = v.trim();
    });
    if (filtered.isEmpty) return uri;
    return uri.replace(queryParameters: {...uri.queryParameters, ...filtered});
  }

  Map<String, dynamic> _parseAuthPayload(http.Response res) {
    final raw = res.body.trim();
    if (raw.isEmpty) {
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return <String, dynamic>{};
      }
      throw CliksAuthException(
        statusCode: res.statusCode,
        message: friendlyHttpMessage(res.statusCode),
        isSessionExpired: res.statusCode == 401,
      );
    }

    dynamic decoded;
    try {
      decoded = json.decode(raw);
    } catch (_) {
      throw CliksAuthException(
        statusCode: res.statusCode >= 400 ? res.statusCode : 500,
        message: 'Invalid server response format.',
        errorCode: 'INVALID_JSON',
      );
    }

    if (decoded is! Map) {
      throw CliksAuthException(
        statusCode: res.statusCode >= 400 ? res.statusCode : 500,
        message: 'Unexpected response format from authentication server.',
        errorCode: 'INVALID_RESPONSE',
      );
    }

    final map = Map<String, dynamic>.from(decoded);
    if (res.statusCode >= 400 || map['success'] == false) {
      final msg = _extractErrorMessage(map['message']) ??
          _extractErrorMessage(map['error']) ??
          _extractErrorMessage(map['detail']) ??
          friendlyHttpMessage(res.statusCode);
      final code = _extractErrorCode(map['code']) ??
          _extractErrorCode(map['error']) ??
          'HTTP_${res.statusCode}';
      throw CliksAuthException(
        statusCode: res.statusCode >= 400 ? res.statusCode : 400,
        message: msg,
        errorCode: code,
        isSessionExpired: res.statusCode == 401,
      );
    }
    return map;
  }

  static String? _extractErrorMessage(dynamic value) {
    if (value == null) return null;
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    if (value is Map) {
      return _extractErrorMessage(value['message']) ??
          _extractErrorMessage(value['error']) ??
          _extractErrorMessage(value['detail']);
    }
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  static String? _extractErrorCode(dynamic value) {
    if (value == null) return null;
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    if (value is Map) {
      return _extractErrorCode(value['code']) ??
          _extractErrorCode(value['error']);
    }
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  static String friendlyHttpMessage(int statusCode) {
    switch (statusCode) {
      case 400:
        return 'Invalid authentication request.';
      case 401:
        return 'Unauthorized or expired session. Please sign in again.';
      case 403:
        return 'You do not have permission to perform this action.';
      case 404:
        return 'Requested endpoint not found.';
      case 422:
        return 'Validation failed. Please check the request details.';
      case 429:
        return 'Too many authentication attempts. Please try again in a few minutes.';
      default:
        if (statusCode >= 500) {
          return 'Internal server error ($statusCode). Please try again.';
        }
        return 'Request failed ($statusCode).';
    }
  }
}
