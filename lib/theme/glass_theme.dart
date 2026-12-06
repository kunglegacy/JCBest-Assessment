import 'package:flutter/material.dart';
import '../models/assessment_models.dart';

class GlassPalette {
  const GlassPalette._();

  static const Color bgDeep = Color(0xFF050814);
  static const Color bgMid = Color(0xFF0D152B);
  static const Color bgIndigo = Color(0xFF181344);

  static const Color cyan = Color(0xFF38BDF8);
  static const Color violet = Color(0xFF8B5CF6);
  static const Color emerald = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color rose = Color(0xFFF43F5E);
  static const Color indigo = Color(0xFF6366F1);

  static const Color rimSpecularBright = Color(0x75FFFFFF);
  static const Color rimSpecularSoft = Color(0x18FFFFFF);
  static const Color liquidLensSheen = Color(0x20FFFFFF);

  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFFCBD5E1);
  static const Color textMuted = Color(0xFF94A3B8);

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
      error: GlassPalette.rose,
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
