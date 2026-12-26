import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_bnx_mail/features/settings/presentation/settings_screen.dart';
import 'package:flutter_bnx_mail/core/widgets/compose_dialog.dart';
import 'package:flutter_bnx_mail/core/widgets/avatar_widget.dart';

void main() {
  group('Casbox Connections Avatar Tests', () {
    testWidgets('AvatarWidget renders letter fallback when no photo is provided',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AvatarWidget(
              name: 'itsokletssee123',
              avatarUrl: null,
              size: 34,
              fontSize: 13,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('I'), findsOneWidget);
    });

    testWidgets('AvatarWidget handles network/file/remote URL gracefully',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AvatarWidget(
              name: 'Ravi K',
              avatarUrl: '/api/users/profile-picture/ravinew2004',
              size: 34,
              fontSize: 13,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AvatarWidget), findsOneWidget);
    });
  });

  group('Compose Dialog Mobile Overflow Tests', () {
    testWidgets('ComposeDialog renders on narrow 320px screen without overflow in Mail and Casbox modes',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final router = GoRouter(
        initialLocation: '/compose',
        routes: [
          GoRoute(
            path: '/compose',
            builder: (context, state) => const Scaffold(body: ComposeDialog()),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Send'), findsOneWidget);
      expect(find.text('Attach'), findsOneWidget);

      // Switch to Casbox tab
      await tester.tap(find.text('Casbox'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Send via Casbox'), findsOneWidget);
      expect(find.text('Attach'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);
    });
  });

  group('Settings Mobile Top-Right Dropdown & Overflow Tests', () {
    testWidgets(
        'Mobile Settings shows top-right dropdown with all 9 sections and switches without overflow',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Accounts & Mailboxes'), findsOneWidget);
      expect(find.text('Show more'), findsNothing);

      // Open the top-right dropdown
      await tester.tap(find.byType(PopupMenuButton<int>));
      await tester.pumpAndSettle();

      // All 9 sections should be listed in the dropdown
      expect(find.text('General & Composing'), findsOneWidget);
      expect(find.text('Notifications & Quiet'), findsOneWidget);
      expect(find.text('Appearance & Layout'), findsOneWidget);
      expect(find.text('Security & Recovery'), findsOneWidget);
      expect(find.text('Labels & Sidebar'), findsOneWidget);
      expect(find.text('Active Sessions & Logs'), findsOneWidget);
      expect(find.text('Invite Friends'), findsOneWidget);
      expect(find.text('Keyboard Shortcuts'), findsOneWidget);

      // Switch to Active Sessions & Logs
      await tester.tap(find.text('Active Sessions & Logs'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Active Login Sessions'), findsOneWidget);

      // Switch to Security & Recovery
      await tester.tap(find.byType(PopupMenuButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Security & Recovery'));
      await tester.pumpAndSettle();
      // Switch through all remaining sections to ensure zero overflow on mobile
      for (final section in [
        'General & Composing',
        'Notifications & Quiet',
        'Appearance & Layout',
        'Labels & Sidebar',
        'Invite Friends',
        'Keyboard Shortcuts',
      ]) {
        await tester.tap(find.byType(PopupMenuButton<int>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(section).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow in $section');
      }

      debugDefaultTargetPlatformOverride = null;
    });
  });
}
