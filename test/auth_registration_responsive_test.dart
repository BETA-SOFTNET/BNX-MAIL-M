import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bnx_mail/core/widgets/bnx_auth_widgets.dart';
import 'package:flutter_bnx_mail/features/auth/presentation/pages/forgot_password_screen.dart';
import 'package:flutter_bnx_mail/features/auth/presentation/pages/login_screen.dart';
import 'package:flutter_bnx_mail/features/auth/presentation/pages/register_account_type_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpAndVerifyNoOverflow(
    WidgetTester tester,
    Widget child, {
    required Size size,
    required TargetPlatform platform,
    double textScale = 1.0,
  }) async {
    final errors = <FlutterErrorDetails>[];
    final oldOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains('overflowed') ||
          details.exceptionAsString().contains('RenderFlex')) {
        errors.add(details);
      } else {
        oldOnError?.call(details);
      }
    };

    debugDefaultTargetPlatformOverride = platform;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    try {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, widget) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
              ),
              child: widget!,
            ),
            home: child,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        errors,
        isEmpty,
        reason:
            'Overflow on $platform @ $size (scale $textScale): ${errors.map((e) => e.exceptionAsString()).join('\n')}',
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
      FlutterError.onError = oldOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  }

  testWidgets('LoginScreen renders exact UI without overflow across all OSes and viewports', (tester) async {
    final configs = [
      (TargetPlatform.windows, const Size(1200, 800), 1.0),
      (TargetPlatform.windows, const Size(360, 740), 1.25),
      (TargetPlatform.macOS, const Size(1280, 800), 1.0),
      (TargetPlatform.linux, const Size(1024, 720), 1.0),
      (TargetPlatform.android, const Size(320, 640), 1.3),
      (TargetPlatform.iOS, const Size(390, 844), 1.2),
    ];

    for (final (platform, size, scale) in configs) {
      await pumpAndVerifyNoOverflow(
        tester,
        const LoginScreen(),
        size: size,
        platform: platform,
        textScale: scale,
      );

      expect(find.byType(BnxMailLogo), findsOneWidget);
      expect(find.text('Welcome Back'), findsOneWidget);
      expect(find.text('Securely access your BNX Mail account.'), findsOneWidget);
      expect(find.text('Stay signed in'), findsOneWidget);
      expect(find.text('Forgot password?'), findsOneWidget);
      expect(find.text('Sign In'), findsOneWidget);
      expect(find.text('Create one for free'), findsOneWidget);
    }
  });

  testWidgets('ForgotPasswordScreen navigates from LoginScreen and renders without overflow', (tester) async {
    await pumpAndVerifyNoOverflow(
      tester,
      const LoginScreen(),
      size: const Size(360, 740),
      platform: TargetPlatform.android,
      textScale: 1.2,
    );

    await tester.ensureVisible(find.text('Forgot password?'));
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();

    expect(find.byType(ForgotPasswordScreen), findsOneWidget);
    expect(find.byType(BnxMailLogo), findsOneWidget);
    expect(find.text('Reset Password'), findsOneWidget);
    expect(find.text('Email or Username'), findsOneWidget);
    expect(find.text('Find Account'), findsOneWidget);
    expect(find.text('Back to Login'), findsOneWidget);

    await pumpAndVerifyNoOverflow(
      tester,
      const ForgotPasswordScreen(),
      size: const Size(320, 640),
      platform: TargetPlatform.iOS,
      textScale: 1.3,
    );
  });

  testWidgets('RegisterAccountTypeScreen renders all registration steps without overflow across OSes', (tester) async {
    const steps = [
      'selection',
      'profile',
      'mail',
      'mobile-verify',
      'password',
      'child-details',
      'child-parent-email',
      'child-parent-otp',
      'child-mail',
      'business-details',
      'business-sole',
      'business-org',
      'business-mail',
      'business-password',
    ];

    final viewports = [
      (TargetPlatform.windows, const Size(1200, 800), 1.25),
      (TargetPlatform.macOS, const Size(1280, 800), 1.0),
      (TargetPlatform.linux, const Size(800, 700), 1.0),
      (TargetPlatform.android, const Size(320, 640), 1.3),
      (TargetPlatform.iOS, const Size(375, 812), 1.2),
    ];

    for (final step in steps) {
      for (final (platform, size, scale) in viewports) {
        await pumpAndVerifyNoOverflow(
          tester,
          RegisterAccountTypeScreen(initialStep: step),
          size: size,
          platform: platform,
          textScale: scale,
        );
        expect(find.byType(BnxMailLogo), findsOneWidget);
      }
    }

    // Also verify selection step uses exact vector icons instead of emojis
    await pumpAndVerifyNoOverflow(
      tester,
      const RegisterAccountTypeScreen(initialStep: 'selection'),
      size: const Size(1200, 800),
      platform: TargetPlatform.windows,
    );
    expect(find.byType(BnxPersonalSilhouetteIcon), findsOneWidget);
    expect(find.byType(BnxChildFaceIcon), findsOneWidget);
    expect(find.byType(BnxBusinessBuildingIcon), findsOneWidget);
    expect(find.text('👶'), findsNothing);
    expect(find.text('🏢'), findsNothing);
  });

  testWidgets('Shared auth error banner, floating toast, and gradient button render without overflow on 320px viewport', (tester) async {
    await pumpAndVerifyNoOverflow(
      tester,
      BnxAuthScaffold(
        maxWidth: 430,
        floatingToast: BnxFloatingToast(
          message: 'User not found: connectwithravi2004@gmail.com',
          isError: true,
          onDismiss: () {},
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BnxMailLogo(size: 50),
            const SizedBox(height: 16),
            BnxInlineErrorBanner(
              message: 'User not found: connectwithravi2004@gmail.com',
              onDismiss: () {},
            ),
            const SizedBox(height: 16),
            BnxAuthGradientButton(
              label: 'Find Account',
              onPressed: () {},
            ),
          ],
        ),
      ),
      size: const Size(320, 640),
      platform: TargetPlatform.android,
      textScale: 1.3,
    );

    expect(find.byType(BnxInlineErrorBanner), findsOneWidget);
    expect(find.byType(BnxFloatingToast), findsOneWidget);
    expect(find.byType(BnxAuthGradientButton), findsOneWidget);
  });
}
