import 'dart:math' as math;
import 'package:flutter/services.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../utils/staff_code_sorter.dart';
import 'date_guardrail.dart';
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
  //    Per Directorate Officer & Week: populates allocated teacher names
  //    (from `allocations`) AND overlays submitted assessments (Class, Subject,
  //    and 49 sub-parameter scores) across MONDAY..THURSDAY, SATURDAY, NIGHT
  //    while all 6 COLLATION tabs auto-calculate via template formulas.
  // ===========================================================================
  static Future<Uint8List> exportDailyAssessmentWorkbook({
    required String officerName,
    String? officerId,
    required int weekNumber,
    required List<AssessmentSubmission> submissions,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
    List<AllocationSlot> allocations = const [],
    List<StaffMember> staffRegistry = const [],
    Uint8List? templateBytes,
  }) async {
    final bytes = await _loadAssetBytes(dailyTemplateAsset, templateBytes);
    final wb = OoxmlTemplateWorkbook.fromBytes(bytes);

    final teacherById = <String, TeacherProfile>{
      for (final t in teachers) t.id: t,
    };
    final teacherByCode = <String, TeacherProfile>{
      for (final t in teachers)
        if (t.code.trim().isNotEmpty) t.code.trim().toUpperCase(): t,
    };
    final staffByCode = <String, StaffMember>{
      for (final s in staffRegistry)
        if (s.staffCode.trim().isNotEmpty) s.staffCode.trim().toUpperCase(): s,
    };
    final teacherByNightCode = <String, TeacherProfile>{
      for (final s in staffRegistry)
        if (s.nightCode.trim().isNotEmpty &&
            teacherByCode.containsKey(s.staffCode.trim().toUpperCase()))
          s.nightCode.trim().toUpperCase():
              teacherByCode[s.staffCode.trim().toUpperCase()]!,
    };
    final staffByNightCode = <String, StaffMember>{
      for (final s in staffRegistry)
        if (s.nightCode.trim().isNotEmpty) s.nightCode.trim().toUpperCase(): s,
    };

    final officerUpper = officerName.trim().toUpperCase();
    final officerIdClean = (officerId ?? '').trim();

    bool matchesOfficer(String? slotOfficerId, String slotOfficerName) {
      if (officerUpper.isEmpty && officerIdClean.isEmpty) return true;
      if (officerIdClean.isNotEmpty &&
          slotOfficerId != null &&
          slotOfficerId.trim() == officerIdClean) {
        return true;
      }
      return officerUpper.isNotEmpty &&
          slotOfficerName.trim().toUpperCase() == officerUpper;
    }

    final matchingSubs = submissions.where((s) {
      return s.weekNumber == weekNumber &&
          matchesOfficer(s.officerId, s.officerName);
    }).toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    final matchingSlots = allocations.where((a) {
      return a.weekNumber == weekNumber &&
          matchesOfficer(a.officerId, a.officerName);
    }).toList()
      ..sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));

    const daySheets = <String, ({String dayOfWeek, String collationSheet})>{
      'MONDAY': (dayOfWeek: 'Monday', collationSheet: 'M. COLLATION'),
      'TUESDAY': (dayOfWeek: 'Tuesday', collationSheet: 'T. COLLATION'),
      'WEDNESDAY': (dayOfWeek: 'Wednesday', collationSheet: 'W. COLLATION'),
      'THURSDAY': (dayOfWeek: 'Thursday', collationSheet: 'TH. COLLATION'),
      'SATURDAY': (dayOfWeek: 'Saturday', collationSheet: 'S. COLLATION'),
      'NIGHT': (dayOfWeek: 'Night', collationSheet: 'N.COLLATION'),
    };

    final groupedSubs = <String, List<AssessmentSubmission>>{
      for (final k in daySheets.keys) k: [],
    };
    for (final s in matchingSubs) {
      groupedSubs[_dailySheetNameFor(s)]!.add(s);
    }

    final groupedSlots = <String, List<AllocationSlot>>{
      for (final k in daySheets.keys) k: [],
    };
    for (final slot in matchingSlots) {
      groupedSlots[_dailySheetNameForSlot(slot)]!.add(slot);
    }

    for (final entry in daySheets.entries) {
      final daySheetName = entry.key;
      final dayInfo = entry.value;
      final sheet = wb.sheet(daySheetName);
      final daySubs = groupedSubs[daySheetName]!;
      final daySlots = groupedSlots[daySheetName]!;

      sheet.setString('H4', 'WEEK: $weekNumber');
      sheet.setString(
        'M4',
        officerUpper.isEmpty ? 'ALL OFFICERS' : officerUpper,
      );

      final scheduledDate = daySlots.isNotEmpty
          ? daySlots.first.scheduledDate
          : (daySubs.isNotEmpty
              ? daySubs.first.date
              : DateGuardrail.scheduledDateFor(
                  termStartDate: config.termStartDate,
                  weekNumber: weekNumber,
                  dayOfWeek: dayInfo.dayOfWeek,
                ));
      sheet.setExcelDate('E4', scheduledDate);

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

      // Build unified teacher entries: allocated teachers first (sorted by staff
      // code) with any matching submission attached, plus any off-plan submissions.
      final entries = <({
        String code,
        String displayName,
        AssessmentSubmission? sub,
      })>[];
      final seenCodes = <String>{};
      final consumedSubIds = <String>{};

      final allocatedCodes = <String>[];
      for (final slot in daySlots) {
        for (final rawCode in slot.staffCodes) {
          final code = rawCode.trim().toUpperCase();
          if (code.isNotEmpty && seenCodes.add(code)) {
            allocatedCodes.add(code);
          }
        }
      }
      allocatedCodes.sort(StaffCodeSorter.compareCodes);

      for (final code in allocatedCodes) {
        final teacher = teacherByCode[code] ?? teacherByNightCode[code];
        final staff = staffByCode[code] ?? staffByNightCode[code];
        final matchedSub = daySubs.cast<AssessmentSubmission?>().firstWhere(
          (s) {
            if (consumedSubIds.contains(s!.id)) return false;
            final sCode = s.teacherCode.trim().toUpperCase();
            if (sCode.isNotEmpty && sCode == code) return true;
            if (teacher != null &&
                teacher.id.isNotEmpty &&
                s.teacherId == teacher.id) {
              return true;
            }
            return false;
          },
          orElse: () => null,
        );
        if (matchedSub != null) {
          consumedSubIds.add(matchedSub.id);
        }

        final resolvedName = (teacher?.name.trim().isNotEmpty == true)
            ? teacher!.name.trim()
            : ((staff?.name.trim().isNotEmpty == true)
                ? staff!.name.trim()
                : (matchedSub?.matchedTeacherName.trim().isNotEmpty == true
                    ? matchedSub!.matchedTeacherName.trim()
                    : (matchedSub?.enteredTeacherName.trim() ?? '')));
        final label = resolvedName.isNotEmpty
            ? '$resolvedName ($code)'
            : code;
        entries.add((code: code, displayName: label, sub: matchedSub));
      }

      // Append any remaining submitted assessments not in the allocation slots
      for (final sub in daySubs) {
        if (consumedSubIds.contains(sub.id)) continue;
        final teacher = teacherById[sub.teacherId];
        final tName = sub.matchedTeacherName.trim().isNotEmpty
            ? sub.matchedTeacherName.trim()
            : (teacher?.name.trim() ?? sub.enteredTeacherName.trim());
        final code = sub.teacherCode.trim().toUpperCase();
        final label = code.isNotEmpty &&
                tName.isNotEmpty &&
                !tName.toUpperCase().contains('($code)')
            ? '$tName ($code)'
            : (tName.isNotEmpty ? tName : code);
        entries.add((code: code, displayName: label, sub: sub));
      }

      // Populate teacher names (Row 7) & scores when submitted (up to 15 cols D..R)
      for (var i = 0; i < entries.length && i < 15; i++) {
        final item = entries[i];
        final col = OoxmlCoords.indexToCol(3 + i);
        final sub = item.sub;
        final label = (sub != null && sub.isAbsent)
            ? '${item.displayName} (ABSENT)'
            : item.displayName;
        sheet.setString('${col}7', label);

        if (sub != null) {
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
      }

      // Refresh cached formula results on day total rows & collation sheet
      sheet.clearFormulaCachedValues();
      wb.sheet(dayInfo.collationSheet).clearFormulaCachedValues();
    }

    return wb.encode();
  }

  static String _dailySheetNameForSlot(AllocationSlot slot) {
    if (slot.category == AssessmentCategory.nightSchool) return 'NIGHT';
    if (slot.category == AssessmentCategory.saturdaySchool) return 'SATURDAY';
    final d = slot.dayOfWeek.trim().toUpperCase();
    if (d.startsWith('MON')) return 'MONDAY';
    if (d.startsWith('TUE')) return 'TUESDAY';
    if (d.startsWith('WED')) return 'WEDNESDAY';
    if (d.startsWith('THU') || d.startsWith('FRI')) return 'THURSDAY';
    if (d.startsWith('SAT')) return 'SATURDAY';
    if (d.startsWith('NIG')) return 'NIGHT';
    return 'MONDAY';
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
    final divisor = category == AssessmentCategory.nurseryPrimary
        ? config.nurPriDivisor
        : config.secDivisor;
    final safeDivisor = divisor <= 0 ? 113.0 : divisor;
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
    final teacherTabAvgRow = <String, int>{};
    final c1WeightedByTeacher = <String, List<double>>{};
    final c2WeightedByTeacher = <String, List<double>>{};
    final c1HasByTeacher = <String, bool>{};
    final c2HasByTeacher = <String, bool>{};
    var maxEvalNameLen = 22;

    for (final teacher in orderedTeachers) {
      final tab = wb.cloneSheet(
        sourceSheetName: 'Teacher name',
        desiredNewName: teacher.name.toUpperCase(),
      );
      teacherTabNames[teacher.id] = tab.name;

      tab.setString('A1', config.schoolName.toUpperCase());
      tab.setString('A2', teacher.name.toUpperCase());
      tab.setString('H2', config.termTitle.toUpperCase());

      // Populate Evaluator names B6:B23 and Cycle 1 (C..L) / Cycle 2 (M..V) raw sums
      final tSubs = submissions
          .where((s) =>
              s.category == category &&
              ScoringEngine.submissionMatchesTeacher(s, teacher))
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));

      final c1Subs = tSubs.where((s) => s.cycleNumber <= 1).toList();
      final c2Subs = tSubs.where((s) => s.cycleNumber >= 2).toList();

      final rowEvalLabels = List<String>.filled(18, '');
      for (var i = 0; i < officerRoster.length && i < 18; i++) {
        rowEvalLabels[i] = officerRoster[i];
      }

      final c1Stats = _fillWeightedCycleColumns(
        tab: tab,
        cycleSubs: c1Subs,
        startColIdx: 2, // Column C
        rowEvalLabels: rowEvalLabels,
        divisor: safeDivisor,
      );
      final c2Stats = _fillWeightedCycleColumns(
        tab: tab,
        cycleSubs: c2Subs,
        startColIdx: 12, // Column M
        rowEvalLabels: rowEvalLabels,
        divisor: safeDivisor,
      );

      c1WeightedByTeacher[teacher.id] = c1Stats.weightedAvgs;
      c2WeightedByTeacher[teacher.id] = c2Stats.weightedAvgs;
      c1HasByTeacher[teacher.id] = c1Stats.hasNumeric;
      c2HasByTeacher[teacher.id] = c2Stats.hasNumeric;

      var lastUsedEvalIdx = officerRoster.isEmpty
          ? 0
          : (officerRoster.length - 1).clamp(0, 17);
      for (var i = 0; i < 18; i++) {
        final r = 6 + i;
        if (rowEvalLabels[i].isNotEmpty) {
          if (i > lastUsedEvalIdx) lastUsedEvalIdx = i;
          if (rowEvalLabels[i].length > maxEvalNameLen) {
            maxEvalNameLen = rowEvalLabels[i].length;
          }
          tab.setString('B$r', rowEvalLabels[i]);
        } else {
          tab.clearCell('B$r');
        }
      }
      final evalCount = math.max(1, lastUsedEvalIdx + 1);

      // Preserve exact R24 (=SUM) & R25 (=IFERROR(AVERAGE(...)*A$28*(4/113 or 4/115)," "))
      // AND embed cached <v> values so WPS/Mobile viewers show calculations immediately!
      for (var p = 0; p < 10; p++) {
        final c1Col = OoxmlCoords.indexToCol(2 + p);
        if (c1Stats.hasNumeric) {
          tab.setFormulaCachedValue('$c1Col${24}', number: c1Stats.rawTotals[p]);
          tab.setFormulaCachedValue('$c1Col${25}', number: c1Stats.weightedAvgs[p]);
        } else {
          tab.setFormulaCachedValue('$c1Col${24}', number: 0);
          tab.setFormulaCachedValue('$c1Col${25}', text: ' ');
        }

        final c2Col = OoxmlCoords.indexToCol(12 + p);
        if (c2Stats.hasNumeric) {
          tab.setFormulaCachedValue('$c2Col${24}', number: c2Stats.rawTotals[p]);
          tab.setFormulaCachedValue('$c2Col${25}', number: c2Stats.weightedAvgs[p]);
        } else {
          tab.setFormulaCachedValue('$c2Col${24}', number: 0);
          tab.setFormulaCachedValue('$c2Col${25}', text: ' ');
        }
      }

      // Dynamically remove unused spare evaluator rows (6 + evalCount .. 23)
      final firstSpareEvalRow = 6 + evalCount;
      if (firstSpareEvalRow <= 23) {
        tab.deleteRowRangeAndShift(firstSpareEvalRow, 23);
      }
      final shiftedAvgRow = 7 + evalCount;
      teacherTabAvgRow[teacher.id] = shiftedAvgRow;

      // Clean non-overlapping column widths on individual teacher tab
      tab.ensureMinColumnWidth(1, 13.0);
      tab.ensureMinColumnWidth(
        2,
        (maxEvalNameLen + 5).clamp(28, 42).toDouble(),
      );
      for (var colIdx = 3; colIdx <= 22; colIdx++) {
        tab.ensureMinColumnWidth(colIdx, 9.5);
      }
      final tabBounds = tab.detectContentBounds();
      tab.trimSheetToBounds(
        maxColIdx: math.max(21, tabBounds.maxColIdx),
        maxRowIdx: math.max(10 + evalCount, tabBounds.maxRowIdx),
      );
    }

    if (orderedTeachers.isNotEmpty) {
      wb.deleteSheet('Teacher name');
    }

    final reportSubtitle = category == AssessmentCategory.nurseryPrimary
        ? '${config.termTitle.toUpperCase()} — NURSERY / PRIMARY ASSESSMENT'
        : '${config.termTitle.toUpperCase()} — SECONDARY ASSESSMENT';
    final schoolHeader = config.schoolName.toUpperCase();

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
    final waMerges = <String>['B2:N2', 'B3:N3'];

    if (waTitleTpl != null) wa.stampRowTemplate(waTitleTpl, 2);
    wa.setString('B2', schoolHeader);
    if (waSubTpl != null) wa.stampRowTemplate(waSubTpl, 3);
    wa.setString('B3', reportSubtitle);

    final waDeptHeaderRow = <String, int>{};
    final waTeacherNameRow = <String, int>{};
    final waTeacherAvgRow = <String, int>{};
    var maxNameWidthWa = 28;

    var curRow = 5;
    for (final sec in sections) {
      if (sec.rankedTeachers.isEmpty && orderedTeachers.isNotEmpty) {
        continue;
      }
      if (waDeptTpl != null) wa.stampRowTemplate(waDeptTpl, curRow);
      wa.setString('B$curRow', sec.title);
      waDeptHeaderRow[sec.title] = curRow;
      curRow++;

      for (final res in sec.rankedTeachers) {
        final tabName = teacherTabNames[res.teacher.id];
        if (tabName == null) continue;
        final qTab = OoxmlTemplateWorkbook.quoteSheetName(tabName);
        final upperName = res.teacher.name.toUpperCase();
        if (upperName.length > maxNameWidthWa) {
          maxNameWidthWa = upperName.length;
        }

        final hasC1 = c1HasByTeacher[res.teacher.id] ?? false;
        final hasC2 = c2HasByTeacher[res.teacher.id] ?? false;
        final c1W = c1WeightedByTeacher[res.teacher.id] ?? List<double>.filled(10, 0.0);
        final c2W = c2WeightedByTeacher[res.teacher.id] ?? List<double>.filled(10, 0.0);

        final nameRow = curRow;
        if (waNameTpl != null) wa.stampRowTemplate(waNameTpl, nameRow);
        wa.setFormula('B$nameRow', '$qTab!A2', cachedString: upperName);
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

        final tabAvgRow = teacherTabAvgRow[res.teacher.id] ?? 25;
        final c1Row = curRow + 2;
        if (waC1Tpl != null) wa.stampRowTemplate(waC1Tpl, c1Row);
        wa.setString('B$c1Row', 'CYCLE 1');
        var c1Sum = 0.0;
        for (var p = 0; p < 10; p++) {
          final col = OoxmlCoords.indexToCol(2 + p);
          c1Sum += c1W[p];
          wa.setFormula(
            '$col$c1Row',
            '$qTab!$col\$$tabAvgRow',
            cachedNumber: hasC1 ? c1W[p] : null,
            cachedString: hasC1 ? null : '',
          );
        }
        wa.setFormula(
          'M$c1Row',
          'IFERROR(SUM(C$c1Row:L$c1Row)/10,"")',
          cachedNumber: c1Sum / 10.0,
        );
        wa.setFormula(
          'N$c1Row',
          'IFERROR(SUM(C$c1Row:L$c1Row),"")',
          cachedNumber: c1Sum,
        );

        final c2Row = curRow + 3;
        if (waC2Tpl != null) wa.stampRowTemplate(waC2Tpl, c2Row);
        wa.setString('B$c2Row', 'CYCLE 2');
        var c2Sum = 0.0;
        for (var p = 0; p < 10; p++) {
          final col = OoxmlCoords.indexToCol(2 + p);
          final srcCol = OoxmlCoords.indexToCol(12 + p); // M..V
          c2Sum += c2W[p];
          wa.setFormula(
            '$col$c2Row',
            '$qTab!$srcCol\$$tabAvgRow',
            cachedNumber: hasC2 ? c2W[p] : null,
            cachedString: hasC2 ? null : '',
          );
        }
        wa.setFormula(
          'M$c2Row',
          'IFERROR(SUM(C$c2Row:L$c2Row)/10,"")',
          cachedNumber: c2Sum / 10.0,
        );
        wa.setFormula(
          'N$c2Row',
          'IFERROR(SUM(C$c2Row:L$c2Row),"")',
          cachedNumber: c2Sum,
        );

        final avgRow = curRow + 4;
        if (waAvgTpl != null) wa.stampRowTemplate(waAvgTpl, avgRow);
        wa.setString('B$avgRow', 'AVERAGE');
        final hasAny = hasC1 || hasC2;
        final avgParamList = List<double>.filled(10, 0.0);
        var avgRowSum = 0.0;
        for (var p = 0; p < 10; p++) {
          final col = OoxmlCoords.indexToCol(2 + p);
          final pAvg = (hasC1 && hasC2)
              ? (c1W[p] + c2W[p]) / 2.0
              : (hasC1 ? c1W[p] : (hasC2 ? c2W[p] : 0.0));
          avgParamList[p] = pAvg;
          avgRowSum += pAvg;
          wa.setFormula(
            '$col$avgRow',
            'IFERROR(AVERAGE($col$c1Row:$col$c2Row),"")',
            cachedNumber: hasAny ? pAvg : null,
            cachedString: hasAny ? null : '',
          );
        }
        wa.setFormula(
          'M$avgRow',
          'IFERROR(SUM(C$avgRow:L$avgRow)/10,"")',
          cachedNumber: avgRowSum / 10.0,
        );
        wa.setFormula(
          'N$avgRow',
          'IFERROR(AVERAGE(N$c1Row:N$c2Row),"")',
          cachedNumber: (c1Sum + c2Sum) / 2.0,
        );
        waTeacherAvgRow[res.teacher.id] = avgRow;

        final totRow = curRow + 5;
        if (waTotTpl != null) wa.stampRowTemplate(waTotTpl, totRow);
        wa.setString('B$totRow', 'TOTAL');
        var totRowSum = 0.0;
        for (var p = 0; p < 10; p++) {
          final col = OoxmlCoords.indexToCol(2 + p);
          final pTot = (hasC1 ? c1W[p] : 0.0) + (hasC2 ? c2W[p] : 0.0);
          totRowSum += pTot;
          wa.setFormula(
            '$col$totRow',
            'IFERROR(SUM($col$c1Row:$col$c2Row),"")',
            cachedNumber: totRowSum >= 0 && hasAny ? pTot : 0.0,
          );
        }
        wa.setFormula(
          'M$totRow',
          'IFERROR(SUM(C$totRow:L$totRow)/10,"")',
          cachedNumber: totRowSum / 10.0,
        );
        wa.setFormula(
          'N$totRow',
          'IFERROR(SUM(N$c1Row:N$c2Row),"")',
          cachedNumber: c1Sum + c2Sum,
        );

        curRow += 7; // 6 rows + 1 visual spacer row
      }
      curRow++;
    }
    wa.setMergedCells(waMerges);
    wa.setDimension('A1:N${curRow + 2}');
    wa.ensureMinColumnWidth(1, 7.0);
    wa.ensureMinColumnWidth(2, (maxNameWidthWa + 6).clamp(34, 48).toDouble());
    for (var colIdx = 3; colIdx <= 12; colIdx++) {
      wa.ensureMinColumnWidth(colIdx, 11.5);
    }
    wa.ensureMinColumnWidth(13, 13.0);
    wa.ensureMinColumnWidth(14, 13.0);
    wa.trimSheetToBounds(
      maxColIdx: 13,
      maxRowIdx: math.max(5, curRow - 1),
    );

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
    dm.setFormula('A1', "'WEEKLY AVERAGE'!B2", cachedString: schoolHeader);
    if (dmSubTpl != null) dm.stampRowTemplate(dmSubTpl, 2);
    dm.setFormula('A2', "'WEEKLY AVERAGE'!B3", cachedString: reportSubtitle);

    var r = 3;
    final deptAvgRowByKey = <String, int>{};
    final deptAvgValueByKey = <String, double>{};
    final teacherSummaryRowById = <String, int>{};
    final teacherAvgValueById = <String, double>{};
    var maxNameWidthDm = 28;

    for (final sec in sections) {
      if (sec.rankedTeachers.isEmpty && orderedTeachers.isNotEmpty) {
        continue;
      }
      if (dmBannerTpl != null) dm.stampRowTemplate(dmBannerTpl, r);
      final waDeptRow = waDeptHeaderRow[sec.title];
      if (waDeptRow != null) {
        dm.setFormula(
          'A$r',
          "'WEEKLY AVERAGE'!B$waDeptRow",
          cachedString: sec.title,
        );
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
      final secColValues = List.generate(12, (_) => <double>[]);

      if (sec.rankedTeachers.isEmpty) {
        // Keep 1 clean blank styled row so the section visual frame stays intact
        if (dmDataTpl != null) dm.stampRowTemplate(dmDataTpl, r);
        dm.setNumber('A$r', 1);
        dm.setFormula('M$r', 'SUM(C$r:L$r)', cachedNumber: 0);
        dm.setFormula('N$r', 'IFERROR(AVERAGE(C$r:L$r)," ")', cachedString: ' ');
        secColValues[10].add(0.0);
        r++;
      } else {
        for (var idx = 0; idx < sec.rankedTeachers.length; idx++) {
          final res = sec.rankedTeachers[idx];
          if (dmDataTpl != null) dm.stampRowTemplate(dmDataTpl, r);
          dm.setNumber('A$r', idx + 1);
          final upperName = res.teacher.name.toUpperCase();
          if (upperName.length > maxNameWidthDm) {
            maxNameWidthDm = upperName.length;
          }

          final hasC1 = c1HasByTeacher[res.teacher.id] ?? false;
          final hasC2 = c2HasByTeacher[res.teacher.id] ?? false;
          final hasAny = hasC1 || hasC2;
          final c1W = c1WeightedByTeacher[res.teacher.id] ?? List<double>.filled(10, 0.0);
          final c2W = c2WeightedByTeacher[res.teacher.id] ?? List<double>.filled(10, 0.0);

          final waNameR = waTeacherNameRow[res.teacher.id];
          final waAvgR = waTeacherAvgRow[res.teacher.id];
          var rowSum = 0.0;
          if (waNameR != null && waAvgR != null) {
            dm.setFormula(
              'B$r',
              "'WEEKLY AVERAGE'!B$waNameR",
              cachedString: upperName,
            );
            for (var p = 0; p < 10; p++) {
              final col = OoxmlCoords.indexToCol(2 + p);
              final pVal = (hasC1 && hasC2)
                  ? (c1W[p] + c2W[p]) / 2.0
                  : (hasC1 ? c1W[p] : (hasC2 ? c2W[p] : 0.0));
              if (hasAny) {
                rowSum += pVal;
                secColValues[p].add(pVal);
              }
              dm.setFormula(
                '$col$r',
                "'WEEKLY AVERAGE'!$col\$$waAvgR",
                cachedNumber: hasAny ? pVal : null,
                cachedString: hasAny ? null : '',
              );
            }
          } else {
            dm.setString('B$r', upperName);
          }

          secColValues[10].add(rowSum);
          dm.setFormula('M$r', 'SUM(C$r:L$r)', cachedNumber: rowSum);
          if (hasAny) {
            final rowAvg = rowSum / 10.0;
            secColValues[11].add(rowAvg);
            teacherAvgValueById[res.teacher.id] = rowAvg;
            dm.setFormula(
              'N$r',
              'IFERROR(AVERAGE(C$r:L$r)," ")',
              cachedNumber: rowAvg,
            );
          } else {
            dm.setFormula(
              'N$r',
              'IFERROR(AVERAGE(C$r:L$r)," ")',
              cachedString: ' ',
            );
          }
          teacherSummaryRowById[res.teacher.id] = r;
          r++;
        }
      }
      final lastRow = r - 1;

      if (dmAvgTpl != null) dm.stampRowTemplate(dmAvgTpl, r);
      dm.setString('B$r', 'AVERAGE');
      for (var c = 2; c <= 13; c++) {
        final col = OoxmlCoords.indexToCol(c);
        final list = secColValues[c - 2];
        if (list.isNotEmpty) {
          final colAvg = list.reduce((a, b) => a + b) / list.length;
          if (c == 13) deptAvgValueByKey[sec.canonicalKey] = colAvg;
          dm.setFormula(
            '$col$r',
            'IFERROR(AVERAGE($col$firstRow:$col$lastRow)," ")',
            cachedNumber: colAvg,
          );
        } else {
          dm.setFormula(
            '$col$r',
            'IFERROR(AVERAGE($col$firstRow:$col$lastRow)," ")',
            cachedString: ' ',
          );
        }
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
      final hodCols = List.generate(4, (_) => <double>[]);
      if (hodTeachers.isEmpty) {
        if (dmHodDataTpl != null) dm.stampRowTemplate(dmHodDataTpl, r);
        dm.setNumber('A$r', 1);
        dm.setFormula('E$r', 'SUM(C$r,D$r)', cachedNumber: 0);
        dm.setFormula('F$r', 'IFERROR(AVERAGE(C$r:D$r)," ")', cachedString: ' ');
        hodCols[2].add(0.0);
        r++;
      } else {
        for (var i = 0; i < hodTeachers.length; i++) {
          final hod = hodTeachers[i];
          if (dmHodDataTpl != null) dm.stampRowTemplate(dmHodDataTpl, r);
          dm.setNumber('A$r', i + 1);
          final hodUpper = hod.name.toUpperCase();
          if (hodUpper.length > maxNameWidthDm) maxNameWidthDm = hodUpper.length;
          dm.setString('B$r', hodUpper);

          final hodPersonalRow = teacherSummaryRowById[hod.id];
          final hodVal = teacherAvgValueById[hod.id];
          if (hodPersonalRow != null) {
            dm.setFormula(
              'C$r',
              'N$hodPersonalRow',
              cachedNumber: hodVal,
              cachedString: hodVal == null ? ' ' : null,
            );
            if (hodVal != null) hodCols[0].add(hodVal);
          }
          final deptKey = _canonicalDeptKey(category, hod.department);
          final deptRow = deptAvgRowByKey[deptKey];
          final deptVal = deptAvgValueByKey[deptKey];
          if (deptRow != null) {
            dm.setFormula(
              'D$r',
              'N$deptRow',
              cachedNumber: deptVal,
              cachedString: deptVal == null ? ' ' : null,
            );
            if (deptVal != null) hodCols[1].add(deptVal);
          }
          final cUsed = hodVal != null;
          final dUsed = deptVal != null;
          final eSum = (hodVal ?? 0.0) + (deptVal ?? 0.0);
          hodCols[2].add(eSum);
          dm.setFormula('E$r', 'SUM(C$r,D$r)', cachedNumber: eSum);
          if (cUsed || dUsed) {
            final fAvg = eSum / ((cUsed ? 1 : 0) + (dUsed ? 1 : 0));
            hodCols[3].add(fAvg);
            dm.setFormula('F$r', 'IFERROR(AVERAGE(C$r:D$r)," ")', cachedNumber: fAvg);
          } else {
            dm.setFormula('F$r', 'IFERROR(AVERAGE(C$r:D$r)," ")', cachedString: ' ');
          }
          r++;
        }
      }
      final hodLast = r - 1;
      if (dmHodAvgTpl != null) dm.stampRowTemplate(dmHodAvgTpl, r);
      dm.setString('B$r', 'AVERAGE');
      const hodColLetters = ['C', 'D', 'E', 'F'];
      for (var k = 0; k < hodColLetters.length; k++) {
        final col = hodColLetters[k];
        final list = hodCols[k];
        dm.setFormula(
          '$col$r',
          'IFERROR(AVERAGE($col$hodFirst:$col$hodLast)," ")',
          cachedNumber: list.isEmpty ? null : list.reduce((a, b) => a + b) / list.length,
          cachedString: list.isEmpty ? ' ' : null,
        );
      }
      r++;
    }

    dm.setMergedCells(dmMerges);
    dm.setDimension('A1:N${r + 2}');
    dm.ensureMinColumnWidth(1, 6.5);
    dm.ensureMinColumnWidth(2, (maxNameWidthDm + 6).clamp(34, 48).toDouble());
    for (var colIdx = 3; colIdx <= 12; colIdx++) {
      dm.ensureMinColumnWidth(colIdx, 11.5);
    }
    dm.ensureMinColumnWidth(13, 13.0);
    dm.ensureMinColumnWidth(14, 13.0);
    dm.trimSheetToBounds(
      maxColIdx: 13,
      maxRowIdx: math.max(4, r - 1),
    );

    return wb.encode();
  }

  static ({List<double> rawTotals, List<double> weightedAvgs, bool hasNumeric})
      _fillWeightedCycleColumns({
    required OoxmlSheetEditor tab,
    required List<AssessmentSubmission> cycleSubs,
    required int startColIdx,
    required List<String> rowEvalLabels,
    required double divisor,
  }) {
    final rawTotals = List<double>.filled(10, 0.0);
    final rawCounts = List<int>.filled(10, 0);
    if (cycleSubs.isEmpty) {
      return (
        rawTotals: rawTotals,
        weightedAvgs: List<double>.filled(10, 0.0),
        hasNumeric: false,
      );
    }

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
          final rawVal = sub.rawParameterTotal(p);
          tab.setNumber('$col$excelRow', rawVal);
          rawTotals[p] += rawVal;
          rawCounts[p]++;
        }
      }
    }

    final hasNumeric = rawCounts.any((c) => c > 0);
    final weightedAvgs = List<double>.generate(10, (p) {
      if (rawCounts[p] == 0) return 0.0;
      final avgRaw = rawTotals[p] / rawCounts[p];
      final w = kAssessmentRubric[p].unitWeight;
      return avgRaw * w * (4.0 / divisor);
    });
    return (
      rawTotals: rawTotals,
      weightedAvgs: weightedAvgs,
      hasNumeric: hasNumeric,
    );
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
    final isNight = category == AssessmentCategory.nightSchool;
    ga.setString('A1', config.schoolName.toUpperCase());
    ga.setString(
      'A2',
      isNight ? 'NIGHT ASSESSMENT' : 'SATURDAY ASSESSMENT',
    );
    ga.setString(
      'A3',
      '${config.termTitle.toUpperCase()} — ${isNight ? "NIGHT SCHOOL REPORT" : "SATURDAY SCHOOL REPORT"}',
    );

    final catSubs =
        submissions.where((s) => s.category == category).toList();
    final evaluatorRoster = _buildEvaluatorRoster(
      officers: officers,
      submissions: catSubs,
      maxSlots: 16,
    );
    var maxGaTeacherLen = 28;
    var maxEvalLen = 22;
    final sectionStates = <({
      _SpecialSectionSpec spec,
      OoxmlSheetEditor inp,
      int maxSlots,
      int keepCount,
      List<int> finalInpHeaderRows,
      List<int> finalInpAvgRows,
      List<String> teacherNames,
      List<List<double?>> paramAvgs,
    })>[];

    for (final spec in [section1, section2]) {
      final inp = wb.sheet(spec.inputSheetName);
      inp.setString('A1', config.schoolName.toUpperCase());
      inp.setString(
        'A2',
        isNight ? 'NIGHT ASSESSMENT — ${spec.inputSheetName}' : 'SATURDAY ASSESSMENT — ${spec.inputSheetName}',
      );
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

      final secColValues = List.generate(12, (_) => <double>[]);
      final keepCount = ranked.isEmpty ? 1 : math.min(ranked.length, maxSlots);
      final defaultEvalCount = math.max(1, evaluatorRoster.length.clamp(1, 16));
      final blockEvalCounts = List<int>.filled(keepCount, defaultEvalCount);
      final teacherNames = List<String>.filled(keepCount, '');
      final paramAvgs = List.generate(
        keepCount,
        (_) => List<double?>.filled(10, null),
      );

      for (var i = 0; i < maxSlots; i++) {
        final genRow = spec.generalStartRow + i;
        final evalStart = 6 + i * 21;
        final evalEnd = 21 + i * 21;
        final totalRow = evalStart + 16; // e.g. 22
        final avgRow = evalStart + 17;   // e.g. 23
        final headerNameRow = evalStart - 2; // e.g. 4

        if (i < ranked.length) {
          final teacher = ranked[i].teacher;
          final tUpper = teacher.name.toUpperCase();
          teacherNames[i] = tUpper;
          if (tUpper.length > maxGaTeacherLen) maxGaTeacherLen = tUpper.length;
          ga.setString('B$genRow', tUpper);
          inp.setFormulaCachedValue('A$headerNameRow', text: tUpper);

          final tSubs = catSubs
              .where((s) => ScoringEngine.submissionMatchesTeacher(s, teacher))
              .toList()
            ..sort((a, b) => a.date.compareTo(b.date));

          final labels = List<String>.filled(16, '');
          for (var j = 0; j < evaluatorRoster.length && j < 16; j++) {
            labels[j] = evaluatorRoster[j];
          }
          final usedRows = <int>{};
          final pSums = List<double>.filled(10, 0.0);
          final pCounts = List<int>.filled(10, 0);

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
                final rawVal = sub.rawParameterTotal(p);
                inp.setNumber('$col$er', rawVal);
                pSums[p] += rawVal;
                pCounts[p]++;
              }
            }
          }

          var lastUsedJ = evaluatorRoster.isEmpty
              ? 0
              : (evaluatorRoster.length - 1).clamp(0, 15);
          for (var j = 0; j < 16; j++) {
            final er = evalStart + j;
            if (labels[j].isNotEmpty) {
              if (j > lastUsedJ) lastUsedJ = j;
              if (labels[j].length > maxEvalLen) maxEvalLen = labels[j].length;
              inp.setString('B$er', labels[j]);
            } else {
              inp.clearCell('B$er');
            }
          }
          blockEvalCounts[i] = math.max(1, lastUsedJ + 1);

          // Cache INPUTATIONS Row 22 (SUM) & Row 23 (AVERAGE) + GENERAL AVERAGE row
          final hasAnyScore = pCounts.any((c) => c > 0);
          var genSum = 0.0;
          for (var p = 0; p < 10; p++) {
            final col = OoxmlCoords.indexToCol(2 + p);
            inp.setFormulaCachedValue('$col$totalRow', number: pSums[p]);
            if (pCounts[p] > 0) {
              final avgVal = pSums[p] / pCounts[p];
              genSum += avgVal;
              paramAvgs[i][p] = avgVal;
              secColValues[p].add(avgVal);
              inp.setFormulaCachedValue('$col$avgRow', number: avgVal);
              ga.setFormulaCachedValue('$col$genRow', number: avgVal);
            } else {
              inp.setFormulaCachedValue('$col$avgRow', text: '');
              ga.setFormulaCachedValue('$col$genRow', text: '');
            }
          }
          secColValues[10].add(genSum);
          ga.setFormulaCachedValue('M$genRow', number: genSum);
          if (hasAnyScore) {
            final rowAvg = genSum / 10.0;
            secColValues[11].add(rowAvg);
            ga.setFormulaCachedValue('N$genRow', number: rowAvg);
          } else {
            ga.setFormulaCachedValue('N$genRow', text: ' ');
          }
        } else {
          ga.clearCell('B$genRow');
          inp.setFormulaCachedValue('A$headerNameRow', text: '');
          for (var er = evalStart; er <= evalEnd; er++) {
            inp.clearCell('B$er');
            for (var p = 0; p < 10; p++) {
              inp.clearCell('${OoxmlCoords.indexToCol(2 + p)}$er');
            }
          }
          for (var p = 0; p < 10; p++) {
            final col = OoxmlCoords.indexToCol(2 + p);
            inp.setFormulaCachedValue('$col$totalRow', number: 0);
            inp.setFormulaCachedValue('$col$avgRow', text: '');
            ga.setFormulaCachedValue('$col$genRow', text: '');
          }
          ga.setFormulaCachedValue('M$genRow', number: 0);
          ga.setFormulaCachedValue('N$genRow', text: ' ');
        }
      }

      // Section footer AVERAGE row (immediately after spec.generalEndRow)
      final secAvgRow = spec.generalEndRow + 1;
      for (var c = 2; c <= 13; c++) {
        final col = OoxmlCoords.indexToCol(c);
        final list = secColValues[c - 2];
        if (list.isNotEmpty) {
          ga.setFormulaCachedValue(
            '$col$secAvgRow',
            number: list.reduce((a, b) => a + b) / list.length,
          );
        } else {
          ga.setFormulaCachedValue('$col$secAvgRow', text: ' ');
        }
      }

      // Delete unused teacher blocks on INPUTATIONS (starting right after last teacher's AVERAGE row),
      // then spare evaluator rows per block bottom-up
      final firstSpareBlockRow = 3 + keepCount * 21;
      final inpEndRow = math.max(
        inp.detectContentBounds().maxRowIdx,
        25 + maxSlots * 21,
      );
      if (inpEndRow >= firstSpareBlockRow) {
        inp.deleteRowRangeAndShift(firstSpareBlockRow, inpEndRow);
      }
      for (var i = keepCount - 1; i >= 0; i--) {
        final evalStart = 6 + i * 21;
        final evalEnd = 21 + i * 21;
        final firstSpareEval = evalStart + blockEvalCounts[i];
        if (firstSpareEval <= evalEnd) {
          inp.deleteRowRangeAndShift(firstSpareEval, evalEnd);
        }
      }

      final finalInpHeaderRows = <int>[];
      final finalInpAvgRows = <int>[];
      var cumulativeDeleted = 0;
      for (var i = 0; i < keepCount; i++) {
        final selfDeleted = 16 - blockEvalCounts[i];
        finalInpHeaderRows.add((4 + i * 21) - cumulativeDeleted);
        finalInpAvgRows.add((23 + i * 21) - cumulativeDeleted - selfDeleted);
        cumulativeDeleted += selfDeleted;
      }

      inp.ensureMinColumnWidth(1, (maxGaTeacherLen + 6).clamp(28, 44).toDouble());
      inp.ensureMinColumnWidth(2, (maxEvalLen + 6).clamp(28, 44).toDouble());
      for (var colIdx = 3; colIdx <= 12; colIdx++) {
        inp.ensureMinColumnWidth(colIdx, 11.5);
      }
      inp.trimSheetToBounds(
        maxColIdx: 11,
        maxRowIdx: finalInpAvgRows.last,
      );

      sectionStates.add((
        spec: spec,
        inp: inp,
        maxSlots: maxSlots,
        keepCount: keepCount,
        finalInpHeaderRows: finalInpHeaderRows,
        finalInpAvgRows: finalInpAvgRows,
        teacherNames: teacherNames,
        paramAvgs: paramAvgs,
      ));
    }

    // Trim spare template rows from GENERAL AVERAGE bottom-up (Section 2 then Section 1)
    final s2 = sectionStates[1];
    final s2LastTemplateRow =
        isNight ? s2.spec.generalEndRow + 1 : s2.spec.generalEndRow;
    if (s2.keepCount <= s2.maxSlots &&
        s2.spec.generalStartRow + s2.keepCount <= s2LastTemplateRow) {
      ga.deleteRowRangeAndShift(
        s2.spec.generalStartRow + s2.keepCount,
        s2LastTemplateRow,
      );
    }
    final s1 = sectionStates[0];
    if (s1.keepCount < s1.maxSlots) {
      ga.deleteRowRangeAndShift(
        s1.spec.generalStartRow + s1.keepCount,
        s1.spec.generalEndRow,
      );
    }
    final s1Shift = s1.maxSlots - s1.keepCount;
    final secStartFinals = [
      s1.spec.generalStartRow,
      s2.spec.generalStartRow - s1Shift,
    ];

    // Re-wire cross-sheet links after row shifts so zero stale/broken #REF! links remain
    for (var sIdx = 0; sIdx < sectionStates.length; sIdx++) {
      final st = sectionStates[sIdx];
      final secStartFinal = secStartFinals[sIdx];
      final qInp = OoxmlTemplateWorkbook.quoteSheetName(st.spec.inputSheetName);
      for (var i = 0; i < st.keepCount; i++) {
        final finalGenRow = secStartFinal + i;
        final finalInpHeaderRow = st.finalInpHeaderRows[i];
        final finalInpLabelRow = finalInpHeaderRow - 1;
        final finalInpAvgRow = st.finalInpAvgRows[i];
        if (isNight) {
          if (st.teacherNames[i].isNotEmpty) {
            st.inp.setString('A$finalInpLabelRow', st.teacherNames[i]);
          } else {
            st.inp.clearCell('A$finalInpLabelRow');
          }
        }
        st.inp.setFormula(
          'A$finalInpHeaderRow',
          "'GENERAL AVERAGE'!B$finalGenRow",
          cachedString: st.teacherNames[i],
        );
        for (var p = 0; p < 10; p++) {
          final col = OoxmlCoords.indexToCol(2 + p);
          final avgVal = st.paramAvgs[i][p];
          ga.setFormula(
            '$col$finalGenRow',
            '$qInp!$col\$$finalInpAvgRow',
            cachedNumber: avgVal,
            cachedString: avgVal == null ? '' : null,
          );
        }
      }
    }

    ga.ensureMinColumnWidth(1, 7.0);
    ga.ensureMinColumnWidth(2, (maxGaTeacherLen + 6).clamp(34, 48).toDouble());
    for (var colIdx = 3; colIdx <= 12; colIdx++) {
      ga.ensureMinColumnWidth(colIdx, 11.0);
    }
    ga.ensureMinColumnWidth(13, 13.0);
    ga.ensureMinColumnWidth(14, 13.0);
    final sec2EndFinal = secStartFinals[1] + s2.keepCount - 1;
    ga.trimSheetToBounds(
      maxColIdx: 13,
      maxRowIdx: sec2EndFinal,
    );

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

    // Sheet 1: `10 PARAMETERS` stays intact and trims empty trailing grid.
    final paramSheet = wb.sheet('10 PARAMETERS');
    final paramBounds = paramSheet.detectContentBounds();
    paramSheet.trimSheetToBounds(
      maxColIdx: paramBounds.maxColIdx,
      maxRowIdx: paramBounds.maxRowIdx,
    );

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
    sheet.setString(
      'A2',
      '${config.termTitle.toUpperCase()} — TEACHERS\' APPRAISAL',
    );

    var r = 3;
    final deptAvgRowByKey = <String, int>{};
    final deptAvgValByKey = <String, double>{};
    final teacherRowById = <String, int>{};
    final teacherAvgValById = <String, double>{};
    var maxNameLen = 28;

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
      if (sec.rankedTeachers.isEmpty && catTeachers.isNotEmpty) {
        continue;
      }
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
      final secCols = List.generate(12, (_) => <double>[]);

      if (sec.rankedTeachers.isEmpty) {
        if (dataTpl != null) sheet.stampRowTemplate(dataTpl, r);
        sheet.setNumber('A$r', 1);
        sheet.setFormula('M$r', 'SUM(C$r:L$r)', cachedNumber: 0);
        sheet.setFormula('N$r', 'IFERROR(AVERAGE(C$r:L$r)," ")', cachedString: ' ');
        secCols[10].add(0.0);
        r++;
      } else {
        for (var i = 0; i < sec.rankedTeachers.length; i++) {
          final res = sec.rankedTeachers[i];
          if (dataTpl != null) sheet.stampRowTemplate(dataTpl, r);
          sheet.setNumber('A$r', i + 1);
          final upperName = res.teacher.name.toUpperCase();
          if (upperName.length > maxNameLen) maxNameLen = upperName.length;
          sheet.setString('B$r', upperName);

          var rowSum = 0.0;
          if (res.hasScores) {
            for (var p = 0; p < 10; p++) {
              final col = OoxmlCoords.indexToCol(2 + p);
              final v = res.finalByParameter[p];
              sheet.setNumber('$col$r', v);
              secCols[p].add(v);
              rowSum += v;
            }
          }
          secCols[10].add(rowSum);
          sheet.setFormula('M$r', 'SUM(C$r:L$r)', cachedNumber: rowSum);
          if (res.hasScores) {
            final rowAvg = rowSum / 10.0;
            secCols[11].add(rowAvg);
            teacherAvgValById[res.teacher.id] = rowAvg;
            sheet.setFormula(
              'N$r',
              'IFERROR(AVERAGE(C$r:L$r)," ")',
              cachedNumber: rowAvg,
            );
          } else {
            sheet.setFormula(
              'N$r',
              'IFERROR(AVERAGE(C$r:L$r)," ")',
              cachedString: ' ',
            );
          }
          teacherRowById[res.teacher.id] = r;
          r++;
        }
      }
      final lastRow = r - 1;

      if (avgTpl != null) sheet.stampRowTemplate(avgTpl, r);
      sheet.setString('B$r', 'AVERAGE');
      for (var c = 2; c <= 13; c++) {
        final col = OoxmlCoords.indexToCol(c);
        final list = secCols[c - 2];
        if (list.isNotEmpty) {
          final avg = list.reduce((a, b) => a + b) / list.length;
          if (c == 13) deptAvgValByKey[sec.canonicalKey] = avg;
          sheet.setFormula(
            '$col$r',
            'IFERROR(AVERAGE($col$firstRow:$col$lastRow)," ")',
            cachedNumber: avg,
          );
        } else {
          sheet.setFormula(
            '$col$r',
            'IFERROR(AVERAGE($col$firstRow:$col$lastRow)," ")',
            cachedString: ' ',
          );
        }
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
      final hodCols = List.generate(4, (_) => <double>[]);
      if (hodSummaries.isEmpty) {
        if (hodDataTpl != null) sheet.stampRowTemplate(hodDataTpl, r);
        sheet.setNumber('A$r', 1);
        sheet.setFormula('E$r', 'SUM(C$r,D$r)', cachedNumber: 0);
        sheet.setFormula('F$r', 'IFERROR(AVERAGE(C$r:D$r)," ")', cachedString: ' ');
        hodCols[2].add(0.0);
        r++;
      } else {
        for (var i = 0; i < hodSummaries.length; i++) {
          final hs = hodSummaries[i];
          if (hodDataTpl != null) sheet.stampRowTemplate(hodDataTpl, r);
          sheet.setNumber('A$r', i + 1);
          final hodUpper = hs.teacher.name.toUpperCase();
          if (hodUpper.length > maxNameLen) maxNameLen = hodUpper.length;
          sheet.setString('B$r', hodUpper);

          final personalRow = teacherRowById[hs.teacher.id];
          final hodVal = teacherAvgValById[hs.teacher.id] ??
              (hs.hasScores ? hs.hodPersonalAverage : null);
          if (personalRow != null) {
            sheet.setFormula(
              'C$r',
              'N$personalRow',
              cachedNumber: hodVal,
              cachedString: hodVal == null ? ' ' : null,
            );
            if (hodVal != null) hodCols[0].add(hodVal);
          } else if (hs.hasScores) {
            sheet.setNumber('C$r', hs.hodPersonalAverage);
            hodCols[0].add(hs.hodPersonalAverage);
          }

          final deptKey = _canonicalDeptKey(category, hs.departmentName);
          final deptRow = deptAvgRowByKey[deptKey];
          final deptVal = deptAvgValByKey[deptKey] ??
              (hs.departmentAverage > 0 ? hs.departmentAverage : null);
          if (deptRow != null) {
            sheet.setFormula(
              'D$r',
              'N$deptRow',
              cachedNumber: deptVal,
              cachedString: deptVal == null ? ' ' : null,
            );
            if (deptVal != null) hodCols[1].add(deptVal);
          } else if (hs.departmentAverage > 0) {
            sheet.setNumber('D$r', hs.departmentAverage);
            hodCols[1].add(hs.departmentAverage);
          }

          final eSum = (hodVal ?? 0.0) + (deptVal ?? 0.0);
          hodCols[2].add(eSum);
          sheet.setFormula('E$r', 'SUM(C$r,D$r)', cachedNumber: eSum);
          final count = (hodVal != null ? 1 : 0) + (deptVal != null ? 1 : 0);
          if (count > 0) {
            final fAvg = eSum / count;
            hodCols[3].add(fAvg);
            sheet.setFormula('F$r', 'IFERROR(AVERAGE(C$r:D$r)," ")', cachedNumber: fAvg);
          } else {
            sheet.setFormula('F$r', 'IFERROR(AVERAGE(C$r:D$r)," ")', cachedString: ' ');
          }
          r++;
        }
      }
      final hodLast = r - 1;
      if (hodAvgTpl != null) sheet.stampRowTemplate(hodAvgTpl, r);
      sheet.setString('B$r', 'AVERAGE');
      const hodColLetters = ['C', 'D', 'E', 'F'];
      for (var k = 0; k < hodColLetters.length; k++) {
        final col = hodColLetters[k];
        final list = hodCols[k];
        sheet.setFormula(
          '$col$r',
          'IFERROR(AVERAGE($col$hodFirst:$col$hodLast)," ")',
          cachedNumber: list.isEmpty ? null : list.reduce((a, b) => a + b) / list.length,
          cachedString: list.isEmpty ? ' ' : null,
        );
      }
      r++;
    }

    sheet.setMergedCells(merges);
    sheet.setDimension('A1:N${r + 2}');
    sheet.ensureMinColumnWidth(1, 6.5);
    sheet.ensureMinColumnWidth(2, (maxNameLen + 6).clamp(34, 48).toDouble());
    for (var colIdx = 3; colIdx <= 12; colIdx++) {
      sheet.ensureMinColumnWidth(colIdx, 11.5);
    }
    sheet.ensureMinColumnWidth(13, 13.0);
    sheet.ensureMinColumnWidth(14, 13.0);
    sheet.trimSheetToBounds(
      maxColIdx: 13,
      maxRowIdx: math.max(4, r - 1),
    );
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
        .where((o) => o.isDirectorateOfficer && o.isActive)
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
