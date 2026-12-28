import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'date_guardrail.dart';
import 'scoring_engine.dart';

/// Detailed record of a missed assessment for Admin inspection & Notification drill-downs.
class MissedAssessmentDetail {
  const MissedAssessmentDetail({
    required this.officerId,
    required this.officerName,
    required this.positionLabel,
    required this.teacherCode,
    required this.teacherName,
    required this.department,
    required this.scheduleType,
    required this.weekNumber,
    required this.dayOfWeek,
    required this.scheduledDate,
    required this.isUnlockedMercy,
  });

  final String officerId;
  final String officerName;
  final String positionLabel;
  final String teacherCode;
  final String teacherName;
  final String department;

  /// `'weekday'`, `'night'`, or `'saturday'`.
  final String scheduleType;
  final int weekNumber;
  final String dayOfWeek;
  final DateTime scheduledDate;
  final bool isUnlockedMercy;

  String get teacherDisplay =>
      teacherName.trim().isNotEmpty ? teacherName.trim() : 'Code $teacherCode';

  String get scheduleLabel => switch (scheduleType) {
        'night' => 'Night Class',
        'saturday' => 'Saturday School',
        _ => 'Weekday ($dayOfWeek)',
      };
}

/// Device OS notification payload with deterministic key/id and deep link route.
class DeviceNotificationEvent {
  const DeviceNotificationEvent({
    required this.key,
    required this.id,
    required this.title,
    required this.body,
    required this.route,
    this.triggerAt,
  });

  final String key;
  final int id;
  final String title;
  final String body;
  final String route;
  final DateTime? triggerAt;
}

/// Evaluates Admin and Directorate Officer device notifications and exact
/// `Africa/Lagos` schedule cutoffs:
/// - Weekdays (8:00 AM - 4:00 PM): Officer reminder at 1:00 PM; Officer & Admin missed report at 4:30 PM
/// - Night Class (7:00 PM - 9:00 PM): Officer & Admin missed report at 9:30 PM
/// - Saturday School (9:00 AM - 3:00 PM): Officer & Admin missed report at 3:30 PM
/// - Sundays: Admin weekly Top Highest & Lowest Teacher average digest
/// - Live events: Pending Review, Mercy Unlock (48h), and Split/Moved Code assigned
class NotificationScheduleEngine {
  const NotificationScheduleEngine._();

  static const int weekdayReminderMinutes = 13 * 60; // 1:00 PM
  static const int weekdayMissedMinutes = 16 * 60 + 30; // 4:30 PM
  static const int saturdayMissedMinutes = 15 * 60 + 30; // 3:30 PM
  static const int nightMissedMinutes = 21 * 60 + 30; // 9:30 PM
  static const int sundayDigestMinutes = 9 * 60; // Sunday 9:00 AM

  /// Normalizes [now] to `Africa/Lagos` (UTC+1) unless already passed as a non-UTC local clock.
  static DateTime nowLagos([DateTime? now]) {
    if (now != null && !now.isUtc) {
      return now;
    }
    return (now ?? DateTime.now()).toUtc().add(const Duration(hours: 1));
  }

  static int stableIdForKey(String key) {
    var hash = 0x811c9dc5;
    for (final codeUnit in key.codeUnits) {
      hash ^= codeUnit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }

  static String scheduleTypeForSlot(AllocationSlot slot) {
    if (slot.category == AssessmentCategory.nightSchool ||
        slot.dayOfWeek.trim().toLowerCase() == 'night') {
      return 'night';
    }
    if (slot.category == AssessmentCategory.saturdaySchool ||
        slot.dayOfWeek.trim().toLowerCase() == 'saturday') {
      return 'saturday';
    }
    return 'weekday';
  }

  static bool isSlotSubmittedForCode({
    required AllocationSlot slot,
    required String code,
    required List<AssessmentSubmission> submissions,
    required Map<String, String> staffIdByCode,
  }) {
    final cUpper = code.trim().toUpperCase();
    final offId = (slot.officerId ?? '').trim();
    final offName = slot.officerName.trim().toUpperCase();
    final slotDate = DateGuardrail.dateOnly(slot.scheduledDate);
    final slotType = scheduleTypeForSlot(slot);
    final mappedStaffId = staffIdByCode[cUpper] ?? '';

    for (final s in submissions) {
      if (s.isDraft) continue;
      final subOffMatch = (offId.isNotEmpty && s.officerId == offId) ||
          (offName.isNotEmpty && s.officerName.trim().toUpperCase() == offName);
      if (!subOffMatch) continue;

      final subCode = s.teacherCode.trim().toUpperCase();
      final subSnapCode = s.teacherCodeSnapshot.trim().toUpperCase();
      final codeMatch = subCode == cUpper ||
          subSnapCode == cUpper ||
          (mappedStaffId.isNotEmpty &&
              (s.staffId == mappedStaffId || s.teacherId == mappedStaffId));
      if (!codeMatch) continue;

      final subDate = DateGuardrail.dateOnly(s.date);
      if (subDate == slotDate) return true;
      if (s.weekNumber == slot.weekNumber) {
        final subType = s.category == AssessmentCategory.nightSchool
            ? 'night'
            : (s.category == AssessmentCategory.saturdaySchool
                ? 'saturday'
                : 'weekday');
        if (subType == slotType &&
            (slotType == 'saturday' ||
                slotType == 'night' ||
                s.dayOfWeek.trim().toLowerCase() ==
                    slot.dayOfWeek.trim().toLowerCase())) {
          return true;
        }
      }
    }
    return false;
  }

  /// Returns all missed (or past-cutoff today) allocated items across all officers.
  static List<MissedAssessmentDetail> computeMissedDetails({
    required List<AllocationSlot> allocations,
    required List<AssessmentSubmission> submissions,
    required List<StaffMember> staffRegistry,
    List<AssessmentMercyUnlock> mercyUnlocks = const [],
    DateTime? now,
    bool includeTodayBeforeCutoff = false,
  }) {
    final localNow = nowLagos(now);
    final today = DateGuardrail.dateOnly(localNow);
    final nowMins = localNow.hour * 60 + localNow.minute;

    final staffByCode = <String, StaffMember>{};
    final staffIdByCode = <String, String>{};
    for (final s in staffRegistry) {
      final d = s.staffCode.trim().toUpperCase();
      final n = s.nightCode.trim().toUpperCase();
      if (d.isNotEmpty) {
        staffByCode[d] = s;
        staffIdByCode[d] = s.id;
      }
      if (n.isNotEmpty) {
        staffByCode[n] = s;
        staffIdByCode[n] = s.id;
      }
    }

    final details = <MissedAssessmentDetail>[];
    final seen = <String>{};

    for (final slot in allocations) {
      final slotDate = DateGuardrail.dateOnly(slot.scheduledDate);
      if (slotDate.isAfter(today)) continue;

      final type = scheduleTypeForSlot(slot);
      final isToday = slotDate == today;
      if (isToday && !includeTodayBeforeCutoff) {
        final cutoffMins = switch (type) {
          'night' => nightMissedMinutes,
          'saturday' => saturdayMissedMinutes,
          _ => weekdayMissedMinutes,
        };
        if (nowMins < cutoffMins) continue;
      }

      final officerKey = (slot.officerId != null && slot.officerId!.isNotEmpty)
          ? slot.officerId!
          : slot.officerName.trim().toUpperCase();

      for (final rawCode in slot.staffCodes) {
        final code = rawCode.trim().toUpperCase();
        if (code.isEmpty) continue;
        final dedup =
            '$officerKey|${DateGuardrail.formatYmd(slotDate)}|$type|$code';
        if (!seen.add(dedup)) continue;

        final submitted = isSlotSubmittedForCode(
          slot: slot,
          code: code,
          submissions: submissions,
          staffIdByCode: staffIdByCode,
        );
        if (submitted) continue;

        final staff = staffByCode[code];
        final isUnlocked = type == 'weekday' &&
            mercyUnlocks.any(
              (u) =>
                  u.isActive(now: localNow) &&
                  u.matchesTarget(
                    officerId: slot.officerId ?? '',
                    teacherCode: code,
                    assessmentDate: slotDate,
                    scheduleType: type,
                  ),
            );

        details.add(
          MissedAssessmentDetail(
            officerId: slot.officerId ?? '',
            officerName: slot.officerName,
            positionLabel: slot.positionLabel,
            teacherCode: code,
            teacherName: staff?.name ?? '',
            department: staff?.effectiveDepartment() ?? slot.department,
            scheduleType: type,
            weekNumber: slot.weekNumber,
            dayOfWeek: slot.dayOfWeek,
            scheduledDate: slotDate,
            isUnlockedMercy: isUnlocked,
          ),
        );
      }
    }

    details.sort((a, b) {
      final d = b.scheduledDate.compareTo(a.scheduledDate);
      if (d != 0) return d;
      final o = a.officerName.compareTo(b.officerName);
      if (o != 0) return o;
      return compareStaffCodesNaturally(a.teacherCode, b.teacherCode);
    });
    return details;
  }

  /// Evaluates immediate device notifications due RIGHT NOW for [user],
  /// plus any missed/digest windows in `[catchUpSince .. now]` (capped at 7 days)
  /// that elapsed while the user was offline and just came back online.
  static List<DeviceNotificationEvent> evaluateDueNotifications({
    required UserProfile user,
    required AppraisalConfig config,
    required List<AllocationSlot> allocations,
    required List<AssessmentSubmission> submissions,
    required List<AssessmentSubmission> pendingReviews,
    required List<StaffMember> staffRegistry,
    required List<AssessmentMercyUnlock> mercyUnlocks,
    DateTime? now,
    DateTime? catchUpSince,
  }) {
    final localNow = nowLagos(now);
    final today = DateGuardrail.dateOnly(localNow);
    final todayYmd = DateGuardrail.formatYmd(today);
    final nowMins = localNow.hour * 60 + localNow.minute;
    final events = <DeviceNotificationEvent>[];

    // Build catch-up dates window when user was offline and came back online
    final catchUpDates = <DateTime>[];
    if (catchUpSince != null) {
      final sinceLocal = DateGuardrail.dateOnly(nowLagos(catchUpSince));
      final earliest = today.subtract(const Duration(days: 7));
      var cursor = sinceLocal.isBefore(earliest) ? earliest : sinceLocal;
      while (cursor.isBefore(today)) {
        catchUpDates.add(cursor);
        cursor = cursor.add(const Duration(days: 1));
      }
    }

    if (user.isAdmin) {
      // 1. Pending Manual Teacher Reviews
      final unresolved = pendingReviews
          .where((r) => !r.isSavedForLaterReview)
          .toList();
      if (unresolved.isNotEmpty) {
        final latest = unresolved.first;
        final key = 'admin_review_${latest.id}_${unresolved.length}';
        events.add(
          DeviceNotificationEvent(
            key: key,
            id: stableIdForKey(key),
            title: 'Manual Teacher Review Needed (${unresolved.length})',
            body: unresolved.length == 1
                ? '${latest.enteredTeacherName} (Wk ${latest.weekNumber} ${latest.dayOfWeek}) assessed by ${latest.officerName} awaits verification.'
                : '${unresolved.length} manual teacher assessments await verification (latest: ${latest.enteredTeacherName} by ${latest.officerName}).',
            route: 'jc://admin/review',
          ),
        );
      }

      // 2. Missed Assessments at exact cutoffs: Weekday 4:30pm, Sat 3:30pm, Night 9:30pm
      //    (evaluates today + any catch-up days elapsed while offline!)
      final allMissedNow = computeMissedDetails(
        allocations: allocations,
        submissions: submissions,
        staffRegistry: staffRegistry,
        mercyUnlocks: mercyUnlocks,
        now: localNow,
      );

      void emitAdminMissedForDate(
        DateTime targetDate,
        String type,
        String label,
        String timeLabel,
      ) {
        final targetYmd = DateGuardrail.formatYmd(targetDate);
        final list = allMissedNow
            .where((m) => m.scheduledDate == targetDate && m.scheduleType == type)
            .toList();
        if (list.isEmpty) return;

        final byOfficer = <String, List<MissedAssessmentDetail>>{};
        for (final item in list) {
          byOfficer
              .putIfAbsent(item.officerName.trim().toUpperCase(), () => [])
              .add(item);
        }
        final officerSummary = byOfficer.entries
            .map((e) => '${e.key} (${e.value.length})')
            .join(', ');
        final key = 'admin_missed_${type}_$targetYmd';
        events.add(
          DeviceNotificationEvent(
            key: key,
            id: stableIdForKey(key),
            title: '$label Missed ($timeLabel)',
            body:
                '${byOfficer.length} Directorate officer(s) missed ${list.length} $label assessment(s) on ${DateGuardrail.formatReadableDate(targetDate)}: $officerSummary. Tap for details.',
            route: 'jc://admin/missed?type=$type&date=$targetYmd',
          ),
        );
      }

      for (final d in catchUpDates) {
        emitAdminMissedForDate(d, 'weekday', 'Weekday', '4:30 PM');
        emitAdminMissedForDate(d, 'saturday', 'Saturday', '3:30 PM');
        emitAdminMissedForDate(d, 'night', 'Night Class', '9:30 PM');
      }
      if (nowMins >= weekdayMissedMinutes) {
        emitAdminMissedForDate(today, 'weekday', 'Weekday', '4:30 PM');
      }
      if (nowMins >= saturdayMissedMinutes) {
        emitAdminMissedForDate(today, 'saturday', 'Saturday', '3:30 PM');
      }
      if (nowMins >= nightMissedMinutes) {
        emitAdminMissedForDate(today, 'night', 'Night Class', '9:30 PM');
      }

      // 3. Weekly Top Highest & Lowest Scoring Teachers Digest on Sundays (or catch-up Sunday)
      for (final d in catchUpDates) {
        if (d.weekday == DateTime.sunday) {
          final digest = buildSundayWeeklyDigest(
            config: config,
            submissions: submissions,
            staffRegistry: staffRegistry,
            now: d,
          );
          if (digest != null) events.add(digest);
        }
      }
      if (localNow.weekday == DateTime.sunday) {
        final digest = buildSundayWeeklyDigest(
          config: config,
          submissions: submissions,
          staffRegistry: staffRegistry,
          now: localNow,
        );
        if (digest != null) {
          events.add(digest);
        }
      }
    } else {
      // NORMAL DIRECTORATE OFFICER NOTIFICATIONS
      final staffByCode = <String, StaffMember>{};
      final staffIdByCode = <String, String>{};
      for (final s in staffRegistry) {
        final d = s.staffCode.trim().toUpperCase();
        final n = s.nightCode.trim().toUpperCase();
        if (d.isNotEmpty) {
          staffByCode[d] = s;
          staffIdByCode[d] = s.id;
        }
        if (n.isNotEmpty) {
          staffByCode[n] = s;
          staffIdByCode[n] = s.id;
        }
      }

      final myNameUpper = user.fullName.trim().toUpperCase();

      List<({String code, String name, AllocationSlot slot})> unassessedOnDate(
        DateTime targetDate,
        String type,
      ) {
        final out = <({String code, String name, AllocationSlot slot})>[];
        final seenCodes = <String>{};
        for (final slot in allocations) {
          if (DateGuardrail.dateOnly(slot.scheduledDate) != targetDate) continue;
          final isMine = (user.id.isNotEmpty && slot.officerId == user.id) ||
              slot.officerName.trim().toUpperCase() == myNameUpper;
          if (!isMine || scheduleTypeForSlot(slot) != type) continue;
          for (final raw in slot.staffCodes) {
            final c = raw.trim().toUpperCase();
            if (c.isEmpty || !seenCodes.add(c)) continue;
            if (!isSlotSubmittedForCode(
              slot: slot,
              code: c,
              submissions: submissions,
              staffIdByCode: staffIdByCode,
            )) {
              final stName = staffByCode[c]?.name.trim() ?? '';
              out.add((
                code: c,
                name: stName.isNotEmpty ? '$stName ($c)' : 'Code $c',
                slot: slot,
              ));
            }
          }
        }
        return out;
      }

      // Catch-up past days missed while offline (within last 7 days since last online)
      for (final d in catchUpDates) {
        final dYmd = DateGuardrail.formatYmd(d);
        final wk = unassessedOnDate(d, 'weekday');
        if (wk.isNotEmpty) {
          final names = wk.map((e) => e.name).take(4).join(', ');
          final extra = wk.length > 4 ? ' +${wk.length - 4} more' : '';
          final key = 'off_missed_weekday_${user.id}_$dYmd';
          events.add(
            DeviceNotificationEvent(
              key: key,
              id: stableIdForKey(key),
              title: 'Missed Weekday Assessment (4:30 PM)',
              body:
                  'You missed ${DateGuardrail.formatReadableDate(d)}\'s weekday assessment for $names$extra.',
              route:
                  'jc://officer/assess?date=$dYmd&category=weekday&code=${wk.first.code}',
            ),
          );
        }
        final nt = unassessedOnDate(d, 'night');
        if (nt.isNotEmpty) {
          final names = nt.map((e) => e.name).take(4).join(', ');
          final extra = nt.length > 4 ? ' +${nt.length - 4} more' : '';
          final key = 'off_missed_night_${user.id}_$dYmd';
          events.add(
            DeviceNotificationEvent(
              key: key,
              id: stableIdForKey(key),
              title: 'Missed Night Class Assessment',
              body:
                  'You missed ${DateGuardrail.formatReadableDate(d)}\'s Night Class assessment for $names$extra.',
              route:
                  'jc://officer/assess?date=$dYmd&category=night&code=${nt.first.code}',
            ),
          );
        }
        final sat = unassessedOnDate(d, 'saturday');
        if (sat.isNotEmpty) {
          final names = sat.map((e) => e.name).take(4).join(', ');
          final extra = sat.length > 4 ? ' +${sat.length - 4} more' : '';
          final key = 'off_missed_saturday_${user.id}_$dYmd';
          events.add(
            DeviceNotificationEvent(
              key: key,
              id: stableIdForKey(key),
              title: 'Missed Saturday Assessment',
              body:
                  'You missed ${DateGuardrail.formatReadableDate(d)}\'s Saturday assessment for $names$extra.',
              route:
                  'jc://officer/assess?date=$dYmd&category=saturday&code=${sat.first.code}',
            ),
          );
        }
      }

      // Weekday 1:00 PM reminder (before 4:30 PM cutoff)
      final unassessedWeekday = unassessedOnDate(today, 'weekday');
      if (unassessedWeekday.isNotEmpty &&
          nowMins >= weekdayReminderMinutes &&
          nowMins < weekdayMissedMinutes) {
        final names = unassessedWeekday.map((e) => e.name).take(4).join(', ');
        final extra = unassessedWeekday.length > 4
            ? ' +${unassessedWeekday.length - 4} more'
            : '';
        final key = 'off_warn_weekday_${user.id}_$todayYmd';
        events.add(
          DeviceNotificationEvent(
            key: key,
            id: stableIdForKey(key),
            title: '1:00 PM Reminder: Unassessed Teachers',
            body:
                'You haven\'t assessed $names$extra yet today (closes 4:00 PM).',
            route:
                'jc://officer/assess?date=$todayYmd&category=weekday&code=${unassessedWeekday.first.code}',
          ),
        );
      }

      // Weekday 4:30 PM missed
      if (unassessedWeekday.isNotEmpty && nowMins >= weekdayMissedMinutes) {
        final names = unassessedWeekday.map((e) => e.name).take(4).join(', ');
        final extra = unassessedWeekday.length > 4
            ? ' +${unassessedWeekday.length - 4} more'
            : '';
        final key = 'off_missed_weekday_${user.id}_$todayYmd';
        events.add(
          DeviceNotificationEvent(
            key: key,
            id: stableIdForKey(key),
            title: 'Missed Weekday Assessment (4:30 PM)',
            body: 'You missed today\'s weekday assessment for $names$extra.',
            route:
                'jc://officer/assess?date=$todayYmd&category=weekday&code=${unassessedWeekday.first.code}',
          ),
        );
      }

      // Night 9:30 PM missed (only 9:30 PM notification for Night)
      final unassessedNight = unassessedOnDate(today, 'night');
      if (unassessedNight.isNotEmpty && nowMins >= nightMissedMinutes) {
        final names = unassessedNight.map((e) => e.name).take(4).join(', ');
        final extra = unassessedNight.length > 4
            ? ' +${unassessedNight.length - 4} more'
            : '';
        final key = 'off_missed_night_${user.id}_$todayYmd';
        events.add(
          DeviceNotificationEvent(
            key: key,
            id: stableIdForKey(key),
            title: 'Missed Night Class Assessment',
            body: 'You missed tonight\'s Night Class assessment for $names$extra.',
            route:
                'jc://officer/assess?date=$todayYmd&category=night&code=${unassessedNight.first.code}',
          ),
        );
      }

      // Saturday 3:30 PM missed (only 3:30 PM notification for Saturday)
      final unassessedSaturday = unassessedOnDate(today, 'saturday');
      if (unassessedSaturday.isNotEmpty && nowMins >= saturdayMissedMinutes) {
        final names = unassessedSaturday.map((e) => e.name).take(4).join(', ');
        final extra = unassessedSaturday.length > 4
            ? ' +${unassessedSaturday.length - 4} more'
            : '';
        final key = 'off_missed_saturday_${user.id}_$todayYmd';
        events.add(
          DeviceNotificationEvent(
            key: key,
            id: stableIdForKey(key),
            title: 'Missed Saturday Assessment',
            body: 'You missed today\'s Saturday assessment for $names$extra.',
            route:
                'jc://officer/assess?date=$todayYmd&category=saturday&code=${unassessedSaturday.first.code}',
          ),
        );
      }

      // Mercy Unlock active notifications for this officer
      for (final u in mercyUnlocks) {
        if (!u.isActive(now: localNow)) continue;
        final forMe = user.id.isNotEmpty && u.officerId == user.id;
        if (!forMe) continue;
        final code = u.teacherCode.trim().toUpperCase();
        final stName = staffByCode[code]?.name.trim() ?? '';
        final display = stName.isNotEmpty ? '$stName ($code)' : 'Code $code';
        final schedLabel = u.scheduleType == 'night'
            ? 'Night Class'
            : (u.scheduleType == 'saturday' ? 'Saturday School' : 'Weekday');
        final dateYmd = DateGuardrail.formatYmd(u.assessmentDate);
        final key = 'off_unlock_${u.id}_${u.unlockedAt.millisecondsSinceEpoch}';
        events.add(
          DeviceNotificationEvent(
            key: key,
            id: stableIdForKey(key),
            title: 'Assessment Unlocked — Complete Before 48 Hours',
            body:
                '$display ($schedLabel • ${DateGuardrail.formatReadableDate(u.assessmentDate)}) has been unlocked. Go and complete it before 48 hours.',
            route:
                'jc://officer/assess?date=$dateYmd&category=${u.scheduleType}&code=$code',
          ),
        );
      }
    }

    return events;
  }

  /// Builds future OS-level scheduled alarm payloads (for Android AlarmManager
  /// and Web session timers) so notifications still fire at exact times even when
  /// the app is in the background or closed.
  static List<DeviceNotificationEvent> buildUpcomingScheduledAlarms({
    required UserProfile user,
    required AppraisalConfig config,
    required List<AllocationSlot> allocations,
    required List<AssessmentSubmission> submissions,
    required List<StaffMember> staffRegistry,
    DateTime? now,
  }) {
    final localNow = nowLagos(now);
    final today = DateGuardrail.dateOnly(localNow);
    final nowMins = localNow.hour * 60 + localNow.minute;
    final todayYmd = DateGuardrail.formatYmd(today);
    final alarms = <DeviceNotificationEvent>[];

    final staffIdByCode = <String, String>{};
    final staffNameByCode = <String, String>{};
    for (final s in staffRegistry) {
      final d = s.staffCode.trim().toUpperCase();
      final n = s.nightCode.trim().toUpperCase();
      if (d.isNotEmpty) {
        staffIdByCode[d] = s.id;
        staffNameByCode[d] = s.name.trim();
      }
      if (n.isNotEmpty) {
        staffIdByCode[n] = s.id;
        staffNameByCode[n] = s.name.trim();
      }
    }

    DateTime atTodayMinutes(int totalMinutes) => DateTime(
          today.year,
          today.month,
          today.day,
          totalMinutes ~/ 60,
          totalMinutes % 60,
        );

    final todaySlots = allocations
        .where((s) => DateGuardrail.dateOnly(s.scheduledDate) == today)
        .toList();

    if (user.isAdmin) {
      bool hasOpenTypeToday(String type) {
        for (final s in todaySlots) {
          if (scheduleTypeForSlot(s) != type) continue;
          for (final c in s.staffCodes) {
            if (!isSlotSubmittedForCode(
              slot: s,
              code: c,
              submissions: submissions,
              staffIdByCode: staffIdByCode,
            )) {
              return true;
            }
          }
        }
        return false;
      }

      if (hasOpenTypeToday('weekday') && nowMins < weekdayMissedMinutes) {
        alarms.add(
          DeviceNotificationEvent(
            key: 'alarm_admin_weekday_$todayYmd',
            id: stableIdForKey('alarm_admin_weekday_$todayYmd'),
            title: 'Weekday Missed Assessment Check (4:30 PM)',
            body: 'Check Directorate officers who missed today\'s weekday assessments.',
            route: 'jc://admin/missed?type=weekday&date=$todayYmd',
            triggerAt: atTodayMinutes(weekdayMissedMinutes),
          ),
        );
      }
      if (hasOpenTypeToday('saturday') && nowMins < saturdayMissedMinutes) {
        alarms.add(
          DeviceNotificationEvent(
            key: 'alarm_admin_saturday_$todayYmd',
            id: stableIdForKey('alarm_admin_saturday_$todayYmd'),
            title: 'Saturday Missed Assessment Check (3:30 PM)',
            body: 'Check Directorate officers who missed today\'s Saturday assessments.',
            route: 'jc://admin/missed?type=saturday&date=$todayYmd',
            triggerAt: atTodayMinutes(saturdayMissedMinutes),
          ),
        );
      }
      if (hasOpenTypeToday('night') && nowMins < nightMissedMinutes) {
        alarms.add(
          DeviceNotificationEvent(
            key: 'alarm_admin_night_$todayYmd',
            id: stableIdForKey('alarm_admin_night_$todayYmd'),
            title: 'Night Class Missed Check (9:30 PM)',
            body: 'Check Directorate officers who missed tonight\'s Night Class assessments.',
            route: 'jc://admin/missed?type=night&date=$todayYmd',
            triggerAt: atTodayMinutes(nightMissedMinutes),
          ),
        );
      }

      // Upcoming Sunday 9:00 AM digest alarm
      final daysUntilSunday = (DateTime.sunday - today.weekday + 7) % 7;
      final nextSunday = (daysUntilSunday == 0 && nowMins >= sundayDigestMinutes)
          ? today.add(const Duration(days: 7))
          : today.add(Duration(days: daysUntilSunday));
      final nextSunYmd = DateGuardrail.formatYmd(nextSunday);
      alarms.add(
        DeviceNotificationEvent(
          key: 'alarm_admin_sunday_$nextSunYmd',
          id: stableIdForKey('alarm_admin_sunday_$nextSunYmd'),
          title: 'Weekly Top & Lowest Teacher Appraisal Ready',
          body: 'Tap to inspect this week\'s highest and lowest scoring teachers.',
          route: 'jc://admin/appraisal',
          triggerAt: DateTime(
            nextSunday.year,
            nextSunday.month,
            nextSunday.day,
            9,
            0,
          ),
        ),
      );
    } else {
      final myNameUpper = user.fullName.trim().toUpperCase();
      final myToday = todaySlots.where((s) {
        return (user.id.isNotEmpty && s.officerId == user.id) ||
            s.officerName.trim().toUpperCase() == myNameUpper;
      }).toList();

      List<String> pendingNames(String type) {
        final out = <String>[];
        final seen = <String>{};
        for (final s in myToday) {
          if (scheduleTypeForSlot(s) != type) continue;
          for (final raw in s.staffCodes) {
            final c = raw.trim().toUpperCase();
            if (c.isEmpty || !seen.add(c)) continue;
            if (!isSlotSubmittedForCode(
              slot: s,
              code: c,
              submissions: submissions,
              staffIdByCode: staffIdByCode,
            )) {
              final n = staffNameByCode[c] ?? '';
              out.add(n.isNotEmpty ? '$n ($c)' : 'Code $c');
            }
          }
        }
        return out;
      }

      final wkPending = pendingNames('weekday');
      if (wkPending.isNotEmpty) {
        final listStr = wkPending.take(4).join(', ');
        if (nowMins < weekdayReminderMinutes) {
          alarms.add(
            DeviceNotificationEvent(
              key: 'alarm_off_warn_${user.id}_$todayYmd',
              id: stableIdForKey('alarm_off_warn_${user.id}_$todayYmd'),
              title: '1:00 PM Assessment Reminder',
              body: 'Teachers not assessed yet today: $listStr (closes 4:00 PM).',
              route: 'jc://officer/assess?date=$todayYmd&category=weekday',
              triggerAt: atTodayMinutes(weekdayReminderMinutes),
            ),
          );
        }
        if (nowMins < weekdayMissedMinutes) {
          alarms.add(
            DeviceNotificationEvent(
              key: 'alarm_off_missed_wk_${user.id}_$todayYmd',
              id: stableIdForKey('alarm_off_missed_wk_${user.id}_$todayYmd'),
              title: 'Missed Weekday Assessment (4:30 PM)',
              body: 'Missed assessment alert for: $listStr.',
              route: 'jc://officer/assess?date=$todayYmd&category=weekday',
              triggerAt: atTodayMinutes(weekdayMissedMinutes),
            ),
          );
        }
      }

      final satPending = pendingNames('saturday');
      if (satPending.isNotEmpty && nowMins < saturdayMissedMinutes) {
        alarms.add(
          DeviceNotificationEvent(
            key: 'alarm_off_missed_sat_${user.id}_$todayYmd',
            id: stableIdForKey('alarm_off_missed_sat_${user.id}_$todayYmd'),
            title: 'Missed Saturday Assessment',
            body: 'You missed Saturday assessment for: ${satPending.take(4).join(', ')}.',
            route: 'jc://officer/assess?date=$todayYmd&category=saturday',
            triggerAt: atTodayMinutes(saturdayMissedMinutes),
          ),
        );
      }

      final nightPending = pendingNames('night');
      if (nightPending.isNotEmpty && nowMins < nightMissedMinutes) {
        alarms.add(
          DeviceNotificationEvent(
            key: 'alarm_off_missed_night_${user.id}_$todayYmd',
            id: stableIdForKey('alarm_off_missed_night_${user.id}_$todayYmd'),
            title: 'Missed Night Class Assessment',
            body: 'You missed Night assessment for: ${nightPending.take(4).join(', ')}.',
            route: 'jc://officer/assess?date=$todayYmd&category=night',
            triggerAt: atTodayMinutes(nightMissedMinutes),
          ),
        );
      }
    }

    return alarms;
  }

  /// Combines all Week [weekNumber] assessments (Weekday, Night, Saturday) to find
  /// the top highest-scoring teacher and lowest-scoring teacher on Sundays.
  static DeviceNotificationEvent? buildSundayWeeklyDigest({
    required AppraisalConfig config,
    required List<AssessmentSubmission> submissions,
    required List<StaffMember> staffRegistry,
    DateTime? now,
  }) {
    final localNow = nowLagos(now);
    final today = DateGuardrail.dateOnly(localNow);
    // Anchor to Saturday (yesterday) so Sunday summarizes the just-completed week.
    final yesterday = today.subtract(const Duration(days: 1));
    final targetWeek = config.weekForDate(yesterday).clamp(1, config.totalWeeks);

    final weekSubs = submissions.where((s) {
      if (s.isDraft || s.isAbsent) return false;
      if (config.termTitle.isNotEmpty &&
          s.termTitle.isNotEmpty &&
          s.termTitle != config.termTitle) {
        return false;
      }
      return s.weekNumber == targetWeek;
    }).toList();

    if (weekSubs.isEmpty) return null;

    final totalsByTeacher = <String, ({String name, String code, double sum, int count})>{};
    for (final s in weekSubs) {
      final key = s.canonicalTeacherKey.isNotEmpty
          ? s.canonicalTeacherKey
          : (s.staffId != null && s.staffId!.isNotEmpty
              ? s.staffId!
              : s.teacherId);
      if (key.isEmpty) continue;
      final score = ScoringEngine.projectSingleSubmission(
        submission: s,
        config: config,
      ).fold<double>(0.0, (a, b) => a + b);

      final existing = totalsByTeacher[key];
      final displayName = s.matchedTeacherName.trim().isNotEmpty
          ? s.matchedTeacherName.trim()
          : (s.effectiveTeacherNameSnapshot.isNotEmpty
              ? s.effectiveTeacherNameSnapshot
              : key);
      totalsByTeacher[key] = (
        name: displayName,
        code: s.effectiveTeacherCodeSnapshot,
        sum: (existing?.sum ?? 0.0) + score,
        count: (existing?.count ?? 0) + 1,
      );
    }

    if (totalsByTeacher.isEmpty) return null;

    final ranked = totalsByTeacher.values
        .map((e) => (
              name: e.name,
              code: e.code,
              avg: e.sum / e.count,
              count: e.count,
            ))
        .toList()
      ..sort((a, b) {
        final cmp = b.avg.compareTo(a.avg);
        if (cmp != 0) return cmp;
        return a.name.compareTo(b.name);
      });

    final top = ranked.first;
    final low = ranked.last;
    final topLabel = top.code.isNotEmpty ? '${top.name} (${top.code})' : top.name;
    final lowLabel = low.code.isNotEmpty ? '${low.name} (${low.code})' : low.name;
    final key = 'admin_sunday_digest_wk_${targetWeek}_${DateGuardrail.formatYmd(today)}';

    final body = ranked.length == 1
        ? 'Highest & Only Assessed: $topLabel — Avg ${top.avg.toStringAsFixed(2)}. Tap to inspect Appraisal.'
        : 'Top Highest: $topLabel (${top.avg.toStringAsFixed(2)}) • Lowest: $lowLabel (${low.avg.toStringAsFixed(2)}). Tap for full rankings.';

    return DeviceNotificationEvent(
      key: key,
      id: stableIdForKey(key),
      title: 'Week $targetWeek Weekly Appraisal Digest',
      body: body,
      route: 'jc://admin/appraisal?week=$targetWeek',
    );
  }

  /// Creates the notification for an officer when Admin splits or moves a code into their list.
  static DeviceNotificationEvent buildCodeAssignedNotification({
    required String officerId,
    required AllocationSlot slot,
    required String code,
    required String teacherName,
  }) {
    final cUpper = code.trim().toUpperCase();
    final dateYmd = DateGuardrail.formatYmd(slot.scheduledDate);
    final type = scheduleTypeForSlot(slot);
    final teacherSuffix =
        teacherName.trim().isNotEmpty ? ' ($teacherName)' : '';
    final key = 'off_code_added_${officerId}_${slot.id}_$cUpper';
    return DeviceNotificationEvent(
      key: key,
      id: stableIdForKey(key),
      title: 'New Assessment Code Assigned',
      body:
          'Code $cUpper$teacherSuffix was added to your ${slot.dayOfWeek} (Week ${slot.weekNumber}) list of assessments.',
      route: 'jc://officer/assess?date=$dateYmd&category=$type&code=$cUpper',
    );
  }
}
