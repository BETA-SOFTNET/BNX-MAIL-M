import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/core/network/api_exception.dart';
import 'package:flutter_bnx_mail/core/network/dio_client.dart';
import 'package:flutter_bnx_mail/core/network/session_coordinator.dart';
import 'package:flutter_bnx_mail/core/network/token_service.dart';
import 'package:flutter_bnx_mail/data/all_inboxes_provider.dart';
import 'package:flutter_bnx_mail/data/repositories/auth_repository.dart';
import 'package:flutter_bnx_mail/data/repositories/group_repository.dart';
import 'package:flutter_bnx_mail/data/repositories/label_repository.dart';
import 'package:flutter_bnx_mail/data/repositories/mail_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/account_test_support.dart';

const a = 'a@bnxmail.com';
const b = 'b+team@bnxmail.com';

class Adapter implements HttpClientAdapter {
  Adapter(this.handle);
  final FutureOr<ResponseBody> Function(RequestOptions request) handle;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handle(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody response(Object value, [int status = 200]) =>
    ResponseBody.fromString(
      jsonEncode(value),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

ResponseBody inbox(String owner) => response({
  'data': [
    {
      'uid': '123',
      'from': 'sender@bnxmail.com',
      'to': owner,
      'subject': 'Inbox for $owner',
    },
  ],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manager = AccountSessionManager.instance;
  late HttpClientAdapter previous;
  late HttpClientAdapter previousRefresh;

  setUp(() async {
    installAccountStorage();
    await TokenService.clearAll();
    previous = ApiClient.dio.httpClientAdapter;
    previousRefresh = DioClient.refreshClient.httpClientAdapter;
    ApiClient.resetInFlightDedupe();
    await activateAccount(a, 'token-a', refreshToken: 'refresh-a');
    await seedAccount(b, 'token-b', refreshToken: 'refresh-b');
  });

  tearDown(() {
    ApiClient.dio.httpClientAdapter = previous;
    DioClient.refreshClient.httpClientAdapter = previousRefresh;
    manager.reset();
  });

  test(
    'successful and failed add-account authentication leave A selected',
    () async {
      final session = manager.activeSession;
      final transport = Adapter((request) {
        expect(request.headers['Authorization'], isNull);
        final body =
            (request.data is String
                    ? jsonDecode(request.data as String)
                    : request.data)
                as Map;
        return body['password'] == 'wrong'
            ? response({'message': 'Invalid login'}, 401)
            : response({
                'data': {
                  'accessToken': 'token-c',
                  'refreshToken': 'refresh-c',
                  'user': {
                    'email': ' C@BNXMAIL.COM ',
                    'id': 3,
                    'accountType': 'PERSONAL',
                    'role': 'USER',
                  },
                },
              });
      });
      ApiClient.dio.httpClientAdapter = transport;
      await expectLater(
        AuthRepository.login('c@bnxmail.com', 'wrong'),
        throwsA(isA<ApiException>()),
      );
      expect(await TokenService.vault.getAccount('c@bnxmail.com'), isNull);
      expect(
        (await AuthRepository.login('c@bnxmail.com', 'password')).email,
        'c@bnxmail.com',
      );
      expect(
        (await TokenService.vault.getAccount('c@bnxmail.com'))?.userId,
        '3',
      );
      expect(manager.activeSession, same(session));
      expect(await TokenService.getAccessToken(), 'token-a');
      expect(
        transport.requests.map((request) => request.path),
        everyElement('/api/auth/login'),
      );
    },
  );

  test('delayed 401 and 403 are discarded through A to B to A', () async {
    final gate = Completer<void>();
    final started = Completer<void>();
    var incoming = 0;
    final transport = Adapter((req) async {
      if (req.headers['Authorization'] == 'Bearer token-a' &&
          req.path != '/fresh') {
        if (++incoming == 2) started.complete();
        await gate.future;
        return response({}, req.path == '/401' ? 401 : 403);
      }
      return response({'success': true});
    });
    ApiClient.dio.httpClientAdapter = transport;
    final originalA = manager.activeSession!;
    final pending = [
      for (final code in [401, 403])
        expectLater(
          ApiClient.get('/$code'),
          throwsA(
            isA<ApiException>().having((e) => e.isCancelled, 'cancelled', true),
          ),
        ),
    ];
    await started.future;
    await manager.switchAccount(b);
    expect(await TokenService.getAccessToken(), 'token-b');
    final intermediate = manager.activeSession!;
    await manager.switchAccount(a);
    gate.complete();
    await Future.wait(pending);
    expect(originalA.isDisposed, isTrue);
    expect(intermediate.isDisposed, isTrue);
    expect(manager.activeSession!.epoch, greaterThan(originalA.epoch));
    expect(await ApiClient.get('/fresh'), {'success': true});
    expect(await TokenService.getAccessToken(), 'token-a');
  });

  test('chat and labels use the selected owner and encoded email', () async {
    final transport = Adapter((_) => response({'data': []}));
    ApiClient.dio.httpClientAdapter = transport;
    for (final (owner, token) in [(a, 'token-a'), (b, 'token-b')]) {
      await manager.switchAccount(owner);
      await GroupRepository.fetchGroups(owner);
      await LabelRepository.fetchLabels(expectedEmail: owner);
      final chat = transport.requests[transport.requests.length - 2];
      final labels = transport.requests.last;
      expect(chat.path, '/api/chat/user/${Uri.encodeComponent(owner)}');
      expect(labels.uri.queryParameters['userEmail'], owner);
      for (final req in [chat, labels]) {
        expect(req.extra['_requestAccount'], owner);
        expect(req.headers['Authorization'], 'Bearer $token');
      }
    }
  });

  test(
    'same-owner GETs coalesce while query variants and detached owners do not',
    () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      var count = 0;
      final transport = Adapter((request) async {
        if (++count == 3) started.complete();
        await gate.future;
        return inbox(request.extra['_requestAccount'] as String);
      });
      ApiClient.dio.httpClientAdapter = transport;
      final requests = [
        ApiClient.get(
          '/api/mail/inbox',
          queryParams: {'page': '1', 'limit': '20'},
        ),
        ApiClient.get(
          '/api/mail/inbox',
          queryParams: {'limit': '20', 'page': '1'},
        ),
        ApiClient.get(
          '/api/mail/inbox',
          queryParams: {'page': '2', 'limit': '20'},
        ),
        manager.runForAccount(
          b,
          () => ApiClient.get(
            '/api/mail/inbox',
            queryParams: {'page': '1', 'limit': '20'},
          ),
        ),
      ];
      await started.future;
      gate.complete();
      await Future.wait(requests);
      expect(transport.requests, hasLength(3));
      expect(
        transport.requests.where(
          (req) => req.headers['Authorization'] == 'Bearer token-b',
        ),
        hasLength(1),
      );
    },
  );

  test(
    'Casbox delivery shares identical operations and accepts plain HTTP 200',
    () async {
      final adapter = Adapter(
        (_) => ResponseBody.fromString(
          'OK',
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        ),
      );
      ApiClient.dio.httpClientAdapter = adapter;
      final result = await Future.wait([
        ApiClient.post('/api/casbox/delivered', body: {'id': '1'}),
        ApiClient.post('/api/casbox/delivered', body: {'id': '1'}),
        ApiClient.post('/api/casbox/delivered', body: {'id': '2'}),
      ]);
      expect(adapter.requests, hasLength(2));
      expect(result.map((entry) => entry['success']), everyElement(true));
      await ApiClient.post('/api/casbox/delivered', body: {'id': '1'});
      expect(adapter.requests, hasLength(3));
    },
  );

  test(
    'All Inboxes preserves equal IDs, partial results, and owner actions',
    () async {
      var failB = false;
      final transport = Adapter((req) {
        final owner = req.extra['_requestAccount'] as String;
        if (req.method != 'GET') return response({'success': true});
        return failB && owner == b ? response({}, 503) : inbox(owner);
      });
      ApiClient.dio.httpClientAdapter = transport;
      final all = AllInboxesNotifier();
      addTearDown(all.dispose);
      final initial = all.loadAllInboxes();
      expect(all.state.isInitialSyncPending, isTrue);
      await initial;
      expect(
        all.state.emails.map((email) => (email.ownerEmail, email.id)).toSet(),
        {(a, '123'), (b, '123')},
      );
      failB = true;
      await all.loadAllInboxes();
      expect(all.state.failedAccounts, {b});
      expect(all.state.emails, hasLength(2));
      final message = all.state.emails.singleWhere(
        (email) => email.ownerEmail == b,
      );
      await all.toggleStar(message, 'Inbox');
      await all.withOwner(
        message,
        () =>
            MailRepository.sendEmail(to: a, subject: 'Reply', content: 'Reply'),
      );
      await all.archive(message, 'Inbox');
      await all.trash(message, 'Inbox');
      final writes = transport.requests.where((req) => req.method != 'GET');
      expect(writes.map((req) => req.path).toSet(), {
        '/api/mail/star/123',
        '/api/mail/send',
        '/api/mail/archive/123',
        '/api/mail/trash/123',
      });
      expect(
        writes.map((req) => req.headers['Authorization']),
        everyElement('Bearer token-b'),
      );
      expect(manager.activeAccountEmail, a);
    },
  );

  test(
    'refresh is independent per account and a removed account cannot return',
    () async {
      final bGate = Completer<void>();
      final bStarted = Completer<void>();
      final transport = Adapter((req) async {
        final body =
            (req.data is String ? jsonDecode(req.data as String) : req.data)
                as Map;
        final refresh = body['refreshToken'];
        if (refresh == 'refresh-b') {
          bStarted.complete();
          await bGate.future;
        }
        return response({
          'accessToken': '$refresh-rotated',
          'refreshToken': '$refresh-next',
        });
      });
      DioClient.refreshClient.httpClientAdapter = transport;
      final refreshA = Future.wait([
        ApiClient.refreshSessionSilently(targetEmail: a),
        ApiClient.refreshSessionSilently(targetEmail: a),
      ]);
      final refreshB = ApiClient.refreshSessionSilently(targetEmail: b);
      await bStarted.future;
      expect(await refreshA, [true, true]);
      await TokenService.vault.removeAccount(b);
      bGate.complete();
      expect(await refreshB, isFalse);
      expect(await TokenService.vault.getAccount(b), isNull);
      expect(await TokenService.getAccessToken(), 'refresh-a-rotated');
      expect(transport.requests, hasLength(2));
    },
  );

  test(
    'multipart begun by A cannot dispatch under B after preparing its file',
    () async {
      final transport = Adapter((_) => response({'success': true}));
      ApiClient.dio.httpClientAdapter = transport;
      final file = Completer<FormData>();
      final pending = expectLater(
        ApiClient.uploadFormData(
          '/api/mail/drafts/123/attachments',
          formDataBuilder: () => file.future,
        ),
        throwsA(
          isA<ApiException>().having((e) => e.isCancelled, 'cancelled', true),
        ),
      );
      await manager.switchAccount(b);
      file.complete(FormData.fromMap({'file': 'test'}));
      await pending;
      expect(transport.requests, isEmpty);
    },
  );

  test(
    'foreign hosts and redirect responses cannot receive account headers',
    () async {
      final transport = Adapter((req) => response({'success': true}));
      ApiClient.dio.httpClientAdapter = transport;
      await ApiClient.get('https://unrelated.example/image');
      await ApiClient.get('/api/mail/inbox');
      expect(transport.requests.first.headers['Authorization'], isNull);
      expect(transport.requests.last.followRedirects, isFalse);
    },
  );
}
