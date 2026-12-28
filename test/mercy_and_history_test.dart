import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/data/school_roster.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/screens/admin_allocations_screen.dart';
import 'package:jc_appraisal_app/screens/admin_config_screen.dart';
import 'package:jc_appraisal_app/screens/assess_screen.dart';
import 'package:jc_appraisal_app/screens/history_screen.dart';
import 'package:jc_appraisal_app/services/daily_sheet_service.dart';
import 'package:jc_appraisal_app/services/ooxml_template_engine.dart';
import 'package:jc_appraisal_app/state/appraisal_store.dart';
import 'package:jc_appraisal_app/utils/duration_formatter.dart';
import 'package:jc_appraisal_app/widgets/glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _readDailyTemplate() {
  return File('lib/TEMPLATE/JCBest_Daily_Assessment_Template.xlsx')
      .readAsBytesSync();
}

UserProfile _adminUser() => UserProfile(
      id: 'admin-1',
      email: 'head@jcbest.edu.ng',
      fullName: 'HEAD OF ASSESSMENT',
      role: UserRole.superAdmin,
      dutyMode: DutyMode.controlRoom,
      status: AccountStatus.active,
      isOwner: true,
      createdAt: DateTime(2026, 9, 1),
    );

UserProfile _officerUser() => UserProfile(
      id: 'off-ifeanyi',
      email: 'ifeanyi@jcbest.edu.ng',
      fullName: 'IFEANYI OKEKE',
      role: UserRole.directorate,
      dutyMode: DutyMode.classAssessment,
      status: AccountStatus.active,
      isResident: true,
      createdAt: DateTime(2026, 9, 1),
    );

AssessmentSubmission _makeSub({
  required String id,
  required UserProfile officer,
  required TeacherProfile teacher,
  required int week,
  required String dayOfWeek,
  required DateTime date,
  AssessmentCategory category = AssessmentCategory.nurseryPrimary,
  int durationSeconds = 120,
}) {
  return AssessmentSubmission(
    id: id,
    teacherId: teacher.id,
    canonicalTeacherKey: teacher.id,
    teacherCode: teacher.code,
    enteredTeacherName: teacher.name,
    matchedTeacherName: teacher.name,
    teacherNameSnapshot: teacher.name,
    teacherCodeSnapshot: teacher.code,
    department: teacher.department,
    officerId: officer.id,
    officerName: officer.fullName,
    category: category,
    weekNumber: week,
    cycleNumber: week <= 5 ? 1 : 2,
    dayOfWeek: dayOfWeek,
    date: date,
    classRoom: 'Basic 3B',
    subject: 'English Language',
    durationSeconds: durationSeconds,
    subScores: {
      for (var p = 0; p < DailySheetService.subParamRows.length; p++)
        p: List<double>.filled(DailySheetService.subParamRows[p].length, 3.5),
    },
    termTitle: 'FIRST TERM 2026/2027',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('History Day Filter, Config Cleanup & Mercy Unlock System', () {
    testWidgets(
      'Checklist 1: History Week selection auto-reveals Day selector & updates summary counters',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final officer = _officerUser();
        final t1 = kSeedTeachers[0];
        final t2 = kSeedTeachers[1];
        final t3 = kSeedTeachers[2];
        final t4 = kSeedTeachers[3];

        final subs = [
          _makeSub(
            id: 'wk1-mon',
            officer: officer,
            teacher: t1,
            week: 1,
            dayOfWeek: 'Monday',
            date: DateTime(2026, 9, 14),
            durationSeconds: 60,
          ),
          _makeSub(
            id: 'wk1-tue-day',
            officer: officer,
            teacher: t2,
            week: 1,
            dayOfWeek: 'Tuesday',
            date: DateTime(2026, 9, 15),
            durationSeconds: 180,
          ),
          _makeSub(
            id: 'wk1-tue-night',
            officer: officer,
            teacher: t3,
            week: 1,
            dayOfWeek: 'Tuesday',
            date: DateTime(2026, 9, 15),
            category: AssessmentCategory.nightSchool,
            durationSeconds: 120,
          ),
          _makeSub(
            id: 'wk2-mon',
            officer: officer,
            teacher: t4,
            week: 2,
            dayOfWeek: 'Monday',
            date: DateTime(2026, 9, 21),
            durationSeconds: 300,
          ),
        ];

        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(user: officer, submissions: subs);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HistoryScreen(
                store: store,
                onContinueDraft: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // When All Wks is selected, Day selector is hidden and all 4 appear
        expect(find.text('All Days'), findsNothing);
        expect(find.text('Submitted (4)'), findsOneWidget);

        // Tap Wk 1 -> Day selector auto-reveals with Week 1 dates
        await tester.tap(find.widgetWithText(GlassPill, 'Wk 1'));
        await tester.pumpAndSettle();

        expect(find.text('All Days'), findsOneWidget);
        expect(find.text('Mon (14 Sep)'), findsOneWidget);
        expect(find.text('Tue (15 Sep)'), findsOneWidget);
        expect(find.text('Wed (16 Sep)'), findsOneWidget);
        expect(find.text('Thu (17 Sep)'), findsOneWidget);
        expect(find.text('Submitted (3)'), findsOneWidget);

        // Tap Tue (15 Sep) -> shows Tuesday Weekday + Tuesday Night ONLY (2 records)
        await tester.tap(find.text('Tue (15 Sep)'));
        await tester.pumpAndSettle();

        expect(find.text('Submitted (2)'), findsOneWidget);
        expect(find.textContaining(t2.name), findsOneWidget);
        expect(find.textContaining(t3.name), findsOneWidget);
        expect(find.textContaining(t1.name), findsNothing);
        expect(find.textContaining(t4.name), findsNothing);
        // Avg time for 180s & 120s = 150s = 2m 30s
        expect(find.text('2m 30s'), findsOneWidget);

        // Switch to Wk 2 -> resets Day filter to All Days cleanly
        await tester.tap(find.widgetWithText(GlassPill, 'Wk 2'));
        await tester.pumpAndSettle();
        expect(find.text('Mon (21 Sep)'), findsOneWidget);
        expect(find.text('Submitted (1)'), findsOneWidget);
        expect(find.textContaining(t4.name), findsOneWidget);
      },
    );

    testWidgets(
      'Checklist 2: AdminConfigScreen supports Friday & Wednesday for CBT Days',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(
            user: _adminUser(),
            config: const AppraisalConfig(
              cbtDays: ['Wednesday', 'Friday'],
            ),
          );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AdminConfigScreen(store: store),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('MON'), findsOneWidget);
        expect(find.text('TUES'), findsOneWidget);
        expect(find.text('WED'), findsOneWidget);
        expect(find.text('THURS'), findsOneWidget);
        expect(find.text('FRI'), findsOneWidget);
        expect(find.text('SAT/SUN'), findsOneWidget);
      },
    );

    testWidgets(
      'Checklist 3, 4 & 5: Role security, granular Teacher A vs Teacher B unlock, Excel lock sync, original date & 48h auto-expiry',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const config = AppraisalConfig();
        final admin = _adminUser();
        final officer = _officerUser();
        final wedSlot = AllocationSlot(
          id: 'wk7-wed',
          termTitle: config.termTitle,
          weekNumber: 7,
          dayOfWeek: 'Wednesday',
          scheduledDate: DateTime(2026, 10, 28),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM (PRI)',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
          staffCodes: const ['PRI-01', 'PRI-02'],
        );

        final unlockedAt = DateTime(2026, 10, 30, 10, 0); // Friday (2 days after Wed)
        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(
            user: officer,
            allocations: [wedSlot],
            config: config,
          );

        // Role security: Non-admin officer CANNOT unlock missed assessments
        await expectLater(
          () => store.unlockMissedAssessments(
            targets: [(slot: wedSlot, teacherCode: 'PRI-01')],
            now: unlockedAt,
          ),
          throwsException,
        );

        // Non-admin cannot see the Unlock pill on AdminAllocationsScreen
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AdminAllocationsScreen(
                store: store,
                nowOverride: unlockedAt,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.widgetWithText(GlassPill, 'Unlock'), findsNothing);

        // Switch to Admin: separate Missed Assessments panel is GONE,
        // and the Unlock pill appears beside Split on past allocation rows!
        store.seedTestSession(
          user: admin,
          allocations: [wedSlot],
          config: config,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AdminAllocationsScreen(
                store: store,
                nowOverride: unlockedAt,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Missed Assessments & Reopen (Mercy Unlock)'),
          findsNothing,
        );
        // Switch to Week 7 (default is Week 1) so wedSlot row is visible
        await tester.tap(find.widgetWithText(GlassPill, 'Week 7'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(GlassPill, 'Split'), findsOneWidget);
        expect(find.widgetWithText(GlassPill, 'Unlock'), findsOneWidget);

        // Tap Unlock beside Split -> dialog lists PRI-01, PRI-02 & Select All
        await tester.tap(find.widgetWithText(GlassPill, 'Unlock'));
        await tester.pumpAndSettle();
        expect(find.text('Select All Locked Codes (2)'), findsOneWidget);

        // Select ONLY PRI-01 (keep PRI-02 locked) and tap Unlock Selected (1)
        await tester.tap(find.textContaining('(PRI-01)'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(ElevatedButton, 'Unlock Selected (1)'),
        );
        await tester.pumpAndSettle();
        expect(store.mercyUnlocks.length, equals(1));
        expect(find.widgetWithText(GlassPill, 'Unlock (1)'), findsOneWidget);

        // Switch back to Officer view: Teacher A (PRI-01) is Unlocked (2-Day Mercy),
        // Teacher B (PRI-02) on the exact same day remains Missed (Locked)!
        store.seedTestSession(
          user: officer,
          allocations: [wedSlot],
          mercyUnlocks: store.mercyUnlocks,
          config: config,
        );

        expect(
          store.statusForAllocationCode(wedSlot, 'PRI-01', now: unlockedAt),
          equals(CodeAssessmentStatus.unlockedMercy),
        );
        expect(
          store.statusForAllocationCode(wedSlot, 'PRI-02', now: unlockedAt),
          equals(CodeAssessmentStatus.missedPast),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AssessScreen(
                store: store,
                initialCategory: AssessmentCategory.nurseryPrimary,
                nowOverride: unlockedAt,
                onSubmitted: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Unlocked (2-Day Mercy)'), findsOneWidget);
        expect(find.text('Missed (Locked)'), findsOneWidget);

        // Verify tapping Teacher A opens Start Assessment dialog (allowed!),
        // while tapping Teacher B shows locked SnackBar!
        await tester.tap(find.text('Code PRI-02'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'This assessment day has passed and is now locked. Please explain to the Admin/Head to reopen this teacher if you need to complete it.',
          ),
          findsOneWidget,
        );

        // Verify freshly downloaded Excel sheet on Friday has:
        // - downloaded_at embedded in _LISTS!ZZ2
        // - Teacher A (PRI-01, Col D) UNLOCKED for editing
        // - Teacher B (PRI-02, Col E) LOCKED
        final tpl = _readDailyTemplate();
        const classes = [
          SchoolClass(id: 'c-pri', name: 'Basic 3B', section: 'PRIMARY'),
        ];
        const subjects = [
          SchoolSubject(
            id: 's-eng',
            name: 'English Language',
            code: 'ENG',
            disciplineGroup: 'Languages',
          ),
        ];
        final exported = await DailySheetService.generateOfficerWeeklyWorkbook(
          officer: officer,
          weekNumber: 7,
          allocations: [wedSlot],
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          config: config,
          mercyUnlocks: store.mercyUnlocks,
          now: unlockedAt,
          templateBytes: tpl,
        );

        final reader = OoxmlWorkbookReader.fromBytes(exported);
        expect(reader.sheets['_LISTS']?.textOf('ZZ1'), equals('__DOWNLOADED_AT_UTC__'));
        expect(reader.sheets['_LISTS']?.textOf('ZZ2'), isNotEmpty);

        // Upload Teacher A (PRI-01) -> accepted cleanly & preserved on original Wed 2026-10-28!
        final wbA = OoxmlTemplateWorkbook.fromBytes(exported);
        final wedA = wbA.sheet('WEDNESDAY');
        wedA.setString('D8', 'Basic 3B');
        wedA.setString('D9', 'English Language');
        for (final g in DailySheetService.subParamRows) {
          for (final r in g) {
            wedA.setNumber('D$r', 3.7);
          }
        }
        final resA = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: wbA.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          existingSubmissions: const [],
          allocations: [wedSlot],
          mercyUnlocks: store.mercyUnlocks,
          config: config,
          now: unlockedAt.add(const Duration(hours: 6)),
        );
        expect(resA.hasErrors, isFalse);
        expect(resA.submissions.length, equals(1));
        expect(resA.submissions.first.teacherCode, equals('PRI-01'));
        expect(resA.submissions.first.date, equals(DateTime(2026, 10, 28)));

        // Attempting to upload Teacher B (PRI-02, still locked) is REJECTED!
        final wbB = OoxmlTemplateWorkbook.fromBytes(exported);
        final wedB = wbB.sheet('WEDNESDAY');
        wedB.setString('D8', 'NIL');
        wedB.setString('E8', 'Basic 3B');
        wedB.setString('E9', 'English Language');
        for (final g in DailySheetService.subParamRows) {
          for (final r in g) {
            wedB.setNumber('E$r', 3.5);
          }
        }
        final resB = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: wbB.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          existingSubmissions: const [],
          allocations: [wedSlot],
          mercyUnlocks: store.mercyUnlocks,
          config: config,
          now: unlockedAt.add(const Duration(hours: 6)),
        );
        expect(resB.hasErrors, isTrue);
        expect(resB.groupedErrors.first.teacherCode, equals('PRI-02'));

        // Checklist 5: Advance time past unlocked_at + 48 hours -> auto-relocks PRI-01!
        final after48h = unlockedAt.add(const Duration(hours: 49));
        expect(
          store.statusForAllocationCode(wedSlot, 'PRI-01', now: after48h),
          equals(CodeAssessmentStatus.missedPast),
        );
        final resExpired = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: wbA.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          existingSubmissions: const [],
          allocations: [wedSlot],
          mercyUnlocks: store.mercyUnlocks,
          config: config,
          now: after48h,
        );
        expect(resExpired.hasErrors, isTrue);
      },
    );

    test('DurationFormatter formats seconds cleanly & caps abandoned drafts', () {
      expect(
        DurationFormatter.formatSeconds(86400),
        equals('1d 0h 00m 00s'),
      );
      expect(
        DurationFormatter.formatSeconds(87840),
        equals('1d 0h 24m 00s'),
      );
      expect(
        DurationFormatter.formatSeconds(16239),
        equals('4h 30m 39s'),
      );
      expect(
        DurationFormatter.formatSeconds(1085),
        equals('18m 05s'),
      );
      expect(
        DurationFormatter.formatSeconds(86400, includeSeconds: false),
        equals('1d 0h 00m'),
      );

      // Abandoned manual draft started 24h ago must cap at 1h (3600s)
      final officer = _officerUser();
      final teacher = kSeedTeachers[0];
      final abandonedDraft = AssessmentSubmission(
        id: 'draft-24h',
        teacherId: teacher.id,
        canonicalTeacherKey: teacher.id,
        teacherCode: teacher.code,
        enteredTeacherName: teacher.name,
        matchedTeacherName: teacher.name,
        department: teacher.department,
        officerId: officer.id,
        officerName: officer.fullName,
        category: AssessmentCategory.nurseryPrimary,
        weekNumber: 1,
        cycleNumber: 1,
        dayOfWeek: 'Monday',
        date: DateTime(2026, 9, 14),
        isDraft: true,
        startedAt: DateTime.now().toUtc().subtract(const Duration(hours: 24)),
        subScores: const {},
        termTitle: 'FIRST TERM 2026/2027',
      );
      expect(
        abandonedDraft.effectiveDurationSeconds,
        equals(DurationFormatter.maxDraftSessionSeconds),
      );
      expect(abandonedDraft.formattedDuration, equals('1h 00m 00s'));
    });

    test('Performance index migration contains all required idempotent indexes', () {
      final sql = File('supabase/migrations/add_performance_indexes.sql')
          .readAsStringSync();
      expect(sql, contains('CREATE INDEX IF NOT EXISTS idx_assessments_term_week_date'));
      expect(sql, contains('CREATE INDEX IF NOT EXISTS idx_assessments_officer_term_date'));
      expect(sql, contains('CREATE INDEX IF NOT EXISTS idx_assessments_teacher_term'));
      expect(sql, contains('CREATE INDEX IF NOT EXISTS idx_allocations_term_week_type'));
      expect(sql, contains('CREATE INDEX IF NOT EXISTS idx_mercy_unlocks_lookup'));
      expect(sql, contains('get_history_summary_counts'));
      expect(sql, contains('ANALYZE public.appraisal_assessments'));
    });

    testWidgets(
      'AssessScreen Week selection cascades Type (Weekdays/Night/Saturday) -> allocated Days (and no Day row for Saturday)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const config = AppraisalConfig();
        final officer = _officerUser();
        final wk1Mon = AllocationSlot(
          id: 'wk1-mon',
          termTitle: config.termTitle,
          weekNumber: 1,
          dayOfWeek: 'Monday',
          scheduledDate: DateTime(2026, 9, 14),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM (PRI)',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'LANGUAGES',
          staffCodes: const ['PRI-01'],
        );
        final wk1NightThu = AllocationSlot(
          id: 'wk1-night-thu',
          termTitle: config.termTitle,
          weekNumber: 1,
          dayOfWeek: 'Night',
          scheduledDate: DateTime(2026, 9, 17),
          category: AssessmentCategory.nightSchool,
          positionLabel: 'NIGHT SCHOOL',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'NIGHT SCHOOL',
          staffCodes: const ['NS-01'],
        );
        final wk1Sat = AllocationSlot(
          id: 'wk1-sat',
          termTitle: config.termTitle,
          weekNumber: 1,
          dayOfWeek: 'Saturday',
          scheduledDate: DateTime(2026, 9, 19),
          category: AssessmentCategory.saturdaySchool,
          positionLabel: 'SATURDAY',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'SATURDAY SCHOOL',
          staffCodes: const ['PRI-02'],
        );

        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(
            user: officer,
            allocations: [wk1Mon, wk1NightThu, wk1Sat],
          );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AssessScreen(
                store: store,
                initialCategory: AssessmentCategory.nurseryPrimary,
                nowOverride: DateTime(2026, 9, 14, 10, 0),
                onSubmitted: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap Wk 1 -> reveals Assessment Type row (Weekdays, Night, Saturday)
        await tester.tap(find.widgetWithText(GlassPill, 'Wk 1'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(GlassPill, 'All Types'), findsOneWidget);
        expect(find.widgetWithText(GlassPill, 'Weekdays'), findsOneWidget);
        expect(find.widgetWithText(GlassPill, 'Night'), findsOneWidget);
        expect(find.widgetWithText(GlassPill, 'Saturday'), findsOneWidget);
        expect(find.widgetWithText(GlassPill, 'All Days'), findsNothing);

        // Tap Weekdays -> reveals allocated weekday days (Mon 14 Sep)
        await tester.tap(find.widgetWithText(GlassPill, 'Weekdays'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(GlassPill, 'All Days'), findsOneWidget);
        expect(find.widgetWithText(GlassPill, 'Mon (14 Sep)'), findsOneWidget);
        expect(find.textContaining('PRI-01'), findsWidgets);

        // Tap Night -> reveals allocated night days (Thu 17 Sep)
        await tester.tap(find.widgetWithText(GlassPill, 'Night'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(GlassPill, 'Thu (17 Sep)'), findsOneWidget);
        expect(find.textContaining('NS-01'), findsWidgets);

        // Tap Saturday -> NO Day sub-row, shows Saturday assessment directly
        await tester.tap(find.widgetWithText(GlassPill, 'Saturday'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(GlassPill, 'All Days'), findsNothing);
        expect(find.textContaining('PRI-02'), findsWidgets);
      },
    );

    test('Class target 15-40m, paused draft duration, and Night/Saturday Mercy Unlock', () async {
      final officer = _officerUser();
      final admin = _adminUser();
      const config = AppraisalConfig();

      // 1. 15-40 min class compliance bounds
      final sub35m = AssessmentSubmission(
        id: 'dur-35',
        teacherId: 't-1',
        teacherCode: 'PRI-01',
        enteredTeacherName: 'TEACHER ONE',
        matchedTeacherName: 'TEACHER ONE',
        officerId: officer.id,
        officerName: officer.fullName,
        category: AssessmentCategory.nurseryPrimary,
        weekNumber: 1,
        cycleNumber: 1,
        dayOfWeek: 'Monday',
        date: DateTime(2026, 9, 14),
        durationSeconds: 35 * 60,
        subScores: const {0: [3.0, 3.0, 3.0, 3.0, 3.0]},
      );
      expect(sub35m.durationCompliance, DurationCompliance.onTarget);
      expect(sub35m.durationCompliance.label, '15–40m');

      final sub41m = AssessmentSubmission(
        id: 'dur-41',
        teacherId: 't-1',
        teacherCode: 'PRI-01',
        enteredTeacherName: 'TEACHER ONE',
        matchedTeacherName: 'TEACHER ONE',
        officerId: officer.id,
        officerName: officer.fullName,
        category: AssessmentCategory.nurseryPrimary,
        weekNumber: 1,
        cycleNumber: 1,
        dayOfWeek: 'Monday',
        date: DateTime(2026, 9, 14),
        durationSeconds: 41 * 60,
        subScores: const {0: [3.0, 3.0, 3.0, 3.0, 3.0]},
      );
      expect(sub41m.durationCompliance, DurationCompliance.overMax);
      expect(sub41m.durationCompliance.label, 'Over 40m');

      // 2. Night & Saturday Mercy Unlock + Draft timer pause
      final nightSlot = AllocationSlot(
        id: 'ng-wk1',
        termTitle: config.termTitle,
        weekNumber: 1,
        dayOfWeek: 'Night',
        scheduledDate: DateTime(2026, 9, 17),
        category: AssessmentCategory.nightSchool,
        positionLabel: 'NIGHT BOYS',
        dutyMode: DutyMode.classAssessment,
        officerId: officer.id,
        officerName: officer.fullName,
        department: 'NIGHT',
        staffCodes: const ['1B'],
      );
      final satSlot = AllocationSlot(
        id: 'sat-wk2',
        termTitle: config.termTitle,
        weekNumber: 2,
        dayOfWeek: 'Saturday',
        scheduledDate: DateTime(2026, 9, 26),
        category: AssessmentCategory.saturdaySchool,
        positionLabel: 'SATURDAY PRI',
        dutyMode: DutyMode.classAssessment,
        officerId: officer.id,
        officerName: officer.fullName,
        department: 'PRIMARY',
        staffCodes: const ['PRI-02'],
      );
      final store = AppraisalStore(offlineTestMode: true)
        ..seedTestSession(
          user: admin,
          allocations: [nightSlot, satSlot],
          config: config,
        );

      final now = DateTime(2026, 9, 28, 10, 0);
      await store.unlockMissedAssessments(
        targets: [
          (slot: nightSlot, teacherCode: '1B'),
          (slot: satSlot, teacherCode: 'PRI-02'),
        ],
        now: now,
      );
      expect(store.isMercyUnlockedForSlot(nightSlot, '1B', now: now), isTrue);
      expect(store.isMercyUnlockedForSlot(satSlot, 'PRI-02', now: now), isTrue);

      // Draft preserves elapsed seconds (paused timer)
      final draft = AssessmentSubmission(
        id: 'draft-pause-1',
        teacherId: 't-1',
        teacherCode: 'PRI-01',
        enteredTeacherName: 'TEACHER ONE',
        matchedTeacherName: 'TEACHER ONE',
        officerId: officer.id,
        officerName: officer.fullName,
        category: AssessmentCategory.nurseryPrimary,
        weekNumber: 1,
        cycleNumber: 1,
        dayOfWeek: 'Monday',
        date: DateTime(2026, 9, 14),
        isDraft: true,
        durationSeconds: 425,
        subScores: {
          for (var i = 0; i < kAssessmentRubric.length; i++)
            i: List<double>.filled(
              kAssessmentRubric[i].subParameters.length,
              3.0,
            ),
        },
      );
      await store.saveOfflineDraft(draft);
      expect(store.manualDrafts.first.durationSeconds, equals(425));
    });
  });
}
