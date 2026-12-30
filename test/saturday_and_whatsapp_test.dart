import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/services/allocation_engine.dart';
import 'package:jc_appraisal_app/services/allocation_whatsapp_service.dart';

void main() {
  group('Saturday Teacher Filtering', () {
    final officers = [
      for (var i = 1; i <= 6; i++)
        UserProfile(
          id: 'off-$i',
          email: 'off$i@school.test',
          fullName: 'OFFICER $i',
          role: UserRole.directorate,
          dutyMode: DutyMode.classAssessment,
          status: AccountStatus.active,
          createdAt: DateTime(2026, 1, 1),
          isResident: i <= 2,
          isLeadership: false,
        ),
    ];

    final teachers = [
      for (var i = 1; i <= 10; i++)
        TeacherProfile(
          id: 't-$i',
          code: '$i',
          name: 'TEACHER $i',
          category: AssessmentCategory.secondary,
          department: 'PHYSICAL SCIENCES',
        ),
    ];

    const cfg = AppraisalConfig(
      totalWeeks: 4,
      saturdayStartWeek: 2,
      saturdayEndWeek: 3,
      saturdayAllWeeks: {},
    );

    test('Allocates ONLY teachers flagged isSaturdayTeacher = true on Saturday', () {
      final staff = [
        for (var i = 1; i <= 10; i++)
          StaffMember(
            id: 't-$i',
            staffCode: '$i',
            name: 'TEACHER $i',
            department: 'Academic',
            staffGroup: 'Physical Sciences',
            schoolSection: 'SENIOR_SECONDARY',
            active: true,
            isAssessableTeacher: true,
            isSaturdayTeacher: i == 2 || i == 5 || i == 8,
          ),
      ];

      final res = AllocationEngine.generateTermPlan(
        profiles: officers,
        teachers: teachers,
        staffRegistry: staff,
        appConfig: cfg,
      );

      final satCodes = res.saturdaySchedule
          .expand((s) => s.staffCodes)
          .toSet();
      expect(satCodes, equals({'2', '5', '8'}));
    });

    test('Skips Saturday teacher rows and warns when none are flagged', () {
      final staff = [
        for (var i = 1; i <= 10; i++)
          StaffMember(
            id: 't-$i',
            staffCode: '$i',
            name: 'TEACHER $i',
            department: 'Academic',
            staffGroup: 'Physical Sciences',
            schoolSection: 'SENIOR_SECONDARY',
            active: true,
            isAssessableTeacher: true,
            isSaturdayTeacher: false,
          ),
      ];

      final res = AllocationEngine.generateTermPlan(
        profiles: officers,
        teachers: teachers,
        staffRegistry: staff,
        appConfig: cfg,
      );

      expect(res.saturdaySchedule, isEmpty);
      expect(
        res.warnings.any((w) => w.toLowerCase().contains('saturday')),
        isTrue,
      );
    });
  });

  group('AllocationWhatsAppService', () {
    final schedDate = DateTime(2026, 12, 30);

    test('isEarlyNotice switches strictly at 7:00 AM on the assessment day', () {
      expect(
        AllocationWhatsAppService.isEarlyNotice(
          scheduledDate: schedDate,
          now: DateTime(2026, 12, 29, 23, 59),
        ),
        isTrue,
      );
      expect(
        AllocationWhatsAppService.isEarlyNotice(
          scheduledDate: schedDate,
          now: DateTime(2026, 12, 30, 6, 59),
        ),
        isTrue,
      );
      expect(
        AllocationWhatsAppService.isEarlyNotice(
          scheduledDate: schedDate,
          now: DateTime(2026, 12, 30, 7, 0),
        ),
        isFalse,
      );
      expect(
        AllocationWhatsAppService.isEarlyNotice(
          scheduledDate: schedDate,
          now: DateTime(2026, 12, 31, 9, 0),
        ),
        isFalse,
      );
    });

    test('buildSplitMessage adapts wording for early vs day-of notice', () {
      final slot = AllocationSlot(
        id: 's1',
        termTitle: 'First Term',
        weekNumber: 2,
        dayOfWeek: 'Wednesday',
        scheduledDate: schedDate,
        category: AssessmentCategory.secondary,
        positionLabel: 'CLASSROOM (SEC)',
        dutyMode: DutyMode.classAssessment,
        officerName: 'CHISOM',
        department: 'PHYSICAL SCIENCES',
        staffCodes: const ['12', '15'],
      );

      final earlyMsg = AllocationWhatsAppService.buildSplitMessage(
        sourceSlot: slot,
        assignmentsByOfficer: const {'GIFT': ['12'], 'FAITH': ['15']},
        teacherNameByCode: const {'12': 'Mr John', '15': 'Mrs Ada'},
        now: DateTime(2026, 12, 30, 6, 30),
      );
      expect(earlyMsg, contains('*GIFT*'));
      expect(earlyMsg, contains('12 (Mr John)'));
      expect(earlyMsg, contains('upload all assessments you have already completed'));
      expect(earlyMsg, isNot(contains('assessment for this day')));

      final dayOfMsg = AllocationWhatsAppService.buildSplitMessage(
        sourceSlot: slot,
        assignmentsByOfficer: const {'GIFT': ['12'], 'FAITH': ['15']},
        teacherNameByCode: const {'12': 'Mr John', '15': 'Mrs Ada'},
        now: DateTime(2026, 12, 30, 8, 15),
      );
      expect(dayOfMsg, contains('assessment for this day'));
      expect(dayOfMsg, contains('download the new updated assessment sheet'));
    });

    test('buildMoveMessage adapts wording for early vs day-of notice', () {
      final earlyMsg = AllocationWhatsAppService.buildMoveMessage(
        recipientOfficerName: 'FAITH JOHNSON',
        code: '12',
        teacherName: 'Mr John',
        weekNumber: 2,
        dayOfWeek: 'Wednesday',
        scheduledDate: schedDate,
        positionLabel: 'CLASSROOM (SEC)',
        now: DateTime(2026, 12, 29, 18, 0),
      );
      expect(earlyMsg, contains('FAITH JOHNSON'));
      expect(earlyMsg, contains('*12* (Mr John)'));
      expect(earlyMsg, contains('upload any assessments you have already completed'));
      expect(earlyMsg, isNot(contains('assessment for this day')));

      final dayOfMsg = AllocationWhatsAppService.buildMoveMessage(
        recipientOfficerName: 'FAITH JOHNSON',
        code: '12',
        teacherName: 'Mr John',
        weekNumber: 2,
        dayOfWeek: 'Wednesday',
        scheduledDate: schedDate,
        positionLabel: 'CLASSROOM (SEC)',
        now: DateTime(2026, 12, 30, 9, 0),
      );
      expect(dayOfMsg, contains('assessment for this day'));
      expect(dayOfMsg, contains('download the new updated assessment sheet'));
    });
  });
}
