/// Typed exception thrown by [ApiClient] for all non-2xx HTTP responses
/// and network/timeout failures.
class ApiException implements Exception {
  final int statusCode;
  final String message;

  /// True when the response/error belonged to a superseded account switch epoch
  /// and must be dropped silently (never overwriting state or showing a toast).
  final bool isStale;

  /// True when UI layers should suppress SnackBars / transient error banners
  /// (e.g. stale-epoch 401/403 or cancelled requests during account switch).
  final bool suppressToast;

  const ApiException({
    required this.statusCode,
    required this.message,
    this.isStale = false,
    this.suppressToast = false,
  });

  /// Whether this exception represents an expired / invalid token.
  bool get isAuthError => statusCode == 401 && !isStale;

  /// Whether this exception represents a cancelled / superseded request.
  bool get isCancelled => statusCode == 499 || isStale;

  /// Whether this exception represents a missing / stale resource (e.g. "Email with UID X not found").
  bool get isNotFound =>
      statusCode == 404 ||
      message.toLowerCase().contains('not found') ||
      message.toLowerCase().contains('does not exist');

  @override
  String toString() =>
      'ApiException($statusCode${isStale ? ', stale' : ''}): $message';
}
