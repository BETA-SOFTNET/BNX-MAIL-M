import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'account_vault.dart';

/// Centralized secure token and session persistence service.
///
/// Stores sensitive credentials strictly in OS-backed `FlutterSecureStorage`
/// (Keychain on macOS/iOS, EncryptedSharedPreferences on Android, Secret Service /
/// DPAPI on desktop) with a process-memory mirror and separate namespaces for:
/// - BNX Mail (`bnxToken`, `bnxRefreshToken`)
/// - Cliks Business (`cliksAccessToken`, `cliksRefreshToken`, `cliksUser`)
///
/// Non-secret UI preferences/directory metadata remain in `.bnx_local_store.json`
/// with all token fields scrubbed so secrets are never written to plain-text files.
class TokenService {
  // Global active keys (secure storage)
  static const _kBnxAccess = 'bnx_access_token';
  static const _kBnxRefresh = 'bnx_refresh_token';
  static const _kCliksAccess = 'cliks_business_access_token';
  static const _kCliksRefresh = 'cliks_business_refresh_token';
  static const _kCliksUser = 'cliks_business_user';

  // Non-secret metadata keys
  static const _kEmail = 'bnx_user_email';
  static const _kName = 'bnx_user_name';
  static const _kGlobalAvatar = 'bnx_user_avatar_global';
  static const _kSavedAccountsRegistry = 'bnx_saved_accounts_registry';
  static const _kExplicitlyLoggedOut = 'bnx_user_explicitly_logged_out';

  static const Set<String> _sensitiveKeys = {
    _kBnxAccess,
    _kBnxRefresh,
    _kCliksAccess,
    _kCliksRefresh,
    _kCliksUser,
    'accessToken',
    'refreshToken',
    'bnxToken',
    'cliksAccessToken',
    'cliksRefreshToken',
  };

  static const AndroidOptions _androidOptions = AndroidOptions(
    encryptedSharedPreferences: true,
  );
  static const IOSOptions _iosOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  );
  static const MacOsOptions _macOsOptions = MacOsOptions(
    useDataProtectionKeyChain: true,
    accessibility: KeychainAccessibility.first_unlock_this_device,
  );

  static FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    aOptions: _androidOptions,
    iOptions: _iosOptions,
    mOptions: _macOsOptions,
  );

  static final Map<String, String> _secureMemory = {};
  static bool _secureChannelAvailable = true;

  static String? _cachedAccessToken;
  static String? get cachedAccessToken {
    _ensureFallbackLoaded();
    return _cachedAccessToken;
  }

  static set cachedAccessToken(String? val) {
    _cachedAccessToken = val;
  }

  static final Map<String, String> _memoryFallback = {};
  static bool _fallbackLoaded = false;

  static String _kSettingsKey(String email) =>
      'bnx_user_settings_${email.trim().toLowerCase()}';

  static String _kAvatarKey(String email) =>
      'bnx_user_avatar_${email.trim().toLowerCase()}';

  static String _kBizOnboardedKey(String email) =>
      'bnx_biz_onboarded_${email.trim().toLowerCase()}';

  static String _kBnxAccessAccountKey(String email) =>
      'bnx_access_token_${email.trim().toLowerCase()}';

  static String _kBnxRefreshAccountKey(String email) =>
      'bnx_refresh_token_${email.trim().toLowerCase()}';

  static String _kCliksAccessKey(String email) =>
      'cliks_business_access_token_${email.trim().toLowerCase()}';

  static String _kCliksRefreshKey(String email) =>
      'cliks_business_refresh_token_${email.trim().toLowerCase()}';

  static String _kCliksUserKey(String email) =>
      'cliks_business_user_${email.trim().toLowerCase()}';

  static File? _testStorageFile;

  /// Overrides [FlutterSecureStorage] for unit/integration tests.
  @visibleForTesting
  static void setSecureStorageForTest(FlutterSecureStorage storage) {
    _secureStorage = storage;
    _secureChannelAvailable = true;
    _secureMemory.clear();
    _cachedAccessToken = null;
  }

  /// Clears process-memory token caches without touching persistent secure storage,
  /// allowing tests to simulate an app cold restart.
  @visibleForTesting
  static void simulateAppRestartForTest() {
    _secureMemory.clear();
    _cachedAccessToken = null;
    _memoryFallback.clear();
    _fallbackLoaded = false;
  }

  /// Clears all in-memory caches and test files cleanly between tests.
  @visibleForTesting
  static Future<void> resetForTest() async {
    _secureMemory.clear();
    _cachedAccessToken = null;
    _memoryFallback.clear();
    _fallbackLoaded = false;
    _secureChannelAvailable = true;
    try {
      await _secureStorage.deleteAll();
    } catch (_) {}
    if (_testStorageFile != null && _testStorageFile!.existsSync()) {
      try {
        _testStorageFile!.deleteSync();
      } catch (_) {}
    }
  }

  // ── Secure Storage Primitives ──────────────────────────────────────────────

  static Future<void> _secureWrite(String key, String value) async {
    _secureMemory[key] = value;
    if (!_secureChannelAvailable) return;
    try {
      await _secureStorage.write(key: key, value: value);
    } on MissingPluginException {
      _secureChannelAvailable = false;
    } on PlatformException catch (e) {
      debugPrint('[TOKEN SERVICE] Secure storage write fallback (${e.code})');
    } catch (_) {}
  }

  static Future<String?> _secureRead(String key) async {
    final mem = _secureMemory[key];
    if (mem != null && mem.isNotEmpty) return mem;
    if (!_secureChannelAvailable) return null;
    try {
      final val = await _secureStorage.read(key: key);
      if (val != null && val.isNotEmpty) {
        _secureMemory[key] = val;
        return val;
      }
    } on MissingPluginException {
      _secureChannelAvailable = false;
    } on PlatformException catch (e) {
      debugPrint('[TOKEN SERVICE] Secure storage read fallback (${e.code})');
    } catch (_) {}
    return null;
  }

  static Future<void> _secureDelete(String key) async {
    _secureMemory.remove(key);
    if (!_secureChannelAvailable) return;
    try {
      await _secureStorage.delete(key: key);
    } on MissingPluginException {
      _secureChannelAvailable = false;
    } on PlatformException catch (e) {
      debugPrint('[TOKEN SERVICE] Secure storage delete fallback (${e.code})');
    } catch (_) {}
  }

  static Future<List<String>> _secureAllKeys() async {
    final keys = <String>{..._secureMemory.keys};
    if (_secureChannelAvailable) {
      try {
        final all = await _secureStorage.readAll();
        keys.addAll(all.keys);
      } on MissingPluginException {
        _secureChannelAvailable = false;
      } on PlatformException {
        // Ignore keychain error during enumeration
      } catch (_) {}
    }
    return keys.toList();
  }

  /// Returns true if [token] appears to be a valid, structurally-sound JWT.
  /// Rejects dummy offline tokens (e.g. 'offline_token_...', 'token_...', 'mock_...').
  static bool isValidJwt(String? token) {
    if (token == null) return false;
    final t = token.trim();
    if (t.isEmpty ||
        t.startsWith('offline_token_') ||
        t.startsWith('token_') ||
        t.startsWith('mock_')) {
      return false;
    }
    final parts = t.split('.');
    return parts.length == 3 && t.startsWith('ey');
  }

  /// Lists candidate locations for non-secret UI metadata (`.bnx_local_store.json`).
  static List<File> _candidateFiles() {
    final list = <File>[];
    if (kIsWeb) return list;
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      _testStorageFile ??=
          File('${Directory.systemTemp.path}/bnx_test_local_store.json');
      return [_testStorageFile!];
    }
    if (Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? '';
      if (home.contains('/Library/Containers/')) {
        final realHome = home.split('/Library/Containers/').first;
        if (realHome.isNotEmpty) {
          list.add(
            File(
              '$realHome/Library/Application Support/com.bnxmail.app/.bnx_local_store.json',
            ),
          );
        }
      }
      if (home.isNotEmpty) {
        list.add(
          File(
            '$home/Library/Application Support/com.bnxmail.app/.bnx_local_store.json',
          ),
        );
      }
      final user = Platform.environment['USER'];
      if (user != null && user.isNotEmpty) {
        list.add(
          File(
            '/Users/$user/Library/Application Support/com.bnxmail.app/.bnx_local_store.json',
          ),
        );
      }
    } else if (Platform.isLinux) {
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        list.add(File('$home/.config/com.bnxmail.app/.bnx_local_store.json'));
      }
    } else if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'];
      if (appData != null && appData.isNotEmpty) {
        list.add(File('$appData/com.bnxmail.app/.bnx_local_store.json'));
      }
    }
    list.add(
      File('${Directory.systemTemp.path}/com.bnxmail.app/.bnx_local_store.json'),
    );
    return list;
  }

  static bool _isSensitiveMetadataKey(String key) {
    if (_sensitiveKeys.contains(key)) return true;
    return key.startsWith('bnx_access_token') ||
        key.startsWith('bnx_refresh_token') ||
        key.startsWith('cliks_business_access_token') ||
        key.startsWith('cliks_business_refresh_token') ||
        key.startsWith('cliks_business_user');
  }

  static Map<String, dynamic> _scrubSensitiveFields(Map<String, dynamic> raw) {
    final cleaned = <String, dynamic>{};
    raw.forEach((k, v) {
      if (!_sensitiveKeys.contains(k)) {
        cleaned[k] = v;
      }
    });
    return cleaned;
  }

  static void _ensureFallbackLoaded() {
    if (_fallbackLoaded) return;
    _fallbackLoaded = true;
    try {
      final candidates = _candidateFiles();
      Map<String, String>? bestData;

      for (final f in candidates) {
        if (!f.existsSync()) continue;
        try {
          final content = f.readAsStringSync();
          if (content.isEmpty) continue;
          final decoded = jsonDecode(content);
          if (decoded is! Map) continue;

          final candidateMap = <String, String>{};
          decoded.forEach((k, v) {
            if (k != null && v != null) {
              candidateMap[k.toString()] = v.toString();
            }
          });
          bestData ??= candidateMap;
          if ((candidateMap[_kEmail] ?? '').isNotEmpty) {
            bestData = candidateMap;
            break;
          }
        } catch (_) {}
      }

      if (bestData != null) {
        bool scrubbedLegacySecrets = false;
        bestData.forEach((k, v) {
          if (_isSensitiveMetadataKey(k)) {
            // Keep only valid JWTs in secure memory during one-time migration;
            // strip from plain-text file immediately.
            if (!k.contains('refresh') && isValidJwt(v)) {
              _secureMemory.putIfAbsent(k, () => v);
              if (k == _kBnxAccess) {
                cachedAccessToken ??= v;
              }
            }
            scrubbedLegacySecrets = true;
          } else {
            _memoryFallback[k] = v;
          }
        });
        if (scrubbedLegacySecrets) {
          _persistFallback();
        }
      }
    } catch (e) {
      debugPrint('[TOKEN SERVICE] Metadata storage read error: $e');
    }
  }

  static void _persistFallback() {
    try {
      final sanitized = <String, String>{};
      _memoryFallback.forEach((k, v) {
        if (!_isSensitiveMetadataKey(k)) {
          sanitized[k] = v;
        }
      });
      final jsonStr = jsonEncode(sanitized);
      for (final f in _candidateFiles()) {
        try {
          final dir = f.parent;
          if (!dir.existsSync()) {
            dir.createSync(recursive: true);
          }
          f.writeAsStringSync(jsonStr);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[TOKEN SERVICE] Metadata storage persist error: $e');
    }
  }

  static Future<void> _safeWrite({
    required String key,
    required String value,
  }) async {
    _ensureFallbackLoaded();
    if (_isSensitiveMetadataKey(key)) {
      await _secureWrite(key, value);
      return;
    }
    _memoryFallback[key] = value;
    _persistFallback();
  }

  static Future<String?> _safeRead({required String key}) async {
    _ensureFallbackLoaded();
    if (_isSensitiveMetadataKey(key)) {
      return _secureRead(key);
    }
    return _memoryFallback[key];
  }

  static Future<void> _safeDelete({required String key}) async {
    _ensureFallbackLoaded();
    if (_isSensitiveMetadataKey(key)) {
      await _secureDelete(key);
      return;
    }
    _memoryFallback.remove(key);
    _persistFallback();
  }

  static Future<void> _safeDeleteAll() async {
    _ensureFallbackLoaded();
    final preserved = <String, String>{};
    _memoryFallback.forEach((k, v) {
      if (k.startsWith('bnx_biz_onboarded_') ||
          k.startsWith('bnx_user_settings_') ||
          k.startsWith('bnx_user_avatar_') ||
          k == _kExplicitlyLoggedOut) {
        preserved[k] = v;
      }
    });
    _memoryFallback.clear();
    _memoryFallback.addAll(preserved);
    _persistFallback();
  }

  // ── Explicit Auth Token Management API (BNX & Cliks Separation) ──────────

  /// Stores the active (and optionally per-account) BNX Mail token securely.
  static Future<void> saveBnxToken(
    String token, {
    String? refreshToken,
    String? email,
  }) async {
    final cleanToken = token.trim();
    if (!isValidJwt(cleanToken)) return;
    cachedAccessToken = cleanToken;
    await _secureWrite(_kBnxAccess, cleanToken);
    if (refreshToken != null && refreshToken.trim().isNotEmpty) {
      await _secureWrite(_kBnxRefresh, refreshToken.trim());
    }
    final cleanEmail = (email ?? await getUserEmail() ?? '').trim().toLowerCase();
    if (cleanEmail.isNotEmpty) {
      await _secureWrite(_kBnxAccessAccountKey(cleanEmail), cleanToken);
      if (refreshToken != null && refreshToken.trim().isNotEmpty) {
        await _secureWrite(
          _kBnxRefreshAccountKey(cleanEmail),
          refreshToken.trim(),
        );
      }
    }
  }

  /// Retrieves the stored BNX Mail JWT token. Never returns a Cliks token.
  static Future<String?> getBnxToken([String? email]) async {
    final target = (email ?? '').trim().toLowerCase();
    if (target.isNotEmpty) {
      final accountTok = await _secureRead(_kBnxAccessAccountKey(target));
      if (isValidJwt(accountTok)) return accountTok;
    }
    return getAccessToken();
  }

  static Future<void> saveBnxRefreshToken(
    String refreshToken, [
    String? email,
  ]) async {
    final clean = refreshToken.trim();
    if (clean.isEmpty) return;
    await _secureWrite(_kBnxRefresh, clean);
    final target = (email ?? await getUserEmail() ?? '').trim().toLowerCase();
    if (target.isNotEmpty) {
      await _secureWrite(_kBnxRefreshAccountKey(target), clean);
    }
  }

  static Future<String?> getBnxRefreshToken([String? email]) async {
    final target = (email ?? '').trim().toLowerCase();
    if (target.isNotEmpty) {
      final accountRefresh = await _secureRead(_kBnxRefreshAccountKey(target));
      if (accountRefresh != null && accountRefresh.isNotEmpty) {
        return accountRefresh;
      }
    }
    return _secureRead(_kBnxRefresh);
  }

  /// Stores the Cliks Business access token securely (global active + per-email).
  static Future<void> saveCliksAccessToken(
    String token, [
    String? email,
  ]) async {
    final clean = token.trim();
    if (!isValidJwt(clean)) return;
    _ensureFallbackLoaded();
    await _secureWrite(_kCliksAccess, clean);
    final target = (email ?? await getUserEmail() ?? '').trim().toLowerCase();
    if (target.isNotEmpty) {
      await _secureWrite(_kCliksAccessKey(target), clean);
    }
  }

  /// Retrieves the stored Cliks Business access token. Never returns a BNX token.
  static Future<String?> getCliksAccessToken([String? email]) async {
    _ensureFallbackLoaded();
    final target = (email ?? await getUserEmail() ?? '').trim().toLowerCase();
    if (target.isNotEmpty) {
      final perAccount = await _secureRead(_kCliksAccessKey(target));
      if (isValidJwt(perAccount)) {
        final jwtEmail = (getEmailFromJwt(perAccount!) ?? '').trim().toLowerCase();
        if (jwtEmail.isEmpty || jwtEmail == target) {
          return perAccount;
        }
        await _secureDelete(_kCliksAccessKey(target));
      }
      return null;
    }
    final active = await _secureRead(_kCliksAccess);
    return isValidJwt(active) ? active : null;
  }

  /// Stores the Cliks Business refresh token securely.
  static Future<void> saveCliksRefreshToken(
    String refreshToken, [
    String? email,
  ]) async {
    final clean = refreshToken.trim();
    if (clean.isEmpty) return;
    _ensureFallbackLoaded();
    await _secureWrite(_kCliksRefresh, clean);
    final target = (email ?? await getUserEmail() ?? '').trim().toLowerCase();
    if (target.isNotEmpty) {
      await _secureWrite(_kCliksRefreshKey(target), clean);
    }
  }

  /// Retrieves the stored Cliks Business refresh token.
  static Future<String?> getCliksRefreshToken([String? email]) async {
    _ensureFallbackLoaded();
    final target = (email ?? await getUserEmail() ?? '').trim().toLowerCase();
    if (target.isNotEmpty) {
      final perAccount = await _secureRead(_kCliksRefreshKey(target));
      if (perAccount != null && perAccount.trim().isNotEmpty) {
        return perAccount.trim();
      }
      return null;
    }
    final active = await _secureRead(_kCliksRefresh);
    return (active != null && active.trim().isNotEmpty) ? active.trim() : null;
  }

  /// Stores the full Cliks Business session (`accessToken`, `refreshToken`, `user`) atomically.
  static Future<void> saveCliksSession({
    required String accessToken,
    String? refreshToken,
    Map<String, dynamic>? user,
    String? email,
  }) async {
    final target = (email ??
            user?['email']?.toString() ??
            getEmailFromJwt(accessToken) ??
            await getUserEmail() ??
            '')
        .trim()
        .toLowerCase();

    final cleanAccess = accessToken.trim();
    if (isValidJwt(cleanAccess)) {
      await _secureWrite(_kCliksAccess, cleanAccess);
      if (target.isNotEmpty) {
        await _secureWrite(_kCliksAccessKey(target), cleanAccess);
      }
    }

    if (refreshToken != null && refreshToken.trim().isNotEmpty) {
      final cleanRefresh = refreshToken.trim();
      await _secureWrite(_kCliksRefresh, cleanRefresh);
      if (target.isNotEmpty) {
        await _secureWrite(_kCliksRefreshKey(target), cleanRefresh);
      }
    }

    if (user != null && user.isNotEmpty) {
      final encoded = jsonEncode(user);
      await _secureWrite(_kCliksUser, encoded);
      if (target.isNotEmpty) {
        await _secureWrite(_kCliksUserKey(target), encoded);
      }
    }
  }

  /// Reads the stored Cliks Business user profile map if available.
  static Future<Map<String, dynamic>?> getCliksUser([String? email]) async {
    final target = (email ?? await getUserEmail() ?? '').trim().toLowerCase();
    final raw = target.isNotEmpty
        ? await _secureRead(_kCliksUserKey(target))
        : await _secureRead(_kCliksUser);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  /// Clears ONLY the Cliks Business session (accessToken, refreshToken, user)
  /// without disturbing the independent BNX Mail authentication session.
  static Future<void> clearCliksSession([String? email]) async {
    _ensureFallbackLoaded();
    final target = (email ?? await getUserEmail() ?? '').trim().toLowerCase();
    await _secureDelete(_kCliksAccess);
    await _secureDelete(_kCliksRefresh);
    await _secureDelete(_kCliksUser);
    if (target.isNotEmpty) {
      await _secureDelete(_kCliksAccessKey(target));
      await _secureDelete(_kCliksRefreshKey(target));
      await _secureDelete(_kCliksUserKey(target));
    } else {
      final keys = await _secureAllKeys();
      for (final k in keys) {
        if (k.startsWith('cliks_business_')) {
          await _secureDelete(k);
        }
      }
    }
  }

  static Future<void> clearCliksAccessToken([String? email]) async {
    _ensureFallbackLoaded();
    final target = (email ?? await getUserEmail() ?? '').trim().toLowerCase();
    await _secureDelete(_kCliksAccess);
    if (target.isNotEmpty) {
      await _secureDelete(_kCliksAccessKey(target));
    }
  }

  /// Clears ALL authentication tokens for both BNX Mail and Cliks Business.
  static Future<void> clearAllAuthTokens() async {
    cachedAccessToken = null;
    await _secureDelete(_kBnxAccess);
    await _secureDelete(_kBnxRefresh);
    await _secureDelete(_kCliksAccess);
    await _secureDelete(_kCliksRefresh);
    await _secureDelete(_kCliksUser);
    final keys = await _secureAllKeys();
    for (final k in keys) {
      if (_isSensitiveMetadataKey(k)) {
        await _secureDelete(k);
      }
    }
  }

  // ── BNX Tokens (Backward-Compatible Helpers) ───────────────────────────────

  static Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    final cleanAccess = accessToken.trim();
    final cleanRefresh = refreshToken.trim();
    if (!isValidJwt(cleanAccess)) {
      cachedAccessToken = null;
      await _secureDelete(_kBnxAccess);
      await _secureDelete(_kBnxRefresh);
      return;
    }
    cachedAccessToken = cleanAccess;
    await _secureWrite(_kBnxAccess, cleanAccess);
    if (cleanRefresh.isNotEmpty) {
      await _secureWrite(_kBnxRefresh, cleanRefresh);
    }
    final activeEmail = (getEmailFromJwt(cleanAccess) ?? await getUserEmail() ?? '')
        .trim()
        .toLowerCase();
    if (activeEmail.isNotEmpty) {
      await _secureWrite(_kBnxAccessAccountKey(activeEmail), cleanAccess);
      if (cleanRefresh.isNotEmpty) {
        await _secureWrite(_kBnxRefreshAccountKey(activeEmail), cleanRefresh);
      }
    }
  }

  static String? getEmailFromJwt(String token) {
    try {
      final parts = token.split('.');
      if (parts.length == 3) {
        final normalized = base64Url.normalize(parts[1]);
        final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
        if (payload is Map) {
          final email = payload['email']?.toString().trim().toLowerCase();
          if (email != null && email.isNotEmpty) return email;
          final sub = payload['sub']?.toString().trim().toLowerCase();
          if (sub != null && sub.contains('@')) return sub;
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<String?> getAccessToken() async {
    _ensureFallbackLoaded();
    final activeEmail = (await getUserEmail() ?? '').trim().toLowerCase();

    if (activeEmail.isNotEmpty) {
      final perAccount = await _secureRead(_kBnxAccessAccountKey(activeEmail));
      if (isValidJwt(perAccount)) {
        cachedAccessToken = perAccount;
        return perAccount;
      }
    }

    if (isValidJwt(cachedAccessToken)) {
      return cachedAccessToken;
    }

    final stored = await _secureRead(_kBnxAccess);
    if (isValidJwt(stored)) {
      cachedAccessToken = stored;
      return stored;
    }

    // Fallback: look in registered accounts' secure token entries
    final registry = await getSavedAccountsFromRegistry();
    for (final a in registry) {
      final accEmail = (a['email']?.toString() ?? '').trim().toLowerCase();
      if (accEmail.isEmpty) continue;
      final tok = await _secureRead(_kBnxAccessAccountKey(accEmail));
      if (isValidJwt(tok)) {
        cachedAccessToken = tok;
        await _secureWrite(_kBnxAccess, tok!);
        return cachedAccessToken;
      }
    }

    return null;
  }

  static Future<String?> getRefreshToken() async {
    final activeEmail = (await getUserEmail() ?? '').trim().toLowerCase();
    if (activeEmail.isNotEmpty) {
      final perAcc = await _secureRead(_kBnxRefreshAccountKey(activeEmail));
      if (perAcc != null && perAcc.isNotEmpty) return perAcc;
    }
    return _secureRead(_kBnxRefresh);
  }

  static Future<void> clearTokens() async {
    cachedAccessToken = null;
    await _secureDelete(_kBnxAccess);
    await _secureDelete(_kBnxRefresh);
  }

  static Future<void> clearAll() async {
    await clearAllAuthTokens();
    await MultiAccountVault.clearAll();
    await _safeDeleteAll();
  }

  static Future<bool> isLoggedIn() async {
    final token = await getAccessToken();
    return token != null && token.isNotEmpty;
  }

  static Future<bool> isExplicitlyLoggedOut() async {
    _ensureFallbackLoaded();
    final val = await _safeRead(key: _kExplicitlyLoggedOut);
    return val == 'true';
  }

  static Future<void> setExplicitlyLoggedOut(bool value) async {
    _ensureFallbackLoaded();
    if (value) {
      await _safeWrite(key: _kExplicitlyLoggedOut, value: 'true');
    } else {
      await _safeDelete(key: _kExplicitlyLoggedOut);
    }
  }

  // ── User Info & Active Session ─────────────────────────────────────────────

  static Future<String?> getUserEmail() async {
    final email = await _safeRead(key: _kEmail);
    if (email != null && email.isNotEmpty) return email;
    final registry = await getSavedAccountsFromRegistry();
    if (registry.isNotEmpty) {
      final regEmail = registry.first['email']?.toString();
      if (regEmail != null && regEmail.isNotEmpty) return regEmail;
    }
    return null;
  }

  static Future<String?> getUserName() async {
    final name = await _safeRead(key: _kName);
    if (name != null && name.isNotEmpty) return name;
    final email = await getUserEmail();
    if (email != null && email.isNotEmpty) {
      return email.split('@').first;
    }
    return null;
  }

  static Future<void> saveUserInfo({String? email, String? name}) async {
    if (email != null && email.isNotEmpty) {
      final cleanEmail = email.trim().toLowerCase();
      await _safeWrite(key: _kEmail, value: cleanEmail);
      final token = await getAccessToken();
      if (token != null && token.isNotEmpty) {
        await saveAccountToRegistry({
          'id': cleanEmail,
          'email': cleanEmail,
          'name': name ?? cleanEmail.split('@').first,
          'accessToken': token,
          'isPrimary': true,
        });
      }
    }
    if (name != null && name.isNotEmpty) {
      await _safeWrite(key: _kName, value: name);
    }
  }

  // ── User Avatar ────────────────────────────────────────────────────────────

  static Future<String?> getUserAvatar(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isNotEmpty) {
      final val = await _safeRead(key: _kAvatarKey(cleanEmail));
      if (val != null && val.isNotEmpty) return val;
    }
    final globalVal = await _safeRead(key: _kGlobalAvatar);
    return (globalVal != null && globalVal.isNotEmpty) ? globalVal : null;
  }

  static Future<void> saveUserAvatar(String email, String avatar) async {
    final cleanEmail = email.trim().toLowerCase();
    if (avatar.isNotEmpty) {
      await _safeWrite(key: _kGlobalAvatar, value: avatar);
      if (cleanEmail.isNotEmpty) {
        await _safeWrite(key: _kAvatarKey(cleanEmail), value: avatar);
      }
    } else {
      await _safeDelete(key: _kGlobalAvatar);
      if (cleanEmail.isNotEmpty) {
        await _safeDelete(key: _kAvatarKey(cleanEmail));
      }
    }
  }

  // ── User Settings (Non-secret profile/preferences) ─────────────────────────

  static Future<Map<String, dynamic>?> getUserSettings(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return null;
    final str = await _safeRead(key: _kSettingsKey(cleanEmail));
    if (str != null && str.isNotEmpty) {
      try {
        final decoded = jsonDecode(str);
        if (decoded is Map<String, dynamic>) return _scrubSensitiveFields(decoded);
        if (decoded is Map) {
          return _scrubSensitiveFields(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<void> saveUserSettings(
    String email,
    Map<String, dynamic> data,
  ) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isNotEmpty) {
      final incomingTok = data['accessToken']?.toString();
      final incomingRefresh = data['refreshToken']?.toString();
      if (isValidJwt(incomingTok)) {
        await _secureWrite(_kBnxAccessAccountKey(cleanEmail), incomingTok!.trim());
      }
      if (incomingRefresh != null && incomingRefresh.trim().isNotEmpty) {
        await _secureWrite(
          _kBnxRefreshAccountKey(cleanEmail),
          incomingRefresh.trim(),
        );
      }

      final existing = await getUserSettings(cleanEmail) ?? {};
      final merged = _scrubSensitiveFields({...existing, ...data});
      await _safeWrite(key: _kSettingsKey(cleanEmail), value: jsonEncode(merged));
    }
  }

  static Map<String, dynamic>? getUserSettingsSync(String email) {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return null;
    _ensureFallbackLoaded();
    final str = _memoryFallback[_kSettingsKey(cleanEmail)];
    if (str != null && str.isNotEmpty) {
      try {
        final decoded = jsonDecode(str);
        if (decoded is Map<String, dynamic>) return _scrubSensitiveFields(decoded);
        if (decoded is Map) {
          return _scrubSensitiveFields(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }
    return null;
  }

  /// Returns the specific BNX access token for [email], or null if not valid.
  static Future<String?> getTokenForAccount(String email) async {
    final clean = email.trim().toLowerCase();
    if (clean.isEmpty) return getAccessToken();

    final secureTok = await _secureRead(_kBnxAccessAccountKey(clean));
    if (isValidJwt(secureTok)) return secureTok;

    final activeEmail = (await getUserEmail() ?? '').trim().toLowerCase();
    if (activeEmail == clean) {
      final token = await getAccessToken();
      if (isValidJwt(token)) return token;
    }
    return null;
  }

  // ── Multi-Account Registry (Non-secret account list in fallback) ───────────

  static Future<List<Map<String, dynamic>>> getSavedAccountsFromRegistry() async {
    final raw = await _safeRead(key: _kSavedAccountsRegistry);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => _scrubSensitiveFields(Map<String, dynamic>.from(e as Map)))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  static Future<void> saveAccountToRegistry(Map<String, dynamic> account) async {
    final email = (account['email']?.toString() ?? '').trim().toLowerCase();
    if (email.isEmpty) return;

    // Extract any tokens and keep them strictly in secure storage
    String? token = account['accessToken']?.toString();
    String? refresh = account['refreshToken']?.toString();
    if (!isValidJwt(token)) {
      token = await _secureRead(_kBnxAccessAccountKey(email));
    }
    if ((token == null || token.isEmpty)) {
      final currentToken = await getAccessToken();
      if (currentToken != null && currentToken.isNotEmpty) {
        final jwtEmail = getEmailFromJwt(currentToken);
        if (jwtEmail == email) {
          token = currentToken;
        }
      }
    }
    if (token != null && isValidJwt(token)) {
      await _secureWrite(_kBnxAccessAccountKey(email), token.trim());
    }
    if (refresh != null && refresh.trim().isNotEmpty) {
      await _secureWrite(_kBnxRefreshAccountKey(email), refresh.trim());
    }

    final existing = await getSavedAccountsFromRegistry();
    final targetExisting = existing.firstWhere(
      (a) => (a['email']?.toString() ?? '').toLowerCase() == email,
      orElse: () => {},
    );
    final updated = existing
        .where((a) => (a['email']?.toString() ?? '').toLowerCase() != email)
        .toList();

    final sanitized = _scrubSensitiveFields({
      ...targetExisting,
      ...account,
      'email': email,
      'id': email,
    });
    updated.add(sanitized);
    await _safeWrite(key: _kSavedAccountsRegistry, value: jsonEncode(updated));
  }

  static Future<void> removeAccountFromRegistry(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    final existing = await getSavedAccountsFromRegistry();
    final updated = existing
        .where((a) => (a['email']?.toString() ?? '').toLowerCase() != cleanEmail)
        .toList();
    await _safeWrite(key: _kSavedAccountsRegistry, value: jsonEncode(updated));
    await _secureDelete(_kBnxAccessAccountKey(cleanEmail));
    await _secureDelete(_kBnxRefreshAccountKey(cleanEmail));
    await clearCliksSession(cleanEmail);
  }

  static Future<void> switchActiveAccountSession(String id) async {
    final clean = id.trim().toLowerCase();
    cachedAccessToken = null;
    final accounts = await getSavedAccountsFromRegistry();
    final target = accounts.firstWhere(
      (a) {
        final email = (a['email']?.toString() ?? '').trim().toLowerCase();
        final accId = (a['id']?.toString() ?? '').trim().toLowerCase();
        final username = email.contains('@') ? email.split('@').first : email;
        return email == clean || accId == clean || username == clean;
      },
      orElse: () => {},
    );

    final targetEmail = (target['email']?.toString() ?? clean).trim().toLowerCase();
    final name = target['name']?.toString() ?? targetEmail.split('@').first;

    final bnxAccess = await _secureRead(_kBnxAccessAccountKey(targetEmail)) ?? '';
    final bnxRefresh = await _secureRead(_kBnxRefreshAccountKey(targetEmail)) ?? '';

    if (isValidJwt(bnxAccess)) {
      cachedAccessToken = bnxAccess;
      await _secureWrite(_kBnxAccess, bnxAccess);
      if (bnxRefresh.isNotEmpty) {
        await _secureWrite(_kBnxRefresh, bnxRefresh);
      } else {
        await _secureDelete(_kBnxRefresh);
      }
    } else {
      cachedAccessToken = null;
      await _secureDelete(_kBnxAccess);
      await _secureDelete(_kBnxRefresh);
    }

    // Activate account-scoped Cliks tokens if present, otherwise clear active global pointer
    final cliksAccess = await _secureRead(_kCliksAccessKey(targetEmail));
    final cliksRefresh = await _secureRead(_kCliksRefreshKey(targetEmail));
    final cliksUser = await _secureRead(_kCliksUserKey(targetEmail));
    if (isValidJwt(cliksAccess)) {
      await _secureWrite(_kCliksAccess, cliksAccess!);
    } else {
      await _secureDelete(_kCliksAccess);
    }
    if (cliksRefresh != null && cliksRefresh.isNotEmpty) {
      await _secureWrite(_kCliksRefresh, cliksRefresh);
    } else {
      await _secureDelete(_kCliksRefresh);
    }
    if (cliksUser != null && cliksUser.isNotEmpty) {
      await _secureWrite(_kCliksUser, cliksUser);
    } else {
      await _secureDelete(_kCliksUser);
    }

    await _safeWrite(key: _kEmail, value: targetEmail);
    if (name.isNotEmpty) {
      await _safeWrite(key: _kName, value: name);
    }

    final updated = accounts.map((acc) {
      final accEmail = (acc['email']?.toString() ?? '').toLowerCase();
      final accId = (acc['id']?.toString() ?? '').toLowerCase();
      final username = accEmail.contains('@') ? accEmail.split('@').first : accEmail;
      return {
        ...acc,
        'isPrimary': (accEmail == clean || accId == clean || username == clean),
      };
    }).toList();
    await _safeWrite(key: _kSavedAccountsRegistry, value: jsonEncode(updated));
  }

  // ── Business Onboarding ────────────────────────────────────────────────────

  static Future<void> setBusinessOnboardingCompleted(
    String email, {
    bool completed = true,
  }) async {
    final clean = email.trim().toLowerCase();
    if (clean.isNotEmpty) {
      await _safeWrite(
        key: _kBizOnboardedKey(clean),
        value: completed ? 'true' : 'false',
      );
    }
  }

  static Future<bool> isBusinessOnboardingCompleted(String email) async {
    final clean = email.trim().toLowerCase();
    if (clean.isEmpty) return false;
    final val = await _safeRead(key: _kBizOnboardedKey(clean));
    return val == 'true';
  }
}
