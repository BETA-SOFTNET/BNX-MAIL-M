import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import '../widgets/bnx_animations.dart';
import '../../features/dashboard/presentation/dashboard_shell.dart';
import '../../features/dashboard/presentation/splash_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/help/presentation/help_support_screen.dart';
import '../../features/ai/presentation/analytics_screen.dart';
import '../../features/inbox/presentation/compose_screen.dart';
import '../../features/inbox/presentation/draft_detail_screen.dart';
import '../../features/auth/presentation/pages/login_screen.dart';
import '../../features/auth/presentation/pages/forgot_password_screen.dart';
import '../../features/auth/presentation/pages/register_account_type_screen.dart';
import '../../features/auth/presentation/pages/business_onboarding_screen.dart';
import '../widgets/email_body.dart';
import '../../features/dashboard/presentation/connect_settings_screen.dart';
import '../../features/profile/presentation/manage_account_screen.dart';
import '../../features/profile/presentation/profile_screen.dart';
import '../../features/labels/presentation/manage_labels_screen.dart';
import '../../features/backup/presentation/mail_backup_screen.dart';
import '../../standalone_macos_storage/standalone_macos_storage.dart';

final GlobalKey<NavigatorState> _rootNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'root',
);

final goRouter = GoRouter(
  navigatorKey: _rootNavigatorKey,
  initialLocation: '/',
  routes: [
    GoRoute(path: '/', builder: (context, state) => const SplashScreen()),
    GoRoute(
      path: '/login',
      builder: (context, state) {
        final extra = state.extra;
        String? prefillEmail;
        if (extra is Map) {
          prefillEmail = extra['prefillEmail']?.toString();
        }
        return LoginScreen(initialEmail: prefillEmail);
      },
    ),
    GoRoute(
      path: '/forgot-password',
      builder: (context, state) {
        final extra = state.extra;
        String? initialIdentifier;
        if (extra is Map) {
          initialIdentifier = extra['identifier']?.toString();
        }
        return ForgotPasswordScreen(initialIdentifier: initialIdentifier);
      },
    ),
    GoRoute(
      path: '/register',
      builder: (context, state) => const RegisterAccountTypeScreen(),
    ),
    GoRoute(
      path: '/signup',
      redirect: (context, state) => '/signup/selection',
    ),
    GoRoute(
      path: '/signup/selection',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'selection'),
    ),
    GoRoute(
      path: '/signup/profile',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'profile'),
    ),
    GoRoute(
      path: '/signup/mail',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'mail'),
    ),
    GoRoute(
      path: '/signup/mobile-verify',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'mobile-verify'),
    ),
    GoRoute(
      path: '/signup/password',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'password'),
    ),
    GoRoute(
      path: '/signup/child',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'child'),
    ),
    GoRoute(
      path: '/signup/child-details',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'child-details'),
    ),
    GoRoute(
      path: '/signup/child-parent-email',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'child-parent-email'),
    ),
    GoRoute(
      path: '/signup/child-parent-otp',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'child-parent-otp'),
    ),
    GoRoute(
      path: '/signup/child-mail',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'child-mail'),
    ),
    GoRoute(
      path: '/signup/child-password',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'child-password'),
    ),
    GoRoute(
      path: '/signup/business',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'business'),
    ),
    GoRoute(
      path: '/signup/business-details',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'business-details'),
    ),
    GoRoute(
      path: '/signup/business-sole',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'business-sole'),
    ),
    GoRoute(
      path: '/signup/business-org',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'business-org'),
    ),
    GoRoute(
      path: '/signup/business-mail',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'business-mail'),
    ),
    GoRoute(
      path: '/signup/business-password',
      builder: (context, state) => const RegisterAccountTypeScreen(initialStep: 'business-password'),
    ),
    GoRoute(
      path: '/signup/business-onboarding',
      builder: (context, state) => BusinessOnboardingScreen(
        initialData: state.extra as Map<String, dynamic>?,
      ),
    ),
    GoRoute(
      path: '/business-onboarding',
      redirect: (context, state) => '/signup/business-onboarding',
    ),
    GoRoute(
      path: '/manage-account',
      pageBuilder: (context, state) {
        if (defaultTargetPlatform == TargetPlatform.macOS) {
          return NoTransitionPage(key: state.pageKey, child: const ManageAccountScreen());
        }
        return CustomTransitionPage(
          key: state.pageKey,
          child: const ManageAccountScreen(),
          transitionDuration: BNXDurations.normal,
          reverseTransitionDuration: BNXDurations.fast,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (MediaQuery.of(context).disableAnimations) return child;
            final fade = CurvedAnimation(parent: animation, curve: BNXCurves.enter);
            final slide = Tween<Offset>(begin: const Offset(0, 0.04), end: Offset.zero)
                .animate(CurvedAnimation(parent: animation, curve: BNXCurves.enter));
            return FadeTransition(opacity: fade, child: SlideTransition(position: slide, child: child));
          },
        );
      },
    ),
    GoRoute(
      path: '/storage',
      pageBuilder: (context, state) => NoTransitionPage(
        key: state.pageKey,
        child: MacOsStoragePage(
          onBack: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/home');
            }
          },
          backButtonTooltip: 'Back to Mail',
        ),
      ),
    ),
    ShellRoute(
      builder: (context, state, child) {
        return DashboardShell(child: child);
      },
      routes: [
        GoRoute(
          path: '/home',
          pageBuilder: (context, state) => const NoTransitionPage(
            key: ValueKey('mail_casbox_shell'),
            child: SizedBox.shrink(),
          ),
        ),
        GoRoute(
          path: '/colab',
          pageBuilder: (context, state) => const NoTransitionPage(
            key: ValueKey('mail_casbox_shell'),
            child: SizedBox.shrink(),
          ),
        ),
        GoRoute(
          path: '/compose',
          pageBuilder: (context, state) => NoTransitionPage(
            key: state.pageKey,
            child: ComposeScreen(initiallyCasbox: state.extra == 'casbox'),
          ),
        ),
        GoRoute(
          path: '/settings',
          pageBuilder: (context, state) => NoTransitionPage(
            key: state.pageKey,
            child: const SettingsScreen(),
          ),
        ),
        GoRoute(
          path: '/profile',
          redirect: (context, state) {
            if (defaultTargetPlatform == TargetPlatform.macOS) {
              return '/manage-account';
            }
            return null;
          },
          pageBuilder: (context, state) => NoTransitionPage(
            key: state.pageKey,
            child: const ProfileScreen(),
          ),
        ),
        GoRoute(
          path: '/email/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            final reader = EmailBody(
              key: ValueKey(id),
              emailId: id,
              navigation: EmailDetailNavigation.fromExtra(state.extra, id),
            );
            if (defaultTargetPlatform == TargetPlatform.macOS) {
              return NoTransitionPage(key: state.pageKey, child: reader);
            }
            return CustomTransitionPage(
              key: state.pageKey,
              child: reader,
              transitionDuration: BNXDurations.normal,
              reverseTransitionDuration: BNXDurations.fast,
              transitionsBuilder: (context, animation, secondaryAnimation, child) {
                if (MediaQuery.of(context).disableAnimations) return child;
                final fade = CurvedAnimation(parent: animation, curve: BNXCurves.enter);
                final slide = Tween<Offset>(begin: const Offset(0.06, 0), end: Offset.zero)
                    .animate(CurvedAnimation(parent: animation, curve: BNXCurves.enter));
                return FadeTransition(opacity: fade, child: SlideTransition(position: slide, child: child));
              },
            );
          },
        ),
        GoRoute(
          path: '/draft/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            if (defaultTargetPlatform == TargetPlatform.macOS) {
              return NoTransitionPage(key: state.pageKey, child: DraftDetailScreen(draftId: id));
            }
            return CustomTransitionPage(
              key: state.pageKey,
              child: DraftDetailScreen(draftId: id),
              transitionDuration: BNXDurations.normal,
              reverseTransitionDuration: BNXDurations.fast,
              transitionsBuilder: (context, animation, secondaryAnimation, child) {
                if (MediaQuery.of(context).disableAnimations) return child;
                final fade = CurvedAnimation(parent: animation, curve: BNXCurves.enter);
                final slide = Tween<Offset>(begin: const Offset(0.06, 0), end: Offset.zero)
                    .animate(CurvedAnimation(parent: animation, curve: BNXCurves.enter));
                return FadeTransition(opacity: fade, child: SlideTransition(position: slide, child: child));
              },
            );
          },
        ),
        GoRoute(
          path: '/help',
          pageBuilder: (context, state) => NoTransitionPage(
            key: state.pageKey,
            child: const HelpSupportScreen(),
          ),
        ),
        GoRoute(
          path: '/analytics',
          pageBuilder: (context, state) => NoTransitionPage(
            key: state.pageKey,
            child: const AnalyticsScreen(),
          ),
        ),
        GoRoute(
          path: '/connect-settings',
          pageBuilder: (context, state) => NoTransitionPage(
            key: state.pageKey,
            child: const ConnectSettingsScreen(),
          ),
        ),
        GoRoute(
          path: '/manage-account',
          pageBuilder: (context, state) => NoTransitionPage(
            key: state.pageKey,
            child: const ManageAccountScreen(),
          ),
        ),
        GoRoute(
          path: '/manage-labels',
          pageBuilder: (context, state) => NoTransitionPage(
            key: state.pageKey,
            child: const ManageLabelsScreen(),
          ),
        ),
        GoRoute(
          path: '/backup',
          pageBuilder: (context, state) => NoTransitionPage(
            key: state.pageKey,
            child: const MailBackupScreen(),
          ),
        ),
      ],
    ),
  ],
);
