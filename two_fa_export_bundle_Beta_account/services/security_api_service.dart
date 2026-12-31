import '../network/two_fa_api_client.dart';

class SecurityApiService {
  final String baseUrl;

  SecurityApiService({this.baseUrl = 'https://api.bnxmail.com/api'});

  String get _usersMeUrl => '$baseUrl/users/me';
  String get _twoFaSetupUrl => '$baseUrl/users/2fa/setup';
  String get _twoFaVerifyUrl => '$baseUrl/users/2fa/verify';
  String get _twoFaDisableUrl => '$baseUrl/users/2fa/disable';
  String get _twoFaAccountsUrl => '$baseUrl/users/2fa/accounts';

  /// Fetch current user profile (includes `twoFactorEnabled`).
  /// Endpoint: GET https://api.bnxmail.com/api/users/me
  Future<TwoFaApiResponse> fetchCurrentUser(String accessToken) async {
    return await TwoFaApiClient.get(_usersMeUrl, token: accessToken);
  }

  /// Setup 2FA: returns `secret` and `qrCode` (data URI / base64).
  /// Endpoint: POST https://api.bnxmail.com/api/users/2fa/setup
  Future<TwoFaApiResponse> setup2Fa(String accessToken) async {
    return await TwoFaApiClient.post(_twoFaSetupUrl, token: accessToken);
  }

  /// Verify and activate 2FA with 6-digit TOTP code.
  /// Endpoint: POST https://api.bnxmail.com/api/users/2fa/verify
  Future<TwoFaApiResponse> verify2Fa({
    required String accessToken,
    required String code,
  }) async {
    return await TwoFaApiClient.post(
      _twoFaVerifyUrl,
      token: accessToken,
      body: {'code': code},
    );
  }

  /// Disable 2FA using either account password or 6-digit TOTP / recovery code.
  /// Endpoint: POST https://api.bnxmail.com/api/users/2fa/disable
  Future<TwoFaApiResponse> disable2Fa({
    required String accessToken,
    String? password,
    String? code,
  }) async {
    final body = <String, dynamic>{};
    if (code != null && code.trim().isNotEmpty) {
      body['code'] = code.trim();
    } else if (password != null && password.trim().isNotEmpty) {
      body['password'] = password.trim();
    }
    return await TwoFaApiClient.post(
      _twoFaDisableUrl,
      token: accessToken,
      body: body.isNotEmpty ? body : null,
    );
  }

  /// Fetch Cloud Authenticator 2FA accounts.
  /// Endpoint: GET https://api.bnxmail.com/api/users/2fa/accounts
  Future<TwoFaApiResponse> fetch2FaAccounts(String accessToken) async {
    return await TwoFaApiClient.get(_twoFaAccountsUrl, token: accessToken);
  }

  /// Add a Cloud Authenticator 2FA account.
  /// Endpoint: POST https://api.bnxmail.com/api/users/2fa/accounts
  Future<TwoFaApiResponse> add2FaAccount({
    required String accessToken,
    required String name,
    required String secret,
  }) async {
    return await TwoFaApiClient.post(
      _twoFaAccountsUrl,
      token: accessToken,
      body: {'name': name, 'secret': secret},
    );
  }

  /// Delete a Cloud Authenticator 2FA account.
  /// Endpoint: DELETE https://api.bnxmail.com/api/users/2fa/accounts/{accountId}
  Future<TwoFaApiResponse> delete2FaAccount({
    required String accessToken,
    required String accountId,
  }) async {
    return await TwoFaApiClient.delete(
      '$_twoFaAccountsUrl/$accountId',
      token: accessToken,
    );
  }

  /// Extracts a 2FA-enabled boolean from `/users/me` whether fields live on
  /// `data` directly or inside `data['user']`.
  static bool? parseTwoFactorEnabled(dynamic data) {
    if (data is! Map) return null;
    final candidates = <Map>[
      data,
      if (data['user'] is Map) data['user'] as Map,
    ];
    for (final map in candidates) {
      final raw =
          map['twoFactorEnabled'] ?? map['is2FaEnabled'] ?? map['is2faEnabled'];
      if (raw is bool) return raw;
    }
    return null;
  }
}
