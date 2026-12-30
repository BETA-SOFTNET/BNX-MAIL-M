import '../../core/network/session_coordinator.dart';
import 'package:flutter/foundation.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/token_service.dart';
import '../../models/account_model.dart';
import '../../models/user_model.dart';

/// Handles user-profile and mailbox-list API calls.
class UserRepository {
  // ── Current User Profile ─────────────────────────────────────────────────

  static final _profileRequests =
      <(String, String?, int?), Future<Map<String, dynamic>>>{};
  static final _profileCache =
      <String, ({Map<String, dynamic> data, DateTime fetchedAt})>{};
  static const Duration _profileTtl = Duration(seconds: 15);

  static void invalidateProfileCache([String? sessionEmail]) {
    if (sessionEmail == null) {
      _profileCache.clear();
      _profileRequests.clear();
    } else {
      final clean = sessionEmail.trim().toLowerCase();
      _profileCache.remove(clean);
      _profileRequests.removeWhere((k, _) => k.$1 == clean);
    }
  }

  static Future<Map<String, dynamic>> _getRemoteProfile(
    String sessionEmail,
    String? tempToken,
  ) {
    final normalizedEmail = sessionEmail.trim().toLowerCase();
    if (tempToken == null && normalizedEmail.isNotEmpty) {
      final cached = _profileCache[normalizedEmail];
      if (cached != null &&
          DateTime.now().difference(cached.fetchedAt) < _profileTtl) {
        return Future<Map<String, dynamic>>.value(cached.data);
      }
    }
    final session = AccountSessionManager.instance.requestSession;
    final key = (normalizedEmail, tempToken, session?.epoch);
    return _profileRequests.putIfAbsent(key, () {
      return _fetchRemoteProfile(tempToken)
          .then((data) {
            if (tempToken == null &&
                normalizedEmail.isNotEmpty &&
                data.isNotEmpty &&
                session != null &&
                AccountSessionManager.instance.owns(session)) {
              _profileCache[normalizedEmail] = (
                data: data,
                fetchedAt: DateTime.now(),
              );
            }
            return data;
          })
          .whenComplete(() {
            _profileRequests.remove(key);
          });
    });
  }

  static Future<Map<String, dynamic>> _fetchRemoteProfile(
    String? tempToken,
  ) async {
    try {
      final res = await ApiClient.get('/api/users/me', tempToken: tempToken);
      return (res['data'] as Map<String, dynamic>?) ?? res;
    } on ApiException catch (error) {
      if (error.isCancelled) rethrow;
      final res = await ApiClient.get(
        '/api/users/settings',
        tempToken: tempToken,
      );
      return (res['data'] as Map<String, dynamic>?) ?? res;
    }
  }

  static Future<UserModel?> getProfile({
    String? email,
    String? tempToken,
  }) async {
    final manager = AccountSessionManager.instance;
    final session = manager.requestSession;
    final sessionEmail = session?.email ?? '';
    try {
      final data = await _getRemoteProfile(sessionEmail, tempToken);
      if (data.isEmpty) return null;
      final user = UserModel.fromJson(data);
      final profileEmail = user.email.trim().toLowerCase();
      final cleanEmail = (email != null && email.isNotEmpty)
          ? email.trim().toLowerCase()
          : profileEmail;
      if (tempToken == null && session != null && !manager.owns(session)) {
        return null;
      }
      // Strict cross-account isolation: if the returned profile belongs to a
      // different account than requested (e.g. from a stale/interleaved token),
      // drop it immediately so it can NEVER overwrite another account's row,
      // name, settings, or avatar.
      if (tempToken == null &&
          cleanEmail.isNotEmpty &&
          profileEmail.isNotEmpty &&
          profileEmail != cleanEmail) {
        return null;
      }
      if (cleanEmail.isNotEmpty) {
        await TokenService.saveUserSettings(cleanEmail, data);
        if (data['businessOnboarded'] == true ||
            data['businessOnboardingCompleted'] == true ||
            data['business_onboarded'] == true ||
            (data['businessType'] != null &&
                data['businessType'].toString().isNotEmpty) ||
            (data['companySize'] != null &&
                data['companySize'].toString().isNotEmpty) ||
            (data['industry'] != null &&
                data['industry'].toString().isNotEmpty) ||
            (data['businessAddress'] != null &&
                data['businessAddress'].toString().isNotEmpty)) {
          await TokenService.setBusinessOnboardingCompleted(
            cleanEmail,
            completed: true,
          );
        }
      }
      final savedAvatar = await TokenService.getUserAvatar(profileEmail);
      final effectiveSavedAvatar =
          savedAvatar ??
          (profileEmail == sessionEmail
              ? null
              : await TokenService.getUserAvatar(sessionEmail));

      String? avatarToUse;
      if (user.avatarUrl != null &&
          user.avatarUrl!.isNotEmpty &&
          user.avatarUrl != 'null') {
        // If local storage has a versioned URL with a cache-buster (?t=...) for this same base URL, preserve it!
        final remoteBase = user.avatarUrl!.split('?').first.trim();
        if (effectiveSavedAvatar != null &&
            effectiveSavedAvatar.split('?').first.trim() == remoteBase &&
            effectiveSavedAvatar.contains('?t=')) {
          avatarToUse = effectiveSavedAvatar;
        } else {
          avatarToUse = user.avatarUrl;
        }
      } else {
        // Server indicates no profile picture exists or it was removed
        avatarToUse = null;
      }

      if (profileEmail.isNotEmpty) {
        await TokenService.saveUserAvatar(profileEmail, avatarToUse ?? '');
      }
      return user.copyWith(avatarUrl: avatarToUse);
    } catch (_) {
      return null;
    }
  }

  /// Retrieves user profile fields (from /api/users/me or /api/users/settings, merged with local storage).
  static Future<Map<String, dynamic>?> getProfileData({
    String? email,
    String? tempToken,
  }) async {
    final sessionEmail = (await TokenService.getUserEmail() ?? '')
        .trim()
        .toLowerCase();
    final cleanEmail = (email ?? sessionEmail).trim().toLowerCase();
    final localSettings = cleanEmail.isNotEmpty
        ? await TokenService.getUserSettings(cleanEmail) ?? {}
        : <String, dynamic>{};

    try {
      final data = await _getRemoteProfile(sessionEmail, tempToken);
      final activeEmail = (await TokenService.getUserEmail() ?? '')
          .trim()
          .toLowerCase();
      if (sessionEmail != activeEmail && tempToken == null) {
        return localSettings.isNotEmpty ? localSettings : null;
      }
      final merged = {...localSettings, ...data};
      if (cleanEmail.isNotEmpty && merged.isNotEmpty) {
        await TokenService.saveUserSettings(cleanEmail, data);
      }
      return merged.isNotEmpty ? merged : null;
    } catch (_) {
      return localSettings.isNotEmpty ? localSettings : null;
    }
  }

  /// Checks whether a business account has already completed onboarding either locally or remotely.
  static Future<bool> isBusinessAccountOnboarded(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return false;

    // 1. Check local persistent store
    if (await TokenService.isBusinessOnboardingCompleted(cleanEmail)) {
      return true;
    }

    final altEmail = cleanEmail.contains('@')
        ? cleanEmail.split('@').first
        : '$cleanEmail@bnxmail.com';

    if (await TokenService.isBusinessOnboardingCompleted(altEmail)) {
      await TokenService.setBusinessOnboardingCompleted(
        cleanEmail,
        completed: true,
      );
      return true;
    }

    // 2. Check remote/local merged profile data
    try {
      final profile = await getProfileData(email: cleanEmail);
      if (profile != null) {
        if (profile['businessOnboarded'] == true ||
            profile['businessOnboardingCompleted'] == true ||
            profile['business_onboarded'] == true) {
          await TokenService.setBusinessOnboardingCompleted(
            cleanEmail,
            completed: true,
          );
          await TokenService.setBusinessOnboardingCompleted(
            altEmail,
            completed: true,
          );
          return true;
        }
        final bType = profile['businessType']?.toString();
        final ind = profile['industry']?.toString();
        final cSize = profile['companySize']?.toString();
        final bAddr =
            profile['businessAddress']?.toString() ??
            profile['workAddress']?.toString();
        if ((bType != null && bType.isNotEmpty) ||
            (ind != null && ind.isNotEmpty) ||
            (cSize != null && cSize.isNotEmpty) ||
            (bAddr != null && bAddr.isNotEmpty)) {
          await TokenService.setBusinessOnboardingCompleted(
            cleanEmail,
            completed: true,
          );
          await TokenService.setBusinessOnboardingCompleted(
            altEmail,
            completed: true,
          );
          return true;
        }
      }
    } catch (_) {}

    return false;
  }

  static Future<void> updateProfile(
    Map<String, dynamic> fields, {
    String? email,
  }) async {
    final cleanEmail = (email ?? await TokenService.getUserEmail() ?? '')
        .trim()
        .toLowerCase();
    if (cleanEmail.isNotEmpty) {
      final existing = await TokenService.getUserSettings(cleanEmail) ?? {};
      await TokenService.saveUserSettings(cleanEmail, {...existing, ...fields});
    }
    try {
      // 5.7 Update Profile: PATCH /api/users/profile
      final res = await ApiClient.patch('/api/users/profile', body: fields);
      final data = res['data'];
      if (data is Map<String, dynamic> && cleanEmail.isNotEmpty) {
        final existing = await TokenService.getUserSettings(cleanEmail) ?? {};
        await TokenService.saveUserSettings(cleanEmail, {...existing, ...data});
      }
    } catch (_) {
      try {
        // Fallback 1: PATCH /api/users/settings
        final res = await ApiClient.patch('/api/users/settings', body: fields);
        final data = res['data'];
        if (data is Map<String, dynamic> && cleanEmail.isNotEmpty) {
          final existing = await TokenService.getUserSettings(cleanEmail) ?? {};
          await TokenService.saveUserSettings(cleanEmail, {
            ...existing,
            ...data,
          });
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[PROFILE_UPDATE_API_LOG]');
      }
    }
  }

  static Future<String?> uploadAvatar(
    String email,
    String imagePath, {
    Uint8List? bytes,
    String? filePath,
    String? filename,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final loggedInEmail = (await TokenService.getUserEmail())
        ?.trim()
        .toLowerCase();

    try {
      final res = await ApiClient.uploadProfilePicture(
        filePath ?? imagePath,
        bytes: bytes,
        filename: filename,
      );
      if (kDebugMode) debugPrint('[AVATAR_UPLOAD_API_RESPONSE]');

      final remoteData = (res['data'] as Map<String, dynamic>?) ?? res;

      // Contract from bnx_account_ui_api_reference.md Section 1.3:
      // "profilePicture": "filename.png",
      // "profilePictureUrl": "/api/users/profile-picture/siva"
      String? serverAvatarUrl = remoteData['profilePictureUrl']?.toString();
      if (serverAvatarUrl == null ||
          serverAvatarUrl.isEmpty ||
          serverAvatarUrl == 'null') {
        final pp =
            remoteData['profilePicture']?.toString() ??
            remoteData['avatarUrl']?.toString() ??
            remoteData['avatar']?.toString() ??
            remoteData['url']?.toString();
        if (pp != null && pp.isNotEmpty && pp != 'null') {
          if (pp.startsWith('/') || pp.startsWith('http')) {
            serverAvatarUrl = pp;
          } else {
            // It's a filename or ID, serve via profile picture endpoint
            final emailForUrl = cleanEmail.isNotEmpty
                ? cleanEmail
                : (loggedInEmail ?? '');
            serverAvatarUrl = '/api/users/profile-picture/$emailForUrl';
          }
        }
      }

      if (serverAvatarUrl != null &&
          serverAvatarUrl.isNotEmpty &&
          serverAvatarUrl != 'null') {
        // Append cache-buster timestamp so Flutter NetworkImage and HTTP caches fetch the fresh photo
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final cleanServerUrl = serverAvatarUrl.split('?').first;
        final versionedUrl = '$cleanServerUrl?t=$timestamp';

        if (cleanEmail.isNotEmpty) {
          await TokenService.saveUserAvatar(cleanEmail, versionedUrl);
        }
        if (loggedInEmail != null && loggedInEmail.isNotEmpty) {
          await TokenService.saveUserAvatar(loggedInEmail, versionedUrl);
        }
        return versionedUrl;
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[AVATAR_UPLOAD_ERROR]');
    }

    return imagePath;
  }

  /// 1.4 Delete Profile Picture: DELETE /api/users/profile-picture
  static Future<bool> deleteAvatar(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isNotEmpty) {
      await TokenService.saveUserAvatar(cleanEmail, '');
    }
    try {
      final res = await ApiClient.delete('/api/users/profile-picture');
      return res['success'] == true || res['error'] == null;
    } catch (e) {
      if (kDebugMode) debugPrint('[AVATAR_DELETE_ERROR]');
      return false;
    }
  }

  // ── Mailboxes (multiple accounts) ────────────────────────────────────────

  static List<dynamic>? _extractList(dynamic json) {
    if (json is List) return json;
    if (json is Map) {
      final listKeys = [
        'emails',
        'messages',
        'items',
        'content',
        'data',
        'list',
        'mailboxes',
      ];
      for (final key in listKeys) {
        if (json.containsKey(key)) {
          final val = json[key];
          if (val is List) return val;
          if (val is Map) {
            final nested = _extractList(val);
            if (nested is List) return nested;
          }
        }
      }
      for (final val in json.values) {
        if (val is List) return val;
        if (val is Map) {
          final nested = _extractList(val);
          if (nested is List) return nested;
        }
      }
    }
    return null;
  }

  /// Returns all mailboxes/accounts linked to the authenticated user.
  static Future<List<AccountModel>> getMailboxes() async {
    try {
      final res = await ApiClient.get('/api/emails/list');
      if (kDebugMode) debugPrint('[MAILBOXES_LIST_LOG]');
      final raw = _extractList(res);
      if (raw == null) return [];

      final list = raw
          .whereType<Map<String, dynamic>>()
          .map((json) => AccountModel.fromJson(json))
          .toList();

      if (list.isNotEmpty && !list.any((a) => a.isActive)) {
        list[0] = list[0].copyWith(isActive: true);
      }
      return list;
    } catch (_) {
      return [];
    }
  }

  // ── Settings ──────────────────────────────────────────────────────────────

  static Future<Map<String, dynamic>?> getSettings() async {
    final email = await TokenService.getUserEmail() ?? '';
    final localSettings = await TokenService.getUserSettings(email) ?? {};

    try {
      // Primary official endpoint: GET /api/users/settings
      final res = await ApiClient.get('/api/users/settings');
      final remoteData = (res['data'] as Map<String, dynamic>?) ?? (res);
      final merged = {...localSettings, ...remoteData};
      if (email.isNotEmpty && merged.isNotEmpty) {
        await TokenService.saveUserSettings(email, merged);
      }
      return merged.isNotEmpty ? merged : null;
    } catch (_) {
      return localSettings.isNotEmpty ? localSettings : null;
    }
  }

  static Future<void> updateSettings(Map<String, dynamic> settings) async {
    final email = await TokenService.getUserEmail() ?? '';
    final existing = await TokenService.getUserSettings(email) ?? {};

    // Prepare cleaned payload: parse String undoSendDelay to int if needed
    final payload = Map<String, dynamic>.from(settings);
    if (payload.containsKey('undoSendDelay')) {
      final val = payload['undoSendDelay'];
      if (val is String) {
        final match = RegExp(r'\d+').firstMatch(val);
        if (match != null) {
          payload['undoSendDelay'] = int.tryParse(match.group(0)!) ?? 0;
        } else {
          payload['undoSendDelay'] = 0;
        }
      }
    }

    final updated = {...existing, ...payload};

    if (email.isNotEmpty) {
      await TokenService.saveUserSettings(email, updated);
    }

    try {
      // Official endpoint: PATCH /api/users/settings
      try {
        await ApiClient.patch('/api/users/settings', body: payload);
      } catch (_) {
        // Fallback: PUT /api/users/settings (Plural /users/)
        await ApiClient.put('/api/users/settings', body: payload);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[SETTINGS_UPDATE_API_LOG]');
    }
  }

  // ── Recovery ─────────────────────────────────────────────────────────────

  static Future<Map<String, dynamic>?> getRecovery() async {
    try {
      final res = await ApiClient.get('/api/users/recovery');
      return res['data'] as Map<String, dynamic>? ?? res;
    } catch (_) {
      return null;
    }
  }

  static Future<void> updateRecovery(
    String recoveryEmail,
    String phoneNumber,
  ) async {
    final body = {'recoveryEmail': recoveryEmail, 'phoneNumber': phoneNumber};
    try {
      await ApiClient.patch('/api/users/recovery', body: body);
    } catch (_) {
      try {
        await ApiClient.patch('/api/users/settings', body: body);
      } catch (_) {
        // Last-resort legacy alias; not expected on current backend.
        await ApiClient.put('/api/users/profile', body: body);
      }
    }
  }

  static Future<Map<String, dynamic>> sendRecoveryOtp({
    required String type, // 'email' or 'phone'
    required String contact,
  }) async {
    final isEmail = type.toLowerCase() == 'email';
    final body = <String, dynamic>{
      'target': isEmail ? 'email' : 'phone',
      'type': isEmail ? 'email' : 'phone',
      'verificationType': isEmail ? 'email' : 'phone',
      'method': isEmail ? 'email' : 'phone',
      'contact': contact,
      if (isEmail) ...{
        'email': contact,
        'recoveryEmail': contact,
      } else ...{
        'phone': contact,
        'phoneNumber': contact,
        'recoveryPhone': contact,
      },
    };
    return ApiClient.post('/api/users/recovery/send-otp', body: body);
  }

  static Future<Map<String, dynamic>> verifyRecoveryOtp({
    required String type, // 'email' or 'phone'
    required String contact,
    required String otp,
  }) async {
    final isEmail = type.toLowerCase() == 'email';
    final body = <String, dynamic>{
      'target': isEmail ? 'email' : 'phone',
      'type': isEmail ? 'email' : 'phone',
      'verificationType': isEmail ? 'email' : 'phone',
      'method': isEmail ? 'email' : 'phone',
      'contact': contact,
      'code': otp,
      'otp': otp,
      if (isEmail) ...{
        'email': contact,
        'recoveryEmail': contact,
      } else ...{
        'phone': contact,
        'phoneNumber': contact,
        'recoveryPhone': contact,
      },
    };
    return ApiClient.post('/api/users/recovery/verify-otp', body: body);
  }

  // ── Signatures ────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getSignatures() async {
    try {
      final res = await ApiClient.get('/api/signatures');
      final list = res['data'] ?? res['signatures'] ?? res;
      if (list is List) {
        return list
            .map(
              (e) =>
                  e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{},
            )
            .toList();
      }
    } catch (_) {}
    return [];
  }

  static Future<void> createSignature({
    required String name,
    required String content,
    bool isDefault = true,
  }) async {
    try {
      await ApiClient.post(
        '/api/signatures',
        body: {'name': name, 'content': content, 'isDefault': isDefault},
      );
    } catch (_) {}
  }

  static Future<void> updateSignature({
    required String id,
    required String name,
    required String content,
    bool isDefault = true,
  }) async {
    try {
      await ApiClient.put(
        '/api/signatures/$id',
        body: {'name': name, 'content': content, 'isDefault': isDefault},
      );
    } catch (_) {}
  }

  static Future<void> deleteSignature(String id) async {
    try {
      await ApiClient.delete('/api/signatures/$id');
    } catch (_) {}
  }

  static Future<void> setDefaultSignature(String id) async {
    try {
      await ApiClient.patch('/api/signatures/$id/default');
    } catch (_) {}
  }

  // ── Change Password ───────────────────────────────────────────────────────

  static Future<void> changePassword(
    String currentPassword,
    String newPassword,
  ) async {
    await ApiClient.post(
      '/api/auth/change-password',
      body: {
        'oldPassword': currentPassword,
        'newPassword': newPassword,
      },
    );
  }

  // ── Section 5: Manage Accounts & Sub-IDs ───────────────────────────────────

  /// 5.1 List Connected Mail Accounts (GET /api/emails/list)
  static Future<List<Map<String, dynamic>>> getConnectedEmails() async {
    try {
      final res = await ApiClient.get('/api/emails/list');
      final data = res['data'];
      dynamic list;
      if (data is Map && data.containsKey('emails')) {
        list = data['emails'];
      } else if (data is List) {
        list = data;
      } else if (res['emails'] is List) {
        list = res['emails'];
      } else {
        list = _extractList(res);
      }
      if (list is List) {
        return list
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
      }
      return [];
    } catch (e) {
      if (kDebugMode) debugPrint('[GET_CONNECTED_EMAILS_ERROR]');
      return [];
    }
  }

  /// 5.2 Create New Mailbox / Alias (POST /api/emails/create)
  static Future<Map<String, dynamic>?> createMailbox({
    required String emailName,
    required String password,
  }) async {
    try {
      final res = await ApiClient.post(
        '/api/emails/create',
        body: {'emailName': emailName.trim(), 'password': password},
      );
      final data = res['data'];
      if (data is Map) {
        final nestedEmail = data['email'];
        if (nestedEmail is Map) {
          return Map<String, dynamic>.from(nestedEmail);
        }
        return Map<String, dynamic>.from(data);
      }
      return Map<String, dynamic>.from(res);
    } catch (e) {
      if (kDebugMode) debugPrint('[CREATE_MAILBOX_ERROR]');
      rethrow;
    }
  }

  /// 5.3 Switch Primary Mailbox (POST /api/emails/{emailId}/set-primary)
  static Future<bool> switchPrimaryMailbox(dynamic emailId) async {
    try {
      final res = await ApiClient.post('/api/emails/$emailId/set-primary');
      return res['success'] == true || res['data'] != null;
    } catch (e) {
      if (kDebugMode) debugPrint('[SWITCH_PRIMARY_MAILBOX_ERROR]');
      return false;
    }
  }

  /// Alias for switchPrimaryMailbox for backward compatibility
  static Future<void> setPrimaryMailbox(dynamic emailId) async {
    await switchPrimaryMailbox(emailId);
  }

  /// 5.1 Initiate Email Verification: POST /api/verification/initiate/{emailId}
  static Future<bool> initiateEmailVerification(dynamic emailId) async {
    final res = await initiateEmailVerificationDetails(emailId);
    return res != null && (res['success'] == true || res['error'] == null);
  }

  /// POST /api/verification/initiate/{emailId} returning full response map (redirectUrl / referenceId)
  static Future<Map<String, dynamic>?> initiateEmailVerificationDetails(
    dynamic emailId,
  ) async {
    try {
      final res = await ApiClient.post('/api/verification/initiate/$emailId');
      return Map<String, dynamic>.from(res);
    } catch (e) {
      if (kDebugMode) debugPrint('[EMAIL_VERIFICATION_INITIATE_ERROR]');
      return null;
    }
  }

  /// GET /api/verification/status/{referenceId}
  static Future<Map<String, dynamic>?> checkVerificationStatus(
    String referenceId,
  ) async {
    try {
      final res = await ApiClient.get(
        '/api/verification/status/$referenceId',
        auth: false,
      );
      return Map<String, dynamic>.from(res);
    } catch (e) {
      if (kDebugMode) debugPrint('[VERIFICATION_STATUS_ERROR]');
      return null;
    }
  }

  /// POST /api/verification/verify-pan/{emailId}
  static Future<Map<String, dynamic>> verifyPanAndPromotePrimary({
    required dynamic emailId,
    required String pan,
    required String name,
    String? gstin,
  }) async {
    final body = <String, dynamic>{
      'pan': pan.trim().toUpperCase(),
      'name': name.trim(),
      if (gstin != null && gstin.trim().isNotEmpty)
        'gstin': gstin.trim().toUpperCase(),
    };
    final res = await ApiClient.post(
      '/api/verification/verify-pan/$emailId',
      body: body,
    );
    return Map<String, dynamic>.from(res);
  }

  /// POST /api/verification/verify-gst/{emailId}
  static Future<Map<String, dynamic>> verifyGstAndPromotePrimary({
    required dynamic emailId,
    required String gstin,
  }) async {
    final res = await ApiClient.post(
      '/api/verification/verify-gst/$emailId',
      body: {'gstin': gstin.trim().toUpperCase()},
    );
    return Map<String, dynamic>.from(res);
  }

  /// `GET /api/verification/fetch-gstins?pan=<PAN>`
  static Future<List<String>> fetchAuthenticatedGstins(String pan) async {
    try {
      final res = await ApiClient.get(
        '/api/verification/fetch-gstins',
        queryParams: {'pan': pan.trim().toUpperCase()},
      );
      final data = res['data'];
      if (data is List) return data.map((e) => e.toString()).toList();
      if (data is Map && data['gstins'] is List) {
        return (data['gstins'] as List).map((e) => e.toString()).toList();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[VERIFICATION_FETCH_GSTINS_ERROR]');
    }
    return [];
  }

  /// POST /api/business/domain/init
  static Future<Map<String, dynamic>> initBusinessDomain(
    dynamic organizationId,
  ) async {
    final res = await ApiClient.post(
      '/api/business/domain/init',
      body: {'organizationId': organizationId},
    );
    return Map<String, dynamic>.from(res);
  }

  /// POST /api/business/domain/verify
  static Future<Map<String, dynamic>> verifyBusinessDomain(
    dynamic organizationId,
  ) async {
    final res = await ApiClient.post(
      '/api/business/domain/verify',
      body: {'organizationId': organizationId},
    );
    return Map<String, dynamic>.from(res);
  }

  /// POST /api/business/invite-member
  static Future<Map<String, dynamic>> inviteBusinessMember({
    required String emailName,
    required String firstName,
    required String lastName,
    String role = 'ROLE_USER',
  }) async {
    final res = await ApiClient.post(
      '/api/business/invite-member',
      body: {
        'emailName': emailName.trim(),
        'firstName': firstName.trim(),
        'lastName': lastName.trim(),
        'role': role,
      },
    );
    return Map<String, dynamic>.from(res);
  }

  /// POST /api/business/accept-invite
  static Future<Map<String, dynamic>> acceptBusinessInvite({
    required String inviteToken,
    required String username,
    required String password,
  }) async {
    final res = await ApiClient.post(
      '/api/business/accept-invite',
      body: {
        'inviteToken': inviteToken.trim(),
        'username': username.trim(),
        'password': password,
      },
    );
    return Map<String, dynamic>.from(res);
  }

  /// POST /api/business/onboard
  static Future<Map<String, dynamic>> onboardBusinessProfile({
    required String businessType,
    required String industry,
    required String companySize,
    String? businessWebsite,
    String? businessAddress,
    String? timeZone,
    String? language,
    String? profilePhoto,
    String? companyLogo,
    bool acceptTerms = true,
  }) async {
    final body = <String, dynamic>{
      'businessType': businessType,
      'industry': industry,
      'companySize': companySize,
      if (businessWebsite != null && businessWebsite.isNotEmpty)
        'businessWebsite': businessWebsite,
      if (businessAddress != null && businessAddress.isNotEmpty)
        'businessAddress': businessAddress,
      if (timeZone != null && timeZone.isNotEmpty) 'timeZone': timeZone,
      if (language != null && language.isNotEmpty) 'language': language,
      if (profilePhoto != null && profilePhoto.isNotEmpty)
        'profilePhoto': profilePhoto,
      if (companyLogo != null && companyLogo.isNotEmpty)
        'companyLogo': companyLogo,
      'acceptTerms': acceptTerms,
    };
    final res = await ApiClient.post('/api/business/onboard', body: body);
    return Map<String, dynamic>.from(res);
  }

  /// 5.4 Create Sub-ID Account (API doc: POST /api/sub-ids)
  static Future<Map<String, dynamic>?> createSubId({
    required String prefix,
    required String password,
    required String firstName,
    required String lastName,
    String accountType = 'BUSINESS',
    List<int> permissions = const [],
  }) async {
    final body = <String, dynamic>{
      'name': prefix.trim(),
      'email': prefix.trim(),
      'password': password,
      'role': accountType.toUpperCase().contains('PERSONAL')
          ? 'MEMBER'
          : (accountType.toUpperCase().contains('CHILD') ? 'CHILD' : 'MEMBER'),
      // Keep extra fields for backend compatibility; ignored if unsupported.
      'prefix': prefix.trim(),
      'firstName': firstName.trim(),
      'lastName': lastName.trim(),
      'accountType': accountType.toUpperCase().contains('PERSONAL')
          ? 'PERSONAL'
          : (accountType.toUpperCase().contains('CHILD') ? 'CHILD' : 'BUSINESS'),
      'permissions': permissions,
    };

    final res = await ApiClient.post('/api/sub-ids', body: body);
    final data = res['data'];
    if (data is Map) return Map<String, dynamic>.from(data);
    return Map<String, dynamic>.from(res);
  }

  /// 5.5 List Sub-ID Accounts (GET /api/sub-ids, fallback /api/users/sub-accounts)
  static Future<List<Map<String, dynamic>>> listSubIds() async {
    Object? lastError;
    for (final path in ['/api/sub-ids', '/api/users/sub-accounts']) {
      try {
        final res = await ApiClient.get(path);
        final data = res['data'];
        dynamic list;
        if (data is List) {
          list = data;
        } else if (data is Map && data['subIds'] is List) {
          list = data['subIds'];
        } else if (res['subids'] is List) {
          list = res['subids'];
        } else {
          list = _extractList(res);
        }
        if (list is List) {
          return list
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList();
        }
        return const [];
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError != null) {
      throw ApiException(statusCode: 500, message: 'Failed to load Sub-IDs: $lastError');
    }
    return const [];
  }

  /// Delete Sub-ID Account (API doc: DELETE /api/sub-ids/{id})
  static Future<bool> deleteSubId(dynamic id) async {
    final res = await ApiClient.delete('/api/sub-ids/$id');
    return res['success'] == true || res['error'] == null;
  }

  /// 5.6 Parent Approval for Child Accounts (PATCH /api/users/{id}/approve)
  static Future<bool> approveChildAccount(dynamic userId) async {
    try {
      final res = await ApiClient.patch('/api/users/$userId/approve');
      return res['success'] == true ||
          (res['data'] is Map && res['data']['approved'] == true);
    } catch (e) {
      if (kDebugMode) debugPrint('[APPROVE_CHILD_ACCOUNT_ERROR]');
      return false;
    }
  }

  // ── Sessions & Activity Logs ──────────────────────────────────────────────

  /// Fetches active authenticated login sessions from GET /api/auth/sessions
  static Future<List<Map<String, String>>> getSessions() async {
    try {
      final res = await ApiClient.get('/api/auth/sessions');
      final list = res['data'] ?? res['sessions'] ?? res;
      if (list is List) {
        return list.map((item) {
          final map = item is Map
              ? Map<String, dynamic>.from(item)
              : <String, dynamic>{};
          final ua = map['userAgent']?.toString() ?? '';
          String deviceTitle = 'Web Browser Session';
          if (ua.contains('Dart')) {
            deviceTitle = 'Bnx Mail Desktop App';
          } else if (ua.contains('Macintosh') || ua.contains('Mac OS')) {
            deviceTitle = 'macOS Browser';
          } else if (ua.contains('Windows')) {
            deviceTitle = 'Windows Browser';
          } else if (ua.contains('Android')) {
            deviceTitle = 'Android Mobile';
          } else if (ua.contains('iPhone') || ua.contains('iPad')) {
            deviceTitle = 'iOS Mobile';
          }

          final loc = map['location']?.toString();
          final ip =
              map['ipAddress']?.toString() ??
              map['ip']?.toString() ??
              '127.0.0.1';
          final ipAndLoc = (loc != null && loc.isNotEmpty) ? '$ip — $loc' : ip;

          return {
            'id': map['id']?.toString() ?? '',
            'title': deviceTitle,
            'ip': ipAndLoc,
            'userAgent': ua,
            'lastActive':
                map['createdAt']?.toString() ??
                map['lastActive']?.toString() ??
                'Active Now',
            'currentSession': (map['currentSession'] == true).toString(),
          };
        }).toList();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[USER_REPOSITORY]');
    }
    return [];
  }

  /// Revokes an active session via DELETE /api/auth/sessions/{id}
  static Future<bool> revokeSession(String sessionId) async {
    try {
      final res = await ApiClient.delete('/api/auth/sessions/$sessionId');
      return res['success'] == true;
    } catch (e) {
      if (kDebugMode) debugPrint('[USER_REPOSITORY]');
      return false;
    }
  }

  /// Fetches recent security and activity logs from GET /api/users/activity-logs
  static Future<List<Map<String, String>>> getActivityLogs() async {
    try {
      final res = await ApiClient.get('/api/users/activity-logs');
      final list = res['data'] ?? res['activityLogs'] ?? res;
      if (list is List) {
        return list.map((item) {
          final map = item is Map
              ? Map<String, dynamic>.from(item)
              : <String, dynamic>{};
          return {
            'activity': map['activity']?.toString() ?? 'Account Event',
            'ip': map['ipAddress']?.toString() ?? map['ip']?.toString() ?? '',
            'details': map['details']?.toString() ?? '',
            'timestamp': map['timestamp']?.toString() ?? '',
          };
        }).toList();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[USER_REPOSITORY]');
    }
    return [];
  }

  // ── Device Token API for FCM Push Notifications ──────────────────────────

  /// Registers FCM device token with backend API after login or token refresh.
  static Future<void> registerDeviceToken(String deviceToken) async {
    final trimmed = deviceToken.trim();
    if (trimmed.isEmpty) return;
    final deviceType = kIsWeb
        ? 'web'
        : (defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android');
    try {
      if (kDebugMode) debugPrint('[DEVICE_TOKEN_API]');
      await ApiClient.post(
        '/api/users/device-token',
        body: {'deviceToken': trimmed, 'deviceType': deviceType},
      );
      if (kDebugMode) debugPrint('[DEVICE_TOKEN_API]');
    } on ApiException {
      if (kDebugMode) debugPrint('[DEVICE_TOKEN_API_ERROR]');
    } catch (e) {
      if (kDebugMode) debugPrint('[DEVICE_TOKEN_API_ERROR]');
    }
  }

  /// Unregisters FCM device token from backend API on logout.
  static Future<void> unregisterDeviceToken(
    String deviceToken, {
    String? accountToken,
  }) async {
    if (deviceToken.trim().isEmpty) return;
    try {
      print(
        '[DEVICE TOKEN API] Unregistering FCM device token from backend...',
      );
      final encodedToken = Uri.encodeComponent(deviceToken.trim());
      await ApiClient.delete(
        '/api/users/device-token/$encodedToken',
        tempToken: accountToken,
      );
      print('[DEVICE TOKEN API] FCM device token unregistered successfully');
    } catch (e) {
      if (kDebugMode) debugPrint('[DEVICE_TOKEN_API_ERROR]');
    }
  }
}
