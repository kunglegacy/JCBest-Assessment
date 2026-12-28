import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/main.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/services/daily_sheet_service.dart';
import 'package:jc_appraisal_app/services/notification_schedule_engine.dart';
import 'package:jc_appraisal_app/state/appraisal_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

UserProfile _admin() => UserProfile(
      id: 'adm-1',
      email: 'admin@jcbest.edu.ng',
      fullName: 'OKEKE IFEANYI',
      role: UserRole.superAdmin,
      dutyMode: DutyMode.controlRoom,
      status: AccountStatus.active,
      createdAt: DateTime(2026, 9, 1),
    );

UserProfile _officer() => UserProfile(
      id: 'off-1',
      email: 'chiamaka@jcbest.edu.ng',
      fullName: 'CHIAMAKA OBI',
      role: UserRole.directorate,
      dutyMode: DutyMode.classAssessment,
      status: AccountStatus.active,
      createdAt: DateTime(2026, 9, 1),
    );

List<StaffMember> _staff() => const [
      StaffMember(
        id: 'st-1',
        staffCode: 'PRI-01',
        name: 'ORYA EMMANUEL',
        department: 'Academic',
        staffGroup: 'Languages',
        schoolSection: 'JUNIOR_PRIMARY',
      ),
      StaffMember(
        id: 'st-2',
        staffCode: 'SEC-07',
        nightCode: '1B',
        name: 'OSAKWE MATHIAS',
        department: 'Academic',
        staffGroup: 'Physical Sciences',
        schoolSection: 'SENIOR_SECONDARY',
      ),
    ];

Map<int, List<double>> _scores(double v) => {
      for (var p = 0; p < DailySheetService.subParamRows.length; p++)
        p: List<double>.filled(DailySheetService.subParamRows[p].length, v),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final config = AppraisalConfig(
    termTitle: 'FIRST TERM 2026/2027',
    termStartDate: DateTime(2026, 9, 14),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Device Notification Rules & Deep Links', () {
    test(
      'Enforces exact Weekday 1:00 PM / 4:30 PM, Night 9:30 PM, Saturday 3:30 PM, Review, Unlock, and Sunday Digest schedules',
      () {
        final admin = _admin();
        final officer = _officer();
        final monDate = DateTime(2026, 9, 21); // Week 2 Monday
        final thuDate = DateTime(2026, 9, 24); // Week 2 Thursday
        final satDate = DateTime(2026, 9, 26); // Week 2 Saturday
        final sunDate = DateTime(2026, 9, 27); // Week 2 Sunday

        final slots = [
          AllocationSlot(
            id: 'slot-wk2-mon',
            termTitle: config.termTitle,
            weekNumber: 2,
            dayOfWeek: 'Monday',
            scheduledDate: monDate,
            category: AssessmentCategory.nurseryPrimary,
            positionLabel: 'CLASSROOM',
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: 'Languages',
            staffCodes: const ['PRI-01'],
          ),
          AllocationSlot(
            id: 'slot-wk2-night',
            termTitle: config.termTitle,
            weekNumber: 2,
            dayOfWeek: 'Night',
            scheduledDate: thuDate,
            category: AssessmentCategory.nightSchool,
            positionLabel: 'NIGHT',
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: 'Physical Sciences',
            staffCodes: const ['1B'],
          ),
          AllocationSlot(
            id: 'slot-wk2-sat',
            termTitle: config.termTitle,
            weekNumber: 2,
            dayOfWeek: 'Saturday',
            scheduledDate: satDate,
            category: AssessmentCategory.saturdaySchool,
            positionLabel: 'SATURDAY',
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: 'Physical Sciences',
            staffCodes: const ['SEC-07'],
          ),
        ];

        // 1. Weekday 11:00 AM: no reminder yet
        expect(
          NotificationScheduleEngine.evaluateDueNotifications(
            user: officer,
            config: config,
            allocations: slots,
            submissions: const [],
            pendingReviews: const [],
            staffRegistry: _staff(),
            mercyUnlocks: const [],
            now: DateTime(2026, 9, 21, 11, 0),
          ).where((e) => e.key.contains('warn')),
          isEmpty,
        );

        // 2. Weekday 1:05 PM: officer gets unassessed reminder
        final off1pm = NotificationScheduleEngine.evaluateDueNotifications(
          user: officer,
          config: config,
          allocations: slots,
          submissions: const [],
          pendingReviews: const [],
          staffRegistry: _staff(),
          mercyUnlocks: const [],
          now: DateTime(2026, 9, 21, 13, 5),
        );
        expect(off1pm.any((e) => e.title.contains('1:00 PM') && e.body.contains('ORYA EMMANUEL') && e.route.startsWith('jc://officer/assess')), isTrue);

        // Admin does NOT get weekday missed before 4:30 PM
        expect(
          NotificationScheduleEngine.evaluateDueNotifications(
            user: admin,
            config: config,
            allocations: slots,
            submissions: const [],
            pendingReviews: const [],
            staffRegistry: _staff(),
            mercyUnlocks: const [],
            now: DateTime(2026, 9, 21, 16, 15),
          ).where((e) => e.key.contains('admin_missed')),
          isEmpty,
        );

        // 3. Weekday 4:30 PM: BOTH Officer and Admin receive weekday missed alerts linking to exact destinations
        final off430 = NotificationScheduleEngine.evaluateDueNotifications(
          user: officer,
          config: config,
          allocations: slots,
          submissions: const [],
          pendingReviews: const [],
          staffRegistry: _staff(),
          mercyUnlocks: const [],
          now: DateTime(2026, 9, 21, 16, 30),
        );
        expect(off430.any((e) => e.title.contains('4:30 PM') && e.body.contains('ORYA EMMANUEL')), isTrue);

        final adm430 = NotificationScheduleEngine.evaluateDueNotifications(
          user: admin,
          config: config,
          allocations: slots,
          submissions: const [],
          pendingReviews: const [],
          staffRegistry: _staff(),
          mercyUnlocks: const [],
          now: DateTime(2026, 9, 21, 16, 30),
        );
        final missedEv = adm430.firstWhere((e) => e.key.contains('admin_missed_weekday'));
        expect(missedEv.body, contains('CHIAMAKA OBI'));
        expect(missedEv.route, equals('jc://admin/missed?type=weekday&date=2026-09-21'));

        // 4. Night class 9:30 PM only (no Night reminder at 1:00 PM)
        expect(
          NotificationScheduleEngine.evaluateDueNotifications(
            user: officer,
            config: config,
            allocations: slots,
            submissions: const [],
            pendingReviews: const [],
            staffRegistry: _staff(),
            mercyUnlocks: const [],
            now: DateTime(2026, 9, 24, 13, 5),
          ).where((e) => e.route.contains('night')),
          isEmpty,
        );
        final offNight = NotificationScheduleEngine.evaluateDueNotifications(
          user: officer,
          config: config,
          allocations: slots,
          submissions: const [],
          pendingReviews: const [],
          staffRegistry: _staff(),
          mercyUnlocks: const [],
          now: DateTime(2026, 9, 24, 21, 30),
        );
        expect(offNight.any((e) => e.title.contains('Night Class') && e.route.contains('category=night')), isTrue);
        final admNight = NotificationScheduleEngine.evaluateDueNotifications(
          user: admin,
          config: config,
          allocations: slots,
          submissions: const [],
          pendingReviews: const [],
          staffRegistry: _staff(),
          mercyUnlocks: const [],
          now: DateTime(2026, 9, 24, 21, 30),
        );
        expect(admNight.any((e) => e.route == 'jc://admin/missed?type=night&date=2026-09-24'), isTrue);

        // 5. Saturday 3:30 PM only
        final offSat = NotificationScheduleEngine.evaluateDueNotifications(
          user: officer,
          config: config,
          allocations: slots,
          submissions: const [],
          pendingReviews: const [],
          staffRegistry: _staff(),
          mercyUnlocks: const [],
          now: DateTime(2026, 9, 26, 15, 30),
        );
        expect(offSat.any((e) => e.title.contains('Saturday') && e.route.contains('category=saturday')), isTrue);
        final admSat = NotificationScheduleEngine.evaluateDueNotifications(
          user: admin,
          config: config,
          allocations: slots,
          submissions: const [],
          pendingReviews: const [],
          staffRegistry: _staff(),
          mercyUnlocks: const [],
          now: DateTime(2026, 9, 26, 15, 30),
        );
        expect(admSat.any((e) => e.route == 'jc://admin/missed?type=saturday&date=2026-09-26'), isTrue);

        // 6. Pending Review + Mercy Unlock + Sunday Weekly Digest
        final subs = [
          AssessmentSubmission(
            id: 's-top',
            teacherId: 'st-1',
            teacherCode: 'PRI-01',
            matchedTeacherName: 'ORYA EMMANUEL',
            officerId: officer.id,
            officerName: officer.fullName,
            category: AssessmentCategory.nurseryPrimary,
            weekNumber: 2,
            cycleNumber: 1,
            dayOfWeek: 'Monday',
            date: monDate,
            subScores: _scores(4.0),
            termTitle: config.termTitle,
          ),
          AssessmentSubmission(
            id: 's-low',
            teacherId: 'st-2',
            teacherCode: 'SEC-07',
            matchedTeacherName: 'OSAKWE MATHIAS',
            officerId: officer.id,
            officerName: officer.fullName,
            category: AssessmentCategory.saturdaySchool,
            weekNumber: 2,
            cycleNumber: 1,
            dayOfWeek: 'Saturday',
            date: satDate,
            subScores: _scores(2.0),
            termTitle: config.termTitle,
          ),
        ];

        final reviewItem = AssessmentSubmission(
          id: 'rev_manual_1',
          teacherId: 'manual_t',
          enteredTeacherName: 'Emmauel (23)',
          officerId: officer.id,
          officerName: officer.fullName,
          category: AssessmentCategory.secondary,
          weekNumber: 2,
          cycleNumber: 1,
          dayOfWeek: 'Monday',
          date: monDate,
          subScores: _scores(3.0),
          isDraft: true,
          assessmentContext: AssessmentSubmission.contextManualReviewPending,
        );

        final admSunday = NotificationScheduleEngine.evaluateDueNotifications(
          user: admin,
          config: config,
          allocations: slots,
          submissions: subs,
          pendingReviews: [reviewItem],
          staffRegistry: _staff(),
          mercyUnlocks: const [],
          now: sunDate,
        );
        expect(admSunday.any((e) => e.route == 'jc://admin/review'), isTrue);
        final digest = admSunday.firstWhere((e) => e.route.startsWith('jc://admin/appraisal'));
        expect(digest.body, contains('ORYA EMMANUEL'));
        expect(digest.body, contains('OSAKWE MATHIAS'));

        final unlock = AssessmentMercyUnlock(
          id: 'u-1',
          termId: config.termTitle,
          weekNumber: 2,
          assessmentDate: monDate,
          scheduleType: 'weekday',
          officerId: officer.id,
          teacherCode: 'PRI-01',
          unlockedByAdminId: admin.id,
          unlockedAt: DateTime(2026, 9, 22, 9, 0),
          expiresAt: DateTime(2026, 9, 24, 9, 0),
        );
        final offUnlock = NotificationScheduleEngine.evaluateDueNotifications(
          user: officer,
          config: config,
          allocations: slots,
          submissions: const [],
          pendingReviews: const [],
          staffRegistry: _staff(),
          mercyUnlocks: [unlock],
          now: DateTime(2026, 9, 22, 10, 0),
        );
        final unlockEv = offUnlock.firstWhere((e) => e.key.contains('off_unlock_'));
        expect(unlockEv.body, contains('48 hours'));
        expect(unlockEv.route, contains('code=PRI-01'));
      },
    );

    test(
      'AppraisalStore detects newly split/moved code assigned to officer and emits Code Added notification',
      () async {
        final officer = _officer();
        final slotBefore = AllocationSlot(
          id: 'slot-1',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Monday',
          scheduledDate: DateTime(2026, 9, 21),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'Languages',
          staffCodes: const ['PRI-01'],
        );
        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(
            user: officer,
            config: config,
            staff: _staff(),
            allocations: [slotBefore],
          );
        store.seedKnownOfficerAllocationsBaseline([slotBefore]);

        // Admin moves/splits SEC-07 into officer's list
        final slotAfter = AllocationSlot(
          id: 'slot-1',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Monday',
          scheduledDate: DateTime(2026, 9, 21),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'Languages',
          staffCodes: const ['PRI-01', 'SEC-07'],
        );
        await store.applyImportedAllocations([slotAfter]);
        final fired = await store.evaluateNotificationsNow(
          now: DateTime(2026, 9, 21, 9, 0),
          dispatchToOs: false,
        );
        expect(
          fired.any(
            (e) =>
                e.body.contains('Code SEC-07') &&
                e.body.contains('was added to your') &&
                e.route.contains('code=SEC-07'),
          ),
          isTrue,
        );
      },
    );

    test(
      'Holds notifications while offline and pushes due + catch-up notifications immediately when user comes online',
      () async {
        final officer = _officer();
        final monDate = DateTime(2026, 9, 21); // Week 2 Monday
        final tueDate = DateTime(2026, 9, 22); // Week 2 Tuesday
        final monSlot = AllocationSlot(
          id: 'slot-off-mon',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Monday',
          scheduledDate: monDate,
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'Languages',
          staffCodes: const ['PRI-01'],
        );
        final tueSlot = AllocationSlot(
          id: 'slot-off-tue',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Tuesday',
          scheduledDate: tueDate,
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'Languages',
          staffCodes: const ['SEC-07'],
        );

        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(
            user: officer,
            config: config,
            staff: _staff(),
            allocations: [monSlot, tueSlot],
            online: true,
          );
        // Sync baseline at Monday morning 9 AM (nothing due yet)
        final initial = await store.evaluateNotificationsNow(
          now: DateTime(2026, 9, 21, 9, 0),
          dispatchToOs: false,
        );
        expect(initial, isEmpty);

        // User goes offline before Monday 4:30 PM cutoff
        await store.setOnlineStatusForTest(false);
        final whileOffline = await store.evaluateNotificationsNow(
          now: DateTime(2026, 9, 21, 17, 0),
          dispatchToOs: false,
        );
        expect(whileOffline, isEmpty);

        // User comes back online on Tuesday at 1:15 PM -> gets BOTH Monday missed catch-up AND Tuesday 1 PM reminder!
        final onReconnect = await store.setOnlineStatusForTest(
          true,
          now: DateTime(2026, 9, 22, 13, 15),
        );
        expect(
          onReconnect.any((e) => e.key.contains('off_missed_weekday') && e.route.contains('2026-09-21')),
          isTrue,
        );
        expect(
          onReconnect.any((e) => e.key.contains('off_warn_weekday') && e.route.contains('2026-09-22')),
          isTrue,
        );
      },
    );

    testWidgets(
      'Deep links navigate Admin to Review / Missed Detail / Appraisal directly',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final admin = _admin();
        final reviewItem = AssessmentSubmission(
          id: 'rev_link_1',
          teacherId: 'manual_t',
          enteredTeacherName: 'Emmauel (23)',
          officerId: 'off-1',
          officerName: 'CHIAMAKA OBI',
          category: AssessmentCategory.secondary,
          weekNumber: 2,
          cycleNumber: 1,
          dayOfWeek: 'Monday',
          date: DateTime(2026, 9, 21),
          classRoom: 'SSS 2A',
          subject: 'Mathematics',
          subScores: _scores(3.0),
          isDraft: true,
          assessmentContext: AssessmentSubmission.contextManualReviewPending,
        );

        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(
            user: admin,
            config: config,
            staff: _staff(),
            pendingReviews: [reviewItem],
          );

        // 1. Deep link -> Admin Review
        await tester.pumpWidget(
          JcAppraisalApp(
            store: store,
            initialNotificationRoute: 'jc://admin/review',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('Manual Teacher Review'), findsOneWidget);
        expect(find.text('Emmauel (23)'), findsOneWidget);

        // 2. Deep link -> Admin Missed Details
        final missedSlot = AllocationSlot(
          id: 'm-1',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Monday',
          scheduledDate: DateTime(2026, 9, 21),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM',
          dutyMode: DutyMode.classAssessment,
          officerId: 'off-1',
          officerName: 'CHIAMAKA OBI',
          department: 'Languages',
          staffCodes: const ['PRI-01'],
        );
        store.seedTestSession(
          user: admin,
          config: config,
          staff: _staff(),
          allocations: [missedSlot],
        );

        await tester.pumpWidget(
          JcAppraisalApp(
            key: const ValueKey('missed_link_test'),
            store: store,
            initialNotificationRoute:
                'jc://admin/missed?type=weekday&date=2026-09-21',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.textContaining('Missed Assessments Detail'), findsOneWidget);
        expect(find.textContaining('ORYA EMMANUEL (PRI-01)'), findsOneWidget);
      },
    );
  });
}
