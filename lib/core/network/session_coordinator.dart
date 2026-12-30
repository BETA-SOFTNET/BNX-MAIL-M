import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'token_service.dart';

/// Immutable snapshot of the active account session captured before an async call.
@immutable
class SessionSnapshot {
  final String email;
  final String userId;
  final int epoch;

  const SessionSnapshot({
    required this.email,
    required this.userId,
    required this.epoch,
  });

  bool get isValid => email.isNotEmpty;

  @override
  String toString() =>
      'SessionSnapshot(email: $email, userId: $userId, epoch: $epoch)';
}

/// Broadcast event emitted after [SessionCoordinator.switchAccount] atomically
/// increments `sessionEpoch` and swaps active credentials in [TokenService].
@immutable
class SessionChangedEvent {
  final String email;
  final String userId;
  final int epoch;
  final CancelToken cancelToken;

  const SessionChangedEvent({
    required this.email,
    required this.userId,
    required this.epoch,
    required this.cancelToken,
  });

  @override
  String toString() =>
      'SessionChangedEvent(email: $email, userId: $userId, epoch: $epoch)';
}

/// Reactive state exposed by [AccountSessionNotifier].
@immutable
class AccountSessionState {
  final String activeAccountEmail;
  final String activeUserId;
  final int sessionEpoch;
  final bool isSwitching;

  const AccountSessionState({
    this.activeAccountEmail = '',
    this.activeUserId = '',
    this.sessionEpoch = 0,
    this.isSwitching = false,
  });

  SessionSnapshot get snapshot => SessionSnapshot(
    email: activeAccountEmail,
    userId: activeUserId,
    epoch: sessionEpoch,
  );

  AccountSessionState copyWith({
    String? activeAccountEmail,
    String? activeUserId,
    int? sessionEpoch,
    bool? isSwitching,
  }) => AccountSessionState(
    activeAccountEmail: activeAccountEmail ?? this.activeAccountEmail,
    activeUserId: activeUserId ?? this.activeUserId,
    sessionEpoch: sessionEpoch ?? this.sessionEpoch,
    isSwitching: isSwitching ?? this.isSwitching,
  );
}

/// Single global atomic coordinator for multi-account switching.
///
/// Guarantees that rapid/continuous switches (e.g. A -> B -> A -> C):
/// 1. Advance a monotonic [_sessionEpoch] so every late response from an earlier
///    epoch is deterministically dropped.
/// 2. Cancel every Dio [CancelToken] tied to previous epochs and allocate a
///    brand-new token for the incoming epoch (never reusing cancelled tokens).
/// 3. Swap active credentials in [TokenService] BEFORE emitting
///    [SessionChangedEvent] so listeners and providers never fire with the old
///    account's token.
/// 4. Expose [activeAccountEmail], [activeUserId], and [sessionEpoch] for
///    logging, request tagging, and cache scoping.
class SessionCoordinator {
  SessionCoordinator._();
  static final SessionCoordinator instance = SessionCoordinator._();

  int _sessionEpoch = 0;
  String _activeAccountEmail = '';
  String _activeUserId = '';
  CancelToken? _activeCancelToken;
  bool _isSwitching = false;

  /// All active Dio cancel tokens grouped by originating epoch so switching
  /// cancels both the switch's primary token and any auxiliary requests registered
  /// during that epoch.
  final Map<int, List<CancelToken>> _epochCancelTokens = {};

  final StreamController<SessionChangedEvent> _eventsController =
      StreamController<SessionChangedEvent>.broadcast();

  /// Monotonic session epoch incremented on every switch or reset.
  int get epoch => _sessionEpoch;
  int get sessionEpoch => _sessionEpoch;

  /// Normalized email of the active account (empty before login/hydration).
  String get activeAccountEmail => _activeAccountEmail;

  /// Backward-compatible alias used by existing callers.
  String? get activeAccountKey =>
      _activeAccountEmail.isEmpty ? null : _activeAccountEmail;

  /// Active backend user ID (defaults to email until profile resolves).
  String get activeUserId => _activeUserId;

  /// Active switch [CancelToken] for the current epoch.
  CancelToken? get activeCancelToken => _activeCancelToken;

  bool get isSwitching => _isSwitching;

  /// Broadcast stream of atomic session switches.
  Stream<SessionChangedEvent> get events => _eventsController.stream;

  /// Captures the current session snapshot before awaiting async work.
  SessionSnapshot captureSession([String? expectedEmail]) {
    final normalized = expectedEmail != null && expectedEmail.trim().isNotEmpty
        ? normalizeKey(expectedEmail)
        : _activeAccountEmail;
    return SessionSnapshot(
      email: normalized,
      userId: _activeUserId,
      epoch: _sessionEpoch,
    );
  }

  /// Normalizes an account identifier/email for consistent map/equality checks.
  static String normalizeKey(String key) => key.trim().toLowerCase();

  /// Registers an extra [CancelToken] to be cancelled automatically when
  /// [epoch] is superseded.
  void registerCancelToken(int epoch, CancelToken token) {
    if (epoch != _sessionEpoch) {
      if (!token.isCancelled) {
        token.cancel(
          'Stale epoch $epoch (current $_sessionEpoch)',
        );
      }
      return;
    }
    _epochCancelTokens.putIfAbsent(epoch, () => <CancelToken>[]).add(token);
  }

  /// Removes a completed [CancelToken] from tracking to avoid memory growth.
  void unregisterCancelToken(int epoch, CancelToken token) {
    final list = _epochCancelTokens[epoch];
    if (list == null) return;
    list.remove(token);
    if (list.isEmpty) {
      _epochCancelTokens.remove(epoch);
    }
  }

  void _cancelPreviousEpochs(String reason) {
    final tokensToCancel = <CancelToken>[];
    if (_activeCancelToken != null) {
      tokensToCancel.add(_activeCancelToken!);
    }
    for (final entry in _epochCancelTokens.entries) {
      tokensToCancel.addAll(entry.value);
    }
    _epochCancelTokens.clear();
    for (final token in tokensToCancel) {
      if (!token.isCancelled) {
        token.cancel(reason);
      }
    }
  }

  /// Begins a new account switch immediately (synchronous epoch bump + cancel).
  ///
  /// Prefer [switchAccount] when you want the coordinator to also atomically
  /// swap [TokenService] credentials and emit [SessionChangedEvent].
  ({int epoch, CancelToken cancelToken, String accountKey}) beginSwitch(
    String targetKey, {
    String? userId,
    bool emitEvent = false,
  }) {
    final normalized = normalizeKey(targetKey);
    _sessionEpoch++;
    final epoch = _sessionEpoch;
    _cancelPreviousEpochs(
      'Superseded by switch to $normalized (epoch $epoch)',
    );
    _activeAccountEmail = normalized;
    _activeUserId = (userId != null && userId.trim().isNotEmpty)
        ? userId.trim()
        : normalized;
    _isSwitching = true;
    final nextToken = CancelToken();
    _activeCancelToken = nextToken;
    _epochCancelTokens[epoch] = <CancelToken>[nextToken];

    if (emitEvent) {
      _eventsController.add(
        SessionChangedEvent(
          email: normalized,
          userId: _activeUserId,
          epoch: epoch,
          cancelToken: nextToken,
        ),
      );
    }
    return (epoch: epoch, cancelToken: nextToken, accountKey: normalized);
  }

  /// Atomic multi-account switch:
  /// a) Increments [sessionEpoch] and cancels all active Dio [CancelToken]s
  ///    belonging to previous epochs.
  /// b) Atomically sets the active credentials / bearer token in [TokenService]
  ///    BEFORE any provider/listener reads them.
  /// c) Updates [activeAccountEmail] / [activeUserId] and emits
  ///    [SessionChangedEvent(email, userId, epoch, cancelToken)].
  /// d) Invokes [onResetTransientUi] so error banners, pagination, scroll, and
  ///    filter state are cleared for the new account.
  Future<SessionChangedEvent> switchAccount(
    String targetEmail, {
    String? userId,
    String? accessToken,
    String? refreshToken,
    String? name,
    VoidCallback? onResetTransientUi,
    Future<void> Function(String email)? swapCredentialsOverride,
  }) async {
    final normalized = normalizeKey(targetEmail);
    final ctx = beginSwitch(normalized, userId: userId, emitEvent: false);

    // Clear transient UI error banners / pagination / scroll / filter state
    // synchronously after epoch bump so nothing flashes stale errors.
    onResetTransientUi?.call();

    // Atomically swap active credentials in TokenService BEFORE notifying
    // listeners so no provider can observe the new email with the old token.
    if (swapCredentialsOverride != null) {
      await swapCredentialsOverride(normalized);
    } else if (accessToken != null && accessToken.isNotEmpty) {
      await TokenService.setActiveCredentialsAtomic(
        email: normalized,
        accessToken: accessToken,
        refreshToken: refreshToken,
        name: name,
      );
    } else {
      await TokenService.switchActiveAccountSession(normalized);
    }

    final event = SessionChangedEvent(
      email: normalized,
      userId: _activeUserId,
      epoch: ctx.epoch,
      cancelToken: ctx.cancelToken,
    );
    // Only emit if another switch did not supersede this one while awaiting
    // credential persistence.
    if (ctx.epoch == _sessionEpoch && _activeAccountEmail == normalized) {
      _eventsController.add(event);
    }
    return event;
  }

  /// Synchronizes the coordinator with a known signed-in account (e.g. cold
  /// start or login) without triggering cancellation.
  void syncActiveAccount(String accountEmail, {String? userId}) {
    final normalized = normalizeKey(accountEmail);
    if (normalized.isEmpty) return;
    _activeAccountEmail = normalized;
    if (userId != null && userId.trim().isNotEmpty) {
      _activeUserId = userId.trim();
    } else if (_activeUserId.isEmpty) {
      _activeUserId = normalized;
    }
  }

  /// Updates [activeUserId] only if [epoch] is still current and matches
  /// [accountEmail].
  void updateActiveUserId(int epoch, String accountEmail, String userId) {
    if (!isCurrent(epoch, accountEmail)) return;
    final cleanId = userId.trim();
    if (cleanId.isNotEmpty) {
      _activeUserId = cleanId;
    }
  }

  /// Returns true only if [epoch] is still the latest session epoch and
  /// (when provided) [accountEmail] matches the active account email.
  bool isCurrent(int epoch, [String? accountEmail]) {
    if (epoch != _sessionEpoch) return false;
    if (accountEmail != null &&
        accountEmail.trim().isNotEmpty &&
        _activeAccountEmail.isNotEmpty) {
      return normalizeKey(accountEmail) == _activeAccountEmail;
    }
    return true;
  }

  /// Returns true only if [snapshot] still matches both epoch and active email.
  bool isSnapshotCurrent(SessionSnapshot snapshot) =>
      isCurrent(snapshot.epoch, snapshot.email);

  /// Marks the switch completed if [epoch] is still current.
  void finishSwitch(int epoch) {
    if (epoch == _sessionEpoch) {
      _isSwitching = false;
    }
  }

  /// Cancels all active epoch requests and resets coordinator state (e.g. on
  /// full logout or between unit tests).
  void reset() {
    _sessionEpoch++;
    _cancelPreviousEpochs('Coordinator reset');
    _activeAccountEmail = '';
    _activeUserId = '';
    _activeCancelToken = null;
    _isSwitching = false;
  }

  /// Emits an explicit event for testing/manual synchronization.
  void emitForTesting(SessionChangedEvent event) {
    _eventsController.add(event);
  }
}

/// Riverpod notifier wrapping [SessionCoordinator] so widgets and providers
/// can watch/listen to atomic account switches cleanly.
class AccountSessionNotifier extends StateNotifier<AccountSessionState> {
  StreamSubscription<SessionChangedEvent>? _subscription;

  AccountSessionNotifier()
    : super(
        AccountSessionState(
          activeAccountEmail: SessionCoordinator.instance.activeAccountEmail,
          activeUserId: SessionCoordinator.instance.activeUserId,
          sessionEpoch: SessionCoordinator.instance.sessionEpoch,
          isSwitching: SessionCoordinator.instance.isSwitching,
        ),
      ) {
    _subscription = SessionCoordinator.instance.events.listen((event) {
      if (!mounted) return;
      state = AccountSessionState(
        activeAccountEmail: event.email,
        activeUserId: event.userId,
        sessionEpoch: event.epoch,
        isSwitching: SessionCoordinator.instance.isSwitching,
      );
    });
  }

  Future<SessionChangedEvent> switchAccount(
    String targetEmail, {
    String? userId,
    String? accessToken,
    String? refreshToken,
    String? name,
    VoidCallback? onResetTransientUi,
  }) async {
    final event = await SessionCoordinator.instance.switchAccount(
      targetEmail,
      userId: userId,
      accessToken: accessToken,
      refreshToken: refreshToken,
      name: name,
      onResetTransientUi: onResetTransientUi,
    );
    if (mounted && event.epoch == SessionCoordinator.instance.sessionEpoch) {
      state = AccountSessionState(
        activeAccountEmail: event.email,
        activeUserId: event.userId,
        sessionEpoch: event.epoch,
        isSwitching: SessionCoordinator.instance.isSwitching,
      );
    }
    return event;
  }

  void syncFromCoordinator() {
    if (!mounted) return;
    final c = SessionCoordinator.instance;
    state = AccountSessionState(
      activeAccountEmail: c.activeAccountEmail,
      activeUserId: c.activeUserId,
      sessionEpoch: c.sessionEpoch,
      isSwitching: c.isSwitching,
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

final accountSessionProvider =
    StateNotifierProvider<AccountSessionNotifier, AccountSessionState>((ref) {
      return AccountSessionNotifier();
    });

/// Reusable mixin for `StateNotifier`s so every async fetch captures
/// `(epoch, activeAccountEmail)` before awaiting and discards stale results.
mixin SessionGuardMixin<T> on StateNotifier<T> {
  /// Captures the current `(epoch, email, userId)` snapshot before any `await`.
  SessionSnapshot captureSession([String? expectedEmail]) =>
      SessionCoordinator.instance.captureSession(expectedEmail);

  /// Returns true only while this notifier is still mounted AND [snapshot]
  /// matches both the active `sessionEpoch` and `activeAccountEmail`.
  bool isSessionCurrent(SessionSnapshot snapshot) =>
      mounted && SessionCoordinator.instance.isSnapshotCurrent(snapshot);

  /// Helper that runs [action] with a captured [SessionSnapshot] and returns
  /// `null` if the session changed while [action] was in flight.
  Future<R?> runSessionGuarded<R>(
    Future<R> Function(SessionSnapshot session) action, {
    String? expectedEmail,
  }) async {
    final session = captureSession(expectedEmail);
    final result = await action(session);
    if (!isSessionCurrent(session)) return null;
    return result;
  }
}
