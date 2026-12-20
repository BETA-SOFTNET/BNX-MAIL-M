import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:bit_tool_module/bit_tool_module.dart';
import 'core/theme/theme.dart';
import 'core/router/router.dart';
import 'core/network/token_service.dart';
import 'core/network/token_refresh_service.dart';
import 'data/app_state_provider.dart';
import 'data/account_provider.dart';
import 'models/account_model.dart';
import 'core/notifications/notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: '.env');

  // Initialize Notification Service and FCM
  try {
    await NotificationService.instance.initialize();
  } catch (e) {
    print('[NOTIFICATION] Pre-launch notification init notice: $e');
  }

  runApp(
    ProviderScope(
      overrides: [
        bitToolTokenProvider.overrideWith(
          (ref) => () => TokenService.getAccessToken(),
        ),
      ],
      child: const MainApp(),
    ),
  );
}

class MainApp extends ConsumerStatefulWidget {
  const MainApp({super.key});

  @override
  ConsumerState<MainApp> createState() => _MainAppState();
}

class _MainAppState extends ConsumerState<MainApp> {
  void _syncBitToolAccount(AccountModel acc) {
    ref.read(bitToolActiveAccountProvider.notifier).state = BitToolHostAccount(
      id: acc.id,
      email: acc.email,
      name: acc.name,
    );
  }

  @override
  void initState() {
    super.initState();
    TokenRefreshService.instance.start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      NotificationService.instance.initialize(ref);
      _syncBitToolAccount(ref.read(activeAccountProvider));
    });
  }

  @override
  void dispose() {
    TokenRefreshService.instance.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uiState = ref.watch(appUiProvider);
    ref.listen<AccountModel>(activeAccountProvider, (prev, next) {
      if (prev?.id != next.id ||
          prev?.email != next.email ||
          prev?.name != next.name) {
        _syncBitToolAccount(next);
      }
    });

    return MaterialApp.router(
      title: 'BNXmail',
      debugShowCheckedModeBanner: false,
      themeMode: uiState.isDarkMode ? ThemeMode.dark : ThemeMode.light,
      theme: BNXTheme.lightTheme,
      darkTheme: BNXTheme.darkTheme,
      routerConfig: goRouter,
    );
  }
}
