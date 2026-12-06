import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/data/school_roster.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/services/allocation_engine.dart';

List<UserProfile> _buildOfficers(int count) {
  return [
    UserProfile(
      id: 'admin-0',
      email: 'head@jcbest.edu.ng',
      fullName: 'HEAD OF ASSESSMENT',
      role: UserRole.admin,
      dutyMode: DutyMode.controlRoom,
      status: AccountStatus.active,
      createdAt: DateTime(2026, 9, 1),
    ),
    UserProfile(
      id: 'dir-suspended',
      email: 'suspended@jcbest.edu.ng',
      fullName: 'SUSPENDED OFFICER',
      role: UserRole.directorate,
      dutyMode: DutyMode.classAssessment,
      status: AccountStatus.suspended,
      createdAt: DateTime(2026, 9, 1),
    ),
    for (var i = 0; i < count; i++)
      UserProfile(
        id: 'dir-$i',
        email: 'officer$i@jcbest.edu.ng',
        fullName: 'OFFICER_${(i + 1).toString().padLeft(2, '0')}',
        role: UserRole.directorate,
        dutyMode: i.isEven ? DutyMode.controlRoom : DutyMode.classAssessment,
        status: AccountStatus.active,
        createdAt: DateTime(2026, 9, 1),
      ),
  ];
}

void main() {
  const config = AppraisalConfig();

  test('Generates full 11-week plan matching official 19 weekday positions, 6 Saturday groups, and 8 Night rows', () {
    final officers = _buildOfficers(19);
    final slots = AllocationEngine.generateAllocationPlan(
      officers: officers,
      teachers: kSeedTeachers,
      config: config,
    );

    // Covers Weeks 1..11 completely
    final weeksPresent = slots.map((s) => s.weekNumber).toSet();
    expect(weeksPresent, {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11});

    // Never assigns suspended or admin users
    expect(slots.any((s) => s.officerName == 'SUSPENDED OFFICER'), isFalse);
    expect(slots.any((s) => s.officerName == 'HEAD OF ASSESSMENT'), isFalse);

    final weekdaySlots = slots
        .where(
          (s) =>
              s.category == AssessmentCategory.nurseryPrimary ||
              s.category == AssessmentCategory.secondary,
        )
        .toList();
    final satSlots = slots
        .where((s) => s.category == AssessmentCategory.saturdaySchool)
        .toList();
    final nightSlots = slots
        .where((s) => s.category == AssessmentCategory.nightSchool)
        .toList();

    // 11 weeks * 4 weekdays (Mon-Thu) * 19 official positions = 836 weekday slots
    expect(weekdaySlots.length, equals(11 * 4 * 19));
    // 11 weeks * 6 Saturday groups (4 SEC + 2 PRI) = 66 Saturday slots
    expect(satSlots.length, equals(11 * 6));
    // 11 weeks * 4 nights * 2 gender pools (Male + Female) = 88 Night slots
    expect(nightSlots.length, equals(11 * 8));

    // Verify exact official 19 position labels appear on Week 1 Monday
    final wk1Mon = weekdaySlots
        .where((s) => s.weekNumber == 1 && s.dayOfWeek == 'Monday')
        .toList();
    expect(wk1Mon.length, equals(19));
    expect(
      wk1Mon.map((s) => s.positionLabel).toList(),
      equals(
        AllocationEngine.kOfficialWeekdayPositions.map((p) => p.label).toList(),
      ),
    );

    // Every weekday teacher code in kSeedTeachers appears with zero duplicates on Week 1 Monday
    final expectedWeekdayCodes = kSeedTeachers
        .where(
          (t) =>
              t.category == AssessmentCategory.nurseryPrimary ||
              t.category == AssessmentCategory.secondary,
        )
        .map((t) => t.code.toUpperCase())
        .toSet();
    final assignedWk1MonCodes = <String>[];
    for (final s in wk1Mon) {
      assignedWk1MonCodes.addAll(s.staffCodes);
    }
    expect(assignedWk1MonCodes.toSet(), equals(expectedWeekdayCodes));
    expect(assignedWk1MonCodes.length, equals(expectedWeekdayCodes.length));

    // Zero same-day officer double-booking across all 11 weeks (Weekdays, Saturday, Night)
    final weekdayByDay = <String, Set<String>>{};
    for (final s in weekdaySlots) {
      final key = '${s.weekNumber}_${s.dayOfWeek}';
      final seen = weekdayByDay.putIfAbsent(key, () => <String>{});
      expect(
        seen.add(s.officerName),
        isTrue,
        reason: 'Double-booked ${s.officerName} on $key',
      );
    }

    final satByWeek = <int, Set<String>>{};
    for (final s in satSlots) {
      final seen = satByWeek.putIfAbsent(s.weekNumber, () => <String>{});
      expect(seen.add(s.officerName), isTrue);
    }

    final nightBySlot = <String, Set<String>>{};
    for (final s in nightSlots) {
      final key = '${s.weekNumber}_${s.positionLabel}';
      final seen = nightBySlot.putIfAbsent(key, () => <String>{});
      expect(seen.add(s.officerName), isTrue);
    }
  });

  test('Cyclic rotation fairness: officers rotate across multiple positions and both programs', () {
    final officers = _buildOfficers(19);
    final slots = AllocationEngine.generateAllocationPlan(
      officers: officers,
      teachers: kSeedTeachers,
      config: config,
    );

    for (var i = 0; i < 19; i++) {
      final officerSlots = slots
          .where(
            (s) =>
                s.officerId == 'dir-$i' &&
                (s.category == AssessmentCategory.nurseryPrimary ||
                    s.category == AssessmentCategory.secondary),
          )
          .toList();

      // Every officer works all 44 weekday assessment days
      expect(officerSlots.length, equals(44));
      // Every officer assesses both Nursery/Primary AND Secondary
      expect(
        officerSlots.any((s) => s.category == AssessmentCategory.nurseryPrimary),
        isTrue,
      );
      expect(
        officerSlots.any((s) => s.category == AssessmentCategory.secondary),
        isTrue,
      );
      // Every officer rotates across both Control Room and Classroom duties
      expect(
        officerSlots.any((s) => s.dutyMode == DutyMode.controlRoom),
        isTrue,
      );
      expect(
        officerSlots.any((s) => s.dutyMode == DutyMode.classAssessment),
        isTrue,
      );
    }
  });

  test('Dynamic balancing adjusts smoothly for N = 3, N = 8, and N = 22 active officers', () {
    for (final n in [3, 8, 22]) {
      final slots = AllocationEngine.generateAllocationPlan(
        officers: _buildOfficers(n),
        teachers: kSeedTeachers,
        config: config,
      );
      final weekdaySlots = slots
          .where(
            (s) =>
                s.category == AssessmentCategory.nurseryPrimary ||
                s.category == AssessmentCategory.secondary,
          )
          .toList();
      final expectedPerDay = n < 19 ? n : 19;
      expect(weekdaySlots.length, equals(11 * 4 * expectedPerDay));

      // Verify zero same-day double-booking for any N
      final seenByDay = <String, Set<String>>{};
      for (final s in weekdaySlots) {
        final k = '${s.weekNumber}_${s.dayOfWeek}';
        expect(seenByDay.putIfAbsent(k, () => <String>{}).add(s.officerName), isTrue);
      }
    }
  });
}
