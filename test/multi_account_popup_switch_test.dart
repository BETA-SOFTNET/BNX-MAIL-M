import 'support/account_test_support.dart';
import 'package:flutter_bnx_mail/core/network/session_coordinator.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bnx_mail/core/network/token_service.dart';
import 'package:flutter_bnx_mail/data/account_provider.dart';
import 'package:flutter_bnx_mail/features/dashboard/presentation/dashboard_shell.dart';
import 'package:flutter_bnx_mail/models/account_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _StubAccountsNotifier extends AccountsNotifier {
  bool switched = false;
  String? switchedTarget;

  _StubAccountsNotifier(List<AccountModel> initial) {
    state = initial;
  }

  @override
  Future<void> loadMailboxes() async {}

  @override
  Future<void> switchAccount(String id, [WidgetRef? ref]) async {
    switched = true;
    switchedTarget = id;
    final clean = id.trim().toLowerCase();
    state = state
        .map((a) => a.copyWith(isActive: a.email.trim().toLowerCase() == clean))
        .toList();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    installAccountStorage();
    await TokenService.clearAll();
  });
  tearDown(AccountSessionManager.instance.reset);

  test(
    'TokenService registry preserves multiple accounts and switches sessions cleanly',
    () async {
      await seedAccount(
        'chandran123@bnxmail.com',
        'token-1',
        refreshToken: 'refresh-1',
      );
      await activateAccount(
        'itsokletssee123@bnxmail.com',
        'token-2',
        refreshToken: 'refresh-2',
      );

      expect(
        await TokenService.hasSavedSession('chandran123@bnxmail.com'),
        isTrue,
      );
      expect(
        await TokenService.hasSavedSession('itsokletssee123@bnxmail.com'),
        isTrue,
      );
      expect(await TokenService.getAccessToken(), 'token-2');
      expect(await TokenService.getUserEmail(), 'itsokletssee123@bnxmail.com');

      await AccountSessionManager.instance.switchAccount(
        'chandran123@bnxmail.com',
      );
      expect(await TokenService.getAccessToken(), 'token-1');
      expect(await TokenService.getRefreshToken(), 'refresh-1');
      expect(await TokenService.getUserEmail(), 'chandran123@bnxmail.com');
    },
  );

  testWidgets(
    'Account popup lists added accounts like web and switches directly into clicked account',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() async {
          await tester.binding.setSurfaceSize(null);
        });

        await tester.runAsync(
          () => seedAccount('itsokletssee123@bnxmail.com', 'popup-token'),
        );

        final stubNotifier = _StubAccountsNotifier(const [
          AccountModel(
            id: 'chandran123@bnxmail.com',
            name: 'chandran123',
            email: 'chandran123@bnxmail.com',
            avatarColor: Color(0xFF195BAC),
            isActive: true,
          ),
          AccountModel(
            id: 'itsokletssee123@bnxmail.com',
            name: 'itsokletssee123',
            email: 'itsokletssee123@bnxmail.com',
            avatarColor: Color(0xFF195BAC),
            isActive: false,
          ),
          AccountModel(
            id: 'ravinew2004@bnxmail.com',
            name: 'ravinew2004',
            email: 'ravinew2004@bnxmail.com',
            avatarColor: Color(0xFF195BAC),
            isActive: false,
          ),
        ]);

        final router = GoRouter(
          initialLocation: '/home',
          routes: [
            GoRoute(
              path: '/home',
              builder: (_, _) => const DashboardShell(
                child: Center(child: Text('Inbox Body')),
              ),
            ),
            GoRoute(
              path: '/login',
              builder: (_, _) => const Scaffold(body: Text('Login Page')),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [accountsProvider.overrideWith((_) => stubNotifier)],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // Open profile popup from top-right header pill
        await tester.tap(find.text('chandran123').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Active account + Manage + Both other accounts + Actions are visible
        expect(find.text('chandran123@bnxmail.com'), findsOneWidget);
        expect(find.text('Manage your account'), findsOneWidget);
        expect(find.text('itsokletssee123@bnxmail.com'), findsOneWidget);
        expect(find.text('ravinew2004@bnxmail.com'), findsOneWidget);
        expect(find.text('Add another account'), findsOneWidget);
        expect(find.text('Sign out of this account'), findsOneWidget);
        expect(find.text('Sign out of all accounts'), findsOneWidget);

        // Tap the second account -> switches session cleanly into it
        await tester.tap(find.text('itsokletssee123@bnxmail.com'));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(stubNotifier.switched, isTrue);
        expect(stubNotifier.switchedTarget, 'itsokletssee123@bnxmail.com');
        expect(find.text('itsokletssee123'), findsWidgets);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
