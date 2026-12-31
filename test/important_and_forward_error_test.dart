import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/core/network/api_exception.dart';
import 'package:flutter_bnx_mail/core/widgets/compose_dialog.dart';
import 'package:flutter_bnx_mail/core/widgets/email_body.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/data/repositories/mail_repository.dart';
import 'package:flutter_bnx_mail/data/settings_provider.dart';
import 'package:flutter_bnx_mail/features/profile/presentation/manage_account_screen.dart';
import 'package:flutter_bnx_mail/features/settings/presentation/settings_screen.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';
import 'package:flutter_bnx_mail/models/label_model.dart';
import 'package:flutter_bnx_mail/models/user_settings_model.dart';
import 'package:flutter_bnx_mail/data/app_state_provider.dart';
import 'package:flutter_bnx_mail/two_fa_export_bundle_Beta_account/network/two_fa_api_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _EmailFixture extends EmailNotifier {
  _EmailFixture(EmailModel message) {
    state = EmailState(emails: [message]);
  }
}

class _CapturingAdapter implements HttpClientAdapter {
  _CapturingAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const account = AccountModel(
    id: 'user',
    email: 'ramkrish027@bnxmail.com',
    name: 'Ramkrish',
    avatarColor: Colors.blue,
    isActive: true,
  );

  EmailModel sampleEmail({Set<String> folders = const {'Inbox'}}) => EmailModel(
    id: '42',
    senderName: 'test',
    senderEmail: 'test@bnxmail.com',
    recipient: 'ramkrish027@bnxmail.com',
    subject: 'FALL',
    body: 'DOLL',
    htmlBody: '<p>DOLL</p>',
    date: DateTime(2026, 12, 30, 12, 43),
    memberOfFolders: folders,
  );

  Widget detailApp(EmailModel message) => ProviderScope(
    overrides: [
      activeAccountProvider.overrideWithValue(account),
      emailProvider.overrideWith((ref) => _EmailFixture(message)),
    ],
    child: MaterialApp(
      home: Scaffold(body: EmailBody(emailId: message.id)),
    ),
  );

  test('EmailModel.fromJson parses isImportant from flag or label', () {
    final fromFlag = EmailModel.fromJson({
      'uid': '1',
      'subject': 'Important flag',
      'isImportant': true,
    }, folder: 'Inbox');
    expect(fromFlag.isImportant, isTrue);

    final fromLabel = EmailModel.fromJson({
      'uid': '2',
      'subject': 'Important label',
      'labels': ['Important'],
    }, folder: 'Inbox');
    expect(fromLabel.isImportant, isTrue);
  });

  test('MailRepository.sendEmail throws ApiException on failed body', () async {
    final originalAdapter = ApiClient.dio.httpClientAdapter;
    ApiClient.dio.httpClientAdapter = _CapturingAdapter((_) {
      return _jsonResponse({
        'success': false,
        'message':
            'Invalid Addresses | invalid=ramkrish@bnxmail.com [SMTP 550 5.1.1]',
      });
    });
    addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

    await expectLater(
      MailRepository.sendEmail(
        to: 'ramkrish@bnxmail.com',
        subject: 'Fwd: FALL',
        content: 'DOLL',
      ),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          contains('Invalid Addresses'),
        ),
      ),
    );
  });

  test(
    'MailRepository.toggleImportant calls /api/mail/important and falls back on 404',
    () async {
      final originalAdapter = ApiClient.dio.httpClientAdapter;
      final paths = <String>[];
      ApiClient.dio.httpClientAdapter = _CapturingAdapter((options) {
        paths.add(options.path);
        if (options.path == '/api/mail/important/42') {
          return _jsonResponse({'error': 'Not found'}, statusCode: 404);
        }
        return _jsonResponse({'success': true});
      });
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      await MailRepository.toggleImportant('42', 'Inbox', true);

      expect(paths, ['/api/mail/important/42', '/api/mail/labels/apply/42']);
    },
  );

  testWidgets('EmailBody shows Mark as important button on desktop toolbar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final originalAdapter = ApiClient.dio.httpClientAdapter;
    ApiClient.dio.httpClientAdapter = _CapturingAdapter(
      (_) => _jsonResponse({}),
    );
    addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

    await tester.pumpWidget(detailApp(sampleEmail()));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Mark as important'), findsOneWidget);
  });

  testWidgets(
    'EmailBody shows Mark as important in mobile top toolbar and not in overflow menu',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _CapturingAdapter(
        (_) => _jsonResponse({}),
      );
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      await tester.pumpWidget(detailApp(sampleEmail()));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Mark as important'), findsOneWidget);
      expect(find.byTooltip('Add star'), findsOneWidget);
      expect(find.byTooltip('Snooze'), findsOneWidget);
      expect(find.byTooltip('Labels'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Add star'), findsNothing);
      expect(find.text('Mark as important'), findsNothing);
      expect(find.text('Snooze'), findsNothing);
      expect(find.text('Labels'), findsNothing);
      expect(find.text('Suggested replies'), findsNothing);
    },
  );

  testWidgets(
    'Forwarding to an invalid address shows the server error in a SnackBar',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const smtpError =
          'Invalid Addresses | invalid=ramkrish@bnxmail.com [SMTP 550 5.1.1]';

      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _CapturingAdapter((options) {
        if (options.path == '/api/mail/send') {
          return _jsonResponse({'message': smtpError}, statusCode: 400);
        }
        return _jsonResponse({});
      });
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      await tester.pumpWidget(detailApp(sampleEmail()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Forward'));
      await tester.pumpAndSettle();

      final toField = find.byType(TextField).first;
      await tester.enterText(toField, 'ramkrish@bnxmail.com');
      await tester.pump();

      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Invalid Addresses'), findsOneWidget);
    },
  );

  test(
    'MailRepository.checkPendingSendResult returns errorMessage when pending status is FAILED',
    () async {
      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _CapturingAdapter((options) {
        expect(
          options.path,
          '/api/mail/pending/20d370cc-7fbc-4c30-ad78-cce94017aefd',
        );
        return _jsonResponse({
          'success': true,
          'message': 'Pending email details',
          'data': {
            'sendId': '20d370cc-7fbc-4c30-ad78-cce94017aefd',
            'status': 'FAILED',
            'errorMessage':
                'Failed to send email: Invalid Addresses | invalid=t@bnxmail.com [SMTP 550 5.1.1]',
            'remainingSeconds': 0,
          },
        });
      });
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      final err = await MailRepository.checkPendingSendResult(
        '20d370cc-7fbc-4c30-ad78-cce94017aefd',
        initialDelay: Duration.zero,
      );

      expect(err, contains('Invalid Addresses'));
      expect(err, contains('t@bnxmail.com'));
    },
  );

  testWidgets('Discarding inline draft asks for confirmation before closing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final originalAdapter = ApiClient.dio.httpClientAdapter;
    ApiClient.dio.httpClientAdapter = _CapturingAdapter(
      (_) => _jsonResponse({}),
    );
    addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

    await tester.pumpWidget(detailApp(sampleEmail()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Discard draft'));
    await tester.pumpAndSettle();

    expect(find.text('Discard this email?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Discard this email?'), findsNothing);
    expect(find.byTooltip('Discard draft'), findsOneWidget);

    await tester.tap(find.byTooltip('Discard draft'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Discard draft'), findsNothing);
  });

  test('UserSettings parses defaultReplyBehavior variants', () {
    expect(
      UserSettings.fromJson({'defaultReplyBehavior': 'replyAll'}).isReplyAllDefault,
      isTrue,
    );
    expect(
      UserSettings.fromJson({'defaultReplyBehavior': 'reply_all'}).isReplyAllDefault,
      isTrue,
    );
    expect(
      UserSettings.fromJson({'defaultReplyBehavior': 'reply'}).isReplyAllDefault,
      isFalse,
    );
  });

  testWidgets(
    'Reply All includes sender in To and other To/CC recipients in CC, and respects defaultReplyBehavior',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Map<String, dynamic>? sentPayload;
      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _CapturingAdapter((options) {
        if (options.path == '/api/mail/send' && options.data is Map) {
          sentPayload = Map<String, dynamic>.from(options.data as Map);
          return _jsonResponse({'status': 'SENT'});
        }
        return _jsonResponse({});
      });
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      final multiRecipientEmail = EmailModel(
        id: '99',
        senderName: 'Alice',
        senderEmail: 'alice@bnxmail.com',
        recipient: 'bob@bnxmail.com, ramkrish027@bnxmail.com',
        cc: 'carol@bnxmail.com',
        subject: 'Project Sync',
        body: 'Hello team',
        htmlBody: '<p>Hello team</p>',
        date: DateTime(2026, 12, 30, 12, 43),
        memberOfFolders: const {'Inbox'},
      );

      final settingsNotifier = _SettingsFixture(
        const UserSettings(defaultReplyBehavior: 'replyAll'),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeAccountProvider.overrideWithValue(account),
            emailProvider.overrideWith((ref) => _EmailFixture(multiRecipientEmail)),
            settingsProvider.overrideWith((ref) => settingsNotifier),
          ],
          child: const MaterialApp(
            home: Scaffold(body: EmailBody(emailId: '99')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default button reflects Reply all setting
      expect(find.text('Reply all'), findsOneWidget);
      await tester.tap(find.text('Reply all'));
      await tester.pumpAndSettle();

      // To = alice@bnxmail.com, Cc = bob@bnxmail.com, carol@bnxmail.com
      expect(find.text('alice@bnxmail.com'), findsOneWidget);
      expect(find.text('Cc:'), findsOneWidget);
      expect(find.text('bob@bnxmail.com, carol@bnxmail.com'), findsOneWidget);

      // Type body and send
      final bodyField = find.byType(TextField).last;
      await tester.enterText(bodyField, 'Thanks everyone!');
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();

      expect(sentPayload, isNotNull);
      expect(sentPayload!['to'], ['alice@bnxmail.com']);
      expect(sentPayload!['cc'], ['bob@bnxmail.com', 'carol@bnxmail.com']);
    },
  );

  testWidgets(
    'Labels & Sidebar settings renders Sidebar pills, Categories, and Labels with custom labels without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _CapturingAdapter((options) {
        if (options.path == '/api/labels/system-settings') {
          return _jsonResponse({
            'success': true,
            'message': 'System label settings fetched successfully',
            'data': {
              'settings': [
                {'labelName': 'INBOX', 'showInLabelList': true},
                {'labelName': 'STARRED', 'showInLabelList': true},
                {'labelName': 'SNOOZED', 'showInLabelList': true},
                {'labelName': 'IMPORTANT', 'showInLabelList': true},
                {'labelName': 'SENT', 'showInLabelList': true},
                {'labelName': 'SCHEDULED', 'showInLabelList': true},
                {'labelName': 'DRAFTS', 'showInLabelList': true},
                {'labelName': 'ALL_MAIL', 'showInLabelList': true},
                {'labelName': 'SPAM', 'showInLabelList': true},
                {'labelName': 'TRASH', 'showInLabelList': true},
              ],
            },
          });
        }
        return _jsonResponse({'success': true, 'data': {}});
      });
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      final labelsNotifier = _CustomLabelsFixture([
        const LabelModel(id: '1', name: 'finance', color: Color(0xFFF59E0B)),
        const LabelModel(id: '2', name: 'new', color: Color(0xFF10B981)),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeAccountProvider.overrideWithValue(account),
            customLabelsProvider.overrideWith((ref) => labelsNotifier),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Labels & Sidebar').last);
      await tester.pumpAndSettle();

      expect(find.text('Sidebar'), findsOneWidget);
      expect(find.text('Categories'), findsOneWidget);
      expect(find.text('Labels'), findsOneWidget);
      expect(find.text('Create new label'), findsOneWidget);
      expect(find.text('finance'), findsNWidgets(2));
      expect(find.text('new'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Invite Friends shows Play Store link, auto-resets Copied state after 3s, and renders without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _CapturingAdapter(
        (_) => _jsonResponse({'success': true, 'data': {}}),
      );
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [activeAccountProvider.overrideWithValue(account)],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invite Friends').last);
      await tester.pumpAndSettle();

      expect(
        find.text('https://play.google.com/store/apps/details?id=com.bnxmail'),
        findsOneWidget,
      );
      expect(find.text('Copy Link'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Copy Link'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy Link'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Copied'), findsOneWidget);
      expect(find.text('Invitation link copied successfully!'), findsWidgets);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Copy Link'), findsOneWidget);
      expect(find.text('Copied'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ManageAccountScreen Email Identities removes Add Mailbox and switches Primary locally without API calls',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final calledPaths = <String>[];
      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _CapturingAdapter((options) {
        calledPaths.add(options.path);
        if (options.path == '/api/emails/list') {
          return _jsonResponse({
            'success': true,
            'data': [
              {
                'id': 1,
                'email': 'ravinew2004@bnxmail.com',
                'isPrimary': true,
              },
              {
                'id': 2,
                'email': 'newravi123@bnxmail.com',
                'isPrimary': false,
              },
            ],
          });
        }
        return _jsonResponse({'success': true, 'data': {}});
      });
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [activeAccountProvider.overrideWithValue(account)],
          child: const MaterialApp(
            home: ManageAccountScreen(debugAccessToken: 'test-2fa-token'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Emails & Identities'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Emails & Identities'));
      await tester.pumpAndSettle();

      expect(find.text('Your Email Identities'), findsOneWidget);
      expect(find.text('Add Mailbox'), findsNothing);
      expect(find.text('Verify PAN/GST'), findsNothing);
      expect(find.text('Primary'), findsOneWidget);
      expect(find.text('Make Primary'), findsOneWidget);

      calledPaths.clear();
      await tester.ensureVisible(find.text('Make Primary'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Make Primary'));
      await tester.pumpAndSettle();

      expect(
        calledPaths.where((p) => p.contains('set-primary') || p.contains('create')),
        isEmpty,
      );
      expect(find.text('Primary'), findsOneWidget);
      expect(find.text('Make Primary'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ManageAccountScreen Account & Security 2-Step Verification enables and disables via two_fa_export_bundle_Beta_account',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      bool twoFaEnabled = false;
      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _CapturingAdapter(
        (_) => _jsonResponse({'success': true, 'data': {}}),
      );
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      final prevFactory = TwoFaApiClient.debugClientFactory;
      TwoFaApiClient.debugClientFactory = () => MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/users/me')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'twoFactorEnabled': twoFaEnabled},
            }),
            200,
          );
        }
        if (path.endsWith('/users/2fa/setup')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'secret': 'JBSWY3DPEHPK3PXP', 'qrCode': ''},
            }),
            200,
          );
        }
        if (path.endsWith('/users/2fa/verify')) {
          twoFaEnabled = true;
          return http.Response(
            jsonEncode({'success': true, 'message': '2FA enabled'}),
            200,
          );
        }
        if (path.endsWith('/users/2fa/disable')) {
          twoFaEnabled = false;
          return http.Response(
            jsonEncode({'success': true, 'message': '2FA disabled'}),
            200,
          );
        }
        return http.Response('{"success":true}', 200);
      });
      addTearDown(() => TwoFaApiClient.debugClientFactory = prevFactory);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [activeAccountProvider.overrideWithValue(account)],
          child: const MaterialApp(
            home: ManageAccountScreen(debugAccessToken: 'test-2fa-token'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Account & Security'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Account & Security'));
      await tester.pumpAndSettle();

      expect(find.text('2-Step Verification'), findsOneWidget);
      expect(find.text('Off'), findsOneWidget);
      expect(find.text('Set up'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Enable 2FA
      await tester.tap(find.text('Set up'));
      await tester.pumpAndSettle();

      expect(find.text('Enable 2-Step Verification'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '123456');
      await tester.pump();
      await tester.tap(find.text('Verify & Enable'));
      await tester.pumpAndSettle();

      expect(find.text('On'), findsOneWidget);
      expect(find.text('Manage'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Disable 2FA
      await tester.tap(find.text('Manage'));
      await tester.pumpAndSettle();

      expect(find.text('Disable 2-Step Verification'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'secret-pass');
      await tester.pump();
      await tester.tap(find.text('Disable'));
      await tester.pumpAndSettle();

      expect(find.text('Off'), findsOneWidget);
      expect(find.text('Set up'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(390, 844), const Size(1200, 800)]) {
    testWidgets(
      'EmailBody shows username and email instead of repeating full email at ${size.width.toInt()}px',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final email = EmailModel(
          id: '150',
          senderName: 'ravinew2004@bnxmail.com',
          senderEmail: 'ravinew2004@bnxmail.com',
          recipient: 'test@bnxmail.com',
          subject: 'test',
          body: 'see',
          htmlBody: '<p>see</p>',
          date: DateTime(2026, 12, 31, 10, 40),
          memberOfFolders: const {'Inbox'},
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeAccountProvider.overrideWithValue(account),
              emailProvider.overrideWith((ref) => _EmailFixture(email)),
            ],
            child: const MaterialApp(
              home: Scaffold(body: EmailBody(emailId: '150')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('ravinew2004'), findsOneWidget);
        expect(find.text('<ravinew2004@bnxmail.com>'), findsOneWidget);
        expect(find.text('ravinew2004@bnxmail.com'), findsNothing);

        await tester.tap(find.text('to test@bnxmail.com'));
        await tester.pumpAndSettle();

        expect(
          find.text('ravinew2004 <ravinew2004@bnxmail.com>'),
          findsOneWidget,
        );
        expect(
          find.text('ravinew2004@bnxmail.com <ravinew2004@bnxmail.com>'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Settings text color edits apply live to ComposeDialog typing and persist via API',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Map<String, dynamic>? savedTextStyleBody;
      final originalAdapter = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = _CapturingAdapter((options) {
        if (options.path == '/api/settings/text-style' &&
            options.method == 'PUT') {
          savedTextStyleBody = Map<String, dynamic>.from(options.data as Map);
          return _jsonResponse({
            'fontFamily': savedTextStyleBody!['fontFamily'],
            'fontSize': savedTextStyleBody!['fontSize'],
            'textColor': savedTextStyleBody!['textColor'],
            'message': 'Default text style updated successfully',
          });
        }
        return _jsonResponse({'success': true, 'data': null});
      });
      addTearDown(() => ApiClient.dio.httpClientAdapter = originalAdapter);

      late _SettingsFixture settingsNotifier;
      final uiNotifier = AppUiNotifier()..setComposeStatus(ComposeStatus.normal);

      // 1. Update text color via Settings UI
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeAccountProvider.overrideWithValue(account),
            appUiProvider.overrideWith((_) => uiNotifier),
            settingsProvider.overrideWith((ref) {
              settingsNotifier = _SettingsFixture(
                const UserSettings(
                  fontFamily: 'Trebuchet MS',
                  textStyleFontSize: 'Huge',
                  textColor: '#000000',
                ),
                ref: ref,
              );
              settingsNotifier.state = settingsNotifier.state.copyWith(
                fontFamily: 'Trebuchet MS',
                textStyleFontSize: 'Huge',
                textColor: '#000000',
              );
              return settingsNotifier;
            }),
          ],
          child: const MaterialApp(
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('General & Composing').last);
      await tester.pumpAndSettle();

      final swatch = find.byKey(const Key('settings_text_color_swatch'));
      await tester.ensureVisible(swatch);
      await tester.tap(swatch);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('text_color_option_#EF4444')));
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      expect(savedTextStyleBody, {
        'fontFamily': 'Trebuchet MS',
        'fontSize': 'Huge',
        'textColor': '#ef4444',
      });
      expect(settingsNotifier.state.textColor, '#ef4444');
      expect(tester.takeException(), isNull);

      // 2. Verify ComposeDialog applies color, font family, and font size live while typing
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeAccountProvider.overrideWithValue(account),
            appUiProvider.overrideWith((_) => uiNotifier),
            settingsProvider.overrideWith((ref) => settingsNotifier),
          ],
          child: const MaterialApp(home: Scaffold(body: ComposeDialog())),
        ),
      );
      await tester.pumpAndSettle();

      final bodyFieldFinder = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            w.decoration?.hintText == 'Type your message here...',
      );
      await tester.enterText(bodyFieldFinder, 'Hello styled world');
      await tester.pump();

      final bodyField = tester.widget<TextField>(bodyFieldFinder);
      expect(bodyField.style?.color, const Color(0xFFEF4444));
      expect(bodyField.style?.fontFamily, 'Trebuchet MS');
      expect(bodyField.style?.fontSize, 19.0);

      // 3. Changing text color live updates the open ComposeDialog immediately
      settingsNotifier.state = settingsNotifier.state.copyWith(
        textColor: '#2563EB',
      );
      await tester.pump();
      expect(
        tester.widget<TextField>(bodyFieldFinder).style?.color,
        const Color(0xFF2563EB),
      );
      expect(tester.takeException(), isNull);
    },
  );
}

class _CustomLabelsFixture extends CustomLabelsNotifier {
  _CustomLabelsFixture(List<LabelModel> initial) : super(_DummyRef()) {
    state = initial;
  }
}

class _SettingsFixture extends SettingsNotifier {
  _SettingsFixture(UserSettings initial, {Ref<Object?>? ref})
    : super(ref ?? _DummyRef()) {
    state = SettingsState(
      accountEmail: 'ramkrish027@bnxmail.com',
      settings: initial,
    );
  }
}

class _DummyRef implements Ref<Object?> {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
