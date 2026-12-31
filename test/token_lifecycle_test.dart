import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bnx_mail/core/network/account_vault.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/core/network/api_exception.dart';
import 'package:flutter_bnx_mail/core/network/dio_client.dart';
import 'package:flutter_bnx_mail/core/network/connectivity_service.dart';
import 'package:flutter_bnx_mail/core/network/session_coordinator.dart';
import 'package:flutter_bnx_mail/core/network/token_refresh_service.dart';
import 'package:flutter_bnx_mail/core/network/token_service.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/data/repositories/auth_repository.dart';
import 'package:flutter_bnx_mail/data/repositories/mail_repository.dart';
import 'package:flutter_bnx_mail/models/attachment_model.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'session_coordinator_test.dart' show Adapter, a, b, inbox, response;
import 'support/account_test_support.dart';

String jwt(DateTime expires) {
  final claims = jsonEncode({'exp': expires.millisecondsSinceEpoch ~/ 1000});
  return 'header.${base64Url.encode(utf8.encode(claims)).replaceAll('=', '')}.signature';
}

ResponseBody renewed(String access, String refresh) => response({
  'data': {'accessToken': access, 'refreshToken': refresh},
});

Matcher status(int code) =>
    isA<ApiException>().having((failure) => failure.statusCode, 'status', code);

class FailingWriteStorage extends FlutterSecureStorage {
  bool failWrites = false;

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failWrites) throw StateError('Secure storage unavailable');
    await super.write(key: key, value: value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manager = AccountSessionManager.instance;
  final vault = TokenService.vault;
  final service = TokenRefreshService.instance;
  final api = ApiClient.dio;
  final refresh = DioClient.refreshClient;
  late HttpClientAdapter originalApi;
  late HttpClientAdapter originalRefresh;
  late DateTime now;
  late String initialToken;

  setUp(() async {
    installAccountStorage();
    ConnectivityService.instance.markOnline();
    await TokenService.clearAll();
    originalApi = api.httpClientAdapter;
    originalRefresh = refresh.httpClientAdapter;
    now = DateTime.utc(2026, 12, 1);
    initialToken = jwt(now.add(const Duration(hours: 1)));
    ApiClient.authClock = () => now;
    await activateAccount(a, initialToken, refreshToken: 'refresh-0');
    await seedAccount(b, 'access-b', refreshToken: 'refresh-b');
  });

  tearDown(() {
    service.stop();
    manager.reset();
    ApiClient.authClock = DateTime.now;
    api.httpClientAdapter = originalApi;
    refresh.httpClientAdapter = originalRefresh;
  });

  test('valid and public requests dispatch without renewal', () async {
    final exchange = Adapter((_) => fail('Unexpected refresh'));
    refresh.httpClientAdapter = exchange;
    final transport = Adapter((_) => response({}));
    api.httpClientAdapter = transport;
    await ApiClient.get('/api/mail/inbox');
    now = now.add(const Duration(hours: 10));
    await ApiClient.get('/api/auth/username-suggestions', auth: false);
    expect(
      transport.requests.first.headers['Authorization'],
      'Bearer $initialToken',
    );
    expect(transport.requests.last.headers['Authorization'], isNull);
  });

  test('twenty concurrent callers wait for one persisted rotation', () async {
    now = now.add(const Duration(hours: 10));
    final owner = manager.activeSession;
    final started = Completer<void>();
    final gate = Completer<void>();
    final exchange = Adapter((request) async {
      expect(request.path, endsWith('/api/auth/refresh'));
      expect(request.headers['Authorization'], isNull);
      expect(request.data, {'refreshToken': 'refresh-0'});
      started.complete();
      await gate.future;
      return renewed('fresh-a', 'refresh-1');
    });
    refresh.httpClientAdapter = exchange;
    final transport = Adapter((request) {
      expect(request.headers['Authorization'], 'Bearer fresh-a');
      return inbox(a);
    });
    api.httpClientAdapter = transport;
    final work = Future.wait(
      List.generate(
        20,
        (i) => ApiClient.get('/api/mail/inbox', queryParams: {'n': '$i'}),
      ),
    );
    await started.future;
    expect(transport.requests, isEmpty);
    gate.complete();
    expect(await work, hasLength(20));
    expect(exchange.requests, hasLength(1));
    expect(transport.requests, hasLength(20));
    expect(manager.activeSession, same(owner));
    final restored = AccountVault(storage: const FlutterSecureStorage());
    expect(await restored.getLastActiveEmail(), a);
    expect((await restored.getAccount(a))?.refreshToken, 'refresh-1');
    expect((await restored.getAccount(b))?.accessToken, 'access-b');
  });

  test('recognized 401 recovers an apparently valid token once', () async {
    final exchange = Adapter((_) => renewed('fresh-a', 'refresh-1'));
    refresh.httpClientAdapter = exchange;
    final ids = <Object?>[];
    final transport = Adapter((request) {
      ids.add(request.extra['_requestId']);
      expect(request.queryParameters, {'limit': '20'});
      return ids.length == 1
          ? response({'errorCode': 'TOKEN_EXPIRED'}, 401)
          : inbox(a);
    });
    api.httpClientAdapter = transport;
    await ApiClient.get('/api/mail/inbox', queryParams: {'limit': '20'});
    expect(ids, hasLength(2));
    expect(ids.first, ids.last);
    expect(exchange.requests, hasLength(1));
  });

  test('late 401 reuses the credentials renewed by another request', () async {
    final delayed = Completer<ResponseBody>();
    final started = Completer<void>();
    final exchange = Adapter((_) => renewed('fresh-a', 'refresh-1'));
    refresh.httpClientAdapter = exchange;
    api.httpClientAdapter = Adapter((request) {
      if (request.headers['Authorization'] == 'Bearer fresh-a') return inbox(a);
      if (request.path == '/delayed') {
        started.complete();
        return delayed.future;
      }
      return response({'errorCode': 'TOKEN_EXPIRED'}, 401);
    });
    final first = ApiClient.get('/delayed');
    await started.future;
    await ApiClient.get('/api/mail/inbox');
    delayed.complete(response({'errorCode': 'TOKEN_EXPIRED'}, 401));
    await first;
    expect(exchange.requests, hasLength(1));
  });

  test(
    'send joins a reactive renewal even while its JWT appears valid',
    () async {
      final started = Completer<void>();
      final gate = Completer<ResponseBody>();
      final exchange = Adapter((_) {
        started.complete();
        return gate.future;
      });
      refresh.httpClientAdapter = exchange;
      final transport = Adapter((request) {
        if (request.headers['Authorization'] == 'Bearer fresh-a') {
          return response({});
        }
        expect(request.method, 'GET', reason: 'Send must await the renewal');
        return response({'errorCode': 'TOKEN_EXPIRED'}, 401);
      });
      api.httpClientAdapter = transport;
      final read = ApiClient.get('/api/mail/inbox');
      await started.future;
      final send = MailRepository.sendEmail(
        to: b,
        subject: 'Renewal',
        content: 'Hello',
      );
      // Let Dio run the send interceptor while the refresh remains blocked.
      await pumpEventQueue();
      expect(transport.requests, hasLength(1));
      gate.complete(renewed('fresh-a', 'refresh-1'));
      await Future.wait([read, send]);
      expect(
        transport.requests.where((request) => request.method == 'POST'),
        hasLength(1),
      );
      expect(exchange.requests, hasLength(1));
    },
  );

  test('a second 401 terminates recovery and a 403 does not renew', () async {
    final exchange = Adapter((_) => renewed('fresh-a', 'refresh-1'));
    refresh.httpClientAdapter = exchange;
    api.httpClientAdapter = Adapter(
      (request) => request.path == '/forbidden'
          ? response({'errorCode': 'ACCOUNT_TYPE_REQUIRED'}, 403)
          : response({'errorCode': 'TOKEN_EXPIRED'}, 401),
    );
    await expectLater(ApiClient.get('/forbidden'), throwsA(status(403)));
    expect(exchange.requests, isEmpty);
    await expectLater(ApiClient.get('/api/mail/inbox'), throwsA(status(401)));
    expect(exchange.requests, hasLength(1));
    expect(manager.activeAccountEmail, a);
  });

  for (final hours in [10, 24, 48, 72]) {
    test(
      'resume after $hours hours recovers Inbox through existing sync',
      () async {
        now = now.add(Duration(hours: hours));
        final owner = manager.activeSession!;
        final mailbox = EmailNotifier(
          owner: owner,
          cache: {a: const EmailState()},
        );
        addTearDown(mailbox.dispose);
        final exchange = Adapter((_) => renewed('fresh-a', 'refresh-1'));
        refresh.httpClientAdapter = exchange;
        final transport = Adapter((request) {
          expect(request.path, '/api/mail/inbox');
          expect(request.headers['Authorization'], 'Bearer fresh-a');
          return inbox(a);
        });
        api.httpClientAdapter = transport;
        final done = Completer<void>();
        service.start((_) async {
          await mailbox.resumeInboxSync();
          done.complete();
        });
        service.didChangeAppLifecycleState(AppLifecycleState.paused);
        service.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await done.future;
        expect(mailbox.state.emails.single.subject, 'Inbox for $a');
        expect(mailbox.state.error, isNull);
        expect(manager.activeSession, same(owner));
        expect(exchange.requests, hasLength(1));
        expect(transport.requests, hasLength(1));
      },
    );
  }

  test(
    'resume during Inbox sync leaves cached mail visible and joins normal work',
    () async {
      final owner = manager.activeSession!;
      final mailbox = EmailNotifier(
        owner: owner,
        cache: {a: const EmailState()},
      );
      addTearDown(mailbox.dispose);
      api.httpClientAdapter = Adapter((_) => inbox(a));
      await mailbox.loadFolder('Inbox');
      final cached = mailbox.state.emails.single;
      now = now.add(const Duration(hours: 10));
      final gate = Completer<ResponseBody>();
      final started = Completer<void>();
      refresh.httpClientAdapter = Adapter((_) {
        started.complete();
        return gate.future;
      });
      final syncing = mailbox.syncInbox();
      await started.future;
      final done = Completer<void>();
      service.start((_) async {
        await mailbox.resumeInboxSync();
        done.complete();
      });
      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await done.future;
      expect(mailbox.state.emails.single, same(cached));
      expect(mailbox.state.error, isNull);
      gate.complete(renewed('fresh-a', 'refresh-1'));
      await syncing;
      expect(mailbox.state.emails, hasLength(1));
    },
  );

  test(
    'restart restores selected account and renews millisecond expiry metadata',
    () async {
      api.httpClientAdapter = Adapter(
        (_) => response({
          'data': {
            'user': {'email': a},
            'accessToken': 'opaque-access',
            'refreshToken': 'opaque-refresh',
            'accessTokenExpiresIn': 3600000,
          },
        }),
      );
      await AuthRepository.login(a, 'fake-password');
      final freshVault = AccountVault(storage: const FlutterSecureStorage());
      final email = await freshVault.getLastActiveEmail();
      final restored = (await freshVault.getAccount(email!))!;
      expect(
        restored.accessTokenExpiry,
        now.add(const Duration(hours: 1)).toLocal(),
      );
      expect(restored.refreshToken, 'opaque-refresh');
      manager.endSession();
      await manager.switchAccount(email);
      now = now.add(const Duration(hours: 24));
      refresh.httpClientAdapter = Adapter((request) {
        expect(request.data, {'refreshToken': 'opaque-refresh'});
        return renewed('restored-access', 'rotated-refresh');
      });
      api.httpClientAdapter = Adapter((request) {
        expect(request.headers['Authorization'], 'Bearer restored-access');
        return inbox(a);
      });
      expect(
        await MailRepository.fetchFolder('Inbox', expandPagination: false),
        hasLength(1),
      );
    },
  );

  test('a stale login response cannot replace a more recent login', () async {
    final started = Completer<void>();
    final delayed = Completer<ResponseBody>();
    api.httpClientAdapter = Adapter((request) {
      if ((request.data as Map)['password'] == 'older') {
        started.complete();
        return delayed.future;
      }
      return renewed('new-login', 'new-refresh');
    });
    final pending = expectLater(
      AuthRepository.login(a, 'older'),
      throwsA(status(499)),
    );
    await started.future;
    await AuthRepository.login(a, 'newer');
    delayed.complete(renewed('old-login', 'old-refresh'));
    await pending;
    expect((await vault.getAccount(a))?.refreshToken, 'new-refresh');
  });

  test(
    'a failed secure write never publishes an unpersisted rotation',
    () async {
      final storage = FailingWriteStorage();
      final isolated = AccountVault(storage: storage);
      await isolated.getAllAccounts();
      final previous = (await isolated.getAccount(a))!;
      storage.failWrites = true;
      await expectLater(
        isolated.updateAccountTokens(
          email: a,
          expectedVersion: isolated.credentialVersion(a),
          expectedRefreshToken: previous.refreshToken,
          accessToken: 'unsaved-access',
          refreshToken: 'unsaved-refresh',
        ),
        throwsStateError,
      );
      expect(await isolated.getAccount(a), same(previous));
      final reopened = AccountVault(storage: const FlutterSecureStorage());
      expect(
        (await reopened.getAccount(a))?.refreshToken,
        previous.refreshToken,
      );
      expect((await reopened.getAccount(b))?.accessToken, 'access-b');
    },
  );

  test('an incomplete rotation leaves saved credentials intact', () async {
    now = now.add(const Duration(hours: 10));
    refresh.httpClientAdapter = Adapter(
      (_) => response({
        'data': {'accessToken': 'unpaired-access', 'refreshToken': ''},
      }),
    );
    api.httpClientAdapter = Adapter((_) => fail('Unexpected mailbox request'));
    await expectLater(ApiClient.get('/api/mail/inbox'), throwsA(status(503)));
    expect((await vault.getAccount(a))?.refreshToken, 'refresh-0');
    expect((await vault.getAccount(a))?.accessToken, initialToken);
    expect(manager.activeAccountEmail, a);
  });

  test(
    'cancelling a waiter does not cancel renewal for sibling requests',
    () async {
      now = now.add(const Duration(hours: 10));
      final started = Completer<void>();
      final delayed = Completer<ResponseBody>();
      refresh.httpClientAdapter = Adapter((_) {
        started.complete();
        return delayed.future;
      });
      final transport = Adapter((_) => inbox(a));
      api.httpClientAdapter = transport;
      final token = CancelToken();
      final cancelled = expectLater(
        ApiClient.get('/cancelled', cancelToken: token, dedupe: false),
        throwsA(status(499)),
      );
      await started.future;
      final sibling = ApiClient.get('/api/mail/inbox');
      token.cancel();
      await cancelled;
      delayed.complete(renewed('fresh-a', 'refresh-1'));
      await sibling;
      expect(transport.requests.single.path, '/api/mail/inbox');
    },
  );

  test('20 successive renewals use each rotated credential', () async {
    var cycle = 0;
    final exchange = Adapter((request) {
      expect(request.data, {'refreshToken': 'refresh-$cycle'});
      cycle++;
      return renewed(jwt(now.add(const Duration(hours: 1))), 'refresh-$cycle');
    });
    refresh.httpClientAdapter = exchange;
    api.httpClientAdapter = Adapter((request) {
      final latest = jwt(now.add(const Duration(hours: 1)));
      expect(request.headers['Authorization'], 'Bearer $latest');
      return inbox(a);
    });
    for (var i = 0; i < 20; i++) {
      now = now.add(const Duration(hours: 2));
      await ApiClient.get('/api/mail/inbox');
    }
    expect(cycle, 20);
    expect((await vault.getAccount(a))?.refreshToken, 'refresh-20');
  });

  test(
    'a late A renewal persists only A and cannot replay through A-B-A',
    () async {
      now = now.add(const Duration(hours: 10));
      final started = Completer<void>();
      final gate = Completer<ResponseBody>();
      refresh.httpClientAdapter = Adapter((_) {
        started.complete();
        return gate.future;
      });
      final transport = Adapter((_) => inbox(a));
      api.httpClientAdapter = transport;
      final pending = expectLater(
        ApiClient.get('/api/mail/inbox'),
        throwsA(status(499)),
      );
      await started.future;
      await manager.switchAccount(b);
      await manager.switchAccount(a);
      gate.complete(renewed('fresh-a', 'refresh-1'));
      await pending;
      await ApiClient.get('/api/mail/inbox');
      expect(transport.requests, hasLength(1));
      expect(
        transport.requests.single.headers['Authorization'],
        'Bearer fresh-a',
      );
      expect((await vault.getAccount(b))?.accessToken, 'access-b');
    },
  );

  for (final offline in [true, false]) {
    test(
      '${offline ? 'offline' : 'HTTP 500'} refresh preserves session and recovers',
      () async {
        now = now.add(const Duration(hours: 10));
        final owner = manager.activeSession;
        api.httpClientAdapter = Adapter((_) => inbox(a));
        refresh.httpClientAdapter = Adapter((request) {
          if (offline) {
            throw DioException.connectionError(
              requestOptions: request,
              reason: 'offline',
            );
          }
          return response({'errorCode': 'REFRESH_TEMPORARY_ERROR'}, 500);
        });
        await expectLater(
          ApiClient.get('/api/mail/inbox'),
          throwsA(status(offline ? 0 : 503)),
        );
        expect(manager.activeSession, same(owner));
        expect((await vault.getAccount(a))?.refreshToken, 'refresh-0');
        refresh.httpClientAdapter = Adapter(
          (_) => renewed('fresh-a', 'refresh-1'),
        );
        await ApiClient.get('/api/mail/inbox');
      },
    );
  }

  for (final reason in ['expired', 'revoked']) {
    test('backend confirms $reason refresh credential for A only', () async {
      now = now.add(const Duration(hours: 10));
      final exchange = Adapter(
        (_) => response({'errorCode': 'REFRESH_TOKEN_INVALID'}, 401),
      );
      refresh.httpClientAdapter = exchange;
      final transport = Adapter((_) => inbox(b));
      api.httpClientAdapter = transport;
      await expectLater(ApiClient.get('/api/mail/inbox'), throwsA(status(499)));
      expect(manager.activeSession, isNull);
      expect(await vault.getLastActiveEmail(), isNull);
      await manager.switchAccount(b);
      await ApiClient.get('/api/mail/inbox');
      expect(
        transport.requests.single.headers['Authorization'],
        'Bearer access-b',
      );
      expect(exchange.requests, hasLength(1));
    });
  }

  for (final proactive in [true, false]) {
    test(
      '${proactive ? 'proactive' : 'filter-rejected'} send delivers exactly once',
      () async {
        if (proactive) now = now.add(const Duration(hours: 10));
        final exchange = Adapter((_) => renewed('fresh-a', 'refresh-1'));
        refresh.httpClientAdapter = exchange;
        var sent = 0;
        final transport = Adapter((request) {
          expect(request.path, '/api/mail/send');
          expect((request.data as Map)['subject'], 'After inactivity');
          if (request.headers['Authorization'] == 'Bearer $initialToken') {
            return response({'errorCode': 'TOKEN_EXPIRED'}, 401);
          }
          expect(request.headers['Authorization'], 'Bearer fresh-a');
          sent++;
          return response({'success': true});
        });
        api.httpClientAdapter = transport;
        await MailRepository.sendEmail(
          to: b,
          subject: 'After inactivity',
          content: 'Hello',
        );
        expect(sent, 1);
        expect(transport.requests, hasLength(proactive ? 1 : 2));
        expect(exchange.requests, hasLength(1));
      },
    );
  }

  test('an unclassified send 401 never replays the POST', () async {
    refresh.httpClientAdapter = Adapter((_) => fail('Unexpected refresh'));
    final transport = Adapter(
      (_) => response({'message': 'Unauthorized'}, 401),
    );
    api.httpClientAdapter = transport;
    await expectLater(
      MailRepository.sendEmail(to: b, subject: 'Uncertain', content: 'Hello'),
      throwsA(status(401)),
    );
    expect(transport.requests, hasLength(1));
  });

  test('ambiguous send timeout does not replay or refresh', () async {
    refresh.httpClientAdapter = Adapter((_) => fail('Unexpected refresh'));
    final transport = Adapter(
      (request) => throw DioException.receiveTimeout(
        timeout: const Duration(seconds: 15),
        requestOptions: request,
      ),
    );
    api.httpClientAdapter = transport;
    await expectLater(
      MailRepository.sendEmail(to: b, subject: 'Uncertain', content: 'Hello'),
      throwsA(status(408)),
    );
    expect(transport.requests, hasLength(1));
  });

  test(
    'multipart filter rejection replays a fresh form and sends the attachment once',
    () async {
      final directory = await Directory.systemTemp.createTemp('bnx-auth-test');
      addTearDown(() => directory.delete(recursive: true));
      final file = await File(
        '${directory.path}/note.txt',
      ).writeAsString('attachment bytes');
      refresh.httpClientAdapter = Adapter(
        (_) => renewed('fresh-a', 'refresh-1'),
      );
      var uploads = 0;
      var sends = 0;
      FormData? firstForm;
      api.httpClientAdapter = Adapter((request) {
        switch (request.path) {
          case '/api/mail/drafts':
            return response({
              'data': {'id': '123'},
            });
          case '/api/mail/drafts/123/attachments':
            final form = request.data as FormData;
            expect(form.files.single.value.filename, 'note.txt');
            expect(form.files.single.value.length, 16);
            if (++uploads == 1) {
              firstForm = form;
              return response({'errorCode': 'TOKEN_EXPIRED'}, 401);
            }
            expect(form, isNot(same(firstForm)));
            expect(request.headers['Authorization'], 'Bearer fresh-a');
            return response({
              'data': {'filename': 'note.txt', 'url': '/files/note.txt'},
            });
          case '/api/mail/send':
            sends++;
            final data = request.data as Map;
            expect(data['draftId'], 123);
            expect(
              (data['attachments'] as List).single['filename'],
              'note.txt',
            );
            return response({'success': true});
          default:
            return response({}, 404);
        }
      });
      await MailRepository.sendEmail(
        to: b,
        subject: 'With attachment',
        content: 'Hello',
        attachments: [
          AttachmentModel(
            fileName: 'note.txt',
            fileType: 'TXT',
            fileSize: '16B',
            filePath: file.path,
          ),
        ],
      );
      expect(uploads, 2);
      expect(sends, 1);
    },
  );
}
