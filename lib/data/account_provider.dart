import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/account_model.dart';

import '../core/router/router.dart';
import 'repositories/user_repository.dart';
import 'repositories/auth_repository.dart';
import 'account_hydration_coordinator.dart';
import 'all_inboxes_provider.dart';
import '../features/auth/presentation/notifiers/auth_notifier.dart';
import '../core/network/session_coordinator.dart';
import '../core/network/api_client.dart';
import '../core/network/token_service.dart';
import '../core/widgets/avatar_widget.dart';
import 'email_provider.dart';

class AccountsNotifier extends StateNotifier<List<AccountModel>> {
  AccountsNotifier() : super([_loadingAccount]) {
    unawaited(loadMailboxes().catchError((Object _) {}));
  }

  static const _loadingAccount = AccountModel(
    id: 'loading',
    name: 'User',
    email: '',
    avatarColor: Color(0xFF195BAC),
    isActive: true,
  );
  int _accountRevision = 0;

  Future<void> loadMailboxes() async {
    final revision = ++_accountRevision;
    final records = await TokenService.vault.getAllAccounts();
    final accounts = await Future.wait(
      records.map((entry) async {
        final email = entry.email;
        final (avatar, settings) = await (
          TokenService.getUserAvatar(email),
          TokenService.getUserSettings(email),
        ).wait;
        final dob = (settings?['dob'] ?? settings?['birthday'])?.toString();
        return AccountModel(
          id: email,
          email: email,
          name: entry.fields['name']?.toString() ?? email.split('@').first,
          accountType: entry.accountType ?? 'BUSINESS',
          avatarColor: const Color(0xFF195BAC),
          avatarUrl: avatar,
          phone: (settings?['phoneNumber'] ?? settings?['phone'])?.toString(),
          recoveryEmail: settings?['recoveryEmail']?.toString(),
          dob: dob == null ? null : DateTime.tryParse(dob),
        );
      }),
    );
    if (!mounted || revision != _accountRevision) return;
    final active = AccountSessionManager.instance.activeAccountEmail;
    state = accounts.isEmpty
        ? [_loadingAccount]
        : [
            for (final account in accounts)
              account.copyWith(isActive: account.email == active),
          ];
  }

  Future<void> refreshProfile(AccountSession session) async {
    final profile = await UserRepository.getProfile(email: session.email);
    if (!mounted ||
        !AccountSessionManager.instance.owns(session) ||
        profile == null) {
      return;
    }
    state = [
      for (final account in state)
        if (account.email == session.email)
          account.copyWith(
            name: profile.name.isEmpty ? account.name : profile.name,
            avatarUrl: profile.avatarUrl ?? account.avatarUrl,
            phone: profile.phone ?? account.phone,
            recoveryEmail: profile.recoveryEmail ?? account.recoveryEmail,
          )
        else
          account,
    ];
  }

  void clear() {
    _accountRevision++;
    state = [_loadingAccount];
  }

  String get activeAccountId => activeAccount.id;

  AccountModel get activeAccount =>
      state.firstWhere((a) => a.isActive, orElse: () => _loadingAccount);

  Future<void> switchAccount(String id, [WidgetRef? ref]) async {
    final manager = AccountSessionManager.instance;
    try {
      await manager.switchAccount(id);
    } finally {
      if (mounted) await loadMailboxes();
    }
  }

  Future<void> signOutSingleAccount({
    required String targetEmail,
    required WidgetRef ref,
    required BuildContext context,
  }) async {
    final email = AccountSessionManager.normalizeKey(targetEmail);
    final auth = ref.read(authProvider.notifier);
    final all = ref.read(allInboxesProvider.notifier);
    final mail = ref.read(emailProvider.notifier);
    final manager = AccountSessionManager.instance;
    final active = manager.activeAccountEmail == email;
    final account = await TokenService.vault.getAccount(email);
    if (account == null) return;
    manager.invalidateAccount(email);
    await TokenService.vault.removeAccount(email);
    UserRepository.invalidateProfileCache(email);
    if (mounted) {
      all.removeAccount(email);
      mail.removeAccountCache(email);
    }
    await loadMailboxes();
    if (active && manager.activeSession == null && !manager.isSwitching) {
      final next = (await TokenService.vault.getAllAccounts()).firstOrNull;
      if (manager.activeSession == null && !manager.isSwitching) {
        if (next == null) {
          auth.markSignedOut();
          goRouter.go('/login');
        } else {
          await switchAccount(next.email);
          if (manager.activeAccountEmail == next.email) goRouter.go('/home');
        }
      }
    }
    unawaited(AuthRepository.revokeAccount(account));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Signed out of $email'),
          backgroundColor: Colors.orangeAccent,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> signOutAllAccounts(WidgetRef ref) async {
    final auth = ref.read(authProvider.notifier);
    final all = ref.read(allInboxesProvider.notifier);
    final mailbox = ref.read(emailProvider.notifier);
    final saved = await TokenService.vault.getAllAccounts();
    mailbox.clear();
    all.clear();
    clear();
    await auth.logout();
    goRouter.go('/login');
    for (final account in saved) {
      UserRepository.invalidateProfileCache(account.email);
      unawaited(AuthRepository.revokeAccount(account));
    }
  }

  void markAccountRead(String id) {
    state = state
        .map((acc) => acc.id == id ? acc.copyWith(unreadCount: 0) : acc)
        .toList();
  }

  Future<void> updateAccountFields(
    String id, {
    String? name,
    String? recoveryEmail,
    String? phone,
    String? accountType,
    String? language,
    String? accessibility,
    String? designation,
    DateTime? dob,
  }) async {
    state = state.map((acc) {
      if (acc.id == id) {
        return acc.copyWith(
          name: name ?? acc.name,
          recoveryEmail: recoveryEmail ?? acc.recoveryEmail,
          phone: phone ?? acc.phone,
          accountType: accountType ?? acc.accountType,
          language: language ?? acc.language,
          accessibility: accessibility ?? acc.accessibility,
          designation: designation ?? acc.designation,
          dob: dob ?? acc.dob,
        );
      }
      return acc;
    }).toList();

    final active = state.firstWhere(
      (a) => a.id == id,
      orElse: () => activeAccount,
    );
    if (name != null && active.email.isNotEmpty) {
      await TokenService.saveUserInfo(email: active.email, name: name);
    }

    try {
      await AccountSessionManager.instance.runForAccount(
        active.email,
        () => UserRepository.updateProfile({
          'name': ?name,
          'recoveryEmail': ?recoveryEmail,
          'phone': ?phone,
          'accountType': ?accountType,
          'language': ?language,
          'accessibility': ?accessibility,
          'designation': ?designation,
          if (dob != null) 'dob': dob.toIso8601String(),
          'email': active.email,
        }, email: active.email),
      );
    } catch (e) {
      print('[PROFILE SYNC ERROR] Failed to update backend profile: $e');
    }
  }

  Future<void> updateProfile(
    String id, {
    required String name,
    required String designation,
    required String experience,
    DateTime? dob,
  }) async {
    await updateAccountFields(
      id,
      name: name,
      designation: designation,
      dob: dob,
    );
  }

  Future<void> updateAvatar(
    String id,
    String avatarUrl, {
    Uint8List? bytes,
    String? filePath,
    String? filename,
  }) async {
    final cleanId = id.trim().toLowerCase();

    // 1. Instantly display preview for immediate UI feedback
    state = state.map((acc) {
      final accEmail = acc.email.trim().toLowerCase();
      final accId = acc.id.trim().toLowerCase();
      if (accId == cleanId || accEmail == cleanId) {
        return acc.copyWith(avatarUrl: avatarUrl);
      }
      return acc;
    }).toList();

    // Clear Flutter's in-memory image cache so old photos do not linger
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();

    final active = state.firstWhere(
      (a) =>
          a.id.trim().toLowerCase() == cleanId ||
          a.email.trim().toLowerCase() == cleanId,
      orElse: () => activeAccount,
    );
    final targetEmail = active.email.isNotEmpty
        ? active.email
        : (await TokenService.getUserEmail() ?? '');

    try {
      final remoteUrl = await AccountSessionManager.instance.runForAccount(
        targetEmail,
        () => UserRepository.uploadAvatar(
          targetEmail,
          avatarUrl,
          bytes: bytes,
          filePath: filePath,
          filename: filename,
        ),
      );
      if (!mounted || !await TokenService.vault.containsAccount(targetEmail)) {
        return;
      }
      if (remoteUrl != null && remoteUrl.isNotEmpty) {
        final absoluteRemoteUrl = remoteUrl.startsWith('/')
            ? '${ApiClient.baseUrl}$remoteUrl'
            : remoteUrl;
        if (bytes != null && bytes.isNotEmpty) {
          AvatarImageCache.put(absoluteRemoteUrl, bytes);
        }
        // Clear Flutter image cache again before setting the versioned remote URL
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();

        state = state.map((acc) {
          final accEmail = acc.email.trim().toLowerCase();
          final accId = acc.id.trim().toLowerCase();
          if (accId == cleanId || accEmail == cleanId) {
            return acc.copyWith(avatarUrl: remoteUrl);
          }
          return acc;
        }).toList();
        await TokenService.saveUserAvatar(targetEmail, remoteUrl);
      }
    } catch (e) {
      print('[AVATAR SYNC ERROR] Failed to upload avatar to backend: $e');
    }
  }

  Future<void> removeAvatar(String id) async {
    final cleanId = id.trim().toLowerCase();

    final prevActive = state.firstWhere(
      (a) =>
          a.id.trim().toLowerCase() == cleanId ||
          a.email.trim().toLowerCase() == cleanId,
      orElse: () => activeAccount,
    );
    final oldUrl = prevActive.avatarUrl?.trim();
    if (oldUrl != null && oldUrl.isNotEmpty) {
      final absoluteOldUrl = oldUrl.startsWith('/')
          ? '${ApiClient.baseUrl}$oldUrl'
          : oldUrl;
      AvatarImageCache.evict(absoluteOldUrl);
    }

    // Evict old images from memory cache
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();

    state = state.map((acc) {
      final accEmail = acc.email.trim().toLowerCase();
      final accId = acc.id.trim().toLowerCase();
      if (accId == cleanId || accEmail == cleanId) {
        return acc.copyWith(avatarUrl: null);
      }
      return acc;
    }).toList();

    final active = state.firstWhere(
      (a) =>
          a.id.trim().toLowerCase() == cleanId ||
          a.email.trim().toLowerCase() == cleanId,
      orElse: () => activeAccount,
    );
    final targetEmail = active.email.isNotEmpty
        ? active.email
        : (await TokenService.getUserEmail() ?? '');

    if (targetEmail.isNotEmpty) {
      await TokenService.saveUserAvatar(targetEmail, '');
    }

    try {
      await AccountSessionManager.instance.runForAccount(
        targetEmail,
        () => UserRepository.deleteAvatar(targetEmail),
      );
    } catch (e) {
      print('[AVATAR REMOVE ERROR] Failed to remove avatar: $e');
    }
  }
}

final accountsProvider =
    StateNotifierProvider<AccountsNotifier, List<AccountModel>>((ref) {
      final accounts = AccountsNotifier();
      ref.listen(accountSessionProvider, (_, session) {
        if (session == null) return;
        final hydration = ref.read(accountHydrationProvider);
        scheduleMicrotask(() => hydration.hydrate(session, accounts));
      }, fireImmediately: true);
      return accounts;
    });

/// Convenience provider: returns just the active account
final activeAccountProvider = Provider<AccountModel>((ref) {
  final accounts = ref.watch(accountsProvider);
  final session = ref.watch(accountSessionProvider);
  if (session == null) {
    if (AccountSessionManager.instance.isSwitching) {
      return AccountsNotifier._loadingAccount;
    }
    return accounts.firstWhere(
      (a) => a.isActive,
      orElse: () => AccountsNotifier._loadingAccount,
    );
  }
  return accounts
          .where((a) => a.email == session.email)
          .firstOrNull
          ?.copyWith(isActive: true) ??
      AccountModel(
        id: session.email,
        email: session.email,
        name: session.email.split('@').first,
        avatarColor: const Color(0xFF195BAC),
        isActive: true,
      );
});
