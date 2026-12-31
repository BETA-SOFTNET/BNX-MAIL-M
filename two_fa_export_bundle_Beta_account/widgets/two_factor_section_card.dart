import 'package:flutter/material.dart';
import '../services/security_api_service.dart';
import 'disable_2fa_dialog.dart';
import 'enable_2fa_dialog.dart';

/// Drop-in "2-Step Verification" section row matching the
/// Beta / Manage Account -> Account & Security -> 2-Step Verification UI.
class TwoFactorSectionCard extends StatefulWidget {
  final String accessToken;
  final String accountEmail;
  final bool? initialTwoFactorEnabled;
  final SecurityApiService? securityApiService;
  final ValueChanged<bool>? onStatusChanged;
  final Color accentColor;
  final bool isDark;

  const TwoFactorSectionCard({
    super.key,
    required this.accessToken,
    required this.accountEmail,
    this.initialTwoFactorEnabled,
    this.securityApiService,
    this.onStatusChanged,
    this.accentColor = const Color(0xFF2F02BF),
    this.isDark = false,
  });

  @override
  State<TwoFactorSectionCard> createState() => _TwoFactorSectionCardState();
}

class _TwoFactorSectionCardState extends State<TwoFactorSectionCard> {
  late final SecurityApiService _apiService;
  bool _is2FaEnabled = false;
  bool _isLoadingStatus = false;

  @override
  void initState() {
    super.initState();
    _apiService = widget.securityApiService ?? SecurityApiService();
    _is2FaEnabled = widget.initialTwoFactorEnabled ?? false;
    _syncStatusFromApi();
  }

  @override
  void didUpdateWidget(covariant TwoFactorSectionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.accessToken != oldWidget.accessToken ||
        widget.accountEmail != oldWidget.accountEmail) {
      _syncStatusFromApi();
    }
  }

  Future<void> _syncStatusFromApi() async {
    if (widget.accessToken.isEmpty) return;
    setState(() => _isLoadingStatus = true);
    try {
      final res = await _apiService.fetchCurrentUser(widget.accessToken);
      if (!mounted) return;
      if (res.success) {
        final parsed = SecurityApiService.parseTwoFactorEnabled(res.data);
        if (parsed != null) {
          setState(() => _is2FaEnabled = parsed);
          widget.onStatusChanged?.call(parsed);
        }
      }
    } finally {
      if (mounted) setState(() => _isLoadingStatus = false);
    }
  }

  void _showFeedback(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _handleActionTap() {
    if (widget.accessToken.isEmpty) {
      _showFeedback('Session expired. Please sign in again.');
      return;
    }

    if (_is2FaEnabled) {
      Disable2FaDialog.show(
        context,
        securityApiService: _apiService,
        accessToken: widget.accessToken,
        onDisabled: (message) {
          setState(() => _is2FaEnabled = false);
          widget.onStatusChanged?.call(false);
          _showFeedback(message);
          _syncStatusFromApi();
        },
      );
    } else {
      Enable2FaDialog.show(
        context,
        securityApiService: _apiService,
        accessToken: widget.accessToken,
        accountEmail: widget.accountEmail,
        requireApiSuccess: true,
        onEnabled: () {
          setState(() => _is2FaEnabled = true);
          widget.onStatusChanged?.call(true);
          _syncStatusFromApi();
        },
        onFeedback: _showFeedback,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = widget.isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor =
        widget.isDark ? const Color(0xFF334155) : const Color(0xFFDADCE0);
    final titleColor = widget.isDark ? Colors.white : const Color(0xFF202124);
    final subtitleColor =
        widget.isDark ? Colors.white60 : const Color(0xFF5F6368);

    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: _isLoadingStatus ? null : _handleActionTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            children: [
              Icon(Icons.smartphone_rounded, color: subtitleColor, size: 22),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '2-Step Verification',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: _is2FaEnabled
                            ? const Color(0xFFECFDF5)
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        _is2FaEnabled ? 'On' : 'Off',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _is2FaEnabled
                              ? const Color(0xFF059669)
                              : subtitleColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _is2FaEnabled
                          ? 'Your account is protected with 2-step verification.'
                          : 'Protect your account with an extra layer of security.',
                      style: TextStyle(fontSize: 12.5, color: subtitleColor),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (_isLoadingStatus)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: borderColor),
                  ),
                  child: Text(
                    _is2FaEnabled ? 'Manage' : 'Set up',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: widget.accentColor,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
