import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/security_api_service.dart';

/// Unified responsive "Enable 2-Step Verification" modal shared across
/// Desktop/Web (macOS, Windows, Linux, Web) and Mobile (Android, iOS).
class Enable2FaDialog extends StatefulWidget {
  final SecurityApiService securityApiService;
  final String accessToken;
  final String accountEmail;
  final VoidCallback onEnabled;
  final void Function(String message) onFeedback;

  /// When true, the dialog requires [SecurityApiService.verify2Fa] to return
  /// `success == true` before closing; when false (legacy mobile fallback),
  /// it enables locally after the verification call completes.
  final bool requireApiSuccess;

  const Enable2FaDialog({
    super.key,
    required this.securityApiService,
    required this.accessToken,
    required this.accountEmail,
    required this.onEnabled,
    required this.onFeedback,
    this.requireApiSuccess = true,
  });

  static Future<void> show(
    BuildContext context, {
    required SecurityApiService securityApiService,
    required String accessToken,
    required String accountEmail,
    required VoidCallback onEnabled,
    required void Function(String message) onFeedback,
    bool requireApiSuccess = true,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'Enable 2-Step Verification',
      barrierColor: const Color(0x730F172A),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
          child: Enable2FaDialog(
            securityApiService: securityApiService,
            accessToken: accessToken,
            accountEmail: accountEmail,
            onEnabled: onEnabled,
            onFeedback: onFeedback,
            requireApiSuccess: requireApiSuccess,
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    );
  }

  @override
  State<Enable2FaDialog> createState() => _Enable2FaDialogState();
}

class _Enable2FaDialogState extends State<Enable2FaDialog> {
  static const String _fallbackSecret = 'F6ELZY2Z7N5SDEJWEYOZYX6BV4Y2WIV3';

  final TextEditingController _codeController = TextEditingController();
  final FocusNode _codeFocusNode = FocusNode();

  String _secretKey = '';
  String _qrData = '';
  bool _isLoadingSetup = true;
  bool _isVerifying = false;
  bool _copiedSecret = false;

  @override
  void initState() {
    super.initState();
    _codeFocusNode.addListener(_onFocusChange);
    _loadSetupData();
  }

  void _onFocusChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _codeFocusNode.removeListener(_onFocusChange);
    _codeFocusNode.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _loadSetupData() async {
    try {
      final setupRes = await widget.securityApiService.setup2Fa(widget.accessToken);
      if (!mounted) return;
      setState(() {
        if (setupRes.success && setupRes.data is Map) {
          final data = setupRes.data as Map;
          _secretKey = data['secret']?.toString() ??
              data['secretKey']?.toString() ??
              _fallbackSecret;
          _qrData = data['qrCodeUrl']?.toString() ??
              data['qrCode']?.toString() ??
              data['url']?.toString() ??
              '';
        } else {
          _secretKey = _fallbackSecret;
        }
        _isLoadingSetup = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _secretKey = _fallbackSecret;
        _isLoadingSetup = false;
      });
    }
  }

  String _formatSecretInGroups(String raw) {
    final clean = raw.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    if (clean.isEmpty) return '';
    final buffer = StringBuffer();
    for (int i = 0; i < clean.length; i++) {
      if (i > 0 && i % 4 == 0) {
        buffer.write(' ');
      }
      buffer.write(clean[i]);
    }
    return buffer.toString();
  }

  Future<void> _copySecretKey() async {
    final key = _secretKey.isNotEmpty ? _secretKey : _fallbackSecret;
    await Clipboard.setData(ClipboardData(text: key));
    if (!mounted) return;
    setState(() => _copiedSecret = true);
    widget.onFeedback('Secret key copied to clipboard');
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _copiedSecret = false);
      }
    });
  }

  Future<void> _submitVerification() async {
    final code = _codeController.text.trim();
    if (code.length < 6 || _isVerifying) return;

    setState(() => _isVerifying = true);
    final verifyRes = await widget.securityApiService.verify2Fa(
      accessToken: widget.accessToken,
      code: code,
    );

    if (!mounted) return;
    setState(() => _isVerifying = false);

    if (verifyRes.success || !widget.requireApiSuccess) {
      widget.onEnabled();
      Navigator.of(context).pop();
      widget.onFeedback('2-Step Verification enabled successfully!');
    } else {
      widget.onFeedback(
        verifyRes.message.isNotEmpty
            ? verifyRes.message
            : 'Invalid 6-digit verification code.',
      );
    }
  }

  Widget _buildQrCodeImage() {
    final effectiveKey = _secretKey.isNotEmpty ? _secretKey : _fallbackSecret;
    final emailLabel = widget.accountEmail.trim().isNotEmpty
        ? widget.accountEmail.trim()
        : 'user@bnxmail.com';
    final effectiveData = _qrData.trim().isNotEmpty
        ? _qrData.trim()
        : 'otpauth://totp/B2Auth:$emailLabel?secret=$effectiveKey&issuer=B2Auth';

    const double qrSize = 138;

    if (effectiveData.startsWith('data:image')) {
      try {
        final base64Str = effectiveData.split(',').last;
        return Image.memory(
          base64Decode(base64Str),
          width: qrSize,
          height: qrSize,
          fit: BoxFit.contain,
        );
      } catch (_) {}
    }

    if (effectiveData.startsWith('http')) {
      return Image.network(
        effectiveData,
        width: qrSize,
        height: qrSize,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) => const Icon(
          Icons.qr_code_2_rounded,
          size: qrSize,
          color: Color(0xFF0F172A),
        ),
      );
    }

    final qrImageUrl =
        'https://api.qrserver.com/v1/create-qr-code/?size=200x200&data=${Uri.encodeComponent(effectiveData)}';

    return Image.network(
      qrImageUrl,
      width: qrSize,
      height: qrSize,
      fit: BoxFit.contain,
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        return const SizedBox(
          width: qrSize,
          height: qrSize,
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        );
      },
      errorBuilder: (context, error, stackTrace) => const Icon(
        Icons.qr_code_2_rounded,
        size: qrSize,
        color: Color(0xFF0F172A),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rawSecret = _secretKey.isNotEmpty ? _secretKey : _fallbackSecret;
    final formattedSecret = _formatSecretInGroups(rawSecret);
    final bool canVerify = _codeController.text.trim().length == 6 && !_isLoadingSetup;
    final bool isNarrowMobile = MediaQuery.of(context).size.width < 420;

    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      insetPadding: EdgeInsets.symmetric(
        horizontal: isNarrowMobile ? 18 : 24,
        vertical: 24,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0F172A).withValues(alpha: 0.16),
                blurRadius: 32,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: SingleChildScrollView(
              padding: EdgeInsets.all(isNarrowMobile ? 20 : 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top Header: Shield Icon + Title + Close X
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.verified_user_outlined,
                        color: Color(0xFF2F02BF),
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Enable 2-Step Verification',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: InkWell(
                          onTap: () => Navigator.of(context).pop(),
                          borderRadius: BorderRadius.circular(16),
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 14),

                  // Subtitle
                  const Text(
                    'Scan this QR code with your authenticator app (Google Authenticator, Microsoft Authenticator, Authy, etc.) or manually enter the key below.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xFF64748B),
                      height: 1.45,
                    ),
                  ),

                  const SizedBox(height: 16),

                  // QR Card or Loader
                  if (_isLoadingSetup)
                    const SizedBox(
                      height: 164,
                      child: Center(
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                    )
                  else ...[
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF0F172A).withValues(alpha: 0.05),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: _buildQrCodeImage(),
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Secret Key Header Row: Label + Copy button
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const Expanded(
                          child: Text(
                            'SECRET KEY (MANUAL ENTRY)',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: Color(0xFF64748B),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: InkWell(
                            onTap: _copySecretKey,
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: _copiedSecret
                                      ? const Color(0xFF16A34A)
                                      : const Color(0xFFE2E8F0),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _copiedSecret
                                        ? Icons.check_rounded
                                        : Icons.copy_rounded,
                                    size: 12,
                                    color: _copiedSecret
                                        ? const Color(0xFF16A34A)
                                        : const Color(0xFF334155),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    _copiedSecret ? 'Copied' : 'Copy',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: _copiedSecret
                                          ? const Color(0xFF16A34A)
                                          : const Color(0xFF334155),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 8),

                    // Secret Key Blue-Tinted Pill Box
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF3F6FF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SelectableText(
                        formattedSecret,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          color: Color(0xFF3730A3),
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Verification Code Section
                    const Text(
                      'Verification Code',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Enter the current 6-digit code shown in your app',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 8),

                    Container(
                      height: 46,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _codeFocusNode.hasFocus
                              ? const Color(0xFF2F02BF)
                              : const Color(0xFFCBD5E1),
                          width: _codeFocusNode.hasFocus ? 1.5 : 1,
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.center,
                      child: TextField(
                        controller: _codeController,
                        focusNode: _codeFocusNode,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.done,
                        textAlign: TextAlign.center,
                        maxLength: 6,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) {
                          if (canVerify && !_isVerifying) {
                            _submitVerification();
                          }
                        },
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 5,
                          color: Color(0xFF0F172A),
                        ),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          counterText: '',
                          contentPadding: EdgeInsets.zero,
                          hintText: '0 0 0 0 0 0',
                          hintStyle: TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 3.5,
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 20),

                  // Bottom Action Row
                  Row(
                    children: [
                      Expanded(
                        flex: 1,
                        child: TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(
                              color: Color(0xFF2F02BF),
                              fontWeight: FontWeight.w600,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: SizedBox(
                          height: 44,
                          child: ElevatedButton(
                            onPressed: (!canVerify || _isVerifying)
                                ? null
                                : _submitVerification,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF2F02BF),
                              disabledBackgroundColor: const Color(0xFFD1D5DB),
                              foregroundColor: Colors.white,
                              disabledForegroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: _isVerifying
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text(
                                    'Verify & Enable',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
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
      ),
    );
  }
}
