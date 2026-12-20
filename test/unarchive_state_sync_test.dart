import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';

/// Regression coverage for the Archive -> Inbox unarchive flow:
///  * the restored email is removed from Archive state and appears in Inbox
///  * the server UID for the destination folder is adopted (Archive id 11 ->
///    Inbox uid 7)
///  * a local folder mutation forces the next auto-sync to reconcile folder
///    membership even when date/read/star fields did not change
///
/// All HTTP is intercepted with a recording [HttpClient]; no real backend call
/// is made.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final recorded = <({String method, Uri uri})>[];

  const archivedId = '11';
  const restoredUid = '7';
  const messageId = 'unarchive-regression-11@bnxmail.com';

  Map<String, dynamic> archivedEmail() => {
    'uid': archivedId,
    'messageId': messageId,
    'senderName': 'Ravi Kumar',
    'senderEmail': 'ravi@bnxmail.com',
    'recipient': 'chandran123@bnxmail.com',
    'subject': 'Unarchive me',
    'body': 'Please restore this message.',
    'date': '2026-12-19T10:00:00.000Z',
    'isRead': true,
    'isArchived': true,
  };

  Map<String, dynamic> restoredEmail() => {
    'uid': restoredUid,
    'messageId': messageId,
    'senderName': 'Ravi Kumar',
    'senderEmail': 'ravi@bnxmail.com',
    'recipient': 'chandran123@bnxmail.com',
    'subject': 'Unarchive me',
    'body': 'Please restore this message.',
    'date': '2026-12-19T10:00:00.000Z',
    'isRead': true,
  };

  String responseFor(Uri uri) {
    if (uri.path == '/api/mail/archive') {
      return json.encode({'data': {'emails': [], 'totalCount': 0}});
    }
    if (uri.path == '/api/mail/inbox') {
      return json.encode({
        'data': {'emails': [restoredEmail()], 'totalCount': 1},
      });
    }
    return json.encode({'success': true});
  }

  Future<T> withHttp<T>(Future<T> Function() body) => HttpOverrides.runZoned(
    body,
    createHttpClient: (_) => _RoutingHttpClient(recorded, responseFor),
  );

  EmailNotifier notifierWithArchivedEmail() {
    final notifier = EmailNotifier();
    final archived = EmailModel.fromJson(archivedEmail(), folder: 'Archive');
    notifier.state = EmailState(
      emails: [archived],
      isLoading: false,
      loadedFolders: const {'Archive'},
    );
    return notifier;
  }

  setUp(() => recorded.clear());

  test('unarchiveEmail clears Archive state, restores Inbox item with server UID', () async {
    final notifier = notifierWithArchivedEmail();
    addTearDown(notifier.dispose);

    final ok = await withHttp(() => notifier.unarchiveEmail(archivedId));

    expect(ok, isTrue, reason: 'backend unarchive returned 200');

    final emails = notifier.state.emails;
    expect(
      emails.any((e) => e.isArchive || e.memberOfFolders.contains('Archive')),
      isFalse,
      reason: 'no email may remain tagged as Archive after unarchive',
    );
    final restored = emails.firstWhere(
      (e) => e.memberOfFolders.contains('Inbox'),
      orElse: () => throw StateError('restored email missing from Inbox state'),
    );
    expect(restored.id, restoredUid, reason: 'Inbox UID must be adopted');
    expect(restored.messageId, messageId);
    expect(restored.isArchive, isFalse);

    // The move must be confirmed and both affected folders reconciled.
    expect(recorded.map((r) => r.uri.path), contains('/api/mail/unarchive/11'));
    expect(
      recorded
          .where((r) => r.uri.path == '/api/mail/unarchive/11')
          .first
          .uri
          .queryParameters['folder'],
      'Archive',
    );
    expect(recorded.map((r) => r.uri.path), contains('/api/mail/archive'));
    expect(recorded.map((r) => r.uri.path), contains('/api/mail/inbox'));
  });

  test('auto-sync reconciles folder membership after a folder mutation even with unchanged fields', () async {
    final notifier = notifierWithArchivedEmail();
    addTearDown(notifier.dispose);

    // Trigger a local folder mutation flag without touching the archived email
    // (the id is not in state, so only the pending-mutation flag is set).
    await withHttp(() async {
      notifier.deleteEmail('missing-email-id', 'Inbox');
    });

    // Server now returns the same message in Inbox with identical date/read/
    // star fields. Without the mutation flag the diff would skip this rebuild.
    await withHttp(() => notifier.syncInbox());

    final emails = notifier.state.emails;
    expect(emails, hasLength(1));
    final restored = emails.single;
    expect(restored.id, restoredUid, reason: 'stale Archive id must be replaced');
    expect(restored.isArchive, isFalse);
    expect(restored.memberOfFolders, contains('Inbox'));
    expect(restored.memberOfFolders, isNot(contains('Archive')));
  });

  test('forced folder refresh adopts the destination-folder UID', () async {
    final notifier = notifierWithArchivedEmail();
    addTearDown(notifier.dispose);

    await withHttp(() => notifier.forceRefreshFolder('Inbox'));

    final emails = notifier.state.emails;
    expect(emails, hasLength(1));
    expect(emails.single.id, restoredUid);
    expect(emails.single.memberOfFolders, contains('Inbox'));
  });
}

class _RoutingHttpClient implements HttpClient {
  final List<({String method, Uri uri})> recorded;
  final String Function(Uri uri) responseFor;

  _RoutingHttpClient(this.recorded, this.responseFor);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    recorded.add((method: method, uri: url));
    return _RoutingHttpClientRequest(method, url, responseFor);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RoutingHttpClientRequest implements HttpClientRequest {
  @override
  final String method;

  @override
  final Uri uri;

  final String Function(Uri uri) responseFor;

  _RoutingHttpClientRequest(this.method, this.uri, this.responseFor);

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  void add(List<int> data) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<HttpClientResponse> close() async =>
      _RoutingHttpClientResponse(responseFor(uri));

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RoutingHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final List<int> _bytes;

  _RoutingHttpClientResponse(String body) : _bytes = utf8.encode(body);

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
