import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../network/api_client.dart';

/// Renders a wallpaper from a network URL (`http`/`https`), a relative server
/// path (`/uploads/...`), or a base64 data URI (`data:image/...;base64,...`).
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

  static const Set<String> _sentinelValues = {
    'null',
    'none',
    'default',
    'undefined',
    'false',
    'true',
    '[object object]',
  };

  /// Normalizes backend or cached wallpaper values. Returns `''` for null,
  /// sentinel keywords (`'null'`, `'none'`, `'default'`), or malformed strings.
  static String sanitizeSource(dynamic raw) {
    if (raw == null) return '';
    dynamic value = raw;
    if (value is Map) {
      value =
          value['url'] ??
          value['wallpaper'] ??
          value['imageUrl'] ??
          value['src'] ??
          value['path'];
      if (value == null) return '';
    }
    final trimmed = value.toString().trim();
    if (trimmed.isEmpty) return '';
    if (_sentinelValues.contains(trimmed.toLowerCase())) return '';
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) return '';

    if (trimmed.startsWith('data:image/')) {
      return tryDecodeDataUri(trimmed) != null ? trimmed : '';
    }
    if (trimmed.startsWith('//')) {
      return 'https:$trimmed';
    }
    if (trimmed.startsWith('/')) {
      return '${ApiClient.baseUrl}$trimmed';
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final parsed = Uri.tryParse(trimmed);
      if (parsed == null || parsed.host.isEmpty) return '';
      return trimmed;
    }
    return '';
  }

  /// Returns true only when [raw] resolves to a renderable image source.
  static bool isValidSource(dynamic raw) => sanitizeSource(raw).isNotEmpty;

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
    final sanitized = sanitizeSource(source);
    if (sanitized.isEmpty) {
      return fallback ?? const SizedBox.shrink();
    }

    if (sanitized.startsWith('data:image/')) {
      final bytes = tryDecodeDataUri(sanitized);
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

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final int? cacheW =
        (width != null &&
            width!.isFinite &&
            width! > 0 &&
            dpr.isFinite &&
            dpr > 0)
        ? (width! * dpr).round()
        : null;
    final int? cacheH =
        (height != null &&
            height!.isFinite &&
            height! > 0 &&
            dpr.isFinite &&
            dpr > 0)
        ? (height! * dpr).round()
        : null;
    return Image.network(
      sanitized,
      fit: fit,
      width: width,
      height: height,
      cacheWidth: cacheW,
      cacheHeight: cacheH,
      gaplessPlayback: true,
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        if (fallback == null) return child;
        return Stack(
          fit: StackFit.expand,
          children: [fallback!, child],
        );
      },
      errorBuilder: (_, _, _) => fallback ?? const SizedBox.shrink(),
    );
  }
}
