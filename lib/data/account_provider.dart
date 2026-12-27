import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/account_model.dart';
import '../models/user_model.dart';

import 'package:go_router/go_router.dart';
import 'repositories/user_repository.dart';
import 'repositories/auth_repository.dart';
import 'repositories/settings_repository.dart';
import '../features/auth/presentation/notifiers/auth_notifier.dart';
import '../core/network/api_client.dart';
import '../core/network/token_service.dart';
import '../core/widgets/avatar_widget.dart';
import 'email_provider.dart';
import 'colab_provider.dart';
import 'app_state_provider.dart';
import 'settings_provider.dart';
import 'storage_provider.dart';

class AccountsNotifier extends StateNotifier<List<AccountModel>> {
  AccountsNotifier()
    : super([
        const AccountModel(
          id: 'loading',
          name: 'User',
          email: '',
          avatarColor: Color(0xFF195BAC),
          isActive: true,
        ),
      ]) {
    loadMailboxes();
  }

  Future<void>? _inFlightLoad;
  int _accountRevision = 0;

  Future<void> loadMailboxes() {
    final active = _inFlightLoad;
    if (active != null) return active;
    final revision = _accountRevision;
    final future = _loadMailboxesImpl(revision).whenComplete(() {
      if (revision == _accountRevision) _inFlightLoad = null;
    });
    _inFlightLoad = future;
    return future;
  }

  Future<void> _loadMailboxesImpl(int revision) async {
    final (token, email) = await (
      TokenService.getAccessToken(),
      TokenService.getUserEmail(),
    ).wait;
    final loggedInEmail = email?.trim().toLowerCase() ?? '';
    if (token == null || token.isEmpty || loggedInEmail.isEmpty) return;
    if (!mounted || revision != _accountRevision) return;

    final (savedRegistry, fallbackName) = await (
      TokenService.getSavedAccountsFromRegistry(),
      TokenService.getUserName(),
    ).wait;
    if (!mounted || revision != _accountRevision) return;

    final accounts = [
      for (final entry in savedRegistry)
        (
          email: (entry['email']?.toString() ?? '').trim().toLowerCase(),
          name: entry['name']?.toString(),
        ),
    ].where((entry) => entry.email.isNotEmpty).toList();
    if (accounts.every((entry) => entry.email != loggedInEmail)) {
      accounts.add((email: loggedInEmail, name: fallbackName ?? 'User'));
    }

    final localList = await Future.wait(
      accounts.map(
        (entry) => _readAccount(
          entry.email,
          entry.name ?? entry.email.split('@').first,
          isActive: entry.email == loggedInEmail,
        ),
      ),
    );
    if (!mounted || revision != _accountRevision) return;
    state = localList;

    final localAccount = activeAccount;
    final profile = await UserRepository.getProfile(email: loggedInEmail);
    if (!mounted || revision != _accountRevision || profile == null) return;
    final refreshed = await _readAccount(
      loggedInEmail,
      localAccount.name,
      isActive: true,
      profile: profile,
    );
    if (!mounted ||
        revision != _accountRevision ||
        !identical(activeAccount, localAccount)) {
      return;
    }
    state = [
      for (final account in state)
        if (identical(account, localAccount)) refreshed else account,
    ];
  }

  Future<AccountModel> _readAccount(
    String email,
    String name, {
    required bool isActive,
    UserModel? profile,
  }) async {
    final (avatar, settings) = await (
      TokenService.getUserAvatar(email),
      TokenService.getUserSettings(email),
    ).wait;
    final dob = settings?['dob']?.toString();
    return AccountModel(
      id: email,
      name: profile != null && profile.name.isNotEmpty ? profile.name : name,
      email: email,
      avatarColor: const Color(0xFF195BAC),
      isActive: isActive,
      avatarUrl: avatar ?? profile?.avatarUrl,
      phone:
          (settings?['phoneNumber'] ?? settings?['phone'])?.toString() ??
          profile?.phone,
      recoveryEmail:
          settings?['recoveryEmail']?.toString() ?? profile?.recoveryEmail,
      dob: dob == null ? null : DateTime.tryParse(dob),
    );
  }

  void clear() {
    _accountRevision++;
    _inFlightLoad = null;
    state = [
      const AccountModel(
        id: 'loading',
        name: 'User',
        email: '',
        avatarColor: Color(0xFF195BAC),
        isActive: true,
      ),
    ];
  }

  String get activeAccountId =>
      state.firstWhere((a) => a.isActive, orElse: () => state.first).id;

  AccountModel get activeAccount =>
      state.firstWhere((a) => a.isActive, orElse: () => state.first);

  Future<void> switchAccount(String id, [WidgetRef? ref]) async {
    final cleanId = id.trim().toLowerCase();
    final current = activeAccount;
    final currentEmail = current.email.trim().toLowerCase();
    final currentId = current.id.trim().toLowerCase();
    // Safe no-op if the user taps the already-active account.
    if (current.id != 'loading' &&
        (cleanId == currentEmail || cleanId == currentId)) {
      return;
    }

    print('[ACCOUNT SWITCH] Switching active account to: $cleanId');
    final int gen = ++_accountRevision;
    _inFlightLoad = null;

    // Step 1 & 2: Immediately activate skeleton reload flag, clear UI selection/
    // search/compose state, and cancel Account A's in-flight mail requests so
    // Account A's emails never flash for even a single frame.
    if (ref != null) {
      ref.read(appUiProvider.notifier).resetForAccountSwitch();
      ref.read(emailProvider.notifier).beginAccountSwitch(cleanId);
    }

    // Clear short-lived cross-caller TTL caches so Account A's cached profile/
    // settings are never returned for Account B.
    UserRepository.invalidateProfileCache();
    SettingsRepository.invalidateSettingsCache();

    // Step 3: Atomically swap active account & auth token pointer.
    await TokenService.switchActiveAccountSession(cleanId);
    if (!mounted || gen != _accountRevision) return;

    final cached = await TokenService.getUserSettings(cleanId);
    if (!mounted || gen != _accountRevision) return;

    final phone = (cached?['phoneNumber'] ?? cached?['phone'])?.toString();
    final recEmail = cached?['recoveryEmail']?.toString();
    DateTime? dob;
    if (cached?['dob'] != null || cached?['birthday'] != null) {
      dob = DateTime.tryParse(
        (cached!['dob'] ?? cached['birthday']).toString(),
      );
    }
    final name = (cached?['fullName'] ?? cached?['name'])?.toString();

    state = state.map((acc) {
      final accEmail = acc.email.trim().toLowerCase();
      final accId = acc.id.trim().toLowerCase();
      final isTarget = (accEmail == cleanId || accId == cleanId);
      if (isTarget && cached != null) {
        return acc.copyWith(
          isActive: true,
          phone: (phone != null && phone.isNotEmpty) ? phone : acc.phone,
          recoveryEmail: (recEmail != null && recEmail.isNotEmpty)
              ? recEmail
              : acc.recoveryEmail,
          dob: dob ?? acc.dob,
          name: (name != null && name.isNotEmpty) ? name : acc.name,
        );
      }
      return acc.copyWith(isActive: isTarget);
    }).toList();

    // Step 5A (Critical — unlocks the skeleton): Fetch Primary Inbox (limit=30)
    // and User Profile for Account B first, keeping Account B active on error.
    try {
      if (ref != null) {
        final profileFuture = UserRepository.getProfile(
          email: cleanId,
        ).catchError((_) => null);
        await ref
            .read(emailProvider.notifier)
            .loadPrimaryInboxForSwitch(cleanId);
        if (!mounted || gen != _accountRevision) return;

        final profile = await profileFuture;
        if (!mounted || gen != _accountRevision) return;
        if (profile != null && profile.email.isNotEmpty) {
          state = state.map((acc) {
            final accEmail = acc.email.trim().toLowerCase();
            final accId = acc.id.trim().toLowerCase();
            if (accEmail == cleanId || accId == cleanId) {
              return acc.copyWith(
                name: profile.name.isNotEmpty ? profile.name : acc.name,
                avatarUrl:
                    (profile.avatarUrl != null && profile.avatarUrl!.isNotEmpty)
                    ? profile.avatarUrl
                    : acc.avatarUrl,
                phone: profile.phone ?? acc.phone,
                recoveryEmail: profile.recoveryEmail ?? acc.recoveryEmail,
              );
            }
            return acc;
          }).toList();
        }
      }
    } finally {
      if (ref != null && gen == _accountRevision) {
        ref.read(appUiProvider.notifier).setSwitchingAccount(false);
      }
    }

    if (!mounted || gen != _accountRevision) return;

    // Step 5B (Non-blocking background): Hydrate secondary modules only after
    // Primary Inbox is already rendered so switching never causes a storm.
    if (ref != null) {
      unawaited(
        Future.microtask(() async {
          if (!mounted || gen != _accountRevision) return;
          ref.read(colabListProvider.notifier).switchAccountContext(cleanId);
          ref
              .read(colabInvitationsProvider.notifier)
              .switchAccountContext(cleanId);
          ref
              .read(casboxMessagesProvider.notifier)
              .switchAccountContext(cleanId);
          ref.read(customLabelsProvider.notifier).switchAccountContext(cleanId);
          ref.read(storageQuotaProvider.notifier).onAccountSwitched();
          ref.invalidate(settingsProvider);
          ref.read(settingsProvider.notifier).loadAllSettings(force: true);
          ref.read(appUiProvider.notifier).loadUserSettings(cleanId);
        }),
      );
    }

    // Update primary mailbox preference on backend without blocking UI.
    UserRepository.setPrimaryMailbox(id).catchError((_) {});
  }

  /// Signs out of a single specific account.
  /// If other accounts exist in the account list, automatically switches to the next account.
  /// If no other account exists, clears state and navigates to the login screen.
  Future<void> signOutSingleAccount({
    required String targetEmail,
    required WidgetRef ref,
    required BuildContext context,
  }) async {
    final cleanTarget = targetEmail.trim().toLowerCase();
    print('[ACCOUNT SIGN OUT] Signing out of single account: $cleanTarget');

    // 1. Identify remaining accounts in state (excluding targetEmail)
    final remainingAccounts = state.where((acc) {
      final accEmail = acc.email.trim().toLowerCase();
      final accId = acc.id.trim().toLowerCase();
      return accEmail != cleanTarget &&
          accId != cleanTarget &&
          acc.id != 'loading';
    }).toList();

    // 2. Perform backend/local logout for the target account
    await AuthRepository.logoutSpecificAccount(cleanTarget);

    if (remainingAccounts.isNotEmpty) {
      // 3A. Another account exists! Update state and switch to the next account automatically
      final nextAccount = remainingAccounts.first;
      print(
        '[ACCOUNT SIGN OUT] Switching automatically to next account: ${nextAccount.email}',
      );

      // Remove target from account state list
      state = remainingAccounts;

      // Switch session tokens to next account
      await switchAccount(nextAccount.id, ref);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Signed out of $cleanTarget. Switched to ${nextAccount.email}',
            ),
            backgroundColor: Colors.orangeAccent,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } else {
      // 3B. No other accounts exist! Clear all providers and navigate to login screen
      print(
        '[ACCOUNT SIGN OUT] No remaining accounts. Redirecting to login screen.',
      );
      ref.read(emailProvider.notifier).clear();
      ref.read(accountsProvider.notifier).clear();
      ref.read(authProvider.notifier).logout();

      if (context.mounted) {
        // We are already past an await so this is safe — no addPostFrameCallback needed
        context.go('/login');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Signed out of $cleanTarget'),
            backgroundColor: Colors.orangeAccent,
            duration: const Duration(seconds: 3),
          ),
        );
      }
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
      await UserRepository.updateProfile({
        'name': ?name,
        'recoveryEmail': ?recoveryEmail,
        'phone': ?phone,
        'accountType': ?accountType,
        'language': ?language,
        'accessibility': ?accessibility,
        'designation': ?designation,
        if (dob != null) 'dob': dob.toIso8601String(),
        'email': active.email,
      });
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
      final remoteUrl = await UserRepository.uploadAvatar(
        targetEmail,
        avatarUrl,
        bytes: bytes,
        filePath: filePath,
        filename: filename,
      );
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
    final loggedInEmail = await TokenService.getUserEmail();
    if (loggedInEmail != null && loggedInEmail.isNotEmpty) {
      await TokenService.saveUserAvatar(loggedInEmail, '');
    }

    try {
      await UserRepository.deleteAvatar(targetEmail);
    } catch (e) {
      print('[AVATAR REMOVE ERROR] Failed to remove avatar: $e');
    }
  }
}

final accountsProvider =
    StateNotifierProvider<AccountsNotifier, List<AccountModel>>((ref) {
      return AccountsNotifier();
    });

/// Convenience provider: returns just the active account
final activeAccountProvider = Provider<AccountModel>((ref) {
  final accounts = ref.watch(accountsProvider);
  return accounts.firstWhere((a) => a.isActive, orElse: () => accounts.first);
});
