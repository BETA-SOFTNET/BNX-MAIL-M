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

  testWidgets('Registration page navigation and searchable country picker work cleanly without overflow', (tester) async {
    await pumpAndVerifyNoOverflow(
      tester,
      const RegisterAccountTypeScreen(initialStep: 'selection'),
      size: const Size(1200, 800),
      platform: TargetPlatform.windows,
    );

    // Selection -> Personal Details -> Back -> Selection
    await tester.tap(find.text('For myself'));
    await tester.pumpAndSettle();
    expect(find.text('Personal Details'), findsOneWidget);
    expect(find.text('dd-mm-yyyy'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Who is this account for?'), findsOneWidget);

    // Selection -> Child Details -> Back -> Selection
    await tester.tap(find.text('For my child'));
    await tester.pumpAndSettle();
    expect(find.text('Child Details'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Who is this account for?'), findsOneWidget);

    // Selection -> Business Details -> Back -> Selection
    await tester.tap(find.text('For business'));
    await tester.pumpAndSettle();
    expect(find.text('Enter business details'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Who is this account for?'), findsOneWidget);

    // Mobile Verify searchable country picker
    await pumpAndVerifyNoOverflow(
      tester,
      const RegisterAccountTypeScreen(initialStep: 'mobile-verify'),
      size: const Size(360, 740),
      platform: TargetPlatform.android,
    );

    await tester.tap(find.byIcon(Icons.arrow_drop_down));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.search_rounded), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'Ukraine');
    await tester.pumpAndSettle();
    expect(find.text('Ukraine +380'), findsOneWidget);

    await tester.tap(find.text('Ukraine +380'));
    await tester.pumpAndSettle();
    expect(find.text('+380'), findsOneWidget);
  });

  testWidgets('Child Details enforces minimum age 5 rule with banner and allows valid age 5-17', (tester) async {
    await pumpAndVerifyNoOverflow(
      tester,
      const RegisterAccountTypeScreen(initialStep: 'child-details'),
      size: const Size(1200, 800),
      platform: TargetPlatform.windows,
    );

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'ravi');
    await tester.enterText(fields.at(1), 'ravi');
    await tester.enterText(fields.at(2), '11-12-2026');
    await tester.tap(find.text('Next Step'));
    await tester.pumpAndSettle();

    expect(
      find.text('Child must be at least 5 years old to create an account.'),
      findsOneWidget,
    );
    expect(find.text('Child Details'), findsOneWidget);

    await tester.enterText(fields.at(2), '01-01-2015');
    await tester.tap(find.text('Next Step'));
    await tester.pumpAndSettle();

    expect(find.text('Parent Verification'), findsOneWidget);
  });

  testWidgets('Business Primary -> Sole Proprietorship and Organization navigation works cleanly', (tester) async {
    await pumpAndVerifyNoOverflow(
      tester,
      const RegisterAccountTypeScreen(initialStep: 'business-details'),
      size: const Size(1200, 800),
      platform: TargetPlatform.windows,
    );

    // Switch to Primary tab
    await tester.tap(find.text('Primary'));
    await tester.pumpAndSettle();
    expect(find.text('Sole Proprietorship'), findsOneWidget);
    expect(find.text('Organization'), findsOneWidget);

    // Sole Proprietorship -> Back
    await tester.tap(find.text('Sole Proprietorship'));
    await tester.pumpAndSettle();
    expect(find.text('Business Verification'), findsOneWidget);
    expect(find.text('Fetch GSTINs'), findsOneWidget);
    expect(find.text('Verify Identity'), findsOneWidget);

    await tester.ensureVisible(find.text('Back'));
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Sole Proprietorship'), findsOneWidget);

    // Organization -> Back
    await tester.ensureVisible(find.text('Organization'));
    await tester.tap(find.text('Organization'));
    await tester.pumpAndSettle();
    expect(find.text('CIN Number'), findsOneWidget);
    expect(find.text('PAN Number'), findsOneWidget);
    expect(find.text('Verify Identity'), findsOneWidget);

    await tester.ensureVisible(find.text('Back'));
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Organization'), findsOneWidget);

    // Back from Business details -> Selection
    await tester.ensureVisible(find.text('Back'));
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Who is this account for?'), findsOneWidget);
  });
}
