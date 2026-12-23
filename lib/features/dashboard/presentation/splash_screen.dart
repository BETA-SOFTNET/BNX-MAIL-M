import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../auth/presentation/notifiers/auth_notifier.dart';

import '../../../../core/router/router.dart';
import '../../../../core/network/token_service.dart';
import '../../../../data/repositories/user_repository.dart';
import '../../../../data/email_provider.dart';
import '../../../../data/account_provider.dart';
import '../../../../data/colab_provider.dart';
import '../../../../data/app_state_provider.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with TickerProviderStateMixin {
  late AnimationController _progressController;
  late AnimationController _fadeController;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _progressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2500),
    );

    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );

    _scaleAnimation = Tween<double>(begin: 0.85, end: 1.0).animate(
      CurvedAnimation(parent: _fadeController, curve: Curves.easeOutBack),
    );

    _progressController.forward();
    _fadeController.forward();

    _initializeApp();
  }

  Future<void> _initializeApp() async {
    final isLoggedIn = await TokenService.hasToken();
    if (!mounted) return;

    if (isLoggedIn) {
      final email = await TokenService.getUserEmail() ?? '';
      ref.read(authProvider.notifier).login();
      ref.read(appUiProvider.notifier).selectFolder('Inbox');

      // 1. Immediately initiate primary Inbox and Casbox loads (cache-first,
      //    then network) in parallel so Casbox does not wait behind staggered
      //    secondary hydration.
      ref.read(emailProvider.notifier).initialLoad();
      final casboxNotifier = ref.read(casboxMessagesProvider.notifier);
      unawaited(casboxNotifier.hydrateFromCache());
      unawaited(casboxNotifier.fetchMessages());

      // 2. Defer secondary data so it does not compete with the first Inbox
      //    response on mobile networks. All loading still happens automatically.
      //    These callbacks intentionally do not check `mounted`: this splash
      //    widget is disposed as soon as we navigate, while `ref` stays alive
      //    for the whole app via ProviderScope.
      unawaited(Future<void>.delayed(
        const Duration(milliseconds: 600),
        () => _loadSecondaryDataParallelly(email),
      ));

      // 3. Business onboarding check runs in the background (after the Inbox
      //    gets a head start); it still redirects when required, never blocking
      //    the user from reaching /home.
      if (email.isNotEmpty) {
        unawaited(Future<void>.delayed(
          const Duration(milliseconds: 900),
          () => _checkBusinessOnboardingInBackground(email),
        ));
      }

      if (mounted) {
        context.go('/home');
      }
    } else {
      ref.read(authProvider.notifier).logout();
      if (mounted) {
        context.go('/login');
      }
    }
  }

  Future<void> _checkBusinessOnboardingInBackground(String email) async {
    final isLocallyOnboarded =
        await TokenService.isBusinessOnboardingCompleted(email);
    if (isLocallyOnboarded) return;
    try {
      final profile = await UserRepository.getProfile(email: email)
          .timeout(const Duration(milliseconds: 1500));
      final effectiveEmail = (profile?.email.isNotEmpty == true)
          ? profile!.email.trim().toLowerCase()
          : email.trim().toLowerCase();
      final isBiz = (profile?.accountType?.toUpperCase() == 'BUSINESS');

      if (isBiz) {
        final alreadyOnboarded =
            await UserRepository.isBusinessAccountOnboarded(effectiveEmail)
                .timeout(const Duration(milliseconds: 800));

        if (!alreadyOnboarded && await TokenService.hasToken()) {
          goRouter.go(
            '/signup/business-onboarding',
            extra: {'email': effectiveEmail},
          );
        }
      }
    } catch (_) {}
  }

  void _loadSecondaryDataParallelly(String email) {
    Future.microtask(() async {
      try {
        // Accounts & profile first (small responses used by the shell).
        ref.read(accountsProvider.notifier).loadMailboxes();
        if (email.isNotEmpty) {
          unawaited(
            UserRepository.getProfile(email: email).catchError((_) => null),
          );
        }

        // Stagger heavier non-Inbox bundles so they do not saturate the mobile
        // connection while the Inbox is still loading.
        await Future<void>.delayed(const Duration(milliseconds: 150));
        ref.read(colabListProvider.notifier).loadGroups();
        ref.read(colabInvitationsProvider.notifier).loadInvitations();

        await Future<void>.delayed(const Duration(milliseconds: 150));
        // Casbox messages are already loading in parallel with the Inbox above.
        ref.read(casboxConnectionsProvider.notifier).fetchConnections();
        ref.read(casboxBlockedContactsProvider.notifier).fetchBlockedContacts();
        ref.read(casboxAliasesProvider.notifier).fetchAliases();
      } catch (e) {
        print('[PARALLEL LOAD] Background hydration notice: $e');
      }
    });
  }

  @override
  void dispose() {
    _progressController.dispose();
    _fadeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFFF1F7FC),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(flex: 3),
              // HD Animated Brand Logo Container
              FadeTransition(
                opacity: _fadeController,
                child: ScaleTransition(
                  scale: _scaleAnimation,
                  child: Container(
                    width: 200,
                    height: 200,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE1EFFD),
                      borderRadius: BorderRadius.circular(32),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(
                            0xFF195bac,
                          ).withValues(alpha: 0.08),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    padding: const EdgeInsets.all(14),
                    child: Image.asset(
                      'assets/final_bnx_mail.png',
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) {
                        return CustomPaint(painter: _LogoPainter());
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 40),
              // Brand Name with slide-up fade transition
              FadeTransition(
                opacity: _fadeController,
                child: const Text(
                  'BNXmail',
                  style: TextStyle(
                    color: Color(0xFF195bac),
                    fontSize: 32,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.5,
                  ),
                ),
              ),
              const SizedBox(height: 24),
              // HD Animated loading bar
              SizedBox(
                width: 140,
                height: 4,
                child: AnimatedBuilder(
                  animation: _progressController,
                  builder: (context, child) {
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: _progressController.value,
                        backgroundColor: const Color(0xFFD0E3F5),
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          Color(0xFF195bac),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const Spacer(flex: 2),
              // Tagline
              Text(
                'Secure. Fast. Reliable.',
                style: TextStyle(
                  color: const Color(0xFF195bac).withValues(alpha: 0.6),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 48),
            ],
          ),
        ),
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF195bac)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round;

    final width = size.width;
    final height = size.height;

    // Draw envelope outline matching the logo
    final envelopePath = Path()
      ..moveTo(width * 0.1, height * 0.4)
      ..lineTo(width * 0.1, height * 0.8)
      ..quadraticBezierTo(
        width * 0.1,
        height * 0.85,
        width * 0.15,
        height * 0.85,
      )
      ..lineTo(width * 0.85, height * 0.85)
      ..quadraticBezierTo(width * 0.9, height * 0.85, width * 0.9, height * 0.8)
      ..lineTo(width * 0.9, height * 0.4)
      ..moveTo(width * 0.1, height * 0.4)
      ..lineTo(width * 0.45, height * 0.65)
      ..quadraticBezierTo(
        width * 0.5,
        height * 0.68,
        width * 0.55,
        height * 0.65,
      )
      ..lineTo(width * 0.9, height * 0.4);

    canvas.drawPath(envelopePath, paint);

    // Draw a simplified bird shape taking off inside the envelope top
    final birdPaint = Paint()
      ..color = const Color(0xFF195bac)
      ..style = PaintingStyle.fill;

    final birdPath = Path()
      ..moveTo(width * 0.35, height * 0.42)
      ..quadraticBezierTo(
        width * 0.3,
        height * 0.28,
        width * 0.15,
        height * 0.22,
      )
      ..quadraticBezierTo(
        width * 0.35,
        height * 0.22,
        width * 0.5,
        height * 0.38,
      )
      ..quadraticBezierTo(
        width * 0.7,
        height * 0.28,
        width * 0.85,
        height * 0.28,
      )
      ..quadraticBezierTo(
        width * 0.65,
        height * 0.45,
        width * 0.42,
        height * 0.45,
      )
      ..close();

    canvas.drawPath(birdPath, birdPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
