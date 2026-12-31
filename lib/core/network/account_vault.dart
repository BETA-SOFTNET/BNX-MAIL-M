import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api_exception.dart';

class AccountRecord {
  AccountRecord(Map<String, dynamic> values)
    : fields = Map.unmodifiable({
        ...values,
        'email': normalize(values['email']?.toString() ?? ''),
      });

  final Map<String, dynamic> fields;

  static String normalize(String email) => email.trim().toLowerCase();
  String get email => fields['email'] as String;
  String get userId => fields['userId']?.toString() ?? email;
  String? get accountType => fields['accountType']?.toString();
  String? get role => fields['role']?.toString();
  bool get isPrimary => fields['isPrimary'] == true;
  String get accessToken => fields['accessToken']?.toString() ?? '';
  DateTime? get accessTokenExpiry {
    final parts = accessToken.split('.');
    if (parts.length == 3) {
      try {
        final claims = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
        );
        final exp = claims is Map ? claims['exp'] : null;
        // JWT NumericDate is in seconds. This is a renewal hint only.
        if (exp is num && exp.isFinite && exp.abs() <= 8640000000000) {
          return DateTime.fromMillisecondsSinceEpoch((exp * 1000).round());
        }
      } on FormatException {
        // Opaque or malformed token. Fall back to persisted metadata.
      } on ArgumentError {
        // Out-of-range expiration.
      }
    }
    final millis = fields['accessTokenExpiresAt'];
    return millis is int ? DateTime.fromMillisecondsSinceEpoch(millis) : null;
  }

  // The BNX LoginResponseData contract defines this duration in milliseconds.
  static int? accessTokenExpiresAt(Map<String, dynamic> data, DateTime now) {
    final millis = data['accessTokenExpiresIn'];
    return millis is int && millis > 0
        ? now.millisecondsSinceEpoch + millis
        : null;
  }

  String get refreshToken => fields['refreshToken']?.toString() ?? '';
}

/// Stores the account registry, token pairs and last selection in one secure
/// record. The write queue makes read-modify-write operations serializable.
class AccountVault {
  AccountVault({required this.storage, this.readLegacy, this.deleteLegacy});

  final FlutterSecureStorage storage;
  final Future<String?> Function(String)? readLegacy;
  final Future<void> Function(String)? deleteLegacy;
  static const storageKey = 'bnx_account_vault_v2';
  static const legacyKeys = [
    'bnx_saved_accounts_registry',
    'bnx_access_token',
    'bnx_refresh_token',
    'bnx_user_email',
    'bnx_user_name',
  ];

  Future<void> _queue = Future.value();
  Map<String, AccountRecord>? _accounts;
  String? _lastActive;
  final Map<String, int> _credentialVersions = {};

  int credentialVersion(String email) =>
      _credentialVersions[AccountRecord.normalize(email)] ?? 0;

  Future<T> _run<T>(Future<T> Function() action) {
    final operation = _queue.then((_) async {
      await _initialize();
      return action();
    });
    _queue = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }

  Future<void> _initialize() async {
    if (_accounts != null) return;
    final raw = await storage.read(key: storageKey);
    if (raw != null) {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      _accounts = _readRecords(data['accounts']);
      _lastActive = data['lastActive'] as String?;
      if (deleteLegacy != null) {
        for (final key in legacyKeys) {
          await deleteLegacy!(key);
        }
      }
      return;
    }
    final read = readLegacy;
    if (read == null) {
      _accounts = {};
      return;
    }
    final legacy = await Future.wait(legacyKeys.map(read));
    final records = _readRecords(
      legacy[0] == null ? null : jsonDecode(legacy[0]!),
    );
    final selected = AccountRecord.normalize(legacy[3] ?? '');
    if (selected.isNotEmpty && (legacy[1]?.isNotEmpty ?? false)) {
      final current = records[selected];
      records[selected] = AccountRecord({
        ...?current?.fields,
        'email': selected,
        'name': legacy[4] ?? current?.fields['name'],
        'accessToken': legacy[1],
        'refreshToken': legacy[2] ?? current?.refreshToken,
      });
    }
    await _persist(records, records.containsKey(selected) ? selected : null);
    for (final key in legacyKeys) {
      await deleteLegacy?.call(key);
    }
  }

  Map<String, AccountRecord> _readRecords(Object? value) {
    final records = <String, AccountRecord>{};
    if (value is List) {
      for (final entry in value.whereType<Map>()) {
        final account = AccountRecord(Map<String, dynamic>.from(entry));
        if (account.email.isEmpty || account.accessToken.isEmpty) continue;
        records[account.email] = AccountRecord({
          ...?records[account.email]?.fields,
          ...account.fields,
        });
      }
    }
    return records;
  }

  Future<void> _persist(
    Map<String, AccountRecord> accounts,
    String? last,
  ) async {
    await storage.write(
      key: storageKey,
      value: jsonEncode({
        'accounts': accounts.values
            .map(
              (account) => {
                'userId': account.userId,
                'accountType': account.accountType,
                'role': account.role,
                'isPrimary': account.isPrimary,
                'refreshToken': account.refreshToken,
                ...account.fields,
              },
            )
            .toList(),
        'lastActive': last,
      }),
    );
    _accounts = accounts;
    _lastActive = last;
  }

  Future<AccountRecord?> getAccount(String email) async {
    final key = AccountRecord.normalize(email);
    final accounts = _accounts;
    if (accounts != null) return accounts[key];
    return _run(() async => _accounts![key]);
  }

  Future<List<AccountRecord>> getAllAccounts() async {
    final accounts = _accounts;
    if (accounts != null) return List.unmodifiable(accounts.values);
    return _run(() async => List.unmodifiable(_accounts!.values));
  }

  Future<bool> containsAccount(String email) async =>
      await getAccount(email) != null;

  bool Function(String) credentialWriteGuard() {
    final versions = Map.of(_credentialVersions);
    return (email) => credentialVersion(email) == (versions[email] ?? 0);
  }

  Future<AccountRecord> saveAccount(
    AccountRecord account, {
    bool Function(String)? isCurrent,
  }) => _run(() async {
    if (isCurrent?.call(account.email) == false) {
      throw const ApiException(
        statusCode: 499,
        message: 'Sign-in superseded',
        isStale: true,
        suppressToast: true,
      );
    }
    if (account.email.isEmpty || account.accessToken.isEmpty) {
      throw ArgumentError('An account requires an email and access token');
    }
    final existing = _accounts![account.email];
    final saved = AccountRecord({...?existing?.fields, ...account.fields});
    await _persist({..._accounts!, saved.email: saved}, _lastActive);
    _credentialVersions.update(
      saved.email,
      (version) => version + 1,
      ifAbsent: () => 1,
    );
    return saved;
  });

  Future<void> updateFields(String email, Map<String, dynamic> fields) =>
      _run(() async {
        final key = AccountRecord.normalize(email);
        final existing = _accounts![key];
        if (existing == null) return;
        await _persist({
          ..._accounts!,
          key: AccountRecord({...existing.fields, ...fields}),
        }, _lastActive);
      });

  Future<bool> updateAccountTokens({
    required String email,
    required int expectedVersion,
    required String expectedRefreshToken,
    required String accessToken,
    required String refreshToken,
    int? accessTokenExpiresAt,
  }) => _run(() async {
    final key = AccountRecord.normalize(email);
    final current = _accounts![key];
    if (current == null ||
        credentialVersion(key) != expectedVersion ||
        current.refreshToken != expectedRefreshToken) {
      return false;
    }
    await _persist({
      ..._accounts!,
      key: AccountRecord({
        ...current.fields,
        'accessToken': accessToken,
        'accessTokenExpiresAt': accessTokenExpiresAt,
        'refreshToken': refreshToken,
      }),
    }, _lastActive);
    return true;
  });

  Future<void> removeAccount(String email) => _run(() async {
    final key = AccountRecord.normalize(email);
    final updated = {..._accounts!}..remove(key);
    await _persist(updated, _lastActive == key ? null : _lastActive);
    _credentialVersions.update(
      key,
      (version) => version + 1,
      ifAbsent: () => 1,
    );
  });

  Future<void> removeAllAccounts() => _run(() async {
    final emails = _accounts!.keys.toList();
    await _persist({}, null);
    for (final email in emails) {
      _credentialVersions.update(
        email,
        (version) => version + 1,
        ifAbsent: () => 1,
      );
    }
  });

  Future<String?> getLastActiveEmail() => _run(() async => _lastActive);

  Future<void> setLastActiveEmail(
    String? email, {
    bool Function()? isCurrent,
  }) => _run(() async {
    if (isCurrent?.call() == false) return;
    final key = email == null ? null : AccountRecord.normalize(email);
    if (key != null && !_accounts!.containsKey(key)) return;
    if (_lastActive == key) return;
    await _persist(_accounts!, key);
  });
}
