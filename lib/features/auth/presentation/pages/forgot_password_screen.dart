import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/widgets/bnx_auth_widgets.dart';
import '../../../../data/repositories/auth_repository.dart';

enum _ResetStep {
  findAccount,
  chooseMethod,
  verifyOtp,
  newPassword,
}

class ForgotPasswordScreen extends StatefulWidget {
  final String? initialIdentifier;

  const ForgotPasswordScreen({super.key, this.initialIdentifier});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  _ResetStep _step = _ResetStep.findAccount;

  final _identifierController = TextEditingController();
  final _otpController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _isLoading = false;
  bool _obscureNewPassword = true;
  bool _obscureConfirmPassword = true;

  String? _inlineError;
  String? _toastMessage;
  bool _toastIsError = false;
  Timer? _toastTimer;

  ForgotPasswordOptions? _options;
  String _selectedMethod = 'email'; // 'email' | 'phone'
  String? _resetToken;

  Timer? _resendTimer;
  int _resendSeconds = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initialIdentifier != null &&
        widget.initialIdentifier!.trim().isNotEmpty) {
      _identifierController.text = widget.initialIdentifier!.trim();
    }
    _identifierController.addListener(_onInputChanged);
    _otpController.addListener(_onInputChanged);
    _newPasswordController.addListener(_onInputChanged);
    _confirmPasswordController.addListener(_onInputChanged);
  }

  void _onInputChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    _resendTimer?.cancel();
    _identifierController.removeListener(_onInputChanged);
    _otpController.removeListener(_onInputChanged);
    _newPasswordController.removeListener(_onInputChanged);
    _confirmPasswordController.removeListener(_onInputChanged);
    _identifierController.dispose();
    _otpController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _showToast(String message, {required bool isError}) {
    _toastTimer?.cancel();
    setState(() {
      _toastMessage = message;
      _toastIsError = isError;
    });
    _toastTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() => _toastMessage = null);
      }
    });
  }

  void _dismissToast() {
    _toastTimer?.cancel();
    setState(() => _toastMessage = null);
  }

  void _startResendTimer() {
    _resendTimer?.cancel();
    setState(() => _resendSeconds = 59);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendSeconds <= 1) {
        timer.cancel();
        setState(() => _resendSeconds = 0);
      } else {
        setState(() => _resendSeconds--);
      }
    });
  }

  void _goBackToLogin() {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      if (router.canPop()) {
        router.pop();
      } else {
        router.go('/login');
      }
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _handleFindAccount() async {
    final identifier = _identifierController.text.trim();
    if (identifier.isEmpty || _isLoading) return;

    setState(() {
      _isLoading = true;
      _inlineError = null;
    });

    try {
      final options = await AuthRepository.getForgotPasswordOptions(identifier);
      if (!mounted) return;

      if (!options.hasEmail && !options.hasPhone) {
        final msg = 'User not found: $identifier';
        setState(() {
          _isLoading = false;
          _inlineError = msg;
        });
        _showToast(msg, isError: true);
        return;
      }

      setState(() {
        _isLoading = false;
        _options = options;
        _inlineError = null;
        _step = _ResetStep.chooseMethod;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      final msg = e.message.isNotEmpty ? e.message : 'User not found: $identifier';
      setState(() {
        _isLoading = false;
        _inlineError = msg;
      });
      _showToast(msg, isError: true);
    } catch (_) {
      if (!mounted) return;
      const msg = 'Unable to find account. Please try again.';
      setState(() {
        _isLoading = false;
        _inlineError = msg;
      });
      _showToast(msg, isError: true);
    }
  }

  Future<void> _handleSelectMethod(String method) async {
    if (_isLoading) return;
    final identifier = _identifierController.text.trim();

    setState(() {
      _isLoading = true;
      _inlineError = null;
      _selectedMethod = method;
    });

    try {
      await AuthRepository.sendForgotPasswordOtp(
        identifier: identifier,
        method: method,
      );
      if (!mounted) return;
      _otpController.clear();
      _startResendTimer();
      setState(() {
        _isLoading = false;
        _step = _ResetStep.verifyOtp;
      });
      _showToast(
        method == 'phone'
            ? 'OTP sent to your phone'
            : 'OTP sent to your email',
        isError: false,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _inlineError = e.message;
      });
      _showToast(e.message, isError: true);
    } catch (_) {
      if (!mounted) return;
      const msg = 'Failed to send verification code. Please try again.';
      setState(() {
        _isLoading = false;
        _inlineError = msg;
      });
      _showToast(msg, isError: true);
    }
  }

  Future<void> _handleResendOtp() async {
    if (_resendSeconds > 0 || _isLoading) return;
    await _handleSelectMethod(_selectedMethod);
  }

  Future<void> _handleVerifyOtp() async {
    final otp = _otpController.text.trim();
    if (otp.length != 6 || _isLoading) return;
    final identifier = _identifierController.text.trim();

    setState(() {
      _isLoading = true;
      _inlineError = null;
    });

    try {
      final token = await AuthRepository.verifyForgotPasswordOtp(
        identifier: identifier,
        otp: otp,
      );
      if (!mounted) return;
      _resendTimer?.cancel();
      setState(() {
        _isLoading = false;
        _resetToken = token;
        _inlineError = null;
        _step = _ResetStep.newPassword;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _inlineError = e.message;
      });
      _showToast(e.message, isError: true);
    } catch (_) {
      if (!mounted) return;
      const msg = 'Invalid or expired verification code.';
      setState(() {
        _isLoading = false;
        _inlineError = msg;
      });
      _showToast(msg, isError: true);
    }
  }

  Future<void> _handleResetPassword() async {
    final newPass = _newPasswordController.text;
    final confirmPass = _confirmPasswordController.text;

    final firstUnmet = BnxPasswordRules.firstUnmetMessage(newPass);
    if (firstUnmet != null) {
      setState(() {
        _inlineError = 'Password requirement not met: $firstUnmet.';
      });
      return;
    }
    if (newPass != confirmPass) {
      setState(() {
        _inlineError = 'Passwords do not match.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _inlineError = null;
    });

    final identifier = _identifierController.text.trim();
    try {
      await AuthRepository.resetPassword(
        identifier: identifier,
        newPassword: newPass,
        token: _resetToken,
        otp: _otpController.text.trim(),
      );
      if (!mounted) return;
      setState(() => _isLoading = false);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password reset successfully! Please sign in.'),
          backgroundColor: Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
        ),
      );

      final router = GoRouter.maybeOf(context);
      if (router != null) {
        router.go(
          '/login',
          extra: identifier.contains('@') ? {'prefillEmail': identifier} : null,
        );
      } else {
        Navigator.of(context).maybePop();
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _inlineError = e.message;
      });
      _showToast(e.message, isError: true);
    } catch (_) {
      if (!mounted) return;
      const msg = 'Failed to reset password. Please try again.';
      setState(() {
        _isLoading = false;
        _inlineError = msg;
      });
      _showToast(msg, isError: true);
    }
  }

  String get _titleText {
    if (_step == _ResetStep.newPassword) {
      return 'New Password';
    }
    return 'Reset Password';
  }

  String get _subtitleText {
    switch (_step) {
      case _ResetStep.findAccount:
        return 'Enter your details to find your account.';
      case _ResetStep.chooseMethod:
        return 'Choose how you want to receive your code.';
      case _ResetStep.verifyOtp:
        return _selectedMethod == 'phone'
            ? 'Check your phone for the verification code.'
            : 'Check your inbox for the verification code.';
      case _ResetStep.newPassword:
        return 'Choose a strong, secure password.';
    }
  }

  @override
  Widget build(BuildContext context) {
    return BnxAuthScaffold(
      maxWidth: 430,
      floatingToast: _toastMessage != null
          ? BnxFloatingToast(
              message: _toastMessage!,
              isError: _toastIsError,
              onDismiss: _dismissToast,
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const BnxMailLogo(size: 50),
          const SizedBox(height: 18),
          Text(
            _titleText,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: BnxAuthPalette.textPrimary,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _subtitleText,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w400,
              color: BnxAuthPalette.textSecondary,
              height: 1.4,
            ),
          ),
          if (_inlineError != null) ...[
            const SizedBox(height: 18),
            BnxInlineErrorBanner(
              message: _inlineError!,
              onDismiss: () => setState(() => _inlineError = null),
            ),
          ],
          const SizedBox(height: 24),
          _buildStepBody(),
          const SizedBox(height: 22),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 16),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _goBackToLogin,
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
                    Flexible(
                      child: Text(
                        'Back to Login',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF475569),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepBody() {
    switch (_step) {
      case _ResetStep.findAccount:
        return _buildFindAccountStep();
      case _ResetStep.chooseMethod:
        return _buildChooseMethodStep();
      case _ResetStep.verifyOtp:
        return _buildVerifyOtpStep();
      case _ResetStep.newPassword:
        return _buildNewPasswordStep();
    }
  }

  Widget _buildFindAccountStep() {
    final hasInput = _identifierController.text.trim().isNotEmpty;
    final hasError = _inlineError != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Email or Username',
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF1E293B),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: hasError
                ? BnxAuthPalette.inputErrorFill
                : BnxAuthPalette.inputFill,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: hasError
                  ? const Color(0xFFEF4444)
                  : BnxAuthPalette.inputBorder,
              width: 1.2,
            ),
          ),
          child: TextField(
            controller: _identifierController,
            keyboardType: TextInputType.emailAddress,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              color: BnxAuthPalette.textPrimary,
            ),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Enter your email or username',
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
            onChanged: (_) {
              if (_inlineError != null) {
                setState(() => _inlineError = null);
              }
            },
            onSubmitted: (_) => _handleFindAccount(),
          ),
        ),
        const SizedBox(height: 20),
        BnxAuthGradientButton(
          label: 'Find Account',
          enabled: hasInput,
          isLoading: _isLoading,
          onPressed: _handleFindAccount,
        ),
      ],
    );
  }

  Widget _buildChooseMethodStep() {
    final opts = _options;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Select a method to receive your verification code:',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: const Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 16),
        if (opts?.hasEmail ?? false)
          _MethodOptionCard(
            icon: Icons.mail_outline_rounded,
            iconColor: BnxAuthPalette.indigo,
            iconBg: const Color(0xFFEEF2FF),
            title: 'Email',
            subtitle: opts!.maskedEmail!,
            isDisabled: _isLoading,
            onTap: () => _handleSelectMethod('email'),
          ),
        if ((opts?.hasEmail ?? false) && (opts?.hasPhone ?? false))
          const SizedBox(height: 12),
        if (opts?.hasPhone ?? false)
          _MethodOptionCard(
            icon: Icons.phone_outlined,
            iconColor: BnxAuthPalette.gradientEnd,
            iconBg: const Color(0xFFDBEAFE),
            title: 'Phone',
            subtitle: opts!.maskedPhone!,
            isDisabled: _isLoading,
            onTap: () => _handleSelectMethod('phone'),
          ),
      ],
    );
  }

  Widget _buildVerifyOtpStep() {
    final methodLabel = _selectedMethod == 'phone' ? 'Phone' : 'Email';
    final otpValid = _otpController.text.trim().length == 6;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text.rich(
          TextSpan(
            style: GoogleFonts.inter(
              fontSize: 13,
              color: const Color(0xFF475569),
            ),
            children: [
              const TextSpan(text: "We've sent a code to your "),
              TextSpan(
                text: methodLabel,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: BnxAuthPalette.textPrimary,
                ),
              ),
              const TextSpan(text: '.'),
            ],
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 230),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _inlineError != null
                    ? const Color(0xFFEF4444)
                    : BnxAuthPalette.indigo,
                width: 1.5,
              ),
            ),
            child: TextField(
              controller: _otpController,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              maxLength: 6,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              style: GoogleFonts.robotoMono(
                fontSize: 22,
                fontWeight: FontWeight.w500,
                letterSpacing: 6,
                color: BnxAuthPalette.textPrimary,
              ),
              decoration: InputDecoration(
                counterText: '',
                border: InputBorder.none,
                isDense: true,
                hintText: '000000',
                hintStyle: GoogleFonts.robotoMono(
                  fontSize: 22,
                  fontWeight: FontWeight.w400,
                  letterSpacing: 6,
                  color: const Color(0xFF94A3B8),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
              ),
              onSubmitted: (_) => _handleVerifyOtp(),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 4,
          children: [
            Text(
              "Didn't receive the code?",
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: BnxAuthPalette.textSecondary,
              ),
            ),
            if (_resendSeconds > 0)
              Text.rich(
                TextSpan(
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: BnxAuthPalette.textSecondary,
                  ),
                  children: [
                    const TextSpan(text: 'Resend in '),
                    TextSpan(
                      text: '${_resendSeconds}s',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: BnxAuthPalette.indigo,
                      ),
                    ),
                  ],
                ),
              )
            else
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: _handleResendOtp,
                  child: Text(
                    'Resend Code',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: BnxAuthPalette.indigo,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        BnxAuthGradientButton(
          label: 'Verify Code',
          enabled: otpValid,
          isLoading: _isLoading,
          onPressed: _handleVerifyOtp,
        ),
        const SizedBox(height: 16),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: _isLoading
                ? null
                : () {
                    _resendTimer?.cancel();
                    setState(() {
                      _inlineError = null;
                      _step = _ResetStep.chooseMethod;
                    });
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                'Change Method',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: BnxAuthPalette.indigo,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNewPasswordStep() {
    final newPass = _newPasswordController.text;
    final confirmPass = _confirmPasswordController.text;
    final hasConfirmation = confirmPass.isNotEmpty;
    final matches = hasConfirmation && newPass == confirmPass;
    final canSubmit =
        BnxPasswordRules.allMet(newPass) && newPass == confirmPass;
    final confirmBorderColor = !hasConfirmation
        ? BnxAuthPalette.inputBorder
        : (matches ? const Color(0xFF047857) : const Color(0xFFDC2626));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'New Password',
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
            border: Border.all(color: BnxAuthPalette.inputBorder, width: 1.2),
          ),
          child: TextField(
            controller: _newPasswordController,
            obscureText: _obscureNewPassword,
            keyboardType: TextInputType.visiblePassword,
            autocorrect: false,
            enableSuggestions: false,
            textAlignVertical: TextAlignVertical.center,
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
              contentPadding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
              suffixIcon: IconButton(
                tooltip: _obscureNewPassword
                    ? 'Show new password'
                    : 'Hide new password',
                onPressed: () =>
                    setState(() => _obscureNewPassword = !_obscureNewPassword),
                icon: Icon(
                  _obscureNewPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 19,
                  color: BnxAuthPalette.textSecondary,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        BnxPasswordStrengthChecklist(password: newPass),
        const SizedBox(height: 16),
        Text(
          'Confirm Password',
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
            border: Border.all(color: confirmBorderColor, width: 1.2),
          ),
          child: TextField(
            controller: _confirmPasswordController,
            obscureText: _obscureConfirmPassword,
            keyboardType: TextInputType.visiblePassword,
            autocorrect: false,
            enableSuggestions: false,
            textAlignVertical: TextAlignVertical.center,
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
              contentPadding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
              suffixIcon: IconButton(
                tooltip: _obscureConfirmPassword
                    ? 'Show confirm password'
                    : 'Hide confirm password',
                onPressed: () => setState(
                  () => _obscureConfirmPassword = !_obscureConfirmPassword,
                ),
                icon: Icon(
                  _obscureConfirmPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 19,
                  color: BnxAuthPalette.textSecondary,
                ),
              ),
            ),
            onSubmitted: (_) {
              if (canSubmit && !_isLoading) _handleResetPassword();
            },
          ),
        ),
        if (hasConfirmation) ...[
          const SizedBox(height: 6),
          BnxPasswordFeedbackRow(
            text: matches ? 'Passwords match' : 'Passwords do not match',
            met: matches,
          ),
        ],
        const SizedBox(height: 22),
        BnxAuthGradientButton(
          label: 'Reset Password',
          enabled: canSubmit,
          isLoading: _isLoading,
          onPressed: _handleResetPassword,
        ),
      ],
    );
  }
}

class _MethodOptionCard extends StatefulWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String subtitle;
  final bool isDisabled;
  final VoidCallback onTap;

  const _MethodOptionCard({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.subtitle,
    required this.isDisabled,
    required this.onTap,
  });

  @override
  State<_MethodOptionCard> createState() => _MethodOptionCardState();
}

class _MethodOptionCardState extends State<_MethodOptionCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.isDisabled
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: _hovered ? const Color(0xFFF8FAFC) : const Color(0xFFFAFAFC),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: widget.isDisabled ? null : widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _hovered
                    ? BnxAuthPalette.indigo.withValues(alpha: 0.5)
                    : const Color(0xFFE5E7EB),
                width: 1.2,
              ),
            ),
            child: Row(
              children: [
                BnxIconBadge(
                  icon: widget.icon,
                  iconColor: widget.iconColor,
                  backgroundColor: widget.iconBg,
                  size: 40,
                  iconSize: 20,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.title,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: BnxAuthPalette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.subtitle,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w400,
                          color: BnxAuthPalette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
