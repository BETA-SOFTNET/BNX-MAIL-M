import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:bit_tool_module/bit_tool_module.dart';
import 'package:google_fonts/google_fonts.dart';
import 'core/theme/theme.dart';
import 'core/router/router.dart';
import 'core/network/connectivity_service.dart';
import 'core/network/token_service.dart';
import 'core/network/token_refresh_service.dart';
import 'data/app_state_provider.dart';
import 'data/account_provider.dart';
import 'data/settings_provider.dart';
import 'models/account_model.dart';
import 'core/notifications/notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Register Firebase background/terminated message handler before runApp().
  await NotificationService.registerBackgroundHandler();
  // All used font variants are bundled under assets/google_fonts/ so text
  // renders instantly and works offline without runtime font downloads.
  GoogleFonts.config.allowRuntimeFetching = false;

  // No other awaited I/O or Riverpod reads before runApp(); dotenv,
  // connectivity, token refresh, and FCM listeners start after first frame.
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(dotenv.load(fileName: '.env').catchError((_) {}));
      ConnectivityService.instance.start();
      TokenRefreshService.instance.start();
      _syncBitToolAccount(ref.read(activeAccountProvider));
      // Defer Firebase/FCM/permission work slightly so it does not compete with
      // the first Inbox fetch on cold start. Still runs early enough for
      // notification tap routing.
      unawaited(Future<void>.delayed(
        const Duration(milliseconds: 600),
        () {
          if (mounted) {
            NotificationService.instance.initialize(ref);
          }
        },
      ));
    });
  }

  @override
  void dispose() {
    ConnectivityService.instance.stop();
    TokenRefreshService.instance.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ref.watch(appUiProvider.select((s) => s.isDarkMode));
    final accentHex = ref.watch(
      settingsProvider.select((s) => s.settings?.accentColor),
    );
    final accent = BNXTheme.parseAccentColor(accentHex);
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
      themeMode: isDarkMode ? ThemeMode.dark : ThemeMode.light,
      theme: BNXTheme.lightWithAccent(accent),
      darkTheme: BNXTheme.darkWithAccent(accent),
      routerConfig: goRouter,
      builder: (context, child) {
        return ValueListenableBuilder<bool>(
          valueListenable: ConnectivityService.instance.isOffline,
          builder: (context, offline, _) {
            return Stack(
              children: [
                ?child,
                if (offline)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Material(
                      color: const Color(0xFFB91C1C),
                      elevation: 6,
                      child: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.wifi_off_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Text(
                                  'No internet connection. Please connect to internet.',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () =>
                                    ConnectivityService.instance.checkNow(),
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text(
                                  'Retry',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
