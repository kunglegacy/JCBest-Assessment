import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/data/school_roster.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/screens/assess_screen.dart';
import 'package:jc_appraisal_app/screens/officer_sheets_screen.dart';
import 'package:jc_appraisal_app/services/daily_sheet_service.dart';
import 'package:jc_appraisal_app/services/ooxml_template_engine.dart';
import 'package:jc_appraisal_app/state/appraisal_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _readDailyTemplate() {
  return File('lib/TEMPLATE/JCBest_Daily_Assessment_Template.xlsx')
      .readAsBytesSync();
}

UserProfile _directorateOfficer() {
  return UserProfile(
    id: 'off-ifeanyi',
    email: 'ifeanyi@jcbest.edu.ng',
    fullName: 'IFEANYI OKEKE',
    role: UserRole.directorate,
    dutyMode: DutyMode.classAssessment,
    status: AccountStatus.active,
    isResident: true,
    createdAt: DateTime(2026, 9, 1),
  );
}

List<SchoolClass> _sampleClasses() => const [
      SchoolClass(id: 'c-pri', name: 'Basic 3B', section: 'PRIMARY'),
      SchoolClass(id: 'c-jss', name: 'JSS 1A', section: 'JUNIOR_SECONDARY'),
      SchoolClass(id: 'c-sec', name: 'SSS 2A', section: 'SENIOR_SECONDARY'),
    ];

List<SchoolSubject> _sampleSubjects() => const [
      SchoolSubject(
        id: 's-eng',
        name: 'English Language',
        code: 'ENG',
        disciplineGroup: 'Languages',
      ),
      SchoolSubject(
        id: 's-sci',
        name: 'Basic Science',
        code: 'BSC',
        disciplineGroup: 'Science',
      ),
      SchoolSubject(
        id: 's-soc',
        name: 'Social Studies',
        code: 'SOS',
        disciplineGroup: 'Social Science',
      ),
    ];

void _fillTeacherColumn({
  required OoxmlSheetEditor sheet,
  required String col,
  String className = 'Basic 3B',
  String subjectName = 'English Language',
  double score = 3.5,
}) {
  sheet.setString('${col}8', className);
  sheet.setString('${col}9', subjectName);
  for (final group in DailySheetService.subParamRows) {
    for (final r in group) {
      sheet.setNumber('$col$r', score);
    }
  }
}

Map<int, List<double>> _fullSubScores([double value = 3.5]) {
  return {
    for (var p = 0; p < DailySheetService.subParamRows.length; p++)
      p: List<double>.filled(DailySheetService.subParamRows[p].length, value),
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const config = AppraisalConfig();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Assessment Validation, Plain-English Errors & In-App Locks', () {
    testWidgets(
      'Scenario 1: Offline catch-up + missed day + Smart Hybrid Merge accepts cleanly with 0 errors',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final officer = _directorateOfficer();
        final tpl = _readDailyTemplate();
        final classes = _sampleClasses();
        final subjects = _sampleSubjects();
        final wk7ThursdayNow = DateTime(2026, 10, 29, 14, 0);

        final staffRegistry = [
          const StaffMember(
            id: 'st-night-10',
            staffCode: 'PRI-10',
            nightCode: 'NS-01',
            name: 'IDAH ESTHER',
            department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
            staffGroup: 'LANGUAGES',
            schoolSection: 'PRIMARY',
            nightClassDay: 'Thursday',
          ),
        ];

        final slots = [
          AllocationSlot(
            id: 'wk7-mon',
            termTitle: config.termTitle,
            weekNumber: 7,
            dayOfWeek: 'Monday',
            scheduledDate: DateTime(2026, 10, 26),
            category: AssessmentCategory.nurseryPrimary,
            positionLabel: 'CLASSROOM (PRI)',
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
            staffCodes: const ['PRI-01', 'PRI-02'],
          ),
          AllocationSlot(
            id: 'wk7-tue',
            termTitle: config.termTitle,
            weekNumber: 7,
            dayOfWeek: 'Tuesday',
            scheduledDate: DateTime(2026, 10, 27),
            category: AssessmentCategory.nurseryPrimary,
            positionLabel: 'CLASSROOM (PRI)',
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
            staffCodes: const [
              'PRI-01',
              'PRI-02',
              'PRI-03',
              'PRI-04',
              'PRI-05',
              'PRI-06',
              'PRI-07',
              'PRI-08',
            ],
          ),
          AllocationSlot(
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
            staffCodes: const ['PRI-09', 'PRI-10'],
          ),
          AllocationSlot(
            id: 'wk7-thu',
            termTitle: config.termTitle,
            weekNumber: 7,
            dayOfWeek: 'Thursday',
            scheduledDate: DateTime(2026, 10, 29),
            category: AssessmentCategory.nurseryPrimary,
            positionLabel: 'CLASSROOM (PRI)',
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
            staffCodes: const ['PRI-01'],
          ),
          AllocationSlot(
            id: 'wk7-night',
            termTitle: config.termTitle,
            weekNumber: 7,
            dayOfWeek: 'Night',
            scheduledDate: DateTime(2026, 10, 29),
            category: AssessmentCategory.nightSchool,
            positionLabel: 'NIGHT SCHOOL',
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: 'NIGHT SCHOOL',
            staffCodes: const ['NS-01'],
          ),
          AllocationSlot(
            id: 'wk7-sat',
            termTitle: config.termTitle,
            weekNumber: 7,
            dayOfWeek: 'Saturday',
            scheduledDate: DateTime(2026, 10, 31),
            category: AssessmentCategory.saturdaySchool,
            positionLabel: 'SATURDAY',
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: 'SATURDAY SCHOOL',
            staffCodes: const ['PRI-03'],
          ),
        ];

        final pri1 = kSeedTeachers.firstWhere((t) => t.code == 'PRI-01');
        final pri2 = kSeedTeachers.firstWhere((t) => t.code == 'PRI-02');
        final mondayExisting = [
          AssessmentSubmission(
            id: 'sub-mon-1',
            teacherId: pri1.id,
            teacherCode: pri1.code,
            enteredTeacherName: pri1.name,
            matchedTeacherName: pri1.name,
            canonicalTeacherKey: pri1.id,
            department: pri1.department,
            officerId: officer.id,
            officerName: officer.fullName,
            category: AssessmentCategory.nurseryPrimary,
            weekNumber: 7,
            cycleNumber: 2,
            dayOfWeek: 'Monday',
            date: DateTime(2026, 10, 26),
            classRoom: 'Basic 3B',
            subject: 'English Language',
            subScores: _fullSubScores(3.4),
            termTitle: config.termTitle,
            submissionMethod: 'in_app',
          ),
          AssessmentSubmission(
            id: 'sub-mon-2',
            teacherId: pri2.id,
            teacherCode: pri2.code,
            enteredTeacherName: pri2.name,
            matchedTeacherName: pri2.name,
            canonicalTeacherKey: pri2.id,
            department: pri2.department,
            officerId: officer.id,
            officerName: officer.fullName,
            category: AssessmentCategory.nurseryPrimary,
            weekNumber: 7,
            cycleNumber: 2,
            dayOfWeek: 'Monday',
            date: DateTime(2026, 10, 26),
            classRoom: 'Basic 3B',
            subject: 'English Language',
            subScores: _fullSubScores(3.6),
            termTitle: config.termTitle,
            submissionMethod: 'in_app',
          ),
        ];

        final exported = await DailySheetService.generateOfficerWeeklyWorkbook(
          officer: officer,
          weekNumber: 7,
          allocations: slots,
          teachers: kSeedTeachers,
          staffRegistry: staffRegistry,
          classes: classes,
          subjects: subjects,
          config: config,
          existingSubmissions: mondayExisting,
          now: DateTime(2026, 10, 26, 9, 0),
          templateBytes: tpl,
        );

        // Officer scores 5 of 8 Tuesday teachers (D..H), marks 3 as NIL (I, J, K),
        // leaves Wednesday completely blank, leaves Thursday today blank,
        // scores Night Thursday teacher cleanly, and leaves Saturday future blank.
        final wb = OoxmlTemplateWorkbook.fromBytes(exported);
        final tue = wb.sheet('TUESDAY');
        for (final col in ['D', 'E', 'F', 'G', 'H']) {
          _fillTeacherColumn(sheet: tue, col: col);
        }
        for (final col in ['I', 'J', 'K']) {
          tue.setString('${col}8', 'NIL');
        }
        final night = wb.sheet('NIGHT');
        _fillTeacherColumn(sheet: night, col: 'D');

        final result = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: wb.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: staffRegistry,
          classes: classes,
          subjects: subjects,
          existingSubmissions: mondayExisting,
          allocations: slots,
          config: config,
          now: wk7ThursdayNow,
        );

        expect(result.hasErrors, isFalse,
            reason: result.groupedErrors
                .map((e) => '${e.headerTitle}: ${e.reasons.join("; ")}')
                .join('\n'));
        expect(result.groupedErrors, isEmpty);
        expect(result.submissions.length, equals(6)); // 5 Tue + 1 Night Thu
        expect(result.duplicateCount, equals(2)); // 2 Monday in-app preserved
        expect(result.alreadyRecordedEntries.length, equals(2));
        expect(
          result.alreadyRecordedEntries.every((a) => a.dayOfWeek == 'Monday'),
          isTrue,
        );
        // 3 Tuesday unassessed + 2 Wednesday unassessed = 5 Missed (NOT Monday, NOT Thursday today, NOT Saturday future)
        expect(result.missedEntries.length, equals(5));
        expect(
          result.missedEntries.where((m) => m.dayOfWeek == 'Wednesday').length,
          equals(2),
        );
        expect(
          result.missedEntries.where((m) => m.dayOfWeek == 'Tuesday').length,
          equals(3),
        );
        expect(
          result.missedEntries.any((m) => m.dayOfWeek == 'Monday'),
          isFalse,
        );

        // Smart Hybrid Merge edge check: even if Monday column were cleared offline,
        // already-submitted Monday records stay protected as duplicates (never Missed!).
        final clearedMonWb = OoxmlTemplateWorkbook.fromBytes(wb.encode());
        final monSheet = clearedMonWb.sheet('MONDAY');
        for (final col in ['D', 'E']) {
          monSheet.clearCell('${col}8');
          monSheet.clearCell('${col}9');
          for (final g in DailySheetService.subParamRows) {
            for (final r in g) {
              monSheet.clearCell('$col$r');
            }
          }
        }
        final hybridRes = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: clearedMonWb.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: staffRegistry,
          classes: classes,
          subjects: subjects,
          existingSubmissions: mondayExisting,
          allocations: slots,
          config: config,
          now: wk7ThursdayNow,
        );
        expect(hybridRes.hasErrors, isFalse);
        expect(hybridRes.duplicateCount, equals(2));
        expect(
          hybridRes.missedEntries.any((m) => m.dayOfWeek == 'Monday'),
          isFalse,
        );

        // Verify DailyUploadPreviewSheet UI chips & enabled Submit button
        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(user: officer, allocations: slots);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DailyUploadPreviewSheet(
                result: result,
                store: store,
                onCommitted: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('6 Ready to Upload'), findsOneWidget);
        expect(find.text('5 Marked as Missed'), findsOneWidget);
        expect(find.textContaining('Need Attention'), findsNothing);
        expect(find.textContaining('MARKED AS MISSED (5):'), findsOneWidget);
        final submitBtn = tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Submit 6 Assessment(s)'),
        );
        expect(submitBtn.onPressed, isNotNull);
      },
    );

    testWidgets(
      'Scenario 2: Partial teacher scores produce 1 grouped plain-English card with zero Excel coordinates',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final officer = _directorateOfficer();
        final tpl = _readDailyTemplate();
        final classes = _sampleClasses();
        final subjects = _sampleSubjects();
        final tueSlot = AllocationSlot(
          id: 'wk2-tue',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Tuesday',
          scheduledDate: DateTime(2026, 9, 22),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM (PRI)',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
          staffCodes: const ['PRI-01'],
        );

        final exported = await DailySheetService.generateOfficerWeeklyWorkbook(
          officer: officer,
          weekNumber: 2,
          allocations: [tueSlot],
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          config: config,
          now: DateTime(2026, 9, 22, 9, 0),
          templateBytes: tpl,
        );

        final wb = OoxmlTemplateWorkbook.fromBytes(exported);
        final tue = wb.sheet('TUESDAY');
        _fillTeacherColumn(sheet: tue, col: 'D');
        // Clear Subject (D9) AND leave all 4 items of Parameter 8 blank!
        tue.clearCell('D9');
        for (final r in DailySheetService.subParamRows[7]) {
          tue.clearCell('D$r');
        }

        final res = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: wb.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          existingSubmissions: const [],
          allocations: [tueSlot],
          config: config,
          now: DateTime(2026, 9, 24, 10, 0),
        );

        expect(res.hasErrors, isTrue);
        // Multiple missing items on one teacher collapse into ONE grouped card!
        expect(res.groupedErrors.length, equals(1));
        final card = res.groupedErrors.first;
        expect(card.headerTitle, contains('Tuesday'));
        expect(card.headerTitle, contains('ORYA EMMANUEL'));
        final combinedText =
            '${card.headerTitle}\n${card.reasons.join("\n")}\n${card.fixes.join("\n")}';
        expect(combinedText, contains('Subject is missing'));
        expect(combinedText, contains('left 4 sub-parameter(s) blank'));
        // Zero Excel coordinates or technical jargon
        expect(combinedText, isNot(contains('!')));
        expect(combinedText, isNot(contains('Row ')));
        expect(combinedText, isNot(contains('Col ')));
        expect(combinedText, isNot(contains('D9')));
        expect(combinedText, isNot(contains('D52')));

        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(user: officer, allocations: [tueSlot]);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DailyUploadPreviewSheet(
                result: res,
                store: store,
                onCommitted: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('1 Need Attention'), findsOneWidget);
        expect(find.textContaining('TUESDAY!'), findsNothing);
        expect(find.textContaining('Row '), findsNothing);
        expect(find.textContaining('Col '), findsNothing);

        final submitBtn = tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Submit 0 Assessment(s)'),
        );
        expect(submitBtn.onPressed, isNull);
      },
    );

    testWidgets(
      'Scenario 3: Entering scores under a future day rejects upload with Future Day plain-English card',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final officer = _directorateOfficer();
        final tpl = _readDailyTemplate();
        final classes = _sampleClasses();
        final subjects = _sampleSubjects();
        final tuesdayNow = DateTime(2026, 9, 22, 11, 0);

        final slots = [
          AllocationSlot(
            id: 'wk2-tue',
            termTitle: config.termTitle,
            weekNumber: 2,
            dayOfWeek: 'Tuesday',
            scheduledDate: DateTime(2026, 9, 22),
            category: AssessmentCategory.nurseryPrimary,
            positionLabel: 'CLASSROOM (PRI)',
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
            staffCodes: const ['PRI-01'],
          ),
          AllocationSlot(
            id: 'wk2-thu',
            termTitle: config.termTitle,
            weekNumber: 2,
            dayOfWeek: 'Thursday',
            scheduledDate: DateTime(2026, 9, 24),
            category: AssessmentCategory.nurseryPrimary,
            positionLabel: 'CLASSROOM (PRI)',
            dutyMode: DutyMode.classAssessment,
            officerId: officer.id,
            officerName: officer.fullName,
            department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
            staffCodes: const ['PRI-02'],
          ),
        ];

        final exported = await DailySheetService.generateOfficerWeeklyWorkbook(
          officer: officer,
          weekNumber: 2,
          allocations: slots,
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          config: config,
          templateBytes: tpl,
        );

        final wb = OoxmlTemplateWorkbook.fromBytes(exported);
        // Valid Tuesday assessment + illegal Thursday (future!) scores
        _fillTeacherColumn(sheet: wb.sheet('TUESDAY'), col: 'D');
        _fillTeacherColumn(sheet: wb.sheet('THURSDAY'), col: 'D');

        final res = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: wb.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          existingSubmissions: const [],
          allocations: slots,
          config: config,
          now: tuesdayNow,
        );

        expect(res.hasErrors, isTrue);
        expect(res.groupedErrors.length, equals(1));
        final err = res.groupedErrors.first;
        expect(err.isFutureDayError, isTrue);
        expect(err.headerTitle, equals('Thursday — Assessment Day Has Not Arrived'));
        expect(err.reasons.join(' '), contains('24 Sep 2026'));

        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(user: officer, allocations: slots);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DailyUploadPreviewSheet(
                result: res,
                store: store,
                onCommitted: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Thursday — Assessment Day Has Not Arrived'),
          findsOneWidget,
        );
        final submitBtn = tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Submit 1 Assessment(s)'),
        );
        expect(submitBtn.onPressed, isNull);
      },
    );

    testWidgets(
      'Scenario 4: In-app AssessScreen allows viewing Past/Future days but blocks starting live sessions on them',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final officer = _directorateOfficer();
        final tuesdayNow = DateTime(2026, 9, 22, 10, 0);
        final monSlot = AllocationSlot(
          id: 'slot-mon',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Monday',
          scheduledDate: DateTime(2026, 9, 21),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM (PRI)',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
          staffCodes: const ['PRI-01'],
        );
        final tueSlot = AllocationSlot(
          id: 'slot-tue',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Tuesday',
          scheduledDate: DateTime(2026, 9, 22),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM (PRI)',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
          staffCodes: const ['PRI-02'],
        );
        final thuSlot = AllocationSlot(
          id: 'slot-thu',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Thursday',
          scheduledDate: DateTime(2026, 9, 24),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM (PRI)',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
          staffCodes: const ['PRI-03'],
        );

        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(
            user: officer,
            allocations: [monSlot, tueSlot, thuSlot],
          );

        expect(
          store.statusForAllocationCode(monSlot, 'PRI-01', now: tuesdayNow),
          equals(CodeAssessmentStatus.missedPast),
        );
        expect(
          store.statusForAllocationCode(tueSlot, 'PRI-02', now: tuesdayNow),
          equals(CodeAssessmentStatus.pending),
        );
        expect(
          store.statusForAllocationCode(thuSlot, 'PRI-03', now: tuesdayNow),
          equals(CodeAssessmentStatus.lockedFuture),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AssessScreen(
                store: store,
                initialCategory: AssessmentCategory.nurseryPrimary,
                nowOverride: tuesdayNow,
                onSubmitted: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch from Today to All Weeks so Monday, Tuesday, and Thursday are visible
        await tester.tap(find.text('All Weeks (3)'));
        await tester.pumpAndSettle();

        expect(find.text('Missed (Locked)'), findsOneWidget);
        expect(find.text('Start Assessment'), findsOneWidget);
        expect(find.text('Future'), findsOneWidget);

        // Tap Monday (Past) -> blocked with exact plain-English SnackBar
        await tester.tap(find.text('Code PRI-01'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'This assessment day has passed and is now locked. Please explain to the Admin/Head to reopen this teacher if you need to complete it.',
          ),
          findsOneWidget,
        );
        expect(find.text('Timer starts immediately upon confirmation.'), findsNothing);

        // Tap Thursday (Future) -> blocked with exact plain-English SnackBar
        await tester.scrollUntilVisible(
          find.text('Code PRI-03'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Code PRI-03'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'This assessment day has not arrived yet. You can begin this assessment on Thursday, 24 Sep 2026.',
          ),
          findsOneWidget,
        );
        expect(find.text('Timer starts immediately upon confirmation.'), findsNothing);

        // Deep-link guard: opening AssessScreen with boundSlot on past day must NOT enter Stage 2
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AssessScreen(
                store: store,
                initialCategory: AssessmentCategory.nurseryPrimary,
                boundSlot: monSlot,
                boundTeacherCode: 'PRI-01',
                nowOverride: tuesdayNow,
                onSubmitted: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Submit Assessment'), findsNothing);
        expect(
          find.text(
            'This assessment day has passed and is now locked. Please explain to the Admin/Head to reopen this teacher if you need to complete it.',
          ),
          findsOneWidget,
        );
      },
    );

    test(
      'Scenario 5: Score bounds check (4.5, -1, abc) groups cleanly into 1 plain-English card',
      () async {
        final officer = _directorateOfficer();
        final tpl = _readDailyTemplate();
        final classes = _sampleClasses();
        final subjects = _sampleSubjects();
        final tueSlot = AllocationSlot(
          id: 'wk2-tue-bounds',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Tuesday',
          scheduledDate: DateTime(2026, 9, 22),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM (PRI)',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
          staffCodes: const ['PRI-01'],
        );

        final exported = await DailySheetService.generateOfficerWeeklyWorkbook(
          officer: officer,
          weekNumber: 2,
          allocations: [tueSlot],
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          config: config,
          now: DateTime(2026, 9, 22, 9, 0),
          templateBytes: tpl,
        );

        final wb = OoxmlTemplateWorkbook.fromBytes(exported);
        final tue = wb.sheet('TUESDAY');
        _fillTeacherColumn(sheet: tue, col: 'D');
        tue.setNumber('D10', 4.5);
        tue.setNumber('D11', -1);
        tue.setString('D12', 'abc');

        final res = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: wb.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          existingSubmissions: const [],
          allocations: [tueSlot],
          config: config,
          now: DateTime(2026, 9, 25, 9, 0),
        );

        expect(res.hasErrors, isTrue);
        expect(res.groupedErrors.length, equals(1));
        final card = res.groupedErrors.first;
        final text = '${card.headerTitle}\n${card.reasons.join("\n")}\n${card.fixes.join("\n")}';
        expect(text, contains('0 and 4'));
        expect(text, isNot(contains('!')));
        expect(text, isNot(contains('Row ')));
        expect(text, isNot(contains('Col ')));
        expect(text, isNot(contains('D10')));
        expect(text, isNot(contains('D11')));
        expect(text, isNot(contains('D12')));
      },
    );

    test(
      'Scenario 6: Unfilled teacher on active day without NIL rejects; NIL with 1 sub-parameter score rejects',
      () async {
        final officer = _directorateOfficer();
        final tpl = _readDailyTemplate();
        final classes = _sampleClasses();
        final subjects = _sampleSubjects();
        final slots = [
          AllocationSlot(
            id: 'slot-tue-nil',
            termTitle: config.termTitle,
            weekNumber: 2,
            dayOfWeek: 'Tuesday',
            scheduledDate: DateTime(2026, 9, 22),
            officerId: officer.id,
            officerName: officer.fullName,
            category: AssessmentCategory.nurseryPrimary,
            department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
            dutyMode: DutyMode.classAssessment,
            positionLabel: 'CLASSROOM (PRI)',
            staffCodes: [
              kSeedTeachers[0].code,
              kSeedTeachers[1].code,
            ],
          ),
        ];
        final exported = await DailySheetService.generateOfficerWeeklyWorkbook(
          officer: officer,
          weekNumber: 2,
          allocations: slots,
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          config: config,
          now: DateTime(2026, 9, 22, 9, 0),
          templateBytes: tpl,
        );

        // Verify NIL is present in _LISTS dropdown values
        final listsSheet = OoxmlWorkbookReader.fromBytes(exported).sheets['_LISTS']!;
        expect(
          listsSheet.cells.values.any((c) => c.text.trim() == 'NIL'),
          isTrue,
        );

        // 1. Score D cleanly, leave E completely blank (no NIL) -> REJECT
        final wbIncomplete = OoxmlTemplateWorkbook.fromBytes(exported);
        _fillTeacherColumn(sheet: wbIncomplete.sheet('TUESDAY'), col: 'D');
        final incompleteRes = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: wbIncomplete.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          existingSubmissions: const [],
          allocations: slots,
          config: config,
          now: DateTime(2026, 9, 22, 14, 0),
        );
        expect(incompleteRes.hasErrors, isTrue);
        expect(
          incompleteRes.groupedErrors.any((e) => e.headerTitle.contains('Left Unfilled')),
          isTrue,
        );

        // 2. Mark E as NIL in Class, but also enter 1 sub-parameter score -> REJECT
        final wbNilScore = OoxmlTemplateWorkbook.fromBytes(exported);
        final tueNilScore = wbNilScore.sheet('TUESDAY');
        _fillTeacherColumn(sheet: tueNilScore, col: 'D');
        tueNilScore.setString('E8', 'NIL');
        tueNilScore.setNumber('E10', 3.0);
        final nilConflictRes = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: wbNilScore.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: const [],
          classes: classes,
          subjects: subjects,
          existingSubmissions: const [],
          allocations: slots,
          config: config,
          now: DateTime(2026, 9, 22, 14, 0),
        );
        expect(nilConflictRes.hasErrors, isTrue);
        expect(
          nilConflictRes.groupedErrors.any((e) => e.headerTitle.contains('NIL Conflict')),
          isTrue,
        );
      },
    );
  });
}
