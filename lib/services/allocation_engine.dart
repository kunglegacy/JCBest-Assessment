import 'dart:math';
import 'package:uuid/uuid.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'allocation_engine/allocation_models.dart';
import 'allocation_engine/allocation_scheduler.dart';
import 'date_guardrail.dart';

export 'allocation_engine/allocation_models.dart';
export 'allocation_engine/allocation_scheduler.dart';

/// Public facade bridging domain [CircularAllocationScheduler] with app state
/// models ([UserProfile], [TeacherProfile], [StaffMember], [AllocationSlot]).
class AllocationEngine {
  const AllocationEngine._();

  static const int totalWeeks = 11;

  static const List<String> weekdayNames = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
  ];

  static const Uuid _uuid = Uuid();

  /// Generates a full synchronized term plan returning schedules, per-officer
  /// SDU effort ledgers, 100% teacher coverage audit, and diagnostic warnings.
  ///
  /// Strictly database-only (zero fallback/dummy codes), strictly excludes
  /// officers with `isLeadership == true`, and excludes non-teaching operational
  /// codes unless `staff.isAssessableTeacher == true`.
  static AllocationResult generateTermPlan({
    required List<UserProfile> profiles,
    required List<TeacherProfile> teachers,
    required AppraisalConfig appConfig,
    List<StaffMember> staffRegistry = const [],
    AllocationEngineConfig? engineConfig,
    List<AllocationSlot> frozenOrPinnedSlots = const [],
    int? freezeBeforeWeek,
  }) {
    final effectiveConfig =
        engineConfig ?? AllocationEngineConfig.fromAppraisalConfig(appConfig);

    final officers = profiles
        .where((p) => p.isEligibleForAllocation)
        .map((p) => Officer.fromUserProfile(p))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    final staffByCode = <String, StaffMember>{
      for (final s in staffRegistry)
        if (s.staffCode.trim().isNotEmpty) s.staffCode.trim().toUpperCase(): s,
    };
    final staffById = <String, StaffMember>{
      for (final s in staffRegistry) s.id: s,
    };

    final weekdayCodes = <TeacherCode>[];
    final saturdayCodes = <TeacherCode>[];
    final nightCodes = <TeacherCode>[];
    final seenWeekday = <String>{};
    final seenSaturday = <String>{};
    final seenNight = <String>{};

    for (final t in teachers) {
      final normCode = t.code.trim().toUpperCase();
      final staff = staffById[t.id] ?? staffByCode[normCode];
      final hasExplicitNight =
          (staff?.nightCode.trim().isNotEmpty ?? false) ||
              t.category == AssessmentCategory.nightSchool;

      if (normCode.isEmpty && !hasExplicitNight) continue;

      final tc = TeacherCode.fromTeacherProfile(t, staff: staff);

      // Night codes (strictly DB-sourced)
      if (tc.nightCode.isNotEmpty && seenNight.add(tc.nightCode)) {
        nightCodes.add(tc);
      }

      // Skip non-teaching operational staff from Weekday & Saturday unless explicitly assessable
      if (TeacherCode.isNonTeachingOperational(t, staff: staff)) {
        continue;
      }

      if (t.category == AssessmentCategory.nurseryPrimary ||
          t.category == AssessmentCategory.secondary) {
        if (tc.code.isNotEmpty && seenWeekday.add(tc.code)) {
          weekdayCodes.add(tc);
        }
        // A regular weekday teacher marked for Saturday class is ALSO added to Saturday pool.
        if ((staff?.isSaturdayTeacher ?? false) &&
            tc.code.isNotEmpty &&
            seenSaturday.add(tc.code)) {
          saturdayCodes.add(tc);
        }
      } else if (t.category == AssessmentCategory.saturdaySchool) {
        if (tc.code.isNotEmpty && seenSaturday.add(tc.code)) {
          saturdayCodes.add(tc);
        }
      }
    }

    // Also pick up any active staff in `staffRegistry` carrying an explicit
    // nightCode that wasn't already represented in `teachers`
    for (final s in staffRegistry) {
      if (!s.active) continue;
      final nCode = s.nightCode.trim().toUpperCase();
      if (nCode.isEmpty || !seenNight.add(nCode)) continue;
      nightCodes.add(
        TeacherCode(
          code: nCode,
          teacherName: s.name.trim().toUpperCase(),
          section: TeacherSection.seniorSec,
          departmentId: s.effectiveDepartment(),
          locationCategory: LocationCategory.classroomSec,
          nightCode: nCode,
          nightDayOfWeek: s.nightClassDay.trim(),
          genderWing: TeacherCode.inferWing(
            nCode,
            department: s.effectiveDepartment(),
          ),
          programCategory: AssessmentCategory.nightSchool,
          schoolLevel: s.schoolLevelEnum,
        ),
      );
    }

    // Also include any active assessable staff in `staffRegistry` flagged
    // `isSaturdayTeacher == true` that wasn't already added via `teachers`
    for (final s in staffRegistry) {
      if (!s.active || !s.isSaturdayTeacher) continue;
      final c = s.staffCode.trim().toUpperCase();
      if (c.isEmpty || !seenSaturday.add(c)) continue;
      final sec = s.schoolLevelEnum == TeacherSchoolLevel.nurseryKg
          ? TeacherSection.nursery
          : (s.schoolLevelEnum == TeacherSchoolLevel.juniorPrimary ||
                  s.schoolLevelEnum == TeacherSchoolLevel.seniorPrimary)
              ? TeacherSection.primary
              : (s.schoolLevelEnum == TeacherSchoolLevel.juniorSecondary
                  ? TeacherSection.juniorSec
                  : TeacherSection.seniorSec);
      saturdayCodes.add(
        TeacherCode(
          code: c,
          teacherName: s.name.trim().toUpperCase(),
          section: sec,
          departmentId: s.effectiveDepartment(),
          locationCategory: sec == TeacherSection.primary
              ? LocationCategory.classroomPri
              : LocationCategory.classroomSec,
          isSaturdayTeacher: true,
          programCategory: AssessmentCategory.saturdaySchool,
          schoolLevel: s.schoolLevelEnum,
        ),
      );
    }

    // Strict Saturday filtering whenever `staffRegistry` is provided (live DB mode)
    // or explicit Saturday teachers exist. Keeps legacy tests without `staffRegistry` working.
    final strictSaturday = staffRegistry.isNotEmpty || saturdayCodes.isNotEmpty;

    return CircularAllocationScheduler.generateSchedule(
      officers: officers,
      weekdayTeachers: weekdayCodes,
      saturdayTeachers: saturdayCodes,
      nightTeachers: nightCodes,
      appConfig: appConfig,
      engineConfig: effectiveConfig,
      frozenOrPinnedSlots: frozenOrPinnedSlots,
      freezeBeforeWeek: freezeBeforeWeek,
      strictSaturdaySelection: strictSaturday,
    );
  }

  /// Convenience wrapper returning all flat [AllocationSlot] entries across
  /// Weekday, Saturday, and Night schedules.
  static List<AllocationSlot> generateAllocationPlan({
    required List<UserProfile> officers,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
    List<StaffMember> staffRegistry = const [],
    AllocationEngineConfig? engineConfig,
  }) {
    return generateTermPlan(
      profiles: officers,
      teachers: teachers,
      appConfig: config,
      staffRegistry: staffRegistry,
      engineConfig: engineConfig,
    ).allSlots;
  }

  /// Keeps all slots before [fromWeek] AND all `isManuallyPinned == true` slots
  /// locked, and re-optimizes remaining weeks across current active officers.
  static AllocationResult rebalanceFutureWeeks({
    required int fromWeek,
    required List<AllocationSlot> currentSlots,
    required List<UserProfile> profiles,
    required List<TeacherProfile> teachers,
    required AppraisalConfig appConfig,
    List<StaffMember> staffRegistry = const [],
    AllocationEngineConfig? engineConfig,
  }) {
    return generateTermPlan(
      profiles: profiles,
      teachers: teachers,
      appConfig: appConfig,
      staffRegistry: staffRegistry,
      engineConfig: engineConfig,
      frozenOrPinnedSlots: currentSlots,
      freezeBeforeWeek: fromWeek,
    );
  }

  /// Backward-compatible alias.
  static List<AllocationSlot> generateNineWeekPlan({
    required List<UserProfile> officers,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
    List<StaffMember> staffRegistry = const [],
  }) =>
      generateAllocationPlan(
        officers: officers,
        teachers: teachers,
        config: config,
        staffRegistry: staffRegistry,
      );

  /// Moves a single [code] to [targetOfficer] on [weekNumber] & [dayOfWeek].
  /// Removes [code] from any previous holder on that same day so counts stay exact.
  static List<AllocationSlot> assignCodeToOfficer({
    required List<AllocationSlot> slots,
    required int weekNumber,
    required String dayOfWeek,
    required String code,
    required UserProfile targetOfficer,
    required AppraisalConfig config,
    StaffMember? staff,
  }) {
    final normCode = code.trim().toUpperCase();
    if (normCode.isEmpty) return List<AllocationSlot>.from(slots);

    final dayLower = dayOfWeek.trim().toLowerCase();
    final targetNameUpper = targetOfficer.fullName.trim().toUpperCase();
    final nextSlots = <AllocationSlot>[];

    AllocationSlot? targetSlot;
    for (final s in slots) {
      if (s.weekNumber == weekNumber &&
          s.dayOfWeek.trim().toLowerCase() == dayLower) {
        final isTarget = s.officerId == targetOfficer.id ||
            s.officerName.trim().toUpperCase() == targetNameUpper;
        final cleanedCodes = s.staffCodes
            .where((c) => c.trim().toUpperCase() != normCode)
            .toList();

        if (isTarget) {
          targetSlot = s.copyWith(
            officerId: targetOfficer.id,
            officerName: targetOfficer.fullName,
            staffCodes: [...cleanedCodes, normCode],
            isManuallyPinned: true,
          );
          nextSlots.add(targetSlot);
        } else if (cleanedCodes.isNotEmpty) {
          nextSlots.add(s.copyWith(staffCodes: cleanedCodes));
        }
      } else {
        nextSlots.add(s);
      }
    }

    if (targetSlot == null) {
      final cat = dayLower == 'night'
          ? AssessmentCategory.nightSchool
          : (dayLower == 'saturday'
              ? AssessmentCategory.saturdaySchool
              : (staff?.inferCategory() ?? AssessmentCategory.nurseryPrimary));
      final dept = staff != null
          ? staff.effectiveDepartment()
          : 'GENERAL DEPARTMENT';
      nextSlots.add(
        AllocationSlot(
          id: _uuid.v4(),
          termTitle: config.termTitle,
          weekNumber: weekNumber,
          dayOfWeek: dayOfWeek,
          scheduledDate: DateGuardrail.scheduledDateFor(
            termStartDate: config.termStartDate,
            weekNumber: weekNumber,
            dayOfWeek: dayOfWeek,
          ),
          category: cat,
          positionLabel: cat == AssessmentCategory.secondary
              ? 'CLASSROOM (SEC)'
              : 'CLASSROOM (PRI)',
          dutyMode: targetOfficer.dutyMode,
          officerId: targetOfficer.id,
          officerName: targetOfficer.fullName,
          department: dept,
          staffCodes: [normCode],
          isManuallyPinned: true,
        ),
      );
    }

    return nextSlots;
  }

  /// Splits [sourceSlot]'s codes among [eligibleOfficers] on that day using
  /// department affinity priority (`Languages -> Social Sciences`,
  /// `Life Sciences -> Physical Sciences`, etc.) and strict 1-code-per-round
  /// distribution until exhausted, unassigning [sourceSlot] cleanly.
  static ({
    List<AllocationSlot> updatedSlots,
    Map<String, List<String>> assignmentsByOfficer,
  }) splitSlotAcrossOfficers({
    required List<AllocationSlot> slots,
    required AllocationSlot sourceSlot,
    required List<UserProfile> eligibleOfficers,
    required List<StaffMember> staffRegistry,
    Random? rng,
  }) {
    final rand = rng ?? Random();
    final recipients = eligibleOfficers
        .where(
          (o) =>
              o.isEligibleForAllocation &&
              o.id != sourceSlot.officerId &&
              o.fullName.trim().toUpperCase() !=
                  sourceSlot.officerName.trim().toUpperCase(),
        )
        .toList();

    if (recipients.isEmpty || sourceSlot.staffCodes.isEmpty) {
      return (
        updatedSlots: List<AllocationSlot>.from(slots),
        assignmentsByOfficer: const {},
      );
    }

    final dayLower = sourceSlot.dayOfWeek.trim().toLowerCase();
    final workingSlots = slots.where((s) => s.id != sourceSlot.id).toList();

    final daySlotByOfficer = <String, AllocationSlot>{};
    for (final s in workingSlots) {
      if (s.weekNumber == sourceSlot.weekNumber &&
          s.dayOfWeek.trim().toLowerCase() == dayLower) {
        if (s.officerId != null && s.officerId!.isNotEmpty) {
          daySlotByOfficer[s.officerId!] = s;
        }
        final upper = s.officerName.trim().toUpperCase();
        for (final r in recipients) {
          if (r.fullName.trim().toUpperCase() == upper) {
            daySlotByOfficer.putIfAbsent(r.id, () => s);
          }
        }
      }
    }

    String normalizeDeptBucket(String raw) {
      final u = raw.toUpperCase();
      if (u.contains('LANG') || u.contains('ENGLISH') || u.contains('FRENCH')) {
        return 'LANGUAGES';
      }
      if (u.contains('SOCIAL') ||
          u.contains('CIVIC') ||
          u.contains('ECON') ||
          u.contains('CRS') ||
          u.contains('COMMERCE')) {
        return 'SOCIAL SCIENCES';
      }
      if (u.contains('LIFE') ||
          u.contains('BIO') ||
          u.contains('AGRIC') ||
          u.contains('HOME')) {
        return 'LIFE SCIENCES';
      }
      if (u.contains('PHYS') ||
          u.contains('PURE') ||
          u.contains('MATH') ||
          u.contains('CHEM') ||
          u.contains('SCI')) {
        return 'PHYSICAL SCIENCES';
      }
      return u;
    }

    List<String> affinityChain(String deptBucket) {
      switch (deptBucket) {
        case 'LANGUAGES':
          return const ['LANGUAGES', 'SOCIAL SCIENCES'];
        case 'SOCIAL SCIENCES':
          return const ['SOCIAL SCIENCES', 'LANGUAGES'];
        case 'LIFE SCIENCES':
          return const ['LIFE SCIENCES', 'PHYSICAL SCIENCES'];
        case 'PHYSICAL SCIENCES':
          return const ['PHYSICAL SCIENCES', 'LIFE SCIENCES'];
        default:
          return [deptBucket];
      }
    }

    final splitCount = <String, int>{for (final o in recipients) o.id: 0};
    final assignments = <String, List<String>>{};
    final codesToDistribute = List<String>.from(sourceSlot.staffCodes)
      ..shuffle(rand);

    for (final rawCode in codesToDistribute) {
      final code = rawCode.trim().toUpperCase();
      if (code.isEmpty) continue;

      final matchedStaff = staffRegistry.cast<StaffMember?>().firstWhere(
            (st) => st?.staffCode.trim().toUpperCase() == code,
            orElse: () => null,
          );
      final codeDept = normalizeDeptBucket(
        matchedStaff?.effectiveDepartment() ?? sourceSlot.department,
      );
      final chain = affinityChain(codeDept);

      final minRound = splitCount.values.reduce((a, b) => a < b ? a : b);
      final roundPool = recipients
          .where((o) => (splitCount[o.id] ?? 0) == minRound)
          .toList()
        ..shuffle(rand);

      UserProfile? chosen;
      for (final tierDept in chain) {
        final tierMatches = roundPool.where((o) {
          final existing = daySlotByOfficer[o.id];
          if (existing == null) return false;
          return normalizeDeptBucket(existing.department) == tierDept;
        }).toList();
        if (tierMatches.isNotEmpty) {
          tierMatches.sort((a, b) {
            final ca = daySlotByOfficer[a.id]?.staffCodes.length ?? 0;
            final cb = daySlotByOfficer[b.id]?.staffCodes.length ?? 0;
            return ca.compareTo(cb);
          });
          chosen = tierMatches.first;
          break;
        }
      }

      if (chosen == null) {
        roundPool.sort((a, b) {
          final ca = daySlotByOfficer[a.id]?.staffCodes.length ?? 0;
          final cb = daySlotByOfficer[b.id]?.staffCodes.length ?? 0;
          return ca.compareTo(cb);
        });
        chosen = roundPool.first;
      }

      splitCount[chosen.id] = (splitCount[chosen.id] ?? 0) + 1;
      assignments.putIfAbsent(chosen.fullName, () => []).add(code);

      final existingSlot = daySlotByOfficer[chosen.id];
      if (existingSlot != null) {
        final updated = existingSlot.copyWith(
          officerId: chosen.id,
          officerName: chosen.fullName,
          staffCodes: [...existingSlot.staffCodes, code],
          isManuallyPinned: true,
        );
        final idx = workingSlots.indexWhere((s) => s.id == existingSlot.id);
        if (idx != -1) {
          workingSlots[idx] = updated;
        }
        daySlotByOfficer[chosen.id] = updated;
      } else {
        final created = AllocationSlot(
          id: _uuid.v4(),
          termTitle: sourceSlot.termTitle,
          weekNumber: sourceSlot.weekNumber,
          dayOfWeek: sourceSlot.dayOfWeek,
          scheduledDate: sourceSlot.scheduledDate,
          category: sourceSlot.category,
          positionLabel: sourceSlot.positionLabel,
          dutyMode: chosen.dutyMode,
          officerId: chosen.id,
          officerName: chosen.fullName,
          department:
              matchedStaff?.effectiveDepartment() ?? sourceSlot.department,
          staffCodes: [code],
          isManuallyPinned: true,
        );
        workingSlots.add(created);
        daySlotByOfficer[chosen.id] = created;
      }
    }

    return (
      updatedSlots: workingSlots,
      assignmentsByOfficer: assignments,
    );
  }

  /// Finds whether [code] already exists on ANY other slot in the same
  /// `(weekNumber, dayOfWeek, scheduleKind)` so the UI can show a Move Confirmation
  /// dialog before duplicating or deleting.
  static ({
    AllocationSlot? existingSlot,
    int rowNumber,
    bool alreadyInTarget,
  }) inspectCodePlacementInDay({
    required List<AllocationSlot> slots,
    required AllocationSlot targetSlot,
    required String code,
  }) {
    final normCode = code.trim().toUpperCase();
    if (normCode.isEmpty) {
      return (existingSlot: null, rowNumber: 0, alreadyInTarget: false);
    }
    if (targetSlot.staffCodes
        .any((c) => c.trim().toUpperCase() == normCode)) {
      return (existingSlot: targetSlot, rowNumber: 0, alreadyInTarget: true);
    }

    final sameScheduleSlots = _sameDayScheduleSlots(slots, targetSlot);
    for (var i = 0; i < sameScheduleSlots.length; i++) {
      final s = sameScheduleSlots[i];
      if (s.id == targetSlot.id) continue;
      if (s.staffCodes.any((c) => c.trim().toUpperCase() == normCode)) {
        return (existingSlot: s, rowNumber: i + 1, alreadyInTarget: false);
      }
    }
    return (existingSlot: null, rowNumber: 0, alreadyInTarget: false);
  }

  /// Appends [code] to [targetSlot] (preserving all existing codes, comma-separated,
  /// never overwriting). When [moveFromConflict] is `true`, cleanly removes [code]
  /// from any conflicting slot in the same day/schedule and marks affected slots pinned.
  static ({
    List<AllocationSlot> updatedSlots,
    bool alreadyPresent,
    AllocationSlot? movedFromSlot,
  }) appendOrMoveCodeInSlot({
    required List<AllocationSlot> slots,
    required AllocationSlot targetSlot,
    required String code,
    bool moveFromConflict = false,
  }) {
    final normCode = code.trim().toUpperCase();
    if (normCode.isEmpty) {
      return (
        updatedSlots: List<AllocationSlot>.from(slots),
        alreadyPresent: false,
        movedFromSlot: null,
      );
    }

    if (targetSlot.staffCodes
        .any((c) => c.trim().toUpperCase() == normCode)) {
      return (
        updatedSlots: List<AllocationSlot>.from(slots),
        alreadyPresent: true,
        movedFromSlot: null,
      );
    }

    final inspection = inspectCodePlacementInDay(
      slots: slots,
      targetSlot: targetSlot,
      code: normCode,
    );
    if (inspection.existingSlot != null && !moveFromConflict) {
      return (
        updatedSlots: List<AllocationSlot>.from(slots),
        alreadyPresent: false,
        movedFromSlot: inspection.existingSlot,
      );
    }

    final conflictId = inspection.existingSlot?.id;
    final nextSlots = <AllocationSlot>[];
    for (final s in slots) {
      if (s.id == targetSlot.id) {
        final existing = s.staffCodes
            .map((c) => c.trim().toUpperCase())
            .where((c) => c.isNotEmpty)
            .toList();
        nextSlots.add(
          s.copyWith(
            staffCodes: [...existing, normCode],
            isManuallyPinned: true,
          ),
        );
      } else if (conflictId != null && s.id == conflictId) {
        final remaining = s.staffCodes
            .where((c) => c.trim().toUpperCase() != normCode)
            .toList();
        nextSlots.add(
          s.copyWith(
            staffCodes: remaining,
            isManuallyPinned: true,
          ),
        );
      } else {
        nextSlots.add(s);
      }
    }

    return (
      updatedSlots: nextSlots,
      alreadyPresent: false,
      movedFromSlot: inspection.existingSlot,
    );
  }

  /// Removes a single [code] from [targetSlot] without wiping the rest of the row.
  static List<AllocationSlot> removeCodeFromSlot({
    required List<AllocationSlot> slots,
    required AllocationSlot targetSlot,
    required String code,
  }) {
    final normCode = code.trim().toUpperCase();
    return [
      for (final s in slots)
        if (s.id == targetSlot.id)
          s.copyWith(
            staffCodes: s.staffCodes
                .where((c) => c.trim().toUpperCase() != normCode)
                .toList(),
            isManuallyPinned: true,
          )
        else
          s,
    ];
  }

  static List<AllocationSlot> _sameDayScheduleSlots(
    List<AllocationSlot> allSlots,
    AllocationSlot ref,
  ) {
    bool sameKind(AssessmentCategory a, AssessmentCategory b) {
      if (a == AssessmentCategory.nightSchool ||
          b == AssessmentCategory.nightSchool) {
        return a == b;
      }
      if (a == AssessmentCategory.saturdaySchool ||
          b == AssessmentCategory.saturdaySchool) {
        return a == b;
      }
      return true;
    }

    return allSlots
        .where(
          (s) =>
              s.weekNumber == ref.weekNumber &&
              s.dayOfWeek.trim().toLowerCase() ==
                  ref.dayOfWeek.trim().toLowerCase() &&
              sameKind(s.category, ref.category),
        )
        .toList();
  }
}
