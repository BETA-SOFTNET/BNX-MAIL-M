import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../core/widgets/bnx_auth_widgets.dart';
import '../../../../models/user_model.dart';
import '../pages/forgot_password_screen.dart';
import '../notifiers/login_notifier.dart';
import '../notifiers/auth_notifier.dart';
import '../../../../data/account_provider.dart';
import '../../../../core/network/session_coordinator.dart';

class LoginScreen extends ConsumerStatefulWidget {
  final String? initialEmail;
  final bool addAccount;
  const LoginScreen({super.key, this.initialEmail, this.addAccount = false});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with TickerProviderStateMixin {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _twoFaCodeController = TextEditingController();
  final _recoveryCodeController = TextEditingController();
  final _twoFaFocusNode = FocusNode();
  final _recoveryFocusNode = FocusNode();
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
    _twoFaCodeController.dispose();
    _recoveryCodeController.dispose();
    _twoFaFocusNode.dispose();
    _recoveryFocusNode.dispose();
    _loginNotifier.dispose();
    _fadeController.dispose();
    _slideController.dispose();
    super.dispose();
  }

  Future<void> _completeAuthenticatedLogin(UserModel? user) async {
    final newEmail =
        (user != null && user.email.trim().isNotEmpty
                ? user.email
                : _emailController.text)
            .trim()
            .toLowerCase();

    final accounts = ref.read(accountsProvider.notifier);
    try {
      if (widget.addAccount) {
        await accounts.loadMailboxes();
        if (mounted && context.canPop()) context.pop();
        return;
      }
      await accounts.switchAccount(newEmail);
      if (!mounted ||
          AccountSessionManager.instance.activeAccountEmail != newEmail) {
        return;
      }
      ref.read(authProvider.notifier).login();
      context.go('/home');
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not activate the account. Please try again.'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  void _handleSignIn() async {
    final success = await _loginNotifier.signIn(
      _emailController.text.trim(),
      _passwordController.text,
    );

    if (!mounted) return;
    if (success) {
      await _completeAuthenticatedLogin(_loginNotifier.authenticatedUser);
    } else if (_loginNotifier.value.requires2FA) {
      _twoFaCodeController.clear();
      _recoveryCodeController.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _twoFaFocusNode.canRequestFocus) {
          _twoFaFocusNode.requestFocus();
        }
      });
    } else if (_loginNotifier.value.generalError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_loginNotifier.value.generalError!),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Future<void> _handleVerifyTwoFactor() async {
    final state = _loginNotifier.value;
    final code = state.useRecoveryMode
        ? _recoveryCodeController.text.trim()
        : _twoFaCodeController.text.trim();
    final success = await _loginNotifier.verifyTwoFactorCode(code);
    if (!mounted) return;
    if (success) {
      await _completeAuthenticatedLogin(_loginNotifier.authenticatedUser);
    }
  }

  Future<void> _handleSendRecoveryOtp() async {
    final ok = await _loginNotifier.sendRecoveryOtp();
    if (!mounted) return;
    if (ok) {
      _recoveryCodeController.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _recoveryFocusNode.canRequestFocus) {
          _recoveryFocusNode.requestFocus();
        }
      });
    }
  }

  void _handleSwitchToRecovery({bool sendImmediately = false}) {
    _twoFaCodeController.clear();
    _loginNotifier.switchToRecoveryMode();
    if (sendImmediately) {
      _handleSendRecoveryOtp();
    }
  }

  void _handleSwitchToAuthenticator() {
    _loginNotifier.switchToAuthenticatorMode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _twoFaFocusNode.canRequestFocus) {
        _twoFaFocusNode.requestFocus();
      }
    });
  }

  void _handleBackToSignIn() {
    _twoFaCodeController.clear();
    _recoveryCodeController.clear();
    _loginNotifier.cancelTwoFactor();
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
          child: ValueListenableBuilder<LoginState>(
            valueListenable: _loginNotifier,
            builder: (context, state, child) {
              if (state.requires2FA) {
                return state.useRecoveryMode
                    ? _buildRecoveryCodeView(state, isCompact)
                    : _buildTwoFactorView(state, isCompact);
              }
              return _buildSignInForm(state, isCompact);
            },
          ),
        ),
      ),
    );
  }

  Widget _buildSuccessBanner(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFA7F3D0), width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Icon(
            Icons.check_circle_outline_rounded,
            size: 18,
            color: Color(0xFF15803D),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF166534),
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackToSignInLink() {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _handleBackToSignIn,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.arrow_back_rounded,
                size: 15,
                color: Color(0xFF475569),
              ),
              const SizedBox(width: 6),
              Text(
                'Back to Sign In',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xFF475569),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTwoFactorView(LoginState state, bool isCompact) {
    final code = _twoFaCodeController.text.trim();
    final canVerify = code.length >= 6 && !state.isLoading;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const BnxMailLogo(size: 50),
        const SizedBox(height: 18),
        Text(
          'Two-Factor\nAuthentication',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: isCompact ? 24 : 26,
            fontWeight: FontWeight.w800,
            color: BnxAuthPalette.textPrimary,
            letterSpacing: -0.5,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Enter the 6-digit code from your authenticator app.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w400,
            color: BnxAuthPalette.textSecondary,
          ),
        ),
        if (state.generalError != null) ...[
          const SizedBox(height: 18),
          BnxInlineErrorBanner(message: state.generalError!),
        ],
        const SizedBox(height: 22),
        Text(
          'Enter the 6-digit code from your Authenticator App',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1E293B),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _twoFaCodeController,
          focusNode: _twoFaFocusNode,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          maxLength: 6,
          autofillHints: const [AutofillHints.oneTimeCode],
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          style: GoogleFonts.inter(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: 8,
            color: BnxAuthPalette.textPrimary,
          ),
          decoration: InputDecoration(
            counterText: '',
            filled: true,
            fillColor: BnxAuthPalette.inputFill,
            hintText: '• • • • • •',
            hintStyle: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              letterSpacing: 4,
              color: const Color(0xFF94A3B8),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(
                color: BnxAuthPalette.inputBorder,
                width: 1.2,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(
                color: BnxAuthPalette.indigo,
                width: 1.6,
              ),
            ),
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (canVerify) _handleVerifyTwoFactor();
          },
        ),
        const SizedBox(height: 18),
        BnxAuthGradientButton(
          label: 'Verify Code',
          isLoading: state.isLoading,
          enabled: canVerify,
          onPressed: _handleVerifyTwoFactor,
        ),
        const SizedBox(height: 22),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _handleSwitchToRecovery(sendImmediately: false),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(
                'Use a backup recovery code',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: BnxAuthPalette.indigo,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _handleSwitchToRecovery(sendImmediately: true),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(
                "Don't have your device or recovery codes? Send code to email",
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: BnxAuthPalette.textSecondary,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        _buildBackToSignInLink(),
      ],
    );
  }

  Widget _buildRecoveryCodeView(LoginState state, bool isCompact) {
    final code = _recoveryCodeController.text.trim();
    final canVerify = code.length >= 6 && !state.isLoading;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const BnxMailLogo(size: 50),
        const SizedBox(height: 18),
        Text(
          'Recovery Code\nVerification',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: isCompact ? 24 : 26,
            fontWeight: FontWeight.w800,
            color: BnxAuthPalette.textPrimary,
            letterSpacing: -0.5,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Enter a backup recovery code to access your account.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w400,
            color: BnxAuthPalette.textSecondary,
          ),
        ),
        if (state.generalError != null) ...[
          const SizedBox(height: 18),
          BnxInlineErrorBanner(message: state.generalError!),
        ],
        if (state.successMessage != null) ...[
          const SizedBox(height: 18),
          _buildSuccessBanner(state.successMessage!),
        ],
        const SizedBox(height: 22),
        if (!state.recoveryOtpSent) ...[
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              onPressed: state.isSendingOtp ? null : _handleSendRecoveryOtp,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEEF2FF),
                foregroundColor: BnxAuthPalette.indigo,
                disabledBackgroundColor: const Color(0xFFEEF2FF),
                disabledForegroundColor: BnxAuthPalette.indigo.withValues(
                  alpha: 0.6,
                ),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: state.isSendingOtp
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          BnxAuthPalette.indigo,
                        ),
                      ),
                    )
                  : const Icon(Icons.mail_outline_rounded, size: 18),
              label: Text(
                'Send Recovery Code to Email',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ] else ...[
          Text(
            'Enter 6-digit Recovery Code',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _recoveryCodeController,
            focusNode: _recoveryFocusNode,
            keyboardType: TextInputType.text,
            textAlign: TextAlign.center,
            maxLength: 16,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9-]')),
            ],
            style: GoogleFonts.inter(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              letterSpacing: 6,
              color: BnxAuthPalette.textPrimary,
            ),
            decoration: InputDecoration(
              counterText: '',
              filled: true,
              fillColor: BnxAuthPalette.inputFill,
              hintText: '• • • • • •',
              hintStyle: GoogleFonts.inter(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: 4,
                color: const Color(0xFF94A3B8),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: BnxAuthPalette.inputBorder,
                  width: 1.2,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: BnxAuthPalette.indigo,
                  width: 1.6,
                ),
              ),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (canVerify) _handleVerifyTwoFactor();
            },
          ),
          const SizedBox(height: 12),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: state.isSendingOtp ? null : _handleSendRecoveryOtp,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  state.isSendingOtp ? 'Sending...' : 'Resend Code',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: BnxAuthPalette.indigo,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          BnxAuthGradientButton(
            label: 'Verify and Login',
            isLoading: state.isLoading,
            enabled: canVerify,
            onPressed: _handleVerifyTwoFactor,
          ),
        ],
        const SizedBox(height: 22),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _handleSwitchToAuthenticator,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(
                'Use Authenticator App instead',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: BnxAuthPalette.indigo,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        _buildBackToSignInLink(),
      ],
    );
  }

  Widget _buildSignInForm(LoginState state, bool isCompact) {
    return Column(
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
        Column(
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
                  ),
        ],
      );
  }
}
