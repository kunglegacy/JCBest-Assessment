import '../models/assessment_models.dart';

/// Enforces assessment date guardrails and strict 0.0 - 4.0 sub-parameter validation.
class DateGuardrail {
  const DateGuardrail._();

  /// Normalizes a [DateTime] to midnight local calendar date (year, month, day).
  static DateTime dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  /// Returns true if [scheduledDate] is strictly in the future (tomorrow or later)
  /// relative to [now] (defaults to `DateTime.now()`).
  static bool isFutureDate(DateTime scheduledDate, {DateTime? now}) {
    final today = dateOnly(now ?? DateTime.now());
    final target = dateOnly(scheduledDate);
    return target.isAfter(today);
  }

  /// Returns true if an assessment for [scheduledDate] is permitted (today or past).
  static bool canAssessDate(DateTime scheduledDate, {DateTime? now}) {
    return !isFutureDate(scheduledDate, now: now);
  }

  /// Computes the calendar date for a given [weekNumber] (1..9+) and [dayOfWeek]
  /// anchored to [termStartDate] (expected Monday of Week 1, normalized to Monday).
  static DateTime scheduledDateFor({
    required DateTime termStartDate,
    required int weekNumber,
    required String dayOfWeek,
  }) {
    // Normalize termStartDate to Monday of its week so weekday offsets are exact.
    final startMidnight = dateOnly(termStartDate);
    final mondayOffset = startMidnight.weekday - DateTime.monday;
    final week1Monday = startMidnight.subtract(Duration(days: mondayOffset));
    final weekOffsetDays = (weekNumber - 1) * 7;

    final dayOffset = switch (dayOfWeek.trim().toLowerCase()) {
      'monday' || 'mon' => 0,
      'tuesday' || 'tue' || 'tues' => 1,
      'wednesday' || 'wed' => 2,
      'thursday' || 'thu' || 'thurs' => 3,
      'friday' || 'fri' => 4,
      'saturday' || 'sat' => 5,
      'sunday' || 'sun' => 6,
      'night' => 3, // Default Thursday Night when specific night isn't supplied
      _ => 0,
    };

    return week1Monday.add(Duration(days: weekOffsetDays + dayOffset));
  }

  /// Clamps a numeric sub-parameter score strictly to `[0.0, 4.0]` rounded to 1 decimal.
  static double sanitizeSubScore(double raw) {
    if (raw.isNaN || raw.isInfinite) return 0.0;
    final clamped = raw.clamp(0.0, 4.0);
    return double.parse(clamped.toStringAsFixed(1));
  }

  /// Validates text input for a sub-parameter score. Returns null if valid,
  /// or an error message if invalid or > 4.0.
  static String? validateSubScoreInput(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 'Enter a mark (0.0 – 4.0)';
    final parsed = double.tryParse(trimmed);
    if (parsed == null || parsed.isNaN || parsed.isInfinite) {
      return 'Invalid number';
    }
    if (parsed < 0.0) {
      return 'Minimum mark is 0.0';
    }
    if (parsed > 4.0) {
      return 'Maximum mark is 4.0';
    }
    return null;
  }

  /// Validates all sub-scores in a submission map. Returns null if valid.
  static String? validateSubmissionScores({
    required bool isAbsent,
    required Map<int, List<double>> subScores,
  }) {
    if (isAbsent) return null;
    for (var i = 0; i < kAssessmentRubric.length; i++) {
      final list = subScores[i];
      if (list == null || list.length != kAssessmentRubric[i].subParameters.length) {
        return 'Missing sub-scores for ${kAssessmentRubric[i].title}';
      }
      for (final val in list) {
        if (val.isNaN || val < 0.0 || val > 4.0) {
          return 'Sub-parameter mark ${val.toStringAsFixed(1)} must be between 0.0 and 4.0';
        }
      }
    }
    return null;
  }
}
