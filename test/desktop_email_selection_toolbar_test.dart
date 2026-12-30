import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/widgets/email_tile.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/app_state_provider.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/features/inbox/presentation/email_list_screen.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _StubEmailNotifier extends EmailNotifier {
  _StubEmailNotifier(List<EmailModel> emails) {
    state = state.copyWith(emails: emails, isLoading: false);
  }

  @override
  void dispose() {
    clear();
    super.dispose();
  }
}

void main() {
  testWidgets(
    'Desktop EmailListScreen shows web-style selection bar with actions when emails are selected',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() async {
          await tester.binding.setSurfaceSize(null);
        });

        final sampleEmails = <EmailModel>[
          EmailModel(
            id: 'e1',
            senderName: 'Mail Delivery System',
            senderEmail: 'mailer-daemon@mail.bnxmail.com',
            recipient: 'user@bnxmail.com',
            subject: 'Undelivered Mail Returned to Sender',
            body: 'This is the mail system.',
            date: DateTime(2026, 12, 5, 12, 48),
            isRead: false,
            memberOfFolders: const {'Inbox'},
          ),
          EmailModel(
            id: 'e2',
            senderName: 'Ravi Kumar',
            senderEmail: 'ravi@bnxmail.com',
            recipient: 'user@bnxmail.com',
            subject: 'Uwjwbw',
            body: 'Kwjwiwnwn',
            date: DateTime(2026, 12, 3, 10, 0),
            isRead: true,
            memberOfFolders: const {'Inbox'},
          ),
        ];

        final router = GoRouter(
          initialLocation: '/home',
          routes: [
            GoRoute(
              path: '/home',
              builder: (_, _) => const Scaffold(body: EmailListScreen()),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeAccountProvider.overrideWithValue(
                const AccountModel(
                  id: 'u1',
                  name: 'Test User',
                  email: 'user@bnxmail.com',
                  avatarColor: Color(0xFF195BAC),
                  isActive: true,
                ),
              ),
              emailProvider.overrideWith((_) => _StubEmailNotifier(sampleEmails)),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        // Initially normal Inbox tabs are visible and selection bar is hidden
        expect(find.text('All'), findsOneWidget);
        expect(find.text('2 selected'), findsNothing);

        // Tap checkboxes on both rows
        final checkboxes = find.descendant(
          of: find.byType(EmailTile),
          matching: find.byIcon(Icons.check_box_outline_blank_rounded),
        );
        expect(checkboxes, findsNWidgets(2));

        await tester.tap(checkboxes.first);
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(EmailTile),
            matching: find.byIcon(Icons.check_box_outline_blank_rounded),
          ).first,
        );
        await tester.pumpAndSettle();

        // Selection bar matches web layout: "2 selected", close, Pin, Archive, Spam, Read/Unread, Delete, More
        expect(find.text('2 selected'), findsOneWidget);
        expect(find.byTooltip('Clear selection'), findsOneWidget);
        expect(find.byTooltip('Pin / Star'), findsOneWidget);
        expect(find.byTooltip('Archive'), findsOneWidget);
        expect(find.byTooltip('Report spam'), findsOneWidget);
        expect(find.byTooltip('Delete'), findsOneWidget);
        expect(find.byTooltip('More actions'), findsOneWidget);
        expect(find.text('All'), findsNothing);

        // Clear selection restores tabs
        await tester.tap(find.byTooltip('Clear selection'));
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsNothing);
        expect(find.text('All'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'Trash hides star icons, shows Restore/Delete forever hover actions, and Trash selection toolbar across desktop OSes',
    (tester) async {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        try {
          await tester.binding.setSurfaceSize(const Size(1280, 800));
          addTearDown(() async {
            await tester.binding.setSurfaceSize(null);
          });

          final trashEmails = <EmailModel>[
            EmailModel(
              id: 't1',
              senderName: 'ravinew2004',
              senderEmail: 'ravinew2004@bnxmail.com',
              recipient: 'user@bnxmail.com',
              subject: 'jece jhebc',
              body: 'erebcbejkjkcjkcek',
              date: DateTime(2026, 8, 12),
              isTrash: true,
              memberOfFolders: const {'Trash'},
            ),
            EmailModel(
              id: 't2',
              senderName: 'ravinew2004',
              senderEmail: 'ravinew2004@bnxmail.com',
              recipient: 'user@bnxmail.com',
              subject: 'HTML',
              body: 'ehdbjwhdjw',
              date: DateTime(2026, 8, 12),
              isTrash: true,
              memberOfFolders: const {'Trash'},
            ),
          ];

          final router = GoRouter(
            initialLocation: '/home',
            routes: [
              GoRoute(
                path: '/home',
                builder: (_, _) => const Scaffold(body: EmailListScreen()),
              ),
            ],
          );

          final container = ProviderContainer(
            overrides: [
              activeAccountProvider.overrideWithValue(
                const AccountModel(
                  id: 'u1',
                  name: 'Test User',
                  email: 'user@bnxmail.com',
                  avatarColor: Color(0xFF195BAC),
                  isActive: true,
                ),
              ),
              emailProvider.overrideWith((_) => _StubEmailNotifier(trashEmails)),
            ],
          );

          container.read(appUiProvider.notifier).selectFolder('Trash');

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp.router(routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();

          // Trash rows should NOT show star icons
          expect(find.byIcon(Icons.star_border_rounded), findsNothing);
          expect(find.byIcon(Icons.star_rounded), findsNothing);

          // Select both Trash rows -> Trash selection bar appears
          await tester.tap(
            find.descendant(
              of: find.byType(EmailTile),
              matching: find.byIcon(Icons.check_box_outline_blank_rounded),
            ).first,
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: find.byType(EmailTile),
              matching: find.byIcon(Icons.check_box_outline_blank_rounded),
            ).first,
          );
          await tester.pumpAndSettle();

          expect(find.text('2 selected'), findsOneWidget);
          expect(find.byTooltip('Restore'), findsOneWidget);
          expect(find.byTooltip('Mark as read'), findsOneWidget);
          expect(find.byTooltip('Delete forever'), findsOneWidget);
          expect(find.byTooltip('More actions'), findsOneWidget);

          // Hover over the first Trash row -> green Restore + Delete forever + Snooze
          final gesture = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await gesture.addPointer(location: Offset.zero);
          await gesture.moveTo(tester.getCenter(find.byType(EmailTile).first));
          await tester.pumpAndSettle();

          expect(find.byIcon(Icons.restore_rounded), findsNWidgets(2));
          expect(find.byIcon(Icons.delete_forever_rounded), findsNWidgets(2));
          expect(find.byTooltip('Delete forever'), findsNWidgets(2));
          expect(find.byTooltip('Snooze'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await gesture.moveTo(Offset.zero);
          await gesture.removePointer();
          await tester.pumpAndSettle(const Duration(seconds: 2));

          // Tapping Restore in the selection toolbar asks for confirmation first.
          await tester.tap(find.byTooltip('Restore').first);
          await tester.pumpAndSettle();
          expect(find.text('Restore 2 emails?'), findsOneWidget);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(find.text('2 selected'), findsOneWidget);

          // Tapping Delete forever in the selection toolbar asks for confirmation first.
          await tester.tap(find.byTooltip('Delete forever').first);
          await tester.pumpAndSettle();
          expect(find.text('Delete 2 emails permanently?'), findsOneWidget);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(find.text('2 selected'), findsOneWidget);
          container.dispose();
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      }
    },
  );
}
