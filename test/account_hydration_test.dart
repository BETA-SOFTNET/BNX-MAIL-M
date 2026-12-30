import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/core/network/session_coordinator.dart';
import 'package:flutter_bnx_mail/core/network/token_service.dart';
import 'package:flutter_bnx_mail/data/account_hydration_coordinator.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/account_scoped_selector.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/account_test_support.dart';

class _MailboxAdapter implements HttpClientAdapter {
  _MailboxAdapter(this.response);
  final FutureOr<Object> Function(RequestOptions) response;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(await response(options)),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

EmailModel _email(int id, {bool spam = false, String? messageId}) => EmailModel(
  id: '$id',
  senderName: 'Sender',
  senderEmail: 'sender@example.test',
  recipient: 'a@example.test',
  subject: 'Message $id',
  body: '',
  date: DateTime.utc(2026, 1, 1).add(Duration(seconds: id)),
  ownerEmail: 'a@example.test',
  isSpam: spam,
  messageId: messageId,
  memberOfFolders: const {'Important'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manager = AccountSessionManager.instance;

  setUp(() async {
    installAccountStorage();
    await TokenService.clearAll();
    await seedAccount('a@example.test', 'mail-a');
    await seedAccount('b@example.test', 'mail-b');
    final original = ApiClient.dio.httpClientAdapter;
    addTearDown(() {
      manager.reset();
      ApiClient.dio.httpClientAdapter = original;
    });
  });

  test(
    'coalesces activation hydration and replaces scoped state on switch',
    () async {
      final adapter = _MailboxAdapter((request) {
        final email = request.extra['_requestAccount'] as String;
        if (request.path == '/api/users/me') {
          return {
            'data': {'email': email},
          };
        }
        if (request.path == '/api/users/settings') {
          return {
            'data': {'email': email},
          };
        }
        if (request.path == '/api/mail/labels' ||
            request.uri.path == '/api/mail/labels') {
          return {'data': []};
        }
        if (request.uri.path == '/api/mail/inbox') {
          return {
            'data': [
              {
                'uid': '1',
                'to': email,
                'from': 'sender@example.test',
                'subject': email,
              },
            ],
          };
        }
        return {'data': []};
      });
      ApiClient.dio.httpClientAdapter = adapter;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final accounts = container.read(accountsProvider.notifier);
      final hydration = container.read(accountHydrationProvider);
      for (final owner in ['a@example.test', 'b@example.test']) {
        await accounts.switchAccount(owner);
        final session = manager.activeSession!;
        final first = hydration.hydrate(session, accounts);
        expect(hydration.hydrate(session, accounts), same(first));
        await first;
        expect(
          container.read(emailProvider).emails.map((mail) => mail.ownerEmail),
          everyElement(owner),
        );
        expect(
          adapter.requests.where(
            (req) =>
                req.extra['_requestAccount'] == owner &&
                req.uri.path == '/api/chat/invitations',
          ),
          hasLength(1),
        );
      }
    },
  );

  test(
    'cancelled Important refresh preserves previously rendered rows',
    () async {
      final started = Completer<void>();
      final oldResponse = Completer<Object>();
      final adapter = _MailboxAdapter((request) {
        if (request.path == '/api/mail/important' && started.isCompleted) {
          return oldResponse.future;
        }
        started.complete();
        return {
          'data': [
            for (var id = 0; id < 30; id++)
              {
                'uid': '$id',
                'from': 'sender@example.test',
                'to': 'a@example.test',
                'subject': 'Message $id',
                'date': DateTime.utc(2026, 1, 1, 0, 0, id).toIso8601String(),
              },
          ],
        };
      });
      ApiClient.dio.httpClientAdapter = adapter;
      await manager.switchAccount('a@example.test');
      final mailbox = EmailNotifier(owner: manager.activeSession);
      addTearDown(mailbox.dispose);
      await mailbox.forceRefreshFolder('Important');
      expect(mailbox.state.emails, hasLength(30));
      final first = mailbox.forceRefreshFolder('Important');
      final second = mailbox.forceRefreshFolder('Important');
      await first;
      expect(mailbox.state.emails, hasLength(30));
      oldResponse.complete({'data': []});
      await second;
    },
  );

  test(
    'the same selector counts eligible messages, duplicates and page ranges',
    () {
      final input = [
        for (var id = 0; id < 29; id++) _email(id),
        _email(29, messageId: 'shared-message'),
        _email(30, messageId: 'shared-message'),
        _email(31, spam: true),
        _email(32, spam: true),
      ];
      final eligible = input.where(
        (mail) => !AccountScopedSelector.isSpam(mail),
      );
      final first = AccountScopedSelector(eligible, requestedPage: 1);
      final second = AccountScopedSelector(eligible, requestedPage: 2);
      expect(input, hasLength(33));
      expect(eligible, hasLength(31));
      expect(first.duplicates, 1);
      expect(first.rows, hasLength(30));
      expect((first.start, first.end, first.pageRows.length), (1, 20, 20));
      expect((second.start, second.end, second.pageRows.length), (21, 30, 10));
      expect(AccountScopedSelector(eligible, requestedPage: 99).page, 2);
    },
  );
}
