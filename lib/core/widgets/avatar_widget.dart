import '../network/session_coordinator.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../network/api_client.dart';
import '../network/dio_client.dart';

/// Shared in-memory + persistent-disk cache for avatar images.
///
/// Keyed by raw/absolute URL (independent of widget display size), so an avatar
/// fetched for a 36px email tile or top bar renders instantaneously at 82px in
/// the Profile screen without any extra network request.
class AvatarImageCache {
  AvatarImageCache._();

  static const int _maxMemoryEntries = 80;
  static const Duration _failureCooldown = Duration(seconds: 60);

  static final LinkedHashMap<String, Uint8List> _memoryCache =
      LinkedHashMap<String, Uint8List>();
  static final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};
  static final Map<String, DateTime> _recentFailures = <String, DateTime>{};
  static Future<Directory?>? _cacheDirFuture;

  static String _scopeKey(String url, [AccountSession? owner]) {
    final session = owner ?? AccountSessionManager.instance.requestSession;
    return jsonEncode([session?.email, session?.credentialVersion, url]);
  }

  static Uint8List? getFromMemory(String url) {
    final key = _scopeKey(url);
    final bytes = _memoryCache.remove(key);
    if (bytes != null) {
      // Refresh LRU position.
      _memoryCache[key] = bytes;
    }
    return bytes;
  }

  static void put(String url, Uint8List bytes) {
    final key = _scopeKey(url);
    if (bytes.isEmpty) return;
    _recentFailures.remove(key);
    _memoryCache.remove(key);
    _memoryCache[key] = bytes;
    while (_memoryCache.length > _maxMemoryEntries) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
    if (!kIsWeb) {
      unawaited(_writeToDisk(key, bytes));
    }
  }

  static void putMemoryOnly(String url, Uint8List bytes) => _putScoped(_scopeKey(url), bytes);

  static void _putScoped(String key, Uint8List bytes) {
    if (bytes.isEmpty) return;
    _memoryCache.remove(key);
    _memoryCache[key] = bytes;
    while (_memoryCache.length > _maxMemoryEntries) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
  }

  static void evict(String url) {
    final key = _scopeKey(url);
    _memoryCache.remove(key);
    _recentFailures.remove(key);
    if (!kIsWeb) {
      unawaited(_deleteFromDisk(key));
    }
  }

  static Future<Uint8List?> fetch(String absoluteUrl) {
    final cached = getFromMemory(absoluteUrl);
    if (cached != null) return SynchronousFuture<Uint8List?>(cached);

    final owner = AccountSessionManager.instance.requestSession;
    final key = _scopeKey(absoluteUrl, owner);
    final failedAt = _recentFailures[key];
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < _failureCooldown) {
      return SynchronousFuture<Uint8List?>(null);
    }
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final future = _loadFromDiskOrNetwork(absoluteUrl, key, owner).whenComplete(
      () {
        _inFlight.remove(key);
      },
    );
    _inFlight[key] = future;
    return future;
  }

  static Future<Uint8List?> _loadFromDiskOrNetwork(
    String absoluteUrl,
    String key,
    AccountSession? owner,
  ) async {
    bool current() =>
        owner == null || AccountSessionManager.instance.owns(owner);
    if (!kIsWeb) {
      try {
        final file = await _cacheFileFor(key);
        if (file != null && await file.exists()) {
          final diskBytes = await file.readAsBytes();
          if (current() && diskBytes.isNotEmpty) {
            _putScoped(key, diskBytes);
            return diskBytes;
          }
        }
      } catch (_) {}
    }

    try {
      if (!current()) return null;
      final isInternalApi =
          Uri.parse(absoluteUrl).origin == Uri.parse(ApiClient.baseUrl).origin;
      final response = await DioClient.instance.get<List<int>>(
        absoluteUrl,
        cancelToken: owner?.cancelToken,
        options: Options(
          responseType: ResponseType.bytes,
          extra: <String, dynamic>{'auth': isInternalApi, '_session': owner},
        ),
      );
      final data = response.data;
      if (current() &&
          response.statusCode != null &&
          response.statusCode! >= 200 &&
          response.statusCode! < 300 &&
          data != null &&
          data.isNotEmpty) {
        final bytes = Uint8List.fromList(data);
        _putScoped(key, bytes);
        if (!kIsWeb) unawaited(_writeToDisk(key, bytes));
        return bytes;
      }
      _recentFailures[key] = DateTime.now();
    } catch (e) {
      _recentFailures[key] = DateTime.now();
      if (kDebugMode) {
        debugPrint('[AVATAR_IMAGE_LOAD_ERROR]');
      }
    }
    return null;
  }

  static Future<Directory?> _getCacheDir() {
    if (kIsWeb) return Future<Directory?>.value(null);
    return _cacheDirFuture ??= () async {
      try {
        final tempDir = await getTemporaryDirectory();
        final dir = Directory('${tempDir.path}/bnx_avatar_cache');
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        return dir;
      } catch (_) {
        return null;
      }
    }();
  }

  static String _safeFileName(String url) {
    final encoded = base64Url.encode(utf8.encode(url)).replaceAll('=', '');
    if (encoded.length <= 120) return '$encoded.img';
    // Keep filename within filesystem limits while preserving uniqueness.
    return '${encoded.substring(0, 80)}_${url.hashCode.toUnsigned(32)}.img';
  }

  static Future<File?> _cacheFileFor(String url) async {
    final dir = await _getCacheDir();
    if (dir == null) return null;
    return File('${dir.path}/${_safeFileName(url)}');
  }

  static Future<void> _writeToDisk(String url, Uint8List bytes) async {
    try {
      final file = await _cacheFileFor(url);
      if (file != null) {
        await file.writeAsBytes(bytes, flush: false);
      }
    } catch (_) {}
  }

  static Future<void> _deleteFromDisk(String url) async {
    try {
      final file = await _cacheFileFor(url);
      if (file != null && await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}

class AvatarWidget extends StatefulWidget {
  final String name;
  final String? avatarUrl;
  final double size;
  final double fontSize;

  const AvatarWidget({
    super.key,
    required this.name,
    this.avatarUrl,
    this.size = 40.0,
    this.fontSize = 16.0,
  });

  @override
  State<AvatarWidget> createState() => _AvatarWidgetState();
}

class _AvatarWidgetState extends State<AvatarWidget> {
  String? _activeNetworkUrl;
  Uint8List? _networkBytes;

  @override
  void initState() {
    super.initState();
    _syncNetworkAvatar();
  }

  @override
  void didUpdateWidget(covariant AvatarWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.avatarUrl != widget.avatarUrl) {
      _syncNetworkAvatar();
    }
  }

  String? _resolveNetworkUrl(String? rawUrl) {
    if (rawUrl == null) return null;
    final url = rawUrl.trim();
    if (url.isEmpty || url == 'null') return null;
    final isDataUri = url.startsWith('data:image') || url.contains(';base64,');
    if (isDataUri) return null;
    if (url.startsWith('/')) return '${ApiClient.baseUrl}$url';
    if (url.startsWith('http://') || url.startsWith('https://')) return url;
    return null;
  }

  void _syncNetworkAvatar() {
    final resolved = _resolveNetworkUrl(widget.avatarUrl);
    _activeNetworkUrl = resolved;
    if (resolved == null) {
      _networkBytes = null;
      return;
    }

    final memBytes = AvatarImageCache.getFromMemory(resolved);
    if (memBytes != null) {
      _networkBytes = memBytes;
      return;
    }

    _networkBytes = null;
    AvatarImageCache.fetch(resolved).then((bytes) {
      if (!mounted || _activeNetworkUrl != resolved || bytes == null) return;
      setState(() {
        _networkBytes = bytes;
      });
    });
  }

  Color _getColorForLetter(String letter) {
    if (letter.isEmpty) return Colors.blue;
    final int code = letter.toUpperCase().codeUnitAt(0);
    final List<Color> palette = [
      const Color(0xFF1D4ED8), // Blue
      const Color(0xFF0D9488), // Teal
      const Color(0xFF059669), // Green
      const Color(0xFFD97706), // Amber
      const Color(0xFFDC2626), // Red
      const Color(0xFF7C3AED), // Purple
      const Color(0xFFDB2777), // Pink
      const Color(0xFF2563EB), // Light Blue
      const Color(0xFF4F46E5), // Indigo
      const Color(0xFF0891B2), // Cyan
    ];
    return palette[code % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    String cleanName = widget.name.replaceAll(RegExp(r'^[?\s]+'), '').trim();
    if (cleanName.isEmpty) cleanName = 'BNX';

    String firstLetter = 'B';
    for (int i = 0; i < cleanName.length; i++) {
      final char = cleanName[i];
      if (RegExp(r'[a-zA-Z0-9]').hasMatch(char)) {
        firstLetter = char.toUpperCase();
        break;
      }
    }

    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) {
      return _buildLetterAvatar(firstLetter);
    }

    final rawUrl = widget.avatarUrl;
    if (rawUrl != null && rawUrl.trim().isNotEmpty && rawUrl.trim() != 'null') {
      final url = rawUrl.trim();
      final isDataUri =
          url.startsWith('data:image') || url.contains(';base64,');

      // Check if it's an existing local file on the device
      bool isLocalFile = false;
      if (!kIsWeb &&
          !isDataUri &&
          !url.startsWith('http://') &&
          !url.startsWith('https://') &&
          !url.startsWith('/')) {
        try {
          if (File(url).existsSync()) {
            isLocalFile = true;
          }
        } catch (_) {}
      }

      final isRelativeApi = url.startsWith('/');
      final isNetwork =
          url.startsWith('http://') ||
          url.startsWith('https://') ||
          isRelativeApi;

      bool isRawBase64 = false;
      if (!isDataUri &&
          !isLocalFile &&
          !isNetwork &&
          url.length > 50 &&
          !url.contains(' ')) {
        try {
          base64Decode(url.substring(0, 32));
          isRawBase64 = true;
        } catch (_) {}
      }

      final cacheSize =
          (widget.size * MediaQuery.devicePixelRatioOf(context)).round().clamp(
                1,
                512,
              );

      Widget imageWidget;
      if (isDataUri || isRawBase64) {
        try {
          final memKey = 'b64_${url.hashCode}';
          Uint8List? bytes = AvatarImageCache.getFromMemory(memKey);
          if (bytes == null) {
            final commaIndex = url.indexOf(',');
            final base64Str =
                commaIndex != -1 ? url.substring(commaIndex + 1) : url;
            bytes = base64Decode(base64Str.trim());
            AvatarImageCache.putMemoryOnly(memKey, bytes);
          }
          imageWidget = Image.memory(
            bytes,
            key: ValueKey(url.hashCode),
            width: widget.size,
            height: widget.size,
            cacheWidth: cacheSize,
            cacheHeight: cacheSize,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) =>
                _buildLetterAvatar(firstLetter),
          );
        } catch (_) {
          imageWidget = _buildLetterAvatar(firstLetter);
        }
      } else if (isLocalFile) {
        try {
          final file = File(url);
          imageWidget = Image.file(
            file,
            key: ValueKey(url),
            width: widget.size,
            height: widget.size,
            cacheWidth: cacheSize,
            cacheHeight: cacheSize,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) =>
                _buildLetterAvatar(firstLetter),
          );
        } catch (_) {
          imageWidget = _buildLetterAvatar(firstLetter);
        }
      } else if (isNetwork) {
        final absoluteUrl = _activeNetworkUrl ??
            (isRelativeApi ? '${ApiClient.baseUrl}$url' : url);
        final bytes =
            _networkBytes ?? AvatarImageCache.getFromMemory(absoluteUrl);
        if (bytes != null && bytes.isNotEmpty) {
          imageWidget = Image.memory(
            bytes,
            key: ValueKey(absoluteUrl),
            width: widget.size,
            height: widget.size,
            cacheWidth: cacheSize,
            cacheHeight: cacheSize,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) =>
                _buildLetterAvatar(firstLetter),
          );
        } else {
          imageWidget = _buildLetterAvatar(firstLetter);
        }
      } else {
        imageWidget = _buildLetterAvatar(firstLetter);
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(widget.size / 2),
        child: imageWidget,
      );
    }
    return _buildLetterAvatar(firstLetter);
  }

  Widget _buildLetterAvatar(String letter) {
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: _getColorForLetter(widget.name),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: TextStyle(
          color: Colors.white,
          fontSize: widget.fontSize,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
