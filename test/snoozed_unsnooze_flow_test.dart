import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_bnx_mail/core/widgets/email_body.dart';
import 'package:flutter_bnx_mail/core/widgets/email_tile.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/app_state_provider.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/data/repositories/mail_repository.dart';
import 'package:flutter_bnx_mail/features/inbox/presentation/snooze_scheduler_dialog.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';

class _TestEmailNotifier extends EmailNotifier {
  _TestEmailNotifier(List<EmailModel> initialEmails) : super() {
    state = EmailState(
      emails: initialEmails,
      isLoading: false,
      loadedFolders: const {'Inbox', 'Snoozed'},
    );
  }

  @override
  Future<void> initialLoad({bool background = false}) async {}

  @override
  Future<bool> snoozeEmail(String emailId, DateTime until, String folder) async {
    final nextEmails = state.emails.map((e) {
      if (e.id != emailId) return e;
      final folders = Set<String>.from(e.memberOfFolders)
        ..add('Snoozed')
        ..remove('Inbox')
        ..remove('INBOX');
      return e.copyWith(
        isSnoozed: true,
        snoozeUntil: until,
        memberOfFolders: folders,
      );
    }).toList();
    state = state.copyWith(emails: nextEmails);
    return true;
  }

  @override
  Future<bool> unsnoozeEmail(
    String emailId, {
    String folder = 'INBOX',
  }) async {
    final nextEmails = state.emails.map((e) {
      if (e.id != emailId) return e;
      final folders = Set<String>.from(e.memberOfFolders)
        ..remove('Snoozed')
        ..add('Inbox');
      return e.copyWith(
        isSnoozed: false,
        snoozeUntil: null,
        memberOfFolders: folders,
      );
    }).toList();
    state = state.copyWith(emails: nextEmails);
    return true;
  }
}

void main() {
  final sampleAccount = const AccountModel(
    id: '1',
    name: 'chandran123',
    email: 'chandran123@bnxmail.com',
    avatarColor: Color(0xFF195BAC),
    isActive: true,
  );

  final snoozedEmails = [
    EmailModel(
      id: '101',
      senderName: 'ravinew2004',
      senderEmail: 'ravinew2004@bnxmail.com',
      recipient: 'chandran123@bnxmail.com',
      subject: '123456789',
      body: '1234567890',
      date: DateTime(2026, 12, 7, 14, 0),
      isSnoozed: true,
      snoozeUntil: DateTime.now().add(const Duration(days: 1)),
      memberOfFolders: const {'Snoozed'},
    ),
    EmailModel(
      id: '102',
      senderName: 'ravinew2004',
      senderEmail: 'ravinew2004@bnxmail.com',
      recipient: 'chandran123@bnxmail.com',
      subject: 'hii testing is okay',
      body: '1234567890',
      date: DateTime(2026, 12, 7, 14, 7),
      isSnoozed: true,
      snoozeUntil: DateTime.now().add(const Duration(hours: 5)),
      memberOfFolders: const {'Snoozed'},
    ),
  ];

  testWidgets(
    'Snoozed EmailTile displays Tomorrow snooze label cleanly on desktop',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

    final emailNotifier = _TestEmailNotifier(snoozedEmails);
    final uiNotifier = AppUiNotifier()..selectFolder('Snoozed');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          emailProvider.overrideWith((_) => emailNotifier),
          appUiProvider.overrideWith((_) => uiNotifier),
          activeAccountProvider.overrideWithValue(sampleAccount),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: EmailTile(
              email: snoozedEmails[0],
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('123456789', findRichText: true), findsOneWidget);
    expect(find.textContaining('Tomorrow,'), findsOneWidget);
    emailNotifier.dispose();
  });

  testWidgets(
    'Snoozed EmailBody shows Snoozed badge and Unsnooze button, and tapping Unsnooze removes it from Snoozed list',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

    final emailNotifier = _TestEmailNotifier(snoozedEmails);
    final uiNotifier = AppUiNotifier()..selectFolder('Snoozed');

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('Snoozed List')),
        ),
        GoRoute(
          path: '/snoozed/:id',
          builder: (_, state) => Scaffold(
            body: EmailBody(emailId: state.pathParameters['id']!),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          emailProvider.overrideWith((_) => emailNotifier),
          appUiProvider.overrideWith((_) => uiNotifier),
          activeAccountProvider.overrideWithValue(sampleAccount),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    router.push('/snoozed/102');
    await tester.pumpAndSettle();

    expect(find.text('hii testing is okay'), findsWidgets);
    expect(find.text('Snoozed'), findsWidgets);
    expect(find.text('Unsnooze'), findsOneWidget);

    await tester.tap(find.text('Unsnooze'));
    await tester.pumpAndSettle();

    expect(find.text('Snoozed List'), findsOneWidget);

    final unsnoozed = emailNotifier.state.emails.firstWhere((e) => e.id == '102');
    expect(unsnoozed.isSnoozed, isFalse);
    expect(unsnoozed.snoozeUntil, isNull);
    expect(unsnoozed.memberOfFolders.contains('Snoozed'), isFalse);
    expect(unsnoozed.memberOfFolders.contains('Inbox'), isTrue);

    final remainingSnoozed = emailNotifier.state.emails
        .where((e) => e.isSnoozed || e.memberOfFolders.contains('Snoozed'))
        .toList();
    expect(remainingSnoozed.length, 1);
    expect(remainingSnoozed.first.id, '101');
  });

  testWidgets(
    'SnoozeSchedulerDialog snoozes multiple selected emails, removes from Inbox, and adds to Snoozed',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final inboxEmails = [
        EmailModel(
          id: '201',
          senderName: 'beta',
          senderEmail: 'beta@bnxmail.com',
          recipient: 'chandran123@bnxmail.com',
          subject: 'First selected mail',
          body: 'Body 1',
          date: DateTime(2026, 12, 8, 9, 0),
          memberOfFolders: const {'Inbox'},
        ),
        EmailModel(
          id: '202',
          senderName: 'beta',
          senderEmail: 'beta@bnxmail.com',
          recipient: 'chandran123@bnxmail.com',
          subject: 'Second selected mail',
          body: 'Body 2',
          date: DateTime(2026, 12, 8, 9, 5),
          memberOfFolders: const {'Inbox'},
        ),
      ];

      final emailNotifier = _TestEmailNotifier(inboxEmails);
      final uiNotifier = AppUiNotifier()
        ..selectFolder('Inbox')
        ..toggleEmailSelection('201')
        ..toggleEmailSelection('202');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            emailProvider.overrideWith((_) => emailNotifier),
            appUiProvider.overrideWith((_) => uiNotifier),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => ElevatedButton(
                  onPressed: () {
                    SnoozeSchedulerDialog.show(
                      context,
                      emailIds: ['201', '202'],
                      emailSubject: '2 emails selected',
                      folder: 'Inbox',
                      onSnoozed: () =>
                          ref.read(appUiProvider.notifier).clearSelection(),
                    );
                  },
                  child: const Text('Open Snooze'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Snooze'));
      await tester.pumpAndSettle();

      expect(find.text('Later today'), findsOneWidget);
      expect(find.text('Tomorrow'), findsOneWidget);
      expect(find.text('This weekend'), findsOneWidget);
      expect(find.text('Next week'), findsOneWidget);
      expect(find.text('Select date & time'), findsOneWidget);

      await tester.tap(find.text('Tomorrow'));
      await tester.pumpAndSettle();

      for (final e in emailNotifier.state.emails) {
        expect(e.isSnoozed, isTrue);
        expect(e.snoozeUntil, isNotNull);
        expect(e.memberOfFolders.contains('Snoozed'), isTrue);
        expect(e.memberOfFolders.contains('Inbox'), isFalse);
      }
      expect(uiNotifier.state.selectedEmailIds, isEmpty);
    },
  );

  test('MailRepository snoozeEmail & unsnoozeEmail send expected endpoints, query params, and logs', () async {
    final recordedRequests = <Uri>[];
    final logs = <String>[];

    await HttpOverrides.runZoned(
      () async {
        await runZoned(
          () async {
            final wakeUp = DateTime.utc(2026, 12, 9, 2, 30);
            await MailRepository.snoozeEmail('Inbox_555', wakeUp, 'Inbox');
            await MailRepository.unsnoozeEmail('Snoozed_555', folder: 'Snoozed');
          },
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => logs.add(line),
          ),
        );
      },
      createHttpClient: (_) => _RecordingHttpClient(recordedRequests),
    );

    expect(recordedRequests.length, 2);
    expect(recordedRequests[0].path, '/api/mail/snooze/555');
    expect(recordedRequests[0].queryParameters['folder'], 'INBOX');
    expect(
      recordedRequests[0].queryParameters['wakeUpAt'],
      '2026-12-09T02:30:00.000Z',
    );
    expect(recordedRequests[1].path, '/api/mail/snooze/555');
    expect(recordedRequests[1].queryParameters['folder'], 'Snoozed');
    expect(recordedRequests[1].queryParameters['wakeUpAt'], isNotEmpty);

    expect(logs.any((l) => l.contains('[SNOOZE SUCCESS]')), isTrue);
    expect(logs.any((l) => l.contains('[UNSNOOZE SUCCESS]')), isTrue);
  });
}

class _RecordingHttpClient implements HttpClient {
  final List<Uri> recorded;
  _RecordingHttpClient(this.recorded);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    recorded.add(url);
    return _FakeHttpClientRequest();
  }

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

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
