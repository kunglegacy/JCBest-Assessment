import '../models/assessment_models.dart';

/// Enforces assessment date guardrails and strict 0.0 - 4.0 sub-parameter validation.
class DateGuardrail {
  const DateGuardrail._();

  /// Normalizes a [DateTime] to midnight calendar date (year, month, day).
  static DateTime dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  /// Returns the current calendar date normalized to school local timezone (`Africa/Lagos`, UTC+1).
  /// When a non-UTC test calendar [now] is provided directly, preserves its exact calendar date.
  static DateTime todayLagos({DateTime? now}) {
    if (now != null && !now.isUtc) {
      return dateOnly(now);
    }
    final utc = (now ?? DateTime.now()).toUtc();
    final lagos = utc.add(const Duration(hours: 1));
    return DateTime(lagos.year, lagos.month, lagos.day);
  }

  /// Returns true if [scheduledDate] is strictly in the future (tomorrow or later)
  /// relative to [now] normalized to `Africa/Lagos` (`YYYY-MM-DD`).
  static bool isFutureDate(DateTime scheduledDate, {DateTime? now}) {
    final today = todayLagos(now: now);
    final target = dateOnly(scheduledDate);
    return target.isAfter(today);
  }

  /// Returns true if [scheduledDate] is strictly in the past (yesterday or earlier)
  /// relative to [now] normalized to `Africa/Lagos` (`YYYY-MM-DD`).
  static bool isPastDate(DateTime scheduledDate, {DateTime? now}) {
    final today = todayLagos(now: now);
    final target = dateOnly(scheduledDate);
    return target.isBefore(today);
  }

  /// Returns true once the hard **6:00 AM next-day** lock deadline for
  /// [assessmentDate] has passed (in `Africa/Lagos`, UTC+1).
  /// Before 6:00 AM the next day, unfinished assessments may still be resumed.
  static bool isPastSixAmNextDayCutoff(DateTime assessmentDate, {DateTime? now}) {
    final d = dateOnly(assessmentDate);
    final deadline = DateTime(d.year, d.month, d.day + 1, 6, 0, 0);
    final rawNow = now ?? DateTime.now();
    final lagosNow = rawNow.isUtc ? rawNow.add(const Duration(hours: 1)) : rawNow;
    final localWall = DateTime(
      lagosNow.year,
      lagosNow.month,
      lagosNow.day,
      lagosNow.hour,
      lagosNow.minute,
      lagosNow.second,
    );
    return !localWall.isBefore(deadline);
  }

  /// Returns true if an assessment for [scheduledDate] is permitted (today or past).
  static bool canAssessDate(DateTime scheduledDate, {DateTime? now}) {
    return !isFutureDate(scheduledDate, now: now);
  }

  static String formatYmd(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  static String formatReadableDate(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[(dt.month - 1).clamp(0, 11)]} ${dt.year}';
  }

  static String formatDayAndDate(DateTime dt, {String? dayLabel}) {
    const days = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final dName = (dayLabel != null && dayLabel.trim().isNotEmpty)
        ? dayLabel.trim()
        : days[(dt.weekday - 1).clamp(0, 6)];
    return '$dName, ${formatReadableDate(dt)}';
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
