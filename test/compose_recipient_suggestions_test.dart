import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/core/utils/recipient_suggestions.dart';
import 'package:flutter_bnx_mail/core/widgets/compose_dialog.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/app_state_provider.dart';
import 'package:flutter_bnx_mail/data/colab_provider.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/data/settings_provider.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';

class _TestSettingsNotifier extends SettingsNotifier {
  _TestSettingsNotifier(super.ref);

  @override
  Future<void> loadAllSettings({
    bool force = false,
    String? expectedEmail,
  }) async {}
}

class _TestConnectionsNotifier extends CasboxConnectionsNotifier {
  _TestConnectionsNotifier(List<Map<String, dynamic>> initial) {
    state = initial;
  }

  @override
  Future<void> fetchConnections([String? userEmail, bool force = false]) async {}
}

void main() {
  final sampleEmails = <EmailModel>[
    EmailModel(
      id: 'inbox-1',
      senderName: 'Ravi Kumar',
      senderEmail: 'connectwithravi2004@gmail.com',
      recipient: 'chandran123@bnxmail.com',
      subject: 'Project update',
      body: 'Hello',
      date: DateTime(2026, 12, 3, 10, 0),
      memberOfFolders: {'Inbox'},
    ),
    EmailModel(
      id: 'inbox-2',
      senderName: 'beta',
      senderEmail: 'beta@beta-softnet.com',
      recipient: 'chandran123@bnxmail.com',
      subject: 'Verification',
      body: 'Code',
      date: DateTime(2026, 12, 2, 10, 0),
      memberOfFolders: {'Inbox'},
    ),
    EmailModel(
      id: 'inbox-3',
      senderName: 'Mail Delivery System',
      senderEmail: 'mailer-daemon@mail.btctech.shop',
      recipient: 'chandran123@bnxmail.com',
      subject: 'Undelivered Mail',
      body: 'Bounce',
      date: DateTime(2026, 12, 1, 10, 0),
      memberOfFolders: {'Inbox'},
    ),
    EmailModel(
      id: 'sent-1',
      senderName: 'chandran123',
      senderEmail: 'chandran123@bnxmail.com',
      recipient: 'ravinew2004bnxmail.com@missing_domain, Ops <ops@bnxmail.com>',
      subject: 'Follow up',
      body: 'Sent body',
      date: DateTime(2026, 11, 28, 10, 0),
      isSent: true,
      memberOfFolders: {'Sent'},
    ),
    EmailModel(
      id: 'inbox-4',
      senderName: 'Ravi K',
      senderEmail: 'ravinew2004@bnxmail.com',
      recipient: 'chandran123@bnxmail.com',
      subject: 'Re: okay',
      body: 'Reply',
      date: DateTime(2026, 11, 25, 10, 0),
      memberOfFolders: {'Inbox'},
    ),
  ];

  final sampleConnections = <Map<String, dynamic>>[
    {
      'email': 'itsokletssee123@bnxmail.com',
      'name': 'Ravi Kumar C',
      'status': 'CONNECTED',
    },
  ];

  group('collectRecipientSuggestions', () {
    test('collects dynamic suggestions from Inbox, Sent, and Contacts with initials & badges', () {
      final results = collectRecipientSuggestions(
        query: 'rav',
        emails: sampleEmails,
        connections: sampleConnections,
        currentUserEmail: 'chandran123@bnxmail.com',
      );

      final byEmail = {for (final r in results) r.email: r};
      expect(
        byEmail.keys,
        containsAll(<String>[
          'connectwithravi2004@gmail.com',
          'ravinew2004@bnxmail.com',
          'ravinew2004bnxmail.com@missing_domain',
          'itsokletssee123@bnxmail.com',
        ]),
      );
      expect(byEmail.containsKey('chandran123@bnxmail.com'), isFalse);
      expect(byEmail['connectwithravi2004@gmail.com']!.source, 'Inbox');
      expect(byEmail['connectwithravi2004@gmail.com']!.initials, 'RK');
      expect(byEmail['ravinew2004bnxmail.com@missing_domain']!.source, 'Sent');
      expect(byEmail['itsokletssee123@bnxmail.com']!.source, 'Contact');

      final cResults = collectRecipientSuggestions(
        query: 'c',
        emails: sampleEmails,
        connections: sampleConnections,
        currentUserEmail: 'chandran123@bnxmail.com',
      );
      final cByEmail = {for (final r in cResults) r.email: r};
      expect(cByEmail['beta@beta-softnet.com']!.initials, 'B');
      expect(cByEmail['mailer-daemon@mail.btctech.shop']!.initials, 'MD');
      expect(cByEmail['ops@bnxmail.com']!.source, 'Sent');
      expect(cByEmail['ops@bnxmail.com']!.displayName, 'Ops');
    });

    test('excludes already selected emails and returns empty on blank query', () {
      expect(
        collectRecipientSuggestions(
          query: '   ',
          emails: sampleEmails,
          connections: sampleConnections,
        ),
        isEmpty,
      );

      final filtered = collectRecipientSuggestions(
        query: 'rav',
        emails: sampleEmails,
        connections: sampleConnections,
        currentUserEmail: 'chandran123@bnxmail.com',
        excludeEmails: {'connectwithravi2004@gmail.com'},
      );
      expect(
        filtered.any((r) => r.email == 'connectwithravi2004@gmail.com'),
        isFalse,
      );
      expect(filtered.any((r) => r.email == 'ravinew2004@bnxmail.com'), isTrue);
    });

    test('offers Add "<email>" New suggestion when typed email is not in existing mails', () {
      final results = collectRecipientSuggestions(
        query: 'cravi667@gmail.com',
        emails: const [],
        connections: const [],
        currentUserEmail: 'ramaniteam123@bnxmail.com',
      );
      expect(results, hasLength(1));
      expect(results.first.isNewEntry, isTrue);
      expect(results.first.email, 'cravi667@gmail.com');
      expect(results.first.displayName, 'Add "cravi667@gmail.com"');
      expect(results.first.source, 'New');
    });
  });

  group('ComposeDialog recipient autocomplete UI', () {
    testWidgets('shows dynamic email suggestions, inserts chip on tap, and supports Cc/Bcc & removal', (tester) async {
      tester.view.physicalSize = const Size(1100, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final uiNotifier = AppUiNotifier()
        ..setComposeStatus(ComposeStatus.normal);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appUiProvider.overrideWith((_) => uiNotifier),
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
            casboxConnectionsProvider.overrideWith(
              (_) => _TestConnectionsNotifier(sampleConnections),
            ),
            settingsProvider.overrideWith((ref) => _TestSettingsNotifier(ref)),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: ComposeDialog(),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Focus To field and type 'rav'
      final toField = find.widgetWithText(TextField, 'Recipients');
      await tester.tap(toField);
      await tester.enterText(toField, 'rav');
      await tester.pump();

      expect(find.text('Ravi Kumar'), findsOneWidget);
      expect(find.text('connectwithravi2004@gmail.com'), findsOneWidget);
      expect(find.text('Ravi Kumar C'), findsOneWidget);
      expect(find.text('itsokletssee123@bnxmail.com'), findsOneWidget);
      expect(find.text('Inbox'), findsWidgets);
      expect(find.text('Sent'), findsOneWidget);
      expect(find.text('Contact'), findsOneWidget);

      // Select suggestion -> becomes a chip and clears dropdown
      await tester.tap(find.text('connectwithravi2004@gmail.com'));
      await tester.pump();

      expect(find.text('connectwithravi2004@gmail.com'), findsOneWidget);
      expect(find.text('Ravi Kumar C'), findsNothing);
      expect(uiNotifier.state.composeTo, 'connectwithravi2004@gmail.com');

      // Type 'beta' after the chip -> shows beta suggestion
      final inlineFieldAfterChip = find.byType(TextField).first;
      await tester.enterText(inlineFieldAfterChip, 'beta');
      await tester.pump();
      expect(find.text('beta@beta-softnet.com'), findsOneWidget);
      await tester.tap(find.text('beta@beta-softnet.com'));
      await tester.pump();

      expect(
        uiNotifier.state.composeTo,
        'connectwithravi2004@gmail.com, beta@beta-softnet.com',
      );

      // Remove first chip via its close icon
      await tester.tap(find.byTooltip('Remove connectwithravi2004@gmail.com'));
      await tester.pump();
      expect(find.text('connectwithravi2004@gmail.com'), findsNothing);
      expect(find.text('beta@beta-softnet.com'), findsOneWidget);
      expect(uiNotifier.state.composeTo, 'beta@beta-softnet.com');

      // Toggle Cc/Bcc and verify Cc/Bcc hints & autocomplete work too
      await tester.tap(find.text('Cc  Bcc'));
      await tester.pump();
      expect(find.text('Cc:'), findsOneWidget);
      expect(find.text('Bcc:'), findsOneWidget);
      expect(find.text('carboncopy@example.com'), findsOneWidget);
      expect(find.text('blindcopy@example.com'), findsOneWidget);

      final ccField = find.widgetWithText(TextField, 'carboncopy@example.com');
      await tester.tap(ccField);
      await tester.enterText(ccField, 'ops');
      await tester.pump();
      expect(find.text('ops@bnxmail.com'), findsOneWidget);

      // Typing a brand-new email also shows Add "<email>" with New pill
      await tester.enterText(ccField, 'cravi667@gmail.com');
      await tester.pump();
      expect(find.text('Add "cravi667@gmail.com"'), findsOneWidget);
      expect(find.text('New'), findsOneWidget);
      await tester.tap(find.text('Add "cravi667@gmail.com"'));
      await tester.pump();
      expect(find.text('cravi667@gmail.com'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets('desktop Compose shows inline TEMPLATES, SIGNATURES, and Enter link popovers cleanly', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      try {
        final uiNotifier = AppUiNotifier()
          ..setComposeStatus(ComposeStatus.normal);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appUiProvider.overrideWith((_) => uiNotifier),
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
              casboxConnectionsProvider.overrideWith(
                (_) => _TestConnectionsNotifier(sampleConnections),
              ),
              settingsProvider.overrideWith((ref) => _TestSettingsNotifier(ref)),
            ],
            child: MaterialApp(
              theme: ThemeData(platform: TargetPlatform.macOS),
              home: const Scaffold(
                body: ComposeDialog(),
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // 1. Signatures popover when none configured
        await tester.tap(find.byTooltip('Signature'));
        await tester.pump();
        expect(find.text('SIGNATURES'), findsOneWidget);
        expect(find.text('No signatures configured'), findsOneWidget);

        // 2. Templates popover opens and applies template on tap
        await tester.tap(find.byTooltip('Templates'));
        await tester.pump();
        expect(find.text('TEMPLATES'), findsOneWidget);
        expect(find.text('SIGNATURES'), findsNothing);
        expect(find.text('Meeting Request'), findsOneWidget);
        expect(find.text('Follow-Up Discussion'), findsOneWidget);
        await tester.tap(find.text('Meeting Request'));
        await tester.pump();
        expect(find.text('TEMPLATES'), findsNothing);
        expect(uiNotifier.state.composeSubject, contains('Meeting Request'));

        // 3. Inline Link popover opens above formatting toolbar and saves URL
        await tester.tap(find.byTooltip('Link'));
        await tester.pump();
        expect(find.text('Enter link:'), findsOneWidget);
        expect(find.text('Save'), findsOneWidget);
        final linkInput = find.widgetWithText(TextField, 'https://...');
        await tester.enterText(linkInput, 'https://bnxmail.com');
        await tester.tap(find.text('Save'));
        await tester.pump();
        expect(find.text('Enter link:'), findsNothing);
        expect(uiNotifier.state.composeBody, contains('[https://bnxmail.com]'));

        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
