import '../models/phase2_models.dart';
import 'date_guardrail.dart';

/// Builds professional, WhatsApp-ready messages for Split and Move allocation
/// updates, automatically adapting instructions based on whether the update is
/// sent **before** the assessment day / before **7:00 AM** on that day vs.
/// **at/after 7:00 AM** on the assessment day (or later).
class AllocationWhatsAppService {
  const AllocationWhatsAppService._();

  /// Returns `true` when [now] is strictly before the calendar day of
  /// [scheduledDate], OR on the same calendar day strictly before **7:00 AM**.
  ///
  /// - Early notice (`true`): do NOT tell officers to upload that day's
  ///   assessment yet; tell them to upload any previously completed
  ///   assessments and download the updated sheet / check the app.
  /// - Day-of / active notice (`false`): tell them to upload that day's
  ///   assessment if already started/done, otherwise download the updated
  ///   sheet containing the new code(s) and check the app.
  static bool isEarlyNotice({
    required DateTime scheduledDate,
    DateTime? now,
  }) {
    final clock = (now ?? DateTime.now()).toLocal();
    final localTarget = scheduledDate.toLocal();
    final today = DateTime(clock.year, clock.month, clock.day);
    final targetDay =
        DateTime(localTarget.year, localTarget.month, localTarget.day);

    if (today.isBefore(targetDay)) return true;
    if (today.isAtSameMomentAs(targetDay) && clock.hour < 7) return true;
    return false;
  }

  static String _formatCodeWithTeacher(
    String code,
    Map<String, String> teacherNameByCode,
  ) {
    final norm = code.trim().toUpperCase();
    final name = (teacherNameByCode[norm] ?? '').trim();
    if (name.isNotEmpty && name.toUpperCase() != norm) {
      return '$norm ($name)';
    }
    return norm;
  }

  /// Generates a broadcast-ready WhatsApp message after **splitting** an
  /// officer's day allocation across one or more receiving officers.
  static String buildSplitMessage({
    required AllocationSlot sourceSlot,
    required Map<String, List<String>> assignmentsByOfficer,
    required Map<String, String> teacherNameByCode,
    DateTime? now,
  }) {
    final early = isEarlyNotice(
      scheduledDate: sourceSlot.scheduledDate,
      now: now,
    );
    final dayDate = DateGuardrail.formatDayAndDate(
      sourceSlot.scheduledDate,
      dayLabel: sourceSlot.dayOfWeek,
    );

    final buf = StringBuffer()
      ..writeln('*JC-BEST SCHOOLS — ALLOCATION UPDATE (SPLIT)*')
      ..writeln()
      ..writeln('Week ${sourceSlot.weekNumber} • $dayDate');

    if (sourceSlot.positionLabel.trim().isNotEmpty) {
      buf.writeln('Position: ${sourceSlot.positionLabel.trim()}');
    }
    if (sourceSlot.officerName.trim().isNotEmpty) {
      buf.writeln('Reassigned from: ${sourceSlot.officerName.trim()}');
    }

    buf
      ..writeln()
      ..writeln('*Newly Assigned Codes:*');

    final sortedEntries = assignmentsByOfficer.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    for (final entry in sortedEntries) {
      final officerName = entry.key.trim();
      final formattedCodes = entry.value
          .map((c) => _formatCodeWithTeacher(c, teacherNameByCode))
          .join(', ');
      buf
        ..writeln('• *$officerName*')
        ..writeln('  Added: $formattedCodes');
    }

    buf.writeln();
    if (early) {
      buf.writeln(
        '*Action Required:* Please upload all assessments you have already completed, check the app for this update, and download the updated assessment sheet before the session begins.',
      );
    } else {
      buf.writeln(
        '*Action Required:* If you have already done your assessment for this day, please upload it first. If you have not, please check the app and download the new updated assessment sheet that includes your newly added code(s).',
      );
    }

    buf
      ..writeln()
      ..write('Thank you.');
    return buf.toString();
  }

  /// Generates a clean, professional WhatsApp message after **moving** (or
  /// adding) a single teacher code to a specific officer's day allocation.
  static String buildMoveMessage({
    required String recipientOfficerName,
    required String code,
    required String teacherName,
    required int weekNumber,
    required String dayOfWeek,
    required DateTime scheduledDate,
    String positionLabel = '',
    String? previousOfficerName,
    DateTime? now,
  }) {
    final early = isEarlyNotice(
      scheduledDate: scheduledDate,
      now: now,
    );
    final dayDate = DateGuardrail.formatDayAndDate(
      scheduledDate,
      dayLabel: dayOfWeek,
    );
    final normCode = code.trim().toUpperCase();
    final cleanTeacher = teacherName.trim();
    final codeDisplay =
        cleanTeacher.isNotEmpty && cleanTeacher.toUpperCase() != normCode
            ? '*$normCode* ($cleanTeacher)'
            : '*$normCode*';

    final buf = StringBuffer()
      ..writeln('*JC-BEST SCHOOLS — ADDITIONAL ASSESSMENT CODE*')
      ..writeln()
      ..writeln('Dear *${recipientOfficerName.trim()}*,')
      ..writeln()
      ..writeln('Please note that you have an additional code to assess:')
      ..writeln('• *Code:* $codeDisplay')
      ..writeln('• *Schedule:* $dayDate (Week $weekNumber)');

    if (positionLabel.trim().isNotEmpty) {
      buf.writeln('• *Position:* ${positionLabel.trim()}');
    }

    buf.writeln();
    if (early) {
      buf.writeln(
        'Please upload any assessments you have already completed, check the app for this update, and download your updated assessment sheet before the session begins.',
      );
    } else {
      buf.writeln(
        'Please check the app for this update. If you have already completed your assessment for this day, please upload it now; otherwise, download the new updated assessment sheet that includes this code.',
      );
    }

    buf
      ..writeln()
      ..write('Thank you.');
    return buf.toString();
  }
}
