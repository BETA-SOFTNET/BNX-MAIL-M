import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:bit_tool_module/bit_tool_module.dart';
import 'package:flutter_bnx_mail/core/router/router.dart';
import 'package:flutter_bnx_mail/core/widgets/sidebar.dart';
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
    bool verifyIconSidebarOnResize = false,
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
        await tester.pump(const Duration(milliseconds: 250));

        if (folder != null) {
          final element = tester.element(find.byType(Scaffold).first);
          ProviderScope.containerOf(element).read(appUiProvider.notifier).selectFolder(folder);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
        }

        expect(
          errors,
          isEmpty,
          reason:
              'Overflow or layout error on route "$route" at width $width: ${errors.map((e) => e.exceptionAsString()).join('\n')}',
        );

        if (verifyIconSidebarOnResize) {
          // Sidebar must always stay rendered (never completely closed)
          final sidebarFinder = find.byType(Sidebar);
          expect(sidebarFinder, findsOneWidget);
          final sidebarSize = tester.getSize(sidebarFinder);
          if (width < 840) {
            expect(
              sidebarSize.width,
              equals(68.0),
              reason: 'Sidebar should collapse to 68px icon rail at width $width',
            );
            // Text labels should be hidden in icon-only mode
            expect(find.descendant(of: sidebarFinder, matching: find.text('Inbox')), findsNothing);
            // Storage percentage text should still appear below cloud icon
            expect(find.descendant(of: sidebarFinder, matching: find.text('0.0%')), findsOneWidget);
          } else {
            expect(sidebarSize.width, greaterThanOrEqualTo(220.0));
          }
        }
      }
    } finally {
      FlutterError.onError = oldHandler;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  }

  group('Desktop Window Resize, Icon Sidebar & Zero-Overflow Tests', () {
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      testWidgets('${platform.name}: Mail (/home) keeps icon sidebar on resize with zero overflow', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          await verifyNoOverflowAtSizes(
            tester,
            '/home',
            folder: 'Inbox',
            verifyIconSidebarOnResize: true,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

      testWidgets('${platform.name}: Casbox (/colab) keeps icon sidebar on resize with zero overflow', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          await verifyNoOverflowAtSizes(
            tester,
            '/colab',
            folder: 'Casbox',
            verifyIconSidebarOnResize: true,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    testWidgets('Sidebar sections follow exact order (Snoozed below Trash, Important under Less)', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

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
            ],
            child: MaterialApp.router(routerConfig: goRouter),
          ),
        );

        goRouter.go('/home');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        final sidebar = find.byType(Sidebar);
        double yOf(String label) => tester.getTopLeft(
          find.descendant(of: sidebar, matching: find.text(label)),
        ).dy;

        // Primary order: Inbox < Starred < Sent < Draft < Trash < Snoozed < More
        expect(yOf('Inbox'), lessThan(yOf('Starred')));
        expect(yOf('Starred'), lessThan(yOf('Sent')));
        expect(yOf('Sent'), lessThan(yOf('Draft')));
        expect(yOf('Draft'), lessThan(yOf('Trash')));
        expect(yOf('Trash'), lessThan(yOf('Snoozed')));
        expect(yOf('Snoozed'), lessThan(yOf('More')));

        // Expand More -> Less and check secondary items order
        await tester.tap(find.descendant(of: sidebar, matching: find.text('More')));
        await tester.pump();

        expect(yOf('Less'), lessThan(yOf('Scheduled')));
        expect(yOf('Scheduled'), lessThan(yOf('Important')));
        expect(yOf('Important'), lessThan(yOf('Spam')));
        expect(yOf('Spam'), lessThan(yOf('All Mail')));
        expect(yOf('All Mail'), lessThan(yOf('Archive')));
        expect(yOf('Archive'), lessThan(yOf('Unread')));
        expect(yOf('Unread'), lessThan(yOf('Templates')));
        expect(yOf('Templates'), lessThan(yOf('Subscriptions')));
        expect(yOf('Subscriptions'), lessThan(yOf('Manage Labels')));
        expect(yOf('Manage Labels'), lessThan(yOf('Analytics')));
        expect(yOf('Analytics'), lessThan(yOf('Mail Backup')));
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

    testWidgets('All Mail keeps icon sidebar and zero overflow across macOS, Windows, Linux widths 360px - 1200px', (tester) async {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        try {
          await verifyNoOverflowAtSizes(
            tester,
            '/home',
            folder: 'All Mail',
            verifyIconSidebarOnResize: true,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      }
    });

    testWidgets('Web-style centered header, compact top-right icons, and All Mail right-aligned filter toolbar work interactively', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        tester.view.physicalSize = const Size(1200, 720);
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
            ],
            child: MaterialApp.router(routerConfig: goRouter),
          ),
        );

        goRouter.go('/home');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        final sidebar = find.byType(Sidebar);
        await tester.tap(find.descendant(of: sidebar, matching: find.text('More')));
        await tester.pump();
        await tester.tap(find.descendant(of: sidebar, matching: find.text('All Mail')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        // Top blue header: Mail | Casbox is centered (~600px on 1200px window)
        final mailCenter = tester.getCenter(find.text('Mail')).dx;
        final casboxCenter = tester.getCenter(find.text('Casbox')).dx;
        final switcherCenter = (mailCenter + casboxCenter) / 2;
        expect((switcherCenter - 600.0).abs(), lessThan(40.0));

        // Top-right Search icon opens inline search pill inside the 58px header
        expect(find.text('Search mail... All Mail...'), findsNothing);
        await tester.tap(find.byTooltip('Search'));
        await tester.pump();
        expect(find.text('Search mail... All Mail...'), findsOneWidget);
        expect(
          tester.getCenter(find.text('Search mail... All Mail...')).dy,
          lessThan(58.0),
        );
        expect(find.byTooltip('Filter by date'), findsOneWidget);
        expect(find.byTooltip('Close search'), findsOneWidget);

        // All Mail toolbar: ALL MAIL (2) on left; From, To, Date, More Filters on right
        expect(find.text('ALL MAIL (2)'), findsOneWidget);
        expect(find.text('From'), findsOneWidget);
        expect(find.text('To'), findsOneWidget);
        expect(find.text('Date'), findsOneWidget);
        expect(find.text('More Filters'), findsOneWidget);

        final allMailX = tester.getTopLeft(find.text('ALL MAIL (2)')).dx;
        final fromX = tester.getTopLeft(find.text('From')).dx;
        final toX = tester.getTopLeft(find.text('To')).dx;
        final dateX = tester.getTopLeft(find.text('Date')).dx;
        final moreX = tester.getTopLeft(find.text('More Filters')).dx;
        expect(fromX, greaterThan(allMailX));
        expect(toX, greaterThan(fromX));
        expect(dateX, greaterThan(toX));
        expect(moreX, greaterThan(dateX));

        // 1. From popover: Filter by sender input
        await tester.tap(find.text('From'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Filter by sender'), findsOneWidget);
        expect(find.text('Sender name or email...'), findsOneWidget);
        await tester.enterText(find.byType(TextField).last, 'chandran');
        await tester.pump();
        expect(find.text('ALL MAIL (1)'), findsOneWidget);
        await tester.tapAt(const Offset(40, 40));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // 2. To popover: Filter by recipient input
        await tester.tap(find.text('To'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Filter by recipient'), findsOneWidget);
        expect(find.text('Recipient name or email...'), findsOneWidget);
        await tester.tapAt(const Offset(40, 40));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // 3. Date popover: Filter by date radio options
        await tester.tap(find.text('Date'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Filter by date'), findsOneWidget);
        expect(find.text('Any time'), findsOneWidget);
        expect(find.text('Today'), findsOneWidget);
        expect(find.text('Yesterday'), findsAtLeastNWidgets(1));
        expect(find.text('Last 7 days'), findsOneWidget);
        expect(find.text('Last 30 days'), findsOneWidget);
        expect(find.text('This month'), findsOneWidget);
        expect(find.text('Custom date range'), findsOneWidget);
        await tester.tap(find.text('Any time'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // 4. More Filters popover: Starred, Has attachment, MESSAGE STATUS dropdown
        await tester.tap(find.text('More Filters'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('More filters'), findsOneWidget);
        expect(find.text('Starred messages only'), findsOneWidget);
        expect(find.text('Has attachment'), findsOneWidget);
        expect(find.text('MESSAGE STATUS'), findsOneWidget);
        expect(find.text('All Messages'), findsOneWidget);
        await tester.tap(find.text('All Messages'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Unread only'), findsOneWidget);
        expect(find.text('Read only'), findsOneWidget);
        await tester.tap(find.text('Unread only').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('More Filters (1)'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Host app integrates BitToolRightUtilityRail cleanly and avoids overflow at 1200px and 360px', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final List<FlutterErrorDetails> errors = [];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = (details) => errors.add(details);

      try {
        tester.view.physicalSize = const Size(1200, 720);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              bitToolTokenProvider.overrideWith(
                (ref) => () async => 'host-test-token',
              ),
              activeAccountProvider.overrideWithValue(
                const AccountModel(
                  id: 'acc_28',
                  name: 'Ravi Kumar C',
                  email: 'ravinew2004@bnxmail.com',
                  avatarColor: Color(0xFF195BAC),
                  isActive: true,
                ),
              ),
              emailListProvider.overrideWithValue(sampleEmails),
            ],
            child: MaterialApp.router(routerConfig: goRouter),
          ),
        );

        goRouter.go('/home');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Open Bit Tool Rail from top-right header button
        await tester.tap(find.byTooltip('Toggle Bit Tool Rail'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(BitToolRightUtilityRail), findsOneWidget);
        expect(find.text('BNXmail'), findsWidgets);

        // Switch across Bit Tool API-backed panels
        for (final pair in [
          ('Calculator', 'CALCULATOR'),
          ('Calendar', 'CALENDAR'),
          ('Contacts', 'Global Contacts'),
          ('Notes', 'NOTES'),
          ('Keyboard', 'KEYBOARD'),
        ]) {
          await tester.tap(find.byTooltip(pair.$1));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(find.text(pair.$2), findsOneWidget);
        }

        // Verify responsive overlay on narrow 360px window without overflow
        tester.view.physicalSize = const Size(360, 720);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(errors, isEmpty);
      } finally {
        FlutterError.onError = oldHandler;
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Desktop Customize Tabs strip is shown in Inbox alone; other sections show only section name header', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        tester.view.physicalSize = const Size(1200, 720);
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
            ],
            child: MaterialApp.router(routerConfig: goRouter),
          ),
        );

        goRouter.go('/home');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // 1. Inbox shows Customize tabs icon and tab strip (All, Important, Promotions, Social)
        expect(find.byTooltip('Customize tabs'), findsOneWidget);
        expect(find.text('All'), findsOneWidget);
        expect(find.text('Promotions'), findsOneWidget);
        expect(find.text('Social'), findsOneWidget);

        // Tapping a category tab inside Inbox keeps the strip visible
        await tester.tap(find.text('Promotions'));
        await tester.pump();
        expect(find.byTooltip('Customize tabs'), findsOneWidget);
        expect(find.text('Promotions'), findsOneWidget);

        final sidebar = find.byType(Sidebar);

        // 2. Switching to Starred hides the Customize strip and shows section name + count
        await tester.tap(find.descendant(of: sidebar, matching: find.text('Starred')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byTooltip('Customize tabs'), findsNothing);
        expect(find.text('Promotions'), findsNothing);
        expect(find.byTooltip('Refresh Starred'), findsOneWidget);
        expect(find.text('(1)'), findsOneWidget);

        // 3. Switching to Sent hides the Customize strip and shows section name
        await tester.tap(find.descendant(of: sidebar, matching: find.text('Sent')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byTooltip('Customize tabs'), findsNothing);
        expect(find.byTooltip('Refresh Sent'), findsOneWidget);

        // 4. Switching back to Inbox restores the Customize tabs strip and resets to All
        await tester.tap(find.descendant(of: sidebar, matching: find.text('Inbox')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byTooltip('Customize tabs'), findsOneWidget);
        expect(find.text('Promotions'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Custom Label view renders label pill header, filter toolbar, and row badge without overflow', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final List<FlutterErrorDetails> errors = [];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = (details) => errors.add(details);

      try {
        tester.view.physicalSize = const Size(1200, 720);
        tester.view.devicePixelRatio = 1.0;

        final labeledEmails = [
          EmailModel(
            id: '201',
            senderName: 'Ravi Kumar',
            senderEmail: 'ravi@bnxmail.com',
            recipient: 'chandran123@bnxmail.com',
            subject: 'test all inboxes',
            body: 'wjhbdjhwebdfhj',
            date: DateTime(2026, 8, 12, 10, 0),
            isRead: false,
            labels: const ['new for chandran'],
            memberOfFolders: const {'Inbox'},
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeAccountProvider.overrideWithValue(
                const AccountModel(
                  id: '1',
                  name: 'chandran123',
                  email: 'chandran123@bnxmail.com',
                  avatarColor: Color(0xFF195BAC),
                  isActive: true,
                ),
              ),
              emailListProvider.overrideWithValue(labeledEmails),
            ],
            child: MaterialApp.router(routerConfig: goRouter),
          ),
        );

        goRouter.go('/home');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        final element = tester.element(find.byType(Sidebar));
        ProviderScope.containerOf(element)
            .read(appUiProvider.notifier)
            .selectLabel('new for chandran');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // Label header bar pill + From/To/Date/More Filters + row badge
        expect(find.text('NEW FOR CHANDRAN (1)'), findsOneWidget);
        expect(find.text('NEW FOR CHANDRAN'), findsOneWidget);
        expect(find.text('From'), findsOneWidget);
        expect(find.text('To'), findsOneWidget);
        expect(find.text('Date'), findsOneWidget);
        expect(find.text('More Filters'), findsOneWidget);

        // Narrow resize check (520px) stays overflow-free
        tester.view.physicalSize = const Size(520, 720);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        // Flush any background debounce timers before test finishes
        await tester.pump(const Duration(seconds: 2));
        expect(errors, isEmpty);
      } finally {
        FlutterError.onError = oldHandler;
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Desktop Compose dialog renders Mail/Casbox web layout, maximize/restore, and footers without overflow', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final List<FlutterErrorDetails> errors = [];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = (details) => errors.add(details);

      try {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeAccountProvider.overrideWithValue(
                const AccountModel(
                  id: '1',
                  name: 'chandran123',
                  email: 'chandran123@bnxmail.com',
                  avatarColor: Color(0xFF195BAC),
                  isActive: true,
                ),
              ),
              emailListProvider.overrideWithValue(sampleEmails),
            ],
            child: MaterialApp.router(routerConfig: goRouter),
          ),
        );

        goRouter.go('/home');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Open Compose dialog from top header button
        await tester.tap(find.text('Compose'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Send Email'), findsOneWidget);
        expect(find.text('Recipients'), findsOneWidget);
        expect(find.text('Cc  Bcc'), findsOneWidget);
        expect(find.byTooltip('Minimize'), findsOneWidget);
        expect(find.byTooltip('Maximize'), findsOneWidget);
        expect(find.byTooltip('Close'), findsOneWidget);

        // Maximize shows wide labels (Signature, Templates, Discard)
        await tester.tap(find.byTooltip('Maximize'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byTooltip('Restore'), findsOneWidget);
        expect(find.text('Signature'), findsOneWidget);
        expect(find.text('Templates'), findsOneWidget);
        expect(find.text('Discard'), findsOneWidget);

        // Switch to Casbox tab inside Compose dialog
        await tester.tap(find.text('Casbox').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          find.text('Chat / Casbox Recipient (Email or Username)'),
          findsOneWidget,
        );
        expect(find.text('Send'), findsOneWidget);

        // Restore back to normal floating dialog & verify no overflow at narrow desktop width
        await tester.tap(find.byTooltip('Restore'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        tester.view.physicalSize = const Size(620, 720);
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        expect(errors, isEmpty);
      } finally {
        FlutterError.onError = oldHandler;
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('ManageAccountScreen collapses left sidebar into short icons on resize and avoids Team & Sub-IDs overflow', (tester) async {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        final List<FlutterErrorDetails> errors = [];
        final oldHandler = FlutterError.onError;
        FlutterError.onError = (details) => errors.add(details);

        try {
          tester.view.physicalSize = const Size(1200, 800);
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                activeAccountProvider.overrideWithValue(
                  const AccountModel(
                    id: '1',
                    name: 'ravi kumar',
                    email: 'ravinew2004@bnxmail.com',
                    avatarColor: Color(0xFF195BAC),
                    isActive: true,
                  ),
                ),
              ],
              child: MaterialApp.router(routerConfig: goRouter),
            ),
          );

          goRouter.go('/manage-account');
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          // Expanded desktop sidebar shows full text labels at 1200px
          expect(find.text('Team & Sub-IDs'), findsWidgets);
          expect(find.text('Sign out'), findsOneWidget);

          // Select Team & Sub-IDs tab
          await tester.tap(find.text('Team & Sub-IDs').first);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
          expect(find.text('Create Sub-ID'), findsOneWidget);

          // Resize down across 760px (screenshot width) and 480px:
          // Sidebar collapses to short icons (tooltip present, full 'Sign out' label hidden)
          for (final w in [760.0, 480.0]) {
            tester.view.physicalSize = Size(w, 800);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 200));
            expect(find.byTooltip('Team & Sub-IDs'), findsOneWidget);
            expect(find.byTooltip('Sign out'), findsOneWidget);
            expect(find.text('Sign out'), findsNothing);
            expect(find.text('Create Sub-ID'), findsOneWidget);
          }

          await tester.pump(const Duration(seconds: 1));
          expect(errors, isEmpty);
        } finally {
          FlutterError.onError = oldHandler;
          debugDefaultTargetPlatformOverride = null;
        }
      }
    });
  });
}
