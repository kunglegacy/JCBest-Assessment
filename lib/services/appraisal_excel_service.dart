import 'dart:typed_data';
import 'package:excel/excel.dart';
import '../models/assessment_models.dart';
import 'scoring_engine.dart';

/// Generates properly formatted multi-sheet Excel (`.xlsx`) workbooks for:
/// 1. Nursery/Primary Assessment (`NUR-PRI ASSESSMENT.xlsx`)
/// 2. Secondary Assessment (`SEC ASSESSMENT.xlsx`)
/// 3. Night School Assessment (`NIGHT SCHOOL ASSESSMENT.xlsx`)
/// 4. Saturday School Assessment (`SATURDAY SCHOOL ASSESSMENT.xlsx`)
/// 5. Master Teacher Appraisal (`FIRST TERM TEACHER'S APPRAISAL MASTER.xlsx`)
///    matching `FIRST TERM 2627 TEACHER'S APPRAISAL (2).xlsx`
/// 6. Per-Officer Offline Backup (`<OFFICER>_OFFLINE_ASSESSMENTS.xlsx`)
class AppraisalExcelService {
  const AppraisalExcelService._();

  static final CellStyle _titleStyle = CellStyle(
    bold: true,
    fontSize: 13,
    fontColorHex: ExcelColor.white,
    backgroundColorHex: ExcelColor.fromHexString('#0F172A'),
    horizontalAlign: HorizontalAlign.Center,
    verticalAlign: VerticalAlign.Center,
  );

  static final CellStyle _deptStyle = CellStyle(
    bold: true,
    fontSize: 11,
    fontColorHex: ExcelColor.fromHexString('#0F172A'),
    backgroundColorHex: ExcelColor.fromHexString('#BAE6FD'),
    horizontalAlign: HorizontalAlign.Left,
    verticalAlign: VerticalAlign.Center,
  );

  static final CellStyle _headerStyle = CellStyle(
    bold: true,
    fontSize: 10,
    fontColorHex: ExcelColor.white,
    backgroundColorHex: ExcelColor.fromHexString('#1E293B'),
    horizontalAlign: HorizontalAlign.Center,
    verticalAlign: VerticalAlign.Center,
    textWrapping: TextWrapping.WrapText,
  );

  static final CellStyle _avgRowStyle = CellStyle(
    bold: true,
    fontSize: 10,
    fontColorHex: ExcelColor.fromHexString('#064E3B'),
    backgroundColorHex: ExcelColor.fromHexString('#D1FAE5'),
  );

  static final CellStyle _boldStyle = CellStyle(bold: true);

  // ---------------------------------------------------------------------------
  // 0. SINGLE DEPARTMENT EXCEL WORKBOOK (Replaces legacy CSV export)
  // ---------------------------------------------------------------------------
  static Uint8List exportSingleDepartmentWorkbook({
    required DepartmentAppraisalReport report,
    required AppraisalConfig config,
  }) {
    final excel = Excel.createExcel();
    final safeSheetName = report.departmentName
        .replaceAll(RegExp(r'[:\\/?*\[\]]'), '')
        .trim();
    final sheetName = safeSheetName.length > 31
        ? safeSheetName.substring(0, 31)
        : (safeSheetName.isEmpty ? 'DEPARTMENT' : safeSheetName);

    _buildProgramRankingSheet(
      sheet: excel[sheetName],
      title: config.schoolName,
      subtitle: '${config.termTitle} — ${report.category.label.toUpperCase()}',
      reports: [report],
      useShortHeaders: true,
    );

    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }
    return Uint8List.fromList(excel.save() ?? const []);
  }

  // ---------------------------------------------------------------------------
  // 1. NURSERY / PRIMARY ASSESSMENT WORKBOOK
  // ---------------------------------------------------------------------------
  static Uint8List exportNurPriWorkbook({
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
  }) {
    final excel = Excel.createExcel();
    final reports = ScoringEngine.computeDepartmentReports(
      category: AssessmentCategory.nurseryPrimary,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );

    _buildProgramRankingSheet(
      sheet: excel['Dept. Monthly AVG.'],
      title: config.schoolName,
      subtitle: '${config.termTitle} — NURSERY / PRIMARY ASSESSMENT',
      reports: reports,
      useShortHeaders: false,
    );
    _buildWeeklyCycleSheet(
      sheet: excel['WEEKLY AVERAGE'],
      title: config.schoolName,
      subtitle: '${config.termTitle} — NURSERY / PRIMARY CYCLE BREAKDOWN',
      reports: reports,
    );
    _buildRawSubmissionsSheet(
      sheet: excel['RAW SUBMISSIONS'],
      title: '${config.schoolName} — NUR-PRI RAW EVALUATOR SUBMISSIONS',
      category: AssessmentCategory.nurseryPrimary,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );

    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }
    return Uint8List.fromList(excel.save() ?? const []);
  }

  // ---------------------------------------------------------------------------
  // 2. SECONDARY ASSESSMENT WORKBOOK
  // ---------------------------------------------------------------------------
  static Uint8List exportSecWorkbook({
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
  }) {
    final excel = Excel.createExcel();
    final reports = ScoringEngine.computeDepartmentReports(
      category: AssessmentCategory.secondary,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );

    _buildProgramRankingSheet(
      sheet: excel['Dept. Monthly AVG.SEC'],
      title: config.schoolName,
      subtitle: '${config.termTitle} — SECONDARY SCHOOL ASSESSMENT',
      reports: reports,
      useShortHeaders: false,
    );
    _buildWeeklyCycleSheet(
      sheet: excel['WEEKLY AVERAGE'],
      title: config.schoolName,
      subtitle: '${config.termTitle} — SECONDARY CYCLE BREAKDOWN',
      reports: reports,
    );
    _buildRawSubmissionsSheet(
      sheet: excel['RAW SUBMISSIONS'],
      title: '${config.schoolName} — SECONDARY RAW EVALUATOR SUBMISSIONS',
      category: AssessmentCategory.secondary,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );

    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }
    return Uint8List.fromList(excel.save() ?? const []);
  }

  // ---------------------------------------------------------------------------
  // 3. NIGHT SCHOOL ASSESSMENT WORKBOOK
  // ---------------------------------------------------------------------------
  static Uint8List exportNightSchoolWorkbook({
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
  }) {
    final excel = Excel.createExcel();
    final reports = ScoringEngine.computeDepartmentReports(
      category: AssessmentCategory.nightSchool,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );

    _buildProgramRankingSheet(
      sheet: excel['GENERAL AVERAGE'],
      title: config.schoolName,
      subtitle: '${config.termTitle} — NIGHT CLASS ASSESSMENT (DIRECT AVG)',
      reports: reports,
      useShortHeaders: false,
    );

    final maleTeachers = teachers
        .where(
          (t) =>
              t.category == AssessmentCategory.nightSchool &&
              t.department == 'MALE STUDENT TUTOR',
        )
        .toList();
    final femaleTeachers = teachers
        .where(
          (t) =>
              t.category == AssessmentCategory.nightSchool &&
              t.department != 'MALE STUDENT TUTOR',
        )
        .toList();

    _buildInputationsSheet(
      sheet: excel['MALE INPUTATIONS'],
      title: '${config.schoolName} — NIGHT SCHOOL MALE TUTOR INPUTATIONS',
      teachers: maleTeachers,
      submissions: submissions,
      category: AssessmentCategory.nightSchool,
    );
    _buildInputationsSheet(
      sheet: excel['FEMALE INPUTATIONS'],
      title: '${config.schoolName} — NIGHT SCHOOL FEMALE TUTOR INPUTATIONS',
      teachers: femaleTeachers,
      submissions: submissions,
      category: AssessmentCategory.nightSchool,
    );

    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }
    return Uint8List.fromList(excel.save() ?? const []);
  }

  // ---------------------------------------------------------------------------
  // 4. SATURDAY SCHOOL ASSESSMENT WORKBOOK
  // ---------------------------------------------------------------------------
  static Uint8List exportSaturdaySchoolWorkbook({
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
  }) {
    final excel = Excel.createExcel();
    final reports = ScoringEngine.computeDepartmentReports(
      category: AssessmentCategory.saturdaySchool,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );

    _buildProgramRankingSheet(
      sheet: excel['GENERAL AVERAGE'],
      title: config.schoolName,
      subtitle: '${config.termTitle} — SATURDAY SCHOOL ASSESSMENT (DIRECT AVG)',
      reports: reports,
      useShortHeaders: false,
    );

    final priTeachers = teachers
        .where(
          (t) =>
              t.category == AssessmentCategory.saturdaySchool &&
              t.department == 'PRIMARY SCHOOL',
        )
        .toList();
    final secTeachers = teachers
        .where(
          (t) =>
              t.category == AssessmentCategory.saturdaySchool &&
              t.department != 'PRIMARY SCHOOL',
        )
        .toList();

    _buildInputationsSheet(
      sheet: excel['PRIMARY INPUTATIONS'],
      title: '${config.schoolName} — SATURDAY SCHOOL PRIMARY INPUTATIONS',
      teachers: priTeachers,
      submissions: submissions,
      category: AssessmentCategory.saturdaySchool,
    );
    _buildInputationsSheet(
      sheet: excel['SECONDARY INPUTATIONS'],
      title: '${config.schoolName} — SATURDAY SCHOOL SECONDARY INPUTATIONS',
      teachers: secTeachers,
      submissions: submissions,
      category: AssessmentCategory.saturdaySchool,
    );

    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }
    return Uint8List.fromList(excel.save() ?? const []);
  }

  // ---------------------------------------------------------------------------
  // 5. FINAL MASTER TEACHER'S APPRAISAL WORKBOOK
  //    Matches `FIRST TERM 2627 TEACHER'S APPRAISAL (2).xlsx`
  // ---------------------------------------------------------------------------
  static Uint8List exportMasterAppraisalWorkbook({
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
  }) {
    final excel = Excel.createExcel();

    _buildTenParametersSheet(excel['10 PARAMETERS']);

    final nurPriReports = ScoringEngine.computeDepartmentReports(
      category: AssessmentCategory.nurseryPrimary,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );
    _buildProgramRankingSheet(
      sheet: excel['NURSERY-PRIMARY SCHOOL AVERAGE'],
      title: config.schoolName,
      subtitle: '${config.termTitle} — NURSERY-PRIMARY SCHOOL AVERAGE (4/${config.nurPriDivisor.toStringAsFixed(0)})',
      reports: nurPriReports,
      useShortHeaders: true,
    );

    final secReports = ScoringEngine.computeDepartmentReports(
      category: AssessmentCategory.secondary,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );
    _buildProgramRankingSheet(
      sheet: excel['SECONDARY SCHOOL AVERAGE'],
      title: config.schoolName,
      subtitle: '${config.termTitle} — SECONDARY SCHOOL AVERAGE (4/${config.secDivisor.toStringAsFixed(0)})',
      reports: secReports,
      useShortHeaders: true,
    );

    final nightReports = ScoringEngine.computeDepartmentReports(
      category: AssessmentCategory.nightSchool,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );
    _buildProgramRankingSheet(
      sheet: excel['NIGHT SCHOOL AVERAGE'],
      title: config.schoolName,
      subtitle: '${config.termTitle} — NIGHT SCHOOL AVERAGE (DIRECT AVG)',
      reports: nightReports,
      useShortHeaders: true,
    );

    final satReports = ScoringEngine.computeDepartmentReports(
      category: AssessmentCategory.saturdaySchool,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );
    _buildProgramRankingSheet(
      sheet: excel['SATURDAY SCHOOL AVERAGE'],
      title: config.schoolName,
      subtitle: '${config.termTitle} — SATURDAY SCHOOL AVERAGE (DIRECT AVG)',
      reports: satReports,
      useShortHeaders: true,
    );

    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }
    return Uint8List.fromList(excel.save() ?? const []);
  }

  // ---------------------------------------------------------------------------
  // 6. PER-OFFICER OFFLINE ASSESSMENT BACKUP WORKBOOK
  // ---------------------------------------------------------------------------
  static Uint8List exportOfficerOfflineBackupWorkbook({
    required String officerName,
    required List<AssessmentSubmission> records,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
  }) {
    final excel = Excel.createExcel();
    final teacherMap = <String, TeacherProfile>{
      for (final t in teachers) t.id: t,
    };

    final summarySheet = excel['SUMMARY'];
    summarySheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: 20, rowIndex: 0),
    );
    _setCell(
      summarySheet,
      0,
      0,
      TextCellValue(
        '${config.schoolName} — OFFLINE BACKUP FOR OFFICER: $officerName',
      ),
      style: _titleStyle,
    );

    final headers = [
      'SYNC STATUS',
      'DATE',
      'WEEK',
      'CYCLE',
      'DAY',
      'PROGRAM',
      'CODE',
      'TEACHER NAME',
      'CLASS',
      'SUBJECT',
      'ABSENT',
      for (final p in kAssessmentRubric) p.shortHeader,
      'RAW TOTAL',
      'PROJECTED TOTAL',
      'NOTES',
    ];
    for (var c = 0; c < headers.length; c++) {
      _setCell(summarySheet, c, 2, TextCellValue(headers[c]), style: _headerStyle);
    }

    final sorted = List<AssessmentSubmission>.from(records)
      ..sort((a, b) => b.date.compareTo(a.date));

    for (var i = 0; i < sorted.length; i++) {
      final s = sorted[i];
      final r = i + 3;
      final t = teacherMap[s.teacherId];
      final projected = ScoringEngine.projectSingleSubmission(
        submission: s,
        config: config,
      );
      final projTotal = projected.fold<double>(0.0, (a, b) => a + b);

      _setCell(
        summarySheet,
        0,
        r,
        TextCellValue(s.isDraft ? 'DRAFT (OFFLINE)' : 'SUBMITTED'),
      );
      _setCell(
        summarySheet,
        1,
        r,
        TextCellValue(s.date.toIso8601String().split('T').first),
      );
      _setCell(summarySheet, 2, r, IntCellValue(s.weekNumber));
      _setCell(summarySheet, 3, r, IntCellValue(s.cycleNumber));
      _setCell(summarySheet, 4, r, TextCellValue(s.dayOfWeek));
      _setCell(summarySheet, 5, r, TextCellValue(s.category.shortLabel));
      _setCell(
        summarySheet,
        6,
        r,
        TextCellValue(s.teacherCode.isNotEmpty ? s.teacherCode : (t?.code ?? '')),
      );
      _setCell(summarySheet, 7, r, TextCellValue(t?.name ?? s.teacherId));
      _setCell(summarySheet, 8, r, TextCellValue(s.classRoom));
      _setCell(summarySheet, 9, r, TextCellValue(s.subject));
      _setCell(summarySheet, 10, r, TextCellValue(s.isAbsent ? 'ABSENT' : 'PRESENT'));
      for (var p = 0; p < 10; p++) {
        _setCell(
          summarySheet,
          11 + p,
          r,
          DoubleCellValue(double.parse(s.rawParameterTotal(p).toStringAsFixed(2))),
        );
      }
      _setCell(
        summarySheet,
        21,
        r,
        DoubleCellValue(double.parse(s.totalRawScore.toStringAsFixed(2))),
      );
      _setCell(
        summarySheet,
        22,
        r,
        DoubleCellValue(double.parse(projTotal.toStringAsFixed(4))),
      );
      _setCell(summarySheet, 23, r, TextCellValue(s.notes));
    }

    // Detail sheet with all 49 sub-parameter scores
    final detailSheet = excel['SUB-PARAMETER DETAIL'];
    _setCell(
      detailSheet,
      0,
      0,
      TextCellValue('49 SUB-PARAMETER MARKS BACKUP ($officerName)'),
      style: _titleStyle,
    );
    const dHeaders = [
      'SUBMISSION ID',
      'TEACHER CODE',
      'TEACHER NAME',
      'PARAMETER #',
      'PARAMETER',
      'SUB #',
      'SUB-PARAMETER DESCRIPTION',
      'MARK (0.0-4.0)',
    ];
    for (var c = 0; c < dHeaders.length; c++) {
      _setCell(detailSheet, c, 2, TextCellValue(dHeaders[c]), style: _headerStyle);
    }

    var dRow = 3;
    for (final s in sorted) {
      final t = teacherMap[s.teacherId];
      for (var p = 0; p < kAssessmentRubric.length; p++) {
        final param = kAssessmentRubric[p];
        final list = s.subScores[p] ?? const <double>[];
        for (var sp = 0; sp < param.subParameters.length; sp++) {
          final mark = s.isAbsent
              ? 0.0
              : (sp < list.length ? list[sp] : 0.0);
          _setCell(detailSheet, 0, dRow, TextCellValue(s.id));
          _setCell(
            detailSheet,
            1,
            dRow,
            TextCellValue(s.teacherCode.isNotEmpty ? s.teacherCode : (t?.code ?? '')),
          );
          _setCell(detailSheet, 2, dRow, TextCellValue(t?.name ?? s.teacherId));
          _setCell(detailSheet, 3, dRow, IntCellValue(param.number));
          _setCell(detailSheet, 4, dRow, TextCellValue(param.title));
          _setCell(detailSheet, 5, dRow, IntCellValue(sp + 1));
          _setCell(
            detailSheet,
            6,
            dRow,
            TextCellValue(param.subParameters[sp].title),
          );
          _setCell(detailSheet, 7, dRow, DoubleCellValue(mark));
          dRow++;
        }
      }
    }

    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }
    return Uint8List.fromList(excel.save() ?? const []);
  }

  // ---------------------------------------------------------------------------
  // SHARED SHEET BUILDERS
  // ---------------------------------------------------------------------------

  static void _buildTenParametersSheet(Sheet sheet) {
    _setCell(
      sheet,
      1,
      0,
      TextCellValue('10 PARAMETERS & 49 SUB-PARAMETERS RUBRIC'),
      style: _titleStyle,
    );
    _setCell(sheet, 0, 2, TextCellValue('S/N'), style: _headerStyle);
    _setCell(sheet, 1, 2, TextCellValue('PARAMETERS'), style: _headerStyle);
    _setCell(sheet, 2, 2, TextCellValue('UNIT WEIGHT'), style: _headerStyle);
    _setCell(
      sheet,
      3,
      2,
      TextCellValue('BREAK DOWN OF PARAMETERS'),
      style: _headerStyle,
    );

    var r = 4;
    for (final param in kAssessmentRubric) {
      final startRow = r;
      for (var i = 0; i < param.subParameters.length; i++) {
        if (i == 0) {
          _setCell(sheet, 0, r, IntCellValue(param.number), style: _boldStyle);
          _setCell(
            sheet,
            1,
            r,
            TextCellValue('${param.title.toUpperCase()} (${param.shortHeader})'),
            style: _boldStyle,
          );
          _setCell(sheet, 2, r, IntCellValue(param.unitWeight), style: _boldStyle);
        }
        _setCell(
          sheet,
          3,
          r,
          TextCellValue('${i + 1}. ${param.subParameters[i].title}'),
        );
        r++;
      }
      if (r - 1 > startRow) {
        sheet.merge(
          CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: startRow),
          CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: r - 1),
        );
      }
      r++;
    }
  }

  static void _buildProgramRankingSheet({
    required Sheet sheet,
    required String title,
    required String subtitle,
    required List<DepartmentAppraisalReport> reports,
    required bool useShortHeaders,
  }) {
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: 14, rowIndex: 0),
    );
    _setCell(sheet, 0, 0, TextCellValue(title), style: _titleStyle);

    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1),
      CellIndex.indexByColumnRow(columnIndex: 14, rowIndex: 1),
    );
    _setCell(sheet, 0, 1, TextCellValue(subtitle), style: _deptStyle);

    var r = 3;
    for (final report in reports) {
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: r),
        CellIndex.indexByColumnRow(columnIndex: 14, rowIndex: r),
      );
      _setCell(
        sheet,
        0,
        r,
        TextCellValue(report.departmentName),
        style: _deptStyle,
      );
      r++;

      final headers = [
        'S/N',
        'CODE',
        'NAME OF TEACHER',
        for (final p in kAssessmentRubric)
          useShortHeaders ? p.shortHeader : '${p.number}',
        'TOTAL',
        'AVERAGE',
      ];
      for (var c = 0; c < headers.length; c++) {
        _setCell(sheet, c, r, TextCellValue(headers[c]), style: _headerStyle);
      }
      r++;

      final firstTeacherRow = r + 1; // 1-based Excel row
      for (var i = 0; i < report.rankedTeachers.length; i++) {
        final tRes = report.rankedTeachers[i];
        final excelRow = r + 1;
        _setCell(sheet, 0, r, IntCellValue(i + 1));
        _setCell(sheet, 1, r, TextCellValue(tRes.teacher.code));
        _setCell(sheet, 2, r, TextCellValue(tRes.teacher.name));
        if (tRes.hasScores) {
          for (var p = 0; p < 10; p++) {
            _setCell(
              sheet,
              3 + p,
              r,
              DoubleCellValue(
                double.parse(tRes.finalByParameter[p].toStringAsFixed(6)),
              ),
            );
          }
          _setCell(sheet, 13, r, FormulaCellValue('SUM(D$excelRow:M$excelRow)'));
          _setCell(
            sheet,
            14,
            r,
            FormulaCellValue('IFERROR(AVERAGE(D$excelRow:M$excelRow),0)'),
          );
        }
        r++;
      }

      final lastTeacherRow = r; // 1-based Excel row of last teacher
      final avgExcelRow = r + 1;
      _setCell(sheet, 2, r, TextCellValue('AVERAGE'), style: _avgRowStyle);
      if (report.rankedTeachers.isNotEmpty) {
        const colLetters = ['D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M'];
        for (var p = 0; p < 10; p++) {
          final col = colLetters[p];
          _setCell(
            sheet,
            3 + p,
            r,
            FormulaCellValue('IFERROR(AVERAGE($col$firstTeacherRow:$col$lastTeacherRow),0)'),
            style: _avgRowStyle,
          );
        }
        _setCell(
          sheet,
          13,
          r,
          FormulaCellValue('SUM(D$avgExcelRow:M$avgExcelRow)'),
          style: _avgRowStyle,
        );
        _setCell(
          sheet,
          14,
          r,
          FormulaCellValue('IFERROR(AVERAGE(D$avgExcelRow:M$avgExcelRow),0)'),
          style: _avgRowStyle,
        );
      }
      r += 2;
    }
  }

  static void _buildWeeklyCycleSheet({
    required Sheet sheet,
    required String title,
    required String subtitle,
    required List<DepartmentAppraisalReport> reports,
  }) {
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 0),
    );
    _setCell(sheet, 0, 0, TextCellValue(title), style: _titleStyle);
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1),
      CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 1),
    );
    _setCell(sheet, 0, 1, TextCellValue(subtitle), style: _deptStyle);

    var r = 3;
    for (final report in reports) {
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: r),
        CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: r),
      );
      _setCell(sheet, 0, r, TextCellValue(report.departmentName), style: _deptStyle);
      r++;

      for (final res in report.rankedTeachers) {
        _setCell(
          sheet,
          0,
          r,
          TextCellValue('${res.teacher.code} — ${res.teacher.name}'),
          style: _boldStyle,
        );
        r++;
        final headers = [
          'CYCLE / METRIC',
          for (final p in kAssessmentRubric) p.shortHeader,
          'AVERAGE',
          'TOTAL',
        ];
        for (var c = 0; c < headers.length; c++) {
          _setCell(sheet, c, r, TextCellValue(headers[c]), style: _headerStyle);
        }
        r++;

        if (res.cycles.isEmpty) {
          _setCell(sheet, 0, r, TextCellValue('No evaluations logged'));
          r += 2;
          continue;
        }

        final firstCycleExcelRow = r + 1;
        for (final cyc in res.cycles) {
          final eRow = r + 1;
          _setCell(
            sheet,
            0,
            r,
            TextCellValue('CYCLE ${cyc.cycleNumber} (${cyc.evaluatorCount} evals)'),
          );
          for (var p = 0; p < 10; p++) {
            _setCell(
              sheet,
              1 + p,
              r,
              DoubleCellValue(
                double.parse(cyc.finalByParameter[p].toStringAsFixed(6)),
              ),
            );
          }
          _setCell(sheet, 11, r, FormulaCellValue('SUM(B$eRow:K$eRow)/10'));
          _setCell(sheet, 12, r, FormulaCellValue('SUM(B$eRow:K$eRow)'));
          r++;
        }
        final lastCycleExcelRow = r;
        final avgExcelRow = r + 1;
        _setCell(sheet, 0, r, TextCellValue('TERM AVERAGE'), style: _avgRowStyle);
        const cols = ['B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K'];
        for (var p = 0; p < 10; p++) {
          final col = cols[p];
          _setCell(
            sheet,
            1 + p,
            r,
            FormulaCellValue('IFERROR(AVERAGE($col$firstCycleExcelRow:$col$lastCycleExcelRow),0)'),
            style: _avgRowStyle,
          );
        }
        _setCell(
          sheet,
          11,
          r,
          FormulaCellValue('SUM(B$avgExcelRow:K$avgExcelRow)/10'),
          style: _avgRowStyle,
        );
        _setCell(
          sheet,
          12,
          r,
          FormulaCellValue('SUM(B$avgExcelRow:K$avgExcelRow)'),
          style: _avgRowStyle,
        );
        r += 2;
      }
    }
  }

  static void _buildInputationsSheet({
    required Sheet sheet,
    required String title,
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AssessmentCategory category,
  }) {
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 0),
    );
    _setCell(sheet, 0, 0, TextCellValue(title), style: _titleStyle);

    var r = 2;
    for (final t in teachers) {
      final matching = submissions
          .where((s) => s.teacherId == t.id && s.category == category)
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));

      _setCell(
        sheet,
        0,
        r,
        TextCellValue('${t.code} — ${t.name} (${t.department})'),
        style: _deptStyle,
      );
      r++;
      final headers = [
        'EVALUATOR',
        'WEEK / DAY',
        for (var i = 1; i <= 10; i++) '$i',
        'RAW TOTAL',
      ];
      for (var c = 0; c < headers.length; c++) {
        _setCell(sheet, c, r, TextCellValue(headers[c]), style: _headerStyle);
      }
      r++;

      if (matching.isEmpty) {
        _setCell(sheet, 0, r, TextCellValue('No submissions yet'));
        r += 2;
        continue;
      }

      for (final s in matching) {
        _setCell(sheet, 0, r, TextCellValue(s.officerName));
        _setCell(sheet, 1, r, TextCellValue('Wk ${s.weekNumber} • ${s.dayOfWeek}'));
        if (s.isAbsent) {
          _setCell(sheet, 2, r, TextCellValue('ABSENT'));
        } else {
          final eRow = r + 1;
          for (var p = 0; p < 10; p++) {
            _setCell(
              sheet,
              2 + p,
              r,
              DoubleCellValue(double.parse(s.rawParameterTotal(p).toStringAsFixed(2))),
            );
          }
          _setCell(sheet, 12, r, FormulaCellValue('SUM(C$eRow:L$eRow)'));
        }
        r++;
      }
      r++;
    }
  }

  static void _buildRawSubmissionsSheet({
    required Sheet sheet,
    required String title,
    required AssessmentCategory category,
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
  }) {
    final teacherMap = {for (final t in teachers) t.id: t};
    final filtered = submissions.where((s) => s.category == category).toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: 18, rowIndex: 0),
    );
    _setCell(sheet, 0, 0, TextCellValue(title), style: _titleStyle);

    final headers = [
      'DATE',
      'WEEK',
      'CYCLE',
      'DAY',
      'OFFICER',
      'CODE',
      'TEACHER NAME',
      'DEPARTMENT',
      'STATUS',
      for (final p in kAssessmentRubric) p.shortHeader,
      'RAW TOTAL',
    ];
    for (var c = 0; c < headers.length; c++) {
      _setCell(sheet, c, 2, TextCellValue(headers[c]), style: _headerStyle);
    }

    for (var i = 0; i < filtered.length; i++) {
      final s = filtered[i];
      final r = i + 3;
      final t = teacherMap[s.teacherId];
      _setCell(sheet, 0, r, TextCellValue(s.date.toIso8601String().split('T').first));
      _setCell(sheet, 1, r, IntCellValue(s.weekNumber));
      _setCell(sheet, 2, r, IntCellValue(s.cycleNumber));
      _setCell(sheet, 3, r, TextCellValue(s.dayOfWeek));
      _setCell(sheet, 4, r, TextCellValue(s.officerName));
      _setCell(
        sheet,
        5,
        r,
        TextCellValue(s.teacherCode.isNotEmpty ? s.teacherCode : (t?.code ?? '')),
      );
      _setCell(sheet, 6, r, TextCellValue(t?.name ?? s.teacherId));
      _setCell(sheet, 7, r, TextCellValue(t?.department ?? ''));
      _setCell(sheet, 8, r, TextCellValue(s.isAbsent ? 'ABSENT' : 'PRESENT'));
      for (var p = 0; p < 10; p++) {
        _setCell(
          sheet,
          9 + p,
          r,
          DoubleCellValue(double.parse(s.rawParameterTotal(p).toStringAsFixed(2))),
        );
      }
      _setCell(
        sheet,
        19,
        r,
        DoubleCellValue(double.parse(s.totalRawScore.toStringAsFixed(2))),
      );
    }
  }

  static void _setCell(
    Sheet sheet,
    int col,
    int row,
    CellValue value, {
    CellStyle? style,
  }) {
    final cell =
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row));
    cell.value = value;
    if (style != null) {
      cell.cellStyle = style;
    }
  }
}
