import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/data/repositories/mail_repository.dart';

/// Verifies that the corrected mail endpoints use the documented paths,
/// methods and query parameters. No real network call is made: a recording
/// HttpClient captures every request and returns a minimal 200 response.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final recorded = <({String method, Uri uri})>[];

  Future<void> record(Future<void> Function() body) => HttpOverrides.runZoned(
    body,
    createHttpClient: (_) => _RecordingHttpClient(recorded),
  );

  setUp(() => recorded.clear());

  test('markRead/markUnread use /api/mail/read and /api/mail/unread', () async {
    await record(() async {
      await MailRepository.markRead('Inbox_101', 'Inbox');
      await MailRepository.markUnread('Inbox_102', 'Inbox');
    });

    expect(recorded[0].method, 'POST');
    expect(recorded[0].uri.path, '/api/mail/read/101');

    expect(recorded[1].method, 'POST');
    expect(recorded[1].uri.path, '/api/mail/unread/102');
  });

  test('restoreFromTrash and unarchiveEmail call expected endpoints', () async {
    await record(() async {
      await MailRepository.restoreFromTrash('Trash_201');
      await MailRepository.unarchiveEmail('Archive_202');
    });

    expect(recorded[0].method, 'POST');
    expect(recorded[0].uri.path, '/api/mail/restore/201');
    expect(recorded[0].uri.queryParameters, isEmpty);

    expect(recorded[1].uri.path, '/api/mail/unarchive/202');
    expect(recorded[1].uri.queryParameters['folder'], 'Archive');
  });

  test('restoreFromTrash validates success=true and throws on success=false', () async {
    final originalAdapter = ApiClient.dio.httpClientAdapter;
    final captured = <RequestOptions>[];
    ApiClient.dio.httpClientAdapter = _CapturingAdapter(
      captured,
      responseJson: {
        'success': true,
        'message': 'Email restored successfully',
        'data': null,
        'timestamp': 1798619695956,
      },
    );
    addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

    await MailRepository.restoreFromTrash('Trash_5');

    expect(captured.length, 1);
    expect(captured[0].method, 'POST');
    expect(captured[0].uri.path, '/api/mail/restore/5');
    expect(captured[0].uri.queryParameters, isEmpty);

    ApiClient.dio.httpClientAdapter = _CapturingAdapter(
      captured,
      responseJson: {
        'success': false,
        'message': 'Email not found in trash',
        'data': null,
      },
    );

    expect(
      () => MailRepository.restoreFromTrash('Trash_999'),
      throwsA(isA<Exception>()),
    );
  });

  test('snoozeEmail sends wakeUpAt and folder query params', () async {
    final until = DateTime.utc(2026, 12, 9, 2, 30);
    await record(() => MailRepository.snoozeEmail('Inbox_301', until, 'Inbox'));

    expect(recorded[0].method, 'POST');
    expect(recorded[0].uri.path, '/api/mail/snooze/301');
    expect(recorded[0].uri.queryParameters['folder'], 'INBOX');
    expect(
      recorded[0].uri.queryParameters['wakeUpAt'],
      '2026-12-09T02:30:00.000Z',
    );
  });

  test('unsnoozeEmail calls POST /api/mail/snooze/{uid} with wakeUpAt and folder=Snoozed', () async {
    await record(() => MailRepository.unsnoozeEmail('Snoozed_302'));

    expect(recorded[0].method, 'POST');
    expect(recorded[0].uri.path, '/api/mail/snooze/302');
    expect(recorded[0].uri.queryParameters['folder'], 'Snoozed');
    expect(recorded[0].uri.queryParameters['wakeUpAt'], isNotEmpty);
    expect(
      DateTime.tryParse(recorded[0].uri.queryParameters['wakeUpAt']!),
      isNotNull,
    );
  });

  test('cancelScheduledEmail uses DELETE /api/mail/scheduled/{id}', () async {
    await record(() => MailRepository.cancelScheduledEmail('Scheduled_401'));

    expect(recorded[0].method, 'DELETE');
    expect(recorded[0].uri.path, '/api/mail/scheduled/401');
  });

  test('trashEmail calls POST /api/mail/trash/{uid}?folder=INBOX and validates success', () async {
    final originalAdapter = ApiClient.dio.httpClientAdapter;
    final captured = <RequestOptions>[];
    ApiClient.dio.httpClientAdapter = _CapturingAdapter(
      captured,
      responseJson: {
        'success': true,
        'message': 'Email moved to trash successfully',
        'data': null,
        'timestamp': 1798618664196,
      },
    );
    addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

    await MailRepository.trashEmail('Inbox_30', 'Inbox');

    expect(captured.length, 1);
    expect(captured[0].method, 'POST');
    expect(captured[0].uri.path, '/api/mail/trash/30');
    expect(captured[0].uri.queryParameters['folder'], 'INBOX');
  });

  test('trashEmail throws ApiException when backend returns success=false', () async {
    final originalAdapter = ApiClient.dio.httpClientAdapter;
    final captured = <RequestOptions>[];
    ApiClient.dio.httpClientAdapter = _CapturingAdapter(
      captured,
      responseJson: {
        'success': false,
        'message': 'Email not found',
        'data': null,
      },
    );
    addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

    expect(
      () => MailRepository.trashEmail('Inbox_999', 'Inbox'),
      throwsA(isA<Exception>()),
    );
  });

  test('scheduleEmail posts body/isHtml/string-to with sendAt query param and parses response id', () async {
    final originalAdapter = ApiClient.dio.httpClientAdapter;
    final captured = <RequestOptions>[];
    ApiClient.dio.httpClientAdapter = _CapturingAdapter(
      captured,
      responseJson: {
        'success': true,
        'message': 'Email scheduled successfully',
        'data': {
          'id': 61,
          'scheduledAt': '2026-12-30T07:12:00.000Z',
        },
        'timestamp': 1798614659791,
      },
    );
    addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

    final targetAt = DateTime.utc(2026, 12, 30, 7, 12);
    final result = await MailRepository.scheduleEmail(
      to: 'connectwithravi2004@gmail.com',
      subject: 'check schedule',
      content: '<p>test schedule mail </p>',
      isHtml: true,
      scheduledAt: targetAt,
    );

    expect(captured.length, 1);
    expect(captured[0].method, 'POST');
    expect(captured[0].uri.path, '/api/mail/schedule');
    expect(
      captured[0].uri.queryParameters['sendAt'],
      '2026-12-30T07:12:00.000Z',
    );
    final payload = captured[0].data as Map<String, dynamic>;
    expect(payload['to'], 'connectwithravi2004@gmail.com');
    expect(payload['subject'], 'check schedule');
    expect(payload['body'], '<p>test schedule mail </p>');
    expect(payload['isHtml'], isTrue);
    expect(payload.containsKey('content'), isFalse);
    expect(payload.containsKey('sendAt'), isFalse);
    expect(result.id, '61');
    expect(
      result.scheduledAt?.toUtc().toIso8601String(),
      '2026-12-30T07:12:00.000Z',
    );
  });

  test('emptyTrash uses DELETE /api/mail/empty-trash', () async {
    await record(() => MailRepository.emptyTrash());

    expect(recorded[0].method, 'DELETE');
    expect(recorded[0].uri.path, '/api/mail/empty-trash');
  });

  test('end-to-end: fetch Unread -> open mail -> POST /api/mail/read/{uid} -> refresh Unread removes it', () async {
    bool serverMarkedRead = false;
    final e2eRecorded = <({String method, Uri uri})>[];

    await HttpOverrides.runZoned(
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final notifier = container.read(emailProvider.notifier);

        await notifier.forceRefreshFolder('Unread');
        expect(container.read(emailProvider).emails.length, 1);
        expect(container.read(emailProvider).emails.first.id, '1');
        expect(container.read(emailProvider).emails.first.isRead, isFalse);

        notifier.toggleRead('1', 'Inbox', forceValue: true);
        expect(container.read(emailProvider).emails.first.isRead, isTrue);
        expect(
          container.read(emailProvider).emails.first.memberOfFolders.contains('Unread'),
          isFalse,
        );

        // Allow async POST /api/mail/read/1 and follow-up GET /api/mail/unread to complete.
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(serverMarkedRead, isTrue);
        expect(
          e2eRecorded.any(
            (r) => r.method == 'POST' && r.uri.path == '/api/mail/read/1',
          ),
          isTrue,
        );
        expect(
          e2eRecorded.where(
            (r) => r.method == 'GET' && r.uri.path == '/api/mail/unread',
          ).length,
          greaterThanOrEqualTo(2),
        );
        expect(container.read(emailProvider).emails.first.isRead, isTrue);
      },
      createHttpClient: (_) => _StatefulUnreadHttpClient(
        e2eRecorded,
        onRead: (uid) {
          if (uid == '1') serverMarkedRead = true;
        },
        isServerRead: () => serverMarkedRead,
      ),
    );
  });
}

class _CapturingAdapter implements HttpClientAdapter {
  _CapturingAdapter(this.captured, {required this.responseJson});
  final List<RequestOptions> captured;
  final Map<String, dynamic> responseJson;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    captured.add(options);
    return ResponseBody.fromString(
      jsonEncode(responseJson),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _RecordingHttpClient implements HttpClient {
  final List<({String method, Uri uri})> recorded;
  _RecordingHttpClient(this.recorded);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    recorded.add((method: method, uri: url));
    return _FakeHttpClientRequest();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StatefulUnreadHttpClient implements HttpClient {
  final List<({String method, Uri uri})> recorded;
  final void Function(String uid) onRead;
  final bool Function() isServerRead;

  _StatefulUnreadHttpClient(
    this.recorded, {
    required this.onRead,
    required this.isServerRead,
  });

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    recorded.add((method: method, uri: url));
    if (method == 'POST' && url.path.startsWith('/api/mail/read/')) {
      final uid = url.path.split('/').last;
      onRead(uid);
      return _CustomHttpClientRequest(
        '{"success":true,"message":"Email marked as read","data":null}',
      );
    }
    if (method == 'GET' && url.path == '/api/mail/unread') {
      final emailsJson = isServerRead()
          ? '[]'
          : '[{"uid":"1","messageId":"3b6427cd-373c-4e45-901a-e1737eb5689b@mail.bnxmail.com","from":"test@bnxmail.com","to":"ramkrish025@bnxmail.com","subject":"INDIA","body":"FACE OF ARMY","htmlBody":"<p>FACE OF ARMY</p>","receivedDate":"2026-12-18T09:35:15.000+00:00","folderName":"INBOX","read":false,"isRead":false}]';
      final count = isServerRead() ? 0 : 1;
      return _CustomHttpClientRequest(
        '{"success":true,"message":"Unread emails fetched successfully","data":{"email":"ramkrish025@bnxmail.com","totalCount":$count,"unreadCount":$count,"emails":$emailsJson}}',
      );
    }
    return _FakeHttpClientRequest();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _CustomHttpClientRequest implements HttpClientRequest {
  final String responseBody;
  _CustomHttpClientRequest(this.responseBody);

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  void add(List<int> data) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<HttpClientResponse> close() async =>
      _FakeHttpClientResponse(responseBody);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  void add(List<int> data) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<HttpClientResponse> close() async => _FakeHttpClientResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final List<int> _bytes;
  _FakeHttpClientResponse([String body = '{"success":true}'])
      : _bytes = utf8.encode(body);

  @override
  int get statusCode => 200;

  @override
  int get contentLength => _bytes.length;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  String get reasonPhrase => 'OK';

  @override
  HttpHeaders get headers => _FakeHttpHeaders();

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable([_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
