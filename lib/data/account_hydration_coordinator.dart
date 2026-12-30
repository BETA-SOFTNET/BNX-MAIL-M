import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/network/session_coordinator.dart';
import '../core/notifications/notification_service.dart';
import 'account_provider.dart';
import 'app_state_provider.dart';
import 'colab_provider.dart';
import 'email_provider.dart';
import 'settings_provider.dart';
import 'storage_provider.dart';

final accountHydrationProvider = Provider<AccountHydrationCoordinator>(
  AccountHydrationCoordinator.new,
);

class AccountHydrationCoordinator {
  AccountHydrationCoordinator(this._ref) {
    _ref.onDispose(() => _disposed = true);
  }
  bool _disposed = false;
  final Ref _ref;
  int? _lastEpoch;
  Future<void>? _activeHydration;

  Future<void> hydrate(AccountSession session, AccountsNotifier accounts) {
    final manager = AccountSessionManager.instance;
    if (_disposed || !manager.owns(session)) return Future.value();
    if (_lastEpoch == session.epoch) return _activeHydration!;
    _lastEpoch = session.epoch;
    if (kDebugMode) debugPrint('[HYDRATION_START] epoch=${session.epoch}');
    return _activeHydration = manager.runBound(session, () async {
      Future<void> load(
        String feature,
        Future<void> Function() operation,
      ) async {
        try {
          if (manager.owns(session)) await operation();
        } catch (_) {
          if (manager.owns(session) && kDebugMode) {
            debugPrint(
              '[HYDRATION_ERROR] epoch=${session.epoch} feature=$feature',
            );
          }
        }
      }

      await Future.wait([
        load('mail', () => _ref.read(emailProvider.notifier).initialLoad()),
        load('profile', () async {
          await accounts.loadMailboxes();
          if (manager.owns(session)) await accounts.refreshProfile(session);
        }),
        load(
          'settings',
          () => _ref
              .read(settingsProvider.notifier)
              .loadAllSettings(expectedEmail: session.email),
        ),
        load(
          'sidebar',
          () =>
              _ref.read(appUiProvider.notifier).loadUserSettings(session.email),
        ),
        load(
          'labels',
          () => _ref.read(customLabelsProvider.notifier).hydrate(session.email),
        ),
        load(
          'quota',
          () => _ref.read(storageQuotaProvider.notifier).fetchQuota(),
        ),
        load('casbox', () async {
          final casbox = _ref.read(casboxMessagesProvider.notifier);
          await casbox.hydrateFromCache();
          if (manager.owns(session)) await casbox.fetchMessages();
        }),
        load(
          'chat',
          () => _ref.read(colabListProvider.notifier).loadGroups(session.email),
        ),
        load(
          'invitations',
          () => _ref.read(colabInvitationsProvider.notifier).loadInvitations(),
        ),
        load(
          'connections',
          () =>
              _ref.read(casboxConnectionsProvider.notifier).fetchConnections(),
        ),
        load(
          'blocked',
          () => _ref
              .read(casboxBlockedContactsProvider.notifier)
              .fetchBlockedContacts(),
        ),
        load(
          'aliases',
          () => _ref.read(casboxAliasesProvider.notifier).fetchAliases(),
        ),
        load('notifications', NotificationService.instance.syncDeviceToken),
      ]);
      if (manager.owns(session) && kDebugMode) {
        debugPrint('[HYDRATION_COMPLETE] epoch=${session.epoch}');
      }
    });
  }
}
