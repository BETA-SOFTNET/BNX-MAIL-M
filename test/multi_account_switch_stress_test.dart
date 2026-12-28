import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/core/network/account_switch_coordinator.dart';
import 'package:flutter_bnx_mail/data/email_provider.dart';
import 'package:flutter_bnx_mail/models/email_model.dart';

class _StressEmailNotifier extends EmailNotifier {
  _StressEmailNotifier() : super();
  void seed(List<EmailModel> emails) {
    state = EmailState(emails: emails, isLoading: false);
  }
}

void main() {
  group('AccountSwitchCoordinator 5-account rapid-switch stress tests', () {
    setUp(() {
      AccountSwitchCoordinator.instance.reset();
    });

    test('rapid carousel A -> B -> C -> D -> E -> A -> C cancels all superseded tokens', () {
      final coord = AccountSwitchCoordinator.instance;
      const sequence = [
        'a@bnxmail.com',
        'b@bnxmail.com',
        'c@bnxmail.com',
        'd@bnxmail.com',
        'e@bnxmail.com',
        'a@bnxmail.com',
        'c@bnxmail.com',
      ];
      final recorded = <({int epoch, CancelToken cancelToken, String accountKey})>[];

      for (final account in sequence) {
        recorded.add(coord.beginSwitch(account));
      }

      // All superseded switches must have cancelled tokens and fail isCurrent().
      for (int i = 0; i < recorded.length - 1; i++) {
        expect(recorded[i].cancelToken.isCancelled, isTrue);
        expect(coord.isCurrent(recorded[i].epoch, recorded[i].accountKey), isFalse);
      }

      // Only the final switch (C) remains active and uncancelled.
      final latest = recorded.last;
      expect(latest.accountKey, 'c@bnxmail.com');
      expect(latest.cancelToken.isCancelled, isFalse);
      expect(coord.isCurrent(latest.epoch, 'c@bnxmail.com'), isTrue);
      expect(coord.isCurrent(latest.epoch, 'a@bnxmail.com'), isFalse);

      // Old epoch calling finishSwitch must NOT clear isSwitching for the latest epoch.
      coord.finishSwitch(recorded.first.epoch);
      expect(coord.isSwitching, isTrue);

      coord.finishSwitch(latest.epoch);
      expect(coord.isSwitching, isFalse);
    });

    test('stale delayed response from Account A after switching to E is dropped', () async {
      final coord = AccountSwitchCoordinator.instance;
      final aCtx = coord.beginSwitch('a@bnxmail.com');
      final completerA = Completer<String>();

      // Rapidly supersede A with B -> C -> D -> E
      coord.beginSwitch('b@bnxmail.com');
      coord.beginSwitch('c@bnxmail.com');
      coord.beginSwitch('d@bnxmail.com');
      final eCtx = coord.beginSwitch('e@bnxmail.com');

      String activeMailbox = 'e@bnxmail.com';
      final applyA = completerA.future.then((payload) {
        if (coord.isCurrent(aCtx.epoch, aCtx.accountKey)) {
          activeMailbox = payload;
        }
      });

      // Late response for A arrives AFTER E is active.
      completerA.complete('a@bnxmail.com');
      await applyA;

      expect(activeMailbox, 'e@bnxmail.com');
      expect(coord.isCurrent(eCtx.epoch, 'e@bnxmail.com'), isTrue);
    });

    test('EmailNotifier.beginAccountSwitch cancels previous tokens cleanly across rapid switches', () {
      final coord = AccountSwitchCoordinator.instance;
      final notifier = _StressEmailNotifier();
      notifier.seed([
        EmailModel(
          id: '1',
          senderName: 'A',
          senderEmail: 'a@bnxmail.com',
          recipient: 'a@bnxmail.com',
          subject: 'Mail for A',
          body: 'hello',
          date: DateTime(2026, 12, 28),
          memberOfFolders: {'Inbox'},
        ),
      ]);

      final bCtx = coord.beginSwitch('b@bnxmail.com');
      notifier.beginAccountSwitch('b@bnxmail.com', cancelToken: bCtx.cancelToken);
      expect(notifier.state.emails, isEmpty);
      expect(notifier.state.isLoading, isTrue);

      final cCtx = coord.beginSwitch('c@bnxmail.com');
      notifier.beginAccountSwitch('c@bnxmail.com', cancelToken: cCtx.cancelToken);
      expect(bCtx.cancelToken.isCancelled, isTrue);
      expect(cCtx.cancelToken.isCancelled, isFalse);
      expect(notifier.state.emails, isEmpty);
      expect(notifier.state.isLoading, isTrue);

      notifier.dispose();
    });
  });
}
