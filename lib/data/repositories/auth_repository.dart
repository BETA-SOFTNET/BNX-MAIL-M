import '../../core/network/api_client.dart';
import '../../core/network/account_vault.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/token_service.dart';
import '../../core/notifications/notification_service.dart';
import '../../models/user_model.dart';
import 'user_repository.dart';

/// Result returned by [AuthRepository.loginWithResult].
class LoginResult {
  final UserModel? user;
  final String? tempToken;
  final String? email;
  final String? message;

  const LoginResult._({
    this.user,
    this.tempToken,
    this.email,
    this.message,
  });

  factory LoginResult.authenticated(UserModel user, {String? message}) =>
      LoginResult._(user: user, email: user.email, message: message);

  factory LoginResult.twoFactorRequired({
    required String tempToken,
    required String email,
    String? message,
  }) => LoginResult._(tempToken: tempToken, email: email, message: message);

  bool get requires2FA => tempToken != null && tempToken!.isNotEmpty;
}

/// Handles all authentication API calls.
/// Saves/clears tokens after successful login/logout.
class AuthRepository {
  // ── Login ────────────────────────────────────────────────────────────────

  /// Authenticates the user and persists tokens.
  /// Returns the [UserModel] on success.
  /// Throws [ApiException] on failure (including if 2FA is required).
  static Future<UserModel> login(String email, String password) async {
    final result = await loginWithResult(email, password);
    if (result.requires2FA) {
      throw ApiException(
        statusCode: 401,
        message: result.message ?? 'Two-factor authentication required',
      );
    }
    final user = result.user;
    if (user == null) {
      throw const ApiException(statusCode: 401, message: 'Invalid credentials');
    }
    return user;
  }

  /// Authenticates the user via `POST /api/auth/login`.
  /// - If the account does NOT have 2FA enabled, persists tokens and returns
  ///   [LoginResult.authenticated].
  /// - If the account DOES have 2FA enabled (`status == '2FA_REQUIRED'` or
  ///   `requires2FA == true`), returns [LoginResult.twoFactorRequired] with
  ///   the `tempToken` without saving any tokens yet.
  static Future<LoginResult> loginWithResult(
    String email,
    String password,
  ) async {
    final isCurrent = TokenService.vault.credentialWriteGuard();
    final started = ApiClient.authNow();
    final res = await ApiClient.post(
      '/api/auth/login',
      body: {'email': email, 'password': password},
      auth: false,
    );
    if (res['success'] == false) {
      throw ApiException(
        statusCode: 400,
        message: res['message']?.toString() ?? 'Invalid credentials',
      );
    }
    final data = res['data'] as Map<String, dynamic>? ?? res;
    final accessToken = data['accessToken']?.toString() ?? '';
    final status = data['status']?.toString().toUpperCase() ?? '';
    final tempToken =
        data['tempToken']?.toString() ??
        data['temporaryToken']?.toString() ??
        '';
    final is2FaRequired =
        data['requires2FA'] == true ||
        data['requiresTwoFactor'] == true ||
        data['twoFactorRequired'] == true ||
        status == '2FA_REQUIRED' ||
        status == 'TWO_FACTOR_REQUIRED' ||
        (accessToken.isEmpty && tempToken.isNotEmpty);

    if (is2FaRequired) {
      if (tempToken.isEmpty) {
        throw const ApiException(
          statusCode: 401,
          message:
              'Two-factor authentication required, but session token is missing.',
        );
      }
      return LoginResult.twoFactorRequired(
        tempToken: tempToken,
        email: email,
        message: res['message']?.toString(),
      );
    }

    if (accessToken.isEmpty) {
      throw const ApiException(statusCode: 401, message: 'Invalid credentials');
    }

    final user = await _persistAuthenticatedLogin(
      data,
      email,
      isCurrent,
      started,
    );
    return LoginResult.authenticated(
      user,
      message: res['message']?.toString(),
    );
  }

  /// Completes 2FA login via `POST /api/auth/login/2fa`.
  /// Accepts a 6-digit authenticator code, backup recovery code, or emailed
  /// recovery OTP alongside the challenge `tempToken`.
  static Future<UserModel> verifyLogin2fa({
    required String tempToken,
    required String code,
    String fallbackEmail = '',
  }) async {
    final isCurrent = TokenService.vault.credentialWriteGuard();
    final started = ApiClient.authNow();
    final res = await ApiClient.post(
      '/api/auth/login/2fa',
      body: {
        'tempToken': tempToken.trim(),
        'code': code.trim(),
      },
      auth: false,
    );
    if (res['success'] == false) {
      throw ApiException(
        statusCode: 400,
        message:
            res['message']?.toString() ?? 'Invalid 2FA code or recovery code',
      );
    }
    final data = res['data'] as Map<String, dynamic>? ?? res;
    final accessToken = data['accessToken']?.toString() ?? '';
    if (accessToken.isEmpty) {
      throw ApiException(
        statusCode: 401,
        message:
            res['message']?.toString() ?? 'Invalid 2FA code or recovery code',
      );
    }

    return _persistAuthenticatedLogin(
      data,
      fallbackEmail,
      isCurrent,
      started,
    );
  }

  /// Sends a 6-digit 2FA recovery OTP to the user's recovery email via
  /// `POST /api/auth/login/2fa/send-otp`.
  static Future<String> sendLogin2faOtp({required String tempToken}) async {
    final res = await ApiClient.post(
      '/api/auth/login/2fa/send-otp',
      body: {'tempToken': tempToken.trim()},
      auth: false,
    );
    if (res['success'] == false) {
      throw ApiException(
        statusCode: 400,
        message:
            res['message']?.toString() ??
            'Failed to send recovery code to email',
      );
    }
    return res['message']?.toString().trim().isNotEmpty == true
        ? res['message'].toString().trim()
        : 'Recovery code sent to your email';
  }

  /// Verifies the emailed 2FA recovery OTP via
  /// `POST /api/auth/login/2fa/verify-otp` (`{ "tempToken": ..., "otp": ... }`)
  /// and persists the authenticated account tokens.
  static Future<UserModel> verifyLogin2faOtp({
    required String tempToken,
    required String otp,
    String fallbackEmail = '',
  }) async {
    final isCurrent = TokenService.vault.credentialWriteGuard();
    final started = ApiClient.authNow();
    final res = await ApiClient.post(
      '/api/auth/login/2fa/verify-otp',
      body: {
        'tempToken': tempToken.trim(),
        'otp': otp.trim(),
      },
      auth: false,
    );
    if (res['success'] == false) {
      throw ApiException(
        statusCode: 400,
        message:
            res['message']?.toString() ?? 'Verification failed: Invalid OTP',
      );
    }
    final data = res['data'] as Map<String, dynamic>? ?? res;
    final accessToken = data['accessToken']?.toString() ?? '';
    if (accessToken.isEmpty) {
      throw ApiException(
        statusCode: 401,
        message:
            res['message']?.toString() ?? 'Verification failed: Invalid OTP',
      );
    }

    return _persistAuthenticatedLogin(
      data,
      fallbackEmail,
      isCurrent,
      started,
    );
  }

  static Future<UserModel> _persistAuthenticatedLogin(
    Map<String, dynamic> data,
    String fallbackEmail,
    bool Function(String) isCurrent,
    DateTime started,
  ) async {
    final nestedUser = data['user'] is Map<String, dynamic>
        ? data['user'] as Map<String, dynamic>
        : (data['user'] is Map
              ? Map<String, dynamic>.from(data['user'] as Map)
              : const <String, dynamic>{});
    final userJson = <String, dynamic>{...data, ...nestedUser}
      ..remove('accessToken')
      ..remove('refreshToken');

    final user = await _saveAccount(data, fallbackEmail, isCurrent, started);
    if (userJson.isNotEmpty) {
      final existingSettings =
          await TokenService.getUserSettings(user.email) ?? {};
      await TokenService.saveUserSettings(user.email, {
        ...existingSettings,
        ...userJson,
      });
      if (userJson['businessOnboarded'] == true ||
          userJson['businessOnboardingCompleted'] == true ||
          (userJson['businessType'] != null &&
              userJson['businessType'].toString().isNotEmpty) ||
          (userJson['companySize'] != null &&
              userJson['companySize'].toString().isNotEmpty) ||
          (userJson['industry'] != null &&
              userJson['industry'].toString().isNotEmpty)) {
        await TokenService.setBusinessOnboardingCompleted(
          user.email,
          completed: true,
        );
      }
    }
    final avatarFromResponse = user.avatarUrl ??
        userJson['avatarUrl']?.toString() ??
        userJson['avatar']?.toString();
    if (avatarFromResponse != null && avatarFromResponse.isNotEmpty) {
      await TokenService.saveUserAvatar(user.email, avatarFromResponse);
    }

    return user;
  }

  static Future<UserModel> _saveAccount(
    Map<String, dynamic> data,
    String fallbackEmail,
    bool Function(String) isCurrent,
    DateTime started,
  ) async {
    final nestedUser = data['user'] is Map<String, dynamic>
        ? data['user'] as Map<String, dynamic>
        : (data['user'] is Map
              ? Map<String, dynamic>.from(data['user'] as Map)
              : const <String, dynamic>{});
    final json = <String, dynamic>{...data, ...nestedUser};
    final parsed = UserModel.fromJson(json);
    final email = AccountRecord.normalize(
      parsed.email.isEmpty ? fallbackEmail : parsed.email,
    );
    final user = parsed.copyWith(
      email: email,
      name: parsed.name.isEmpty ? email.split('@').first : parsed.name,
    );
    await TokenService.vault.saveAccount(
      AccountRecord({
        ...user.toJson(),
        'userId': json['id'] ?? json['userId'] ?? user.username ?? email,
        if (json.containsKey('isPrimary')) 'isPrimary': json['isPrimary'],
        'accessToken': data['accessToken']?.toString() ?? '',
        'accessTokenExpiresAt': AccountRecord.accessTokenExpiresAt(
          data,
          started,
        ),
        'refreshToken': data['refreshToken']?.toString() ?? '',
      }),
      isCurrent: isCurrent,
    );
    return user;
  }

  static Future<void> revokeAccount(AccountRecord account) async {
    final token = NotificationService.instance.fcmToken;
    if (token != null && token.isNotEmpty) {
      try {
        await UserRepository.unregisterDeviceToken(
          token,
          accountToken: account.accessToken,
        ).timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    try {
      await ApiClient.post(
        '/api/auth/logout',
        tempToken: account.accessToken,
        body: {
          if (account.refreshToken.isNotEmpty)
            'refreshToken': account.refreshToken,
        },
      ).timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  // ── Registration — Step 1 ─────────────────────────────────────────────────

  /// Registers a new account and returns the tempToken for Step 2 (email creation).
  static Future<String> register({
    required String mode, // 'PERSONAL' | 'BUSINESS' | 'CHILD'
    required String firstName,
    required String lastName,
    required String username,
    required String password,
    required String dob,
    String? phoneNumber,
    String? businessName,
    String? customDomain,
    String? parentEmail,
    String? securityQuestion,
    String? securityAnswer,
    String? businessFlow,
    String? registrationNumber,
    String? gstin,
    String? cin,
    String? businessType,
  }) async {
    final isChildMode = mode.toUpperCase() == 'CHILD';
    final initialMode = isChildMode ? 'PERSONAL' : mode;

    final body = <String, dynamic>{
      'mode': initialMode,
      'firstName': firstName,
      'lastName': lastName,
      'username': username,
      'password': password,
      'dob': dob,
    };

    if (phoneNumber != null && phoneNumber.isNotEmpty) {
      body['phoneNumber'] = phoneNumber;
    }

    if (isChildMode || (parentEmail != null && parentEmail.isNotEmpty)) {
      body['isChild'] = true;
      body['accountType'] = 'CHILD';
    }

    if (businessName != null && businessName.isNotEmpty) {
      body['businessName'] = businessName;
    }
    if (businessFlow != null && businessFlow.isNotEmpty) {
      body['businessFlow'] = businessFlow;
    }
    if (registrationNumber != null && registrationNumber.isNotEmpty) {
      body['registrationNumber'] = registrationNumber;
    }
    if (gstin != null && gstin.isNotEmpty) {
      body['gstin'] = gstin;
    }
    if (cin != null && cin.isNotEmpty) {
      body['cin'] = cin;
    }
    if (businessType != null && businessType.isNotEmpty) {
      body['businessType'] = businessType;
    }
    if (customDomain != null && customDomain.isNotEmpty) {
      body['customDomain'] = customDomain;
      body['domain'] = customDomain;
    }
    if (parentEmail != null && parentEmail.isNotEmpty) {
      body['parentEmail'] = parentEmail;
    }
    if (securityQuestion != null) body['securityQuestion'] = securityQuestion;
    if (securityAnswer != null) body['securityAnswer'] = securityAnswer;

    Map<String, dynamic> res;
    try {
      res = await ApiClient.post(
        '/api/auth/register',
        body: body,
        auth: false,
      );
    } catch (e) {
      if (e.toString().toLowerCase().contains('unsupported registration mode')) {
        body['mode'] = isChildMode ? 'child' : mode.toLowerCase();
        res = await ApiClient.post(
          '/api/auth/register',
          body: body,
          auth: false,
        );
      } else {
        rethrow;
      }
    }

    final data = res['data'] as Map<String, dynamic>? ?? res;
    final tempToken = data['tempToken']?.toString() ?? '';
    if (tempToken.isEmpty) {
      throw const ApiException(
        statusCode: 500,
        message: 'Registration failed: no temp token returned',
      );
    }
    return tempToken;
  }

  // ── Registration — Step 2 (Email Handle) ─────────────────────────────────

  /// Creates the email handle (mailbox) using the tempToken from Step 1.
  /// Automatically logs in and saves real tokens afterwards.
  static Future<UserModel> createMailbox({
    required String tempToken,
    required String emailName,
    required String password,
    bool isPrimary = true,
  }) async {
    final isCurrent = TokenService.vault.credentialWriteGuard();
    final started = ApiClient.authNow();
    final res = await ApiClient.post(
      '/api/emails/create',
      body: {
        'emailName': emailName,
        'password': password,
        'isPrimary': isPrimary,
      },
      tempToken: tempToken,
    );
    final data = res['data'] as Map<String, dynamic>? ?? res;

    // If the API returns tokens directly after creation, save them
    final accessToken = data['accessToken']?.toString() ?? '';
    if (accessToken.isNotEmpty) {
      return _saveAccount(data, '$emailName@bnxmail.com', isCurrent, started);
    }

    // Otherwise build a placeholder — caller will login separately
    return UserModel(name: emailName, email: '$emailName@bnxmail.com');
  }

  // ── Mobile OTP Verification ───────────────────────────────────────────────

  static Future<void> sendMobileOtp(String mobile) async {
    await ApiClient.post(
      '/api/auth/send-mobile-otp',
      body: {'mobile': mobile},
      auth: false,
    );
  }

  static Future<void> verifyMobileOtp(String mobile, String otp) async {
    await ApiClient.post(
      '/api/auth/verify-mobile-otp',
      body: {'mobile': mobile, 'otp': otp},
      auth: false,
    );
  }

  // ── Child Registration — Parent OTP ───────────────────────────────────────

  static Future<void> sendParentOtp(String parentEmail) async {
    await ApiClient.post(
      '/api/auth/child/send-parent-otp',
      body: {'parentEmail': parentEmail},
      auth: false,
    );
  }

  static Future<void> verifyParentOtp(String parentEmail, String otp) async {
    await ApiClient.post(
      '/api/auth/child/verify-parent-otp',
      body: {'parentEmail': parentEmail, 'otp': otp},
      auth: false,
    );
  }

  // ── Username Suggestions ─────────────────────────────────────────────────

  static Future<List<String>> getUsernameSuggestions({
    required String firstName,
    required String lastName,
    required String dob,
  }) async {
    try {
      final res = await ApiClient.get(
        '/api/auth/username-suggestions',
        queryParams: {'firstName': firstName, 'lastName': lastName, 'dob': dob},
        auth: false,
      );
      final data = res['data'];
      if (data is List) return data.map((s) => s.toString()).toList();
    } catch (_) {}
    return [];
  }

  // ── Mobile Availability & Business Verification ──────────────────────────

  static Future<Map<String, dynamic>> checkMobileAvailability(String mobile) async {
    try {
      final res = await ApiClient.get(
        '/api/auth/mobile-availability',
        queryParams: {'mobile': mobile},
        auth: true,
      );
      return Map<String, dynamic>.from(res);
    } catch (e) {
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> verifyBusiness({
    required String type,
    required String pan,
    String? gstin,
  }) async {
    final body = <String, dynamic>{
      'type': type,
      'pan': pan,
      if (gstin != null && gstin.isNotEmpty) 'gstin': gstin,
    };
    final res = await ApiClient.post(
      '/api/auth/verify-business',
      body: body,
      auth: false,
    );
    return Map<String, dynamic>.from(res);
  }

  // ── Business Verification ─────────────────────────────────────────────────

  static Future<List<String>> fetchGstins(String pan) async {
    try {
      final res = await ApiClient.get(
        '/api/auth/fetch-gstins',
        queryParams: {'pan': pan},
        auth: false,
      );
      final data = res['data'];
      if (data is List) return data.map((s) => s.toString()).toList();
      if (data is Map && data['gstins'] is List) {
        return (data['gstins'] as List).map((s) => s.toString()).toList();
      }
    } catch (_) {}
    return [];
  }

  // ── Forgot / Reset Password ───────────────────────────────────────────────

  /// Retrieves available recovery methods (masked email and/or phone) for [identifier].
  static Future<ForgotPasswordOptions> getForgotPasswordOptions(
    String identifier,
  ) async {
    final res = await ApiClient.get(
      '/api/auth/forgot-password/options',
      queryParams: {'identifier': identifier},
      auth: false,
    );
    final data = res['data'] as Map<String, dynamic>? ?? res;
    return ForgotPasswordOptions.fromJson(data);
  }

  /// Sends a password reset OTP via [method] ('EMAIL' or 'PHONE').
  static Future<void> sendForgotPasswordOtp({
    required String identifier,
    required String method,
  }) async {
    final normalizedMethod = method.trim().toLowerCase() == 'phone'
        ? 'PHONE'
        : 'EMAIL';
    final res = await ApiClient.post(
      '/api/auth/forgot-password/send-otp',
      body: {'identifier': identifier, 'method': normalizedMethod},
      auth: false,
    );
    if (res['success'] == false) {
      throw ApiException(
        statusCode: 400,
        message:
            res['message']?.toString() ?? 'Failed to send verification code',
      );
    }
  }

  /// Verifies the password reset OTP and returns a reset token if provided.
  static Future<String?> verifyForgotPasswordOtp({
    required String identifier,
    required String otp,
  }) async {
    final res = await ApiClient.post(
      '/api/auth/forgot-password/verify-otp',
      body: {'identifier': identifier, 'otp': otp},
      auth: false,
    );
    if (res['success'] == false) {
      throw ApiException(
        statusCode: 400,
        message: res['message']?.toString() ?? 'Invalid OTP',
      );
    }
    final rawData = res['data'];
    final data = rawData is Map<String, dynamic>
        ? rawData
        : (rawData is Map ? Map<String, dynamic>.from(rawData) : res);
    final token =
        data['token']?.toString() ??
        data['resetToken']?.toString() ??
        data['tempToken']?.toString();
    return (token != null && token.isNotEmpty) ? token : null;
  }

  /// Completes password reset using the verified [token] and/or [otp].
  static Future<void> resetPassword({
    required String identifier,
    required String newPassword,
    String? token,
    String? otp,
  }) async {
    final body = <String, dynamic>{
      'identifier': identifier,
      'newPassword': newPassword,
    };
    if (token != null && token.isNotEmpty) {
      body['token'] = token;
    }
    if (otp != null && otp.isNotEmpty) {
      body['otp'] = otp;
    }
    final res = await ApiClient.post(
      '/api/auth/reset-password',
      body: body,
      auth: false,
    );
    if (res['success'] == false) {
      throw ApiException(
        statusCode: 400,
        message: res['message']?.toString() ?? 'Failed to reset password',
      );
    }
  }
}

class ForgotPasswordOptions {
  final String? maskedEmail;
  final String? maskedPhone;

  const ForgotPasswordOptions({
    this.maskedEmail,
    this.maskedPhone,
  });

  bool get hasEmail => maskedEmail != null && maskedEmail!.isNotEmpty;
  bool get hasPhone => maskedPhone != null && maskedPhone!.isNotEmpty;

  static String? _cleanValue(dynamic raw) {
    final s = raw?.toString().trim();
    if (s == null || s.isEmpty || s.toLowerCase() == 'null') return null;
    return s;
  }

  factory ForgotPasswordOptions.fromJson(Map<String, dynamic> json) {
    String? email =
        _cleanValue(json['maskedEmail']) ??
        _cleanValue(json['maskedRecoveryEmail']) ??
        _cleanValue(json['recoveryEmail']) ??
        _cleanValue(json['backupEmail']) ??
        _cleanValue(json['email']);
    String? phone =
        _cleanValue(json['maskedPhone']) ??
        _cleanValue(json['maskedPhoneNumber']) ??
        _cleanValue(json['phoneNumber']) ??
        _cleanValue(json['recoveryPhone']) ??
        _cleanValue(json['phone']) ??
        _cleanValue(json['mobile']);

    final methods = json['methods'];
    if (methods is List) {
      for (final m in methods) {
        if (m is Map) {
          final type =
              m['type']?.toString().toLowerCase() ??
              m['method']?.toString().toLowerCase();
          final value =
              _cleanValue(m['value']) ??
              _cleanValue(m['masked']) ??
              _cleanValue(m['label']);
          if ((type == 'email' ||
                  type == 'recovery_email' ||
                  type == 'recoveryemail' ||
                  type == 'mail') &&
              email == null) {
            email = value;
          } else if ((type == 'phone' || type == 'sms' || type == 'mobile') &&
              phone == null) {
            phone = value;
          }
        }
      }
    }

    return ForgotPasswordOptions(
      maskedEmail: email,
      maskedPhone: phone,
    );
  }
}
