import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'cliks_auth_service.dart';

/// Immutable, namespace-safe key identifying a signed-in account in the vault.
///
/// Format: `<environment>:<email>` (and optionally `userId` stored in metadata)
/// so staging and production sessions never collide.
class AccountKey {
  final String environment;
  final String email;

  const AccountKey({
    required this.environment,
    required this.email,
  });

  factory AccountKey.fromEmail(
    String email, {
    String environment = 'prod',
  }) {
    return AccountKey(
      environment: environment.trim().toLowerCase().isEmpty
          ? 'prod'
          : environment.trim().toLowerCase(),
      email: email.trim().toLowerCase(),
    );
  }

  factory AccountKey.parse(String raw) {
    final trimmed = raw.trim().toLowerCase();
    final idx = trimmed.indexOf(':');
    if (idx > 0) {
      return AccountKey(
        environment: trimmed.substring(0, idx),
        email: trimmed.substring(idx + 1),
      );
    }
    return AccountKey(environment: 'prod', email: trimmed);
  }

  String get storageKey => '$environment:$email';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AccountKey &&
          runtimeType == other.runtimeType &&
          environment == other.environment &&
          email == other.email;

  @override
  int get hashCode => Object.hash(environment, email);

  @override
  String toString() => storageKey;
}

/// Per-account authentication health status.
enum AccountSessionStatus {
  authenticated,
  degradedOffline,
  reauthRequired,
}

/// Non-secret summary metadata for an account stored inside its vault entry.
class AccountSummary {
  final String userId;
  final String email;
  final String name;
  final String? avatarUrl;
  final String role;
  final String? tenantId;

  const AccountSummary({
    this.userId = '',
    required this.email,
    required this.name,
    this.avatarUrl,
    this.role = 'USER',
    this.tenantId,
  });

  factory AccountSummary.fromJson(Map<String, dynamic> json) {
    return AccountSummary(
      userId: (json['userId'] ?? json['user_id'] ?? json['id'] ?? '').toString(),
      email: (json['email'] ?? '').toString().trim().toLowerCase(),
      name: (json['name'] ?? '').toString().trim(),
      avatarUrl: json['avatarUrl']?.toString(),
      role: (json['role'] ?? 'USER').toString().trim(),
      tenantId: json['tenantId']?.toString() ?? json['tenant_id']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'email': email,
        'name': name,
        if (avatarUrl != null) 'avatarUrl': avatarUrl,
        'role': role,
        if (tenantId != null) 'tenantId': tenantId,
      };
}

/// Complete per-account credential record stored strictly in OS secure storage.
class VaultAccountRecord {
  final AccountKey key;
  final String? accessToken;
  final DateTime? accessExpiresAt;
  final String? refreshToken;
  final String? bnxAccessToken;
  final String? bnxRefreshToken;
  final String deviceId;
  final AccountSummary summary;
  final AccountSessionStatus status;
  final String? reauthReason;
  final CliksUser? cliksUser;

  const VaultAccountRecord({
    required this.key,
    this.accessToken,
    this.accessExpiresAt,
    this.refreshToken,
    this.bnxAccessToken,
    this.bnxRefreshToken,
    required this.deviceId,
    required this.summary,
    this.status = AccountSessionStatus.authenticated,
    this.reauthReason,
    this.cliksUser,
  });

  bool get hasRefreshableSession =>
      (refreshToken != null && refreshToken!.trim().isNotEmpty) ||
      (bnxRefreshToken != null && bnxRefreshToken!.trim().isNotEmpty) ||
      (accessToken != null && accessToken!.trim().isNotEmpty) ||
      (bnxAccessToken != null && bnxAccessToken!.trim().isNotEmpty);

  VaultAccountRecord copyWith({
    String? accessToken,
    DateTime? accessExpiresAt,
    String? refreshToken,
    String? bnxAccessToken,
    String? bnxRefreshToken,
    String? deviceId,
    AccountSummary? summary,
    AccountSessionStatus? status,
    String? reauthReason,
    bool clearReauthReason = false,
    CliksUser? cliksUser,
  }) {
    return VaultAccountRecord(
      key: key,
      accessToken: accessToken ?? this.accessToken,
      accessExpiresAt: accessExpiresAt ?? this.accessExpiresAt,
      refreshToken: refreshToken ?? this.refreshToken,
      bnxAccessToken: bnxAccessToken ?? this.bnxAccessToken,
      bnxRefreshToken: bnxRefreshToken ?? this.bnxRefreshToken,
      deviceId: deviceId ?? this.deviceId,
      summary: summary ?? this.summary,
      status: status ?? this.status,
      reauthReason: clearReauthReason ? null : (reauthReason ?? this.reauthReason),
      cliksUser: cliksUser ?? this.cliksUser,
    );
  }

  factory VaultAccountRecord.fromJson(Map<String, dynamic> json) {
    final key = AccountKey.parse(
      (json['accountKey'] ?? json['email'] ?? '').toString(),
    );
    final rawExp = json['accessExpiresAt']?.toString();
    final parsedExp = rawExp != null ? DateTime.tryParse(rawExp)?.toUtc() : null;
    final rawStatus = json['status']?.toString() ?? 'authenticated';
    final status = AccountSessionStatus.values.firstWhere(
      (s) => s.name == rawStatus,
      orElse: () => AccountSessionStatus.authenticated,
    );
    final rawUser = json['cliksUser'];
    final cliksUser = rawUser is Map
        ? CliksUser.fromJson(Map<String, dynamic>.from(rawUser))
        : null;

    return VaultAccountRecord(
      key: key,
      accessToken: json['accessToken']?.toString(),
      accessExpiresAt: parsedExp,
      refreshToken: json['refreshToken']?.toString(),
      bnxAccessToken: json['bnxAccessToken']?.toString(),
      bnxRefreshToken: json['bnxRefreshToken']?.toString(),
      deviceId: (json['deviceId'] ?? '').toString(),
      summary: json['summary'] is Map
          ? AccountSummary.fromJson(
              Map<String, dynamic>.from(json['summary'] as Map),
            )
          : AccountSummary(email: key.email, name: key.email.split('@').first),
      status: status,
      reauthReason: json['reauthReason']?.toString(),
      cliksUser: cliksUser,
    );
  }

  Map<String, dynamic> toJson() => {
        'accountKey': key.storageKey,
        if (accessToken != null) 'accessToken': accessToken,
        if (accessExpiresAt != null)
          'accessExpiresAt': accessExpiresAt!.toUtc().toIso8601String(),
        if (refreshToken != null) 'refreshToken': refreshToken,
        if (bnxAccessToken != null) 'bnxAccessToken': bnxAccessToken,
        if (bnxRefreshToken != null) 'bnxRefreshToken': bnxRefreshToken,
        'deviceId': deviceId,
        'summary': summary.toJson(),
        'status': status.name,
        if (reauthReason != null) 'reauthReason': reauthReason,
        if (cliksUser != null) 'cliksUser': cliksUser!.toJson(),
      };
}

/// Secure, account-keyed multi-account vault.
///
/// Stores all per-account tokens, `device_id`, `active_account_key`, and
/// `saved_account_keys` inside OS-backed [FlutterSecureStorage] (with an
/// in-memory mirror for fast reads and testability). Never writes secrets to
/// plain-text files or SharedPreferences.
class MultiAccountVault {
  static const String _kActiveAccountKey = 'vault_active_account_key';
  static const String _kSavedAccountKeys = 'vault_saved_account_keys';
  static const String _kDeviceId = 'vault_device_id';
  static const String _kPendingRevocations = 'vault_pending_revocations';

  static String _recordKey(AccountKey key) => 'vault_account_${key.storageKey}';

  static const AndroidOptions _androidOptions = AndroidOptions(
    encryptedSharedPreferences: true,
  );
  static const IOSOptions _iosOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock,
  );
  static const MacOsOptions _macOsOptions = MacOsOptions(
    useDataProtectionKeyChain: false,
    accessibility: KeychainAccessibility.first_unlock,
  );

  static FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: _androidOptions,
    iOptions: _iosOptions,
    mOptions: _macOsOptions,
  );

  static final Map<String, String> _memory = {};
  static bool _channelAvailable = true;

  @visibleForTesting
  static void setSecureStorageForTest(FlutterSecureStorage storage) {
    _storage = storage;
    _channelAvailable = true;
    _memory.clear();
  }

  @visibleForTesting
  static void simulateRestartForTest() {
    _memory.clear();
  }

  @visibleForTesting
  static Future<void> resetForTest() async {
    _memory.clear();
    _channelAvailable = true;
    try {
      await _storage.deleteAll();
    } catch (_) {}
  }

  static Future<void> _write(String key, String value) async {
    _memory[key] = value;
    if (!_channelAvailable) return;
    try {
      await _storage.write(key: key, value: value);
    } on MissingPluginException {
      _channelAvailable = false;
    } on PlatformException {
      // Keep memory mirror on transient keychain lock
    } catch (_) {}
  }

  static Future<String?> _read(String key) async {
    final mem = _memory[key];
    if (mem != null && mem.isNotEmpty) return mem;
    if (!_channelAvailable) return null;
    try {
      final val = await _storage.read(key: key);
      if (val != null && val.isNotEmpty) {
        _memory[key] = val;
        return val;
      }
    } on MissingPluginException {
      _channelAvailable = false;
    } on PlatformException {
      // Keep memory mirror on transient keychain lock
    } catch (_) {}
    return null;
  }

  static Future<void> _delete(String key) async {
    _memory.remove(key);
    if (!_channelAvailable) return;
    try {
      await _storage.delete(key: key);
    } on MissingPluginException {
      _channelAvailable = false;
    } on PlatformException {
      // Ignore
    } catch (_) {}
  }

  /// Returns a stable per-install `device_id`, generating one if missing.
  static Future<String> getOrCreateDeviceId() async {
    final existing = await _read(_kDeviceId);
    if (existing != null && existing.trim().isNotEmpty) {
      return existing.trim();
    }
    final rand = Random.secure();
    final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final generated =
        '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    await _write(_kDeviceId, generated);
    return generated;
  }

  static Future<AccountKey?> getActiveAccountKey() async {
    final raw = await _read(_kActiveAccountKey);
    if (raw == null || raw.trim().isEmpty) return null;
    return AccountKey.parse(raw);
  }

  static Future<void> setActiveAccountKey(AccountKey? key) async {
    if (key == null || key.email.isEmpty) {
      await _delete(_kActiveAccountKey);
    } else {
      await _write(_kActiveAccountKey, key.storageKey);
    }
  }

  static Future<List<AccountKey>> getSavedAccountKeys() async {
    final raw = await _read(_kSavedAccountKeys);
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => AccountKey.parse(e.toString()))
            .where((k) => k.email.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  static Future<void> _setSavedAccountKeys(List<AccountKey> keys) async {
    final unique = <String>[];
    for (final k in keys) {
      if (k.email.isNotEmpty && !unique.contains(k.storageKey)) {
        unique.add(k.storageKey);
      }
    }
    await _write(_kSavedAccountKeys, jsonEncode(unique));
  }

  static Future<VaultAccountRecord?> getAccount(AccountKey key) async {
    final raw = await _read(_recordKey(key));
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return VaultAccountRecord.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  static Future<List<VaultAccountRecord>> getAllAccounts() async {
    final keys = await getSavedAccountKeys();
    final result = <VaultAccountRecord>[];
    for (final key in keys) {
      final rec = await getAccount(key);
      if (rec != null) {
        result.add(rec);
      }
    }
    return result;
  }

  static Future<void> saveAccount(
    VaultAccountRecord record, {
    bool setAsActive = true,
  }) async {
    await _write(_recordKey(record.key), jsonEncode(record.toJson()));
    final existing = await getSavedAccountKeys();
    if (!existing.contains(record.key)) {
      await _setSavedAccountKeys([...existing, record.key]);
    }
    if (setAsActive) {
      await setActiveAccountKey(record.key);
    }
  }

  static Future<void> updateStatus(
    AccountKey key,
    AccountSessionStatus status, {
    String? reauthReason,
  }) async {
    final existing = await getAccount(key);
    if (existing == null) return;
    final updated = existing.copyWith(
      status: status,
      reauthReason: reauthReason,
      clearReauthReason: status != AccountSessionStatus.reauthRequired,
    );
    await saveAccount(updated, setAsActive: false);
  }

  static Future<void> removeAccount(AccountKey key) async {
    await _delete(_recordKey(key));
    final existing = await getSavedAccountKeys();
    final remaining = existing.where((k) => k != key).toList();
    await _setSavedAccountKeys(remaining);

    final active = await getActiveAccountKey();
    if (active == key) {
      await setActiveAccountKey(remaining.isNotEmpty ? remaining.first : null);
    }
  }

  static Future<void> clearAll() async {
    final keys = await getSavedAccountKeys();
    for (final key in keys) {
      await _delete(_recordKey(key));
    }
    await _delete(_kSavedAccountKeys);
    await _delete(_kActiveAccountKey);
  }

  /// Queues a refresh token for best-effort remote revocation when offline.
  static Future<void> enqueuePendingRevocation({
    required String refreshToken,
    required String deviceId,
    String? endpoint,
  }) async {
    if (refreshToken.trim().isEmpty) return;
    final list = await getPendingRevocations();
    list.add({
      'refreshToken': refreshToken.trim(),
      'deviceId': deviceId,
      'endpoint': ?endpoint,
      'queuedAt': DateTime.now().toUtc().toIso8601String(),
    });
    await _write(_kPendingRevocations, jsonEncode(list));
  }

  static Future<List<Map<String, dynamic>>> getPendingRevocations() async {
    final raw = await _read(_kPendingRevocations);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  static Future<void> clearPendingRevocations() async {
    await _delete(_kPendingRevocations);
  }

  /// Extracts UTC expiration time from a JWT `exp` claim, or falls back to
  /// `expiresInSeconds` if provided.
  static DateTime? computeAccessExpiry({
    String? jwt,
    int? expiresInSeconds,
  }) {
    if (jwt != null && jwt.isNotEmpty) {
      final parts = jwt.split('.');
      if (parts.length == 3) {
        try {
          final normalized = base64Url.normalize(parts[1]);
          final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
          if (payload is Map && payload['exp'] is num) {
            return DateTime.fromMillisecondsSinceEpoch(
              (payload['exp'] as num).toInt() * 1000,
              isUtc: true,
            );
          }
        } catch (_) {}
      }
    }
    if (expiresInSeconds != null && expiresInSeconds > 0) {
      return DateTime.now().toUtc().add(Duration(seconds: expiresInSeconds));
    }
    return null;
  }
}
