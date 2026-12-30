import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/core/network/dio_client.dart';
import 'package:flutter_bnx_mail/core/network/session_coordinator.dart';
import 'package:flutter_bnx_mail/core/network/token_service.dart';

class _GuardedTestNotifier extends StateNotifier<List<String>>
    with SessionGuardMixin<List<String>> {
  _GuardedTestNotifier() : super(const []);

  Future<void> loadWithDelay(
    String expectedEmail,
    Future<List<String>> future,
  ) async {
    final session = captureSession(expectedEmail);
    final result = await future;
    if (!isSessionCurrent(session)) return;
    state = result;
  }
}

class _CountingAdapter implements HttpClientAdapter {
  _CountingAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  int callCount = 0;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    callCount++;
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Map<String, dynamic> data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpClientAdapter originalAdapter;

  setUp(() async {
    originalAdapter = ApiClient.dio.httpClientAdapter;
    SessionCoordinator.instance.reset();
    ApiClient.resetInFlightDedupe();
    ApiClient.resetRefreshState();
  });

  tearDown(() {
    ApiClient.dio.httpClientAdapter = originalAdapter;
    SessionCoordinator.instance.reset();
    ApiClient.resetInFlightDedupe();
  });

  test(
    'switchAccount executes atomically: bumps epoch, cancels previous tokens, swaps creds before event',
    () async {
      final coordinator = SessionCoordinator.instance;
      final order = <String>[];

      final sub = coordinator.events.listen((event) {
        order.add('event:${event.email}:e${event.epoch}');
      });
      addTearDown(sub.cancel);

      final eventA = await coordinator.switchAccount(
        'alice@bnxmail.com',
        userId: 'u_alice',
        onResetTransientUi: () => order.add('resetA'),
        swapCredentialsOverride: (email) async {
          order.add('swap:$email');
        },
      );
      final auxTokenA = CancelToken();
      coordinator.registerCancelToken(eventA.epoch, auxTokenA);
      await Future<void>.delayed(Duration.zero);

      final eventB = await coordinator.switchAccount(
        'bob@bnxmail.com',
        userId: 'u_bob',
        onResetTransientUi: () => order.add('resetB'),
        swapCredentialsOverride: (email) async {
          order.add('swap:$email');
        },
      );
      await Future<void>.delayed(Duration.zero);

      expect(eventB.epoch, greaterThan(eventA.epoch));
      expect(eventA.cancelToken.isCancelled, isTrue);
      expect(auxTokenA.isCancelled, isTrue);
      expect(eventB.cancelToken.isCancelled, isFalse);
      expect(coordinator.activeAccountEmail, 'bob@bnxmail.com');
      expect(coordinator.activeUserId, 'u_bob');
      expect(order, [
        'resetA',
        'swap:alice@bnxmail.com',
        'event:alice@bnxmail.com:e${eventA.epoch}',
        'resetB',
        'swap:bob@bnxmail.com',
        'event:bob@bnxmail.com:e${eventB.epoch}',
      ]);
    },
  );

  test(
    'rapid A -> B -> A drops late slow response from first A epoch',
    () async {
      final coordinator = SessionCoordinator.instance;
      final notifier = _GuardedTestNotifier();
      addTearDown(notifier.dispose);

      final slowEpoch1A = Completer<List<String>>();
      final fastEpoch3A = Completer<List<String>>();

      // Epoch 1: Account A starts slow fetch
      await coordinator.switchAccount(
        'a@bnxmail.com',
        swapCredentialsOverride: (_) async {},
      );
      final f1 = notifier.loadWithDelay('a@bnxmail.com', slowEpoch1A.future);

      // Epoch 2: Switch to Account B
      await coordinator.switchAccount(
        'b@bnxmail.com',
        swapCredentialsOverride: (_) async {},
      );

      // Epoch 3: Switch back to Account A and commit fresh data
      await coordinator.switchAccount(
        'a@bnxmail.com',
        swapCredentialsOverride: (_) async {},
      );
      final f3 = notifier.loadWithDelay('a@bnxmail.com', fastEpoch3A.future);

      fastEpoch3A.complete(['fresh-a-epoch3']);
      await f3;
      expect(notifier.state, ['fresh-a-epoch3']);

      // Now epoch 1's slow response arrives late — MUST be dropped even though
      // the active email is A again!
      slowEpoch1A.complete(['stale-a-epoch1']);
      await f1;
      expect(notifier.state, ['fresh-a-epoch3']);
    },
  );

  test(
    '401/403 from stale epoch is isolated, suppresses toast, and never overwrites active token',
    () async {
      final coordinator = SessionCoordinator.instance;
      await TokenService.setActiveCredentialsAtomic(
        email: 'a@bnxmail.com',
        accessToken: 'token-a',
        refreshToken: 'refresh-a',
      );
      await TokenService.saveAccountToRegistry(
        email: 'b@bnxmail.com',
        name: 'Bob',
        accessToken: 'token-b',
        refreshToken: 'refresh-b',
      );
      final eventA = await coordinator.switchAccount(
        'a@bnxmail.com',
        accessToken: 'token-a',
        refreshToken: 'refresh-a',
      );

      final responseGate = Completer<void>();
      final adapter = _CountingAdapter((options) async {
        await responseGate.future;
        return _jsonBody({'message': 'Forbidden'}, statusCode: 403);
      });
      final testDio = DioClient.createConfiguredDio(baseUrl: 'https://test.local');
      testDio.httpClientAdapter = adapter;

      // Start request bound to Account A's epoch
      final reqFuture = testDio.get<dynamic>(
        '/api/chat/user/a%40bnxmail.com',
        options: Options(
          extra: {
            '_requestEpoch': eventA.epoch,
            '_requestAccount': 'a@bnxmail.com',
          },
        ),
      );

      // Give onRequest a microtask to dispatch with token-a
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(adapter.requests.single.headers['Authorization'], 'Bearer token-a');

      // Switch to Account B while A's request is still in flight
      await coordinator.switchAccount(
        'b@bnxmail.com',
        accessToken: 'token-b',
        refreshToken: 'refresh-b',
      );

      // Release the 403 from Account A
      responseGate.complete();
      DioException? caught;
      try {
        await reqFuture;
      } on DioException catch (e) {
        caught = e;
      }

      expect(caught, isNotNull);
      expect(caught!.requestOptions.extra['_staleEpochError'], isTrue);
      expect(caught.requestOptions.extra['_suppressErrorToast'], isTrue);
      expect(adapter.callCount, 1); // No retry with token-b
      expect(await TokenService.getAccessToken(), 'token-b');
      expect(await TokenService.getUserEmail(), 'b@bnxmail.com');
    },
  );

  test(
    'stale request queued before switch is aborted before dispatch (prevents 403 mismatch)',
    () async {
      final coordinator = SessionCoordinator.instance;
      final eventA = await coordinator.switchAccount(
        'a@bnxmail.com',
        accessToken: 'token-a',
      );
      await coordinator.switchAccount(
        'b@bnxmail.com',
        accessToken: 'token-b',
      );

      final adapter = _CountingAdapter(
        (_) async => _jsonBody({'success': true}),
      );
      final testDio = DioClient.createConfiguredDio(baseUrl: 'https://test.local');
      testDio.httpClientAdapter = adapter;

      DioException? caught;
      try {
        await testDio.get<dynamic>(
          '/api/chat/user/b%40bnxmail.com',
          options: Options(
            extra: {
              '_requestEpoch': eventA.epoch,
              '_requestAccount': 'a@bnxmail.com',
            },
          ),
        );
      } on DioException catch (e) {
        caught = e;
      }

      expect(caught, isNotNull);
      expect(caught!.type, DioExceptionType.cancel);
      expect(caught.requestOptions.extra['_staleEpochError'], isTrue);
      expect(caught.requestOptions.extra['_suppressErrorToast'], isTrue);
      expect(adapter.callCount, 0);
    },
  );

  test(
    'concurrent GET settings/quota/casbox and POST casbox/delivered are deduplicated per (account, epoch)',
    () async {
      final coordinator = SessionCoordinator.instance;
      await coordinator.switchAccount(
        'a@bnxmail.com',
        accessToken: 'token-a',
      );

      final gate = Completer<void>();
      final adapter = _CountingAdapter((options) async {
        await gate.future;
        return _jsonBody({'success': true, 'path': options.path});
      });
      ApiClient.dio.httpClientAdapter = adapter;

      final calls = <Future<Map<String, dynamic>>>[
        ApiClient.get('/api/users/settings'),
        ApiClient.get('/api/users/settings'),
        ApiClient.get('/api/mail/storage-quota'),
        ApiClient.get('/api/mail/storage-quota'),
        ApiClient.get('/api/casbox'),
        ApiClient.get('/api/casbox'),
        ApiClient.post('/api/casbox/delivered'),
        ApiClient.post('/api/casbox/delivered'),
      ];

      await Future<void>.delayed(const Duration(milliseconds: 20));
      gate.complete();
      final results = await Future.wait(calls);

      expect(results.length, 8);
      // Exactly 1 request per unique endpoint: settings, quota, casbox, delivered
      expect(adapter.callCount, 4);
      final paths = adapter.requests.map((r) => '${r.method} ${r.path}').toSet();
      expect(paths, {
        'GET /api/users/settings',
        'GET /api/mail/storage-quota',
        'GET /api/casbox',
        'POST /api/casbox/delivered',
      });
    },
  );

  test(
    'non-JSON 200 responses normalize safely without throwing FormatException',
    () async {
      final plain = await ApiClient.normalizeResponseForTesting(
        'OK',
        statusCode: 200,
      );
      expect(plain['success'], isTrue);
      expect(plain['rawBody'], 'OK');

      final html = await ApiClient.normalizeResponseForTesting(
        '<html><body>OK</body></html>',
        statusCode: 200,
      );
      expect(html['success'], isTrue);
      expect(html['rawBody'], '<html><body>OK</body></html>');

      final empty = await ApiClient.normalizeResponseForTesting(
        '',
        statusCode: 200,
      );
      expect(empty['success'], isTrue);
    },
  );

  test(
    'assigned email labels are isolated per accountEmail',
    () async {
      await TokenService.saveAssignedEmailLabel(
        'uid-10',
        'Finance',
        'a@bnxmail.com',
      );
      final labelsA = await TokenService.getAssignedEmailLabels('a@bnxmail.com');
      final labelsB = await TokenService.getAssignedEmailLabels('b@bnxmail.com');

      expect(labelsA['uid-10'], ['Finance']);
      expect(labelsB['uid-10'], isNull);
    },
  );
}
