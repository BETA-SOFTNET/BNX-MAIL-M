import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';

/// Renders a wallpaper from a network URL (`http`/`https`) or a base64 data URI
/// (`data:image/...;base64,...`).
class WallpaperImage extends StatelessWidget {
  final String source;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? fallback;

  const WallpaperImage({
    super.key,
    required this.source,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.fallback,
  });

  static String encodeBytesToDataUri(Uint8List bytes, {String? fileName}) {
    final ext = (fileName ?? '').split('.').last.toLowerCase();
    final mime = switch (ext) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'bmp' => 'image/bmp',
      _ => 'image/jpeg',
    };
    return 'data:$mime;base64,${base64Encode(bytes)}';
  }

  static Uint8List? tryDecodeDataUri(String source) {
    if (!source.startsWith('data:image/')) return null;
    try {
      return UriData.fromUri(Uri.parse(source)).contentAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = source.trim();
    if (trimmed.isEmpty) {
      return fallback ?? const SizedBox.shrink();
    }

    if (trimmed.startsWith('data:image/')) {
      final bytes = tryDecodeDataUri(trimmed);
      if (bytes == null || bytes.isEmpty) {
        return fallback ?? const SizedBox.shrink();
      }
      return Image.memory(
        bytes,
        fit: fit,
        width: width,
        height: height,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback ?? const SizedBox.shrink(),
      );
    }

    return Image.network(
      trimmed,
      fit: fit,
      width: width,
      height: height,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => fallback ?? const SizedBox.shrink(),
    );
  }
}
