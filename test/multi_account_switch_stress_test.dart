import 'package:flutter_bnx_mail/core/network/account_vault.dart';
import 'package:flutter_bnx_mail/core/network/api_exception.dart';
import 'package:flutter_bnx_mail/core/network/session_coordinator.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/account_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AccountVault vault;
  late AccountSessionManager manager;
  const storage = FlutterSecureStorage();
  const accounts = ['a@example.test', 'b@example.test', 'c@example.test'];

  setUp(() async {
    installAccountStorage();
    vault = AccountVault(storage: storage);
    manager = AccountSessionManager(vault);
    await Future.wait(
      accounts.map((email) => seedAccount(' $email ', email, vault: vault)),
    );
  });

  test('50 activations dispose every superseded session', () async {
    final sessions = <AccountSession>[];
    final listener = manager.events
        .where((event) => event != null)
        .listen((event) => sessions.add(event!));
    addTearDown(listener.cancel);
    for (var index = 0; index < 50; index++) {
      final email = accounts[index % accounts.length];
      await manager.switchAccount(email);
      await manager.switchAccount(email);
    }
    await Future<void>.microtask(() {});
    expect(sessions, hasLength(50));
    expect(sessions.take(49).every((session) => session.isDisposed), isTrue);
    expect(sessions.last.isDisposed, isFalse);
    expect(await vault.getLastActiveEmail(), accounts[49 % accounts.length]);
  });

  test(
    'rapid activation before storage completes takes only the latest selection',
    () async {
      await manager.switchAccount(accounts[0]);
      final original = manager.activeSession;
      final obsolete = manager.switchAccount(accounts[1]);
      final latest = manager.switchAccount(accounts[0]);
      await Future.wait([obsolete, latest]);
      expect(manager.activeAccountEmail, accounts[0]);
      expect(manager.activeSession, isNot(same(original)));
      expect(original?.isDisposed, isTrue);
      expect(await vault.getLastActiveEmail(), accounts[0]);
    },
  );

  test(
    'invalid target restores the previous credentials in a fresh session',
    () async {
      await manager.switchAccount(accounts[0]);
      final original = manager.activeSession;
      await expectLater(
        manager.switchAccount('missing@example.test'),
        throwsA(isA<ApiException>()),
      );
      expect(manager.activeAccountEmail, accounts[0]);
      expect(manager.activeSession, isNot(same(original)));
      expect(original?.isDisposed, isTrue);
    },
  );

  test(
    'restart restores the selected owner independently of primary designation',
    () async {
      await vault.updateFields(accounts[0], {'isPrimary': true});
      await manager.switchAccount(accounts[1]);
      final restartedVault = AccountVault(storage: storage);
      final restarted = AccountSessionManager(restartedVault);
      final selected = await restartedVault.getLastActiveEmail();
      await restarted.switchAccount(selected!);
      expect(restarted.activeAccountEmail, accounts[1]);
      expect((await restartedVault.getAccount(accounts[0]))?.isPrimary, isTrue);
      expect(await restartedVault.getAllAccounts(), hasLength(3));
    },
  );

  test(
    'legacy migration preserves normalized records and the selected account',
    () async {
      final legacy = <String, String>{
        'bnx_saved_accounts_registry':
            '[{"email":" A@EXAMPLE.TEST ","accessToken":"first","isPrimary":true},'
            '{"email":"a@example.test","accessToken":"second"},'
            '{"email":"b@example.test","accessToken":"token-b"}]',
        'bnx_user_email': ' B@EXAMPLE.TEST ',
        'bnx_access_token': 'selected-b',
        'bnx_refresh_token': 'refresh-b',
      };
      await storage.delete(key: AccountVault.storageKey);
      final migrated = AccountVault(
        storage: storage,
        readLegacy: (key) async => legacy[key],
        deleteLegacy: (key) async {
          legacy.remove(key);
        },
      );
      final accounts = await migrated.getAllAccounts();
      expect(accounts, hasLength(2));
      expect(await migrated.getLastActiveEmail(), 'b@example.test');
      expect((await migrated.getAccount('A@example.test'))?.isPrimary, true);
      expect(
        (await migrated.getAccount('b@example.test'))?.accessToken,
        'selected-b',
      );
      expect(legacy, isEmpty);
      expect(
        await AccountVault(storage: storage).getAllAccounts(),
        hasLength(2),
      );
    },
  );
}
