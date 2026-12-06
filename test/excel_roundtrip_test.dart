import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/data/school_roster.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/services/allocation_engine.dart';
import 'package:jc_appraisal_app/services/allocation_excel_service.dart';
import 'package:jc_appraisal_app/services/appraisal_excel_service.dart';
import 'package:jc_appraisal_app/services/daily_sheet_service.dart';
import 'package:jc_appraisal_app/services/ooxml_template_engine.dart';
import 'package:jc_appraisal_app/services/scoring_engine.dart';

Uint8List _readTemplate(String filename) {
  return File('lib/TEMPLATE/$filename').readAsBytesSync();
}

List<UserProfile> _testOfficers() {
  const names = [
    'IFEANYI',
    'FAITH',
    'CHISOM',
    'GIFT',
    'ESTHER',
    'CHIAMAKA',
    'K.K',
    'VERA',
    'UZOMA',
    'HAPPINESS',
    'GEOFREY',
    'SUNDAY',
    'FANEN',
    'PRINCEWILL',
    'JOSEPH N.',
    'JOSEPH P.',
    'EDIDIONG',
    'CORDELIA',
    'ADESESOLA',
  ];
  return [
    for (var i = 0; i < names.length; i++)
      UserProfile(
        id: 'off-$i',
        email: 'off$i@jcbest.edu.ng',
        fullName: names[i],
        role: UserRole.directorate,
        dutyMode: i.isEven ? DutyMode.controlRoom : DutyMode.classAssessment,
        status: AccountStatus.active,
        createdAt: DateTime(2026, 9, 1),
      ),
  ];
}

void main() {
  const config = AppraisalConfig();

  group('General Allocations Official Template Round-Trip & Smart Import Validator', () {
    test('Exports official template, round-trips untouched with 0 diffs, and detects single-cell edit accurately', () async {
      final officers = _testOfficers();
      final allocTemplate = _readTemplate('JCBest_General_Allocations_Template.xlsx');

      final generated = AllocationEngine.generateAllocationPlan(
        officers: officers,
        teachers: kSeedTeachers,
        config: config,
      );

      final exportedBytes = await AllocationExcelService.exportAllocationsWorkbook(
        slots: generated,
        teachers: kSeedTeachers,
        config: config,
        templateBytes: allocTemplate,
      );
      _maybeDump('01_General_Allocations.xlsx', exportedBytes);
      expect(exportedBytes.isNotEmpty, isTrue);

      // Verify exact official tabs & 19 position rows preserved untouched
      final reader = OoxmlWorkbookReader.fromBytes(exportedBytes);
      expect(
        reader.sheetOrder,
        equals([
          'WEEKDAY ASSESSMENT',
          'SATURDAY ASSESSMENT',
          'NIGHT ASSESSMENT',
        ]),
      );
      final weekdayData = reader.sheets['WEEKDAY ASSESSMENT']!;
      expect(weekdayData.textOf('A6'), equals('NURSERY CONT.ROOM/PHYSICAL'));
      expect(weekdayData.textOf('A24'), equals('CLASSROOM (SEC)'));

      // 1. Untouched re-import -> 0 errors, 0 diffs!
      final cleanDiff = AllocationExcelService.parseAndDiffAllocationsWorkbook(
        bytes: exportedBytes,
        existingSlots: generated,
        profiles: officers,
        teachers: kSeedTeachers,
        config: config,
      );
      expect(cleanDiff.hasErrors, isFalse, reason: cleanDiff.errors.join('\n'));
      expect(cleanDiff.diffs, isEmpty);
      expect(cleanDiff.parsedSlots.length, equals(generated.length));

      // 2. Edit a single officer cell in Week 2 Monday (G6) -> swap two officers
      //    so neither is double-booked (G6 <-> G7)
      final wb = OoxmlTemplateWorkbook.fromBytes(exportedBytes);
      final oldG6 = weekdayData.textOf('G6');
      final oldG7 = weekdayData.textOf('G7');
      expect(oldG6, isNotEmpty);
      expect(oldG7, isNotEmpty);
      expect(oldG6, isNot(equals(oldG7)));

      final sheet = wb.sheet('WEEKDAY ASSESSMENT');
      sheet.setString('G6', oldG7);
      sheet.setString('G7', oldG6);
      final editedBytes = wb.encode();

      final editDiff = AllocationExcelService.parseAndDiffAllocationsWorkbook(
        bytes: editedBytes,
        existingSlots: generated,
        profiles: officers,
        teachers: kSeedTeachers,
        config: config,
      );
      expect(editDiff.hasErrors, isFalse, reason: editDiff.errors.join('\n'));
      expect(editDiff.modifiedCount, equals(2));
      expect(editDiff.addedCount, equals(0));
      expect(editDiff.removedCount, equals(0));
    });

    test('Smart Import Validator catches exact Sheet!Cell errors with actionable fix recommendations', () async {
      final officers = _testOfficers();
      final allocTemplate = _readTemplate('JCBest_General_Allocations_Template.xlsx');
      final generated = AllocationEngine.generateAllocationPlan(
        officers: officers,
        teachers: kSeedTeachers,
        config: config,
      );
      final exportedBytes = await AllocationExcelService.exportAllocationsWorkbook(
        slots: generated,
        teachers: kSeedTeachers,
        config: config,
        templateBytes: allocTemplate,
      );

      final wb = OoxmlTemplateWorkbook.fromBytes(exportedBytes);
      final weekday = wb.sheet('WEEKDAY ASSESSMENT');

      // Defect 1: Corrupt date header at G5
      weekday.setString('G5', 'INVALID-DATE');
      // Defect 2: Numeric staff codes accidentally typed into officer column D8
      weekday.setString('D8', '12, 15, 22');
      // Defect 3: Double-book FAITH in E6 and E10 on same day
      weekday.setString('E6', 'FAITH');
      weekday.setString('E10', 'FAITH');
      // Defect 4: Typo officer name "IFENYI" at C9 (should suggest "IFEANYI")
      weekday.setString('C9', 'IFENYI');
      // Defect 5: Unbalanced parenthesis in code cell B13
      weekday.setString('B13', 'SEC (14, 15, 16');

      final brokenBytes = wb.encode();
      final diff = AllocationExcelService.parseAndDiffAllocationsWorkbook(
        bytes: brokenBytes,
        existingSlots: generated,
        profiles: officers,
        teachers: kSeedTeachers,
        config: config,
      );

      expect(diff.hasErrors, isTrue);

      // Verify exact cell diagnostics for all 5 injected mistakes
      final g5Err = diff.errorIssues
          .where((i) => i.sheetName == 'WEEKDAY ASSESSMENT' && i.cellRef == 'G5')
          .toList();
      expect(g5Err, isNotEmpty);
      expect(g5Err.first.row, equals(5));
      expect(g5Err.first.columnLetter, equals('G'));
      expect(g5Err.first.problem.toLowerCase(), contains('date'));

      final d8Err = diff.errorIssues
          .where((i) => i.sheetName == 'WEEKDAY ASSESSMENT' && i.cellRef == 'D8')
          .toList();
      expect(d8Err, isNotEmpty);
      expect(d8Err.first.recommendation, contains('Column B'));

      final doubleBookErr = diff.errorIssues
          .where(
            (i) =>
                i.sheetName == 'WEEKDAY ASSESSMENT' &&
                i.cellRef == 'E10' &&
                i.problem.toLowerCase().contains('double-booking'),
          )
          .toList();
      expect(doubleBookErr, isNotEmpty);
      expect(doubleBookErr.first.problem, contains('E6'));

      final typoErr = diff.errorIssues
          .where((i) => i.sheetName == 'WEEKDAY ASSESSMENT' && i.cellRef == 'C9')
          .toList();
      expect(typoErr, isNotEmpty);
      expect(typoErr.first.recommendation, contains('IFEANYI'));

      final parenErr = diff.errorIssues
          .where((i) => i.sheetName == 'WEEKDAY ASSESSMENT' && i.cellRef == 'B13')
          .toList();
      expect(parenErr, isNotEmpty);
      expect(parenErr.first.problem.toLowerCase(), contains('parenthes'));
    });
  });

  group('All 6 Official Assessment Templates Export & Visual/Formula Preservation', () {
    test('All 6 templates populate cleanly, keep logos/formulas intact, and emit zero externalLinks', () async {
      final officers = _testOfficers();
      final submissions = buildSeedSubmissions();

      // Add explicit leadership roles to test teachers so HOD / Principal sheets populate
      final teachersWithLeadership = kSeedTeachers.map((t) {
        if (t.code == 'SEC-01') {
          return t.copyWith(
            leadershipRole: TeacherLeadershipRole.hod.dbValue,
            isHod: true,
            isHeadStaff: true,
          );
        }
        if (t.code == 'SEC-02') {
          return t.copyWith(
            leadershipRole:
                TeacherLeadershipRole.vicePrincipalSeniorSecondary.dbValue,
            isHeadStaff: true,
          );
        }
        if (t.code == 'PRI-25') {
          return t.copyWith(
            leadershipRole:
                TeacherLeadershipRole.headTeacherSeniorPrimary.dbValue,
            isHeadStaff: true,
          );
        }
        return t;
      }).toList();

      // 1. Daily Assessment Template
      final dailyBytes = await AppraisalExcelService.exportDailyAssessmentWorkbook(
        officerName: '',
        weekNumber: 7,
        submissions: submissions,
        teachers: teachersWithLeadership,
        config: config,
        templateBytes: _readTemplate('JCBest_Daily_Assessment_Template.xlsx'),
      );
      _maybeDump('02_Daily_Admin.xlsx', dailyBytes);
      _assertValidOfficialArchive(dailyBytes);
      final dailyReader = OoxmlWorkbookReader.fromBytes(dailyBytes);
      expect(
        dailyReader.sheetOrder,
        containsAll([
          'MONDAY',
          'M. COLLATION',
          'TUESDAY',
          'T. COLLATION',
          'WEDNESDAY',
          'W. COLLATION',
          'THURSDAY',
          'TH. COLLATION',
          'SATURDAY',
          'S. COLLATION',
          'NIGHT',
          'N.COLLATION',
        ]),
      );
      // Verify SUM formula in MONDAY parameter 1 total row (Row 15) is untouched!
      final monTotal = dailyReader.sheets['MONDAY']!.cell('D15');
      expect(monTotal?.formula, isNotNull);
      expect(monTotal!.formula!.toUpperCase(), contains('SUM'));

      // 2. Nursery / Primary Assessment Template (4/113)
      final nurPriBytes = await AppraisalExcelService.exportNurPriWorkbook(
        teachers: teachersWithLeadership,
        submissions: submissions,
        config: config,
        officers: officers,
        templateBytes:
            _readTemplate('JCBest_Nursery_Primary_Assessment_Template.xlsx'),
      );
      _maybeDump('03_Nursery_Primary.xlsx', nurPriBytes);
      _assertValidOfficialArchive(nurPriBytes);
      final nurPriReader = OoxmlWorkbookReader.fromBytes(nurPriBytes);
      expect(
        nurPriReader.sheetOrder,
        containsAll(['Dept. Monthly AVG.', 'WEEKLY AVERAGE']),
      );
      // Template placeholder 'Teacher name' replaced with real teacher tabs
      expect(nurPriReader.sheetOrder, isNot(contains('Teacher name')));
      expect(nurPriReader.sheetOrder.length, greaterThan(5));
      // Verify a cloned teacher sheet preserves exact 4/113 formula
      final firstNurTeacherSheet = nurPriReader.sheets[nurPriReader.sheetOrder[2]]!;
      final has4113 = firstNurTeacherSheet.cells.values
          .any((c) => (c.formula ?? '').contains('113'));
      expect(has4113, isTrue, reason: 'Cloned Nur/Pri teacher sheet must retain 4/113 formula');

      // 3. Secondary Assessment Template (4/115 + Principals + HODs)
      final secBytes = await AppraisalExcelService.exportSecWorkbook(
        teachers: teachersWithLeadership,
        submissions: submissions,
        config: config,
        officers: officers,
        templateBytes:
            _readTemplate('JCBest_Secondary_Assessment_Template.xlsx'),
      );
      _maybeDump('04_Secondary.xlsx', secBytes);
      _assertValidOfficialArchive(secBytes);
      final secReader = OoxmlWorkbookReader.fromBytes(secBytes);
      expect(
        secReader.sheetOrder,
        containsAll(['Dept. Monthly AVG.SEC', 'WEEKLY AVERAGE']),
      );
      expect(secReader.sheetOrder, isNot(contains('Teacher name')));
      final firstSecTeacherSheet = secReader.sheets[secReader.sheetOrder[2]]!;
      final has4115 = firstSecTeacherSheet.cells.values
          .any((c) => (c.formula ?? '').contains('115'));
      expect(has4115, isTrue, reason: 'Cloned Secondary teacher sheet must retain 4/115 formula');

      // 4. Night Assessment Template (MUST preserve all 4 embedded images!)
      final nightBytes = await AppraisalExcelService.exportNightSchoolWorkbook(
        teachers: teachersWithLeadership,
        submissions: submissions,
        config: config,
        officers: officers,
        templateBytes: _readTemplate('JCBest_Night_Assessment_Template.xlsx'),
      );
      _maybeDump('05_Night.xlsx', nightBytes);
      _assertValidOfficialArchive(nightBytes, minImages: 4);
      final nightReader = OoxmlWorkbookReader.fromBytes(nightBytes);
      expect(
        nightReader.sheetOrder,
        equals(['GENERAL AVERAGE', 'MALE INPUTATIONS', 'FEMALE INPUTATIONS']),
      );

      // 5. Saturday Assessment Template (MUST preserve all 6 embedded images!)
      final satBytes = await AppraisalExcelService.exportSaturdaySchoolWorkbook(
        teachers: teachersWithLeadership,
        submissions: submissions,
        config: config,
        officers: officers,
        templateBytes:
            _readTemplate('JCBest_Saturday_Assessment_Template.xlsx'),
      );
      _maybeDump('06_Saturday.xlsx', satBytes);
      _assertValidOfficialArchive(satBytes, minImages: 6);
      final satReader = OoxmlWorkbookReader.fromBytes(satBytes);
      expect(
        satReader.sheetOrder,
        equals([
          'GENERAL AVERAGE',
          'PRIMARY INPUTATIONS',
          'SECONDARY INPUTATIONS',
        ]),
      );

      // 6. Final Teachers' Appraisal Master Template
      final masterBytes = await AppraisalExcelService.exportMasterAppraisalWorkbook(
        teachers: teachersWithLeadership,
        submissions: submissions,
        config: config,
        templateBytes:
            _readTemplate('JCBest_Teachers_Appraisal_Template.xlsx'),
      );
      _maybeDump('07_Teachers_Appraisal.xlsx', masterBytes);
      _assertValidOfficialArchive(masterBytes);
      final masterReader = OoxmlWorkbookReader.fromBytes(masterBytes);
      expect(
        masterReader.sheetOrder,
        equals([
          '10 PARAMETERS',
          'NURSERY-PRIMARY SCHOOL AVERAGE',
          'SECONDARY SCHOOL AVERAGE',
        ]),
      );
      // Verify SECONDARY SCHOOL AVERAGE contains our HOD in HEADS OF DEPARTMENT section
      final secAvg = masterReader.sheets['SECONDARY SCHOOL AVERAGE']!;
      final hasHodEntry = secAvg.cells.values.any(
        (c) => c.text.toUpperCase().contains('OBIDINMA IFEANYI'),
      );
      expect(hasHodEntry, isTrue);
    });
  });

  group('Teacher Leadership Roles (HOD / Principals / Head Staff)', () {
    test('HOD and Principals/Head Teachers automatically classify as Head Staff & compute HOD composite scores', () {
      const regular = StaffMember(
        id: 'st-1',
        staffCode: 'SEC-10',
        name: 'REGULAR TEACHER',
        department: 'Academic',
        staffGroup: 'PHYSICAL SCIENCES',
      );
      expect(regular.isHod, isFalse);
      expect(regular.isHeadStaff, isFalse);

      const hod = StaffMember(
        id: 'st-2',
        staffCode: 'SEC-01',
        name: 'OBIDINMA IFEANYI',
        department: 'Academic',
        staffGroup: 'PHYSICAL SCIENCES',
        leadershipRole: TeacherLeadershipRole.hod,
      );
      expect(hod.isHod, isTrue);
      expect(hod.isHeadStaff, isTrue);
      expect(hod.hodDepartment, equals('PHYSICAL SCIENCES'));

      for (final lead in [
        TeacherLeadershipRole.vicePrincipalJuniorSecondary,
        TeacherLeadershipRole.vicePrincipalSeniorSecondary,
        TeacherLeadershipRole.headTeacherJuniorPrimary,
        TeacherLeadershipRole.headTeacherSeniorPrimary,
      ]) {
        final staff = StaffMember(
          id: 'st-${lead.name}',
          staffCode: 'LD-1',
          name: 'LEADER',
          department: 'Academic',
          leadershipRole: lead,
        );
        expect(staff.isHeadStaff, isTrue);
        expect(staff.isHod, isFalse);
        // Round-trip JSON serialization preserves leadershipRole & isHeadStaff
        final rt = StaffMember.fromJson(staff.toJson());
        expect(rt.leadershipRole, equals(lead));
        expect(rt.isHeadStaff, isTrue);
      }

      // Compute HOD composite score: TOTAL = HOD + DEPT, AVERAGE = TOTAL / 2
      final hodTeacher = kSeedTeachers
          .firstWhere((t) => t.code == 'SEC-01')
          .copyWith(
            leadershipRole: TeacherLeadershipRole.hod.dbValue,
            isHod: true,
            isHeadStaff: true,
          );
      final peers = kSeedTeachers.map((t) {
        return t.code == 'SEC-01' ? hodTeacher : t;
      }).toList();

      final hodSummaries = ScoringEngine.computeHodSummaries(
        teachers: peers,
        submissions: buildSeedSubmissions(),
        category: AssessmentCategory.secondary,
        config: config,
      );
      expect(hodSummaries.length, equals(1));
      final summary = hodSummaries.first;
      expect(summary.teacher.code, equals('SEC-01'));
      expect(
        summary.total,
        closeTo(summary.hodPersonalAverage + summary.departmentAverage, 0.0001),
      );
      expect(
        summary.average,
        closeTo(
          (summary.hodPersonalAverage + summary.departmentAverage) / 2.0,
          0.0001,
        ),
      );
    });
  });

  group('Officer Personalized Daily Sheet Download & Content-Based Smart Upload', () {
    test('Generates protected (12345678) sheet with per-teacher Class & Dept Subject dropdowns and uploads accurately by content', () async {
      final officer = _testOfficers().first; // IFEANYI
      final dailyTpl = _readTemplate('JCBest_Daily_Assessment_Template.xlsx');

      // Allocate a Secondary Physical Sciences teacher AND a moved Primary Languages teacher
      // to the same officer on Week 2 Monday so per-column Class & Subject filtering is verified!
      final slots = [
        AllocationSlot(
          id: 'slot-mix-1',
          termTitle: config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Monday',
          scheduledDate: DateTime(2026, 9, 21),
          category: AssessmentCategory.secondary,
          positionLabel: 'CLASSROOM (SEC)',
          dutyMode: DutyMode.classAssessment,
          officerId: officer.id,
          officerName: officer.fullName,
          department: 'PHYSICAL SCIENCES DEPARTMENT; UK COLLEGE',
          staffCodes: const ['SEC-01', 'PRI-01'],
        ),
      ];

      const classes = [
        SchoolClass(id: 'c-nur', name: 'Nursery 1A', section: 'NURSERY'),
        SchoolClass(id: 'c-pri', name: 'Basic 3B', section: 'PRIMARY'),
        SchoolClass(id: 'c-sec', name: 'SSS 2A', section: 'SENIOR_SECONDARY'),
      ];
      const subjects = [
        SchoolSubject(
          id: 's-phy',
          name: 'Physics',
          code: 'PHY',
          disciplineGroup: 'Physical Sciences',
        ),
        SchoolSubject(
          id: 's-eng',
          name: 'English Language',
          code: 'ENG',
          disciplineGroup: 'Languages',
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
        templateBytes: dailyTpl,
      );
      _maybeDump('08_Officer_Daily_Sheet.xlsx', exported);
      _assertValidOfficialArchive(exported);

      final reader = OoxmlWorkbookReader.fromBytes(exported);
      expect(reader.sheets.containsKey('_LISTS'), isTrue);
      final mon = reader.sheets['MONDAY']!;
      expect(mon.textOf('H4'), equals('WEEK: 2'));
      expect(mon.textOf('M4'), equals('IFEANYI'));
      expect(mon.textOf('C7'), equals('TEACHER NAME'));
      expect(mon.textOf('C8'), equals('CLASS'));
      expect(mon.textOf('C9'), equals('SUBJECT'));
      // Natural sort puts PRI-01 in D7 and SEC-01 in E7
      expect(mon.textOf('D7'), contains('PRI-01'));
      expect(mon.textOf('E7'), contains('SEC-01'));

      // Verify _LISTS has distinct filtered lists (Primary class vs Secondary class, Languages vs Physical Sciences)
      final listsText = reader.sheets['_LISTS']!.cells.values
          .map((c) => c.text)
          .toSet();
      expect(listsText, containsAll(['Basic 3B', 'SSS 2A', 'English Language', 'Physics']));

      // Simulate officer filling Class, Subject, and all 49 sub-parameter scores for Col D (PRI-01)
      final wb = OoxmlTemplateWorkbook.fromBytes(exported);
      final monEdit = wb.sheet('MONDAY');
      monEdit.setString('D8', 'Basic 3B');
      monEdit.setString('D9', 'English Language');
      for (final group in DailySheetService.subParamRows) {
        for (final r in group) {
          monEdit.setNumber('D$r', 3.5);
        }
      }
      final filledBytes = wb.encode();

      // Upload by content (filename completely ignored!)
      final importRes = DailySheetService.parseDailyAssessmentWorkbook(
        bytes: filledBytes,
        currentUser: officer,
        teachers: kSeedTeachers,
        staffRegistry: const [],
        classes: classes,
        subjects: subjects,
        existingSubmissions: const [],
        config: config,
      );
      expect(importRes.hasErrors, isFalse, reason: importRes.errorIssues.map((e) => e.toSummaryLine()).join('\n'));
      expect(importRes.detectedWeek, equals(2));
      expect(importRes.submissions.length, equals(1));
      final sub = importRes.submissions.first;
      expect(sub.teacherCode, equals('PRI-01'));
      expect(sub.classRoom, equals('Basic 3B'));
      expect(sub.subject, equals('English Language'));
      expect(sub.isExcelUpload, isTrue);
      expect(sub.methodBadgeLabel, equals('Excel Upload'));

      // Verify missing Class & out-of-range score emit exact Sheet!Cell diagnostics
      final badWb = OoxmlTemplateWorkbook.fromBytes(filledBytes);
      final badMon = badWb.sheet('MONDAY');
      badMon.clearCell('D8'); // missing Class
      badMon.setNumber('D10', 4.8); // > 4.0
      final badRes = DailySheetService.parseDailyAssessmentWorkbook(
        bytes: badWb.encode(),
        currentUser: officer,
        teachers: kSeedTeachers,
        staffRegistry: const [],
        classes: classes,
        subjects: subjects,
        existingSubmissions: const [],
        config: config,
      );
      expect(badRes.hasErrors, isTrue);
      expect(badRes.errorIssues.any((i) => i.cellRef == 'D8'), isTrue);
      expect(badRes.errorIssues.any((i) => i.cellRef == 'D10'), isTrue);
    });
  });
}

void _maybeDump(String name, Uint8List bytes) {
  final dir = Platform.environment['VERIFY_EXCEL_OUT'];
  if (dir == null || dir.isEmpty) return;
  Directory(dir).createSync(recursive: true);
  File('$dir${Platform.pathSeparator}$name').writeAsBytesSync(bytes);
}

void _assertValidOfficialArchive(Uint8List bytes, {int minImages = 0}) {
  expect(bytes.isNotEmpty, isTrue);
  final archive = ZipDecoder().decodeBytes(bytes);
  final names = archive.map((f) => f.name).toSet();

  expect(names, contains('xl/workbook.xml'));
  expect(names, contains('xl/styles.xml'));
  expect(
    names.any((n) => n.startsWith('xl/externalLinks/')),
    isFalse,
    reason: 'Exported workbook must contain zero stale externalLinks',
  );

  if (minImages > 0) {
    final mediaCount = names.where((n) => n.startsWith('xl/media/')).length;
    expect(
      mediaCount,
      greaterThanOrEqualTo(minImages),
      reason: 'Template media/logos must be preserved intact',
    );
  }

  // Verify workbook.xml sets fullCalcOnLoad="1"
  final wbFile = archive.firstWhere((f) => f.name == 'xl/workbook.xml');
  final wbXml = String.fromCharCodes(wbFile.content as List<int>);
  expect(wbXml, contains('fullCalcOnLoad="1"'));
}
