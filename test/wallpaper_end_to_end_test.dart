import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bnx_mail/core/network/api_client.dart';
import 'package:flutter_bnx_mail/core/network/token_service.dart';
import 'package:flutter_bnx_mail/core/widgets/wallpaper_image.dart';
import 'package:flutter_bnx_mail/models/user_settings_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, String> secureStore = <String, String>{};
  const MethodChannel secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  setUp(() {
    secureStore.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (MethodCall call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map? ?? {});
      final key = args['key']?.toString();
      switch (call.method) {
        case 'read':
          return key != null ? secureStore[key] : null;
        case 'write':
          if (key != null && args['value'] != null) {
            secureStore[key] = args['value'].toString();
          }
          return null;
        case 'delete':
          if (key != null) secureStore.remove(key);
          return null;
        case 'deleteAll':
          secureStore.clear();
          return null;
        case 'readAll':
          return Map<String, String>.from(secureStore);
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
  });

  group('WallpaperImage & sanitization', () {
    // 1x1 transparent PNG
    final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    );

    test('encodes and decodes PNG bytes to data URI', () {
      final uri = WallpaperImage.encodeBytesToDataUri(
        Uint8List.fromList(pngBytes),
        fileName: 'custom_bg.png',
      );
      expect(uri.startsWith('data:image/png;base64,'), isTrue);

      final decoded = WallpaperImage.tryDecodeDataUri(uri);
      expect(decoded, isNotNull);
      expect(decoded, equals(pngBytes));
    });

    test('sanitizeSource rejects sentinel strings and resolves valid URLs/maps', () {
      expect(WallpaperImage.sanitizeSource(null), '');
      expect(WallpaperImage.sanitizeSource(''), '');
      expect(WallpaperImage.sanitizeSource('null'), '');
      expect(WallpaperImage.sanitizeSource('none'), '');
      expect(WallpaperImage.sanitizeSource('default'), '');
      expect(WallpaperImage.sanitizeSource('{bad: json}'), '');
      expect(WallpaperImage.isValidSource('null'), isFalse);
      expect(WallpaperImage.isValidSource('default'), isFalse);

      expect(
        WallpaperImage.sanitizeSource('/uploads/wall.jpg'),
        '${ApiClient.baseUrl}/uploads/wall.jpg',
      );
      expect(
        WallpaperImage.sanitizeSource({'url': 'https://example.com/bg.jpg'}),
        'https://example.com/bg.jpg',
      );
      expect(
        WallpaperImage.isValidSource('https://example.com/bg.jpg'),
        isTrue,
      );
    });

    test('UserSettings.fromJson sanitizes sentinel wallpaper values', () {
      final settingsDefault = UserSettings.fromJson({'wallpaper': 'default'});
      expect(settingsDefault.wallpaper, '');

      final settingsValid = UserSettings.fromJson({
        'wallpaper': 'https://example.com/cherry.jpg',
        'emailsPerPage': 50,
        'visualTheme': 'Classic',
      });
      expect(settingsValid.wallpaper, 'https://example.com/cherry.jpg');
      expect(settingsValid.emailsPerPage, 50);
      expect(settingsValid.visualTheme, 'Classic');
    });

    test('per-account settings & wallpaper persist in isolation', () async {
      await TokenService.saveUserSettings('alice@bnxmail.com', {
        'wallpaper': 'https://example.com/ocean.jpg',
        'density': 'COMPACT',
        'emailsPerPage': 50,
      });
      await TokenService.saveUserSettings('bob@bnxmail.com', {
        'wallpaper': '',
        'density': 'SPACIOUS',
        'emailsPerPage': 100,
      });

      final alice = await TokenService.getUserSettings('alice@bnxmail.com');
      final bob = await TokenService.getUserSettings('bob@bnxmail.com');

      expect(alice?['wallpaper'], 'https://example.com/ocean.jpg');
      expect(alice?['density'], 'COMPACT');
      expect(alice?['emailsPerPage'], 50);

      expect(bob?['wallpaper'], '');
      expect(bob?['density'], 'SPACIOUS');
      expect(bob?['emailsPerPage'], 100);
    });

    testWidgets('renders memory image for data URI', (tester) async {
      final uri = WallpaperImage.encodeBytesToDataUri(
        Uint8List.fromList(pngBytes),
        fileName: 'bg.png',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WallpaperImage(source: uri),
          ),
        ),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.image, isA<MemoryImage>());
    });

    testWidgets('renders fallback when source is empty or sentinel', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: WallpaperImage(
              source: 'default',
              fallback: Text('No Wallpaper'),
            ),
          ),
        ),
      );

      expect(find.text('No Wallpaper'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });
  });
}
