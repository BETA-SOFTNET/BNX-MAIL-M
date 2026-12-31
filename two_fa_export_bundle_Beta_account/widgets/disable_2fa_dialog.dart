import 'dart:ui';
import 'package:flutter/material.dart';
import '../services/security_api_service.dart';

/// Unified responsive "Disable 2-Step Verification" modal matching the web
/// security flow (`POST /api/users/2fa/disable` with either `{password}` or `{code}`).
class Disable2FaDialog extends StatefulWidget {
  final SecurityApiService securityApiService;
  final String accessToken;
  final void Function(String message) onDisabled;

  const Disable2FaDialog({
    super.key,
    required this.securityApiService,
    required this.accessToken,
    required this.onDisabled,
  });

  static Future<void> show(
    BuildContext context, {
    required SecurityApiService securityApiService,
    required String accessToken,
    required void Function(String message) onDisabled,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'Disable 2-Step Verification',
      barrierColor: const Color(0x730F172A),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
          child: Disable2FaDialog(
            securityApiService: securityApiService,
            accessToken: accessToken,
            onDisabled: onDisabled,
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    );
  }

  @override
  State<Disable2FaDialog> createState() => _Disable2FaDialogState();
}

class _Disable2FaDialogState extends State<Disable2FaDialog> {
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();

  bool _useVerificationCode = false;
  bool _obscurePassword = true;
  bool _isSubmitting = false;
  String? _inlineError;

  @override
  void dispose() {
    _passwordController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  bool get _hasActiveInput => _useVerificationCode
      ? _codeController.text.trim().isNotEmpty
      : _passwordController.text.trim().isNotEmpty;

  Future<void> _handleDisable() async {
    if (_isSubmitting) return;

    final password = _passwordController.text.trim();
    final code = _codeController.text.trim();

    if (_useVerificationCode && code.isEmpty) {
      setState(() {
        _inlineError = 'Please enter your verification code or recovery code.';
      });
      return;
    }
    if (!_useVerificationCode && password.isEmpty) {
      setState(() {
        _inlineError =
            'Please enter your account password to disable 2-Step Verification.';
      });
      return;
    }
    if (widget.accessToken.trim().isEmpty) {
      setState(() {
        _inlineError = 'Authentication required. Please log in again.';
      });
      return;
    }

    setState(() {
      _inlineError = null;
      _isSubmitting = true;
    });

    try {
      final response = await widget.securityApiService.disable2Fa(
        accessToken: widget.accessToken,
        password: _useVerificationCode ? null : password,
        code: _useVerificationCode ? code : null,
      );
      if (!mounted) return;

      if (response.success) {
        final msg = response.message.isNotEmpty
            ? response.message
            : '2FA disabled successfully';
        widget.onDisabled(msg);
        Navigator.of(context).pop();
      } else {
        setState(() {
          _isSubmitting = false;
          _inlineError = response.message.isNotEmpty
              ? response.message
              : 'Failed to disable 2-Step Verification';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _inlineError = e
            .toString()
            .replaceAll('Exception: ', '')
            .replaceAll('ApiException(400): ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bool isNarrow = media.size.width < 460;

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: isNarrow ? media.size.width - 32 : 440,
          constraints: BoxConstraints(maxHeight: media.size.height * 0.9),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [
              BoxShadow(
                color: Color(0x330F172A),
                blurRadius: 32,
                offset: Offset(0, 14),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: EdgeInsets.all(isNarrow ? 20 : 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(
                        Icons.verified_user_outlined,
                        color: Color(0xFF2F02BF),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Disable 2-Step Verification',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'Confirm your identity to disable 2-Step Verification.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFF64748B),
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed:
                          _isSubmitting ? null : () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: Color(0xFF64748B),
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      tooltip: 'Close',
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                // Method Switcher
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _MethodTabButton(
                          label: 'Account Password',
                          icon: Icons.lock_outline_rounded,
                          isSelected: !_useVerificationCode,
                          onTap: _isSubmitting
                              ? null
                              : () => setState(() {
                                    _useVerificationCode = false;
                                    _inlineError = null;
                                  }),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: _MethodTabButton(
                          label: 'Verification Code',
                          icon: Icons.key_rounded,
                          isSelected: _useVerificationCode,
                          onTap: _isSubmitting
                              ? null
                              : () => setState(() {
                                    _useVerificationCode = true;
                                    _inlineError = null;
                                  }),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                // Input Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _useVerificationCode
                            ? 'Authenticator or Recovery Code'
                            : 'Account Password',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _inlineError != null
                                ? const Color(0xFFEF4444)
                                : const Color(0xFF2F02BF),
                            width: 1.5,
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: TextField(
                          controller: _useVerificationCode
                              ? _codeController
                              : _passwordController,
                          obscureText: !_useVerificationCode && _obscurePassword,
                          autofocus: true,
                          enabled: !_isSubmitting,
                          textAlignVertical: TextAlignVertical.center,
                          style: const TextStyle(
                            fontSize: 14,
                            color: Color(0xFF0F172A),
                          ),
                          onChanged: (_) => setState(() {
                            if (_inlineError != null) _inlineError = null;
                          }),
                          onSubmitted: (_) => _handleDisable(),
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 12),
                            prefixIcon: Icon(
                              _useVerificationCode
                                  ? Icons.key_rounded
                                  : Icons.lock_outline_rounded,
                              size: 18,
                              color: const Color(0xFF64748B),
                            ),
                            prefixIconConstraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            hintText: _useVerificationCode
                                ? 'Enter 6-digit code or recovery code'
                                : 'Enter your password',
                            hintStyle: const TextStyle(
                              fontSize: 13.5,
                              color: Color(0xFF94A3B8),
                            ),
                            suffixIcon: !_useVerificationCode
                                ? IconButton(
                                    onPressed: () => setState(
                                      () => _obscurePassword = !_obscurePassword,
                                    ),
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                      size: 18,
                                      color: const Color(0xFF64748B),
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                if (_inlineError != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          size: 16,
                          color: Color(0xFFDC2626),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _inlineError!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFFB91C1C),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),

                // Footer Actions
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: OutlinedButton(
                          onPressed: _isSubmitting
                              ? null
                              : () => Navigator.of(context).pop(),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF0F172A),
                            side: const BorderSide(color: Color(0xFFE2E8F0)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: ElevatedButton(
                          onPressed: _isSubmitting ? null : _handleDisable,
                          style: ElevatedButton.styleFrom(
                            elevation: 0,
                            backgroundColor: _hasActiveInput
                                ? const Color(0xFFEF4444)
                                : const Color(0xFFFCA5A5),
                            disabledBackgroundColor: const Color(0xFFFCA5A5),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: _isSubmitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text(
                                  'Disable',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MethodTabButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isSelected;
  final VoidCallback? onTap;

  const _MethodTabButton({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          gradient: isSelected
              ? const LinearGradient(
                  colors: [Color(0xFF2F02BF), Color(0xFF5228D9)],
                )
              : null,
          color: isSelected ? null : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: isSelected ? Colors.white : const Color(0xFF475569),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isSelected ? Colors.white : const Color(0xFF475569),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
