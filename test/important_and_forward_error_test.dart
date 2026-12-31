import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/core/network/api_exception.dart';
import 'package:flutter_bnx_mail/core/widgets/email_body.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/data/repositories/mail_repository.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
