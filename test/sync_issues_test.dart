import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/core/network/session_coordinator.dart';
import 'package:flutter_bnx_mail/core/network/token_service.dart';
import 'package:flutter_bnx_mail/data/all_inboxes_provider.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';

class _SyncMockAdapter implements HttpClientAdapter {
  _SyncMockAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Map<String, dynamic> body, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpClientAdapter originalAdapter;

  setUp(() {
    originalAdapter = ApiClient.dio.httpClientAdapter;
    SessionCoordinator.instance.reset();
    ApiClient.resetInFlightDedupe();
  });

  tearDown(() {
    ApiClient.dio.httpClientAdapter = originalAdapter;
    SessionCoordinator.instance.reset();
    ApiClient.resetInFlightDedupe();
  });

  test(
    'AllInboxesState keeps isInitialSyncPending true until first sync finishes',
    () {
      const initial = AllInboxesState();
      expect(initial.isInitialSyncPending, isTrue);

      const loading = AllInboxesState(isLoading: true, hasLoadedOnce: false);
      expect(loading.isInitialSyncPending, isTrue);

      const loadedEmpty = AllInboxesState(
        isLoading: false,
        hasLoadedOnce: true,
        emails: [],
      );
      expect(loadedEmpty.isInitialSyncPending, isFalse);

      final loadedWithData = AllInboxesState(
        isLoading: true,
        hasLoadedOnce: true,
        emails: [
          EmailModel(
            id: '1',
            senderName: 'Alice',
            senderEmail: 'alice@bnxmail.com',
            recipient: 'me@bnxmail.com',
            subject: 'Hello',
            body: 'Body',
            date: DateTime(2026, 12, 30),
          ),
        ],
      );
      expect(loadedWithData.isInitialSyncPending, isFalse);
    },
  );

  test(
    'AllInboxesNotifier preserves existing data on failed refresh and drops stale responses after clear/epoch change',
    () async {
      await TokenService.setActiveCredentialsAtomic(
        email: 'a@bnxmail.com',
        accessToken: 'tok-a',
        refreshToken: 'ref-a',
      );
      await SessionCoordinator.instance.switchAccount(
        'a@bnxmail.com',
        accessToken: 'tok-a',
        refreshToken: 'ref-a',
      );

      final gate = Completer<void>();
      int mode = 0; // 0 = ok (1 email), 1 = fail, 2 = slow stale response
      ApiClient.dio.httpClientAdapter = _SyncMockAdapter((options) async {
        if (mode == 0) {
          return _json({
            'success': true,
            'data': [
              {
                'uid': '101',
                'from': 'sender@bnxmail.com',
                'to': 'a@bnxmail.com',
                'subject': 'First sync mail',
                'body': 'Hi',
                'date': '2026-12-30T05:00:00Z',
              },
            ],
          });
        }
        if (mode == 1) {
          return _json({'success': false, 'message': 'Server down'}, statusCode: 500);
        }
        await gate.future;
        return _json({
          'success': true,
          'data': [
            {
              'uid': '999',
              'from': 'stale@bnxmail.com',
              'to': 'a@bnxmail.com',
              'subject': 'Stale mail',
              'body': 'Old',
              'date': '2026-12-30T06:00:00Z',
            },
          ],
        });
      });

      final notifier = AllInboxesNotifier();
      addTearDown(notifier.dispose);

      // 1. Initial sync succeeds (merges 1 email per saved registry account)
      final f1 = notifier.loadAllInboxes();
      expect(notifier.state.isLoading, isTrue);
      await f1;
      expect(notifier.state.hasLoadedOnce, isTrue);
      expect(notifier.state.isLoading, isFalse);
      final initialCount = notifier.state.emails.length;
      expect(initialCount, greaterThanOrEqualTo(1));
      expect(notifier.state.emails.first.subject, 'First sync mail');

      // 2. Refresh fails — valid existing emails MUST be preserved
      mode = 1;
      await notifier.loadAllInboxes(forceRefresh: true);
      expect(notifier.state.isLoading, isFalse);
      expect(notifier.state.emails.length, initialCount);
      expect(notifier.state.emails.first.subject, 'First sync mail');

      // 3. Slow response superseded by clear() MUST be dropped
      mode = 2;
      final staleFuture = notifier.loadAllInboxes(forceRefresh: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      notifier.clear();
      gate.complete();
      await staleFuture;
      expect(notifier.state.emails, isEmpty);
      expect(notifier.state.hasLoadedOnce, isFalse);
    },
  );
}
