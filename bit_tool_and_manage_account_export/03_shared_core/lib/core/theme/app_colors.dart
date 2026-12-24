import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class AppColors {
  // ─── Brand Green Palette (Preserved) ───
  /// Header Background (Deep Green): rgb(19, 80, 41)
  static const Color headerBackground = Color(0xFF135029);
  static const Color deepGreen = Color(0xFF135029);

  /// Primary Text / Primary Green: rgb(22, 101, 52)
  static const Color primaryGreen = Color(0xFF166534);
  static const Color primaryText = Color(0xFF166534);
  static const Color darkGreen = Color(0xFF166534);
  static const Color accentGreen = Color(0xFF166534);
  static const Color success = Color(0xFF166534);

  /// Background (Light Green): rgb(240, 253, 244)
  static const Color backgroundLightGreen = Color(0xFFF0FDF4);
  static const Color lightGreenBackground = Color(0xFFF0FDF4);
  static const Color sidebarBackground = Color(0xFFF0FDF4);

  /// Soft Semantic Row Tints
  static const Color softRevenueTint = Color(0xFFF0FDF4);
  static const Color softExpenseTint = Color(0xFFFEF2F2);
  static const Color softInfoTint = Color(0xFFEFF6FF);

  /// Page Canvas Background (#F8FAFC - Cool off-white for crisp white card contrast)
  static const Color scaffoldBackground = Color(0xFFF8FAFC);
  static const Color background = Color(0xFFF8FAFC);

  /// Surface / Pure White (#FFFFFF)
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceWhite = Color(0xFFFFFFFF);
  static const Color cardBackground = Color(0xFFFFFFFF);
  static const Color footerArea = Color(0xFFFFFFFF);
  static const Color secondaryArea = Color(0xFFFFFFFF);
  static const Color white = Color(0xFFFFFFFF);

  /// Primary Text (Slate 900 #0F172A for sharp readability)
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSlateDark = Color(0xFF0F172A);
  static const Color darkText = Color(0xFF0F172A);

  /// Secondary / Label Text (Slate 500 #64748B)
  static const Color textSecondary = Color(0xFF64748B);
  static const Color secondaryText = Color(0xFF64748B);
  static const Color textSlateSecondary = Color(0xFF64748B);

  /// Subtle Card & Divider Borders (#E2E8F0 - Slate 200, 1px crisp border)
  static const Color border = Color(0xFFE2E8F0);
  static const Color borderSlate = Color(0xFFE2E8F0);
  static const Color defaultBorder = Color(0xFFE2E8F0);
  static const Color divider = Color(0xFFE2E8F0);
  static const Color tableBorder = Color(0xFFE2E8F0);

  /// Greenish Borders
  static const Color borderGreenLight = Color(0xFFDCF2E4);
  static const Color borderGreen = Color(0xFFD8F3E5);

  /// Brand & Semantic Accents (Preserved)
  static const Color accentLightGreen = Color(0xFFDCF2E4);
  static const Color accentLightBlue = Color(0xFFEFF6FF);
  static const Color accentDarkNavy = Color(0xFF0B1329);
  static const Color actionBlue = Color(0xFF2563EB);
  static const Color blue = Color(0xFF2563EB);
  static const Color contrastText = Color(0xFFFFFFFF);

  static const Color purpleAccent = Color(0xFF7B61FF);
  static const Color red = Color(0xFFE74C3C);
  static const Color semanticRed = Color(0xFFDC2626);
  static const Color yellow = Color(0xFFF2C94C);
  static const Color hoverBackground = Color(0xFFDCF2E4);

  // macOS-specific palette tokens
  static const Color macosDarkGreen = Color(0xFF166534);
  static const Color macosLightGreen = Color(0xFFDCF2E4);

  /// True on desktop OSes (macOS, Windows, Linux) and Web / ChromeOS.
  static bool get isDesktopOS =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// Context-aware desktop platform check (macOS, Windows, Linux, Web/ChromeOS).
  /// Respects `ThemeData.platform` overrides in widget tests.
  static bool isDesktopPlatform(BuildContext context) {
    if (kIsWeb) return true;
    final platform = Theme.of(context).platform;
    return platform == TargetPlatform.macOS ||
        platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux;
  }

  static bool get isMacOS => isDesktopOS;

  /// Returns stylish dark green #166534 on macOS
  static Color get stylishDarkGreen => isMacOS ? macosDarkGreen : primaryGreen;

  /// Returns light green highlight #DCF2E4 on macOS
  static Color get lightGreenHighlight => isMacOS ? macosLightGreen : accentLightGreen;

  /// Colors for statistics hero cards across sections.
  static List<Color> get heroGradientColors =>
      const [Color(0xFF166534), Color(0xFF166534)];

  /// Shadow color for statistics hero cards across sections
  static Color get heroShadowColor =>
      const Color(0xFF166534).withValues(alpha: 0.25);
}
