import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/features/auth/presentation/pages/register_account_type_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

void main() {
  for (final step in ['password', 'child-password', 'business-password']) {
    testWidgets('$step validates both password fields live', (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: RegisterAccountTypeScreen(initialStep: step),
          ),
        ),
      );
      final password = find.widgetWithText(TextField, 'Password');
      final confirm = find.widgetWithText(TextField, 'Confirm Password');
      final submit = find.widgetWithText(InkWell, 'Create Account');

      bool canSubmit() => tester.widget<InkWell>(submit).onTap != null;
      bool isMasked(Finder field) =>
          tester.widget<TextField>(field).obscureText;

      expect(canSubmit(), isFalse);
      expect(isMasked(password), isTrue);
      expect(isMasked(confirm), isTrue);

      await tester.enterText(password, 'FixtureReady3');
      await tester.enterText(confirm, 'FixtureReady3');
      await tester.pump();
      expect(find.text('Passwords match'), findsOneWidget);
      expect(find.text('Medium'), findsOneWidget);
      expect(canSubmit(), isFalse);

      await tester.enterText(password, 'FixtureReady3@_');
      await tester.pump();
      expect(find.text('Very Strong'), findsOneWidget);
      expect(find.text('Passwords do not match'), findsOneWidget);
      expect(canSubmit(), isFalse);

      await tester.enterText(confirm, 'FixtureReady3@_');
      await tester.pump();
      expect(find.text('Passwords match'), findsOneWidget);
      expect(canSubmit(), isTrue);

      await tester.ensureVisible(find.byTooltip('Show confirm password'));
      await tester.tap(find.byTooltip('Show confirm password'));
      await tester.pump();
      expect(isMasked(password), isTrue);
      expect(isMasked(confirm), isFalse);

      for (final invalid in [
        'Aa3@',
        'fixtureready3@',
        'FIXTUREREADY3@',
        'FixtureReady@',
        'Fixture Ready3@',
      ]) {
        await tester.enterText(password, invalid);
        await tester.enterText(confirm, invalid);
        await tester.pump();
        expect(
          canSubmit(),
          isFalse,
          reason: 'Failed to enforce a password rule',
        );
      }
      const valid = 'FixtureReady3@_';
      await tester.enterText(password, valid);
      await tester.enterText(confirm, valid);
      await tester.pump();
      await tester.ensureVisible(submit);
      final requests = <RequestOptions>[];
      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _MockAdapter((options) {
        requests.add(options);
        return ResponseBody.fromString(
          jsonEncode({
            'message': 'Password must include a supported special character',
          }),
          400,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(requests.single.path, '/api/auth/register');
      expect((requests.single.data as Map)['password'], valid);
      expect(password, findsOneWidget);
      expect(
        find.text('Password must include a supported special character'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in [const Size(320, 760), const Size(1280, 800)]) {
    testWidgets(
      'registration password checklist lays out cleanly at ${size.width.toInt()}px',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: RegisterAccountTypeScreen(initialStep: 'password'),
            ),
          ),
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Password'),
          'ekdjc',
        );
        await tester.pump();
        expect(find.text('Password strength'), findsOneWidget);
        expect(find.text('Weak'), findsOneWidget);
        expect(find.bySemanticsLabel('Met'), findsNWidgets(2));
        expect(find.bySemanticsLabel('Unmet'), findsNWidgets(4));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
