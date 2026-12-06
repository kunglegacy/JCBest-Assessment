import 'package:flutter/services.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'ooxml_template_engine.dart';
import 'scoring_engine.dart';

/// Official JC-BEST Schools Excel Export Service.
///
/// Uses ONLY the 6 official assessment workbooks in `lib/TEMPLATE/` via the
/// surgical [OoxmlTemplateWorkbook] engine — preserving 100% of original
/// template visuals (colors, borders, fonts, column widths, row heights,
/// logos/drawings) and calculation formulas (`=SUM(...)`, `=AVERAGE(...)`,
/// `4/113`, `4/115`, cross-sheet collations).
class AppraisalExcelService {
  const AppraisalExcelService._();

  static const String dailyTemplateAsset =
      'lib/TEMPLATE/JCBest_Daily_Assessment_Template.xlsx';
  static const String nurPriTemplateAsset =
      'lib/TEMPLATE/JCBest_Nursery_Primary_Assessment_Template.xlsx';
  static const String secTemplateAsset =
      'lib/TEMPLATE/JCBest_Secondary_Assessment_Template.xlsx';
  static const String nightTemplateAsset =
      'lib/TEMPLATE/JCBest_Night_Assessment_Template.xlsx';
  static const String saturdayTemplateAsset =
      'lib/TEMPLATE/JCBest_Saturday_Assessment_Template.xlsx';
  static const String masterAppraisalTemplateAsset =
      'lib/TEMPLATE/JCBest_Teachers_Appraisal_Template.xlsx';

  static Future<Uint8List> _loadAssetBytes(
    String assetPath,
    Uint8List? overrideBytes,
  ) async {
    if (overrideBytes != null) return overrideBytes;
    final data = await rootBundle.load(assetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// Exact sub-parameter row indices in `JCBest_Daily_Assessment_Template.xlsx`
  /// (Row 7 = Teacher Name, Row 8 = Class, Row 9 = Subject; 49 sub-parameters
  /// across Rows 10..67; total rows 15,21,27,33,39,45,51,56,62,68 hold intact
  /// `=SUM(...)` formulas and are NEVER overwritten).
  static const List<List<int>> _dailySubParamRows = [
    [10, 11, 12, 13, 14],
    [16, 17, 18, 19, 20],
    [22, 23, 24, 25, 26],
    [28, 29, 30, 31, 32],
    [34, 35, 36, 37, 38],
    [40, 41, 42, 43, 44],
    [46, 47, 48, 49, 50],
    [52, 53, 54, 55],
    [57, 58, 59, 60, 61],
    [63, 64, 65, 66, 67],
  ];

  // ===========================================================================
  // 1. DAILY ASSESSMENT SHEET (`JCBest_Daily_Assessment_Template.xlsx`)
  //    Per Directorate Officer & Week: fills MONDAY..THURSDAY, SATURDAY, NIGHT
  //    while all 6 COLLATION tabs auto-calculate via template formulas.
  // ===========================================================================
  static Future<Uint8List> exportDailyAssessmentWorkbook({
    required String officerName,
    required int weekNumber,
    required List<AssessmentSubmission> submissions,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
    Uint8List? templateBytes,
  }) async {
    final bytes = await _loadAssetBytes(dailyTemplateAsset, templateBytes);
    final wb = OoxmlTemplateWorkbook.fromBytes(bytes);

    final teacherById = <String, TeacherProfile>{
      for (final t in teachers) t.id: t,
    };
    final officerUpper = officerName.trim().toUpperCase();

    final matching = submissions.where((s) {
      final sameOfficer = officerUpper.isEmpty ||
          s.officerName.trim().toUpperCase() == officerUpper;
      return sameOfficer && s.weekNumber == weekNumber;
    }).toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    const daySheets = <String, String>{
      'MONDAY': 'M. COLLATION',
      'TUESDAY': 'T. COLLATION',
      'WEDNESDAY': 'W. COLLATION',
      'THURSDAY': 'TH. COLLATION',
      'SATURDAY': 'S. COLLATION',
      'NIGHT': 'N.COLLATION',
    };

    final grouped = <String, List<AssessmentSubmission>>{
      for (final k in daySheets.keys) k: [],
    };

    for (final s in matching) {
      final targetSheet = _dailySheetNameFor(s);
      grouped[targetSheet]!.add(s);
    }

    for (final entry in daySheets.entries) {
      final daySheetName = entry.key;
      final colSheetName = entry.value;
      final sheet = wb.sheet(daySheetName);
      final daySubs = grouped[daySheetName]!;

      sheet.setString('H4', 'WEEK: $weekNumber');
      sheet.setString(
        'M4',
        officerUpper.isEmpty ? 'ALL OFFICERS' : officerUpper,
      );
      if (daySubs.isNotEmpty) {
        sheet.setExcelDate('E4', daySubs.first.date);
      } else {
        sheet.setString('E4', '');
      }

      // Clear cols D..R (indices 3..17 = up to 15 teachers/day) data cells first
      for (var slotIdx = 0; slotIdx < 15; slotIdx++) {
        final col = OoxmlCoords.indexToCol(3 + slotIdx);
        sheet.clearCell('${col}7');
        sheet.clearCell('${col}8');
        sheet.clearCell('${col}9');
        for (final rows in _dailySubParamRows) {
          for (final r in rows) {
            sheet.clearCell('$col$r');
          }
        }
      }

      // Populate assessed teachers (up to 15 columns D..R)
      for (var i = 0; i < daySubs.length && i < 15; i++) {
        final sub = daySubs[i];
        final col = OoxmlCoords.indexToCol(3 + i);
        final teacher = teacherById[sub.teacherId];
        final tName = sub.matchedTeacherName.isNotEmpty
            ? sub.matchedTeacherName
            : (teacher?.name ?? sub.enteredTeacherName);
        final label = sub.isAbsent ? '${tName.trim()} (ABSENT)' : tName.trim();
        sheet.setString('${col}7', label);
        if (sub.classRoom.trim().isNotEmpty) {
          sheet.setString('${col}8', sub.classRoom.trim());
        }
        if (sub.subject.trim().isNotEmpty) {
          sheet.setString('${col}9', sub.subject.trim());
        }

        if (!sub.isAbsent) {
          for (var p = 0; p < _dailySubParamRows.length; p++) {
            final rowList = _dailySubParamRows[p];
            final scores = sub.subScores[p] ?? const <double>[];
            for (var sp = 0; sp < rowList.length; sp++) {
              final val = sp < scores.length ? scores[sp] : 0.0;
              sheet.setNumber('$col${rowList[sp]}', val);
            }
          }
        }
      }

      // Refresh cached formula results on day total rows & collation sheet
      sheet.clearFormulaCachedValues();
      wb.sheet(colSheetName).clearFormulaCachedValues();
    }

    return wb.encode();
  }

  static String _dailySheetNameFor(AssessmentSubmission s) {
    if (s.category == AssessmentCategory.nightSchool) return 'NIGHT';
    if (s.category == AssessmentCategory.saturdaySchool) return 'SATURDAY';
    final d = s.dayOfWeek.trim().toUpperCase();
    if (d.startsWith('MON')) return 'MONDAY';
    if (d.startsWith('TUE')) return 'TUESDAY';
    if (d.startsWith('WED')) return 'WEDNESDAY';
    if (d.startsWith('THU') || d.startsWith('FRI')) return 'THURSDAY';
    if (d.startsWith('SAT')) return 'SATURDAY';
    if (d.startsWith('NIG')) return 'NIGHT';
    return 'MONDAY';
  }

  // ===========================================================================
  // 2. NURSERY / PRIMARY ASSESSMENT (`JCBest_Nursery_Primary_Assessment_Template.xlsx`)
  //    Clones `Teacher name` per real teacher (preserving 4/113 formula!),
  //    wires `WEEKLY AVERAGE` -> teacher tabs, wires `Dept. Monthly AVG.` -> WEEKLY AVERAGE.
  // ===========================================================================
  static Future<Uint8List> exportNurPriWorkbook({
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
    List<UserProfile> officers = const [],
    Uint8List? templateBytes,
  }) async {
    final bytes = await _loadAssetBytes(nurPriTemplateAsset, templateBytes);
    return _buildWeightedProgramWorkbook(
      templateBytes: bytes,
      category: AssessmentCategory.nurseryPrimary,
      summarySheetName: 'Dept. Monthly AVG.',
      teachers: teachers,
      submissions: submissions,
      officers: officers,
      config: config,
      includeSeniorAndHod: false,
    );
  }

  // ===========================================================================
  // 3. SECONDARY ASSESSMENT (`JCBest_Secondary_Assessment_Template.xlsx`)
  //    Clones `Teacher name` per real teacher (preserving 4/115 formula!),
  //    wires `WEEKLY AVERAGE` -> teacher tabs, wires `Dept. Monthly AVG.SEC` ->
  //    WEEKLY AVERAGE + PRINCIPAL HEADS + SENIOR STAFFS + HEADS OF DEPARTMENT.
  // ===========================================================================
  static Future<Uint8List> exportSecWorkbook({
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
    List<UserProfile> officers = const [],
    Uint8List? templateBytes,
  }) async {
    final bytes = await _loadAssetBytes(secTemplateAsset, templateBytes);
    return _buildWeightedProgramWorkbook(
      templateBytes: bytes,
      category: AssessmentCategory.secondary,
      summarySheetName: 'Dept. Monthly AVG.SEC',
      teachers: teachers,
      submissions: submissions,
      officers: officers,
      config: config,
      includeSeniorAndHod: true,
    );
  }

  static Uint8List _buildWeightedProgramWorkbook({
    required Uint8List templateBytes,
    required AssessmentCategory category,
    required String summarySheetName,
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required List<UserProfile> officers,
    required AppraisalConfig config,
    required bool includeSeniorAndHod,
  }) {
    final wb = OoxmlTemplateWorkbook.fromBytes(templateBytes);
    final catTeachers = teachers.where((t) => t.category == category).toList();
    final sections = _partitionIntoOfficialSections(
      category: category,
      teachers: catTeachers,
      submissions: submissions,
      config: config,
    );

    // Collect ordered list of distinct teachers across all sections
    final orderedTeachers = <TeacherProfile>[];
    final seenTeacherIds = <String>{};
    for (final sec in sections) {
      for (final res in sec.rankedTeachers) {
        if (seenTeacherIds.add(res.teacher.id)) {
          orderedTeachers.add(res.teacher);
        }
      }
    }

    // Build live Directorate officer roster (max 18 evaluator rows B6:B23)
    final officerRoster = _buildEvaluatorRoster(
      officers: officers,
      submissions: submissions.where((s) => s.category == category).toList(),
      maxSlots: 18,
    );

    // 1. Clone `Teacher name` sheet for every real teacher
    final teacherTabNames = <String, String>{};
    for (final teacher in orderedTeachers) {
      final tab = wb.cloneSheet(
        sourceSheetName: 'Teacher name',
        desiredNewName: teacher.name.toUpperCase(),
      );
      teacherTabNames[teacher.id] = tab.name;

      tab.setString('A2', teacher.name.toUpperCase());
      tab.setString('H2', config.termTitle.toUpperCase());

      // Populate Evaluator names B6:B23 and Cycle 1 (C..L) / Cycle 2 (M..V) raw sums
      final tSubs = submissions
          .where((s) =>
              (s.teacherId == teacher.id ||
                  s.canonicalTeacherKey == teacher.id) &&
              s.category == category)
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));

      final c1Subs = tSubs.where((s) => s.cycleNumber <= 1).toList();
      final c2Subs = tSubs.where((s) => s.cycleNumber >= 2).toList();

      final rowEvalLabels = List<String>.filled(18, '');
      for (var i = 0; i < officerRoster.length && i < 18; i++) {
        rowEvalLabels[i] = officerRoster[i];
      }

      _fillWeightedCycleColumns(
        tab: tab,
        cycleSubs: c1Subs,
        startColIdx: 2, // Column C
        rowEvalLabels: rowEvalLabels,
      );
      _fillWeightedCycleColumns(
        tab: tab,
        cycleSubs: c2Subs,
        startColIdx: 12, // Column M
        rowEvalLabels: rowEvalLabels,
      );

      for (var i = 0; i < 18; i++) {
        final r = 6 + i;
        if (rowEvalLabels[i].isNotEmpty) {
          tab.setString('B$r', rowEvalLabels[i]);
        } else {
          tab.clearCell('B$r');
        }
      }

      // Preserve exact R24 (=SUM) & R25 (=IFERROR(AVERAGE(...)*A$28*(4/113 or 4/115)," "))
      tab.clearFormulaCachedValues(rowNum: 24);
      tab.clearFormulaCachedValues(rowNum: 25);
    }

    if (orderedTeachers.isNotEmpty) {
      wb.deleteSheet('Teacher name');
    }

    // 2. Rebuild `WEEKLY AVERAGE` cleanly using template row styles, linking each
    //    teacher block to their cloned worksheet tab!
    final wa = wb.sheet('WEEKLY AVERAGE');
    final waTitleTpl = wa.captureRowTemplate(2);
    final waSubTpl = wa.captureRowTemplate(3);
    final waDeptTpl = wa.captureRowTemplate(5);
    final waNameTpl = wa.captureRowTemplate(6);
    final waParamTpl = wa.captureRowTemplate(7);
    final waC1Tpl = wa.captureRowTemplate(8);
    final waC2Tpl = wa.captureRowTemplate(9);
    final waAvgTpl = wa.captureRowTemplate(10);
    final waTotTpl = wa.captureRowTemplate(11);

    wa.removeRows(fromRow: 1);
    final waMerges = <String>[];

    if (waTitleTpl != null) wa.stampRowTemplate(waTitleTpl, 2);
    wa.setString('B2', config.schoolName.toUpperCase());
    if (waSubTpl != null) wa.stampRowTemplate(waSubTpl, 3);
    wa.setString('B3', config.termTitle.toUpperCase());

    final waDeptHeaderRow = <String, int>{};
    final waTeacherNameRow = <String, int>{};
    final waTeacherAvgRow = <String, int>{};

    var curRow = 5;
    for (final sec in sections) {
      if (waDeptTpl != null) wa.stampRowTemplate(waDeptTpl, curRow);
      wa.setString('B$curRow', sec.title);
      waDeptHeaderRow[sec.title] = curRow;
      curRow++;

      for (final res in sec.rankedTeachers) {
        final tabName = teacherTabNames[res.teacher.id];
        if (tabName == null) continue;
        final qTab = OoxmlTemplateWorkbook.quoteSheetName(tabName);

        final nameRow = curRow;
        if (waNameTpl != null) wa.stampRowTemplate(waNameTpl, nameRow);
        wa.setFormula('B$nameRow', '$qTab!A2');
        waTeacherNameRow[res.teacher.id] = nameRow;

        final paramRow = curRow + 1;
        if (waParamTpl != null) {
          wa.stampRowTemplate(waParamTpl, paramRow, clearValues: false);
        }
        wa.setString('B$paramRow', 'PARAMETER');
        for (var p = 0; p < 10; p++) {
          wa.setNumber('${OoxmlCoords.indexToCol(2 + p)}$paramRow', p + 1);
        }
        wa.setString('M$paramRow', 'AVERAGE');
        wa.setString('N$paramRow', 'TOTAL');

        final c1Row = curRow + 2;
        if (waC1Tpl != null) wa.stampRowTemplate(waC1Tpl, c1Row);
        wa.setString('B$c1Row', 'CYCLE 1');
        for (var p = 0; p < 10; p++) {
          final col = OoxmlCoords.indexToCol(2 + p);
          wa.setFormula('$col$c1Row', '$qTab!$col\$25');
        }
        wa.setFormula('M$c1Row', 'IFERROR(SUM(C$c1Row:L$c1Row)/10,"")');
        wa.setFormula('N$c1Row', 'IFERROR(SUM(C$c1Row:L$c1Row),"")');

        final c2Row = curRow + 3;
        if (waC2Tpl != null) wa.stampRowTemplate(waC2Tpl, c2Row);
        wa.setString('B$c2Row', 'CYCLE 2');
        for (var p = 0; p < 10; p++) {
          final col = OoxmlCoords.indexToCol(2 + p);
          final srcCol = OoxmlCoords.indexToCol(12 + p); // M..V
          wa.setFormula('$col$c2Row', '$qTab!$srcCol\$25');
        }
        wa.setFormula('M$c2Row', 'IFERROR(SUM(C$c2Row:L$c2Row)/10,"")');
        wa.setFormula('N$c2Row', 'IFERROR(SUM(C$c2Row:L$c2Row),"")');

        final avgRow = curRow + 4;
        if (waAvgTpl != null) wa.stampRowTemplate(waAvgTpl, avgRow);
        wa.setString('B$avgRow', 'AVERAGE');
        for (var p = 0; p < 10; p++) {
          final col = OoxmlCoords.indexToCol(2 + p);
          wa.setFormula('$col$avgRow', 'IFERROR(AVERAGE($col$c1Row:$col$c2Row),"")');
        }
        wa.setFormula('M$avgRow', 'IFERROR(SUM(C$avgRow:L$avgRow)/10,"")');
        wa.setFormula('N$avgRow', 'IFERROR(AVERAGE(N$c1Row:N$c2Row),"")');
        waTeacherAvgRow[res.teacher.id] = avgRow;

        final totRow = curRow + 5;
        if (waTotTpl != null) wa.stampRowTemplate(waTotTpl, totRow);
        wa.setString('B$totRow', 'TOTAL');
        for (var p = 0; p < 10; p++) {
          final col = OoxmlCoords.indexToCol(2 + p);
          wa.setFormula('$col$totRow', 'IFERROR(SUM($col$c1Row:$col$c2Row),"")');
        }
        wa.setFormula('M$totRow', 'IFERROR(SUM(C$totRow:L$totRow)/10,"")');
        wa.setFormula('N$totRow', 'IFERROR(SUM(N$c1Row:N$c2Row),"")');

        curRow += 7; // 6 rows + 1 visual spacer row
      }
      curRow++;
    }
    wa.setMergedCells(waMerges);
    wa.setDimension('A1:N${curRow + 2}');

    // 3. Rebuild `Dept. Monthly AVG.` / `Dept. Monthly AVG.SEC` linking directly
    //    to `WEEKLY AVERAGE`!
    final dm = wb.sheet(summarySheetName);
    final dmTitleTpl = dm.captureRowTemplate(1);
    final dmSubTpl = dm.captureRowTemplate(2);
    final dmBannerTpl = dm.captureRowTemplate(3);
    final dmHeaderTpl = dm.captureRowTemplate(4);
    final dmDataTpl = dm.captureRowTemplate(5);
    final dmAvgTpl = dm.captureRowTemplate(28);
    final dmHodBannerTpl = includeSeniorAndHod ? dm.captureRowTemplate(105) : null;
    final dmHodHeaderTpl = includeSeniorAndHod ? dm.captureRowTemplate(106) : null;
    final dmHodDataTpl = includeSeniorAndHod ? dm.captureRowTemplate(107) : null;
    final dmHodAvgTpl = includeSeniorAndHod ? dm.captureRowTemplate(111) : null;

    dm.removeRows(fromRow: 1);
    final dmMerges = <String>['A1:N1', 'A2:N2'];

    if (dmTitleTpl != null) dm.stampRowTemplate(dmTitleTpl, 1);
    dm.setFormula('A1', "'WEEKLY AVERAGE'!B2");
    if (dmSubTpl != null) dm.stampRowTemplate(dmSubTpl, 2);
    dm.setFormula('A2', "'WEEKLY AVERAGE'!B3");

    var r = 3;
    final deptAvgRowByKey = <String, int>{};
    final teacherSummaryRowById = <String, int>{};

    for (final sec in sections) {
      if (dmBannerTpl != null) dm.stampRowTemplate(dmBannerTpl, r);
      final waDeptRow = waDeptHeaderRow[sec.title];
      if (waDeptRow != null) {
        dm.setFormula('A$r', "'WEEKLY AVERAGE'!B$waDeptRow");
      } else {
        dm.setString('A$r', sec.title);
      }
      dmMerges.add('A$r:N$r');
      r++;

      if (dmHeaderTpl != null) dm.stampRowTemplate(dmHeaderTpl, r);
      dm.setString('A$r', 'S/N');
      dm.setString('B$r', 'NAME OF TEACHER');
      for (var p = 0; p < 10; p++) {
        dm.setNumber('${OoxmlCoords.indexToCol(2 + p)}$r', p + 1);
      }
      dm.setString('M$r', 'TOTAL');
      dm.setString('N$r', 'AVERAGE');
      r++;

      final firstRow = r;
      if (sec.rankedTeachers.isEmpty) {
        // Keep 1 clean blank styled row so the section visual frame stays intact
        if (dmDataTpl != null) dm.stampRowTemplate(dmDataTpl, r);
        dm.setNumber('A$r', 1);
        dm.setFormula('M$r', 'SUM(C$r:L$r)');
        dm.setFormula('N$r', 'IFERROR(AVERAGE(C$r:L$r)," ")');
        r++;
      } else {
        for (var idx = 0; idx < sec.rankedTeachers.length; idx++) {
          final res = sec.rankedTeachers[idx];
          if (dmDataTpl != null) dm.stampRowTemplate(dmDataTpl, r);
          dm.setNumber('A$r', idx + 1);

          final waNameR = waTeacherNameRow[res.teacher.id];
          final waAvgR = waTeacherAvgRow[res.teacher.id];
          if (waNameR != null && waAvgR != null) {
            dm.setFormula('B$r', "'WEEKLY AVERAGE'!B$waNameR");
            for (var p = 0; p < 10; p++) {
              final col = OoxmlCoords.indexToCol(2 + p);
              dm.setFormula('$col$r', "'WEEKLY AVERAGE'!$col\$$waAvgR");
            }
          } else {
            dm.setString('B$r', res.teacher.name.toUpperCase());
          }
          dm.setFormula('M$r', 'SUM(C$r:L$r)');
          dm.setFormula('N$r', 'IFERROR(AVERAGE(C$r:L$r)," ")');
          teacherSummaryRowById[res.teacher.id] = r;
          r++;
        }
      }
      final lastRow = r - 1;

      if (dmAvgTpl != null) dm.stampRowTemplate(dmAvgTpl, r);
      dm.setString('B$r', 'AVERAGE');
      for (var c = 2; c <= 13; c++) {
        final col = OoxmlCoords.indexToCol(c);
        dm.setFormula('$col$r', 'IFERROR(AVERAGE($col$firstRow:$col$lastRow)," ")');
      }
      deptAvgRowByKey[sec.canonicalKey] = r;
      r += 2; // 1 blank visual spacer row
    }

    // Secondary `HEADS OF DEPARTMENT` section (exact template formulas SUM & AVERAGE!)
    if (includeSeniorAndHod) {
      final hodTeachers = catTeachers.where((t) => t.isHod).toList()
        ..sort((a, b) => a.name.compareTo(b.name));

      r++; // Extra spacer row matching original template (R104 blank, R105 banner)
      if (dmHodBannerTpl != null) dm.stampRowTemplate(dmHodBannerTpl, r);
      dm.setString('A$r', 'HEADS OF DEPARTMENT');
      dmMerges.add('A$r:F$r');
      r++;

      if (dmHodHeaderTpl != null) dm.stampRowTemplate(dmHodHeaderTpl, r);
      dm.setString('A$r', 'S/N');
      dm.setString('B$r', 'NAME OF TEACHER');
      dm.setString('C$r', 'H.O.D');
      dm.setString('D$r', 'DEPT');
      dm.setString('E$r', 'TOTAL');
      dm.setString('F$r', 'AVERAGE');
      r++;

      final hodFirst = r;
      if (hodTeachers.isEmpty) {
        if (dmHodDataTpl != null) dm.stampRowTemplate(dmHodDataTpl, r);
        dm.setNumber('A$r', 1);
        dm.setFormula('E$r', 'SUM(C$r,D$r)');
        dm.setFormula('F$r', 'IFERROR(AVERAGE(C$r:D$r)," ")');
        r++;
      } else {
        for (var i = 0; i < hodTeachers.length; i++) {
          final hod = hodTeachers[i];
          if (dmHodDataTpl != null) dm.stampRowTemplate(dmHodDataTpl, r);
          dm.setNumber('A$r', i + 1);
          dm.setString('B$r', hod.name.toUpperCase());

          final hodPersonalRow = teacherSummaryRowById[hod.id];
          if (hodPersonalRow != null) {
            dm.setFormula('C$r', 'N$hodPersonalRow');
          }
          final deptKey = _canonicalDeptKey(category, hod.department);
          final deptRow = deptAvgRowByKey[deptKey];
          if (deptRow != null) {
            dm.setFormula('D$r', 'N$deptRow');
          }
          dm.setFormula('E$r', 'SUM(C$r,D$r)');
          dm.setFormula('F$r', 'IFERROR(AVERAGE(C$r:D$r)," ")');
          r++;
        }
      }
      final hodLast = r - 1;
      if (dmHodAvgTpl != null) dm.stampRowTemplate(dmHodAvgTpl, r);
      dm.setString('B$r', 'AVERAGE');
      for (final col in const ['C', 'D', 'E', 'F']) {
        dm.setFormula('$col$r', 'IFERROR(AVERAGE($col$hodFirst:$col$hodLast)," ")');
      }
      r++;
    }

    dm.setMergedCells(dmMerges);
    dm.setDimension('A1:N${r + 2}');

    return wb.encode();
  }

  static void _fillWeightedCycleColumns({
    required OoxmlSheetEditor tab,
    required List<AssessmentSubmission> cycleSubs,
    required int startColIdx,
    required List<String> rowEvalLabels,
  }) {
    if (cycleSubs.isEmpty) return;

    // Group active submissions by evaluator row slot (up to 18 rows: rows 6..23)
    final usedRows = <int>{};
    for (final sub in cycleSubs) {
      final officerKey = sub.officerName.trim().toUpperCase();
      int targetSlot = -1;

      // 1. Prefer officer's dedicated row if not yet filled in this cycle
      for (var i = 0; i < 18; i++) {
        if (rowEvalLabels[i].toUpperCase() == officerKey && !usedRows.contains(i)) {
          targetSlot = i;
          break;
        }
      }
      // 2. Otherwise take next unused empty evaluator row
      if (targetSlot == -1) {
        for (var i = 0; i < 18; i++) {
          if (rowEvalLabels[i].isEmpty && !usedRows.contains(i)) {
            rowEvalLabels[i] = officerKey.isEmpty ? 'OFFICER' : officerKey;
            targetSlot = i;
            break;
          }
        }
      }
      // 3. Otherwise take any free row in this cycle
      if (targetSlot == -1) {
        for (var i = 0; i < 18; i++) {
          if (!usedRows.contains(i)) {
            targetSlot = i;
            break;
          }
        }
      }
      if (targetSlot == -1) break;
      usedRows.add(targetSlot);

      final excelRow = 6 + targetSlot;
      if (sub.isAbsent) {
        tab.setString('${OoxmlCoords.indexToCol(startColIdx)}$excelRow', 'ABSENT');
      } else {
        for (var p = 0; p < 10; p++) {
          final col = OoxmlCoords.indexToCol(startColIdx + p);
          tab.setNumber('$col$excelRow', sub.rawParameterTotal(p));
        }
      }
    }
  }

  // ===========================================================================
  // 4. NIGHT SCHOOL ASSESSMENT (`JCBest_Night_Assessment_Template.xlsx`)
  //    Preserves all 4 embedded drawings/images and exact INPUTATIONS formulas.
  // ===========================================================================
  static Future<Uint8List> exportNightSchoolWorkbook({
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
    List<UserProfile> officers = const [],
    Uint8List? templateBytes,
  }) async {
    final bytes = await _loadAssetBytes(nightTemplateAsset, templateBytes);
    final nightTeachers = teachers
        .where((t) => t.category == AssessmentCategory.nightSchool)
        .toList();
    final maleTeachers = nightTeachers
        .where((t) =>
            !t.department.toUpperCase().contains('FEMALE') &&
            !t.code.toUpperCase().endsWith('G'))
        .toList();
    final femaleTeachers = nightTeachers
        .where((t) =>
            t.department.toUpperCase().contains('FEMALE') ||
            t.code.toUpperCase().endsWith('G'))
        .toList();

    return _buildSpecialDirectAvgWorkbook(
      templateBytes: bytes,
      category: AssessmentCategory.nightSchool,
      config: config,
      officers: officers,
      submissions: submissions,
      section1: _SpecialSectionSpec(
        inputSheetName: 'MALE INPUTATIONS',
        generalStartRow: 6,
        generalEndRow: 27,
        teachers: maleTeachers,
      ),
      section2: _SpecialSectionSpec(
        inputSheetName: 'FEMALE INPUTATIONS',
        generalStartRow: 31,
        generalEndRow: 59,
        teachers: femaleTeachers,
      ),
    );
  }

  // ===========================================================================
  // 5. SATURDAY SCHOOL ASSESSMENT (`JCBest_Saturday_Assessment_Template.xlsx`)
  //    Preserves all 6 embedded drawings/images and exact INPUTATIONS formulas.
  // ===========================================================================
  static Future<Uint8List> exportSaturdaySchoolWorkbook({
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
    List<UserProfile> officers = const [],
    Uint8List? templateBytes,
  }) async {
    final bytes = await _loadAssetBytes(saturdayTemplateAsset, templateBytes);
    final satTeachers = teachers
        .where((t) => t.category == AssessmentCategory.saturdaySchool)
        .toList();
    final priTeachers = satTeachers
        .where((t) =>
            t.department.toUpperCase().contains('PRI') ||
            t.department.toUpperCase().contains('NUR'))
        .toList();
    final secTeachers = satTeachers
        .where((t) =>
            !t.department.toUpperCase().contains('PRI') &&
            !t.department.toUpperCase().contains('NUR'))
        .toList();

    return _buildSpecialDirectAvgWorkbook(
      templateBytes: bytes,
      category: AssessmentCategory.saturdaySchool,
      config: config,
      officers: officers,
      submissions: submissions,
      section1: _SpecialSectionSpec(
        inputSheetName: 'PRIMARY INPUTATIONS',
        generalStartRow: 6,
        generalEndRow: 21,
        teachers: priTeachers,
      ),
      section2: _SpecialSectionSpec(
        inputSheetName: 'SECONDARY INPUTATIONS',
        generalStartRow: 25,
        generalEndRow: 57,
        teachers: secTeachers,
      ),
    );
  }

  static Uint8List _buildSpecialDirectAvgWorkbook({
    required Uint8List templateBytes,
    required AssessmentCategory category,
    required AppraisalConfig config,
    required List<UserProfile> officers,
    required List<AssessmentSubmission> submissions,
    required _SpecialSectionSpec section1,
    required _SpecialSectionSpec section2,
  }) {
    final wb = OoxmlTemplateWorkbook.fromBytes(templateBytes);
    final ga = wb.sheet('GENERAL AVERAGE');
    ga.setString('A1', config.schoolName.toUpperCase());
    ga.setString('A3', config.termTitle.toUpperCase());

    final catSubs =
        submissions.where((s) => s.category == category).toList();
    final evaluatorRoster = _buildEvaluatorRoster(
      officers: officers,
      submissions: catSubs,
      maxSlots: 16,
    );

    for (final spec in [section1, section2]) {
      final inp = wb.sheet(spec.inputSheetName);
      final maxSlots = spec.generalEndRow - spec.generalStartRow + 1;

      // Rank teachers descending by direct average
      final ranked = spec.teachers
          .map(
            (t) => ScoringEngine.computeTeacherAppraisal(
              teacher: t,
              allSubmissions: catSubs,
              config: config,
            ),
          )
          .toList()
        ..sort((a, b) {
          if (a.hasScores != b.hasScores) return a.hasScores ? -1 : 1;
          final cmp = b.finalTotal.compareTo(a.finalTotal);
          if (cmp != 0) return cmp;
          return a.teacher.name.compareTo(b.teacher.name);
        });

      for (var i = 0; i < maxSlots; i++) {
        final genRow = spec.generalStartRow + i;
        final evalStart = 6 + i * 21;
        final evalEnd = 21 + i * 21;

        if (i < ranked.length) {
          final teacher = ranked[i].teacher;
          ga.setString('B$genRow', teacher.name.toUpperCase());

          final tSubs = catSubs
              .where((s) =>
                  s.teacherId == teacher.id ||
                  s.canonicalTeacherKey == teacher.id)
              .toList()
            ..sort((a, b) => a.date.compareTo(b.date));

          final labels = List<String>.filled(16, '');
          for (var j = 0; j < evaluatorRoster.length && j < 16; j++) {
            labels[j] = evaluatorRoster[j];
          }
          final usedRows = <int>{};

          for (final sub in tSubs) {
            final officerUpper = sub.officerName.trim().toUpperCase();
            var slot = -1;
            for (var j = 0; j < 16; j++) {
              if (labels[j].toUpperCase() == officerUpper &&
                  !usedRows.contains(j)) {
                slot = j;
                break;
              }
            }
            if (slot == -1) {
              for (var j = 0; j < 16; j++) {
                if (labels[j].isEmpty && !usedRows.contains(j)) {
                  labels[j] = officerUpper.isEmpty ? 'OFFICER' : officerUpper;
                  slot = j;
                  break;
                }
              }
            }
            if (slot == -1) {
              for (var j = 0; j < 16; j++) {
                if (!usedRows.contains(j)) {
                  slot = j;
                  break;
                }
              }
            }
            if (slot == -1) break;
            usedRows.add(slot);

            final er = evalStart + slot;
            if (sub.isAbsent) {
              inp.setString('C$er', 'ABSENT');
            } else {
              for (var p = 0; p < 10; p++) {
                final col = OoxmlCoords.indexToCol(2 + p);
                inp.setNumber('$col$er', sub.rawParameterTotal(p));
              }
            }
          }

          for (var j = 0; j < 16; j++) {
            final er = evalStart + j;
            if (labels[j].isNotEmpty) {
              inp.setString('B$er', labels[j]);
            } else {
              inp.clearCell('B$er');
            }
          }
        } else {
          ga.clearCell('B$genRow');
          for (var er = evalStart; er <= evalEnd; er++) {
            inp.clearCell('B$er');
            for (var p = 0; p < 10; p++) {
              inp.clearCell('${OoxmlCoords.indexToCol(2 + p)}$er');
            }
          }
        }
      }

      inp.clearFormulaCachedValues();
    }

    ga.clearFormulaCachedValues();
    return wb.encode();
  }

  // ===========================================================================
  // 6. FINAL TEACHER'S APPRAISAL MASTER (`JCBest_Teachers_Appraisal_Template.xlsx`)
  //    Preserves `10 PARAMETERS` untouched and populates:
  //    - `NURSERY-PRIMARY SCHOOL AVERAGE` (all depts + C.D.S + PRINCIPAL HEAD)
  //    - `SECONDARY SCHOOL AVERAGE` (all depts + C.D.S + PRINCIPAL HEADS +
  //      SENIOR STAFFS + HEADS OF DEPARTMENT)
  // ===========================================================================
  static Future<Uint8List> exportMasterAppraisalWorkbook({
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
    Uint8List? templateBytes,
  }) async {
    final bytes =
        await _loadAssetBytes(masterAppraisalTemplateAsset, templateBytes);
    final wb = OoxmlTemplateWorkbook.fromBytes(bytes);

    // Sheet 1: `10 PARAMETERS` stays 100% untouched!

    // Sheet 2: `NURSERY-PRIMARY SCHOOL AVERAGE`
    _populateAppraisalSheet(
      sheet: wb.sheet('NURSERY-PRIMARY SCHOOL AVERAGE'),
      category: AssessmentCategory.nurseryPrimary,
      teachers: teachers,
      submissions: submissions,
      config: config,
      avgTemplateRowNum: 14,
      includeHodTable: false,
    );

    // Sheet 3: `SECONDARY SCHOOL AVERAGE`
    _populateAppraisalSheet(
      sheet: wb.sheet('SECONDARY SCHOOL AVERAGE'),
      category: AssessmentCategory.secondary,
      teachers: teachers,
      submissions: submissions,
      config: config,
      avgTemplateRowNum: 24,
      includeHodTable: true,
    );

    return wb.encode();
  }

  static void _populateAppraisalSheet({
    required OoxmlSheetEditor sheet,
    required AssessmentCategory category,
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
    required int avgTemplateRowNum,
    required bool includeHodTable,
  }) {
    final catTeachers = teachers.where((t) => t.category == category).toList();
    final sections = _partitionIntoOfficialSections(
      category: category,
      teachers: catTeachers,
      submissions: submissions,
      config: config,
    );

    final titleTpl = sheet.captureRowTemplate(1);
    final subTpl = sheet.captureRowTemplate(2);
    final bannerTpl = sheet.captureRowTemplate(3);
    final headerTpl = sheet.captureRowTemplate(4);
    final dataTpl = sheet.captureRowTemplate(5);
    final avgTpl = sheet.captureRowTemplate(avgTemplateRowNum);

    final hodBannerTpl = includeHodTable ? sheet.captureRowTemplate(104) : null;
    final hodHeaderTpl = includeHodTable ? sheet.captureRowTemplate(105) : null;
    final hodDataTpl = includeHodTable ? sheet.captureRowTemplate(106) : null;
    final hodAvgTpl = includeHodTable ? sheet.captureRowTemplate(110) : null;

    sheet.removeRows(fromRow: 1);
    final merges = <String>['A1:N1', 'A2:N2'];

    if (titleTpl != null) sheet.stampRowTemplate(titleTpl, 1);
    sheet.setString('A1', config.schoolName.toUpperCase());
    if (subTpl != null) sheet.stampRowTemplate(subTpl, 2);
    sheet.setString('A2', '${config.termTitle.toUpperCase()} — ASSESSMENT REPORT');

    var r = 3;
    final deptAvgRowByKey = <String, int>{};
    final teacherRowById = <String, int>{};

    const shortHeaders = [
      'APPEAR- 2',
      'TIME MAN-4',
      'CLASS MA-7',
      'TEACH. K- 7',
      'CRIT. THI- 4',
      'KNOW TOP-7',
      'FOCUS STU-5',
      'VALUE AD-4',
      'FLEX.GRP-4',
      'NOTE CHE-6',
    ];

    for (final sec in sections) {
      if (bannerTpl != null) sheet.stampRowTemplate(bannerTpl, r);
      sheet.setString('A$r', sec.title);
      merges.add('A$r:N$r');
      r++;

      if (headerTpl != null) sheet.stampRowTemplate(headerTpl, r);
      sheet.setString('A$r', 'S/N');
      sheet.setString('B$r', 'NAME OF TEACHER');
      for (var p = 0; p < 10; p++) {
        sheet.setString('${OoxmlCoords.indexToCol(2 + p)}$r', shortHeaders[p]);
      }
      sheet.setString('M$r', 'TOTAL');
      sheet.setString('N$r', 'AVERAGE');
      r++;

      final firstRow = r;
      if (sec.rankedTeachers.isEmpty) {
        if (dataTpl != null) sheet.stampRowTemplate(dataTpl, r);
        sheet.setNumber('A$r', 1);
        sheet.setFormula('M$r', 'SUM(C$r:L$r)');
        sheet.setFormula('N$r', 'IFERROR(AVERAGE(C$r:L$r)," ")');
        r++;
      } else {
        for (var i = 0; i < sec.rankedTeachers.length; i++) {
          final res = sec.rankedTeachers[i];
          if (dataTpl != null) sheet.stampRowTemplate(dataTpl, r);
          sheet.setNumber('A$r', i + 1);
          sheet.setString('B$r', res.teacher.name.toUpperCase());
          if (res.hasScores) {
            for (var p = 0; p < 10; p++) {
              final col = OoxmlCoords.indexToCol(2 + p);
              sheet.setNumber('$col$r', res.finalByParameter[p]);
            }
          }
          sheet.setFormula('M$r', 'SUM(C$r:L$r)');
          sheet.setFormula('N$r', 'IFERROR(AVERAGE(C$r:L$r)," ")');
          teacherRowById[res.teacher.id] = r;
          r++;
        }
      }
      final lastRow = r - 1;

      if (avgTpl != null) sheet.stampRowTemplate(avgTpl, r);
      sheet.setString('B$r', 'AVERAGE');
      for (var c = 2; c <= 13; c++) {
        final col = OoxmlCoords.indexToCol(c);
        sheet.setFormula(
          '$col$r',
          'IFERROR(AVERAGE($col$firstRow:$col$lastRow)," ")',
        );
      }
      deptAvgRowByKey[sec.canonicalKey] = r;
      r += 2;
    }

    if (includeHodTable) {
      final hodSummaries = ScoringEngine.computeHodSummaries(
        category: category,
        teachers: catTeachers,
        submissions: submissions,
        config: config,
      );

      r++;
      if (hodBannerTpl != null) sheet.stampRowTemplate(hodBannerTpl, r);
      sheet.setString('A$r', 'HEADS OF DEPARTMENT');
      merges.add('A$r:F$r');
      r++;

      if (hodHeaderTpl != null) sheet.stampRowTemplate(hodHeaderTpl, r);
      sheet.setString('A$r', 'S/N');
      sheet.setString('B$r', 'NAME OF TEACHER');
      sheet.setString('C$r', 'H.O.D');
      sheet.setString('D$r', 'DEPT');
      sheet.setString('E$r', 'TOTAL');
      sheet.setString('F$r', 'AVERAGE');
      r++;

      final hodFirst = r;
      if (hodSummaries.isEmpty) {
        if (hodDataTpl != null) sheet.stampRowTemplate(hodDataTpl, r);
        sheet.setNumber('A$r', 1);
        sheet.setFormula('E$r', 'SUM(C$r,D$r)');
        sheet.setFormula('F$r', 'IFERROR(AVERAGE(C$r:D$r)," ")');
        r++;
      } else {
        for (var i = 0; i < hodSummaries.length; i++) {
          final hs = hodSummaries[i];
          if (hodDataTpl != null) sheet.stampRowTemplate(hodDataTpl, r);
          sheet.setNumber('A$r', i + 1);
          sheet.setString('B$r', hs.teacher.name.toUpperCase());

          final personalRow = teacherRowById[hs.teacher.id];
          if (personalRow != null) {
            sheet.setFormula('C$r', 'N$personalRow');
          } else if (hs.hasScores) {
            sheet.setNumber('C$r', hs.hodPersonalAverage);
          }

          final deptKey = _canonicalDeptKey(category, hs.departmentName);
          final deptRow = deptAvgRowByKey[deptKey];
          if (deptRow != null) {
            sheet.setFormula('D$r', 'N$deptRow');
          } else if (hs.departmentAverage > 0) {
            sheet.setNumber('D$r', hs.departmentAverage);
          }

          sheet.setFormula('E$r', 'SUM(C$r,D$r)');
          sheet.setFormula('F$r', 'IFERROR(AVERAGE(C$r:D$r)," ")');
          r++;
        }
      }
      final hodLast = r - 1;
      if (hodAvgTpl != null) sheet.stampRowTemplate(hodAvgTpl, r);
      sheet.setString('B$r', 'AVERAGE');
      for (final col in const ['C', 'D', 'E', 'F']) {
        sheet.setFormula(
          '$col$r',
          'IFERROR(AVERAGE($col$hodFirst:$col$hodLast)," ")',
        );
      }
      r++;
    }

    sheet.setMergedCells(merges);
    sheet.setDimension('A1:N${r + 2}');
  }

  // ===========================================================================
  // OFFICIAL SECTION PARTITIONING & HELPERS
  // ===========================================================================

  static List<_OfficialSection> _partitionIntoOfficialSections({
    required AssessmentCategory category,
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
  }) {
    final buckets = <String, List<TeacherProfile>>{};
    final officialOrder = category == AssessmentCategory.nurseryPrimary
        ? const [
            'LANGUAGES DEPARTMENT; UK PRIMARY',
            'SOCIAL SCIENCE DEPARTMENT; UK PRIMARY',
            'SCIENCE DEPARTMENT; UK PRIMARY',
            'NURSERY DEPARTMENT; UK PRIMARY',
            'C.D.S DIVISION',
            'PRINCIPAL HEAD; UK PRIMARY',
          ]
        : const [
            'PHYSICAL SCIENCES DEPARTMENT; UK COLLEGE',
            'LIFE SCIENCES DEPARTMENT; UK COLLEGE',
            'SOCIAL SCIENCES DEPARTMENT; UK COLLEGE',
            'LANGUAGE DEPARTMENT; UK COLLEGE',
            'C.D.S DIVISION',
            'PRINCIPAL HEADS; UK COLLEGE',
            'SENIOR STAFFS',
          ];

    for (final title in officialOrder) {
      buckets[title] = [];
    }

    for (final t in teachers) {
      final String targetSection;
      if (t.isHeadStaff) {
        targetSection = category == AssessmentCategory.nurseryPrimary
            ? 'PRINCIPAL HEAD; UK PRIMARY'
            : 'PRINCIPAL HEADS; UK COLLEGE';
      } else {
        targetSection = _canonicalDeptTitle(category, t.department);
      }
      buckets.putIfAbsent(targetSection, () => []).add(t);
    }

    final result = <_OfficialSection>[];
    for (final entry in buckets.entries) {
      final results = entry.value
          .map(
            (t) => ScoringEngine.computeTeacherAppraisal(
              teacher: t,
              allSubmissions: submissions,
              config: config,
            ),
          )
          .toList()
        ..sort((a, b) {
          if (a.hasScores != b.hasScores) return a.hasScores ? -1 : 1;
          final cmp = b.finalTotal.compareTo(a.finalTotal);
          if (cmp != 0) return cmp;
          return a.teacher.name.compareTo(b.teacher.name);
        });

      result.add(
        _OfficialSection(
          title: entry.key,
          canonicalKey: _canonicalDeptKey(category, entry.key),
          rankedTeachers: results,
        ),
      );
    }
    return result;
  }

  static String _canonicalDeptTitle(
    AssessmentCategory category,
    String rawDept,
  ) {
    final u = rawDept.trim().toUpperCase();
    if (u.contains('C.D.S') || u == 'CDS' || u.contains('CDS DIVISION')) {
      return 'C.D.S DIVISION';
    }
    if (category == AssessmentCategory.nurseryPrimary) {
      if (u.contains('PRINCIPAL') || u.contains('HEAD TEACHER')) {
        return 'PRINCIPAL HEAD; UK PRIMARY';
      }
      if (u.contains('NURSERY')) return 'NURSERY DEPARTMENT; UK PRIMARY';
      if (u.contains('LANG') || u.contains('ENGLISH') || u.contains('FRENCH')) {
        return 'LANGUAGES DEPARTMENT; UK PRIMARY';
      }
      if (u.contains('SOCIAL') || u.contains('HUMANIT') || u.contains('ARTS')) {
        return 'SOCIAL SCIENCE DEPARTMENT; UK PRIMARY';
      }
      if (u.contains('SCI') || u.contains('MATH')) {
        return 'SCIENCE DEPARTMENT; UK PRIMARY';
      }
      return u.isEmpty ? 'SCIENCE DEPARTMENT; UK PRIMARY' : u;
    }

    // Secondary
    if (u.contains('PRINCIPAL') || u.contains('VICE PRINCIPAL')) {
      return 'PRINCIPAL HEADS; UK COLLEGE';
    }
    if (u.contains('SENIOR STAFF')) {
      return 'SENIOR STAFFS';
    }
    if (u.contains('LIFE') || u.contains('BIO') || u.contains('AGRIC')) {
      return 'LIFE SCIENCES DEPARTMENT; UK COLLEGE';
    }
    if (u.contains('PHYS') || u.contains('PURE') || u.contains('MATH') || u.contains('CHEM') || u.contains('TECH')) {
      return 'PHYSICAL SCIENCES DEPARTMENT; UK COLLEGE';
    }
    if (u.contains('SOCIAL') || u.contains('COMMERCE') || u.contains('ECON') || u.contains('CIVIC') || u.contains('ARTS')) {
      return 'SOCIAL SCIENCES DEPARTMENT; UK COLLEGE';
    }
    if (u.contains('LANG') || u.contains('ENGLISH') || u.contains('FRENCH') || u.contains('LIT')) {
      return 'LANGUAGE DEPARTMENT; UK COLLEGE';
    }
    return u.isEmpty ? 'PHYSICAL SCIENCES DEPARTMENT; UK COLLEGE' : u;
  }

  static String _canonicalDeptKey(AssessmentCategory category, String rawDept) {
    return _canonicalDeptTitle(category, rawDept).trim().toUpperCase();
  }

  static List<String> _buildEvaluatorRoster({
    required List<UserProfile> officers,
    required List<AssessmentSubmission> submissions,
    required int maxSlots,
  }) {
    final seen = <String>{};
    final out = <String>[];

    final sortedOfficers = officers
        .where((o) => !o.isAdmin && o.isActive)
        .toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));

    for (final o in sortedOfficers) {
      final name = o.fullName.trim().toUpperCase();
      if (name.isNotEmpty && seen.add(name)) {
        out.add(name);
        if (out.length >= maxSlots) return out;
      }
    }
    for (final s in submissions) {
      final name = s.officerName.trim().toUpperCase();
      if (name.isNotEmpty && seen.add(name)) {
        out.add(name);
        if (out.length >= maxSlots) return out;
      }
    }
    return out;
  }
}

class _OfficialSection {
  const _OfficialSection({
    required this.title,
    required this.canonicalKey,
    required this.rankedTeachers,
  });

  final String title;
  final String canonicalKey;
  final List<TeacherAppraisalResult> rankedTeachers;
}

class _SpecialSectionSpec {
  const _SpecialSectionSpec({
    required this.inputSheetName,
    required this.generalStartRow,
    required this.generalEndRow,
    required this.teachers,
  });

  final String inputSheetName;
  final int generalStartRow;
  final int generalEndRow;
  final List<TeacherProfile> teachers;
}
