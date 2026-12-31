import 'dart:convert';

class RequestCoordinator<T> {
  final Map<String, Future<T>> _pending = {};

  Future<T> run(
    String key,
    Future<T> Function() request, {
    void Function()? onJoin,
  }) {
    final current = _pending[key];
    if (current != null) {
      onJoin?.call();
      return current;
    }
    final pending = request();
    _pending[key] = pending;
    return pending.whenComplete(() {
      if (identical(_pending[key], pending)) _pending.remove(key);
    });
  }

  Future<T>? pending(String key) => _pending[key];

  void clear() => _pending.clear();

  static String canonicalJson(Object? value) {
    Object? order(Object? item) {
      if (item is Map<String, dynamic>) {
        return {
          for (final key in item.keys.toList()..sort()) key: order(item[key]),
        };
      }
      if (item is List) return item.map(order).toList();
      return item;
    }

    return jsonEncode(order(value));
  }
}
