import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/account_model.dart';
import '../models/user_model.dart';

import '../core/router/router.dart';
import 'repositories/user_repository.dart';
import 'repositories/settings_repository.dart';
import '../features/auth/presentation/notifiers/auth_notifier.dart';
import '../core/network/account_switch_coordinator.dart';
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
    SessionCoordinator.instance.syncActiveAccount(loggedInEmail);
    final session = SessionCoordinator.instance.captureSession(loggedInEmail);
    final profile = await UserRepository.getProfile(email: loggedInEmail);
    if (!mounted ||
        revision != _accountRevision ||
        !SessionCoordinator.instance.isSnapshotCurrent(session) ||
        profile == null) {
      return;
    }
    final resolvedUserId = (profile.username != null &&
            profile.username!.trim().isNotEmpty)
        ? profile.username!.trim()
        : loggedInEmail;
    SessionCoordinator.instance.updateActiveUserId(
      session.epoch,
      loggedInEmail,
      resolvedUserId,
    );
    final refreshed = await _readAccount(
      loggedInEmail,
      localAccount.name,
      isActive: true,
      profile: profile,
    );
    if (!mounted ||
        revision != _accountRevision ||
        !SessionCoordinator.instance.isSnapshotCurrent(session) ||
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
    final cleanId = SessionCoordinator.normalizeKey(id);
    final coordinator = SessionCoordinator.instance;
    final current = activeAccount;
    final currentEmail = current.email.trim().toLowerCase();
    final currentId = current.id.trim().toLowerCase();
    // Safe no-op only if already on this account and no switch is in flight.
    if (current.id != 'loading' &&
        !coordinator.isSwitching &&
        (cleanId == currentEmail || cleanId == currentId)) {
      return;
    }

    final int gen = ++_accountRevision;
    _inFlightLoad = null;

    // Capture all notifiers synchronously BEFORE any await / navigation so a
    // disposed WidgetRef (e.g. ProfileScreen unmounted by context.go('/home'))
    // can NEVER throw StateError and leave isSwitchingAccount stuck at true.
    final appUi = ref?.read(appUiProvider.notifier);
    final emailNotifier = ref?.read(emailProvider.notifier);
    final colabList = ref?.read(colabListProvider.notifier);
    final colabInvites = ref?.read(colabInvitationsProvider.notifier);
    final casbox = ref?.read(casboxMessagesProvider.notifier);
    final casboxBlocked = ref?.read(casboxBlockedContactsProvider.notifier);
    final casboxConnections = ref?.read(casboxConnectionsProvider.notifier);
    final casboxAliases = ref?.read(casboxAliasesProvider.notifier);
    final customLabels = ref?.read(customLabelsProvider.notifier);
    final storageQuota = ref?.read(storageQuotaProvider.notifier);
    final settingsNotifier = ref?.read(settingsProvider.notifier);
    final dateFilterNotifier = ref?.read(emailDateFilterProvider.notifier);

    // Clear short-lived cross-caller TTL caches so Account A's cached profile/
    // settings are never returned for Account B.
    UserRepository.invalidateProfileCache();
    SettingsRepository.invalidateSettingsCache();

    // Pin target account's bearer token directly from the registry before
    // running the atomic switch.
    final registry = await TokenService.getSavedAccountsFromRegistry();
    final targetEntry = registry.firstWhere(
      (a) =>
          (a['email']?.toString().trim().toLowerCase() ?? '') == cleanId,
      orElse: () => const <String, dynamic>{},
    );
    final pinnedToken = targetEntry['accessToken']?.toString();
    final pinnedRefresh = targetEntry['refreshToken']?.toString();
    final effectiveToken =
        (pinnedToken != null && pinnedToken.isNotEmpty) ? pinnedToken : null;

    // Atomic Steps (a)-(d): bump sessionEpoch & cancel old epoch Dio tokens,
    // clear transient UI/filter/selection/skeleton state, swap credentials in
    // TokenService BEFORE emitting SessionChangedEvent.
    final event = await coordinator.switchAccount(
      cleanId,
      accessToken: effectiveToken,
      refreshToken: pinnedRefresh,
      onResetTransientUi: () {
        appUi?.resetForAccountSwitch();
        dateFilterNotifier?.state = const EmailDateFilterState();
        emailNotifier?.beginAccountSwitch(
          cleanId,
          cancelToken: coordinator.activeCancelToken,
        );
      },
    );
    final int epoch = event.epoch;
    print('[SWITCH] start+token updated target=$cleanId gen=$gen epoch=$epoch');

    bool isCurrent() =>
        mounted && gen == _accountRevision && coordinator.isCurrent(epoch, cleanId);

    try {
      if (!isCurrent()) return;

      final cached = await TokenService.getUserSettings(cleanId);
      if (!isCurrent()) return;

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
      // and User Profile for Account B first with pinned token + epoch.
      if (emailNotifier != null) {
        final profileFuture = UserRepository.getProfile(
          email: cleanId,
          tempToken: effectiveToken,
        ).timeout(const Duration(seconds: 8)).catchError((_) => null);
        await emailNotifier.loadPrimaryInboxForSwitch(
          cleanId,
          switchEpoch: epoch,
          cancelToken: event.cancelToken,
          tempToken: effectiveToken,
        );
        print('[SWITCH] inbox fetch done target=$cleanId gen=$gen epoch=$epoch');
        if (!isCurrent()) return;

        final profile = await profileFuture;
        if (!isCurrent()) return;
        if (profile != null &&
            profile.email.trim().toLowerCase() == cleanId) {
          final resolvedUserId = (profile.username != null &&
                  profile.username!.trim().isNotEmpty)
              ? profile.username!.trim()
              : cleanId;
          coordinator.updateActiveUserId(epoch, cleanId, resolvedUserId);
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
    } catch (e) {
      print('[SWITCH] error target=$cleanId gen=$gen epoch=$epoch: $e');
    } finally {
      coordinator.finishSwitch(epoch);
      if (gen == _accountRevision && coordinator.isCurrent(epoch, cleanId)) {
        appUi?.setSwitchingAccount(false);
        print('[SWITCH] loading cleared gen=$gen epoch=$epoch');
      }
    }

    if (!isCurrent()) return;

    // Step 5B (Non-blocking background): Hydrate secondary modules only after
    // Primary Inbox is already rendered AND only if this epoch is still current.
    unawaited(
      Future.microtask(() async {
        if (!isCurrent()) return;
        colabList?.switchAccountContext(cleanId);
        colabInvites?.switchAccountContext(cleanId);
        casbox?.switchAccountContext(cleanId);
        casboxBlocked?.switchAccountContext(cleanId);
        casboxConnections?.switchAccountContext(cleanId);
        casboxAliases?.switchAccountContext(cleanId);
        customLabels?.switchAccountContext(cleanId);
        storageQuota?.onAccountSwitched();
        settingsNotifier?.switchAccountContext(cleanId);
        appUi?.loadUserSettings(cleanId);
      }),
    );

    // Update primary mailbox preference on backend without blocking UI.
    UserRepository.setPrimaryMailbox(id).catchError((_) {});
  }

  /// Signs out of a single specific account.
  /// If other saved accounts exist, immediately resets state with a skeleton
  /// reload, navigates to Primary Inbox (`/home`), switches the active session
  /// to the next valid account, and hydrates its data (Step A then Step B).
  /// If no other account exists, clears state and navigates to `/login`.
  Future<void> signOutSingleAccount({
    required String targetEmail,
    required WidgetRef ref,
    required BuildContext context,
  }) async {
    final cleanTarget = targetEmail.trim().toLowerCase();
    final coordinator = SessionCoordinator.instance;
    final int gen = ++_accountRevision;
    _inFlightLoad = null;
    print('[SWITCH] signOutSingle start target=$cleanTarget gen=$gen');

    // Capture all notifiers synchronously BEFORE any await / navigation so a
    // disposed WidgetRef (e.g. ProfileScreen unmounted by goRouter.go('/home'))
    // can NEVER throw StateError and leave isSwitchingAccount stuck at true.
    final appUi = ref.read(appUiProvider.notifier);
    final emailNotifier = ref.read(emailProvider.notifier);
    final authNotifier = ref.read(authProvider.notifier);
    final colabList = ref.read(colabListProvider.notifier);
    final colabInvites = ref.read(colabInvitationsProvider.notifier);
    final casbox = ref.read(casboxMessagesProvider.notifier);
    final casboxBlocked = ref.read(casboxBlockedContactsProvider.notifier);
    final casboxConnections = ref.read(casboxConnectionsProvider.notifier);
    final casboxAliases = ref.read(casboxAliasesProvider.notifier);
    final customLabels = ref.read(customLabelsProvider.notifier);
    final storageQuota = ref.read(storageQuotaProvider.notifier);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final dateFilterNotifier = ref.read(emailDateFilterProvider.notifier);

    // 1. Identify remaining saved accounts (excluding targetEmail)
    final remainingAccounts = state.where((acc) {
      final accEmail = acc.email.trim().toLowerCase();
      final accId = acc.id.trim().toLowerCase();
      return accEmail != cleanTarget &&
          accId != cleanTarget &&
          acc.id != 'loading';
    }).toList();

    // Also resolve whether a valid fallback account exists in the registry.
    AccountModel? nextAccount;
    for (final acc in remainingAccounts) {
      final key = (acc.email.isNotEmpty ? acc.email : acc.id)
          .trim()
          .toLowerCase();
      if (await TokenService.hasSavedSession(key)) {
        nextAccount = acc;
        break;
      }
    }
    if (!mounted || gen != _accountRevision) return;

    // 2. Immediately lock UI into skeleton state (if switching) and cancel
    //    Account A's in-flight mail requests so late responses cannot bleed.
    final nextKey = nextAccount != null
        ? (nextAccount.email.isNotEmpty ? nextAccount.email : nextAccount.id)
              .trim()
              .toLowerCase()
        : null;
    ({int epoch, CancelToken cancelToken, String accountKey})? nextSwitchCtx;
    if (nextKey != null) {
      nextSwitchCtx = coordinator.beginSwitch(nextKey);
      appUi.resetForAccountSwitch();
      dateFilterNotifier.state = const EmailDateFilterState();
      emailNotifier.beginAccountSwitch(
        nextKey,
        cancelToken: nextSwitchCtx.cancelToken,
      );
      UserRepository.invalidateProfileCache();
      SettingsRepository.invalidateSettingsCache();
      print('[SWITCH] navigating to /home next=$nextKey gen=$gen epoch=${nextSwitchCtx.epoch}');
      goRouter.go('/home');
    }

    // 3. Best-effort backend logout with short timeout (never block local sign-out).
    try {
      final refreshToken = await TokenService.getRefreshToken();
      await ApiClient.post(
        '/api/auth/logout',
        body: {
          if (refreshToken != null && refreshToken.isNotEmpty)
            'refreshToken': refreshToken,
        },
      ).timeout(const Duration(seconds: 3));
    } catch (_) {
      // Offline, expired token, or server error — proceed with local sign-out.
    }

    // Remove ONLY the signed-out account's tokens/metadata from the registry.
    await TokenService.removeAccountFromRegistry(cleanTarget);
    if (nextKey == null) {
      await TokenService.clearTokens();
    }
    if (!mounted || gen != _accountRevision) return;

    if (nextAccount != null && nextKey != null) {
      // 4A. Activate the fallback account atomically (do NOT call switchAccount
      //     after mutating `state`, because switchAccount's no-op guard would
      //     see `activeAccount == nextAccount` and return early!).
      try {
        await TokenService.switchActiveAccountSession(nextKey);
        final nextEpoch = nextSwitchCtx?.epoch ?? coordinator.epoch;
        print('[SWITCH] token updated next=$nextKey gen=$gen epoch=$nextEpoch');
        if (!mounted || gen != _accountRevision) return;

        final cached = await TokenService.getUserSettings(nextKey);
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

        state = remainingAccounts.map((acc) {
          final accEmail = acc.email.trim().toLowerCase();
          final accId = acc.id.trim().toLowerCase();
          final isTarget = (accEmail == nextKey || accId == nextKey);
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

        // Step 5A (Critical — unlocks skeleton): fetch Primary Inbox + Profile.
        final nextToken = await TokenService.getAccessTokenForAccount(nextKey);
        final profileFuture = UserRepository.getProfile(
          email: nextKey,
          tempToken: nextToken,
        ).timeout(const Duration(seconds: 8)).catchError((_) => null);
        await emailNotifier.loadPrimaryInboxForSwitch(
          nextKey,
          switchEpoch: nextEpoch,
          cancelToken: nextSwitchCtx?.cancelToken,
          tempToken: nextToken,
        );
        print('[SWITCH] inbox fetch done next=$nextKey gen=$gen epoch=$nextEpoch');
        if (!mounted || gen != _accountRevision) return;

        final profile = await profileFuture;
        if (!mounted || gen != _accountRevision) return;
        if (profile != null &&
            profile.email.trim().toLowerCase() == nextKey) {
          state = state.map((acc) {
            final accEmail = acc.email.trim().toLowerCase();
            final accId = acc.id.trim().toLowerCase();
            if (accEmail == nextKey || accId == nextKey) {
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
      } catch (e) {
        print('[SWITCH] signOutSingle error next=$nextKey gen=$gen: $e');
      } finally {
        if (nextSwitchCtx != null) {
          coordinator.finishSwitch(nextSwitchCtx.epoch);
        }
        if (gen == _accountRevision) {
          appUi.setSwitchingAccount(false);
          print('[SWITCH] loading cleared gen=$gen');
        }
      }

      if (!mounted || gen != _accountRevision) return;

      // Step 5B (Non-blocking background hydration for secondary modules).
      unawaited(
        Future.microtask(() async {
          if (!mounted || gen != _accountRevision) return;
          colabList.switchAccountContext(nextKey);
          colabInvites.switchAccountContext(nextKey);
          casbox.switchAccountContext(nextKey);
          casboxBlocked.switchAccountContext(nextKey);
          casboxConnections.switchAccountContext(nextKey);
          casboxAliases.switchAccountContext(nextKey);
          customLabels.switchAccountContext(nextKey);
          storageQuota.onAccountSwitched();
          settingsNotifier.switchAccountContext(nextKey);
          appUi.loadUserSettings(nextKey);
        }),
      );

      UserRepository.setPrimaryMailbox(nextKey).catchError((_) {});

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
      // 4B. No other valid accounts remain: reset state and route to Login.
      print('[SWITCH] no remaining accounts, navigating to /login');
      appUi.setSwitchingAccount(false);
      emailNotifier.clear();
      clear();
      authNotifier.logout();
      goRouter.go('/login');

      if (context.mounted) {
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
