import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../core/widgets/bnx_auth_widgets.dart';
import '../pages/forgot_password_screen.dart';
import '../notifiers/login_notifier.dart';
import '../notifiers/auth_notifier.dart';
import '../../../../data/email_provider.dart';
import '../../../../data/account_provider.dart';
import '../../../../data/colab_provider.dart';
import '../../../../data/app_state_provider.dart';
import '../../../../data/settings_provider.dart';
import '../../../../data/storage_provider.dart';
import '../../../../core/network/token_service.dart';
import '../../../../data/repositories/user_repository.dart';

class LoginScreen extends ConsumerStatefulWidget {
  final String? initialEmail;
  const LoginScreen({super.key, this.initialEmail});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with TickerProviderStateMixin {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _loginNotifier = LoginNotifier();
  bool _staySignedIn = false;
  bool _obscurePassword = true;

  late AnimationController _fadeController;
  late AnimationController _slideController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _logoSlideAnimation;
  late Animation<Offset> _cardSlideAnimation;

  @override
  void initState() {
    super.initState();
    if (widget.initialEmail != null && widget.initialEmail!.isNotEmpty) {
      _emailController.text = widget.initialEmail!;
    }
    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );

    _fadeAnimation = CurvedAnimation(
      parent: _fadeController,
      curve: Curves.easeIn,
    );

    _logoSlideAnimation =
        Tween<Offset>(begin: const Offset(0, -0.5), end: Offset.zero).animate(
          CurvedAnimation(parent: _slideController, curve: Curves.easeOutBack),
        );

    _cardSlideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.2), end: Offset.zero).animate(
          CurvedAnimation(parent: _slideController, curve: Curves.easeOutQuart),
        );

    _fadeController.forward();
    _slideController.forward();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _loginNotifier.dispose();
    _fadeController.dispose();
    _slideController.dispose();
    super.dispose();
  }

  void _handleSignIn() async {
    final success = await _loginNotifier.signIn(
      _emailController.text.trim(),
      _passwordController.text,
    );

    if (success && mounted) {
      final user = _loginNotifier.authenticatedUser;
      final newEmail =
          (user != null && user.email.trim().isNotEmpty
                  ? user.email
                  : _emailController.text)
              .trim()
              .toLowerCase();

      // Instantly set logged in state
      ref.read(authProvider.notifier).login();

      // Update provider contexts to the new account to prevent old data flashing
      ref.read(emailProvider.notifier).switchAccountContext(newEmail);
      ref.read(customLabelsProvider.notifier).switchAccountContext(newEmail);
      ref.read(colabListProvider.notifier).switchAccountContext(newEmail);
      ref.read(colabInvitationsProvider.notifier).switchAccountContext(newEmail);
      ref.read(casboxMessagesProvider.notifier).switchAccountContext(newEmail);
      ref.read(storageQuotaProvider.notifier).onAccountSwitched();
      ref.invalidate(settingsProvider);
      ref.read(settingsProvider.notifier).loadAllSettings(force: true);

      // Refresh account list, settings & Casbox in background so login navigates immediately
      Future.microtask(() {
        try {
          ref.read(accountsProvider.notifier).loadMailboxes();
          ref.read(appUiProvider.notifier).loadUserSettings(newEmail);
          ref.read(casboxMessagesProvider.notifier).fetchMessages();
        } catch (_) {}
      });

      // FAST PATH: Determine if onboarding is required.
      // Onboarding applies ONLY to BUSINESS accounts, and ONLY ONCE!
      final rawAccountType = user?.accountType?.toUpperCase();
      bool isBusiness = false;

      if (rawAccountType != null && rawAccountType.isNotEmpty) {
        isBusiness = (rawAccountType == 'BUSINESS');
      } else {
        // Check local cached settings first before making any network calls
        final localSettings = await TokenService.getUserSettings(newEmail);
        final cachedType = localSettings?['accountType']?.toString().toUpperCase() ??
            localSettings?['mode']?.toString().toUpperCase();
        if (cachedType != null && cachedType.isNotEmpty) {
          isBusiness = (cachedType == 'BUSINESS');
        } else {
          // Fallback with a short timeout so login never hangs
          try {
            final profile = await UserRepository.getProfile(email: newEmail).timeout(
              const Duration(milliseconds: 1200),
            );
            isBusiness = (profile?.accountType?.toUpperCase() == 'BUSINESS');
          } catch (_) {}
        }
      }

      if (isBusiness) {
        // Check local store first (instantaneous)
        bool alreadyOnboarded = await TokenService.isBusinessOnboardingCompleted(newEmail);
        if (!alreadyOnboarded && newEmail.contains('@')) {
          alreadyOnboarded = await TokenService.isBusinessOnboardingCompleted(
            newEmail.split('@').first,
          );
        }

        if (!alreadyOnboarded) {
          // Quick remote fallback with timeout so login never hangs
          try {
            alreadyOnboarded = await UserRepository.isBusinessAccountOnboarded(newEmail)
                .timeout(const Duration(milliseconds: 1500));
          } catch (_) {}
        }

        if (!alreadyOnboarded && mounted) {
          context.go(
            '/signup/business-onboarding',
            extra: {'email': newEmail},
          );
          return;
        }
      }

      if (mounted) {
        ref.read(appUiProvider.notifier).selectFolder('Inbox');
        ref.read(emailProvider.notifier).initialLoad();
        Future.microtask(() {
          try {
            ref.read(accountsProvider.notifier).loadMailboxes();
            ref.read(colabListProvider.notifier).loadGroups();
            ref.read(colabInvitationsProvider.notifier).loadInvitations();
            ref.read(casboxMessagesProvider.notifier).fetchMessages();
            ref.read(casboxConnectionsProvider.notifier).fetchConnections();
            ref.read(casboxBlockedContactsProvider.notifier).fetchBlockedContacts();
            ref.read(casboxAliasesProvider.notifier).fetchAliases();
          } catch (_) {}
        });
        context.go('/home');
      }
    } else if (mounted && _loginNotifier.value.generalError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_loginNotifier.value.generalError!),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  void _openForgotPassword(BuildContext context) {
    final identifier = _emailController.text.trim();
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push(
        '/forgot-password',
        extra: identifier.isNotEmpty ? {'identifier': identifier} : null,
      );
    } else {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ForgotPasswordScreen(
            initialIdentifier: identifier.isNotEmpty ? identifier : null,
          ),
        ),
      );
    }
  }

  void _openRegister(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.go('/signup/selection');
    }
  }

  @override
  Widget build(BuildContext context) {
    final canPop = GoRouter.maybeOf(context)?.canPop() ?? Navigator.of(context).canPop();
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompact = screenWidth < 520;

    return BnxAuthScaffold(
      maxWidth: 430,
      cardPadding: EdgeInsets.fromLTRB(
        isCompact ? 22 : 38,
        isCompact ? 30 : 40,
        isCompact ? 22 : 38,
        isCompact ? 26 : 34,
      ),
      onBack: canPop
          ? () {
              final router = GoRouter.maybeOf(context);
              if (router != null && router.canPop()) {
                router.pop();
              } else {
                Navigator.of(context).maybePop();
              }
            }
          : null,
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: SlideTransition(
          position: _cardSlideAnimation,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SlideTransition(
                position: _logoSlideAnimation,
                child: const BnxMailLogo(size: 50),
              ),
              const SizedBox(height: 18),
              Text(
                'Welcome Back',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: isCompact ? 24 : 26,
                  fontWeight: FontWeight.w800,
                  color: BnxAuthPalette.textPrimary,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Securely access your BNX Mail account.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: BnxAuthPalette.textSecondary,
                ),
              ),
              ValueListenableBuilder<LoginState>(
                valueListenable: _loginNotifier,
                builder: (context, state, child) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (state.generalError != null) ...[
                        const SizedBox(height: 18),
                        BnxInlineErrorBanner(message: state.generalError!),
                      ],
                      const SizedBox(height: 26),
                      Text(
                        'Email Address',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        decoration: BoxDecoration(
                          color: BnxAuthPalette.inputFill,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: state.emailError != null
                                ? const Color(0xFFEF4444)
                                : BnxAuthPalette.inputBorder,
                            width: 1.2,
                          ),
                        ),
                        child: TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            color: BnxAuthPalette.textPrimary,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'you@bnxmail.com',
                            hintStyle: GoogleFonts.inter(
                              fontSize: 13.5,
                              color: const Color(0xFF94A3B8),
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 14,
                            ),
                          ),
                          onSubmitted: (_) => _handleSignIn(),
                        ),
                      ),
                      if (state.emailError != null) ...[
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.only(left: 2),
                          child: Text(
                            state.emailError!,
                            style: GoogleFonts.inter(
                              color: const Color(0xFFEF4444),
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      Text(
                        'Password',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        decoration: BoxDecoration(
                          color: BnxAuthPalette.inputFill,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: state.passwordError != null
                                ? const Color(0xFFEF4444)
                                : BnxAuthPalette.inputBorder,
                            width: 1.2,
                          ),
                        ),
                        child: TextField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          textAlignVertical: TextAlignVertical.center,
                          autofillHints: const [AutofillHints.password],
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            color: BnxAuthPalette.textPrimary,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: '••••••••',
                            hintStyle: GoogleFonts.inter(
                              fontSize: 13.5,
                              color: const Color(0xFF94A3B8),
                              letterSpacing: 2,
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.fromLTRB(
                              14,
                              14,
                              8,
                              14,
                            ),
                            suffixIcon: IconButton(
                              tooltip: _obscurePassword
                                  ? 'Show password'
                                  : 'Hide password',
                              onPressed: () {
                                setState(() {
                                  _obscurePassword = !_obscurePassword;
                                });
                              },
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                color: BnxAuthPalette.textSecondary,
                                size: 19,
                              ),
                            ),
                          ),
                          onSubmitted: (_) => _handleSignIn(),
                        ),
                      ),
                      if (state.passwordError != null) ...[
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.only(left: 2),
                          child: Text(
                            state.passwordError!,
                            style: GoogleFonts.inter(
                              color: const Color(0xFFEF4444),
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => setState(
                                  () => _staySignedIn = !_staySignedIn,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 16,
                                      height: 16,
                                      decoration: BoxDecoration(
                                        color: _staySignedIn
                                            ? BnxAuthPalette.indigo
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(
                                          color: _staySignedIn
                                              ? BnxAuthPalette.indigo
                                              : const Color(0xFFCBD5E1),
                                          width: 1.4,
                                        ),
                                      ),
                                      child: _staySignedIn
                                          ? const Icon(
                                              Icons.check,
                                              size: 11,
                                              color: Colors.white,
                                            )
                                          : null,
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'Stay signed in',
                                        style: GoogleFonts.inter(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w500,
                                          color: const Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _openForgotPassword(context),
                                child: Text(
                                  'Forgot password?',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: BnxAuthPalette.indigo,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                      BnxAuthGradientButton(
                        label: 'Sign In',
                        isLoading: state.isLoading,
                        enabled: !state.isLoading,
                        onPressed: _handleSignIn,
                      ),
                      const SizedBox(height: 24),
                      const Divider(height: 1, color: Color(0xFFF1F5F9)),
                      const SizedBox(height: 18),
                      Center(
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          runSpacing: 4,
                          children: [
                            Text(
                              "Don't have an account? ",
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                color: BnxAuthPalette.textSecondary,
                              ),
                            ),
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _openRegister(context),
                                child: Text(
                                  'Create one for free',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: BnxAuthPalette.indigo,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
