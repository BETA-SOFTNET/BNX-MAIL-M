import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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

  test('markRead/markUnread use documented mark-read/mark-unread with folder', () async {
    await record(() async {
      await MailRepository.markRead('Inbox_101', 'Inbox');
      await MailRepository.markUnread('Inbox_102', 'Inbox');
    });

    expect(recorded[0].method, 'POST');
    expect(recorded[0].uri.path, '/api/mail/mark-read/101');
    expect(recorded[0].uri.queryParameters['folder'], 'Inbox');

    expect(recorded[1].method, 'POST');
    expect(recorded[1].uri.path, '/api/mail/mark-unread/102');
    expect(recorded[1].uri.queryParameters['folder'], 'Inbox');
  });

  test('restoreFromTrash and unarchiveEmail include folder query parameter', () async {
    await record(() async {
      await MailRepository.restoreFromTrash('Trash_201');
      await MailRepository.unarchiveEmail('Archive_202');
    });

    expect(recorded[0].uri.path, '/api/mail/restore/201');
    expect(recorded[0].uri.queryParameters['folder'], 'Trash');

    expect(recorded[1].uri.path, '/api/mail/unarchive/202');
    expect(recorded[1].uri.queryParameters['folder'], 'Archive');
  });

  test('snoozeEmail sends snoozeUntil (documented parameter)', () async {
    final until = DateTime.utc(2026, 12, 9, 2, 30);
    await record(() => MailRepository.snoozeEmail('Inbox_301', until, 'Inbox'));

    expect(recorded[0].method, 'POST');
    expect(recorded[0].uri.path, '/api/mail/snooze/301');
    expect(
      recorded[0].uri.queryParameters['snoozeUntil'],
      '2026-12-09T02:30:00.000Z',
    );
  });

  test('cancelScheduledEmail uses DELETE /api/mail/scheduled/{id}', () async {
    await record(() => MailRepository.cancelScheduledEmail('Scheduled_401'));

    expect(recorded[0].method, 'DELETE');
    expect(recorded[0].uri.path, '/api/mail/scheduled/401');
  });

  test('emptyTrash uses DELETE /api/mail/empty-trash', () async {
    await record(() => MailRepository.emptyTrash());

    expect(recorded[0].method, 'DELETE');
    expect(recorded[0].uri.path, '/api/mail/empty-trash');
  });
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
  final _bytes = utf8.encode('{"success":true}');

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
