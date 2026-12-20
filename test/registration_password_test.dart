import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/features/auth/presentation/pages/register_account_type_screen.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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
      final requests = <http.Request>[];
      dotenv.testLoad(fileInput: 'BASE_URL=http://127.0.0.1:1');
      await http.runWithClient(
        () async {
          await tester.tap(submit);
          await tester.pumpAndSettle();
        },
        () => MockClient((request) async {
          requests.add(request);
          return http.Response(
            '{"message":"Password must include a supported special character"}',
            400,
          );
        }),
      );
      expect(requests, hasLength(1));
      expect(requests.single.url.path, '/api/auth/register');
      expect(jsonDecode(requests.single.body)['password'], valid);
      expect(password, findsOneWidget);
      expect(
        find.text('Password must include a supported special character'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
