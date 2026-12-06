import 'dart:math';
import 'package:uuid/uuid.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'date_guardrail.dart';

enum WeekdayPoolKind {
  nurseryMixed,
  nursery,
  primary,
  priSecMixed,
  secondarySenior,
  secondaryJunior,
  secondary,
}

/// Official fixed weekday assessment position row in
/// `JCBest_General_Allocations_Template.xlsx` (`WEEKDAY ASSESSMENT`, Rows 6–24).
class OfficialWeekdayPosition {
  const OfficialWeekdayPosition({
    required this.rowIndex,
    required this.label,
    required this.category,
    required this.dutyMode,
    required this.targetQuota,
    required this.poolKind,
    required this.defaultDepartment,
  });

  /// 1-based Excel row index (`6..24`).
  final int rowIndex;
  final String label;
  final AssessmentCategory category;
  final DutyMode dutyMode;
  final int targetQuota;
  final WeekdayPoolKind poolKind;
  final String defaultDepartment;
}

/// Official Saturday assessment code group row (`SATURDAY ASSESSMENT`, Rows 5–10).
class OfficialSaturdayRow {
  const OfficialSaturdayRow({
    required this.rowIndex,
    required this.prefix,
    required this.positionLabel,
    required this.department,
    required this.targetQuota,
  });

  /// 1-based Excel row index (`5..10`).
  final int rowIndex;
  final String prefix; // 'SEC' or 'PRI'
  final String positionLabel;
  final String department;
  final int targetQuota;
}

/// Official Night assessment row (`NIGHT ASSESSMENT`, Rows 6–13).
class OfficialNightRow {
  const OfficialNightRow({
    required this.rowIndex,
    required this.nightDayToken,
    required this.calendarDayOfWeek,
    required this.isMalePool,
    required this.department,
    required this.positionLabel,
  });

  /// 1-based Excel row index (`6..13`).
  final int rowIndex;
  final String nightDayToken; // 'MON', 'TUES', 'THURS', 'SAT/SUN'
  final String calendarDayOfWeek; // 'Monday', 'Tuesday', 'Thursday', 'Saturday'
  final bool isMalePool;
  final String department;
  final String positionLabel;
}

/// Automated 11-week balanced allocation generator aligned 1-to-1 with
/// `JCBest_General_Allocations_Template.xlsx`:
/// - **WEEKDAY ASSESSMENT:** 19 fixed official positions (Rows 6–24), Weeks 1–11
///   (Monday–Thursday), with Control Room & Primary rows carrying higher code
///   quotas (6–7) and cyclic officer rotation ensuring zero same-day
///   double-booking and complete position fairness.
/// - **SATURDAY ASSESSMENT:** 6 official groups (4 SEC + 2 PRI, Rows 5–10),
///   Weeks 1–11.
/// - **NIGHT ASSESSMENT:** 8 official classroom rows (4 night pairs: MON, TUES,
///   THURS, SAT/SUN × Male/Female tutor pools, Rows 6–13), Weeks 1–11.
class AllocationEngine {
  const AllocationEngine._();

  static const int totalWeeks = 11;

  /// Official JC-BEST weekday assessment days (4 columns/week in the template).
  static const List<String> weekdayNames = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
  ];

  /// Exact 19 Weekday Assessment positions matching `WEEKDAY ASSESSMENT` R6–R24.
  static const List<OfficialWeekdayPosition> kOfficialWeekdayPositions = [
    OfficialWeekdayPosition(
      rowIndex: 6,
      label: 'NURSERY CONT.ROOM/PHYSICAL',
      category: AssessmentCategory.nurseryPrimary,
      dutyMode: DutyMode.controlRoom,
      targetQuota: 6,
      poolKind: WeekdayPoolKind.nurseryMixed,
      defaultDepartment: 'NURSERY DEPARTMENT; UK PRIMARY',
    ),
    OfficialWeekdayPosition(
      rowIndex: 7,
      label: 'NURSERY CONT.ROOM/PHYSICAL',
      category: AssessmentCategory.nurseryPrimary,
      dutyMode: DutyMode.controlRoom,
      targetQuota: 6,
      poolKind: WeekdayPoolKind.nursery,
      defaultDepartment: 'NURSERY DEPARTMENT; UK PRIMARY',
    ),
    OfficialWeekdayPosition(
      rowIndex: 8,
      label: 'PRIMARY CONT.ROOM',
      category: AssessmentCategory.nurseryPrimary,
      dutyMode: DutyMode.controlRoom,
      targetQuota: 7,
      poolKind: WeekdayPoolKind.primary,
      defaultDepartment: 'PRIMARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 9,
      label: 'CLASSROOM (PRI/SEC)',
      category: AssessmentCategory.nurseryPrimary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 5,
      poolKind: WeekdayPoolKind.priSecMixed,
      defaultDepartment: 'PRIMARY / SECONDARY',
    ),
    OfficialWeekdayPosition(
      rowIndex: 10,
      label: 'CLASSROOM (PRI)',
      category: AssessmentCategory.nurseryPrimary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 7,
      poolKind: WeekdayPoolKind.primary,
      defaultDepartment: 'PRIMARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 11,
      label: 'SNR SEC. CONT.ROOM',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.controlRoom,
      targetQuota: 7,
      poolKind: WeekdayPoolKind.secondarySenior,
      defaultDepartment: 'PHYSICAL SCIENCES DEPARTMENT; UK COLLEGE',
    ),
    OfficialWeekdayPosition(
      rowIndex: 12,
      label: 'JNR SEC CONT.ROOM',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.controlRoom,
      targetQuota: 5,
      poolKind: WeekdayPoolKind.secondaryJunior,
      defaultDepartment: 'SOCIAL SCIENCES DEPARTMENT; UK COLLEGE',
    ),
    OfficialWeekdayPosition(
      rowIndex: 13,
      label: 'CLASSROOM (SEC)',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 5,
      poolKind: WeekdayPoolKind.secondary,
      defaultDepartment: 'SECONDARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 14,
      label: 'CLASSROOM (SEC)',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 5,
      poolKind: WeekdayPoolKind.secondary,
      defaultDepartment: 'SECONDARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 15,
      label: 'CLASSROOM (SEC)',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 5,
      poolKind: WeekdayPoolKind.secondary,
      defaultDepartment: 'SECONDARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 16,
      label: 'CLASSROOM (PRI)',
      category: AssessmentCategory.nurseryPrimary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 7,
      poolKind: WeekdayPoolKind.primary,
      defaultDepartment: 'PRIMARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 17,
      label: 'CLASSROOM (SEC)',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 5,
      poolKind: WeekdayPoolKind.secondary,
      defaultDepartment: 'SECONDARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 18,
      label: 'CLASSROOM (SEC)',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 7,
      poolKind: WeekdayPoolKind.secondary,
      defaultDepartment: 'SECONDARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 19,
      label: 'SNR SEC. CONT.ROOM',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.controlRoom,
      targetQuota: 6,
      poolKind: WeekdayPoolKind.secondarySenior,
      defaultDepartment: 'LIFE SCIENCES DEPARTMENT; UK COLLEGE',
    ),
    OfficialWeekdayPosition(
      rowIndex: 20,
      label: 'CLASSROOM (SEC)',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 5,
      poolKind: WeekdayPoolKind.secondary,
      defaultDepartment: 'SECONDARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 21,
      label: 'CLASSROOM (SEC)',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 6,
      poolKind: WeekdayPoolKind.secondary,
      defaultDepartment: 'SECONDARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 22,
      label: 'CLASSROOM (SEC)',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 5,
      poolKind: WeekdayPoolKind.secondary,
      defaultDepartment: 'SECONDARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 23,
      label: 'CLASSROOM (SEC)',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 5,
      poolKind: WeekdayPoolKind.secondary,
      defaultDepartment: 'SECONDARY SCHOOL',
    ),
    OfficialWeekdayPosition(
      rowIndex: 24,
      label: 'CLASSROOM (SEC)',
      category: AssessmentCategory.secondary,
      dutyMode: DutyMode.classAssessment,
      targetQuota: 5,
      poolKind: WeekdayPoolKind.secondary,
      defaultDepartment: 'SECONDARY SCHOOL',
    ),
  ];

  /// Exact 6 Saturday Assessment rows matching `SATURDAY ASSESSMENT` R5–R10.
  static const List<OfficialSaturdayRow> kOfficialSaturdayRows = [
    OfficialSaturdayRow(
      rowIndex: 5,
      prefix: 'SEC',
      positionLabel: 'SATURDAY SEC',
      department: 'SECONDARY SCHOOL',
      targetQuota: 8,
    ),
    OfficialSaturdayRow(
      rowIndex: 6,
      prefix: 'SEC',
      positionLabel: 'SATURDAY SEC',
      department: 'SECONDARY SCHOOL',
      targetQuota: 8,
    ),
    OfficialSaturdayRow(
      rowIndex: 7,
      prefix: 'SEC',
      positionLabel: 'SATURDAY SEC',
      department: 'SECONDARY SCHOOL',
      targetQuota: 8,
    ),
    OfficialSaturdayRow(
      rowIndex: 8,
      prefix: 'SEC',
      positionLabel: 'SATURDAY SEC',
      department: 'SECONDARY SCHOOL',
      targetQuota: 8,
    ),
    OfficialSaturdayRow(
      rowIndex: 9,
      prefix: 'PRI',
      positionLabel: 'SATURDAY PRI',
      department: 'PRIMARY SCHOOL',
      targetQuota: 8,
    ),
    OfficialSaturdayRow(
      rowIndex: 10,
      prefix: 'PRI',
      positionLabel: 'SATURDAY PRI',
      department: 'PRIMARY SCHOOL',
      targetQuota: 8,
    ),
  ];

  /// Exact 8 Night Assessment rows matching `NIGHT ASSESSMENT` R6–R13.
  static const List<OfficialNightRow> kOfficialNightRows = [
    OfficialNightRow(
      rowIndex: 6,
      nightDayToken: 'MON',
      calendarDayOfWeek: 'Monday',
      isMalePool: true,
      department: 'MALE STUDENT TUTOR',
      positionLabel: 'NIGHT CLASSROOM (MON)',
    ),
    OfficialNightRow(
      rowIndex: 7,
      nightDayToken: 'MON',
      calendarDayOfWeek: 'Monday',
      isMalePool: false,
      department: 'FEMALE STUDENTS TUTORS',
      positionLabel: 'NIGHT CLASSROOM (MON)',
    ),
    OfficialNightRow(
      rowIndex: 8,
      nightDayToken: 'TUES',
      calendarDayOfWeek: 'Tuesday',
      isMalePool: false,
      department: 'FEMALE STUDENTS TUTORS',
      positionLabel: 'NIGHT CLASSROOM (TUES)',
    ),
    OfficialNightRow(
      rowIndex: 9,
      nightDayToken: 'TUES',
      calendarDayOfWeek: 'Tuesday',
      isMalePool: true,
      department: 'MALE STUDENT TUTOR',
      positionLabel: 'NIGHT CLASSROOM (TUES)',
    ),
    OfficialNightRow(
      rowIndex: 10,
      nightDayToken: 'THURS',
      calendarDayOfWeek: 'Thursday',
      isMalePool: false,
      department: 'FEMALE STUDENTS TUTORS',
      positionLabel: 'NIGHT CLASSROOM (THURS)',
    ),
    OfficialNightRow(
      rowIndex: 11,
      nightDayToken: 'THURS',
      calendarDayOfWeek: 'Thursday',
      isMalePool: true,
      department: 'MALE STUDENT TUTOR',
      positionLabel: 'NIGHT CLASSROOM (THURS)',
    ),
    OfficialNightRow(
      rowIndex: 12,
      nightDayToken: 'SAT/SUN',
      calendarDayOfWeek: 'Saturday',
      isMalePool: true,
      department: 'MALE STUDENT TUTOR',
      positionLabel: 'NIGHT CLASSROOM (SAT/SUN)',
    ),
    OfficialNightRow(
      rowIndex: 13,
      nightDayToken: 'SAT/SUN',
      calendarDayOfWeek: 'Saturday',
      isMalePool: false,
      department: 'FEMALE STUDENTS TUTORS',
      positionLabel: 'NIGHT CLASSROOM (SAT/SUN)',
    ),
  ];

  static const Uuid _uuid = Uuid();

  /// Backward-compatible entry point forwarding to the official 11-week plan.
  static List<AllocationSlot> generateNineWeekPlan({
    required List<UserProfile> officers,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
  }) =>
      generateAllocationPlan(
        officers: officers,
        teachers: teachers,
        config: config,
        weeks: totalWeeks,
      );

  /// Generates a complete balanced 11-week allocation plan across all 19
  /// official Weekday positions, 6 Saturday groups, and 8 Night rows.
  static List<AllocationSlot> generateAllocationPlan({
    required List<UserProfile> officers,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
    int weeks = totalWeeks,
  }) {
    final activeOfficers = officers
        .where((o) => o.role == UserRole.directorate && o.isActive)
        .toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));

    if (activeOfficers.isEmpty) {
      return const [];
    }

    final effectiveTeachers =
        teachers.isNotEmpty ? teachers : _defaultCodePool();

    final teacherByCode = <String, TeacherProfile>{
      for (final t in effectiveTeachers)
        if (t.code.trim().isNotEmpty) t.code.trim().toUpperCase(): t,
    };

    // Build fixed row code pools matching the exact 19 Weekday, 6 Saturday,
    // and 8 Night rows in JCBest_General_Allocations_Template.xlsx.
    final weekdayPools = _buildWeekdayPositionPools(effectiveTeachers);
    final saturdayPools = _buildSaturdayPools(effectiveTeachers);
    final nightPools = _buildNightPools(effectiveTeachers);

    final populatedWeekdayRows = <int>[
      for (var i = 0; i < kOfficialWeekdayPositions.length; i++)
        if (weekdayPools[i].isNotEmpty) i,
    ];

    final slots = <AllocationSlot>[];
    final n = activeOfficers.length;
    var weekdayRowCursor = 0;
    var dayGlobalIdx = 0;

    for (var week = 1; week <= weeks; week++) {
      // -----------------------------------------------------------------------
      // 1. WEEKDAY ALLOCATIONS (Mon–Thu across the 19 official position rows)
      // -----------------------------------------------------------------------
      for (var dIdx = 0; dIdx < weekdayNames.length; dIdx++) {
        final dayName = weekdayNames[dIdx];
        final scheduledDate = DateGuardrail.scheduledDateFor(
          termStartDate: config.termStartDate,
          weekNumber: week,
          dayOfWeek: dayName,
        );

        final rCount = populatedWeekdayRows.length;
        if (rCount > 0) {
          if (n >= rCount) {
            // Exact JC-BEST cyclic rotation: all populated rows covered every
            // day, officers shift by 1 position each day with zero collisions.
            for (var k = 0; k < rCount; k++) {
              final posIdx = populatedWeekdayRows[k];
              final pos = kOfficialWeekdayPositions[posIdx];
              final officer = activeOfficers[(k + dayGlobalIdx) % n];
              final codes = weekdayPools[posIdx];
              slots.add(
                AllocationSlot(
                  id: _uuid.v4(),
                  termTitle: config.termTitle,
                  weekNumber: week,
                  dayOfWeek: dayName,
                  scheduledDate: scheduledDate,
                  category: pos.category,
                  positionLabel: pos.label,
                  dutyMode: pos.dutyMode,
                  officerId: officer.id,
                  officerName: officer.fullName,
                  department: _dominantDepartment(
                    codes,
                    teacherByCode,
                    pos.defaultDepartment,
                  ),
                  staffCodes: List<String>.from(codes),
                ),
              );
            }
          } else {
            // Fewer than 19 officers: every officer works 1 distinct row/day
            // while a rolling window sweeps smoothly across all 19 positions
            // so every position & teacher is assessed evenly over the term.
            final todaysPositions = <int>[];
            for (var k = 0; k < n; k++) {
              todaysPositions.add(
                populatedWeekdayRows[(weekdayRowCursor + k) % rCount],
              );
            }
            weekdayRowCursor = (weekdayRowCursor + n) % rCount;

            for (var k = 0; k < n; k++) {
              final posIdx = todaysPositions[k];
              final pos = kOfficialWeekdayPositions[posIdx];
              final officer = activeOfficers[(k + dayGlobalIdx) % n];
              final codes = weekdayPools[posIdx];
              slots.add(
                AllocationSlot(
                  id: _uuid.v4(),
                  termTitle: config.termTitle,
                  weekNumber: week,
                  dayOfWeek: dayName,
                  scheduledDate: scheduledDate,
                  category: pos.category,
                  positionLabel: pos.label,
                  dutyMode: pos.dutyMode,
                  officerId: officer.id,
                  officerName: officer.fullName,
                  department: _dominantDepartment(
                    codes,
                    teacherByCode,
                    pos.defaultDepartment,
                  ),
                  staffCodes: List<String>.from(codes),
                ),
              );
            }
          }
        }
        dayGlobalIdx++;
      }

      // -----------------------------------------------------------------------
      // 2. SATURDAY ALLOCATIONS (Up to 6 distinct officers: 4 SEC + 2 PRI)
      // -----------------------------------------------------------------------
      final satDate = DateGuardrail.scheduledDateFor(
        termStartDate: config.termStartDate,
        weekNumber: week,
        dayOfWeek: 'Saturday',
      );
      final populatedSatRows = <int>[
        for (var i = 0; i < kOfficialSaturdayRows.length; i++)
          if (saturdayPools[i].isNotEmpty) i,
      ];
      final satCount = min(n, populatedSatRows.length);
      for (var sIdx = 0; sIdx < satCount; sIdx++) {
        final rowIdx = populatedSatRows[(sIdx + (week - 1) * satCount) %
            populatedSatRows.length];
        final satRow = kOfficialSaturdayRows[rowIdx];
        final officer = activeOfficers[((week - 1) * satCount + sIdx) % n];
        slots.add(
          AllocationSlot(
            id: _uuid.v4(),
            termTitle: config.termTitle,
            weekNumber: week,
            dayOfWeek: 'Saturday',
            scheduledDate: satDate,
            category: AssessmentCategory.saturdaySchool,
            positionLabel: satRow.positionLabel,
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: satRow.department,
            staffCodes: List<String>.from(saturdayPools[rowIdx]),
          ),
        );
      }

      // -----------------------------------------------------------------------
      // 3. NIGHT ALLOCATIONS (4 nights/week × 2 rows Male/Female = 8 rows)
      // -----------------------------------------------------------------------
      const nightPairs = [
        (0, 1), // MON (R6 Male, R7 Female)
        (2, 3), // TUES (R8 Female, R9 Male)
        (4, 5), // THURS (R10 Female, R11 Male)
        (6, 7), // SAT/SUN (R12 Male, R13 Female)
      ];
      for (var pIdx = 0; pIdx < nightPairs.length; pIdx++) {
        final pair = [nightPairs[pIdx].$1, nightPairs[pIdx].$2];
        final assignedTonight = <String>{};
        for (var slotInNight = 0; slotInNight < pair.length; slotInNight++) {
          final rowIdx = pair[slotInNight];
          final codes = nightPools[rowIdx];
          if (codes.isEmpty) continue;
          if (assignedTonight.length >= n) break;

          var officerIdx =
              (((week - 1) * 8) + (pIdx * 2) + slotInNight) % n;
          while (assignedTonight.contains(activeOfficers[officerIdx].id)) {
            officerIdx = (officerIdx + 1) % n;
          }
          final officer = activeOfficers[officerIdx];
          assignedTonight.add(officer.id);

          final nightRow = kOfficialNightRows[rowIdx];
          final scheduledDate = DateGuardrail.scheduledDateFor(
            termStartDate: config.termStartDate,
            weekNumber: week,
            dayOfWeek: nightRow.calendarDayOfWeek,
          );
          slots.add(
            AllocationSlot(
              id: _uuid.v4(),
              termTitle: config.termTitle,
              weekNumber: week,
              dayOfWeek: 'Night',
              scheduledDate: scheduledDate,
              category: AssessmentCategory.nightSchool,
              positionLabel: nightRow.positionLabel,
              dutyMode: DutyMode.classAssessment,
              officerId: officer.id,
              officerName: officer.fullName,
              department: nightRow.department,
              staffCodes: List<String>.from(codes),
            ),
          );
        }
      }
    }

    return slots;
  }

  /// Partitions Nursery, Primary, and Secondary teachers cleanly across the
  /// exact 19 Weekday positions (`R6..R24`) with zero duplicate codes and
  /// proportional target quotas (higher quotas on Control Room & Primary rows).
  static List<List<String>> _buildWeekdayPositionPools(
    List<TeacherProfile> teachers,
  ) {
    final nurseryCodes = <String>[];
    final primaryCodes = <String>[];
    final secondaryCodes = <String>[];

    final seen = <String>{};
    for (final t in teachers) {
      final code = t.code.trim().toUpperCase();
      if (code.isEmpty || !seen.add(code)) continue;
      if (t.category == AssessmentCategory.nurseryPrimary) {
        final isNursery = code.startsWith('NUR') ||
            t.department.toUpperCase().contains('NURSERY');
        if (isNursery) {
          nurseryCodes.add(code);
        } else {
          primaryCodes.add(code);
        }
      } else if (t.category == AssessmentCategory.secondary) {
        secondaryCodes.add(code);
      }
    }

    nurseryCodes.sort(compareStaffCodesNaturally);
    primaryCodes.sort(compareStaffCodesNaturally);
    secondaryCodes.sort(compareStaffCodesNaturally);

    final pools = List<List<String>>.generate(
      kOfficialWeekdayPositions.length,
      (_) => <String>[],
    );

    // 1. Nursery rows: Row 6 (idx 0, mixed NUR+PRI) & Row 7 (idx 1, NUR)
    if (nurseryCodes.isNotEmpty) {
      if (nurseryCodes.length <= 6) {
        // Split across R6 and R7
        final split = (nurseryCodes.length / 2).ceil();
        pools[0].addAll(nurseryCodes.sublist(0, split));
        pools[1].addAll(nurseryCodes.sublist(split));
      } else {
        // Put up to 6 in R7 (pure nursery) and remainder in R6 (mixed)
        final r7Count = min(6, nurseryCodes.length - 3).clamp(1, nurseryCodes.length);
        final r6NurCount = nurseryCodes.length - r7Count;
        pools[0].addAll(nurseryCodes.sublist(0, r6NurCount));
        pools[1].addAll(nurseryCodes.sublist(r6NurCount));
      }
    }

    // 2. Primary rows: R6 top-up (idx 0, up to 3 if <6), R7 top-up if empty,
    //    R8 (idx 2, target 7), R9 (idx 3, target 4 PRI), R10 (idx 4, target 7),
    //    R16 (idx 10, target 7).
    final priBuckets = <int>[2, 4, 10, 3];
    final priWeights = <int>[7, 7, 7, 4];

    var priCursor = 0;
    // Top up R6 (NURSERY CONT.ROOM/PHYSICAL mixed) if nursery count < 6 and primary has plenty
    final r6Need = (6 - pools[0].length).clamp(0, 3);
    if (r6Need > 0 && primaryCodes.length > 12) {
      final take = min(r6Need, primaryCodes.length - 12);
      pools[0].addAll(primaryCodes.sublist(0, take));
      priCursor = take;
    }

    final remainingPrimary = primaryCodes.sublist(priCursor);
    final priSlices = _partitionByWeights(remainingPrimary, priWeights);
    for (var i = 0; i < priBuckets.length; i++) {
      pools[priBuckets[i]].addAll(priSlices[i]);
    }

    // 3. Secondary rows: 13 dedicated SEC rows + 1 SEC code in R9 (idx 3)
    const secBuckets = <int>[5, 6, 7, 8, 9, 11, 12, 13, 14, 15, 16, 17, 18];
    final secWeights = <int>[
      for (final idx in secBuckets) kOfficialWeekdayPositions[idx].targetQuota,
    ];

    var secRemaining = secondaryCodes;
    if (secondaryCodes.length > secBuckets.length) {
      // Place 1 SEC code into R9 CLASSROOM (PRI/SEC), matching template `SEC (73) PRI (1,2,3,4)`
      pools[3].insert(0, secondaryCodes.last);
      secRemaining = secondaryCodes.sublist(0, secondaryCodes.length - 1);
    }

    final secSlices = _partitionByWeights(secRemaining, secWeights);
    for (var i = 0; i < secBuckets.length; i++) {
      pools[secBuckets[i]].addAll(secSlices[i]);
    }

    return pools;
  }

  /// Partitions Saturday school teachers into the 4 SEC + 2 PRI template rows.
  static List<List<String>> _buildSaturdayPools(
    List<TeacherProfile> teachers,
  ) {
    final satSec = <String>[];
    final satPri = <String>[];

    for (final t in teachers) {
      final code = t.code.trim().toUpperCase();
      if (code.isEmpty) continue;
      if (t.category == AssessmentCategory.saturdaySchool) {
        final deptU = t.department.toUpperCase();
        if (deptU.contains('PRI') || code.startsWith('SAT-P')) {
          satPri.add(code);
        } else {
          satSec.add(code);
        }
      }
    }

    // Fallback to general SEC/PRI roster if no dedicated Saturday roster exists
    if (satSec.isEmpty && satPri.isEmpty) {
      for (final t in teachers) {
        final code = t.code.trim().toUpperCase();
        if (code.isEmpty) continue;
        if (t.category == AssessmentCategory.secondary) {
          satSec.add(code);
        } else if (t.category == AssessmentCategory.nurseryPrimary &&
            !code.startsWith('NUR')) {
          satPri.add(code);
        }
      }
    }

    satSec.sort(compareStaffCodesNaturally);
    satPri.sort(compareStaffCodesNaturally);

    final secSlices = _partitionByWeights(satSec, const [8, 8, 8, 8]);
    final priSlices = _partitionByWeights(satPri, const [8, 8]);
    return [...secSlices, ...priSlices];
  }

  /// Partitions Night school tutors into the 8 official rows (4 Male + 4 Female).
  static List<List<String>> _buildNightPools(List<TeacherProfile> teachers) {
    final male = <String>[];
    final female = <String>[];

    for (final t in teachers) {
      if (t.category != AssessmentCategory.nightSchool) continue;
      final code = t.code.trim().toUpperCase();
      if (code.isEmpty) continue;
      final deptU = t.department.toUpperCase();
      if (deptU.contains('FEMALE') || code.contains('-G') || code.endsWith('G')) {
        female.add(code);
      } else {
        male.add(code);
      }
    }

    male.sort(compareStaffCodesNaturally);
    female.sort(compareStaffCodesNaturally);

    final maleSlices = _partitionByWeights(male, const [5, 5, 5, 5]);
    final femaleSlices = _partitionByWeights(female, const [5, 5, 5, 5]);

    // Map into exact template order (R6..R13):
    // R6: MON Boys, R7: MON Girls, R8: TUES Girls, R9: TUES Boys,
    // R10: THURS Girls, R11: THURS Boys, R12: SAT/SUN Boys, R13: SAT/SUN Girls
    return [
      maleSlices[0], // R6 MON Boys
      femaleSlices[0], // R7 MON Girls
      femaleSlices[1], // R8 TUES Girls
      maleSlices[1], // R9 TUES Boys
      femaleSlices[2], // R10 THURS Girls
      maleSlices[2], // R11 THURS Boys
      maleSlices[3], // R12 SAT/SUN Boys
      femaleSlices[3], // R13 SAT/SUN Girls
    ];
  }

  /// Largest-remainder proportional slicing: preserves exact code order, drops
  /// zero items, duplicates zero items, and guarantees non-empty buckets
  /// whenever `items.length >= weights.length`.
  static List<List<String>> _partitionByWeights(
    List<String> items,
    List<int> weights,
  ) {
    final bucketCount = weights.length;
    if (bucketCount == 0) return const [];
    if (items.isEmpty) {
      return List.generate(bucketCount, (_) => <String>[]);
    }
    if (items.length <= bucketCount) {
      return List.generate(
        bucketCount,
        (i) => i < items.length ? <String>[items[i]] : <String>[],
      );
    }

    final totalWeight = weights.fold<int>(0, (sum, w) => sum + w);
    final exact = <double>[
      for (final w in weights) (items.length * w) / totalWeight,
    ];
    final counts = <int>[
      for (final e in exact) max(1, e.floor()),
    ];

    var assigned = counts.fold<int>(0, (a, b) => a + b);
    // Adjust down if min-1 bumped total above items.length
    while (assigned > items.length) {
      var maxIdx = 0;
      for (var i = 1; i < bucketCount; i++) {
        if (counts[i] > counts[maxIdx]) maxIdx = i;
      }
      counts[maxIdx]--;
      assigned--;
    }

    // Distribute remaining items by largest fractional remainder
    if (assigned < items.length) {
      final order = List<int>.generate(bucketCount, (i) => i)
        ..sort((a, b) {
          final remA = exact[a] - counts[a];
          final remB = exact[b] - counts[b];
          final cmp = remB.compareTo(remA);
          return cmp != 0 ? cmp : weights[b].compareTo(weights[a]);
        });
      var idx = 0;
      while (assigned < items.length) {
        counts[order[idx % bucketCount]]++;
        assigned++;
        idx++;
      }
    }

    final slices = <List<String>>[];
    var offset = 0;
    for (final c in counts) {
      slices.add(items.sublist(offset, offset + c));
      offset += c;
    }
    return slices;
  }

  static String _dominantDepartment(
    List<String> codes,
    Map<String, TeacherProfile> teacherByCode,
    String fallback,
  ) {
    final counts = <String, int>{};
    for (final code in codes) {
      final dept = teacherByCode[code]?.department.trim() ?? '';
      if (dept.isEmpty) continue;
      counts[dept] = (counts[dept] ?? 0) + 1;
    }
    if (counts.isEmpty) return fallback;
    String best = fallback;
    var bestCount = -1;
    counts.forEach((k, v) {
      if (v > bestCount) {
        best = k;
        bestCount = v;
      }
    });
    return best;
  }

  static List<TeacherProfile> _defaultCodePool() {
    final pool = <TeacherProfile>[];
    for (var i = 1; i <= 10; i++) {
      final code = 'NUR-${i.toString().padLeft(2, '0')}';
      pool.add(TeacherProfile(
        id: code,
        code: code,
        name: code,
        category: AssessmentCategory.nurseryPrimary,
        department: 'NURSERY DEPARTMENT; UK PRIMARY',
      ));
    }
    const priDepts = [
      'LANGUAGES DEPARTMENT; UK PRIMARY',
      'SOCIAL SCIENCE DEPARTMENT; UK PRIMARY',
      'SCIENCE DEPARTMENT; UK PRIMARY',
    ];
    for (var i = 1; i <= 28; i++) {
      final code = 'PRI-${i.toString().padLeft(2, '0')}';
      pool.add(TeacherProfile(
        id: code,
        code: code,
        name: code,
        category: AssessmentCategory.nurseryPrimary,
        department: priDepts[i % priDepts.length],
      ));
    }
    const secDepts = [
      'PHYSICAL SCIENCES DEPARTMENT; UK COLLEGE',
      'LIFE SCIENCES DEPARTMENT; UK COLLEGE',
      'SOCIAL SCIENCES DEPARTMENT; UK COLLEGE',
      'LANGUAGE DEPARTMENT; UK COLLEGE',
    ];
    for (var i = 1; i <= 73; i++) {
      final code = 'SEC-${i.toString().padLeft(2, '0')}';
      pool.add(TeacherProfile(
        id: code,
        code: code,
        name: code,
        category: AssessmentCategory.secondary,
        department: secDepts[i % secDepts.length],
      ));
    }
    for (var i = 1; i <= 20; i++) {
      final bCode = 'NIG-B${i.toString().padLeft(2, '0')}';
      final gCode = 'NIG-G${i.toString().padLeft(2, '0')}';
      pool.add(TeacherProfile(
        id: bCode,
        code: bCode,
        name: bCode,
        category: AssessmentCategory.nightSchool,
        department: 'MALE STUDENT TUTOR',
      ));
      pool.add(TeacherProfile(
        id: gCode,
        code: gCode,
        name: gCode,
        category: AssessmentCategory.nightSchool,
        department: 'FEMALE STUDENTS TUTORS',
      ));
    }
    for (var i = 1; i <= 16; i++) {
      final code = 'SAT-P${i.toString().padLeft(2, '0')}';
      pool.add(TeacherProfile(
        id: code,
        code: code,
        name: code,
        category: AssessmentCategory.saturdaySchool,
        department: 'PRIMARY SCHOOL',
      ));
    }
    for (var i = 1; i <= 32; i++) {
      final code = 'SAT-S${i.toString().padLeft(2, '0')}';
      pool.add(TeacherProfile(
        id: code,
        code: code,
        name: code,
        category: AssessmentCategory.saturdaySchool,
        department: 'SECONDARY SCHOOL',
      ));
    }
    return pool;
  }

  /// Moves a single [code] to [targetOfficer] on [weekNumber] & [dayOfWeek].
  /// If that [code] was already assigned to another officer on that same day,
  /// removes it from the previous officer so allocations stay recalculated cleanly.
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
          targetSlot = AllocationSlot(
            id: s.id,
            termTitle: s.termTitle,
            weekNumber: s.weekNumber,
            dayOfWeek: s.dayOfWeek,
            scheduledDate: s.scheduledDate,
            category: s.category,
            positionLabel: s.positionLabel,
            dutyMode: s.dutyMode,
            officerId: targetOfficer.id,
            officerName: targetOfficer.fullName,
            department: s.department,
            staffCodes: [...cleanedCodes, normCode],
          );
          nextSlots.add(targetSlot);
        } else if (cleanedCodes.isNotEmpty) {
          nextSlots.add(
            AllocationSlot(
              id: s.id,
              termTitle: s.termTitle,
              weekNumber: s.weekNumber,
              dayOfWeek: s.dayOfWeek,
              scheduledDate: s.scheduledDate,
              category: s.category,
              positionLabel: s.positionLabel,
              dutyMode: s.dutyMode,
              officerId: s.officerId,
              officerName: s.officerName,
              department: s.department,
              staffCodes: cleanedCodes,
            ),
          );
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
              o.isActive &&
              !o.isAdmin &&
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
    final workingSlots =
        slots.where((s) => s.id != sourceSlot.id).toList();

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
        final updated = AllocationSlot(
          id: existingSlot.id,
          termTitle: existingSlot.termTitle,
          weekNumber: existingSlot.weekNumber,
          dayOfWeek: existingSlot.dayOfWeek,
          scheduledDate: existingSlot.scheduledDate,
          category: existingSlot.category,
          positionLabel: existingSlot.positionLabel,
          dutyMode: existingSlot.dutyMode,
          officerId: chosen.id,
          officerName: chosen.fullName,
          department: existingSlot.department,
          staffCodes: [...existingSlot.staffCodes, code],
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
}
