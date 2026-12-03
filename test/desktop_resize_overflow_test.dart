import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_bnx_mail/core/router/router.dart';
import 'package:flutter_bnx_mail/data/app_state_provider.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/data/colab_provider.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<double> testWidths = [1200, 960, 800, 620, 520, 420, 360];

  final sampleEmails = [
    EmailModel(
      id: '101',
      senderName: 'Chandran Very Long Name Here',
      senderEmail: 'chandran123@bnxmail.com',
      recipient: 'ravinew2004@bnxmail.com',
      subject: 'Important quarterly project update and deployment schedule',
      body: 'Here are the complete details for the upcoming release.',
      date: DateTime(2026, 12, 3, 10, 30),
      isRead: false,
      isStarred: true,
      hasAttachment: true,
      memberOfFolders: {'Inbox'},
    ),
    EmailModel(
      id: '102',
      senderName: 'Bnx Notification',
      senderEmail: 'noreply@bnxmail.com',
      recipient: 'ravinew2004@bnxmail.com',
      subject: 'Security check complete',
      body: 'Everything looks good.',
      date: DateTime(2026, 12, 2, 16, 15),
      isRead: true,
      memberOfFolders: {'Inbox'},
    ),
  ];

  final sampleCasboxMessages = [
    CasboxMessage(
      id: '403',
      sender: 'ravinew2004@bnxmail.com',
      to: 'chandran123@bnxmail.com',
      subject: '1111111111111111111',
      body: '2222222222222222222',
      timestamp: DateTime(2026, 12, 3, 13, 2),
      isRead: true,
      status: 'SEEN',
    ),
    CasboxMessage(
      id: '402',
      sender: 'chandran123@bnxmail.com',
      to: 'ravinew2004@bnxmail.com',
      subject: 'Discussion',
      body: 'ok see whether it came or not ?',
      timestamp: DateTime(2026, 12, 3, 12, 23),
      isRead: true,
      status: 'SEEN',
    ),
  ];

  Future<void> verifyNoOverflowAtSizes(
    WidgetTester tester,
    String route, {
    String? folder,
    bool testDrawerOnNarrow = false,
  }) async {
    final List<FlutterErrorDetails> errors = [];
    final oldHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };

    try {
      for (final width in testWidths) {
        tester.view.physicalSize = Size(width, 720);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeAccountProvider.overrideWithValue(
                const AccountModel(
                  id: '1',
                  name: 'Ravi Kumar C',
                  email: 'ravinew2004@bnxmail.com',
                  avatarColor: Color(0xFF195BAC),
                  isActive: true,
                ),
              ),
              emailListProvider.overrideWithValue(sampleEmails),
              casboxMessagesProvider.overrideWith(
                (ref) => CasboxMessagesNotifier()..state = sampleCasboxMessages,
              ),
            ],
            child: MaterialApp.router(
              routerConfig: goRouter,
            ),
          ),
        );

        goRouter.go(route);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        if (folder != null) {
          final element = tester.element(find.byType(Scaffold).first);
          ProviderScope.containerOf(element).read(appUiProvider.notifier).selectFolder(folder);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 150));
        }

        expect(
          errors,
          isEmpty,
          reason:
              'Overflow or layout error on route "$route" at width $width: ${errors.map((e) => e.exceptionAsString()).join('\n')}',
        );

        // Verify hamburger menu appears below 820px and opens Drawer cleanly
        if (testDrawerOnNarrow && width < 820) {
          final menuBtn = find.byIcon(Icons.menu_rounded);
          expect(
            menuBtn,
            findsOneWidget,
            reason: 'Hamburger menu should appear on $route at width $width',
          );
          await tester.tap(menuBtn.first);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(
            errors,
            isEmpty,
            reason:
                'Drawer overflow on "$route" at width $width: ${errors.map((e) => e.exceptionAsString()).join('\n')}',
          );
        }
      }
    } finally {
      FlutterError.onError = oldHandler;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  }

  group('Desktop Window Resize Responsiveness & Zero-Overflow Tests', () {
    testWidgets('Mail (/home) renders with zero overflow across widths 360px - 1200px', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await verifyNoOverflowAtSizes(
          tester,
          '/home',
          folder: 'Inbox',
          testDrawerOnNarrow: true,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Casbox (/colab) renders with zero overflow across widths 360px - 1200px', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await verifyNoOverflowAtSizes(
          tester,
          '/colab',
          folder: 'Casbox',
          testDrawerOnNarrow: true,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Manage Labels, Help, Settings, Analytics, Storage, Manage Account render without overflow across widths 360px - 1200px', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await verifyNoOverflowAtSizes(tester, '/manage-labels');
        await verifyNoOverflowAtSizes(tester, '/help');
        await verifyNoOverflowAtSizes(tester, '/settings');
        await verifyNoOverflowAtSizes(tester, '/analytics');
        await verifyNoOverflowAtSizes(tester, '/storage');
        await verifyNoOverflowAtSizes(tester, '/manage-account');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
