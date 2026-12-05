import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/widgets/wallpaper_image.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WallpaperImage', () {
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

    testWidgets('renders fallback when source is empty', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: WallpaperImage(
              source: '',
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
