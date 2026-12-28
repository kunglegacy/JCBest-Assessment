import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/data/school_roster.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/screens/admin_review_screen.dart';
import 'package:jc_appraisal_app/screens/history_screen.dart';
import 'package:jc_appraisal_app/services/daily_sheet_service.dart';
import 'package:jc_appraisal_app/services/ooxml_template_engine.dart';
import 'package:jc_appraisal_app/state/appraisal_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

Uint8List _readDailyTemplate() =>
    File('lib/TEMPLATE/JCBest_Daily_Assessment_Template.xlsx').readAsBytesSync();

UserProfile _officer() => UserProfile(
      id: 'off-1',
      email: 'officer@jcbest.edu.ng',
      fullName: 'IFEANYI OKEKE',
      role: UserRole.directorate,
      dutyMode: DutyMode.classAssessment,
      status: AccountStatus.active,
      isResident: true,
      createdAt: DateTime(2026, 9, 1),
    );

UserProfile _admin() => UserProfile(
      id: 'adm-1',
      email: 'admin@jcbest.edu.ng',
      fullName: 'HEAD OF ASSESSMENT',
      role: UserRole.superAdmin,
      dutyMode: DutyMode.controlRoom,
      status: AccountStatus.active,
      isResident: true,
      createdAt: DateTime(2026, 9, 1),
    );

List<StaffMember> _sampleStaff() => const [
      StaffMember(
        id: 'st-1',
        staffCode: 'PRI-01',
        name: 'ORYA EMMANUEL',
        department: 'Academic',
        staffGroup: 'Languages',
        schoolSection: 'JUNIOR_PRIMARY',
        subjects: 'English Language',
        active: true,
      ),
      StaffMember(
        id: 'st-2',
        staffCode: 'SEC-05',
        name: 'MICHAEL KWAGHBUNDE',
        department: 'Academic',
        staffGroup: 'Physical Sciences',
        schoolSection: 'SENIOR_SECONDARY',
        subjects: 'Mathematics',
        active: true,
      ),
      StaffMember(
        id: 'st-3',
        staffCode: 'SEC-06',
        name: 'MICHEAL KWAGBUNDE',
        department: 'Academic',
        staffGroup: 'Life Sciences',
        schoolSection: 'SENIOR_SECONDARY',
        subjects: 'Biology',
        active: true,
      ),
    ];

List<SchoolClass> _sampleClasses() => const [
      SchoolClass(id: 'c-1', name: 'Basic 3B', section: 'PRIMARY'),
      SchoolClass(id: 'c-2', name: 'SSS 2A', section: 'SENIOR_SECONDARY'),
    ];

List<SchoolSubject> _sampleSubjects() => const [
      SchoolSubject(
        id: 's-1',
        name: 'English Language',
        code: 'ENG',
        disciplineGroup: 'Languages',
      ),
      SchoolSubject(
        id: 's-2',
        name: 'Mathematics',
        code: 'MTH',
        disciplineGroup: 'Physical Sciences',
      ),
    ];

void _fillColumn(
  OoxmlSheetEditor sheet,
  String col, {
  String? teacherName,
  String className = 'Basic 3B',
  String subjectName = 'English Language',
  double score = 3.5,
}) {
  if (teacherName != null) {
    sheet.setString('${col}7', teacherName);
  }
  sheet.setString('${col}8', className);
  sheet.setString('${col}9', subjectName);
  for (final group in DailySheetService.subParamRows) {
    for (final r in group) {
      sheet.setNumber('$col$r', score);
    }
  }
}

bool _isCellLockedInXml(
  XmlDocument sheetDoc,
  Map<String, XmlElement> cellXfs,
  List<XmlElement> xfElements,
  String cellRef,
) {
  const ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  for (final c in sheetDoc.findAllElements('c', namespace: ns)) {
    if (c.getAttribute('r') == cellRef) {
      final styleIdx = int.tryParse(c.getAttribute('s') ?? '') ?? 0;
      if (styleIdx < 0 || styleIdx >= xfElements.length) return true;
      final prot = xfElements[styleIdx]
          .children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'protection')
          .firstOrNull;
      final lockedAttr = prot?.getAttribute('locked');
      return lockedAttr != '0';
    }
  }
  return true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const config = AppraisalConfig();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Manual Teacher Excel Unlock, Non-Blocking Upload & Admin Review', () {
    test(
      'Keeps auto-filled teacher Row 7 & formulas locked while unlocking Other Teacher manual columns, and routes manual uploads to Review',
      () async {
        final officer = _officer();
        final mondayNow = DateTime(2026, 9, 21, 9, 0);
        final monSlot = AllocationSlot(
          id: 'wk2-mon',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Monday',
          scheduledDate: DateTime(2026, 9, 21),
          category: AssessmentCategory.nurseryPrimary,
          positionLabel: 'CLASSROOM (PRI)',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'Languages',
          staffCodes: const ['PRI-01'],
        );

        final bytes = await DailySheetService.generateOfficerWeeklyWorkbook(
          officer: officer,
          weekNumber: 2,
          allocations: [monSlot],
          teachers: kSeedTeachers,
          staffRegistry: _sampleStaff(),
          classes: _sampleClasses(),
          subjects: _sampleSubjects(),
          config: config,
          now: mondayNow,
          templateBytes: _readDailyTemplate(),
        );

        // Verify OOXML lock state on MONDAY:
        // D7 (allocated) LOCKED, D15 (formula) LOCKED, E7 (Other Teacher) UNLOCKED, E15 (formula) LOCKED!
        final arc = ZipDecoder().decodeBytes(bytes);
        final sheetXml = XmlDocument.parse(
          String.fromCharCodes(
            arc.firstWhere((f) => f.name == 'xl/worksheets/sheet1.xml').content
                as List<int>,
          ),
        );
        final stylesXml = XmlDocument.parse(
          String.fromCharCodes(
            arc.firstWhere((f) => f.name == 'xl/styles.xml').content
                as List<int>,
          ),
        );
        final cellXfsEl = stylesXml
            .findAllElements('cellXfs')
            .first;
        final xfs = cellXfsEl.children.whereType<XmlElement>().toList();

        expect(_isCellLockedInXml(sheetXml, {}, xfs, 'D7'), isTrue);
        expect(_isCellLockedInXml(sheetXml, {}, xfs, 'D15'), isTrue);
        expect(_isCellLockedInXml(sheetXml, {}, xfs, 'D8'), isFalse);
        expect(_isCellLockedInXml(sheetXml, {}, xfs, 'E7'), isFalse);
        expect(_isCellLockedInXml(sheetXml, {}, xfs, 'E8'), isFalse);
        expect(_isCellLockedInXml(sheetXml, {}, xfs, 'E10'), isFalse);
        expect(_isCellLockedInXml(sheetXml, {}, xfs, 'E15'), isTrue);

        // Officer fills BOTH allocated D AND manual Other Teacher E (typo name!)
        final wb = OoxmlTemplateWorkbook.fromBytes(bytes);
        final mon = wb.sheet('MONDAY');
        _fillColumn(mon, 'D');
        _fillColumn(
          mon,
          'E',
          teacherName: 'Micheal Kwaghbundee',
          className: 'SSS 2A',
          subjectName: 'Mathematics',
          score: 3.0,
        );

        final res = DailySheetService.parseDailyAssessmentWorkbook(
          bytes: wb.encode(),
          currentUser: officer,
          teachers: kSeedTeachers,
          staffRegistry: _sampleStaff(),
          classes: _sampleClasses(),
          subjects: _sampleSubjects(),
          existingSubmissions: const [],
          allocations: [monSlot],
          config: config,
          now: mondayNow,
        );

        expect(res.hasErrors, isFalse);
        expect(res.submissions.length, equals(1));
        expect(res.submissions.first.teacherCode, equals('PRI-01'));
        expect(res.manualReviewSubmissions.length, equals(1));
        final manual = res.manualReviewSubmissions.first;
        expect(manual.enteredTeacherName, equals('Micheal Kwaghbundee'));
        expect(manual.isManualReview, isTrue);
        expect(manual.classRoom, equals('SSS 2A'));
        expect(manual.subject, equals('Mathematics'));
      },
    );

    testWidgets(
      'Officer History shows Assessment on Review badge and Admin Review supports Link, Add, Replace, Save Later, Delete with confirmation dialogs',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final officer = _officer();
        final admin = _admin();
        final reviewItem = AssessmentSubmission(
          id: 'rev_manual_1',
          teacherId: 'manual_kwaghbunde',
          enteredTeacherName: 'Micheal Kwagbunde',
          matchedTeacherName: '',
          officerId: officer.id,
          officerName: officer.fullName,
          category: AssessmentCategory.secondary,
          weekNumber: 2,
          cycleNumber: 1,
          dayOfWeek: 'Monday',
          date: DateTime(2026, 9, 21),
          classRoom: 'SSS 2A',
          subject: 'Mathematics',
          subScores: {
            for (var p = 0; p < DailySheetService.subParamRows.length; p++)
              p: List<double>.filled(
                DailySheetService.subParamRows[p].length,
                3.0,
              ),
          },
          isDraft: true,
          assessmentContext: AssessmentSubmission.contextManualReviewPending,
          submissionMethod: 'excel_upload',
        );

        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(
            user: officer,
            staff: _sampleStaff(),
            classes: _sampleClasses(),
            subjects: _sampleSubjects(),
            pendingReviews: [reviewItem],
          );

        // 1. Verify Officer History renders 'Assessment on Review'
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

        expect(find.text('Micheal Kwagbunde'), findsOneWidget);
        expect(find.text('Assessment on Review'), findsOneWidget);

        // 2. Switch to Admin and mount AdminReviewScreen
        store.seedTestSession(
          user: admin,
          staff: _sampleStaff(),
          classes: _sampleClasses(),
          subjects: _sampleSubjects(),
          pendingReviews: [reviewItem],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AnimatedBuilder(
                animation: store,
                builder: (_, __) => AdminReviewScreen(store: store),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Shows manual teacher, officer name, schedule, and >1 matched candidates!
        final matchedCheck = store.suggestTeacherMatches(
          enteredName: 'Micheal Kwagbunde',
          subjectGroup: 'Mathematics',
        );
        expect(matchedCheck.length, greaterThanOrEqualTo(2));
        expect(find.text('Micheal Kwagbunde'), findsOneWidget);
        expect(find.textContaining('IFEANYI OKEKE'), findsOneWidget);
        expect(
          find.textContaining(
            'Matched Names (${matchedCheck.length} candidates found)',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('SEC-05'), findsOneWidget);
        expect(find.textContaining('SEC-06'), findsOneWidget);

        // Test Save for Later with confirmation dialog
        await tester.tap(find.text('Save for Later'));
        await tester.pumpAndSettle();
        expect(find.text('Save Review for Later?'), findsOneWidget);
        await tester.tap(find.widgetWithText(ElevatedButton, 'Save for Later'));
        await tester.pumpAndSettle();
        expect(store.pendingReviewSubmissions.first.isSavedForLaterReview, isTrue);

        // Test Link to Matched Teacher with confirmation dialog
        final linkBtn = find.textContaining('Link to ');
        expect(linkBtn, findsOneWidget);
        await tester.tap(linkBtn);
        await tester.pumpAndSettle();
        expect(find.text('Link Assessment to Teacher?'), findsOneWidget);
        await tester.tap(find.widgetWithText(ElevatedButton, 'Confirm & Link'));
        await tester.pumpAndSettle();

        expect(store.pendingReviewSubmissions, isEmpty);
        expect(store.submissions.length, equals(1));
        expect(store.submissions.first.officerName, equals(officer.fullName));
      },
    );

    test(
      'Store actions addStaffAndLinkReview, replaceStaffNameInCodeAndLinkReview, and deleteManualReview work accurately',
      () async {
        final officer = _officer();
        final admin = _admin();
        final subScores = {
          for (var p = 0; p < DailySheetService.subParamRows.length; p++)
            p: List<double>.filled(
              DailySheetService.subParamRows[p].length,
              3.2,
            ),
        };
        final revAdd = AssessmentSubmission(
          id: 'rev_add_1',
          teacherId: 'manual_add',
          enteredTeacherName: 'BRAND NEW TEACHER',
          officerId: officer.id,
          officerName: officer.fullName,
          category: AssessmentCategory.secondary,
          weekNumber: 2,
          cycleNumber: 1,
          dayOfWeek: 'Tuesday',
          date: DateTime(2026, 9, 22),
          classRoom: 'SSS 2A',
          subject: 'Mathematics',
          subScores: subScores,
          isDraft: true,
          assessmentContext: AssessmentSubmission.contextManualReviewPending,
          submissionMethod: 'excel_upload',
        );
        final revReplace = AssessmentSubmission(
          id: 'rev_rep_1',
          teacherId: 'manual_rep',
          enteredTeacherName: 'REPLACEMENT TEACHER',
          officerId: officer.id,
          officerName: officer.fullName,
          category: AssessmentCategory.nurseryPrimary,
          weekNumber: 2,
          cycleNumber: 1,
          dayOfWeek: 'Wednesday',
          date: DateTime(2026, 9, 23),
          classRoom: 'Basic 3B',
          subject: 'English Language',
          subScores: subScores,
          isDraft: true,
          assessmentContext: AssessmentSubmission.contextManualReviewPending,
          submissionMethod: 'excel_upload',
        );
        final revDelete = AssessmentSubmission(
          id: 'rev_del_1',
          teacherId: 'manual_del',
          enteredTeacherName: 'JUNK ENTRY',
          officerId: officer.id,
          officerName: officer.fullName,
          category: AssessmentCategory.secondary,
          weekNumber: 2,
          cycleNumber: 1,
          dayOfWeek: 'Thursday',
          date: DateTime(2026, 9, 24),
          classRoom: 'SSS 2A',
          subject: 'Mathematics',
          subScores: subScores,
          isDraft: true,
          assessmentContext: AssessmentSubmission.contextManualReviewPending,
          submissionMethod: 'excel_upload',
        );

        final store = AppraisalStore(offlineTestMode: true)
          ..seedTestSession(
            user: admin,
            staff: _sampleStaff(),
            pendingReviews: [revAdd, revReplace, revDelete],
          );

        // Add Teacher to Staff & link
        await store.addStaffAndLinkReview(
          review: revAdd,
          newStaff: const StaffMember(
            id: '',
            staffCode: 'SEC-99',
            name: 'BRAND NEW TEACHER EDITED',
            department: 'Academic',
            staffGroup: 'Physical Sciences',
            schoolSection: 'SENIOR_SECONDARY',
          ),
        );
        expect(
          store.staffRegistry.any((s) => s.staffCode == 'SEC-99' && s.name == 'BRAND NEW TEACHER EDITED'),
          isTrue,
        );
        expect(
          store.submissions.any((s) => s.matchedTeacherName == 'BRAND NEW TEACHER EDITED'),
          isTrue,
        );

        // Replace Teacher in Code & link
        final target = store.staffRegistry.firstWhere((s) => s.staffCode == 'PRI-01');
        await store.replaceStaffNameInCodeAndLinkReview(
          review: revReplace,
          targetStaff: target,
          newName: 'REPLACEMENT TEACHER',
        );
        expect(
          store.staffRegistry.firstWhere((s) => s.staffCode == 'PRI-01').name,
          equals('REPLACEMENT TEACHER'),
        );
        expect(
          store.submissions.any((s) => s.teacherCode == 'PRI-01' && s.matchedTeacherName == 'REPLACEMENT TEACHER'),
          isTrue,
        );

        // Delete remaining review
        await store.deleteManualReview(revDelete);
        expect(store.pendingReviewSubmissions, isEmpty);
      },
    );
  });
}
