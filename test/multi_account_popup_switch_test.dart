import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
    await TokenService.switchActiveAccountSession(clean);
    state = state
        .map((a) => a.copyWith(isActive: a.email.trim().toLowerCase() == clean))
        .toList();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, String> secureStore = <String, String>{};
  const MethodChannel secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  setUp(() {
    secureStore.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (MethodCall call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map? ?? {});
      final key = args['key']?.toString();
      switch (call.method) {
        case 'read':
          return key != null ? secureStore[key] : null;
        case 'write':
          if (key != null && args['value'] != null) {
            secureStore[key] = args['value'].toString();
          }
          return null;
        case 'delete':
          if (key != null) secureStore.remove(key);
          return null;
        case 'deleteAll':
          secureStore.clear();
          return null;
        case 'readAll':
          return Map<String, String>.from(secureStore);
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
  });

  test('TokenService registry preserves multiple accounts and switches sessions cleanly', () async {
    await TokenService.saveTokens(
      accessToken: 'token-1',
      refreshToken: 'refresh-1',
    );
    await TokenService.saveUserInfo(
      email: 'chandran123@bnxmail.com',
      name: 'chandran123',
    );

    await TokenService.saveTokens(
      accessToken: 'token-2',
      refreshToken: 'refresh-2',
    );
    await TokenService.saveUserInfo(
      email: 'itsokletssee123@bnxmail.com',
      name: 'itsokletssee123',
    );

    expect(await TokenService.hasSavedSession('chandran123@bnxmail.com'), isTrue);
    expect(
      await TokenService.hasSavedSession('itsokletssee123@bnxmail.com'),
      isTrue,
    );
    expect(await TokenService.getAccessToken(), 'token-2');
    expect(await TokenService.getUserEmail(), 'itsokletssee123@bnxmail.com');

    await TokenService.switchActiveAccountSession('chandran123@bnxmail.com');
    expect(await TokenService.getAccessToken(), 'token-1');
    expect(await TokenService.getRefreshToken(), 'refresh-1');
    expect(await TokenService.getUserEmail(), 'chandran123@bnxmail.com');
  });

  testWidgets(
    'Account popup lists added accounts like web and switches directly into clicked account',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() async {
          await tester.binding.setSurfaceSize(null);
        });

        await TokenService.saveAccountToRegistry(
          email: 'chandran123@bnxmail.com',
          name: 'chandran123',
          accessToken: 'jwt-1',
        );
        await TokenService.saveAccountToRegistry(
          email: 'itsokletssee123@bnxmail.com',
          name: 'itsokletssee123',
          accessToken: 'jwt-2',
        );
        await TokenService.saveAccountToRegistry(
          email: 'ravinew2004@bnxmail.com',
          name: 'ravinew2004',
          accessToken: 'jwt-3',
        );
        await TokenService.switchActiveAccountSession('chandran123@bnxmail.com');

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
            overrides: [
              accountsProvider.overrideWith((_) => stubNotifier),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // Open profile popup from top-right header pill
        await tester.tap(find.text('chandran123').first);
        await tester.pumpAndSettle();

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
        await tester.pumpAndSettle();

        expect(stubNotifier.switched, isTrue);
        expect(stubNotifier.switchedTarget, 'itsokletssee123@bnxmail.com');
        expect(await TokenService.getUserEmail(), 'itsokletssee123@bnxmail.com');
        expect(await TokenService.getAccessToken(), 'jwt-2');
        expect(find.text('itsokletssee123'), findsWidgets);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
