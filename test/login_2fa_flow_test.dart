import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/core/network/session_coordinator.dart';
import 'package:flutter_bnx_mail/core/network/token_service.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/repositories/auth_repository.dart';
import 'package:flutter_bnx_mail/features/auth/presentation/pages/login_screen.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

Map<String, dynamic> _sample2FaSuccessPayload() => {
  'success': true,
  'message': 'Login successful',
  'data': {
    'userId': 78,
    'username': 'chandran123',
    'firstName': 'Chandran',
    'lastName': 'sekaran',
    'email': 'chandran123@bnxmail.com',
    'role': 'PUBLIC_USER',
    'accountType': 'PUBLIC',
    'isPrimary': false,
    'accessToken': 'jwt-access-token-2fa',
    'refreshToken': 'jwt-refresh-token-2fa',
    'accessTokenExpiresIn': 899,
    'refreshTokenExpiresIn': 2591999,
    'profilePicture': 'user_78_1797764205481.jpg',
    'profilePictureUrl': '/api/users/profile-picture/chandran123?v=dd2bc2d0',
    'mailboxes': [
      {
        'emailId': 75,
        'email': 'chandran123@bnxmail.com',
        'isPrimary': true,
      },
    ],
    'isAutoUpgraded': false,
    'onboarded': true,
    'loginAt': '2026-12-31T09:58:24.752307052',
    'app_name': 'BNX Mail',
  },
  'timestamp': 1798711104752,
};

class _StubAccountsNotifier extends AccountsNotifier {
  String? switchedTo;

  @override
  Future<void> loadMailboxes() async {}

  @override
  Future<void> switchAccount(String id, [WidgetRef? ref]) async {
    switchedTo = id;
    await AccountSessionManager.instance.switchAccount(id);
    state = [
      AccountModel(
        id: id,
        email: id,
        name: 'Chandran sekaran',
        avatarColor: Colors.blue,
        isActive: true,
      ),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await TokenService.clearAll();
    ApiClient.resetInFlightDedupe();
  });
  tearDown(AccountSessionManager.instance.reset);

  test(
    'AuthRepository.loginWithResult returns authenticated for non-2FA and twoFactorRequired for 2FA',
    () async {
      final originalAdapter = ApiClient.dio.httpClientAdapter;
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      ApiClient.dio.httpClientAdapter = _MockAdapter((options) {
        final body = options.data as Map?;
        if (options.path == '/api/auth/login' &&
            body?['email'] == 'normal@bnxmail.com') {
          return _json({
            'success': true,
            'message': 'Login successful',
            'data': {
              'userId': 10,
              'email': 'normal@bnxmail.com',
              'firstName': 'Normal',
              'lastName': 'User',
              'accessToken': 'normal-access-token',
              'refreshToken': 'normal-refresh-token',
              'accessTokenExpiresIn': 899,
            },
          });
        }
        if (options.path == '/api/auth/login' &&
            body?['email'] == 'chandran123@bnxmail.com') {
          return _json({
            'success': true,
            'message': 'Two-factor authentication required',
            'data': {
              'status': '2FA_REQUIRED',
              'tempToken': 'temp-jwt-2fa-token',
            },
          });
        }
        if (options.path == '/api/auth/login/2fa/send-otp') {
          expect(body?['tempToken'], 'temp-jwt-2fa-token');
          return _json({
            'success': true,
            'message': 'Recovery code sent to your email',
            'data': null,
          });
        }
        if (options.path == '/api/auth/login/2fa') {
          expect(body?['tempToken'], 'temp-jwt-2fa-token');
          expect(body?['code'], '654321');
          return _json(_sample2FaSuccessPayload());
        }
        if (options.path == '/api/auth/login/2fa/verify-otp') {
          expect(body?['tempToken'], 'temp-jwt-2fa-token');
          expect(body?['otp'], '123456');
          return _json(_sample2FaSuccessPayload());
        }
        return _json({'success': false, 'message': 'Unexpected call'}, statusCode: 500);
      });

      // 1. Non-2FA account logs in directly
      final normalRes = await AuthRepository.loginWithResult(
        'normal@bnxmail.com',
        'pass1234',
      );
      expect(normalRes.requires2FA, isFalse);
      expect(normalRes.user?.email, 'normal@bnxmail.com');

      // 2. 2FA-enabled account requires challenge
      final twoFaRes = await AuthRepository.loginWithResult(
        'chandran123@bnxmail.com',
        'pass1234',
      );
      expect(twoFaRes.requires2FA, isTrue);
      expect(twoFaRes.tempToken, 'temp-jwt-2fa-token');

      // 3. Recovery OTP endpoint
      final otpMsg = await AuthRepository.sendLogin2faOtp(
        tempToken: twoFaRes.tempToken!,
      );
      expect(otpMsg, 'Recovery code sent to your email');

      // 4. Verify 2FA OTP endpoint (/api/auth/login/2fa/verify-otp)
      final otpVerifiedUser = await AuthRepository.verifyLogin2faOtp(
        tempToken: twoFaRes.tempToken!,
        otp: '123456',
        fallbackEmail: 'chandran123@bnxmail.com',
      );
      expect(otpVerifiedUser.email, 'chandran123@bnxmail.com');

      // 5. Verify 2FA endpoint parses flat response payload and persists tokens
      final verifiedUser = await AuthRepository.verifyLogin2fa(
        tempToken: twoFaRes.tempToken!,
        code: '654321',
        fallbackEmail: 'chandran123@bnxmail.com',
      );
      expect(verifiedUser.email, 'chandran123@bnxmail.com');
      expect(verifiedUser.name, 'Chandran sekaran');
      expect(verifiedUser.username, 'chandran123');
      expect(
        verifiedUser.avatarUrl,
        '/api/users/profile-picture/chandran123?v=dd2bc2d0',
      );

      final saved = await TokenService.vault.getAccount('chandran123@bnxmail.com');
      expect(saved, isNotNull);
      expect(saved!.accessToken, 'jwt-access-token-2fa');
      expect(saved.refreshToken, 'jwt-refresh-token-2fa');
    },
  );

  testWidgets(
    'LoginScreen handles 2FA invalid error, recovery OTP send, mode switching, and valid login without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final calledPaths = <String>[];
      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _MockAdapter((options) {
        calledPaths.add(options.path);
        final body = options.data as Map?;
        if (options.path == '/api/auth/login') {
          return _json({
            'success': true,
            'message': 'Two-factor authentication required',
            'data': {
              'status': '2FA_REQUIRED',
              'tempToken': 'temp-jwt-2fa-token',
            },
          });
        }
        if (options.path == '/api/auth/login/2fa') {
          if (body?['code'] == '242342') {
            return _json({
              'success': false,
              'message': 'Invalid 2FA code or recovery code',
            }, statusCode: 400);
          }
          if (body?['code'] == '123456') {
            return _json(_sample2FaSuccessPayload());
          }
        }
        if (options.path == '/api/auth/login/2fa/send-otp') {
          return _json({
            'success': true,
            'message': 'Recovery code sent to your email',
            'data': null,
          });
        }
        if (options.path == '/api/auth/login/2fa/verify-otp') {
          if (body?['otp'] == '123123') {
            return _json({
              'success': false,
              'message': 'Verification failed: Invalid OTP',
            }, statusCode: 400);
          }
          if (body?['otp'] == '123456') {
            return _json(_sample2FaSuccessPayload());
          }
        }
        return _json({'success': true, 'data': {}});
      });
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      final router = GoRouter(
        initialLocation: '/login',
        routes: [
          GoRoute(
            path: '/login',
            builder: (_, _) => const LoginScreen(),
          ),
          GoRoute(
            path: '/home',
            builder: (_, _) => const Scaffold(body: Text('HOME_INBOX')),
          ),
        ],
      );

      final stubAccounts = _StubAccountsNotifier();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [accountsProvider.overrideWith((_) => stubAccounts)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1: Enter credentials and tap Sign In
      await tester.enterText(
        find.byType(TextField).at(0),
        'chandran123@bnxmail.com',
      );
      await tester.enterText(find.byType(TextField).at(1), 'password123');
      await tester.tap(find.text('Sign In'));
      await tester.pumpAndSettle();

      // Should show Two-Factor Authentication screen
      expect(find.text('Two-Factor\nAuthentication'), findsOneWidget);
      expect(find.text('Verify Code'), findsOneWidget);
      expect(find.text('Use a backup recovery code'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Step 2: Invalid 2FA code shows inline error banner
      await tester.enterText(find.byType(TextField).first, '242342');
      await tester.pump();
      await tester.tap(find.text('Verify Code'));
      await tester.pumpAndSettle();

      expect(find.text('Invalid 2FA code or recovery code'), findsOneWidget);

      // Step 3: Switch to Recovery Code Verification
      await tester.tap(find.text('Use a backup recovery code'));
      await tester.pumpAndSettle();

      expect(find.text('Recovery Code\nVerification'), findsOneWidget);
      expect(find.text('Send Recovery Code to Email'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Step 4: Send Recovery Code to Email
      await tester.tap(find.text('Send Recovery Code to Email'));
      await tester.pumpAndSettle();

      expect(find.text('Recovery code sent to your email'), findsOneWidget);
      expect(find.text('Enter 6-digit Recovery Code'), findsOneWidget);
      expect(find.text('Resend Code'), findsOneWidget);
      expect(find.text('Verify and Login'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Step 5: Verify switching back to Authenticator App works
      await tester.tap(find.text('Use Authenticator App instead'));
      await tester.pumpAndSettle();
      expect(find.text('Two-Factor\nAuthentication'), findsOneWidget);

      // Step 6: Switch back to Recovery Code, test invalid OTP keeps green banner, then verify valid OTP
      await tester.tap(find.text('Use a backup recovery code'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '123123');
      await tester.pump();
      await tester.ensureVisible(find.text('Verify and Login'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verify and Login'));
      await tester.pumpAndSettle();

      expect(find.text('Verification failed: Invalid OTP'), findsOneWidget);
      expect(find.text('Recovery code sent to your email'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '123456');
      await tester.pump();
      await tester.tap(find.text('Verify and Login'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(calledPaths, contains('/api/auth/login'));
      expect(calledPaths, contains('/api/auth/login/2fa/send-otp'));
      expect(calledPaths, contains('/api/auth/login/2fa'));
      expect(calledPaths, contains('/api/auth/login/2fa/verify-otp'));
      expect(tester.takeException(), isNull);
    },
  );
}
