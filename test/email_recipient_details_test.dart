import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/widgets/email_body.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/data/repositories/mail_repository.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _EmailFixture extends EmailNotifier {
  _EmailFixture(EmailModel message) {
    state = EmailState(emails: [message]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sender = AccountModel(
    id: 'sender',
    email: 'sender@example.com',
    name: 'Sender',
    avatarColor: Colors.blue,
    isActive: true,
  );
  final sent = EmailModel(
    id: '1501',
    senderName: sender.name,
    senderEmail: sender.email,
    recipient: 'to@example.com',
    subject: 'Recipient details',
    body: 'Hello',
    htmlBody: '<p>Hello</p>',
    date: DateTime(2026, 12, 21),
    memberOfFolders: {'Sent'},
    isSent: true,
  );

  Widget detailApp(EmailModel message) => ProviderScope(
    overrides: [
      activeAccountProvider.overrideWithValue(sender),
      emailProvider.overrideWith((ref) => _EmailFixture(message)),
    ],
    child: MaterialApp(
      home: Scaffold(body: EmailBody(emailId: message.id)),
    ),
  );

  test(
    'Mail send serializes To, CC and BCC as separate address lists',
    () async {
      final requests = <http.Request>[];
      await http.runWithClient(
        () => MailRepository.sendEmail(
          to: 'to@example.com',
          cc: '"Last, First" <cc-one@example.com>, cc-two@example.com',
          bcc: 'bcc-one@example.com; bcc-two@example.com',
          subject: 'Recipient details',
          content: 'Hello',
        ),
        () => MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        }),
      );

      expect(requests.single.url.path, '/api/mail/send');
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['to'], ['to@example.com']);
      expect(body['cc'], ['cc-one@example.com', 'cc-two@example.com']);
      expect(body['bcc'], ['bcc-one@example.com', 'bcc-two@example.com']);
    },
  );

  testWidgets('An open Sent details panel displays CC and BCC after hydration', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final detail = Completer<http.Response>();
    final requests = <http.Request>[];

    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          detailApp(sent.copyWith(ownerEmail: sender.email)),
        );
        await tester.pump();
        await tester.tap(find.text('to to@example.com'));
        await tester.pump();
        expect(find.text('cc:'), findsNothing);

        detail.complete(
          http.Response(
            jsonEncode({
              'data': {
                'id': sent.id,
                'to': [sent.recipient],
                'cc': <String>[],
                'ccList': [
                  {'address': 'cc-one@example.com'},
                  {'address': 'cc-two@example.com'},
                ],
                'bcc':
                    '"Last, First" <bcc-one@example.com>, Other <bcc-two@example.com>',
              },
            }),
            200,
          ),
        );
        await tester.pumpAndSettle();
      },
      () => MockClient((request) async {
        if (request.url.path == '/api/mail/email/${sent.id}') {
          requests.add(request);
          return detail.future;
        }
        return http.Response('{}', 200);
      }),
    );

    expect(requests.single.url.queryParameters['folder'], 'Sent');
    expect(find.text('cc:'), findsOneWidget);
    expect(find.text('cc-one@example.com, cc-two@example.com'), findsOneWidget);
    expect(find.text('bcc:'), findsOneWidget);
    expect(
      find.text('bcc-one@example.com, bcc-two@example.com'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Received details show CC and keep BCC private', (tester) async {
    final received = sent.copyWith(
      id: '1502',
      senderName: 'Another sender',
      senderEmail: 'another@example.com',
      recipient: sender.email,
      memberOfFolders: {'Inbox'},
      isSent: false,
      cc: 'cc@example.com',
      bcc: 'private@example.com',
    );

    await tester.pumpWidget(detailApp(received));
    await tester.pumpAndSettle();
    await tester.tap(find.text('to sender@example.com'));
    await tester.pumpAndSettle();

    expect(find.text('cc:'), findsOneWidget);
    expect(find.text('cc@example.com'), findsOneWidget);
    expect(find.text('bcc:'), findsNothing);
    expect(find.text('private@example.com'), findsNothing);
  });

  testWidgets('Missing optional recipient details leave Sent mail visible', (
    tester,
  ) async {
    final message = sent.copyWith(id: '1503');
    final requests = <http.Request>[];

    await http.runWithClient(
      () async {
        await tester.pumpWidget(detailApp(message));
        await tester.pumpAndSettle();
        await tester.tap(find.text('to to@example.com'));
        await tester.pumpAndSettle();
      },
      () => MockClient((request) async {
        requests.add(request);
        return http.Response('{}', 404);
      }),
    );

    expect(requests.single.url.path, '/api/mail/email/1503');
    expect(find.text('from:'), findsOneWidget);
    expect(find.text('cc:'), findsNothing);
    expect(find.text('bcc:'), findsNothing);
    expect(
      find.textContaining('This email is no longer available'),
      findsNothing,
    );
  });
}
