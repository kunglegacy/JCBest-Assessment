import 'package:uuid/uuid.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'date_guardrail.dart';

/// Automated 9-week balanced allocation generator across all active Directorate
/// officers, enforcing:
/// 1. Department rotation fairness (no officer stuck on one department)
/// 2. Control Room (7-8 codes/day) vs Class Assessment (5-6 codes/day) quotas
/// 3. Program volume weighting (NUR-PRI > SEC, plus Night & Saturday slots)
/// 4. Dynamic balancing for any number of active Directorate officers.
class AllocationEngine {
  const AllocationEngine._();

  static const int totalWeeks = 9;
  static const List<String> weekdayNames = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
  ];
  static const Uuid _uuid = Uuid();

  static List<AllocationSlot> generateNineWeekPlan({
    required List<UserProfile> officers,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
  }) {
    final activeOfficers = officers
        .where((o) => o.role == UserRole.directorate && o.isActive)
        .toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));

    if (activeOfficers.isEmpty) {
      return const [];
    }

    // If live staff registry is empty (fresh DB), synthesize standard code pools
    // so allocations still assign clean staff codes (NUR/PRI/SEC/NIG/SAT)
    final effectiveTeachers = teachers.isNotEmpty ? teachers : _defaultCodePool();

    final slots = <AllocationSlot>[];

    // Group teachers by category & department
    final byCategory = <AssessmentCategory, List<TeacherProfile>>{};
    final byCatDept = <AssessmentCategory, Map<String, List<TeacherProfile>>>{};
    for (final t in effectiveTeachers) {
      if (t.code.trim().isEmpty) continue;
      byCategory.putIfAbsent(t.category, () => []).add(t);
      byCatDept
          .putIfAbsent(t.category, () => {})
          .putIfAbsent(t.department, () => [])
          .add(t);
    }

    final nurPriDepts =
        (byCatDept[AssessmentCategory.nurseryPrimary]?.keys.toList() ?? []);
    final secDepts =
        (byCatDept[AssessmentCategory.secondary]?.keys.toList() ?? []);

    // Global fairness trackers across all 9 weeks
    final deptCount = <String, Map<String, int>>{
      for (final o in activeOfficers) o.id: {},
    };
    final catCount = <String, Map<AssessmentCategory, int>>{
      for (final o in activeOfficers) o.id: {},
    };
    final lastDept = <String, String>{};
    final lastCat = <String, AssessmentCategory>{};
    final teacherAssignCount = <String, int>{
      for (final t in effectiveTeachers)
        if (t.code.isNotEmpty) t.code: 0,
    };

    var nurPriDeptCursor = 0;
    var secDeptCursor = 0;
    var dayGlobalIdx = 0;

    // -------------------------------------------------------------------------
    // 1. WEEKDAY ALLOCATIONS (Weeks 1..9, Mon..Fri -> NUR-PRI & SEC)
    // -------------------------------------------------------------------------
    for (var week = 1; week <= totalWeeks; week++) {
      for (var dIdx = 0; dIdx < weekdayNames.length; dIdx++) {
        final dayName = weekdayNames[dIdx];
        final scheduledDate = DateGuardrail.scheduledDateFor(
          termStartDate: config.termStartDate,
          weekNumber: week,
          dayOfWeek: dayName,
        );

        final n = activeOfficers.length;
        int nurPriSlotsToday;
        int secSlotsToday;
        if (n == 1) {
          // 3 days NUR-PRI, 2 days SEC per week -> 27 NUR-PRI vs 18 SEC
          final isNurPri = dIdx == 0 || dIdx == 2 || dIdx == 4;
          nurPriSlotsToday = isNurPri ? 1 : 0;
          secSlotsToday = isNurPri ? 0 : 1;
        } else if (n == 2) {
          // Alternate (2, 0) and (1, 1) -> ~60-70% NUR-PRI, ~30-40% SEC
          if (dayGlobalIdx % 2 == 0) {
            nurPriSlotsToday = 1;
            secSlotsToday = 1;
          } else {
            nurPriSlotsToday = 2;
            secSlotsToday = 0;
          }
        } else {
          // >= 3 officers: ~60% NUR-PRI, ~40% SEC, strictly NUR-PRI > SEC
          nurPriSlotsToday = ((n * 3) / 5).ceil().clamp(1, n - 1);
          if (nurPriSlotsToday <= n - nurPriSlotsToday) {
            nurPriSlotsToday = (n ~/ 2) + 1;
          }
          secSlotsToday = n - nurPriSlotsToday;
        }

        // Build target (category, department) buckets for today
        final dayTargets = <({AssessmentCategory cat, String dept})>[];
        for (var i = 0; i < nurPriSlotsToday && nurPriDepts.isNotEmpty; i++) {
          final dept = nurPriDepts[nurPriDeptCursor % nurPriDepts.length];
          nurPriDeptCursor++;
          dayTargets.add((cat: AssessmentCategory.nurseryPrimary, dept: dept));
        }
        for (var i = 0; i < secSlotsToday && secDepts.isNotEmpty; i++) {
          final dept = secDepts[secDeptCursor % secDepts.length];
          secDeptCursor++;
          dayTargets.add((cat: AssessmentCategory.secondary, dept: dept));
        }

        // Rotate officer processing order daily so no officer gets priority bias
        final rotatedOfficers = List<UserProfile>.generate(
          n,
          (i) => activeOfficers[(i + dayGlobalIdx) % n],
        );

        final remainingTargets = List.of(dayTargets);
        final usedTeachersToday = <String>{};

        for (var oIdx = 0; oIdx < rotatedOfficers.length; oIdx++) {
          final officer = rotatedOfficers[oIdx];
          if (remainingTargets.isEmpty) break;

          // Choose target minimizing repetition & maximizing dept rotation fairness
          var bestIdx = 0;
          var bestScore = 1 << 30;
          for (var tIdx = 0; tIdx < remainingTargets.length; tIdx++) {
            final target = remainingTargets[tIdx];
            final sameLastDept = lastDept[officer.id] == target.dept ? 1000 : 0;
            final prevDeptCount = deptCount[officer.id]![target.dept] ?? 0;
            final prevCatCount = catCount[officer.id]![target.cat] ?? 0;
            final sameLastCat = lastCat[officer.id] == target.cat ? 6 : 0;
            final score =
                sameLastDept + (prevDeptCount * 30) + (prevCatCount * 10) + sameLastCat;
            if (score < bestScore) {
              bestScore = score;
              bestIdx = tIdx;
            }
          }

          final chosen = remainingTargets.removeAt(bestIdx);
          lastDept[officer.id] = chosen.dept;
          lastCat[officer.id] = chosen.cat;
          deptCount[officer.id]![chosen.dept] =
              (deptCount[officer.id]![chosen.dept] ?? 0) + 1;
          catCount[officer.id]![chosen.cat] =
              (catCount[officer.id]![chosen.cat] ?? 0) + 1;

          // Enforce exact Control Room (7-8) vs Class Assessment (5-6) quota
          final quota = officer.dutyMode == DutyMode.controlRoom
              ? ((dayGlobalIdx + oIdx) % 2 == 0 ? 7 : 8)
              : ((dayGlobalIdx + oIdx) % 2 == 0 ? 5 : 6);

          final codes = _pickBalancedTeacherCodes(
            category: chosen.cat,
            department: chosen.dept,
            quota: quota,
            byCatDept: byCatDept,
            byCategory: byCategory,
            teacherAssignCount: teacherAssignCount,
            usedTeachersToday: usedTeachersToday,
          );

          final positionLabel = _positionLabelFor(
            category: chosen.cat,
            department: chosen.dept,
            dutyMode: officer.dutyMode,
          );

          slots.add(
            AllocationSlot(
              id: _uuid.v4(),
              termTitle: config.termTitle,
              weekNumber: week,
              dayOfWeek: dayName,
              scheduledDate: scheduledDate,
              category: chosen.cat,
              positionLabel: positionLabel,
              dutyMode: officer.dutyMode,
              officerId: officer.id,
              officerName: officer.fullName,
              department: chosen.dept,
              staffCodes: codes,
            ),
          );
        }

        dayGlobalIdx++;
      }

      // -----------------------------------------------------------------------
      // 2. NIGHT SCHOOL ALLOCATIONS (Weeks 1..9, 4 nights/week: Mon/Tue/Thu/Sat)
      // -----------------------------------------------------------------------
      final nightPool = byCategory[AssessmentCategory.nightSchool] ?? const [];
      if (nightPool.isNotEmpty) {
        final nightDepts =
            (byCatDept[AssessmentCategory.nightSchool]?.keys.toList() ?? []);
        const nightScheduleDays = ['Monday', 'Tuesday', 'Thursday', 'Saturday'];
        for (var nIdx = 0; nIdx < nightScheduleDays.length; nIdx++) {
          final officer =
              activeOfficers[(week * 4 + nIdx) % activeOfficers.length];
          final dept = nightDepts.isEmpty
              ? 'MALE STUDENT TUTOR'
              : nightDepts[(week + nIdx) % nightDepts.length];
          final quota = officer.dutyMode == DutyMode.controlRoom ? 7 : 5;
          final codes = _pickBalancedTeacherCodes(
            category: AssessmentCategory.nightSchool,
            department: dept,
            quota: quota,
            byCatDept: byCatDept,
            byCategory: byCategory,
            teacherAssignCount: teacherAssignCount,
            usedTeachersToday: <String>{},
          );
          final actualDay = nightScheduleDays[nIdx];
          final scheduledDate = DateGuardrail.scheduledDateFor(
            termStartDate: config.termStartDate,
            weekNumber: week,
            dayOfWeek: actualDay,
          );
          slots.add(
            AllocationSlot(
              id: _uuid.v4(),
              termTitle: config.termTitle,
              weekNumber: week,
              dayOfWeek: 'Night',
              scheduledDate: scheduledDate,
              category: AssessmentCategory.nightSchool,
              positionLabel:
                  'NIGHT CLASSROOM (${actualDay.substring(0, 3).toUpperCase()})',
              dutyMode: officer.dutyMode,
              officerId: officer.id,
              officerName: officer.fullName,
              department: dept,
              staffCodes: codes,
            ),
          );
        }
      }

      // -----------------------------------------------------------------------
      // 3. SATURDAY SCHOOL ALLOCATIONS (Weeks 1..9)
      // -----------------------------------------------------------------------
      final satPool = byCategory[AssessmentCategory.saturdaySchool] ?? const [];
      if (satPool.isNotEmpty) {
        final satDepts =
            (byCatDept[AssessmentCategory.saturdaySchool]?.keys.toList() ?? []);
        final scheduledDate = DateGuardrail.scheduledDateFor(
          termStartDate: config.termStartDate,
          weekNumber: week,
          dayOfWeek: 'Saturday',
        );
        final usedSatToday = <String>{};
        final slotCount = satDepts.length.clamp(1, activeOfficers.length);
        for (var sIdx = 0; sIdx < slotCount; sIdx++) {
          final officer =
              activeOfficers[(week * 2 + sIdx) % activeOfficers.length];
          final dept = satDepts.isEmpty
              ? 'PRIMARY SCHOOL'
              : satDepts[sIdx % satDepts.length];
          final quota = officer.dutyMode == DutyMode.controlRoom ? 7 : 6;
          final codes = _pickBalancedTeacherCodes(
            category: AssessmentCategory.saturdaySchool,
            department: dept,
            quota: quota,
            byCatDept: byCatDept,
            byCategory: byCategory,
            teacherAssignCount: teacherAssignCount,
            usedTeachersToday: usedSatToday,
          );
          slots.add(
            AllocationSlot(
              id: _uuid.v4(),
              termTitle: config.termTitle,
              weekNumber: week,
              dayOfWeek: 'Saturday',
              scheduledDate: scheduledDate,
              category: AssessmentCategory.saturdaySchool,
              positionLabel: dept.contains('PRIMARY')
                  ? 'SATURDAY PRI'
                  : 'SATURDAY SEC',
              dutyMode: officer.dutyMode,
              officerId: officer.id,
              officerName: officer.fullName,
              department: dept,
              staffCodes: codes,
            ),
          );
        }
      }
    }

    return slots;
  }

  static List<String> _pickBalancedTeacherCodes({
    required AssessmentCategory category,
    required String department,
    required int quota,
    required Map<AssessmentCategory, Map<String, List<TeacherProfile>>> byCatDept,
    required Map<AssessmentCategory, List<TeacherProfile>> byCategory,
    required Map<String, int> teacherAssignCount,
    required Set<String> usedTeachersToday,
  }) {
    final deptTeachers =
        List<TeacherProfile>.from(byCatDept[category]?[department] ?? const []);
    final catTeachers =
        List<TeacherProfile>.from(byCategory[category] ?? const []);

    int cmpTeacher(TeacherProfile a, TeacherProfile b) {
      final usedA = usedTeachersToday.contains(a.code) ? 1 : 0;
      final usedB = usedTeachersToday.contains(b.code) ? 1 : 0;
      if (usedA != usedB) return usedA.compareTo(usedB);
      final cA = teacherAssignCount[a.code] ?? 0;
      final cB = teacherAssignCount[b.code] ?? 0;
      if (cA != cB) return cA.compareTo(cB);
      return a.code.compareTo(b.code);
    }

    deptTeachers.sort(cmpTeacher);
    catTeachers.sort(cmpTeacher);

    final picked = <String>[];
    final pickedSet = <String>{};

    // First pick from the target department (unassigned today first)
    for (final t in deptTeachers) {
      if (picked.length >= quota) break;
      if (!usedTeachersToday.contains(t.code) && pickedSet.add(t.code)) {
        picked.add(t.code);
      }
    }

    // Top up from the same program (e.g. if a department has < quota teachers)
    for (final t in catTeachers) {
      if (picked.length >= quota) break;
      if (!usedTeachersToday.contains(t.code) && pickedSet.add(t.code)) {
        picked.add(t.code);
      }
    }

    // Fallback if all teachers in program were already used today (very small roster)
    for (final t in [...deptTeachers, ...catTeachers]) {
      if (picked.length >= quota) break;
      if (pickedSet.add(t.code)) {
        picked.add(t.code);
      }
    }

    for (final code in picked) {
      usedTeachersToday.add(code);
      teacherAssignCount[code] = (teacherAssignCount[code] ?? 0) + 1;
    }

    return picked;
  }

  static String _positionLabelFor({
    required AssessmentCategory category,
    required String department,
    required DutyMode dutyMode,
  }) {
    final isControl = dutyMode == DutyMode.controlRoom;
    if (category == AssessmentCategory.nurseryPrimary) {
      if (department.contains('NURSERY')) {
        return isControl ? 'NURSERY CONT.ROOM/PHYSICAL' : 'CLASSROOM (NURSERY)';
      }
      return isControl ? 'PRIMARY CONT.ROOM' : 'CLASSROOM (PRI)';
    }
    if (category == AssessmentCategory.secondary) {
      if (isControl) {
        return department.contains('PHYSICAL') || department.contains('PRINCIPAL')
            ? 'SNR SEC. CONT.ROOM'
            : 'JNR SEC. CONT.ROOM';
      }
      return 'CLASSROOM (SEC)';
    }
    return isControl ? 'CONT.ROOM' : 'CLASSROOM';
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
    for (var i = 1; i <= 24; i++) {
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
    for (var i = 1; i <= 40; i++) {
      final code = 'SEC-${i.toString().padLeft(2, '0')}';
      pool.add(TeacherProfile(
        id: code,
        code: code,
        name: code,
        category: AssessmentCategory.secondary,
        department: secDepts[i % secDepts.length],
      ));
    }
    for (var i = 1; i <= 12; i++) {
      final code = 'NIG-${i.toString().padLeft(2, '0')}';
      pool.add(TeacherProfile(
        id: code,
        code: code,
        name: code,
        category: AssessmentCategory.nightSchool,
        department: i.isOdd ? 'MALE STUDENT TUTOR' : 'FEMALE STUDENTS TUTORS',
      ));
    }
    for (var i = 1; i <= 12; i++) {
      final code = 'SAT-${i.toString().padLeft(2, '0')}';
      pool.add(TeacherProfile(
        id: code,
        code: code,
        name: code,
        category: AssessmentCategory.saturdaySchool,
        department: i <= 6 ? 'PRIMARY SCHOOL' : 'SECONDARY SCHOOL',
      ));
    }
    return pool;
  }
}
