import '../test/support/account_test_support.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/core/network/token_service.dart';
import 'package:flutter_bnx_mail/core/network/session_coordinator.dart';
import 'package:flutter_bnx_mail/data/account_hydration_coordinator.dart';
import 'package:flutter_bnx_mail/core/router/router.dart';
import 'package:flutter_bnx_mail/core/widgets/bnx_animations.dart';
import 'package:flutter_bnx_mail/core/widgets/top_search_bar.dart';
import 'package:flutter_bnx_mail/features/dashboard/presentation/dashboard_shell.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/app_state_provider.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';

const _mailbox = 'casey@bnxmail.com';

final class _SessionFiles extends IOOverrides {
  _SessionFiles(this.directory);

  final Directory directory;

  @override
  File createFile(String path) => super.createFile(
    path.endsWith('.bnx_local_store.json')
        ? '${directory.path}/session.json'
        : path,
  );
}

class _MailboxApi {
  final paths = <String>[];
  final approved = <String>{'approved@bnxmail.com'};
  final sends = <Map<String, dynamic>>[];
  Completer<void>? casboxResponse;
  bool failNextSend = true;

  Map<String, dynamic> message(
    int id,
    String sender,
    String subject, {
    String to = _mailbox,
    String? category,
    bool starred = false,
  }) => {
    'uid': id,
    'messageId': 'message-$id',
    'senderEmail': sender,
    'senderName': 'Casey',
    'to': to,
    'subject': subject,
    'date': '2026-12-16T10:00:00Z',
    'category': ?category,
    if (starred) 'isStarred': true,
  };

  List<Map<String, dynamic>> get casbox => [
    {
      'id': 51,
      'senderEmail': 'casey@partner.example',
      'receiverEmail': _mailbox,
      'subject': 'Request from external Casey',
      'body': 'Please accept this message',
      'timestamp': '2026-12-18T09:20:00Z',
      'status': 'DELIVERED',
    },
    {
      'id': 52,
      'senderEmail': 'approved@bnxmail.com',
      'receiverEmail': _mailbox,
      'subject': 'Already approved',
      'body': 'A regular conversation',
      'timestamp': '2026-12-18T09:20:00Z',
      'status': 'SEEN',
    },
    {
      'id': 53,
      'senderEmail': _mailbox,
      'receiverEmail': 'outgoing@bnxmail.com',
      'subject': 'Outgoing Casbox',
      'body': 'This belongs to Messages',
      'timestamp': '2026-12-18T09:20:00Z',
      'status': 'SENT',
    },
  ];

  Future<http.Response> respond(http.Request request) async {
    final path = request.url.path;
    paths.add('${request.method} $path');
    if (path == '/api/casbox') await casboxResponse?.future;
    final offer = message(
      1,
      'recruiter@example.org',
      'Employment offer letter',
    );
    final starred = message(
      2,
      'friend@example.org',
      'Starred only',
      starred: true,
    );
    final incoming = message(
      3,
      'casey@partner.example',
      'Received with same name',
    );
    final sent = message(
      4,
      _mailbox,
      'Actual outgoing',
      to: 'team@example.org',
    );
    final important = message(
      5,
      'team@example.org',
      'Important without a star',
    );
    final promo = message(6, 'store@example.org', 'Seasonal newsletter');
    final data = switch (path) {
      '/api/mail/inbox' => [offer, starred, incoming, important],
      '/api/mail/sent' => [incoming, sent],
      '/api/mail/starred' => [starred],
      '/api/mail/important' => [important],
      '/api/mail/category/promotions' => {
        'emails': [
          {...offer, 'category': 'promotions'},
          promo,
        ],
      },
      '/api/casbox' => casbox,
      '/api/users/settings' => _settings(request),
      '/api/templates' => [
        {
          'id': 'template-41',
          'title': 'Saved support template',
          'subject': 'Support follow-up',
          'body': 'Here is the requested update.',
        },
      ],
      '/api/signatures' => [
        {
          'id': 'signature-52',
          'name': 'Support signature',
          'content': '<p>Regards,<br>Casey Support</p>',
          'isDefault': true,
        },
      ],
      _ when path.startsWith('/api/casbox/thread/') =>
        casbox
            .where(
              (message) =>
                  message['senderEmail'] == request.url.pathSegments.last,
            )
            .toList(),
      '/api/casbox/send' => _send(request),
      _ => [],
    };
    if (path == '/api/casbox/send' && data == null) {
      return http.Response('{"message":"Fixture send failed"}', 503);
    }
    return http.Response(
      jsonEncode({'data': data}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  Map<String, dynamic> _settings(http.Request request) {
    if (request.method == 'PATCH') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      approved
        ..clear()
        ..addAll((body['casboxAccepted'] as List).cast<String>());
    }
    return {'casboxAccepted': approved.toList()};
  }

  Map<String, dynamic>? _send(http.Request request) {
    sends.add(jsonDecode(request.body) as Map<String, dynamic>);
    if (failNextSend) {
      failNextSend = false;
      return null;
    }
    return {'id': 90};
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    registerMobileMailboxTests([TargetPlatform.android], onDevice: true);
  } else if (Platform.isIOS) {
    registerMobileMailboxTests([TargetPlatform.iOS], onDevice: true);
  }
}

void registerMobileMailboxTests(
  List<TargetPlatform> platforms, {
  bool onDevice = false,
}) {
  for (final platform in platforms) {
    testWidgets('${platform.name}: mobile section fade and rapid navigation', (
      tester,
    ) async {
      await _withMailbox(tester, platform, onDevice, signedIn: true, (
        api,
      ) async {
        final viewport = find.byType(BNXMobileSectionTransition);
        final outgoing = find.descendant(
          of: viewport,
          matching: find.byWidgetPredicate(
            (widget) => widget is RawImage && widget.opacity != null,
          ),
        );
        final shell = find
            .descendant(
              of: find.byType(DashboardShell),
              matching: find.byType(Scaffold),
            )
            .first;
        Finder bottomBar() =>
            find.byWidget(tester.widget<Scaffold>(shell).bottomNavigationBar!);
        final viewportBounds = tester.getRect(viewport);
        final barBounds = tester.getRect(bottomBar());

        Future<void> selectTab(String label, String path) async {
          await tester.tap(
            find.descendant(
              of: bottomBar(),
              matching: find.bySemanticsLabel(label),
            ),
          );
          await tester.pump();
          expect(goRouter.state.uri.path, path);
          expect(tester.getRect(viewport), viewportBounds);
          expect(tester.getRect(bottomBar()), barBounds);
          expect(find.byType(BNXSectionTransition), findsNothing);
          expect(outgoing, findsOneWidget);
          expect(tester.getRect(outgoing), viewportBounds);
          expect(
            find.byType(TopSearchBar),
            path == '/home' ? findsOneWidget : findsNothing,
          );
        }

        final response = api.casboxResponse = Completer<void>();
        try {
          await selectTab('Casbox', '/colab');
          if (onDevice) {
            final frame = tester.widget<RawImage>(outgoing).image!.clone();
            try {
              final pixels = await frame.toByteData();
              expect(
                pixels!.getUint8(3),
                255,
                reason: 'Opaque safe-area pixel',
              );
            } finally {
              frame.dispose();
            }
          }
          for (var frame = 0; frame < 60; frame++) {
            if (api.paths.contains('GET /api/casbox')) break;
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(api.paths, contains('GET /api/casbox'));
          await selectTab('Profile', '/profile');
          await selectTab('Casbox', '/colab');
          await selectTab('Mail', '/home');
          await selectTab('Profile', '/profile');
          await selectTab('Mail', '/home');
        } finally {
          response.complete();
        }

        await tester.pumpAndSettle();
        expect(outgoing, findsNothing);
        expect(find.text('Employment offer letter'), findsOneWidget);

        for (final path in [
          '/settings',
          '/help',
          '/analytics',
          '/manage-labels',
        ]) {
          goRouter.go(path);
          await tester.pump();
          expect(goRouter.state.uri.path, path);
          expect(tester.getRect(viewport), viewportBounds);
          expect(outgoing, findsOneWidget);
          await tester.pump(const Duration(milliseconds: 250));
          expect(outgoing, findsNothing);
        }
        await _settle(tester);
      });
    });

    testWidgets('${platform.name}: mailbox categories, Sent and Important', (
      tester,
    ) async {
      await _withMailbox(tester, platform, onDevice, (api) async {
        expect(find.text('Employment offer letter'), findsOneWidget);

        await _tap(tester, find.text('Sent'));
        expect(find.text('Actual outgoing'), findsOneWidget);
        expect(find.text('Received with same name'), findsNothing);

        await _folder(tester, 'Promotions');
        expect(find.text('Seasonal newsletter'), findsOneWidget);
        expect(find.text('Employment offer letter'), findsNothing);
        expect(api.paths, contains('GET /api/mail/category/promotions'));

        await _folder(tester, 'Job Mails');
        expect(find.text('Employment offer letter'), findsOneWidget);
        expect(find.text('Seasonal newsletter'), findsNothing);

        await _folder(tester, 'Important');
        expect(find.text('Important without a star'), findsOneWidget);
        expect(find.text('Starred only'), findsNothing);
        expect(api.paths, contains('GET /api/mail/important'));

        await _folder(tester, 'Starred');
        expect(find.text('Starred only'), findsOneWidget);
        expect(find.text('Important without a star'), findsNothing);
      });
    });

    testWidgets(
      '${platform.name}: Casbox request lifecycle and signed template send',
      (tester) async {
        await _withMailbox(tester, platform, onDevice, (api) async {
          await _tap(tester, find.byIcon(Icons.chat_bubble_rounded));
          expect(
            find.textContaining('Already approved', findRichText: true),
            findsOneWidget,
          );
          expect(
            find.textContaining('Outgoing Casbox', findRichText: true),
            findsOneWidget,
          );
          expect(
            find.textContaining(
              'Request from external Casey',
              findRichText: true,
            ),
            findsNothing,
          );

          await _tap(tester, find.text('Requests'));
          expect(
            find.textContaining(
              'Request from external Casey',
              findRichText: true,
            ),
            findsOneWidget,
          );
          expect(
            find.textContaining('Already approved', findRichText: true),
            findsNothing,
          );
          expect(
            find.textContaining('Outgoing Casbox', findRichText: true),
            findsNothing,
          );
          await _tap(
            tester,
            find.textContaining(
              'Request from external Casey',
              findRichText: true,
            ),
          );
          expect(find.text('Accept'), findsOneWidget);
          await tester.pump(const Duration(seconds: 4));
          expect(find.text('Accept'), findsOneWidget);
          await _tap(tester, find.text('Accept'));
          expect(api.approved, contains('casey@partner.example'));
          expect(find.text('Accept'), findsNothing);
          await _tap(tester, find.text('Back'));
          expect(
            find.textContaining(
              'Request from external Casey',
              findRichText: true,
            ),
            findsOneWidget,
          );

          await _tap(tester, find.byType(FloatingActionButton));
          final recipient = find.byWidgetPredicate(
            (widget) =>
                widget is TextField &&
                widget.decoration?.hintText == 'Casbox Contact Email',
          );
          expect(
            recipient,
            findsOneWidget,
            reason:
                'Route: ${goRouter.state.uri}, '
                'fields: ${tester.widgetList<TextField>(find.byType(TextField)).map((field) => field.decoration?.hintText).toList()}',
          );
          await tester.enterText(recipient, 'approved@bnxmail.com');
          FocusManager.instance.primaryFocus?.unfocus();
          await _settle(tester);
          await _tap(tester, find.byTooltip('More options'));
          await _tap(tester, find.text('Templates'));
          await _tap(tester, find.text('Saved support template'));
          expect(find.text('Support follow-up'), findsOneWidget);
          expect(find.text('Here is the requested update.'), findsOneWidget);
          await _tap(tester, find.byTooltip('More options'));
          await _tap(tester, find.text('Signature'));
          await _tap(tester, find.text('Support signature'));
          expect(find.text('Regards,\nCasey Support'), findsOneWidget);

          await _tap(tester, find.text('Send via Casbox'));
          expect(
            find.text('Could not send Casbox message. Try again.'),
            findsOneWidget,
          );
          expect(find.text('Support follow-up'), findsOneWidget);
          await _tap(tester, find.text('Send via Casbox'));
          expect(api.sends, hasLength(2));
          expect(api.sends.last, {
            'receiverEmail': 'approved@bnxmail.com',
            'subject': 'Support follow-up',
            'body':
                'Here is the requested update.\n\n--\nRegards,\nCasey Support',
          });
          expect(find.text('Send via Casbox'), findsNothing);
        });
      },
    );
  }
}

Future<void> _withMailbox(
  WidgetTester tester,
  TargetPlatform platform,
  bool onDevice,
  Future<void> Function(_MailboxApi api) verify, {
  bool signedIn = false,
}) async {
  final directory = Directory.systemTemp.createTempSync('bnx-mailbox-test-');
  addTearDown(() => directory.deleteSync(recursive: true));
  if (!onDevice) {
    debugDefaultTargetPlatformOverride = platform;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
  }
  final api = _MailboxApi();
  final server = onDevice ? await _serveMailbox(api) : null;
  dotenv.testLoad(fileInput: 'BASE_URL=http://127.0.0.1:${server?.port ?? 1}');
  if (!onDevice && signedIn) {
    final interceptor = InterceptorsWrapper(
      onRequest: (options, handler) async {
        final request = http.Request(options.method, options.uri);
        if (options.data != null) request.body = jsonEncode(options.data);
        final fixture = await api.respond(request);
        final response = Response(
          requestOptions: options,
          statusCode: fixture.statusCode,
          data: jsonDecode(fixture.body),
        );
        if (fixture.statusCode >= 400) {
          handler.reject(
            DioException.badResponse(
              statusCode: fixture.statusCode,
              requestOptions: options,
              response: response,
            ),
          );
        } else {
          handler.resolve(response);
        }
      },
    );
    ApiClient.dio.interceptors.insert(0, interceptor);
    addTearDown(() => ApiClient.dio.interceptors.remove(interceptor));
  }

  Future<void> exerciseApp() async {
    Future<void> seed() async {
      FlutterSecureStorage.setMockInitialValues({});
      await TokenService.clearAll();
      if (signedIn) {
        await activateAccount(
          _mailbox,
          'integration-access-token',
          refreshToken: 'integration-refresh-token',
        );
        await TokenService.saveUserInfo(email: _mailbox, name: 'Casey');
      }
    }

    if (onDevice) {
      await seed();
    } else {
      await tester.runAsync(() => seed().timeout(const Duration(seconds: 8)));
    }
    final container = ProviderContainer(
      overrides: [
        activeAccountProvider.overrideWithValue(
          const AccountModel(
            id: _mailbox,
            email: _mailbox,
            name: 'Casey',
            avatarColor: Colors.blue,
            isActive: true,
          ),
        ),
      ],
    );
    try {
      if (!onDevice && signedIn) {
        await tester.runAsync(() async {
          final accounts = container.read(accountsProvider.notifier);
          final session = AccountSessionManager.instance.activeSession!;
          await container
              .read(accountHydrationProvider)
              .hydrate(session, accounts);
        });
      }
      container.read(appUiProvider.notifier).selectFolder('Inbox');
      goRouter.go('/home');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: goRouter),
        ),
      );
      await _settle(tester);
      await verify(api);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      AccountSessionManager.instance.reset();
    }
  }

  try {
    await IOOverrides.runWithIOOverrides(
      () => onDevice
          ? exerciseApp()
          : http.runWithClient(exerciseApp, () => MockClient(api.respond)),
      _SessionFiles(directory),
    );
  } finally {
    await server?.close(force: true);
    if (!onDevice) {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  }
}

Future<HttpServer> _serveMailbox(_MailboxApi api) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((incoming) async {
    final request = http.Request(incoming.method, incoming.requestedUri)
      ..body = await utf8.decoder.bind(incoming).join();
    final result = await api.respond(request);
    final response = incoming.response..statusCode = result.statusCode;
    result.headers.forEach(response.headers.set);
    response.add(result.bodyBytes);
    await response.close();
  });
  return server;
}

Future<void> _settle(WidgetTester tester) async {
  if (Platform.isAndroid || Platform.isIOS) {
    await tester.pump(const Duration(milliseconds: 500));
  }
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await _settle(tester);
}

Future<void> _folder(WidgetTester tester, String name) async {
  await _tap(tester, find.byTooltip('Main menu'));
  final drawer = find.byType(Drawer).last;
  Finder item(String label) =>
      find.descendant(of: drawer, matching: find.text(label));
  final scrollable = find
      .descendant(of: drawer, matching: find.byType(Scrollable))
      .first;
  if (name == 'Important' && item(name).evaluate().isEmpty) {
    final showMore = item('Show more');
    if (showMore.evaluate().isEmpty) {
      await tester.scrollUntilVisible(showMore, 140, scrollable: scrollable);
    }
    await _tap(tester, showMore);
  }
  final folder = item(name);
  if (folder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(folder, 140, scrollable: scrollable);
  }
  await _tap(tester, folder);
}
