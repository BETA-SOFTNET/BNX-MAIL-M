import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import '../network/token_service.dart';
import '../../data/repositories/user_repository.dart';
import 'notification_model.dart';
import 'notification_router.dart';

/// Top-level background message handler required by Firebase Messaging.
/// Runs in its own headless isolate when the app is backgrounded or terminated.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    try {
      await Firebase.initializeApp();
    } catch (_) {
      // Firebase may already be initialized in this isolate.
    }
    print(
      '[NOTIFICATION][BG_ISOLATE] onBackgroundMessage invoked: '
      'id=${message.messageId} '
      'hasNotification=${message.notification != null} '
      'dataKeys=${message.data.keys.toList()}',
    );

    // Ensure the persistent Android NotificationChannel & local notifications
    // plugin are initialized inside this background/terminated isolate.
    await NotificationService.instance.ensureLocalNotificationsInitialized(
      requestPermission: false,
    );

    // For data-only FCM messages (no `notification` block), Android/iOS do not
    // auto-display a system banner when backgrounded or terminated. Display it
    // directly via flutter_local_notifications using the persistent channel.
    if (message.notification == null && message.data.isNotEmpty) {
      final event = NotificationService.instance.parseRemoteMessage(message);
      await NotificationService.instance.showNotification(event);
    }
  } catch (e) {
    print('[NOTIFICATION][BG_ISOLATE] Handler error: $e');
  }
}

/// Dedicated NotificationService for managing system notification channels,
/// displaying local & push notifications across foreground/background/terminated
/// isolates, FCM Cloud Messaging, and handling tap routing.
class NotificationService {
  static final NotificationService instance = NotificationService._internal();
  NotificationService._internal();

  static const String _androidChannelId = 'bnx_mail_new_email';
  static const String _androidChannelName = 'BNX Mail';
  static const String _androidChannelDescription = 'New email notifications';

  static const AndroidNotificationChannel _androidChannel =
      AndroidNotificationChannel(
        _androidChannelId,
        _androidChannelName,
        description: _androidChannelDescription,
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
        showBadge: true,
      );

  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  bool _localInitialized = false;
  bool _isInitialized = false;
  String? _fcmToken;
  WidgetRef? _ref;
  NotificationEvent? _pendingTapEvent;
  String? _lastHandledTapKey;

  String? get fcmToken => _fcmToken;

  bool get _isApplePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  bool get _isMobileOrApple =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android || _isApplePlatform);

  /// Fetches the current FCM token (if not yet cached) and registers it with
  /// `POST /api/users/device-token` when the user is signed in.
  Future<void> syncDeviceToken() async {
    if (kIsWeb) return;
    try {
      if (_fcmToken == null || _fcmToken!.isEmpty) {
        _fcmToken = await FirebaseMessaging.instance.getToken();
      }
      final token = _fcmToken;
      if (token != null && token.isNotEmpty) {
        final hasToken = await TokenService.hasToken();
        if (hasToken) {
          await UserRepository.registerDeviceToken(token);
        }
      }
    } catch (e) {
      print('[NOTIFICATION] Device token sync notice: $e');
    }
  }

  /// Registers the top-level FCM background handler.
  /// Must be called before `runApp()` so terminated/background isolates can
  /// invoke [firebaseMessagingBackgroundHandler].
  static Future<void> registerBackgroundHandler() async {
    if (kIsWeb) return;
    try {
      await Firebase.initializeApp();
    } catch (_) {
      // Ignore if Firebase is already initialized or not configured on desktop.
    }
    try {
      FirebaseMessaging.onBackgroundMessage(
        firebaseMessagingBackgroundHandler,
      );
    } catch (e) {
      print('[NOTIFICATION] Background handler registration notice: $e');
    }
  }

  /// Initializes `flutter_local_notifications` and the persistent Android
  /// [AndroidNotificationChannel]. Safe to call from both foreground and
  /// background/terminated isolates.
  Future<void> ensureLocalNotificationsInitialized({
    bool requestPermission = false,
  }) async {
    if (_localInitialized) return;
    if (kIsWeb) {
      _localInitialized = true;
      return;
    }

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/launcher_icon',
    );
    final darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: requestPermission,
      requestSoundPermission: requestPermission,
      requestBadgePermission: requestPermission,
    );
    const linuxSettings = LinuxInitializationSettings(
      defaultActionName: 'Open notification',
    );

    final initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings,
      linux: linuxSettings,
    );

    await _localNotifications.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: _onLocalNotificationResponse,
    );

    if (defaultTargetPlatform == TargetPlatform.android) {
      final androidPlugin = _localNotifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidPlugin?.createNotificationChannel(_androidChannel);
      if (requestPermission) {
        await androidPlugin?.requestNotificationsPermission();
      }
    }

    _localInitialized = true;
  }

  /// Initializes notification channels, runtime permissions, local
  /// notifications, and Firebase Cloud Messaging (FCM) listeners.
  Future<void> initialize([WidgetRef? ref]) async {
    if (ref != null) {
      _ref = ref;
    }

    if (_isInitialized) {
      _flushPendingTap();
      return;
    }

    try {
      print('[NOTIFICATION] Service initializing...');
      await ensureLocalNotificationsInitialized(requestPermission: true);

      if (!_isMobileOrApple) {
        print(
          '[NOTIFICATION] Desktop/Web platform active - local notifications ready',
        );
      }

      // Initialize Firebase App if needed and configure FCM
      try {
        await Firebase.initializeApp();
        print('[NOTIFICATION] Firebase Core initialized successfully');

        final messaging = FirebaseMessaging.instance;

        // Request notification permission on Android 13+ / iOS / macOS
        final settings = await messaging.requestPermission(
          alert: true,
          badge: true,
          sound: true,
          provisional: false,
        );
        print(
          '[NOTIFICATION] FCM Permission status: ${settings.authorizationStatus}',
        );

        if (_isApplePlatform) {
          await messaging.setForegroundNotificationPresentationOptions(
            alert: true,
            badge: true,
            sound: true,
          );
        }

        // Ensure background handler is registered
        FirebaseMessaging.onBackgroundMessage(
          firebaseMessagingBackgroundHandler,
        );

        // Fetch the device FCM token for backend targeting. Never log the raw
        // token: it is a credential and can be used to send notifications to
        // this device. Only log whether registration succeeded.
        _fcmToken = await messaging.getToken();
        if (_fcmToken != null && _fcmToken!.isNotEmpty) {
          print('[NOTIFICATION] FCM device token acquired.');
          final hasToken = await TokenService.hasToken();
          if (hasToken) {
            UserRepository.registerDeviceToken(_fcmToken!).catchError((_) {});
          }
        }

        // Listen to token refreshes
        messaging.onTokenRefresh.listen((newToken) async {
          _fcmToken = newToken;
          print('[NOTIFICATION] FCM Token refreshed.');
          final hasToken = await TokenService.hasToken();
          if (hasToken) {
            UserRepository.registerDeviceToken(newToken).catchError((_) {});
          }
        });

        // 1. Foreground Message Listener
        FirebaseMessaging.onMessage.listen((RemoteMessage message) {
          print(
            '[NOTIFICATION] FCM Foreground message received: ${message.messageId}',
          );
          final event = parseRemoteMessage(message);
          showNotification(event);
        });

        // 2. Notification Tap Listener (App in background)
        FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
          print('[NOTIFICATION] FCM Notification opened from background');
          final event = parseRemoteMessage(message);
          _dispatchTap(event);
        });

        // 3. Notification Tap Listener (App was terminated - FCM tray)
        final initialMessage = await messaging.getInitialMessage();
        if (initialMessage != null) {
          print('[NOTIFICATION] FCM App launched from terminated notification');
          final event = parseRemoteMessage(initialMessage);
          _dispatchTap(event);
        }
      } catch (fcmError) {
        print('[NOTIFICATION] Firebase FCM setup notice: $fcmError');
      }

      // 4. Notification Tap Listener (App was terminated - local notification)
      if (!kIsWeb) {
        final launchDetails = await _localNotifications
            .getNotificationAppLaunchDetails();
        if (launchDetails != null &&
            launchDetails.didNotificationLaunchApp &&
            launchDetails.notificationResponse != null) {
          print(
            '[NOTIFICATION] App launched from terminated local notification',
          );
          _onLocalNotificationResponse(launchDetails.notificationResponse!);
        }
      }

      _isInitialized = true;
      _flushPendingTap();
      print('[NOTIFICATION] Service initialized completely');
      print(
        '[NOTIFICATION] Channel configured: $_androidChannelId ($_androidChannelName)',
      );
    } catch (e) {
      print('[NOTIFICATION] Initialization status (handled gracefully): $e');
      _isInitialized = true;
    }
  }

  void _onLocalNotificationResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.trim().isEmpty) {
      _dispatchTap(const NotificationEvent());
      return;
    }
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) {
        _dispatchTap(NotificationEvent.fromJson(decoded));
        return;
      }
    } catch (_) {
      // Fallback if payload is plain emailId string
      _dispatchTap(NotificationEvent(emailId: payload.trim()));
      return;
    }
    _dispatchTap(const NotificationEvent());
  }

  void _dispatchTap(NotificationEvent event) {
    final tapKey =
        '${event.effectiveAccountIdentifier ?? ''}:${event.effectiveEmailId ?? event.notificationId ?? ''}';
    if (tapKey.isNotEmpty && tapKey != ':' && _lastHandledTapKey == tapKey) {
      return;
    }
    if (tapKey.isNotEmpty && tapKey != ':') {
      _lastHandledTapKey = tapKey;
    }

    final currentRef = _ref;
    if (currentRef != null) {
      handleNotificationTap(event, currentRef);
    } else {
      _pendingTapEvent = event;
    }
  }

  void _flushPendingTap() {
    final pending = _pendingTapEvent;
    final currentRef = _ref;
    if (pending != null && currentRef != null) {
      _pendingTapEvent = null;
      handleNotificationTap(pending, currentRef);
    }
  }

  /// Parses a Firebase [RemoteMessage] into our internal [NotificationEvent] model.
  NotificationEvent parseRemoteMessage(RemoteMessage message) {
    final data = message.data;
    final notification = message.notification;

    return NotificationEvent(
      type: data['type']?.toString() ?? 'new_email',
      notificationId:
          message.messageId ?? data['notificationId']?.toString(),
      accountEmail:
          data['accountEmail']?.toString() ??
          data['account_email']?.toString(),
      accountId:
          data['accountId']?.toString() ?? data['account_id']?.toString(),
      emailId: data['emailId']?.toString() ?? data['email_id']?.toString(),
      uid: data['uid']?.toString(),
      messageId: message.messageId ?? data['messageId']?.toString(),
      senderName:
          data['senderName']?.toString() ??
          data['sender_name']?.toString() ??
          notification?.title,
      senderEmail:
          data['senderEmail']?.toString() ??
          data['sender_email']?.toString() ??
          data['from']?.toString(),
      subject:
          data['subject']?.toString() ??
          notification?.title ??
          'New email',
      preview:
          data['preview']?.toString() ??
          data['body']?.toString() ??
          notification?.body ??
          'You have received a new email.',
      timestamp: message.sentTime ?? DateTime.now(),
    );
  }

  /// Displays a real system notification for the given [NotificationEvent].
  /// Works in foreground, background, and terminated isolates.
  Future<void> showNotification(NotificationEvent event) async {
    try {
      await ensureLocalNotificationsInitialized(requestPermission: false);

      print('[NOTIFICATION] Incoming event received');
      print('[NOTIFICATION] Event type: ${event.type ?? "new_email"}');
      print(
        '[NOTIFICATION] Account: ${event.effectiveAccountIdentifier ?? "active"}',
      );
      print('[NOTIFICATION] Email ID: ${event.effectiveEmailId ?? "N/A"}');

      final title = event.formattedSender;
      final subject = event.formattedSubject;
      final preview = event.formattedPreview;
      final account = event.effectiveAccountIdentifier;
      final notifId = event.deterministicNotificationId;

      if (kIsWeb) {
        print('[NOTIFICATION] Web notification processed: $title - $subject');
        return;
      }

      final payload = jsonEncode({
        'type': event.type ?? 'new_email',
        'emailId': event.effectiveEmailId ?? '',
        'accountEmail': account ?? '',
        'notificationId': event.notificationId ?? '',
      });

      final bigText = '$subject\n$preview';
      final androidDetails = AndroidNotificationDetails(
        _androidChannelId,
        _androidChannelName,
        channelDescription: _androidChannelDescription,
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        icon: '@mipmap/launcher_icon',
        subText: (account != null && account.isNotEmpty) ? account : null,
        styleInformation: BigTextStyleInformation(
          bigText,
          contentTitle: title,
          summaryText: (account != null && account.isNotEmpty) ? account : null,
        ),
      );

      final darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        presentBanner: true,
        presentList: true,
        subtitle: (account != null && account.isNotEmpty) ? account : subject,
      );

      final details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
        macOS: darwinDetails,
      );

      await _localNotifications.show(
        id: notifId,
        title: title,
        body: bigText,
        notificationDetails: details,
        payload: payload,
      );
      print('[NOTIFICATION] Notification displayed (ID: $notifId)');
    } catch (e) {
      print('[NOTIFICATION] Failed to display notification: $e');
    }
  }

  /// Handles notification tap and forwards the event to the notification router.
  Future<void> handleNotificationTap(
    NotificationEvent event,
    WidgetRef ref,
  ) async {
    print('[NOTIFICATION] Notification tapped');
    await NotificationRouter.routeNotification(event, ref);
  }

  /// Receives an incoming notification event (from future API or test trigger) and processes it.
  Future<void> handleIncomingEvent(
    NotificationEvent event,
    WidgetRef ref,
  ) async {
    await showNotification(event);
  }
}

/// Provider for accessing NotificationService
final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService.instance;
});
