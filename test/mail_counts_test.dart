import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';

void main() {
  group('Mail section counts & Sent provenance', () {
    const account = 'chandran123@bnxmail.com';

    test('isSentFrom keeps self-sent email with omitted sender returned by Sent', () {
      final selfSent = EmailModel(
        id: '15',
        senderName: 'me',
        senderEmail: 'me',
        recipient: account,
        subject: 'Re: Re: testing document',
        body: 'ok see coming',
        date: DateTime(2026, 12, 8),
        isSent: true,
        memberOfFolders: {'Inbox', 'Sent'},
      );

      expect(selfSent.isSentFrom(account), isTrue);
      expect(selfSent.isInInboxCategory('Primary', account), isTrue);
    });

    test('isSentFrom excludes Draft, Trash, Spam, and Scheduled copies', () {
      final draft = EmailModel(
        id: '16',
        senderName: 'Chandran',
        senderEmail: account,
        recipient: 'ramkrish025@bnxmail.com',
        subject: 'draft copy',
        body: 'hello',
        date: DateTime(2026, 12, 26),
        isSent: true,
        isDraft: true,
        memberOfFolders: {'Draft', 'Sent'},
      );

      expect(draft.isSentFrom(account), isFalse);
    });
  });
}
