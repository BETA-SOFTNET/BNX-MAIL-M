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
  late AnimationController _pulseController;
  late Animation<double> _scaleAnimation;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _progressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();

    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _scaleAnimation = Tween<double>(begin: 0.88, end: 1.0).animate(
      CurvedAnimation(parent: _fadeController, curve: Curves.easeOutBack),
    );

    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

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

      final casboxNotifier = ref.read(casboxMessagesProvider.notifier);
      unawaited(casboxNotifier.hydrateFromCache());

      // Stage 1 (High Priority): Hydrate Profile, Mail (Primary), and Casbox
      // first with zero bandwidth competition from secondary sections.
      try {
        await Future.wait<void>([
          Future<void>.delayed(const Duration(milliseconds: 700)),
          ref.read(accountsProvider.notifier).loadMailboxes(),
          ref.read(emailProvider.notifier).initialLoad(),
          casboxNotifier.fetchMessages(),
        ]).timeout(const Duration(seconds: 5));
      } catch (_) {}

      // Stage 2 (Secondary Background): Hydrate Colab, settings, and Casbox
      // metadata in the background so Stage 1 enters /home immediately.
      _loadSecondaryDataInBackground(email);

      if (email.isNotEmpty) {
        unawaited(_checkBusinessOnboardingInBackground(email));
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

  void _loadSecondaryDataInBackground(String email) {
    unawaited(Future.microtask(() async {
      try {
        await Future.wait<void>([
          ref.read(colabListProvider.notifier).loadGroups(),
          ref.read(colabInvitationsProvider.notifier).loadInvitations(force: true),
          if (email.isNotEmpty)
            ref.read(appUiProvider.notifier).loadUserSettings(email),
          ref.read(casboxConnectionsProvider.notifier).fetchConnections(),
          ref.read(casboxBlockedContactsProvider.notifier).fetchBlockedContacts(),
          ref.read(casboxAliasesProvider.notifier).fetchAliases(),
        ]);
      } catch (e) {
        print('[SECONDARY LOAD] Background hydration notice: $e');
      }
    }));
  }

  @override
  void dispose() {
    _progressController.dispose();
    _fadeController.dispose();
    _pulseController.dispose();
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
        body: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFFF8FBFF),
                Color(0xFFEAF3FD),
                Color(0xFFDCEBFC),
              ],
            ),
          ),
          child: SafeArea(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Spacer(flex: 3),
                // Smooth circular brand emblem with soft pulsing halo (no square box)
                FadeTransition(
                  opacity: _fadeController,
                  child: ScaleTransition(
                    scale: _scaleAnimation,
                    child: AnimatedBuilder(
                      animation: _pulseAnimation,
                      builder: (context, child) {
                        return Transform.scale(
                          scale: _pulseAnimation.value,
                          child: Container(
                            width: 152,
                            height: 152,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF195BAC).withValues(alpha: 0.07),
                            ),
                            child: child,
                          ),
                        );
                      },
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFFE1EFFD),
                          border: Border.all(
                            color: Colors.white,
                            width: 3,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF195BAC).withValues(alpha: 0.16),
                              blurRadius: 28,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: Padding(
                            padding: const EdgeInsets.all(10),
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
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                FadeTransition(
                  opacity: _fadeController,
                  child: Column(
                    children: [
                      const Text(
                        'BNXmail',
                        style: TextStyle(
                          color: Color(0xFF195BAC),
                          fontSize: 32,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.6,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Smart Mail • Casbox • Colab',
                        style: TextStyle(
                          color: const Color(0xFF195BAC).withValues(alpha: 0.68),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 28),
                // Engaging animated shimmer-style loading bar
                SizedBox(
                  width: 168,
                  height: 5,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: const LinearProgressIndicator(
                      backgroundColor: Color(0xFFCDE1F7),
                      valueColor: AlwaysStoppedAnimation<Color>(
                        Color(0xFF195BAC),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Preparing your workspace...',
                  style: TextStyle(
                    color: const Color(0xFF475569).withValues(alpha: 0.85),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Spacer(flex: 2),
                Text(
                  'Secure. Fast. Reliable.',
                  style: TextStyle(
                    color: const Color(0xFF195BAC).withValues(alpha: 0.55),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 28),
              ],
            ),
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
