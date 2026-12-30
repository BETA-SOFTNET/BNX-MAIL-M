import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/account_provider.dart';
import '../../data/app_state_provider.dart';
import '../network/session_coordinator.dart';
import '../network/token_service.dart';
import '../router/router.dart';
import 'notification_model.dart';

class NotificationRouter {
  static Future<void> routeNotification(
    NotificationEvent event,
    WidgetRef ref,
  ) async {
    final manager = AccountSessionManager.instance;
    final originatingSession = manager.activeSession;
    final originatingEpoch = manager.epoch;
    final target = AccountSessionManager.normalizeKey(
      event.effectiveAccountIdentifier ?? '',
    );
    try {
      AccountSession? destination = originatingSession;
      if (target.isNotEmpty && target != originatingSession?.email) {
        final accounts = ref.read(accountsProvider.notifier);
        final records = await TokenService.vault.getAllAccounts();
        if (originatingEpoch != manager.epoch) return;
        final account = records
            .where(
              (entry) =>
                  entry.email == target || entry.userId.toLowerCase() == target,
            )
            .firstOrNull;
        if (account == null) return;
        await accounts.switchAccount(account.email);
        destination = manager.activeSession;
        if (destination?.email != account.email) return;
      }
      if (destination == null ||
          !manager.owns(destination) ||
          !ref.context.mounted) {
        return;
      }
      final emailId = event.effectiveEmailId;
      final ui = ref.read(appUiProvider.notifier);
      if (emailId == null || emailId.isEmpty) {
        ui.selectFolder('Inbox');
        goRouter.go('/home');
      } else if (target.isNotEmpty) {
        ui.selectEmail(emailId);
        goRouter.go('/email/${Uri.encodeComponent(emailId)}');
      } else {
        goRouter.go('/home');
      }
    } catch (_) {
      if (kDebugMode) debugPrint('[NOTIFICATION_ROUTE_FAILED]');
    }
  }
}
