import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path_provider/path_provider.dart';

/// Best-effort, versioned disk cache for raw folder API payloads.
///
/// Used only to render the last known Inbox immediately on cold start while the
/// normal network refresh runs in the background. Every read/write is guarded
/// so a cache failure can never interrupt any app workflow.
class LocalCacheService {
  static final LocalCacheService instance = LocalCacheService._();
  LocalCacheService._();

  static const _version = 'v1';
  static const Duration _maxAge = Duration(hours: 12);
  static const int _maxItems = 1000;

  Directory? _dir;
  Future<Directory?>? _directoryLookup;
  int _generation = 0;

  Future<Directory?> _resolveDir() =>
      _directoryLookup ??= _findCacheDirectory().whenComplete(() {
        _directoryLookup = null;
      });

  Future<Directory?> _findCacheDirectory() async {
    if (_dir != null) return _dir;
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory('${base.path}/bnx_cache');
      await dir.create(recursive: true);
      _dir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  static String _key(String accountKey, String folder) {
    final safeAccount = accountKey.trim().toLowerCase().replaceAll(
          RegExp(r'[^a-z0-9._@-]'),
          '_',
        );
    return '${safeAccount}_$folder';
  }

  /// Returns the cached raw JSON list, or null if missing, stale or unreadable.
  Future<List<dynamic>?> readRawFolder(
    String accountKey,
    String folder,
  ) async {
    if (accountKey.trim().isEmpty) return null;
    try {
      final dir = await _resolveDir();
      if (dir == null) return null;
      final file = File('${dir.path}/${_key(accountKey, folder)}.json');
      if (!await file.exists()) return null;
      final decoded = await _decode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['version'] != _version) return null;
      final savedAtMs = decoded['savedAt'];
      if (savedAtMs is! int ||
          DateTime.now().difference(
                DateTime.fromMillisecondsSinceEpoch(savedAtMs),
              ) >
              _maxAge) {
        return null;
      }
      final items = decoded['items'];
      return items is List ? items : null;
    } catch (_) {
      return null;
    }
  }

  static Future<dynamic> _decode(String contents) async {
    if (contents.length >= 64 * 1024) {
      return Isolate.run(() => jsonDecode(contents));
    }
    return jsonDecode(contents);
  }

  /// Persists the latest raw JSON list for a folder. Never throws.
  Future<void> writeRawFolder(
    String accountKey,
    String folder,
    List<dynamic> rawList,
  ) async {
    if (accountKey.trim().isEmpty || rawList.isEmpty) return;
    final generation = _generation;
    try {
      final dir = await _resolveDir();
      // A logout may have cleared the cache while this write was in flight.
      if (dir == null || generation != _generation) return;
      final file = File('${dir.path}/${_key(accountKey, folder)}.json');
      final payload = jsonEncode(<String, dynamic>{
        'version': _version,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'items': rawList.length > _maxItems
            ? rawList.sublist(0, _maxItems)
            : rawList,
      });
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(payload);
      if (file.existsSync()) {
        await file.delete();
      }
      await temp.rename(file.path);
    } catch (_) {
      // Cache is purely an optimization — ignore all failures.
    }
  }

  /// Removes all cached folder payloads (e.g. on explicit logout).
  Future<void> clear() async {
    _generation++;
    try {
      final dir = await _resolveDir();
      if (dir == null || !dir.existsSync()) return;
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.json')) {
          await entity.delete();
        }
      }
    } catch (_) {}
  }
}
