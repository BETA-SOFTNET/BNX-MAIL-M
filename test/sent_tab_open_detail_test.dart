import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/core/widgets/email_body.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/data/subscription_provider.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';

class _TestEmailNotifier extends EmailNotifier {
  _TestEmailNotifier(List<EmailModel> initial) : super() {
    state = EmailState(emails: initial);
  }
}

class _TestAccountsNotifier extends AccountsNotifier {
  _TestAccountsNotifier(AccountModel acc) : super() {
    state = [acc];
  }
}

class _TestSubscriptionNotifier extends SubscriptionNotifier {
  _TestSubscriptionNotifier(super.ref);
  @override
  Future<void> loadBlockedContacts({bool force = false}) async {}
}

void main() {
  testWidgets(
    'Opening Sent mail with same numeric UID as newer Inbox mail opens the Sent mail',
    (tester) async {
      const account = AccountModel(
        id: 'ravinew2004@bnxmail.com',
        name: 'Ravi',
        email: 'ravinew2004@bnxmail.com',
        avatarColor: Colors.blue,
        isActive: true,
      );

      // Newer Inbox message and older Sent message share the EXACT same IMAP UID "42"
      final inboxMail = EmailModel(
        id: '42',
        senderName: 'Bit Tool',
        senderEmail: 'calendar@bnxmail.com',
        recipient: 'ravinew2004@bnxmail.com',
        subject: 'Reminder: uwjwhwbwbb',
        body: 'In 5 hours: uwjwhwbwbb',
        htmlBody: '<p>In 5 hours: uwjwhwbwbb</p>',
        date: DateTime(2026, 12, 26, 0, 30),
        isSent: false,
        memberOfFolders: {'Inbox'},
      );

      final sentMail = EmailModel(
        id: '42',
        senderName: 'Ravi',
        senderEmail: 'ravinew2004@bnxmail.com',
        recipient: 'connectwithravi2004@gmail.com',
        subject: 'okay see',
        body: 'khckfkgxkgx',
        htmlBody: '<p>khckfkgxkgx</p>',
        date: DateTime(2026, 12, 25, 19, 37),
        isSent: true,
        memberOfFolders: {'Sent'},
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountsProvider.overrideWith(
              (_) => _TestAccountsNotifier(account),
            ),
            emailProvider.overrideWith(
              (_) => _TestEmailNotifier([inboxMail, sentMail]),
            ),
            subscriptionProvider.overrideWith(
              (ref) => _TestSubscriptionNotifier(ref),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: EmailBody(
                emailId: '42',
                navigation: EmailDetailNavigation(
                  folder: 'Sent',
                  messages: [(id: '42', ownerEmail: null)],
                  index: 0,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
          .where((s) => s.trim().isNotEmpty)
          .toList();
      // ignore: avoid_print
      print('RENDERED TEXTS: $texts');

      expect(find.textContaining('okay see'), findsWidgets);
      expect(find.textContaining('Reminder: uwjwhwbwbb'), findsNothing);
    },
  );
}
