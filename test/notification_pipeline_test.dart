import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/core/notifications/notification_model.dart';
import 'package:flutter_bnx_mail/core/notifications/notification_service.dart';

void main() {
  group('Push Notification Pipeline', () {
    test('parseRemoteMessage handles data-only background/terminated FCM payload', () {
      final message = RemoteMessage(
        messageId: 'msg-123',
        data: {
          'type': 'new_email',
          'accountEmail': 'chandran123@bnxmail.com',
          'emailId': 'email-456',
          'senderName': 'Ravi',
          'senderEmail': 'ravinew2004@bnxmail.com',
          'subject': 'Project Update',
          'preview': 'okay see',
        },
      );

      final event = NotificationService.instance.parseRemoteMessage(message);

      expect(event.type, 'new_email');
      expect(event.effectiveAccountIdentifier, 'chandran123@bnxmail.com');
      expect(event.effectiveEmailId, 'email-456');
      expect(event.formattedSender, 'Ravi');
      expect(event.formattedSubject, 'Project Update');
      expect(event.formattedPreview, 'okay see');
      expect(event.deterministicNotificationId, greaterThanOrEqualTo(0));
    });

    test('NotificationEvent.fromJson decodes local notification tap payload', () {
      final payload = jsonEncode({
        'type': 'new_email',
        'emailId': 'email-789',
        'accountEmail': 'ravinew2004@bnxmail.com',
        'notificationId': 'msg-999',
      });

      final decoded = jsonDecode(payload) as Map<String, dynamic>;
      final event = NotificationEvent.fromJson(decoded);

      expect(event.effectiveEmailId, 'email-789');
      expect(event.effectiveAccountIdentifier, 'ravinew2004@bnxmail.com');
      expect(event.notificationId, 'msg-999');
    });
  });
}
