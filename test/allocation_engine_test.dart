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
        fullName: 'OFFICER_${i + 1}',
        role: UserRole.directorate,
        dutyMode: i.isEven ? DutyMode.controlRoom : DutyMode.classAssessment,
        status: AccountStatus.active,
        createdAt: DateTime(2026, 9, 1),
      ),
  ];
}

void main() {
  const config = AppraisalConfig();

  test('Generates full 9-week plan with Control Room vs Class quotas and NUR-PRI > SEC weighting', () {
    final officers = _buildOfficers(8);
    final slots = AllocationEngine.generateNineWeekPlan(
      officers: officers,
      teachers: kSeedTeachers,
      config: config,
    );

    // Covers Weeks 1..9 completely
    final weeksPresent = slots.map((s) => s.weekNumber).toSet();
    expect(weeksPresent, {1, 2, 3, 4, 5, 6, 7, 8, 9});

    // Never assigns suspended or admin users
    expect(slots.any((s) => s.officerName == 'SUSPENDED OFFICER'), isFalse);
    expect(slots.any((s) => s.officerName == 'HEAD OF ASSESSMENT'), isFalse);

    // Control Room gets 7-8 codes/day, Class Assessment gets 5-6 codes/day on weekdays
    final weekdaySlots = slots
        .where(
          (s) =>
              s.category == AssessmentCategory.nurseryPrimary ||
              s.category == AssessmentCategory.secondary,
        )
        .toList();
    for (final s in weekdaySlots) {
      if (s.dutyMode == DutyMode.controlRoom) {
        expect(s.staffCodes.length, inInclusiveRange(7, 8));
      } else {
        expect(s.staffCodes.length, inInclusiveRange(5, 6));
      }
    }

    // NUR-PRI receives more allocations than SEC
    final nurPriCount = slots
        .where((s) => s.category == AssessmentCategory.nurseryPrimary)
        .length;
    final secCount =
        slots.where((s) => s.category == AssessmentCategory.secondary).length;
    final nightCount =
        slots.where((s) => s.category == AssessmentCategory.nightSchool).length;
    final satCount = slots
        .where((s) => s.category == AssessmentCategory.saturdaySchool)
        .length;

    expect(nurPriCount, greaterThan(secCount));
    expect(nightCount, equals(9 * 4)); // 4 nights/week * 9 weeks
    expect(satCount, equals(9 * 2)); // 2 Saturday slots/week * 9 weeks
  });

  test('Department rotation fairness: officers assess multiple departments without consecutive lock-in', () {
    final officers = _buildOfficers(6);
    final slots = AllocationEngine.generateNineWeekPlan(
      officers: officers,
      teachers: kSeedTeachers,
      config: config,
    );

    for (var i = 0; i < 6; i++) {
      final officerSlots = slots
          .where(
            (s) =>
                s.officerId == 'dir-$i' &&
                (s.category == AssessmentCategory.nurseryPrimary ||
                    s.category == AssessmentCategory.secondary),
          )
          .toList()
        ..sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));

      final distinctDepts = officerSlots.map((s) => s.department).toSet();
      // Every officer rotates across at least 6 distinct departments over 9 weeks
      expect(distinctDepts.length, greaterThanOrEqualTo(6));

      // No officer is stuck on the exact same department back-to-back
      for (var j = 1; j < officerSlots.length; j++) {
        expect(
          officerSlots[j].department,
          isNot(equals(officerSlots[j - 1].department)),
        );
      }
    }
  });

  test('Dynamic balancing adjusts smoothly for N = 3 and N = 18 active officers', () {
    for (final n in [3, 18]) {
      final slots = AllocationEngine.generateNineWeekPlan(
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
      // 9 weeks * 5 weekdays * N officers
      expect(weekdaySlots.length, equals(45 * n));

      final nurPri = weekdaySlots
          .where((s) => s.category == AssessmentCategory.nurseryPrimary)
          .length;
      final sec = weekdaySlots
          .where((s) => s.category == AssessmentCategory.secondary)
          .length;
      expect(nurPri, greaterThan(sec));
    }
  });
}
