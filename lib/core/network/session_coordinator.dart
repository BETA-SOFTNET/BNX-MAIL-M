import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'account_vault.dart';
import 'api_exception.dart';
import 'token_service.dart';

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
}

class AccountSession {
  AccountSession({
    required this.email,
    required this.userId,
    required this.epoch,
    required this.credentialVersion,
    this.detached = false,
  });

  final String email;
  final String userId;
  final int epoch;
  final int credentialVersion;
  final Object id = Object();
  final bool detached;
  final CancelToken cancelToken = CancelToken();

  final Set<CancelToken> _requestTokens = {};

  bool get isDisposed => cancelToken.isCancelled;

  void track(CancelToken token) {
    if (isDisposed) {
      if (!token.isCancelled) token.cancel('Account session ended');
    } else {
      _requestTokens.add(token);
    }
  }

  void untrack(CancelToken token) => _requestTokens.remove(token);
  SessionSnapshot get snapshot =>
      SessionSnapshot(email: email, userId: userId, epoch: epoch);

  void dispose() {
    if (!isDisposed) cancelToken.cancel('Account session ended');
    for (final token in _requestTokens) {
      if (!token.isCancelled) token.cancel('Account session ended');
    }
    _requestTokens.clear();
  }
}

class AccountSessionManager {
  AccountSessionManager(this.vault);
  static final instance = AccountSessionManager(TokenService.vault);
  static final Object _zoneKey = Object();

  final AccountVault vault;
  final _events = StreamController<AccountSession?>.broadcast();
  final Map<String, AccountSession> _detached = {};
  int _epoch = 0;
  int? expiredEpoch;
  int _detachedEpoch = 0;
  AccountSession? _active;
  String? _pendingEmail;
  Future<void>? _pendingSwitch;
  String? _previousEmail;

  Stream<AccountSession?> get events => _events.stream;
  AccountSession? get activeSession => _active;
  AccountSession? get requestSession =>
      (Zone.current[_zoneKey] as AccountSession?) ?? _active;
  int get epoch => _epoch;
  int get sessionEpoch => _epoch;
  String get activeAccountEmail => _active?.email ?? '';
  String? get activeAccountKey => _active?.email;
  bool get isSwitching => _pendingEmail != null && _active == null;
  static String normalizeKey(String value) => AccountRecord.normalize(value);

  SessionSnapshot captureSession([String? expectedEmail]) {
    final session = requestSession;
    return SessionSnapshot(
      email: expectedEmail == null
          ? session?.email ?? ''
          : normalizeKey(expectedEmail),
      userId: session?.userId ?? '',
      epoch: session?.epoch ?? _epoch,
    );
  }

  bool owns(AccountSession session) =>
      !session.isDisposed &&
      (session.detached
          ? identical(_detached[session.email], session)
          : identical(_active, session)) &&
      vault.credentialVersion(session.email) == session.credentialVersion;

  bool isCurrent(int epoch, [String? accountEmail]) {
    final session = requestSession;
    final email = accountEmail == null ? '' : normalizeKey(accountEmail);
    if (session == null) return epoch == _epoch && email.isEmpty;
    return owns(session) &&
        session.epoch == epoch &&
        (email.isEmpty || session.email == email);
  }

  bool isSnapshotCurrent(SessionSnapshot snapshot) =>
      isCurrent(snapshot.epoch, snapshot.email);

  Future<void> switchAccount(String targetEmail) {
    final email = normalizeKey(targetEmail);
    if (_pendingEmail == email) return _pendingSwitch!;
    final current = _active;
    if (current != null && current.email == email && owns(current)) {
      return Future.value();
    }
    final generation = ++_epoch;
    _previousEmail = current?.email ?? _previousEmail;
    _active = null;
    current?.dispose();
    _pendingEmail = email;
    _events.add(null);
    final operation = _activate(email, generation).whenComplete(() {
      if (_epoch == generation) {
        _pendingEmail = null;
        _pendingSwitch = null;
      }
    });
    _pendingSwitch = operation;
    return operation;
  }

  Future<void> _activate(String email, int generation) async {
    try {
      final record = await vault.getAccount(email);
      if (generation != _epoch) return;
      if (record == null || record.accessToken.isEmpty) {
        throw const ApiException(
          statusCode: 401,
          message: 'Account sign-in required',
        );
      }
      await _publish(record, generation);
    } catch (_) {
      if (generation != _epoch) return;
      final previousEmail = _previousEmail;
      final recovery = previousEmail == null
          ? null
          : await vault.getAccount(previousEmail);
      if (generation != _epoch) return;
      if (recovery != null) await _publish(recovery, generation);
      rethrow;
    }
  }

  Future<void> _publish(AccountRecord record, int generation) async {
    final session = AccountSession(
      email: record.email,
      userId: record.userId,
      epoch: generation,
      credentialVersion: vault.credentialVersion(record.email),
    );
    await vault.setLastActiveEmail(
      record.email,
      isCurrent: () => generation == _epoch,
    );
    if (generation != _epoch ||
        session.credentialVersion != vault.credentialVersion(record.email)) {
      session.dispose();
      return;
    }
    _active = session;
    _previousEmail = record.email;
    if (kDebugMode) debugPrint('[SESSION_CREATED] epoch=$generation');
    _events.add(session);
  }

  Future<T> runForAccount<T>(
    String email,
    Future<T> Function() operation,
  ) async {
    final owner = normalizeKey(email);
    final version = vault.credentialVersion(owner);
    final record = await vault.getAccount(owner);
    if (record == null || version != vault.credentialVersion(owner)) {
      throw const ApiException(
        statusCode: 499,
        message: 'Account unavailable',
        isStale: true,
        suppressToast: true,
      );
    }
    var session = _detached[owner];
    if (session == null || !owns(session)) {
      session?.dispose();
      session = AccountSession(
        email: owner,
        userId: record.userId,
        epoch: --_detachedEpoch,
        credentialVersion: version,
        detached: true,
      );
      _detached[owner] = session;
    }
    return runBound(session, operation);
  }

  Future<T> runBound<T>(
    AccountSession session,
    Future<T> Function() operation,
  ) => runZoned(operation, zoneValues: {_zoneKey: session});

  void invalidateAccount(String email) {
    final key = normalizeKey(email);
    _detached.remove(key)?.dispose();
    if (_active?.email == key || _pendingEmail == key) endSession();
  }

  Future<void> expireSession(AccountSession session) async {
    if (!identical(_active, session) || !owns(session)) return;
    endSession();
    final expiredAt = expiredEpoch = _epoch;
    await vault.setLastActiveEmail(null, isCurrent: () => _epoch == expiredAt);
  }

  void endSession() {
    _epoch++;
    _active?.dispose();
    _active = null;
    _pendingEmail = null;
    _pendingSwitch = null;
    _previousEmail = null;
    _events.add(null);
  }

  @visibleForTesting
  void reset() {
    for (final session in _detached.values) {
      session.dispose();
    }
    _detached.clear();
    endSession();
  }
}

final accountSessionProvider =
    StateNotifierProvider<AccountSessionNotifier, AccountSession?>((ref) {
      return AccountSessionNotifier();
    });

class AccountSessionNotifier extends StateNotifier<AccountSession?> {
  AccountSessionNotifier()
    : super(AccountSessionManager.instance.activeSession) {
    _subscription = AccountSessionManager.instance.events.listen((session) {
      if (mounted &&
          identical(session, AccountSessionManager.instance.activeSession)) {
        state = session;
      }
    });
  }

  late final StreamSubscription<AccountSession?> _subscription;

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}

mixin SessionGuardMixin<T> on StateNotifier<T> {
  final AccountSession? _boundOwner =
      AccountSessionManager.instance.requestSession;

  SessionSnapshot captureSession([String? expectedEmail]) => _boundOwner == null
      ? AccountSessionManager.instance.captureSession(expectedEmail)
      : SessionSnapshot(
          email: expectedEmail == null
              ? _boundOwner.email
              : AccountSessionManager.normalizeKey(expectedEmail),
          userId: _boundOwner.userId,
          epoch: _boundOwner.epoch,
        );

  bool isSessionCurrent(SessionSnapshot snapshot) =>
      mounted && AccountSessionManager.instance.isSnapshotCurrent(snapshot);
}
