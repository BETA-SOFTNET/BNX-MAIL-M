import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure wrapper around [FlutterSecureStorage] for JWT token persistence.
/// Tokens survive app restarts and cannot be read by other apps on device.
/// Includes an in-memory and local disk fallback for desktop/macOS platforms
/// where macOS Keychain entitlements (-34018) prevent access in development builds.
class TokenService {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    mOptions: MacOsOptions(useDataProtectionKeyChain: false),
  );

  static const _kAccess = 'bnx_access_token';
  static const _kRefresh = 'bnx_refresh_token';
  static const _kEmail = 'bnx_user_email';
  static const _kName = 'bnx_user_name';

  static String? cachedAccessToken;

  // On desktop platforms (macOS/Linux/Windows) or Web, use resilient local disk storage
  // directly to avoid Keychain OSStatus error 13 / -34018 entitlement blockers.
  // Mobile platforms (Android/iOS) continue to use native FlutterSecureStorage.
  static bool get _useFallbackDirectly =>
      !kIsWeb && (Platform.isMacOS || Platform.isLinux || Platform.isWindows);

  // ── Resilient Fallback Storage ───────────────────────────────────────────
  static final Map<String, String> _memoryFallback = {};
  static bool _fallbackLoaded = false;

  static File? _resolveFallbackFile() {
    try {
      if (kIsWeb) return null;
      Directory? baseDir;
      if (Platform.isMacOS) {
        final home = Platform.environment['HOME'];
        if (home != null && home.isNotEmpty) {
          baseDir = Directory('$home/Library/Application Support/com.bnxmail.app');
        }
      } else if (Platform.isLinux) {
        final home = Platform.environment['HOME'];
        if (home != null && home.isNotEmpty) {
          baseDir = Directory('$home/.config/com.bnxmail.app');
        }
      } else if (Platform.isWindows) {
        final appData = Platform.environment['APPDATA'];
        if (appData != null && appData.isNotEmpty) {
          baseDir = Directory('$appData/com.bnxmail.app');
        }
      }
      baseDir ??= Directory('${Directory.systemTemp.path}/com.bnxmail.app');
      if (!baseDir.existsSync()) {
        baseDir.createSync(recursive: true);
      }
      return File('${baseDir.path}/.bnx_local_store.json');
    } catch (_) {
      return null;
    }
  }

  static void _ensureFallbackLoaded() {
    if (_fallbackLoaded) return;
    _fallbackLoaded = true;
    try {
      final file = _resolveFallbackFile();
      if (file != null && file.existsSync()) {
        final content = file.readAsStringSync();
        if (content.isNotEmpty) {
          final decoded = jsonDecode(content);
          if (decoded is Map) {
            decoded.forEach((k, v) {
              if (k != null && v != null) {
                _memoryFallback[k.toString()] = v.toString();
              }
            });
          }
        }
      }
    } catch (e) {
      print('[TOKEN SERVICE] Fallback storage read error: $e');
    }
  }

  static void _persistFallback() {
    try {
      final file = _resolveFallbackFile();
      if (file != null) {
        file.writeAsStringSync(jsonEncode(_memoryFallback));
      }
    } catch (e) {
      print('[TOKEN SERVICE] Fallback storage persist error: $e');
    }
  }

  static Future<void> _safeWrite({required String key, required String value}) async {
    _ensureFallbackLoaded();
    _memoryFallback[key] = value;
    _persistFallback();

    if (!_useFallbackDirectly) {
      try {
        await _storage.write(key: key, value: value);
      } catch (e) {
        print('[TOKEN SERVICE] Secure storage write warning for key "$key" ($e). Using local fallback store.');
      }
    }
  }

  static Future<String?> _safeRead({required String key}) async {
    _ensureFallbackLoaded();

    // Serve immediately from the in-memory cache so Android/iOS do not pay
    // EncryptedSharedPreferences / Keychain IPC overhead on every read.
    if (_memoryFallback.containsKey(key)) {
      return _memoryFallback[key];
    }

    if (!_useFallbackDirectly) {
      try {
        final val = await _storage.read(key: key);
        if (val != null) {
          _memoryFallback[key] = val;
          return val;
        }
      } catch (e) {
        print('[TOKEN SERVICE] Secure storage read warning for key "$key" ($e). Reading from fallback store.');
      }
    }

    return _memoryFallback[key];
  }

  static Future<void> _safeDelete({required String key}) async {
    _ensureFallbackLoaded();
    _memoryFallback.remove(key);
    _persistFallback();

    if (!_useFallbackDirectly) {
      try {
        await _storage.delete(key: key);
      } catch (e) {
        print('[TOKEN SERVICE] Secure storage delete warning for key "$key" ($e).');
      }
    }
  }

  static Future<void> _safeDeleteAll() async {
    _ensureFallbackLoaded();
    // Preserve account onboarding states, user settings, and avatars
    final preserved = <String, String>{};
    _memoryFallback.forEach((k, v) {
      if (k.startsWith('bnx_biz_onboarded_') ||
          k.startsWith('bnx_user_settings_') ||
          k.startsWith('bnx_user_avatar_')) {
        preserved[k] = v;
      }
    });
    _memoryFallback.clear();
    _memoryFallback.addAll(preserved);
    _persistFallback();

    if (!_useFallbackDirectly) {
      try {
        await _safeDelete(key: _kAccess);
        await _safeDelete(key: _kRefresh);
        await _safeDelete(key: _kEmail);
        await _safeDelete(key: _kName);
        await _safeDelete(key: _kSavedAccountsRegistry);
      } catch (e) {
        print('[TOKEN SERVICE] Secure storage clear error ($e).');
      }
    }
  }

  // ── Write ────────────────────────────────────────────────────────────────

  static Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    cachedAccessToken = accessToken;
    await _safeWrite(key: _kAccess, value: accessToken);
    await _safeWrite(key: _kRefresh, value: refreshToken);
  }

  static Future<void> clearTokens() async {
    cachedAccessToken = null;
    await _safeDelete(key: _kAccess);
    await _safeDelete(key: _kRefresh);
    await _safeDelete(key: _kEmail);
    await _safeDelete(key: _kName);
  }

  /// Clears only the active session tokens while keeping every saved account
  /// (and its tokens) in the multi-account registry. Used when a single
  /// refresh fails so a transient error cannot log the user out of all
  /// accounts.
  static Future<void> clearActiveSessionPreservingAccounts() async {
    cachedAccessToken = null;
    await _safeDelete(key: _kAccess);
    await _safeDelete(key: _kRefresh);
    await _safeDelete(key: _kEmail);
    await _safeDelete(key: _kName);
  }

  static Future<void> saveUserInfo({
    required String email,
    required String name,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    await _safeWrite(key: _kEmail, value: cleanEmail);
    await _safeWrite(key: _kName, value: name);
    final token = await getAccessToken();
    final refreshToken = await getRefreshToken();
    if (token != null && token.isNotEmpty && cleanEmail.isNotEmpty) {
      await saveAccountToRegistry(
        email: cleanEmail,
        name: name,
        accessToken: token,
        refreshToken: refreshToken,
      );
    }
  }

  // ── Multi-Account Registry ───────────────────────────────────────────────
  static const _kSavedAccountsRegistry = 'bnx_saved_accounts_registry';

  /// Save account credentials to multi-account registry
  static Future<void> saveAccountToRegistry({
    required String email,
    required String name,
    required String accessToken,
    String? refreshToken,
    String? avatarUrl,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return;

    final existing = await getSavedAccountsFromRegistry();
    final prevEntry = existing.firstWhere(
      (a) => a['email']?.toString().trim().toLowerCase() == cleanEmail,
      orElse: () => {},
    );
    final updated = existing
        .where((a) => a['email']?.toString().trim().toLowerCase() != cleanEmail)
        .toList();

    final effectiveRefresh = (refreshToken != null && refreshToken.isNotEmpty)
        ? refreshToken
        : (prevEntry['refreshToken']?.toString() ?? '');
    final effectiveAvatar = (avatarUrl != null && avatarUrl.isNotEmpty)
        ? avatarUrl
        : (prevEntry['avatarUrl']?.toString() ?? '');
    final effectiveName = name.isNotEmpty ? name : cleanEmail.split('@').first;

    // Auth/sync paths call this on every token refresh and profile response.
    // Skip the write (and the log) when the stored entry is already identical,
    // otherwise every response churns secure storage for no reason.
    if (prevEntry.isNotEmpty &&
        prevEntry['accessToken']?.toString() == accessToken &&
        prevEntry['refreshToken']?.toString() == effectiveRefresh &&
        prevEntry['avatarUrl']?.toString() == effectiveAvatar &&
        prevEntry['name']?.toString() == effectiveName) {
      return;
    }

    updated.add({
      'email': cleanEmail,
      'name': effectiveName,
      'accessToken': accessToken,
      'refreshToken': effectiveRefresh,
      'avatarUrl': effectiveAvatar,
    });

    await _safeWrite(key: _kSavedAccountsRegistry, value: jsonEncode(updated));
    print('[TOKEN SERVICE] Account $cleanEmail saved to registry. Total accounts: ${updated.length}');
  }

  /// Returns true if [email] has a non-empty saved session token in registry.
  static Future<bool> hasSavedSession(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return false;
    final accounts = await getSavedAccountsFromRegistry();
    final target = accounts.firstWhere(
      (a) => a['email']?.toString().trim().toLowerCase() == cleanEmail,
      orElse: () => {},
    );
    final token = target['accessToken']?.toString() ?? '';
    return token.isNotEmpty;
  }

  /// Get list of all saved accounts from registry
  static Future<List<Map<String, dynamic>>> getSavedAccountsFromRegistry() async {
    final raw = await _safeRead(key: _kSavedAccountsRegistry);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      print('[TOKEN SERVICE ERROR] Failed to parse saved accounts registry: $e');
    }
    return [];
  }

  /// Resolves the bearer token bound to a specific [email] from the account
  /// registry, falling back to the active session token only when the active
  /// session email matches [email]. Prevents sending Account A's token on a
  /// request addressed to Account B during rapid switching.
  static Future<String?> getAccessTokenForAccount(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return getAccessToken();

    final accounts = await getSavedAccountsFromRegistry();
    final target = accounts.firstWhere(
      (a) => a['email']?.toString().trim().toLowerCase() == cleanEmail,
      orElse: () => const <String, dynamic>{},
    );
    final registryToken = target['accessToken']?.toString() ?? '';
    if (registryToken.isNotEmpty) {
      return registryToken;
    }

    final activeEmail = (await getUserEmail() ?? '').trim().toLowerCase();
    if (activeEmail == cleanEmail) {
      return getAccessToken();
    }
    return null;
  }

  /// Atomically updates active credentials (in-memory token + persistent keys
  /// + multi-account registry) under the serialized [_switchSessionLock].
  static Future<void> setActiveCredentialsAtomic({
    required String email,
    required String accessToken,
    String? refreshToken,
    String? name,
  }) async {
    final prev = _switchSessionLock;
    final completer = Completer<void>();
    _switchSessionLock = completer.future;
    if (prev != null) {
      try {
        await prev;
      } catch (_) {}
    }
    try {
      final cleanEmail = email.trim().toLowerCase();
      final effectiveName = (name != null && name.isNotEmpty)
          ? name
          : cleanEmail.split('@').first;
      await saveTokens(
        accessToken: accessToken,
        refreshToken: refreshToken ?? '',
      );
      await _safeWrite(key: _kEmail, value: cleanEmail);
      await _safeWrite(key: _kName, value: effectiveName);
      await saveAccountToRegistry(
        email: cleanEmail,
        name: effectiveName,
        accessToken: accessToken,
        refreshToken: refreshToken,
      );
    } finally {
      completer.complete();
      if (identical(_switchSessionLock, completer.future)) {
        _switchSessionLock = null;
      }
    }
  }

  static Future<void>? _switchSessionLock;

  /// Set selected account as active session. Serialized with a queue lock so
  /// rapid back-and-forth account switches can never interleave secure-storage
  /// writes out of order.
  static Future<void> switchActiveAccountSession(String email) async {
    final prev = _switchSessionLock;
    final completer = Completer<void>();
    _switchSessionLock = completer.future;
    if (prev != null) {
      try {
        await prev;
      } catch (_) {}
    }
    try {
      await _switchActiveAccountSessionImpl(email);
    } finally {
      completer.complete();
      if (identical(_switchSessionLock, completer.future)) {
        _switchSessionLock = null;
      }
    }
  }

  static Future<void> _switchActiveAccountSessionImpl(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return;

    final accounts = await getSavedAccountsFromRegistry();
    final target = accounts.firstWhere(
      (a) => a['email']?.toString().trim().toLowerCase() == cleanEmail,
      orElse: () => {},
    );

    if (target.isNotEmpty) {
      final accessToken = target['accessToken']?.toString() ?? '';
      final refreshToken = target['refreshToken']?.toString() ?? '';
      final name = target['name']?.toString() ?? cleanEmail.split('@').first;
      final avatar = target['avatarUrl']?.toString() ?? '';

      if (accessToken.isNotEmpty) {
        await saveTokens(accessToken: accessToken, refreshToken: refreshToken);
        await _safeWrite(key: _kEmail, value: cleanEmail);
        await _safeWrite(key: _kName, value: name);
        if (avatar.isNotEmpty) {
          await saveUserAvatar(cleanEmail, avatar);
        }
        print('[TOKEN SERVICE] Active session switched to: $cleanEmail');
      } else {
        cachedAccessToken = null;
        await _safeDelete(key: _kAccess);
        await _safeDelete(key: _kRefresh);
        await _safeWrite(key: _kEmail, value: cleanEmail);
      }
    } else {
      cachedAccessToken = null;
      await _safeDelete(key: _kAccess);
      await _safeDelete(key: _kRefresh);
      await _safeWrite(key: _kEmail, value: cleanEmail);
      print('[TOKEN SERVICE] Active session email updated to: $cleanEmail');
    }
  }

  /// Remove account from registry (on logout)
  static Future<void> removeAccountFromRegistry(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    final existing = await getSavedAccountsFromRegistry();
    final updated = existing.where((a) => a['email']?.toString().trim().toLowerCase() != cleanEmail).toList();
    await _safeWrite(key: _kSavedAccountsRegistry, value: jsonEncode(updated));
  }

  // ── Read ─────────────────────────────────────────────────────────────────

  static Future<String?> getAccessToken() async {
    if (cachedAccessToken != null && cachedAccessToken!.isNotEmpty) {
      return cachedAccessToken;
    }
    cachedAccessToken = await _safeRead(key: _kAccess);
    return cachedAccessToken;
  }

  static Future<String?> getRefreshToken() async =>
      _safeRead(key: _kRefresh);

  static Future<String?> getUserEmail() async => _safeRead(key: _kEmail);

  static Future<String?> getUserName() async => _safeRead(key: _kName);

  static const _kGlobalAvatar = 'bnx_user_avatar_global';

  static String _kAvatarKey(String email) =>
      'bnx_user_avatar_${email.trim().toLowerCase()}';

  /// Update avatarUrl for an account in the saved accounts registry
  static Future<void> updateAccountAvatarInRegistry(String email, String avatarUrl) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return;
    try {
      final existing = await getSavedAccountsFromRegistry();
      if (existing.isEmpty) return;
      final updated = existing.map((a) {
        if (a['email']?.toString().trim().toLowerCase() == cleanEmail) {
          return {...a, 'avatarUrl': avatarUrl};
        }
        return a;
      }).toList();
      await _safeWrite(key: _kSavedAccountsRegistry, value: jsonEncode(updated));
    } catch (_) {}
  }

  static Future<void> saveUserAvatar(String email, String avatarUrl) async {
    final cleanEmail = email.trim().toLowerCase();
    if (avatarUrl.isNotEmpty) {
      await _safeWrite(key: _kGlobalAvatar, value: avatarUrl);
      if (cleanEmail.isNotEmpty) {
        await _safeWrite(key: _kAvatarKey(cleanEmail), value: avatarUrl);
        await updateAccountAvatarInRegistry(cleanEmail, avatarUrl);
      }
    } else {
      await _safeDelete(key: _kGlobalAvatar);
      if (cleanEmail.isNotEmpty) {
        await _safeDelete(key: _kAvatarKey(cleanEmail));
        await updateAccountAvatarInRegistry(cleanEmail, '');
      }
    }
  }

  static Future<String?> getUserAvatar(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isNotEmpty) {
      final val = await _safeRead(key: _kAvatarKey(cleanEmail));
      if (val != null) {
        return val.isNotEmpty ? val : null;
      }
      return null;
    }
    final globalVal = await _safeRead(key: _kGlobalAvatar);
    return (globalVal != null && globalVal.isNotEmpty) ? globalVal : null;
  }

  static String _kSettingsKey(String email) =>
      'bnx_user_settings_${email.trim().toLowerCase()}';

  static Future<void> saveUserSettings(String email, Map<String, dynamic> settings) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isNotEmpty) {
      final existing = await getUserSettings(cleanEmail) ?? {};
      final merged = {...existing, ...settings};
      await _safeWrite(key: _kSettingsKey(cleanEmail), value: jsonEncode(merged));
    }
  }

  static Future<Map<String, dynamic>?> getUserSettings(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return null;
    final str = await _safeRead(key: _kSettingsKey(cleanEmail));
    if (str != null && str.isNotEmpty) {
      try {
        return jsonDecode(str) as Map<String, dynamic>;
      } catch (_) {}
    }
    return null;
  }

  static String _kCustomLabelsKey(String email) =>
      'bnx_user_custom_labels_${email.trim().toLowerCase()}';

  static Future<void> saveUserCustomLabels(String email, List<Map<String, dynamic>> labels) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isNotEmpty) {
      await _safeWrite(key: _kCustomLabelsKey(cleanEmail), value: jsonEncode(labels));
    }
  }

  static Future<List<Map<String, dynamic>>> getUserCustomLabels(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return [];
    final str = await _safeRead(key: _kCustomLabelsKey(cleanEmail));
    if (str != null && str.isNotEmpty) {
      try {
        final list = jsonDecode(str);
        if (list is List) {
          return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }
      } catch (_) {}
    }
    return [];
  }

  static String _kTemplatesKey(String email) =>
      'bnx_user_templates_${email.trim().toLowerCase()}';

  static Future<void> saveUserTemplates(String email, List<Map<String, dynamic>> templates) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isNotEmpty) {
      await _safeWrite(key: _kTemplatesKey(cleanEmail), value: jsonEncode(templates));
    }
  }

  static Future<List<Map<String, dynamic>>> getUserTemplates(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return [];
    final str = await _safeRead(key: _kTemplatesKey(cleanEmail));
    if (str != null && str.isNotEmpty) {
      try {
        final list = jsonDecode(str);
        if (list is List) {
          return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }
      } catch (_) {}
    }
    return [];
  }

  /// Returns true if a valid access token is stored (session is persisted).
  static Future<bool> hasToken() async {
    final token = await getAccessToken();
    return token != null && token.isNotEmpty;
  }

  /// Guard for authenticated providers: returns false on cold start / login
  /// before a user session exists. Startup fetches must check this so they do
  /// not hit protected endpoints (and trigger 401 refresh storms) pre-login.
  static Future<bool> hasActiveSession() async {
    final token = await getAccessToken();
    if (token == null || token.isEmpty) return false;
    final email = await getUserEmail();
    return email != null && email.trim().isNotEmpty;
  }

  // ── Casbox Install Timestamp ─────────────────────────────────────────────
  // Stores the timestamp of first app launch after install.
  // Messages with timestamps BEFORE this are "old" → auto-Received.
  // Messages with timestamps AFTER this are "new" → go to Requests.
  // Wiped on uninstall, so reinstall resets the boundary.
  static const _kInstallTimestamp = 'bnx_casbox_install_timestamp';

  /// Returns the install timestamp. If none exists (first launch), stores NOW and returns it.
  static Future<DateTime> getInstallTimestamp() async {
    final str = await _safeRead(key: _kInstallTimestamp);
    if (str != null && str.isNotEmpty) {
      try {
        return DateTime.parse(str);
      } catch (_) {}
    }
    // First launch after install — record current time
    final now = DateTime.now();
    await _safeWrite(key: _kInstallTimestamp, value: now.toIso8601String());
    print('[TOKEN SERVICE] First launch detected. Install timestamp set to: ${now.toIso8601String()}');
    return now;
  }

  static String _kAcceptedCasboxIds(String email) => 'bnx_accepted_casbox_ids_${email.trim().toLowerCase()}';
  static String _kRejectedCasboxIds(String email) => 'bnx_rejected_casbox_ids_${email.trim().toLowerCase()}';
  static String _kAcceptedCasboxSenders(String email) => 'bnx_accepted_casbox_senders_${email.trim().toLowerCase()}';
  static String _kRejectedCasboxSenders(String email) => 'bnx_rejected_casbox_senders_${email.trim().toLowerCase()}';

  static Future<List<String>> getAcceptedCasboxIds() async {
    final email = await getUserEmail() ?? '';
    final str = await _safeRead(key: _kAcceptedCasboxIds(email));
    if (str != null && str.isNotEmpty) {
      try {
        final list = jsonDecode(str) as List;
        return list.map((e) => e.toString()).toList();
      } catch (_) {}
    }
    return [];
  }

  static Future<void> saveAcceptedCasboxId(String id) async {
    final email = await getUserEmail() ?? '';
    final current = await getAcceptedCasboxIds();
    if (!current.contains(id)) {
      current.add(id);
      await _safeWrite(key: _kAcceptedCasboxIds(email), value: jsonEncode(current));
    }
  }

  static Future<List<String>> getRejectedCasboxIds() async {
    final email = await getUserEmail() ?? '';
    final str = await _safeRead(key: _kRejectedCasboxIds(email));
    if (str != null && str.isNotEmpty) {
      try {
        final list = jsonDecode(str) as List;
        return list.map((e) => e.toString()).toList();
      } catch (_) {}
    }
    return [];
  }

  static Future<void> saveRejectedCasboxId(String id) async {
    final email = await getUserEmail() ?? '';
    final current = await getRejectedCasboxIds();
    if (!current.contains(id)) {
      current.add(id);
      await _safeWrite(key: _kRejectedCasboxIds(email), value: jsonEncode(current));
    }
  }

  static Future<Set<String>> getAcceptedCasboxSenders() async {
    final email = await getUserEmail() ?? '';
    final str = await _safeRead(key: _kAcceptedCasboxSenders(email));
    if (str == null || str.isEmpty) return {};
    try {
      final List list = jsonDecode(str);
      return list.map((e) => e.toString().trim().toLowerCase()).toSet();
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveAcceptedCasboxSender(String senderEmail) async {
    final email = await getUserEmail() ?? '';
    final normalized = senderEmail.trim().toLowerCase();
    if (normalized.isEmpty) return;
    final set = await getAcceptedCasboxSenders();
    set.add(normalized);
    await _safeWrite(key: _kAcceptedCasboxSenders(email), value: jsonEncode(set.toList()));
  }

  static Future<Set<String>> getRejectedCasboxSenders() async {
    final email = await getUserEmail() ?? '';
    final str = await _safeRead(key: _kRejectedCasboxSenders(email));
    if (str == null || str.isEmpty) return {};
    try {
      final List list = jsonDecode(str);
      return list.map((e) => e.toString().trim().toLowerCase()).toSet();
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveRejectedCasboxSender(String senderEmail) async {
    final email = await getUserEmail() ?? '';
    final normalized = senderEmail.trim().toLowerCase();
    if (normalized.isEmpty) return;
    final set = await getRejectedCasboxSenders();
    set.add(normalized);
    await _safeWrite(key: _kRejectedCasboxSenders(email), value: jsonEncode(set.toList()));
  }

  static String _kReadCasboxIdsForEmail(String email) => 'bnx_read_casbox_ids_${email.trim().toLowerCase()}';

  static Future<List<String>> getReadCasboxIds() async {
    final email = await getUserEmail() ?? '';
    final str = await _safeRead(key: _kReadCasboxIdsForEmail(email));
    if (str != null && str.isNotEmpty) {
      try {
        final list = jsonDecode(str) as List;
        return list.map((e) => e.toString()).toList();
      } catch (_) {}
    }
    return [];
  }

  static Future<void> markCasboxRead(String id) async {
    final email = await getUserEmail() ?? '';
    final current = await getReadCasboxIds();
    if (!current.contains(id)) {
      current.add(id);
      await _safeWrite(key: _kReadCasboxIdsForEmail(email), value: jsonEncode(current));
    }
  }

  // ── Casbox Archive / Unarchive Persistence ─────────────────────────────────

  static List<String> _casboxArchivedKeys(String? userEmail) {
    final email = userEmail?.trim().toLowerCase() ?? '';
    final handle = email.contains('@') ? email.split('@').first : email;
    return [
      if (email.isNotEmpty) 'bnx_casbox_archived_message_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_casbox_archived_message_ids_$handle',
      'bnx_casbox_archived_message_ids',
      if (email.isNotEmpty) 'bnx_archived_casbox_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_archived_casbox_ids_$handle',
      'bnx_archived_casbox_ids',
    ];
  }

  static List<String> _casboxUnarchivedKeys(String? userEmail) {
    final email = userEmail?.trim().toLowerCase() ?? '';
    final handle = email.contains('@') ? email.split('@').first : email;
    return [
      if (email.isNotEmpty) 'bnx_casbox_unarchived_message_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_casbox_unarchived_message_ids_$handle',
      'bnx_casbox_unarchived_message_ids',
      if (email.isNotEmpty) 'bnx_unarchived_casbox_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_unarchived_casbox_ids_$handle',
      'bnx_unarchived_casbox_ids',
    ];
  }

  static Future<void> clearCasboxArchivePersistence() async {
    final email = await getUserEmail() ?? '';
    try {
      for (final key in _casboxArchivedKeys(email)) {
        await _safeWrite(key: key, value: '[]');
      }
      for (final key in _casboxUnarchivedKeys(email)) {
        await _safeWrite(key: key, value: '[]');
      }
    } catch (_) {}
  }

  static Future<Set<String>> getArchivedCasboxIds([String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    for (final key in _casboxArchivedKeys(email)) {
      final raw = await _safeRead(key: key);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw.trim());
          if (decoded is List) {
            return decoded.map((e) => e.toString()).toSet();
          }
        } catch (_) {}
      }
    }
    return {};
  }

  static Future<void> saveArchivedCasboxId(String id, [String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    if (email.isEmpty) return;
    final current = await getArchivedCasboxIds(email);
    current.add(id);
    final val = jsonEncode(current.toList());
    for (final key in _casboxArchivedKeys(email)) {
      await _safeWrite(key: key, value: val);
    }

    final unarchived = await getUnarchivedCasboxIds(email);
    if (unarchived.remove(id)) {
      final unVal = jsonEncode(unarchived.toList());
      for (final key in _casboxUnarchivedKeys(email)) {
        await _safeWrite(key: key, value: unVal);
      }
    }
  }

  static Future<void> removeArchivedCasboxId(String id, [String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    if (email.isEmpty) return;
    final current = await getArchivedCasboxIds(email);
    if (current.remove(id)) {
      final val = jsonEncode(current.toList());
      for (final key in _casboxArchivedKeys(email)) {
        await _safeWrite(key: key, value: val);
      }
    }
    final unarchived = await getUnarchivedCasboxIds(email);
    unarchived.add(id);
    final unVal = jsonEncode(unarchived.toList());
    for (final key in _casboxUnarchivedKeys(email)) {
      await _safeWrite(key: key, value: unVal);
    }
  }

  static Future<Set<String>> getUnarchivedCasboxIds([String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    for (final key in _casboxUnarchivedKeys(email)) {
      final raw = await _safeRead(key: key);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw.trim());
          if (decoded is List) {
            return decoded.map((e) => e.toString()).toSet();
          }
        } catch (_) {}
      }
    }
    return {};
  }

  static Future<void> saveUnarchivedCasboxId(String id, [String? userEmail]) async {
    await removeArchivedCasboxId(id, userEmail);
  }

  static Future<void> removeUnarchivedCasboxId(String id) async {
    // No-op
  }

  // ── Casbox Message Starring Persistence ───────────────────────────────────

  static List<String> _casboxStarredKeys(String? userEmail) {
    final email = userEmail?.trim().toLowerCase() ?? '';
    final handle = email.contains('@') ? email.split('@').first : email;
    return [
      if (email.isNotEmpty) 'bnx_casbox_starred_messages_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_casbox_starred_messages_$handle',
      'bnx_casbox_starred_messages',
    ];
  }

  static List<String> _casboxUnstarredKeys(String? userEmail) {
    final email = userEmail?.trim().toLowerCase() ?? '';
    final handle = email.contains('@') ? email.split('@').first : email;
    return [
      if (email.isNotEmpty) 'bnx_casbox_unstarred_messages_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_casbox_unstarred_messages_$handle',
      'bnx_casbox_unstarred_messages',
    ];
  }

  static Future<Set<String>> getStarredCasboxIds([String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    for (final key in _casboxStarredKeys(email)) {
      final raw = await _safeRead(key: key);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw.trim());
          if (decoded is List) {
            return decoded.map((e) => e.toString()).toSet();
          }
        } catch (_) {}
      }
    }
    return {};
  }

  static Future<Set<String>> getUnstarredCasboxIds([String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    for (final key in _casboxUnstarredKeys(email)) {
      final raw = await _safeRead(key: key);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw.trim());
          if (decoded is List) {
            return decoded.map((e) => e.toString()).toSet();
          }
        } catch (_) {}
      }
    }
    return {};
  }

  static Future<void> toggleStarredCasboxId(String id, bool starred, [String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final starredSet = await getStarredCasboxIds(email);
    final unstarredSet = await getUnstarredCasboxIds(email);
    if (starred) {
      starredSet.add(id);
      unstarredSet.remove(id);
    } else {
      starredSet.remove(id);
      unstarredSet.add(id);
    }
    final starredVal = jsonEncode(starredSet.toList());
    for (final key in _casboxStarredKeys(email)) {
      await _safeWrite(key: key, value: starredVal);
    }
    final unstarredVal = jsonEncode(unstarredSet.toList());
    for (final key in _casboxUnstarredKeys(email)) {
      await _safeWrite(key: key, value: unstarredVal);
    }
  }

  // ── Persistent Label Storage ──────────────────────────────────────────────

  static const _kAssignedEmailLabels = 'bnx_assigned_email_labels';

  static String _assignedLabelsKey(String? email) {
    final clean = email?.trim().toLowerCase() ?? '';
    return clean.isNotEmpty
        ? '${_kAssignedEmailLabels}_$clean'
        : _kAssignedEmailLabels;
  }

  static Future<Map<String, List<String>>> getAssignedEmailLabels([
    String? accountEmail,
  ]) async {
    final email = (accountEmail != null && accountEmail.trim().isNotEmpty)
        ? accountEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final str = await _safeRead(key: _assignedLabelsKey(email));
    if (str == null || str.isEmpty) return {};
    try {
      final decoded = jsonDecode(str) as Map<String, dynamic>;
      return decoded.map(
        (k, v) => MapEntry(
          k,
          (v as List).map((e) => e.toString()).toList(),
        ),
      );
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveAssignedEmailLabel(
    String emailId,
    String labelName, [
    String? accountEmail,
  ]) async {
    if (emailId.isEmpty || labelName.isEmpty) return;
    final email = (accountEmail != null && accountEmail.trim().isNotEmpty)
        ? accountEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final current = await getAssignedEmailLabels(email);
    final list = current[emailId] ?? [];
    if (!list.any((l) => l.trim().toLowerCase() == labelName.trim().toLowerCase())) {
      list.add(labelName);
      current[emailId] = list;
      await _safeWrite(
        key: _assignedLabelsKey(email),
        value: jsonEncode(current),
      );
    }
  }

  static Future<void> removeAssignedEmailLabel(
    String emailId,
    String labelName, [
    String? accountEmail,
  ]) async {
    if (emailId.isEmpty || labelName.isEmpty) return;
    final email = (accountEmail != null && accountEmail.trim().isNotEmpty)
        ? accountEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final current = await getAssignedEmailLabels(email);
    final list = current[emailId] ?? [];
    list.removeWhere((l) => l.trim().toLowerCase() == labelName.trim().toLowerCase());
    if (list.isEmpty) {
      current.remove(emailId);
    } else {
      current[emailId] = list;
    }
    await _safeWrite(
      key: _assignedLabelsKey(email),
      value: jsonEncode(current),
    );
  }

  static Future<void> removeLabelFromAllEmails(
    String labelName, [
    String? accountEmail,
  ]) async {
    if (labelName.isEmpty) return;
    final target = labelName.trim().toLowerCase();
    final email = (accountEmail != null && accountEmail.trim().isNotEmpty)
        ? accountEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final current = await getAssignedEmailLabels(email);
    bool changed = false;

    final updated = <String, List<String>>{};
    for (final entry in current.entries) {
      final list = entry.value;
      if (list.any((l) => l.trim().toLowerCase() == target)) {
        changed = true;
        final newList = list.where((l) => l.trim().toLowerCase() != target).toList();
        if (newList.isNotEmpty) {
          updated[entry.key] = newList;
        }
      } else {
        updated[entry.key] = list;
      }
    }

    if (changed) {
      await _safeWrite(
        key: _assignedLabelsKey(email),
        value: jsonEncode(updated),
      );
    }
  }

  // ── Colab Groups Persistence ─────────────────────────────────────────────

  static Future<void> saveLocalColabGroupsRaw(String jsonStr) async {
    await _safeWrite(key: 'bnx_local_colab_groups', value: jsonStr);
  }

  static Future<String?> loadLocalColabGroupsRaw() async {
    return await _safeRead(key: 'bnx_local_colab_groups');
  }

  static List<String> _colabArchiveKeys(String? userEmail) {
    final email = userEmail?.trim().toLowerCase() ?? '';
    final handle = email.contains('@') ? email.split('@').first : email;
    return [
      if (email.isNotEmpty) 'bnx_colab_archived_group_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_colab_archived_group_ids_$handle',
      'bnx_colab_archived_group_ids',
      if (email.isNotEmpty) 'bnx_archived_colab_group_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_archived_colab_group_ids_$handle',
      'bnx_archived_colab_group_ids',
    ];
  }

  static List<String> _colabUnarchiveKeys(String? userEmail) {
    final email = userEmail?.trim().toLowerCase() ?? '';
    final handle = email.contains('@') ? email.split('@').first : email;
    return [
      if (email.isNotEmpty) 'bnx_colab_unarchived_group_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_colab_unarchived_group_ids_$handle',
      'bnx_colab_unarchived_group_ids',
      if (email.isNotEmpty) 'bnx_unarchived_colab_group_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_unarchived_colab_group_ids_$handle',
      'bnx_unarchived_colab_group_ids',
    ];
  }

  static List<String> _colabStarKeys(String? userEmail) {
    final email = userEmail?.trim().toLowerCase() ?? '';
    final handle = email.contains('@') ? email.split('@').first : email;
    return [
      if (email.isNotEmpty) 'bnx_colab_starred_group_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_colab_starred_group_ids_$handle',
      'bnx_colab_starred_group_ids',
      if (email.isNotEmpty) 'bnx_starred_colab_group_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_starred_colab_group_ids_$handle',
      'bnx_starred_colab_group_ids',
    ];
  }

  static List<String> _colabUnstarKeys(String? userEmail) {
    final email = userEmail?.trim().toLowerCase() ?? '';
    final handle = email.contains('@') ? email.split('@').first : email;
    return [
      if (email.isNotEmpty) 'bnx_colab_unstarred_group_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_colab_unstarred_group_ids_$handle',
      'bnx_colab_unstarred_group_ids',
      if (email.isNotEmpty) 'bnx_unstarred_colab_group_ids_$email',
      if (handle.isNotEmpty && handle != email) 'bnx_unstarred_colab_group_ids_$handle',
      'bnx_unstarred_colab_group_ids',
    ];
  }

  static Future<Set<String>> getArchivedColabGroupIds([String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final result = <String>{};
    for (final key in _colabArchiveKeys(email)) {
      final raw = await _safeRead(key: key);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw.trim());
          if (decoded is List) {
            result.addAll(decoded.map((e) => e.toString()));
          }
        } catch (_) {}
      }
    }
    return result;
  }

  static Future<void> saveArchivedColabGroupIds(Set<String> ids, [String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final jsonVal = jsonEncode(ids.toList());
    for (final key in _colabArchiveKeys(email)) {
      await _safeWrite(key: key, value: jsonVal);
    }
  }

  static Future<Set<String>> getUnarchivedColabGroupIds([String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final result = <String>{};
    for (final key in _colabUnarchiveKeys(email)) {
      final raw = await _safeRead(key: key);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw.trim());
          if (decoded is List) {
            result.addAll(decoded.map((e) => e.toString()));
          }
        } catch (_) {}
      }
    }
    return result;
  }

  static Future<void> saveUnarchivedColabGroupIds(Set<String> ids, [String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final jsonVal = jsonEncode(ids.toList());
    for (final key in _colabUnarchiveKeys(email)) {
      await _safeWrite(key: key, value: jsonVal);
    }
  }

  static Future<Set<String>> getStarredColabGroupIds([String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final result = <String>{};
    for (final key in _colabStarKeys(email)) {
      final raw = await _safeRead(key: key);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw.trim());
          if (decoded is List) {
            result.addAll(decoded.map((e) => e.toString()));
          }
        } catch (_) {}
      }
    }
    return result;
  }

  static Future<void> saveStarredColabGroupIds(Set<String> ids, [String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final jsonVal = jsonEncode(ids.toList());
    for (final key in _colabStarKeys(email)) {
      await _safeWrite(key: key, value: jsonVal);
    }
  }

  static Future<Set<String>> getUnstarredColabGroupIds([String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final result = <String>{};
    for (final key in _colabUnstarKeys(email)) {
      final raw = await _safeRead(key: key);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw.trim());
          if (decoded is List) {
            result.addAll(decoded.map((e) => e.toString()));
          }
        } catch (_) {}
      }
    }
    return result;
  }

  static Future<void> saveUnstarredColabGroupIds(Set<String> ids, [String? userEmail]) async {
    final email = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : (await getUserEmail() ?? '').trim().toLowerCase();
    final jsonVal = jsonEncode(ids.toList());
    for (final key in _colabUnstarKeys(email)) {
      await _safeWrite(key: key, value: jsonVal);
    }
  }

  // ── Business Onboarding Persistence ──────────────────────────────────────

  static String _kBusinessOnboarded(String email) =>
      'bnx_biz_onboarded_${email.trim().toLowerCase()}';

  /// Returns true if the business onboarding form has been completed for this specific business account.
  static Future<bool> isBusinessOnboardingCompleted(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return false;

    // 1. Direct explicit key
    final val = await _safeRead(key: _kBusinessOnboarded(cleanEmail));
    if (val == 'true') return true;

    // 2. Check username/full email variants
    final String altEmail;
    if (cleanEmail.contains('@')) {
      altEmail = cleanEmail.split('@').first;
    } else {
      altEmail = '$cleanEmail@bnxmail.com';
    }
    final valAlt = await _safeRead(key: _kBusinessOnboarded(altEmail));
    if (valAlt == 'true') return true;

    // 3. Check persistent cached user settings for this account across all identifiers
    for (final target in [cleanEmail, altEmail]) {
      final settings = await getUserSettings(target);
      if (settings != null) {
        if (settings['businessOnboarded'] == true ||
            settings['businessOnboardingCompleted'] == true ||
            settings['business_onboarded'] == true) {
          await _safeWrite(key: _kBusinessOnboarded(cleanEmail), value: 'true');
          await _safeWrite(key: _kBusinessOnboarded(altEmail), value: 'true');
          return true;
        }
        // If business details (businessType, industry, companySize, etc.) already exist
        final bType = settings['businessType']?.toString();
        final ind = settings['industry']?.toString();
        final cSize = settings['companySize']?.toString();
        final bAddr = settings['businessAddress']?.toString() ??
            settings['workAddress']?.toString();
        if ((bType != null && bType.isNotEmpty) ||
            (ind != null && ind.isNotEmpty) ||
            (cSize != null && cSize.isNotEmpty) ||
            (bAddr != null && bAddr.isNotEmpty)) {
          await _safeWrite(key: _kBusinessOnboarded(cleanEmail), value: 'true');
          await _safeWrite(key: _kBusinessOnboarded(altEmail), value: 'true');
          return true;
        }
      }
    }

    return false;
  }

  /// Marks the business onboarding form as completed for this specific business account.
  static Future<void> setBusinessOnboardingCompleted(
    String email, {
    bool completed = true,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return;
    final val = completed ? 'true' : 'false';

    await _safeWrite(
      key: _kBusinessOnboarded(cleanEmail),
      value: val,
    );
    final String altEmail;
    if (cleanEmail.contains('@')) {
      altEmail = cleanEmail.split('@').first;
    } else {
      altEmail = '$cleanEmail@bnxmail.com';
    }
    await _safeWrite(
      key: _kBusinessOnboarded(altEmail),
      value: val,
    );
    // Also record into user settings for persistent redundancy
    for (final target in [cleanEmail, altEmail]) {
      final currentSettings = await getUserSettings(target) ?? {};
      await saveUserSettings(target, {
        ...currentSettings,
        'businessOnboarded': completed,
        'businessOnboardingCompleted': completed,
      });
    }
  }

  // ── Delete ───────────────────────────────────────────────────────────────

  /// Clears active session tokens AND wipes the saved accounts registry completely
  static Future<void> clearAll() async {
    try {
      await _safeDeleteAll();
      print('[TOKEN SERVICE] All tokens and account registries wiped completely.');
    } catch (e) {
      print('[TOKEN SERVICE] Warning during clearAll: $e');
    }
  }
}

