import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/data/repositories/auth_repository.dart';
import 'package:flutter_bnx_mail/features/auth/presentation/pages/forgot_password_screen.dart';
import 'package:flutter_test/flutter_test.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ForgotPasswordOptions.fromJson parses recoveryEmail and phoneNumber', () {
    final opts = ForgotPasswordOptions.fromJson({
      'recoveryEmail': 'd***6@bnxmail.com',
      'phoneNumber': '*******436',
    });
    expect(opts.hasEmail, isTrue);
    expect(opts.maskedEmail, 'd***6@bnxmail.com');
    expect(opts.hasPhone, isTrue);
    expect(opts.maskedPhone, '*******436');

    final nullOpts = ForgotPasswordOptions.fromJson({
      'recoveryEmail': 'null',
      'phoneNumber': '*******436',
    });
    expect(nullOpts.hasEmail, isFalse);
    expect(nullOpts.hasPhone, isTrue);
  });

  testWidgets(
    'ForgotPasswordScreen lists both recovery Email and Phone and sends EMAIL OTP',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Map<String, dynamic>? sentOtpBody;
      Map<String, dynamic>? verifyOtpBody;
      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _MockAdapter((options) {
        if (options.path == '/api/auth/forgot-password/options') {
          return _json({
            'success': true,
            'data': {
              'recoveryEmail': 'd***6@bnxmail.com',
              'phoneNumber': '*******436',
            },
          });
        }
        if (options.path == '/api/auth/forgot-password/send-otp') {
          sentOtpBody = Map<String, dynamic>.from(options.data as Map);
          return _json({
            'success': true,
            'message': 'OTP sent successfully',
            'data': null,
          });
        }
        if (options.path == '/api/auth/forgot-password/verify-otp') {
          verifyOtpBody = Map<String, dynamic>.from(options.data as Map);
          return _json({
            'success': true,
            'message': 'OTP verified successfully',
            'data': null,
          });
        }
        return _json({'success': true, 'data': null});
      });
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      await tester.pumpWidget(
        const MaterialApp(
          home: ForgotPasswordScreen(initialIdentifier: 'user@bnxmail.com'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Find Account'));
      await tester.pumpAndSettle();

      expect(find.text('Email'), findsOneWidget);
      expect(find.text('d***6@bnxmail.com'), findsOneWidget);
      expect(find.text('Phone'), findsOneWidget);
      expect(find.text('*******436'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Email'));
      await tester.pumpAndSettle();

      expect(sentOtpBody, {
        'identifier': 'user@bnxmail.com',
        'method': 'EMAIL',
      });

      await tester.enterText(find.byType(TextField).first, '123456');
      await tester.pump();
      await tester.tap(find.text('Verify Code'));
      await tester.pumpAndSettle();

      expect(verifyOtpBody, {
        'identifier': 'user@bnxmail.com',
        'otp': '123456',
      });
      expect(find.text('New Password'), findsAtLeastNWidgets(1));
      expect(find.text('Password strength'), findsOneWidget);
      expect(find.text('Minimum 8 characters'), findsOneWidget);
      expect(find.text('At least one uppercase letter'), findsOneWidget);
      expect(find.text('At least one lowercase letter'), findsOneWidget);
      expect(find.text('At least one number'), findsOneWidget);
      expect(find.text('At least one special character'), findsOneWidget);
      expect(find.text('No spaces'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(320, 740), const Size(1280, 800)]) {
    testWidgets(
      'ForgotPasswordScreen new password checklist gates Reset Password at ${size.width.toInt()}px',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        Map<String, dynamic>? resetBody;
        final originalAdapter = ApiClient.dio.httpClientAdapter;
        ApiClient.dio.httpClientAdapter = _MockAdapter((options) {
          if (options.path == '/api/auth/forgot-password/options') {
            return _json({
              'success': true,
              'data': {
                'recoveryEmail': 'd***6@bnxmail.com',
                'phoneNumber': '*******436',
              },
            });
          }
          if (options.path == '/api/auth/forgot-password/send-otp') {
            return _json({
              'success': true,
              'message': 'OTP sent successfully',
              'data': null,
            });
          }
          if (options.path == '/api/auth/forgot-password/verify-otp') {
            return _json({
              'success': true,
              'message': 'OTP verified successfully',
              'data': {'resetToken': 'tok-123'},
            });
          }
          if (options.path == '/api/auth/reset-password') {
            resetBody = Map<String, dynamic>.from(options.data as Map);
            return _json({
              'success': true,
              'message': 'Password reset successfully',
              'data': null,
            });
          }
          return _json({'success': true, 'data': null});
        });
        addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

        await tester.pumpWidget(
          const MaterialApp(
            home: ForgotPasswordScreen(initialIdentifier: 'user@bnxmail.com'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Account'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Email'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '123456');
        await tester.pump();
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();

        final fields = find.byType(TextField);
        final resetBtn = find.widgetWithText(InkWell, 'Reset Password');
        bool canReset() => tester.widget<InkWell>(resetBtn).onTap != null;

        expect(canReset(), isFalse);

        // Weak password matching screenshot scenario ('ekdjc')
        await tester.enterText(fields.at(0), 'ekdjc');
        await tester.pump();
        expect(find.text('Weak'), findsOneWidget);
        expect(find.bySemanticsLabel('Met'), findsNWidgets(2));
        expect(find.bySemanticsLabel('Unmet'), findsNWidgets(4));
        expect(canReset(), isFalse);

        // Missing special character -> Medium, still disabled
        await tester.enterText(fields.at(0), 'FixtureReady3');
        await tester.enterText(fields.at(1), 'FixtureReady3');
        await tester.pump();
        expect(find.text('Medium'), findsOneWidget);
        expect(find.text('Passwords match'), findsOneWidget);
        expect(canReset(), isFalse);

        // Strong (8-11 chars, all 6 rules met)
        await tester.enterText(fields.at(0), 'Abcde3@!');
        await tester.pump();
        expect(find.text('Strong'), findsOneWidget);
        expect(find.text('Passwords do not match'), findsOneWidget);
        expect(canReset(), isFalse);

        // Very Strong (12+ chars, all 6 rules met) + matching confirm
        const validPass = 'FixtureReady3@_';
        await tester.enterText(fields.at(0), validPass);
        await tester.enterText(fields.at(1), validPass);
        await tester.pump();
        expect(find.text('Very Strong'), findsOneWidget);
        expect(find.bySemanticsLabel('Met'), findsNWidgets(7)); // 6 rules + match
        expect(canReset(), isTrue);

        // Space violates 'No spaces'
        await tester.enterText(fields.at(0), 'Fixture Ready3@_');
        await tester.enterText(fields.at(1), 'Fixture Ready3@_');
        await tester.pump();
        expect(canReset(), isFalse);

        // Restore valid and submit
        await tester.enterText(fields.at(0), validPass);
        await tester.enterText(fields.at(1), validPass);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.ensureVisible(resetBtn);
        await tester.pumpAndSettle();
        await tester.tap(resetBtn);
        await tester.pumpAndSettle();

        expect(resetBody?['newPassword'], validPass);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
