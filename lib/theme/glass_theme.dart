import 'package:flutter/material.dart';
import '../models/assessment_models.dart';

class GlassPalette {
  const GlassPalette._();

  // Dark cosmic glass palette
  static const Color bgDeep = Color(0xFF050814);
  static const Color bgMid = Color(0xFF0D152B);
  static const Color bgIndigo = Color(0xFF181344);

  // Image 5 Inspired Ultra-Detailed Sculpted Porcelain-Alabaster Light Mode
  static const Color lightBgTop = Color(0xFFE4EAF3);
  static const Color lightBgMid = Color(0xFFDFE6F0);
  static const Color lightBgBottom = Color(0xFFD5DFEC);
  static const Color lightSurface = Color(0xFFEEF2F8);
  static const Color lightCardTop = Color(0xFFFAFBFD);
  static const Color lightCardBottom = Color(0xFFE7EDF6);
  static const Color lightInsetBg = Color(0xFFDCE3EE);
  static const Color lightShadowLight = Color(0xFFFFFFFF);
  static const Color lightShadowDark = Color(0xFFB2C0D5);
  static const Color lightShadowAmbient = Color(0xFF8FA0B9);
  static const Color lightTextPrimary = Color(0xFF0F172A);
  static const Color lightTextSecondary = Color(0xFF334155);
  static const Color lightTextMuted = Color(0xFF52647D);
  static const Color lightBorder = Color(0xFFC9D5E6);

  static const Color cyan = Color(0xFF38BDF8);
  static const Color violet = Color(0xFF8B5CF6);
  static const Color emerald = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color rose = Color(0xFFF43F5E);
  static const Color indigo = Color(0xFF6366F1);

  static const Color lightCyan = Color(0xFF0284C7);
  static const Color lightViolet = Color(0xFF6D28D9);
  static const Color lightEmerald = Color(0xFF059669);
  static const Color lightAmber = Color(0xFFD97706);
  static const Color lightRose = Color(0xFFE11D48);
  static const Color lightIndigo = Color(0xFF4F46E5);

  /// Multi-layer sculptural neumorphic shadow stack for raised Light Mode surfaces.
  static List<BoxShadow> lightRaisedShadows({
    bool hovered = false,
    bool pressed = false,
    Color? accentGlow,
    double scale = 1.0,
  }) {
    final s = scale;
    if (pressed) {
      return [
        BoxShadow(
          color: lightShadowLight.withValues(alpha: 0.78),
          blurRadius: 5 * s,
          offset: Offset(-2 * s, -2 * s),
        ),
        BoxShadow(
          color: lightShadowDark.withValues(alpha: 0.55),
          blurRadius: 7 * s,
          offset: Offset(2.5 * s, 3 * s),
        ),
        if (accentGlow != null)
          BoxShadow(
            color: accentGlow.withValues(alpha: 0.16),
            blurRadius: 12 * s,
            spreadRadius: -2,
          ),
      ];
    }
    return [
      // Crisp top-left directional specular sunlight catchlight
      BoxShadow(
        color: lightShadowLight.withValues(alpha: hovered ? 1.0 : 0.96),
        blurRadius: (hovered ? 16 : 12) * s,
        offset: Offset((hovered ? -6 : -4.5) * s, (hovered ? -6 : -4.5) * s),
      ),
      // Soft mid-range cool-slate sculptural cast shadow
      BoxShadow(
        color: lightShadowDark.withValues(alpha: hovered ? 0.74 : 0.62),
        blurRadius: (hovered ? 24 : 18) * s,
        offset: Offset((hovered ? 8 : 6) * s, (hovered ? 12 : 8.5) * s),
      ),
      // Tight ambient contact shadow directly beneath the bevel
      BoxShadow(
        color: lightShadowAmbient.withValues(alpha: hovered ? 0.28 : 0.22),
        blurRadius: (hovered ? 7 : 5) * s,
        offset: Offset(2 * s, (hovered ? 4 : 2.5) * s),
      ),
      // Subtle translucent jewel luminescence beneath tinted cards
      if (accentGlow != null)
        BoxShadow(
          color: accentGlow.withValues(alpha: hovered ? 0.22 : 0.10),
          blurRadius: (hovered ? 24 : 16) * s,
          spreadRadius: -4,
          offset: Offset(0, (hovered ? 8 : 5) * s),
        ),
    ];
  }

  static const Color rimSpecularBright = Color(0x75FFFFFF);
  static const Color rimSpecularSoft = Color(0x18FFFFFF);
  static const Color liquidLensSheen = Color(0x20FFFFFF);

  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFFCBD5E1);
  static const Color textMuted = Color(0xFF94A3B8);

  static bool isLight(BuildContext context) =>
      Theme.of(context).brightness == Brightness.light;

  static Color inkPrimary(BuildContext context) =>
      isLight(context) ? lightTextPrimary : textPrimary;

  static Color inkSecondary(BuildContext context) =>
      isLight(context) ? lightTextSecondary : textSecondary;

  static Color inkMuted(BuildContext context) =>
      isLight(context) ? lightTextMuted : textMuted;

  static Color surfaceDialog(BuildContext context) =>
      isLight(context) ? lightSurface : bgMid;

  static Color subtleTileBg(BuildContext context) => isLight(context)
      ? const Color(0xFFE3E8F1)
      : Colors.white.withValues(alpha: 0.06);

  static Color subtleTileBorder(BuildContext context) => isLight(context)
      ? const Color(0xFFCAD3E2)
      : Colors.white.withValues(alpha: 0.16);

  static Color dividerColor(BuildContext context) => isLight(context)
      ? const Color(0xFFCBD5E1)
      : Colors.white.withValues(alpha: 0.14);

  /// Maps bright dark-mode accents to crisp WCAG-readable tones in Light Mode.
  static Color accentInk(BuildContext context, Color accent) {
    if (!isLight(context)) return accent;
    if (accent.toARGB32() == cyan.toARGB32()) return lightCyan;
    if (accent.toARGB32() == violet.toARGB32()) return lightViolet;
    if (accent.toARGB32() == emerald.toARGB32()) return lightEmerald;
    if (accent.toARGB32() == amber.toARGB32()) return lightAmber;
    if (accent.toARGB32() == rose.toARGB32()) return lightRose;
    if (accent.toARGB32() == indigo.toARGB32()) return lightIndigo;
    return Color.lerp(accent, lightTextPrimary, 0.28) ?? accent;
  }

  static Color accentForCategory(AssessmentCategory category) {
    switch (category) {
      case AssessmentCategory.nurseryPrimary:
        return cyan;
      case AssessmentCategory.secondary:
        return violet;
      case AssessmentCategory.nightSchool:
        return indigo;
      case AssessmentCategory.saturdaySchool:
        return emerald;
    }
  }

  static IconData iconForCategory(AssessmentCategory category) {
    switch (category) {
      case AssessmentCategory.nurseryPrimary:
        return Icons.child_care_rounded;
      case AssessmentCategory.secondary:
        return Icons.school_rounded;
      case AssessmentCategory.nightSchool:
        return Icons.nightlight_round;
      case AssessmentCategory.saturdaySchool:
        return Icons.wb_sunny_rounded;
    }
  }

  static Color colorForBand(RatingBand band) {
    switch (band) {
      case RatingBand.poor:
        return rose;
      case RatingBand.fair:
        return const Color(0xFFFB923C);
      case RatingBand.average:
        return amber;
      case RatingBand.veryGood:
        return cyan;
      case RatingBand.excellent:
        return emerald;
    }
  }
}

ThemeData buildGlassTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: GlassPalette.bgDeep,
    colorScheme: const ColorScheme.dark(
      primary: GlassPalette.cyan,
      secondary: GlassPalette.violet,
      surface: GlassPalette.bgMid,
      onSurface: GlassPalette.textPrimary,
      error: GlassPalette.rose,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: GlassPalette.bgMid,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: GlassPalette.textPrimary,
      displayColor: GlassPalette.textPrimary,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: GlassPalette.cyan,
      inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
      thumbColor: Colors.white,
      overlayColor: GlassPalette.cyan.withValues(alpha: 0.2),
      trackHeight: 4.5,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
    ),
  );
}

/// Image 5 Inspired Soft Matte Alabaster Neumorphic Light Mode theme.
ThemeData buildLightGlassTheme() {
  final base = ThemeData.light(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: GlassPalette.lightBgTop,
    canvasColor: GlassPalette.lightSurface,
    dividerColor: GlassPalette.lightBorder,
    colorScheme: const ColorScheme.light(
      primary: GlassPalette.lightCyan,
      onPrimary: Colors.white,
      secondary: GlassPalette.lightViolet,
      onSecondary: Colors.white,
      surface: GlassPalette.lightSurface,
      onSurface: GlassPalette.lightTextPrimary,
      error: GlassPalette.lightRose,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: GlassPalette.lightSurface,
      titleTextStyle: TextStyle(
        color: GlassPalette.lightTextPrimary,
        fontSize: 18,
        fontWeight: FontWeight.w800,
      ),
      contentTextStyle: TextStyle(
        color: GlassPalette.lightTextSecondary,
        fontSize: 13.5,
      ),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: GlassPalette.lightSurface,
      textStyle: TextStyle(color: GlassPalette.lightTextPrimary),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: GlassPalette.lightTextPrimary,
      contentTextStyle: TextStyle(color: Colors.white),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      labelStyle: TextStyle(color: GlassPalette.lightTextMuted),
      hintStyle: TextStyle(color: GlassPalette.lightTextMuted),
      enabledBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: GlassPalette.lightBorder),
      ),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: GlassPalette.lightCyan, width: 1.6),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: GlassPalette.lightCyan,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        elevation: 4,
        shadowColor: GlassPalette.lightShadowDark.withValues(alpha: 0.85),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: GlassPalette.lightTextPrimary,
        backgroundColor: GlassPalette.lightCardTop.withValues(alpha: 0.72),
        side: const BorderSide(color: GlassPalette.lightBorder, width: 1.2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    ),
    textTheme: base.textTheme.apply(
      bodyColor: GlassPalette.lightTextPrimary,
      displayColor: GlassPalette.lightTextPrimary,
    ),
    iconTheme: const IconThemeData(color: GlassPalette.lightTextPrimary),
    sliderTheme: SliderThemeData(
      activeTrackColor: GlassPalette.lightCyan,
      inactiveTrackColor: const Color(0xFF94A3B8).withValues(alpha: 0.35),
      thumbColor: GlassPalette.lightCyan,
      overlayColor: GlassPalette.lightCyan.withValues(alpha: 0.16),
      trackHeight: 4.5,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
    ),
  );
}
