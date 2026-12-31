import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Shared brand palette and gradients matching the BNX Mail auth & onboarding design.
class BnxAuthPalette {
  static const Color gradientStart = Color(0xFF5B35E5);
  static const Color gradientEnd = Color(0xFF2563EB);
  static const Color indigo = Color(0xFF4F46E5);
  static const Color indigoDark = Color(0xFF4338CA);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSecondary = Color(0xFF64748B);
  static const Color inputFill = Color(0xFFF4F5F7);
  static const Color inputErrorFill = Color(0xFFEEF2FF);
  static const Color inputBorder = Color(0xFFE5E7EB);
  static const Color errorRed = Color(0xFFDC2626);
  static const Color errorBorder = Color(0xFFFCA5A5);
  static const Color errorBg = Color(0xFFFEF2F2);

  static const LinearGradient primaryGradient = LinearGradient(
    colors: [gradientStart, gradientEnd],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  static const LinearGradient softDisabledGradient = LinearGradient(
    colors: [Color(0xFFA7B3F5), Color(0xFF93B8FD)],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );
}

/// Exact BNX Mail bird-over-envelope logo with crisp vector fallback.
class BnxMailLogo extends StatelessWidget {
  final double size;

  const BnxMailLogo({super.key, this.size = 50});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: size,
      width: size,
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => const RadialGradient(
          colors: [Colors.white, Colors.white, Colors.transparent],
          stops: [0.0, 0.62, 1.0],
        ).createShader(bounds),
        child: Image.asset(
          'assets/final_bnx_mail.png',
          height: size,
          width: size,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.high,
          errorBuilder: (context, error, stackTrace) {
            return Image.asset(
              'assets/bnx_mail_logo.png',
              height: size,
              width: size,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
              errorBuilder: (context, error, stackTrace) => CustomPaint(
                size: Size.square(size),
                painter: _BnxBirdEnvelopePainter(),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _BnxBirdEnvelopePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 100.0;
    final paint = Paint()
      ..color = const Color(0xFF1557A0)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final strokePaint = Paint()
      ..color = const Color(0xFF1557A0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.2 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    // Envelope U-frame
    final envPath = Path()
      ..moveTo(20 * s, 58 * s)
      ..lineTo(20 * s, 82 * s)
      ..quadraticBezierTo(20 * s, 88 * s, 26 * s, 88 * s)
      ..lineTo(74 * s, 88 * s)
      ..quadraticBezierTo(80 * s, 88 * s, 80 * s, 82 * s)
      ..lineTo(80 * s, 40 * s);
    canvas.drawPath(envPath, strokePaint);

    // Envelope inner diagonal folds
    canvas.drawLine(
      Offset(22 * s, 85 * s),
      Offset(36 * s, 70 * s),
      strokePaint,
    );
    canvas.drawLine(
      Offset(78 * s, 85 * s),
      Offset(64 * s, 70 * s),
      strokePaint,
    );

    // Bird upper wing
    final topWing = Path()
      ..moveTo(16 * s, 14 * s)
      ..quadraticBezierTo(44 * s, 18 * s, 43 * s, 43 * s)
      ..quadraticBezierTo(41 * s, 51 * s, 32 * s, 54 * s)
      ..quadraticBezierTo(36 * s, 32 * s, 16 * s, 14 * s)
      ..close();
    canvas.drawPath(topWing, paint);

    // Bird body + head + sweeping wing
    final birdBody = Path()
      ..moveTo(10 * s, 54 * s)
      ..quadraticBezierTo(15 * s, 44 * s, 23 * s, 44 * s)
      ..quadraticBezierTo(27 * s, 44 * s, 28 * s, 47 * s)
      ..quadraticBezierTo(23 * s, 47 * s, 22 * s, 51 * s)
      ..quadraticBezierTo(26 * s, 58 * s, 36 * s, 55 * s)
      ..quadraticBezierTo(46 * s, 50 * s, 54 * s, 39 * s)
      ..quadraticBezierTo(68 * s, 25 * s, 91 * s, 37 * s)
      ..quadraticBezierTo(76 * s, 36 * s, 64 * s, 49 * s)
      ..quadraticBezierTo(52 * s, 61 * s, 41 * s, 63 * s)
      ..quadraticBezierTo(56 * s, 62 * s, 68 * s, 69 * s)
      ..quadraticBezierTo(54 * s, 68 * s, 46 * s, 72 * s)
      ..quadraticBezierTo(30 * s, 74 * s, 20 * s, 56 * s)
      ..quadraticBezierTo(14 * s, 53 * s, 10 * s, 54 * s)
      ..close();
    canvas.drawPath(birdBody, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Cross-OS circular vector icon badge (no platform-inconsistent emojis).
class BnxIconBadge extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color backgroundColor;
  final double size;
  final double iconSize;

  const BnxIconBadge({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.backgroundColor,
    this.size = 44,
    this.iconSize = 22,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: backgroundColor,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(icon, color: iconColor, size: iconSize),
    );
  }
}

/// Exact purple person bust silhouette icon matching the "For myself" card.
class BnxPersonalSilhouetteIcon extends StatelessWidget {
  final double size;

  const BnxPersonalSilhouetteIcon({super.key, this.size = 28});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _BnxPersonalSilhouettePainter(),
    );
  }
}

class _BnxPersonalSilhouettePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 28.0;
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF6B3FA0), Color(0xFF4C2A85)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height))
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // Head
    canvas.drawCircle(Offset(14 * s, 9.2 * s), 4.6 * s, paint);

    // Shoulders / bust
    final body = Path()
      ..moveTo(5.2 * s, 23.8 * s)
      ..quadraticBezierTo(5.2 * s, 16.2 * s, 14 * s, 16.2 * s)
      ..quadraticBezierTo(22.8 * s, 16.2 * s, 22.8 * s, 23.8 * s)
      ..quadraticBezierTo(22.8 * s, 25.0 * s, 21.4 * s, 25.0 * s)
      ..lineTo(6.6 * s, 25.0 * s)
      ..quadraticBezierTo(5.2 * s, 25.0 * s, 5.2 * s, 23.8 * s)
      ..close();
    canvas.drawPath(body, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Exact cute baby face vector icon matching the "For my child" card across all OSes.
class BnxChildFaceIcon extends StatelessWidget {
  final double size;

  const BnxChildFaceIcon({super.key, this.size = 28});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _BnxChildFacePainter(),
    );
  }
}

class _BnxChildFacePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 28.0;

    // Ears
    final earPaint = Paint()
      ..color = const Color(0xFFF59E0B)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawCircle(Offset(4.8 * s, 15.0 * s), 2.5 * s, earPaint);
    canvas.drawCircle(Offset(23.2 * s, 15.0 * s), 2.5 * s, earPaint);

    // Face circle with warm golden gradient
    final faceRect = Rect.fromCircle(
      center: Offset(14 * s, 15.0 * s),
      radius: 9.8 * s,
    );
    final facePaint = Paint()
      ..shader = const RadialGradient(
        center: Alignment(-0.25, -0.3),
        radius: 0.95,
        colors: [Color(0xFFFDE047), Color(0xFFFBBF24), Color(0xFFF59E0B)],
      ).createShader(faceRect)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawCircle(Offset(14 * s, 15.0 * s), 9.8 * s, facePaint);

    // Top hair curl
    final hairPaint = Paint()
      ..color = const Color(0xFF92400E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9 * s
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    final curl = Path()
      ..moveTo(14.2 * s, 5.4 * s)
      ..quadraticBezierTo(11.6 * s, 2.8 * s, 13.8 * s, 2.2 * s)
      ..quadraticBezierTo(16.6 * s, 1.8 * s, 15.8 * s, 4.4 * s)
      ..quadraticBezierTo(15.2 * s, 5.8 * s, 13.6 * s, 5.6 * s);
    canvas.drawPath(curl, hairPaint);

    // Rosy cheeks
    final cheekPaint = Paint()
      ..color = const Color(0xFFFB7185).withValues(alpha: 0.45)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawOval(
      Rect.fromCenter(center: Offset(8.4 * s, 16.8 * s), width: 3.4 * s, height: 2.2 * s),
      cheekPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(19.6 * s, 16.8 * s), width: 3.4 * s, height: 2.2 * s),
      cheekPaint,
    );

    // Eyes
    final eyePaint = Paint()
      ..color = const Color(0xFF451A03)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawCircle(Offset(10.5 * s, 14.2 * s), 1.25 * s, eyePaint);
    canvas.drawCircle(Offset(17.5 * s, 14.2 * s), 1.25 * s, eyePaint);

    // Cute smile
    final smilePaint = Paint()
      ..color = const Color(0xFF78350F)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * s
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    final smile = Path()
      ..moveTo(11.4 * s, 18.2 * s)
      ..quadraticBezierTo(14.0 * s, 20.4 * s, 16.6 * s, 18.2 * s);
    canvas.drawPath(smile, smilePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Exact office building vector icon matching the "For business" card across all OSes.
class BnxBusinessBuildingIcon extends StatelessWidget {
  final double size;

  const BnxBusinessBuildingIcon({super.key, this.size = 28});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _BnxBusinessBuildingPainter(),
    );
  }
}

class _BnxBusinessBuildingPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 28.0;

    // Left / main tall building body
    final mainWallPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFE2E8F0), Color(0xFFCBD5E1)],
      ).createShader(Rect.fromLTWH(4 * s, 4 * s, 14 * s, 21 * s))
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final mainRect = RRect.fromRectAndCorners(
      Rect.fromLTWH(4.5 * s, 4.5 * s, 13.0 * s, 20.5 * s),
      topLeft: Radius.circular(1.8 * s),
      topRight: Radius.circular(1.8 * s),
    );
    canvas.drawRRect(mainRect, mainWallPaint);

    // Right attached wing
    final wingPaint = Paint()
      ..color = const Color(0xFF94A3B8)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final wingRect = RRect.fromRectAndCorners(
      Rect.fromLTWH(17.5 * s, 9.5 * s, 6.2 * s, 15.5 * s),
      topRight: Radius.circular(1.6 * s),
    );
    canvas.drawRRect(wingRect, wingPaint);

    // Roof accent
    final roofPaint = Paint()
      ..color = const Color(0xFF64748B)
      ..style = PaintingStyle.fill;
    canvas.drawRect(Rect.fromLTWH(6.5 * s, 3.2 * s, 9.0 * s, 1.5 * s), roofPaint);

    // Windows on main building (blue glass grid)
    final windowPaint = Paint()
      ..color = const Color(0xFF3B82F6)
      ..style = PaintingStyle.fill;
    for (int row = 0; row < 4; row++) {
      for (int col = 0; col < 3; col++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              (6.4 + col * 3.3) * s,
              (6.8 + row * 3.4) * s,
              2.2 * s,
              2.2 * s,
            ),
            Radius.circular(0.4 * s),
          ),
          windowPaint,
        );
      }
    }

    // Windows on side wing
    final wingWindowPaint = Paint()
      ..color = const Color(0xFF60A5FA)
      ..style = PaintingStyle.fill;
    for (int row = 0; row < 3; row++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(19.0 * s, (11.5 + row * 3.4) * s, 2.8 * s, 2.1 * s),
          Radius.circular(0.4 * s),
        ),
        wingWindowPaint,
      );
    }

    // Entrance door
    final doorPaint = Paint()
      ..color = const Color(0xFF475569)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTWH(9.4 * s, 20.6 * s, 3.2 * s, 4.4 * s),
        topLeft: Radius.circular(0.8 * s),
        topRight: Radius.circular(0.8 * s),
      ),
      doorPaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Responsive, overflow-safe scaffold with soft lavender-blue web gradient,
/// centered elevated white card, optional back button, and optional bottom floating toast.
class BnxAuthScaffold extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry? cardPadding;
  final VoidCallback? onBack;
  final Widget? floatingToast;

  const BnxAuthScaffold({
    super.key,
    required this.child,
    this.maxWidth = 440,
    this.cardPadding,
    this.onBack,
    this.floatingToast,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFFF3F4FE),
              Color(0xFFF7F8FC),
              Color(0xFFEEF4FF),
            ],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final isCompact = constraints.maxWidth < 520;
                  final effectivePadding =
                      cardPadding ??
                      EdgeInsets.symmetric(
                        horizontal: isCompact ? 20 : 36,
                        vertical: isCompact ? 26 : 36,
                      );

                  return SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.symmetric(
                      horizontal: isCompact ? 14 : 24,
                      vertical: isCompact ? 18 : 32,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight:
                            (constraints.maxHeight - (isCompact ? 36 : 64))
                                .clamp(0.0, double.infinity),
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxWidth),
                          child: Container(
                            width: double.infinity,
                            padding: effectivePadding,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(
                                color: const Color(0xFFE2E8F0)
                                    .withValues(alpha: 0.7),
                                width: 1,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF0F172A)
                                      .withValues(alpha: 0.07),
                                  blurRadius: 34,
                                  offset: const Offset(0, 14),
                                  spreadRadius: -4,
                                ),
                                BoxShadow(
                                  color: const Color(0xFF4F46E5)
                                      .withValues(alpha: 0.04),
                                  blurRadius: 16,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (onBack != null)
                Positioned(
                  top: 14,
                  left: 14,
                  child: Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    elevation: 1,
                    shadowColor:
                        const Color(0xFF0F172A).withValues(alpha: 0.08),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: onBack,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.arrow_back_rounded,
                              size: 18,
                              color: BnxAuthPalette.textPrimary,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Back',
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: BnxAuthPalette.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (floatingToast != null)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 18,
                  child: Center(child: floatingToast!),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Primary gradient CTA button matching the purple-to-blue button in all screenshots.
class BnxAuthGradientButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final bool enabled;
  final bool showArrow;
  final double height;

  const BnxAuthGradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.enabled = true,
    this.showArrow = true,
    this.height = 46,
  });

  @override
  Widget build(BuildContext context) {
    final canTap = enabled && !isLoading && onPressed != null;

    return SizedBox(
      width: double.infinity,
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: canTap
              ? BnxAuthPalette.primaryGradient
              : BnxAuthPalette.softDisabledGradient,
          borderRadius: BorderRadius.circular(10),
          boxShadow: canTap
              ? [
                  BoxShadow(
                    color: BnxAuthPalette.gradientStart.withValues(alpha: 0.25),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ]
              : [],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: canTap ? onPressed : null,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: isLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Colors.white,
                          ),
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          if (showArrow) ...[
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.arrow_forward_rounded,
                              size: 16,
                              color: Colors.white,
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Inline alert banner (used for errors such as "User not found").
class BnxInlineErrorBanner extends StatelessWidget {
  final String message;
  final VoidCallback? onDismiss;

  const BnxInlineErrorBanner({
    super.key,
    required this.message,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: BnxAuthPalette.errorBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: BnxAuthPalette.errorBorder, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: BnxAuthPalette.errorRed,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: const Color(0xFFB91C1C),
                height: 1.35,
              ),
            ),
          ),
          if (onDismiss != null) ...[
            const SizedBox(width: 6),
            InkWell(
              onTap: onDismiss,
              borderRadius: BorderRadius.circular(12),
              child: const Padding(
                padding: EdgeInsets.all(2),
                child: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: Color(0xFFB91C1C),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Floating pill toast matching the error/success bottom toast in the screenshots.
class BnxFloatingToast extends StatelessWidget {
  final String message;
  final bool isError;
  final VoidCallback onDismiss;

  const BnxFloatingToast({
    super.key,
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final badgeColor =
        isError ? const Color(0xFFEF4444) : const Color(0xFF22C55E);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        elevation: 8,
        shadowColor: const Color(0xFF0F172A).withValues(alpha: 0.14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: const Color(0xFFE2E8F0).withValues(alpha: 0.9),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: badgeColor,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  isError ? Icons.close_rounded : Icons.check_rounded,
                  size: 14,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  message,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: BnxAuthPalette.textPrimary,
                    height: 1.35,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              InkWell(
                onTap: onDismiss,
                borderRadius: BorderRadius.circular(12),
                child: const Padding(
                  padding: EdgeInsets.all(2),
                  child: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: Color(0xFF94A3B8),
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

typedef BnxPasswordRule = ({String label, bool met});

/// Shared password rules used by both Create Account and Forgot Password flows.
class BnxPasswordRules {
  static List<BnxPasswordRule> evaluate(String value) => [
    (label: 'Minimum 8 characters', met: value.characters.length >= 8),
    (
      label: 'At least one uppercase letter',
      met: RegExp(r'[A-Z]').hasMatch(value),
    ),
    (
      label: 'At least one lowercase letter',
      met: RegExp(r'[a-z]').hasMatch(value),
    ),
    (label: 'At least one number', met: RegExp(r'[0-9]').hasMatch(value)),
    (
      label: 'At least one special character',
      met: RegExp(r'[\p{P}\p{S}]', unicode: true).hasMatch(value),
    ),
    (label: 'No spaces', met: !RegExp(r'\s').hasMatch(value)),
  ];

  static bool allMet(String value) =>
      evaluate(value).every((rule) => rule.met);

  static String? firstUnmetMessage(String value) {
    for (final rule in evaluate(value)) {
      if (!rule.met) return rule.label;
    }
    return null;
  }

  static ({int level, String label, Color color}) strength(String value) {
    if (value.isEmpty) {
      return (level: 0, label: 'Not entered', color: const Color(0xFF64748B));
    }
    final rules = evaluate(value);
    final met = rules.where((rule) => rule.met).length;
    if (met == rules.length) {
      if (value.characters.length >= 12) {
        return (level: 4, label: 'Very Strong', color: const Color(0xFF047857));
      }
      return (level: 3, label: 'Strong', color: const Color(0xFF047857));
    }
    if (met >= 4) {
      return (level: 2, label: 'Medium', color: const Color(0xFFB45309));
    }
    return (level: 1, label: 'Weak', color: const Color(0xFFDC2626));
  }
}

/// Live password strength meter and 6-rule checkmark list.
class BnxPasswordStrengthChecklist extends StatelessWidget {
  final String password;

  const BnxPasswordStrengthChecklist({
    super.key,
    required this.password,
  });

  @override
  Widget build(BuildContext context) {
    final hasPassword = password.isNotEmpty;
    final rules = BnxPasswordRules.evaluate(password);
    final info = BnxPasswordRules.strength(password);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Password strength',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF475569),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              info.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: info.color,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ExcludeSemantics(
          child: Row(
            children: [
              for (var index = 0; index < 4; index++) ...[
                if (index != 0) const SizedBox(width: 6),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: index < info.level
                          ? info.color
                          : const Color(0xFFE2E8F0),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const SizedBox(height: 5),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final useTwoColumns = constraints.maxWidth >= 310;
            if (!useTwoColumns) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final rule in rules)
                    BnxPasswordFeedbackRow(
                      text: rule.label,
                      met: hasPassword ? rule.met : null,
                    ),
                ],
              );
            }
            return Column(
              children: [
                for (var i = 0; i < rules.length; i += 2)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: BnxPasswordFeedbackRow(
                          text: rules[i].label,
                          met: hasPassword ? rules[i].met : null,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: i + 1 < rules.length
                            ? BnxPasswordFeedbackRow(
                                text: rules[i + 1].label,
                                met: hasPassword ? rules[i + 1].met : null,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Single validation feedback line with checkmark/cross/neutral indicator.
class BnxPasswordFeedbackRow extends StatelessWidget {
  final String text;
  final bool? met;

  const BnxPasswordFeedbackRow({
    super.key,
    required this.text,
    required this.met,
  });

  @override
  Widget build(BuildContext context) {
    final color = switch (met) {
      true => const Color(0xFF047857),
      false => const Color(0xFFDC2626),
      null => const Color(0xFF64748B),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              met == null
                  ? Icons.circle_outlined
                  : (met! ? Icons.check_rounded : Icons.close_rounded),
              size: 14,
              color: color,
              semanticLabel: met == null ? null : (met! ? 'Met' : 'Unmet'),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
