import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:uuid/uuid.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'allocation_engine.dart';
import 'date_guardrail.dart';
import 'ooxml_template_engine.dart';
import 'teacher_identity_matcher.dart';

/// Official template-backed exporter and Smart Validator / Importer for
/// `JCBest_General_Allocations_Template.xlsx`.
///
/// - **Export:** Surgically fills `WEEKDAY ASSESSMENT`, `SATURDAY ASSESSMENT`,
///   and `NIGHT ASSESSMENT`, dynamically expands/sizes weekday rows to any
///   active officer count `N`, embeds a `veryHidden` `_METADATA_LISTS` sheet
///   with native Excel Data Validation dropdowns for Officer names and
///   chronological `CODE - TEACHER NAME` lists, and locks structural cells
///   under sheet password `12345678`.
/// - **Smart Import:** Reads edited workbooks with [OoxmlWorkbookReader] and
///   validates sheet names, structural headers, dates, code syntax, officer
///   identities (with fuzzy "Did you mean?" suggestions), same-day double-booking,
///   non-resident (`Off School`) Night assignment blocks, and marks edited slots
///   as `isManuallyPinned = true`.
class AllocationExcelService {
  const AllocationExcelService._();

  static const String templateAsset =
      'lib/TEMPLATE/JCBest_General_Allocations_Template.xlsx';

  static const String sheetWeekday = 'WEEKDAY ASSESSMENT';
  static const String sheetSaturday = 'SATURDAY ASSESSMENT';
  static const String sheetNight = 'NIGHT ASSESSMENT';
  static const String sheetLists = '_METADATA_LISTS';
  static const String protectionPassword = '12345678';

  static const List<String> expectedSheets = [
    sheetWeekday,
    sheetSaturday,
    sheetNight,
  ];

  static const Set<String> _excelErrorTokens = {
    '#REF!',
    '#NAME?',
    '#VALUE!',
    '#N/A',
    '#DIV/0!',
    '#NUM!',
    '#NULL!',
  };

  static const Set<String> _ignoredOfficerTokens = {
    'ALL',
    'NONE',
    'N/A',
    'NA',
    '-',
    '--',
    'OFF',
    'HOLIDAY',
    'BREAK',
    'EXAM',
    'EXAMS',
    'MIDTERM',
    'MID-TERM',
  };

  static const Uuid _uuid = Uuid();

  static Future<Uint8List> _loadTemplate(Uint8List? overrideBytes) async {
    if (overrideBytes != null) return overrideBytes;
    final data = await rootBundle.load(templateAsset);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  // ===========================================================================
  // EXPORT (OFFICIAL TEMPLATE + NATIVE DROPDOWNS + SHEET PROTECTION 12345678)
  // ===========================================================================

  /// Exports live [slots] directly into `JCBest_General_Allocations_Template.xlsx`
  /// with native Excel Officer & Chronological Teacher dropdowns and password
  /// protection (`12345678`).
  static Future<Uint8List> exportAllocationsWorkbook({
    required List<AllocationSlot> slots,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
    List<UserProfile> officers = const [],
    Uint8List? templateBytes,
  }) async {
    final bytes = await _loadTemplate(templateBytes);
    final wb = OoxmlTemplateWorkbook.fromBytes(bytes);

    // 1. Build `veryHidden` _METADATA_LISTS sheet for Excel List Data Validations
    final listsSheet = wb.addHiddenSheet(
      name: sheetLists,
      state: 'veryHidden',
      protectionPassword: protectionPassword,
    );

    final leadershipNames = <String>{
      for (final o in officers)
        if (o.isLeadership && o.fullName.trim().isNotEmpty)
          o.fullName.trim().toUpperCase(),
    };

    final officerNames = <String>{
      for (final o in officers)
        if (o.isEligibleForAllocation && o.fullName.trim().isNotEmpty)
          o.fullName.trim().toUpperCase(),
      for (final s in slots)
        if (s.officerName.trim().isNotEmpty &&
            s.officerName.trim().toUpperCase() != 'ALL' &&
            !leadershipNames.contains(s.officerName.trim().toUpperCase()))
          s.officerName.trim().toUpperCase(),
    }.toList()
      ..sort();

    final residentNames = <String>{
      for (final o in officers)
        if (o.isEligibleForAllocation &&
            o.isResident &&
            o.fullName.trim().isNotEmpty)
          o.fullName.trim().toUpperCase(),
    }.toList()
      ..sort();

    final saturdayNames = <String>['ALL', ...officerNames];

    // Chronological Assessable Teacher Names with Codes (`PRI-01 - ORYA EMMANUEL`)
    final sortedTeachers = teachers
        .where((t) => !TeacherCode.isNonTeachingOperational(t))
        .toList()
      ..sort((a, b) => compareStaffCodesNaturally(a.code, b.code));
    final seenT = <String>{};
    final teacherDropdownLabels = <String>[
      for (final t in sortedTeachers)
        if (t.code.trim().isNotEmpty &&
            seenT.add(t.code.trim().toUpperCase()))
          TeacherCode.fromTeacherProfile(t).formattedDropdownLabel,
    ];

    listsSheet.setString('A1', 'OFFICERS');
    for (var i = 0; i < officerNames.length; i++) {
      listsSheet.setString('A${i + 2}', officerNames[i]);
    }
    listsSheet.setString('B1', 'SATURDAY_OFFICERS');
    for (var i = 0; i < saturdayNames.length; i++) {
      listsSheet.setString('B${i + 2}', saturdayNames[i]);
    }
    listsSheet.setString('C1', 'TEACHERS_CHRONOLOGICAL');
    for (var i = 0; i < teacherDropdownLabels.length; i++) {
      listsSheet.setString('C${i + 2}', teacherDropdownLabels[i]);
    }
    listsSheet.setString('D1', 'RESIDENT_OFFICERS');
    final resSource = residentNames.isNotEmpty ? residentNames : officerNames;
    for (var i = 0; i < resSource.length; i++) {
      listsSheet.setString('D${i + 2}', resSource[i]);
    }

    final officerRange = officerNames.isEmpty
        ? ''
        : "'$sheetLists'!\$A\$2:\$A\$${officerNames.length + 1}";
    final satRange = saturdayNames.isEmpty
        ? ''
        : "'$sheetLists'!\$B\$2:\$B\$${saturdayNames.length + 1}";
    final nightRange = resSource.isEmpty
        ? ''
        : "'$sheetLists'!\$D\$2:\$D\$${resSource.length + 1}";

    final activeWeeks = config.totalWeeks.clamp(1, AllocationEngine.totalWeeks);

    _populateWeekdaySheet(
      wb.sheet(sheetWeekday),
      slots: slots
          .where(
            (s) =>
                s.category == AssessmentCategory.nurseryPrimary ||
                s.category == AssessmentCategory.secondary,
          )
          .toList(),
      config: config,
      activeWeeks: activeWeeks,
      officerListRange: officerRange,
    );
    wb.sheet(sheetWeekday).setSheetProtectionPassword(protectionPassword);

    _populateSaturdaySheet(
      wb.sheet(sheetSaturday),
      slots: slots
          .where((s) => s.category == AssessmentCategory.saturdaySchool)
          .toList(),
      config: config,
      activeWeeks: activeWeeks,
      saturdayOfficerRange: satRange,
    );
    wb.sheet(sheetSaturday).setSheetProtectionPassword(protectionPassword);

    _populateNightSheet(
      wb.sheet(sheetNight),
      slots: slots
          .where((s) => s.category == AssessmentCategory.nightSchool)
          .toList(),
      config: config,
      activeWeeks: activeWeeks,
      nightOfficerRange: nightRange,
    );
    wb.sheet(sheetNight).setSheetProtectionPassword(protectionPassword);

    return wb.encode();
  }

  static int _populateWeekdaySheet(
    OoxmlSheetEditor sheet, {
    required List<AllocationSlot> slots,
    required AppraisalConfig config,
    required int activeWeeks,
    required String officerListRange,
  }) {
    if (config.schoolName.trim().isNotEmpty) {
      sheet.setString('A1', '${config.schoolName.trim().toUpperCase()}.');
    }

    // 1. Update Row 5 Excel serial dates strictly for configured Weeks 1..activeWeeks
    for (var w = 1; w <= activeWeeks; w++) {
      for (var dIdx = 0; dIdx < AllocationEngine.weekdayNames.length; dIdx++) {
        final colIdx = 2 + (w - 1) * 4 + dIdx;
        final col = OoxmlCoords.indexToCol(colIdx);
        final dt = DateGuardrail.scheduledDateFor(
          termStartDate: config.termStartDate,
          weekNumber: w,
          dayOfWeek: AllocationEngine.weekdayNames[dIdx],
        );
        sheet.setExcelDate('${col}5', dt);
      }
    }

    // Collect distinct dynamic weekday buckets `(positionLabel, codes)` in EXACT
    // engine row order (Week 1 earliest day first; NEVER re-sorted alphabetically
    // by code so the circular diagonal shift across columns stays unbroken!).
    final distinctGroups =
        <({String posLabel, AssessmentCategory cat, DutyMode dutyMode, List<String> codes})>[];
    final seenBucketKeys = <String>{};

    // Stable canonical location pass preserving original list insertion order within each rank
    final sortedSlots = List<AllocationSlot>.from(slots)
      ..sort((a, b) {
        final wCmp = a.weekNumber.compareTo(b.weekNumber);
        if (wCmp != 0) return wCmp;
        final dCmp = _weekdayIndex(a.dayOfWeek).compareTo(_weekdayIndex(b.dayOfWeek));
        if (dCmp != 0) return dCmp;
        return _locationOrderRank(a.positionLabel)
            .compareTo(_locationOrderRank(b.positionLabel));
      });

    for (final s in sortedSlots) {
      final normPos = _normalizePositionLabel(s.positionLabel);
      final cleanCodes = _cleanCodes(s.staffCodes);
      if (cleanCodes.isEmpty) continue;
      final key = '$normPos|${cleanCodes.join('|')}';
      if (seenBucketKeys.add(key)) {
        distinctGroups.add((
          posLabel: s.positionLabel.trim().toUpperCase(),
          cat: s.category,
          dutyMode: s.dutyMode,
          codes: cleanCodes,
        ));
      }
    }

    final actualRows = distinctGroups.isEmpty ? 1 : distinctGroups.length;
    final lastActiveRow = 6 + actualRows - 1;
    final activeColCount = activeWeeks * 4;
    final maxColIdx = 2 + activeColCount - 1;
    final lastColLetter = OoxmlCoords.indexToCol(maxColIdx);

    // Expand template dynamically ONLY if N > 19 using Row 24 styles
    if (lastActiveRow > 24) {
      final rowTpl = sheet.captureRowTemplate(24);
      if (rowTpl != null) {
        for (var r = 25; r <= lastActiveRow; r++) {
          sheet.stampRowTemplate(rowTpl, r);
        }
      }
    }

    // Clear active officer cells cleanly before writing
    for (var r = 6; r <= lastActiveRow; r++) {
      for (var c = 2; c <= maxColIdx; c++) {
        sheet.clearCell('${OoxmlCoords.indexToCol(c)}$r');
      }
    }

    // Populate Col A (Position) and Col B (Assigned Codes) — both LOCKED in Excel!
    for (var i = 0; i < distinctGroups.length; i++) {
      final excelRow = 6 + i;
      final grp = distinctGroups[i];
      sheet.setString('A$excelRow', grp.posLabel);
      sheet.setString('B$excelRow', grp.codes.join(', '));
    }

    // Map each slot onto its matching row index & populate officer names
    final rowCanonicalCodes = [
      for (final g in distinctGroups) g.codes,
    ];
    final cellOfficers = <String, List<String>>{};
    final occupiedRowForDay = <String, Set<int>>{};

    for (final s in slots) {
      if (s.weekNumber < 1 || s.weekNumber > activeWeeks) {
        continue;
      }
      final dayIdx = _weekdayIndex(s.dayOfWeek);
      if (dayIdx == -1) continue;

      final dayKey = '${s.weekNumber}_$dayIdx';
      final usedRows = occupiedRowForDay.putIfAbsent(dayKey, () => <int>{});
      final targetRowIdx = _matchDynamicWeekdayRowIndex(
        slot: s,
        groups: distinctGroups,
        rowCanonicalCodes: rowCanonicalCodes,
        usedRowsToday: usedRows,
      );
      if (targetRowIdx == -1) continue;
      usedRows.add(targetRowIdx);

      final colIdx = 2 + (s.weekNumber - 1) * 4 + dayIdx;
      final cellRef = '${OoxmlCoords.indexToCol(colIdx)}${6 + targetRowIdx}';
      final name = s.officerName.trim().toUpperCase();
      if (name.isEmpty) continue;
      final list = cellOfficers.putIfAbsent(cellRef, () => <String>[]);
      if (!list.contains(name)) list.add(name);
    }

    cellOfficers.forEach((cellRef, officers) {
      sheet.setString(cellRef, officers.join('/'));
    });

    // Unlock ONLY active Officer grid cells C6:<lastCol><lastActiveRow>;
    // ALL headers, Positions (Col A), and Assigned Codes (Col B) remain LOCKED!
    // No Excel list validation is attached to Assigned Codes (Col B).
    final unlockedRefs = <String>{};
    if (distinctGroups.isNotEmpty) {
      for (var r = 6; r <= lastActiveRow; r++) {
        for (var c = 2; c <= maxColIdx; c++) {
          unlockedRefs.add('${OoxmlCoords.indexToCol(c)}$r');
        }
      }
      if (officerListRange.isNotEmpty) {
        sheet.addListDataValidation(
          sqref: 'C6:$lastColLetter$lastActiveRow',
          formulaRange: officerListRange,
          errorStyle: 'stop',
          showErrorMessage: true,
          promptTitle: 'Directorate Officer',
          prompt: 'Select an active non-leadership Officer from the list.',
          errorTitle: 'Invalid Officer',
          error: 'Select a valid non-leadership Officer from the dropdown list.',
        );
      }
    }

    sheet.enforceStrictSheetLocking(unlockedRefs: unlockedRefs);
    sheet.trimSheetToBounds(maxColIdx: maxColIdx, maxRowIdx: lastActiveRow);
    sheet.setFreezePanes(freezeColumns: 2, freezeRows: 5);
    return lastActiveRow;
  }

  static void _populateSaturdaySheet(
    OoxmlSheetEditor sheet, {
    required List<AllocationSlot> slots,
    required AppraisalConfig config,
    required int activeWeeks,
    required String saturdayOfficerRange,
  }) {
    if (config.schoolName.trim().isNotEmpty) {
      sheet.setString('A1', '${config.schoolName.trim().toUpperCase()}.');
    }

    for (var w = 1; w <= activeWeeks; w++) {
      final col = OoxmlCoords.indexToCol(w); // B=1 ..
      sheet.setString('${col}11', 'ALL');
      for (var r = 5; r <= 10; r++) {
        sheet.clearCell('$col$r');
      }
    }
    for (var r = 5; r <= 10; r++) {
      sheet.clearCell('A$r');
    }

    // Dynamic SEC vs PRI group list up to 6 rows (supports 5 SEC + 1 PRI consolidation!)
    final rowSpecs = <({bool isPri, List<String> codes})>[];
    final validSlots = slots
        .where((s) => s.weekNumber >= 1 && s.weekNumber <= activeWeeks)
        .toList();

    if (validSlots.isNotEmpty) {
      final secGroups = <List<String>>[];
      final priGroups = <List<String>>[];
      final seenSec = <String>{};
      final seenPri = <String>{};

      for (final s in validSlots) {
        final clean = _cleanCodes(s.staffCodes);
        if (clean.isEmpty) continue;
        final key = clean.join('|');
        final isPri = s.department.toUpperCase().contains('PRI') ||
            s.positionLabel.toUpperCase().contains('PRI') ||
            clean.every((c) => c.startsWith('SAT-P') || c.startsWith('PRI'));
        if (isPri) {
          if (seenPri.add(key)) priGroups.add(clean);
        } else {
          if (seenSec.add(key)) secGroups.add(clean);
        }
      }

      secGroups.sort((a, b) => compareStaffCodesNaturally(a.first, b.first));
      priGroups.sort((a, b) => compareStaffCodesNaturally(a.first, b.first));

      for (final g in secGroups) {
        if (rowSpecs.length >= 6) break;
        rowSpecs.add((isPri: false, codes: g));
      }
      for (final g in priGroups) {
        if (rowSpecs.length >= 6) break;
        rowSpecs.add((isPri: true, codes: g));
      }

      for (var i = 0; i < rowSpecs.length; i++) {
        final excelRow = 5 + i;
        final spec = rowSpecs[i];
        final prefix = spec.isPri ? 'PRI' : 'SEC';
        sheet.setString('A$excelRow', '$prefix (${spec.codes.join(', ')})');
      }

      final cellOfficers = <String, List<String>>{};
      final usedRowsByWeek = <int, Set<int>>{};

      for (final s in validSlots) {
        final isPri = s.department.toUpperCase().contains('PRI') ||
            s.positionLabel.toUpperCase().contains('PRI');
        final used = usedRowsByWeek.putIfAbsent(s.weekNumber, () => <int>{});
        final clean = _cleanCodes(s.staffCodes).toSet();

        var bestRow = -1;
        var bestScore = -1;
        for (var r = 0; r < rowSpecs.length; r++) {
          if (rowSpecs[r].isPri != isPri) continue;
          final overlap = rowSpecs[r].codes.where(clean.contains).length;
          final freeBonus = used.contains(r) ? 0 : 1000;
          final score = freeBonus + overlap * 10;
          if (score > bestScore) {
            bestScore = score;
            bestRow = r;
          }
        }
        if (bestRow == -1) continue;
        used.add(bestRow);

        final col = OoxmlCoords.indexToCol(s.weekNumber);
        final cellRef = '$col${5 + bestRow}';
        final name = s.officerName.trim().toUpperCase();
        if (name.isEmpty) continue;
        final list = cellOfficers.putIfAbsent(cellRef, () => <String>[]);
        if (!list.contains(name)) list.add(name);
      }

      cellOfficers.forEach((cellRef, officers) {
        sheet.setString(cellRef, officers.join('/'));
      });
    }

    // Unlock ONLY active Officer grid cells B5:<lastSatCol><5 + rowSpecs.length - 1>;
    // ALL Col A Assigned Codes, headers (Rows 1..4), and footers (P.S:) are LOCKED!
    final unlockedRefs = <String>{};
    final lastSatRow = 5 + rowSpecs.length - 1;
    final lastSatCol = OoxmlCoords.indexToCol(activeWeeks);
    var trimmedSatMaxRow = 13;
    if (rowSpecs.isNotEmpty) {
      if (rowSpecs.length < 6) {
        sheet.deleteRowRangeAndShift(5 + rowSpecs.length, 10);
        trimmedSatMaxRow = 5 + rowSpecs.length + 2; // Keep shifted P.S: rows 11..13
      }
      for (var r = 5; r <= lastSatRow; r++) {
        for (var w = 1; w <= activeWeeks; w++) {
          unlockedRefs.add('${OoxmlCoords.indexToCol(w)}$r');
        }
      }
      if (saturdayOfficerRange.isNotEmpty) {
        sheet.addListDataValidation(
          sqref: 'B5:$lastSatCol$lastSatRow',
          formulaRange: saturdayOfficerRange,
          errorStyle: 'stop',
          showErrorMessage: true,
          promptTitle: 'Saturday Officer',
          prompt: 'Select an Officer or ALL from the dropdown list.',
          errorTitle: 'Invalid Officer',
          error: 'Select a valid Officer or ALL from the list.',
        );
      }
    }

    sheet.enforceStrictSheetLocking(unlockedRefs: unlockedRefs);
    sheet.trimSheetToBounds(maxColIdx: activeWeeks, maxRowIdx: trimmedSatMaxRow);
    sheet.setFreezePanes(freezeColumns: 1, freezeRows: 4);
  }

  static void _populateNightSheet(
    OoxmlSheetEditor sheet, {
    required List<AllocationSlot> slots,
    required AppraisalConfig config,
    required int activeWeeks,
    required String nightOfficerRange,
  }) {
    if (config.schoolName.trim().isNotEmpty) {
      sheet.setString('A1', '${config.schoolName.trim().toUpperCase()}.');
    }

    final activeColCount = activeWeeks * 4;
    final maxColIdx = 2 + activeColCount - 1;
    final lastColLetter = OoxmlCoords.indexToCol(maxColIdx);

    // Clear all template placeholder rows 6..13 first
    for (var r = 6; r <= 13; r++) {
      sheet.clearCell('A$r');
      sheet.clearCell('B$r');
      for (var c = 2; c <= maxColIdx; c++) {
        sheet.clearCell('${OoxmlCoords.indexToCol(c)}$r');
      }
    }

    final validSlots = slots
        .where((s) => s.weekNumber >= 1 && s.weekNumber <= activeWeeks)
        .toList();

    if (validSlots.isEmpty) {
      sheet.setString('A6', 'No Night assessment codes found in database');
      sheet.enforceStrictSheetLocking(unlockedRefs: const {});
      sheet.trimSheetToBounds(maxColIdx: maxColIdx, maxRowIdx: 6);
      return;
    }

    // Build dynamic adjacent rows ONLY for active Night pools (Boys, Girls, or dedicated CBT)
    final rowSpecs = <({
      int nightSlotIdx,
      String wingKind,
      String posLabel,
      List<String> codes,
    })>[];
    final rowIndexByKey = <String, int>{};

    String wingKindOf(AllocationSlot s) {
      if (s.positionLabel.toUpperCase().contains('C.B.T') ||
          s.department.toUpperCase().contains('CBT')) {
        return 'CBT';
      }
      return _isFemaleNightSlot(s) ? 'G' : 'B';
    }

    int wingOrderOf(String kind) => switch (kind) {
          'B' => 0,
          'G' => 1,
          _ => 2,
        };

    final sortedNight = List<AllocationSlot>.from(validSlots)
      ..sort((a, b) {
        final dCmp = _nightDayColumnOffset(a).compareTo(_nightDayColumnOffset(b));
        if (dCmp != 0) return dCmp;
        return wingOrderOf(wingKindOf(a)).compareTo(wingOrderOf(wingKindOf(b)));
      });

    for (final s in sortedNight) {
      final nightSlotIdx = _nightDayColumnOffset(s);
      final wKind = wingKindOf(s);
      final key = '$nightSlotIdx|$wKind';
      if (!rowIndexByKey.containsKey(key) && rowSpecs.length < 8) {
        rowIndexByKey[key] = rowSpecs.length;
        rowSpecs.add((
          nightSlotIdx: nightSlotIdx,
          wingKind: wKind,
          posLabel: s.positionLabel.trim().toUpperCase(),
          codes: _cleanCodes(s.staffCodes),
        ));
      }
    }

    final cellOfficers = <String, List<String>>{};
    for (final s in validSlots) {
      final nightSlotIdx = _nightDayColumnOffset(s);
      final key = '$nightSlotIdx|${wingKindOf(s)}';
      final rowIdx = rowIndexByKey[key];
      if (rowIdx == null) continue;

      final colIdx = 2 + (s.weekNumber - 1) * 4 + nightSlotIdx;
      final cellRef = '${OoxmlCoords.indexToCol(colIdx)}${6 + rowIdx}';
      final name = s.officerName.trim().toUpperCase();
      if (name.isEmpty) continue;
      final list = cellOfficers.putIfAbsent(cellRef, () => <String>[]);
      if (!list.contains(name)) list.add(name);
    }

    for (var i = 0; i < rowSpecs.length; i++) {
      final excelRow = 6 + i;
      final spec = rowSpecs[i];
      sheet.setString('A$excelRow', spec.posLabel);
      sheet.setString('B$excelRow', spec.codes.join(', '));
    }

    cellOfficers.forEach((cellRef, officers) {
      sheet.setString(cellRef, officers.join('/'));
    });

    final lastNightRow = 5 + rowSpecs.length;
    final unlockedRefs = <String>{};
    for (var r = 6; r <= lastNightRow; r++) {
      for (var c = 2; c <= maxColIdx; c++) {
        unlockedRefs.add('${OoxmlCoords.indexToCol(c)}$r');
      }
    }
    if (nightOfficerRange.isNotEmpty && rowSpecs.isNotEmpty) {
      sheet.addListDataValidation(
        sqref: 'C6:$lastColLetter$lastNightRow',
        formulaRange: nightOfficerRange,
        errorStyle: 'stop',
        showErrorMessage: true,
        promptTitle: 'Resident Officer Only',
        prompt: 'Only On School (Resident) non-leadership Officers may assess Night School.',
        errorTitle: 'Invalid Night Officer',
        error: 'Only On School (Resident) non-leadership Officers are allowed for Night School.',
      );
    }

    sheet.enforceStrictSheetLocking(unlockedRefs: unlockedRefs);
    sheet.trimSheetToBounds(maxColIdx: maxColIdx, maxRowIdx: lastNightRow);
    sheet.setFreezePanes(freezeColumns: 2, freezeRows: 5);
  }

  static bool _isFemaleNightSlot(AllocationSlot s) {
    if (s.department.toUpperCase().contains('FEMALE')) return true;
    return s.staffCodes.any(
      (c) =>
          c.toUpperCase().contains('-G') ||
          RegExp(r'^\d+G$').hasMatch(c.toUpperCase()),
    );
  }

  // ===========================================================================
  // SMART IMPORT VALIDATOR & DIFF ENGINE (CONFLICT & RESIDENCY CHECKS)
  // ===========================================================================

  /// Parses an Admin-edited `JCBest_General_Allocations_Template.xlsx`, runs
  /// comprehensive cell-level validation across all 3 sheets (including
  /// non-resident Night guardrails and double-booking checks), and marks
  /// modified/added slots as `isManuallyPinned = true`.
  static AllocationDiffResult parseAndDiffAllocationsWorkbook({
    required Uint8List bytes,
    required List<AllocationSlot> existingSlots,
    required List<UserProfile> profiles,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
  }) {
    final OoxmlWorkbookReader reader;
    try {
      reader = OoxmlWorkbookReader.fromBytes(bytes);
    } catch (e) {
      final issue = AllocationImportIssue(
        severity: AllocationIssueSeverity.error,
        sheetName: 'Workbook',
        cellRef: '',
        row: 0,
        columnLetter: '',
        foundValue: '',
        problem: 'File could not be opened as a valid .xlsx Excel workbook ($e).',
        recommendation:
            'Export a fresh workbook from General Allocations, edit in Microsoft Excel or LibreOffice, and save in .xlsx format.',
      );
      return AllocationDiffResult(
        parsedSlots: const [],
        diffs: const [],
        warnings: const [],
        errors: [issue.toSummaryLine()],
        issues: [issue],
      );
    }

    final issues = <AllocationImportIssue>[];
    final parsed = <AllocationSlot>[];

    final presentSheets = reader.sheets.keys.toSet();
    for (final expected in expectedSheets) {
      if (!presentSheets.contains(expected)) {
        final typoMatch = _closestSheetName(expected, presentSheets);
        if (typoMatch != null) {
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: 'Workbook',
              cellRef: '',
              row: 0,
              columnLetter: '',
              foundValue: typoMatch,
              problem:
                  'Required tab "$expected" is missing (found "$typoMatch", which appears renamed).',
              recommendation:
                  'Rename the tab "$typoMatch" back to "$expected" in Excel without changing tab names.',
            ),
          );
        } else {
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: 'Workbook',
              cellRef: '',
              row: 0,
              columnLetter: '',
              foundValue: presentSheets.join(', '),
              problem: 'Required worksheet tab "$expected" is missing.',
              recommendation:
                  'Use the official General Allocations template exported from this app.',
            ),
          );
        }
      }
    }

    final codeIndex = _StaffCodeIndex.fromTeachers(teachers);
    final officerIndex = _OfficerLookupIndex.fromProfiles(profiles);
    final residentById = <String, bool>{
      for (final p in profiles) p.id: p.isResident,
    };
    final hasAnyResidentDefined = profiles.any((p) => p.isResident);

    final weekdaySheet = reader.sheets[sheetWeekday];
    if (weekdaySheet != null) {
      _parseWeekdaySheet(
        sheet: weekdaySheet,
        config: config,
        codeIndex: codeIndex,
        officerIndex: officerIndex,
        parsed: parsed,
        issues: issues,
      );
    }

    final satSheet = reader.sheets[sheetSaturday];
    if (satSheet != null) {
      _parseSaturdaySheet(
        sheet: satSheet,
        config: config,
        codeIndex: codeIndex,
        officerIndex: officerIndex,
        parsed: parsed,
        issues: issues,
      );
    }

    final nightSheet = reader.sheets[sheetNight];
    if (nightSheet != null) {
      _parseNightSheet(
        sheet: nightSheet,
        config: config,
        codeIndex: codeIndex,
        officerIndex: officerIndex,
        residentById: residentById,
        hasAnyResidentDefined: hasAnyResidentDefined,
        parsed: parsed,
        issues: issues,
      );
    }

    final (matchedParsed, diffs) = _reconcileAndDiff(
      parsedSlots: parsed,
      existingSlots: existingSlots,
    );

    final errors = issues
        .where((i) => i.severity == AllocationIssueSeverity.error)
        .map((i) => i.toSummaryLine())
        .toList();
    final warnings = issues
        .where((i) => i.severity == AllocationIssueSeverity.warning)
        .map((i) => i.toSummaryLine())
        .toList();

    return AllocationDiffResult(
      parsedSlots: matchedParsed,
      diffs: diffs,
      warnings: warnings,
      errors: errors,
      issues: issues,
    );
  }

  static void _parseWeekdaySheet({
    required OoxmlSheetData sheet,
    required AppraisalConfig config,
    required _StaffCodeIndex codeIndex,
    required _OfficerLookupIndex officerIndex,
    required List<AllocationSlot> parsed,
    required List<AllocationImportIssue> issues,
  }) {
    final a5 = sheet.textOf('A5');
    if (!a5.toUpperCase().contains('POSITION')) {
      issues.add(
        AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: sheetWeekday,
          cellRef: 'A5',
          row: 5,
          columnLetter: 'A',
          foundValue: a5,
          problem:
              'Header altered or rows shifted — expected "ASSESSMENT POSITION" in A5.',
          recommendation:
              'Do not insert or delete rows above Row 5. Restore "ASSESSMENT POSITION" in WEEKDAY ASSESSMENT!A5.',
        ),
      );
    }
    final b5 = sheet.textOf('B5');
    if (!b5.toUpperCase().contains('CODE')) {
      issues.add(
        AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: sheetWeekday,
          cellRef: 'B5',
          row: 5,
          columnLetter: 'B',
          foundValue: b5,
          problem:
              'Header altered or columns shifted — expected "ASSIGNED CODES" in B5.',
          recommendation:
              'Do not insert or delete columns before Column C. Restore "ASSIGNED CODES" in WEEKDAY ASSESSMENT!B5.',
        ),
      );
    }

    final activeWeeks = config.totalWeeks.clamp(1, AllocationEngine.totalWeeks);
    final colSchedule = <int, ({int week, String dayOfWeek, DateTime date})>{};
    for (var w = 1; w <= activeWeeks; w++) {
      final startCol = 2 + (w - 1) * 4;
      final wkColLetter = OoxmlCoords.indexToCol(startCol);
      final wkHeader = sheet.textAt(startCol, 4);
      final wkParsed = _extractWeekNumber(wkHeader);
      if (wkParsed != w) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetWeekday,
            cellRef: '${wkColLetter}4',
            row: 4,
            columnLetter: wkColLetter,
            foundValue: wkHeader,
            problem: 'Expected week header "WEEK $w" in ${wkColLetter}4.',
            recommendation:
                'Restore "${wkColLetter}4" to "WEEK $w" and ensure 4 columns (Mon–Thu) per week were not inserted or deleted.',
          ),
        );
      }

      for (var dIdx = 0; dIdx < 4; dIdx++) {
        final colIdx = startCol + dIdx;
        final colLetter = OoxmlCoords.indexToCol(colIdx);
        final dateCell = sheet.cellAt(colIdx, 5);
        final parsedDate = _parseDateCell(dateCell);
        final fallbackDate = DateGuardrail.scheduledDateFor(
          termStartDate: config.termStartDate,
          weekNumber: w,
          dayOfWeek: AllocationEngine.weekdayNames[dIdx],
        );

        if (dateCell != null &&
            dateCell.text.trim().isNotEmpty &&
            parsedDate == null) {
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetWeekday,
              cellRef: '${colLetter}5',
              row: 5,
              columnLetter: colLetter,
              foundValue: dateCell.text.trim(),
              problem:
                  'Invalid date value "${dateCell.text.trim()}" in Week $w ${AllocationEngine.weekdayNames[dIdx]} header.',
              recommendation:
                  'Format ${colLetter}5 as a valid Excel Date (e.g. ${fallbackDate.toIso8601String().split('T').first}).',
            ),
          );
        }

        colSchedule[colIdx] = (
          week: w,
          dayOfWeek: AllocationEngine.weekdayNames[dIdx],
          date: parsedDate ?? fallbackDate,
        );
      }
    }

    final dayOfficerSeen = <int, Map<String, String>>{};
    final maxDataRow = sheet.maxRow > 24 ? sheet.maxRow : 24;

    for (var row = 6; row <= maxDataRow; row++) {
      final posText = sheet.textAt(0, row);
      final rawCodes = sheet.textAt(1, row);

      final rowEntries = <({int colIdx, String rawText})>[];
      for (var colIdx = 2; colIdx < 2 + activeWeeks * 4; colIdx++) {
        final val = sheet.textAt(colIdx, row);
        if (val.isNotEmpty) {
          rowEntries.add((colIdx: colIdx, rawText: val));
        }
      }

      if (posText.isEmpty && rawCodes.isEmpty && rowEntries.isEmpty) {
        continue;
      }

      if (posText.isEmpty && rowEntries.isNotEmpty) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetWeekday,
            cellRef: 'A$row',
            row: row,
            columnLetter: 'A',
            foundValue: '',
            problem:
                'Missing Assessment Position label on a row with assigned officers.',
            recommendation:
                'Enter the position label in $sheetWeekday!A$row (e.g. CLASSROOM (SEC) or PRIMARY CONT.ROOM).',
          ),
        );
      }

      final posLabel = posText.isNotEmpty ? posText : 'CLASSROOM (SEC)';
      final rowCat = _inferWeekdayCategory(posLabel, rawCodes);
      final rowDuty = _inferDutyMode(posLabel);

      final codes = _parseAndValidateCodesCell(
        sheetName: sheetWeekday,
        cellRef: 'B$row',
        row: row,
        colLetter: 'B',
        rawValue: rawCodes,
        defaultPrefixHint: _prefixHintForPosition(posLabel, rowCat),
        requireNonEmpty: rowEntries.isNotEmpty,
        codeIndex: codeIndex,
        issues: issues,
      );

      final dominantDept = codeIndex.dominantDepartment(
        codes,
        rowCat == AssessmentCategory.secondary
            ? 'SECONDARY SCHOOL'
            : 'PRIMARY SCHOOL',
      );

      for (final entry in rowEntries) {
        final colLetter = OoxmlCoords.indexToCol(entry.colIdx);
        final cellRef = '$colLetter$row';
        final sched = colSchedule[entry.colIdx];
        if (sched == null) continue;

        final resolvedOfficers = _validateOfficerCell(
          sheetName: sheetWeekday,
          cellRef: cellRef,
          row: row,
          colLetter: colLetter,
          rawText: entry.rawText,
          codeColumnHint: 'Column B (ASSIGNED CODES)',
          officerIndex: officerIndex,
          issues: issues,
        );

        final seenToday = dayOfficerSeen.putIfAbsent(entry.colIdx, () => {});
        for (final off in resolvedOfficers) {
          final officerKey = off.id ?? off.name.toUpperCase();
          final prevCell = seenToday[officerKey];
          if (prevCell != null) {
            issues.add(
              AllocationImportIssue(
                severity: AllocationIssueSeverity.error,
                sheetName: sheetWeekday,
                cellRef: cellRef,
                row: row,
                columnLetter: colLetter,
                foundValue: entry.rawText,
                problem:
                    'Double-booking: "${off.name}" is already assigned on Week ${sched.week} ${sched.dayOfWeek} in $sheetWeekday!$prevCell.',
                recommendation:
                    'Reassign either $sheetWeekday!$prevCell or $sheetWeekday!$cellRef to a different available Directorate Officer.',
              ),
            );
          } else {
            seenToday[officerKey] = cellRef;
          }

          parsed.add(
            AllocationSlot(
              id: _uuid.v4(),
              termTitle: config.termTitle,
              weekNumber: sched.week,
              dayOfWeek: sched.dayOfWeek,
              scheduledDate: sched.date,
              category: rowCat,
              positionLabel: posLabel,
              dutyMode: rowDuty,
              officerId: off.id,
              officerName: off.name,
              department: dominantDept,
              staffCodes: List<String>.from(codes),
            ),
          );
        }
      }
    }
  }

  static void _parseSaturdaySheet({
    required OoxmlSheetData sheet,
    required AppraisalConfig config,
    required _StaffCodeIndex codeIndex,
    required _OfficerLookupIndex officerIndex,
    required List<AllocationSlot> parsed,
    required List<AllocationImportIssue> issues,
  }) {
    final a4 = sheet.textOf('A4');
    if (!a4.toUpperCase().contains('CODE')) {
      issues.add(
        AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: sheetSaturday,
          cellRef: 'A4',
          row: 4,
          columnLetter: 'A',
          foundValue: a4,
          problem:
              'Header altered or rows shifted — expected "ASSIGNED CODES" in A4.',
          recommendation:
              'Restore "ASSIGNED CODES" in $sheetSaturday!A4 without shifting rows.',
        ),
      );
    }

    final activeWeeks = config.totalWeeks.clamp(1, AllocationEngine.totalWeeks);
    final weekByCol = <int, int>{};
    for (var w = 1; w <= activeWeeks; w++) {
      final colIdx = w; // B=1 .. L=11
      final colLetter = OoxmlCoords.indexToCol(colIdx);
      final hdr = sheet.textAt(colIdx, 4);
      final wk = _extractWeekNumber(hdr);
      if (wk != w) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetSaturday,
            cellRef: '${colLetter}4',
            row: 4,
            columnLetter: colLetter,
            foundValue: hdr,
            problem: 'Expected Saturday week header "WK $w" in ${colLetter}4.',
            recommendation: 'Restore $sheetSaturday!${colLetter}4 to "WK $w".',
          ),
        );
      }
      weekByCol[colIdx] = wk ?? w;
    }

    final weekOfficerSeen = <int, Map<String, String>>{};

    final maxSatRow = sheet.maxRow > 10 ? sheet.maxRow : 10;
    for (var row = 5; row <= maxSatRow; row++) {
      final rawCodes = sheet.textAt(0, row);
      final upperCodes = rawCodes.toUpperCase();
      if (upperCodes.startsWith('SUPERVISION') ||
          upperCodes.startsWith('P.S')) {
        break;
      }
      final rowEntries = <({int colIdx, String rawText})>[];
      for (var colIdx = 1; colIdx <= activeWeeks; colIdx++) {
        final val = sheet.textAt(colIdx, row);
        if (val.isNotEmpty) {
          rowEntries.add((colIdx: colIdx, rawText: val));
        }
      }
      if (rawCodes.isEmpty && rowEntries.isEmpty) continue;

      final isPri = rawCodes.toUpperCase().startsWith('PRI') ||
          (!rawCodes.toUpperCase().startsWith('SEC') && row >= 9);
      final codes = _parseAndValidateCodesCell(
        sheetName: sheetSaturday,
        cellRef: 'A$row',
        row: row,
        colLetter: 'A',
        rawValue: rawCodes,
        defaultPrefixHint: isPri ? 'SAT-P' : 'SAT-S',
        requireNonEmpty: rowEntries.isNotEmpty,
        codeIndex: codeIndex,
        issues: issues,
      );

      final posLabel = isPri ? 'SATURDAY PRI' : 'SATURDAY SEC';
      final dept = isPri ? 'PRIMARY SCHOOL' : 'SECONDARY SCHOOL';

      for (final entry in rowEntries) {
        final colLetter = OoxmlCoords.indexToCol(entry.colIdx);
        final cellRef = '$colLetter$row';
        final week = weekByCol[entry.colIdx] ?? entry.colIdx;
        if (week < 1 || week > activeWeeks) continue;

        final resolvedOfficers = _validateOfficerCell(
          sheetName: sheetSaturday,
          cellRef: cellRef,
          row: row,
          colLetter: colLetter,
          rawText: entry.rawText,
          codeColumnHint: 'Column A (ASSIGNED CODES)',
          officerIndex: officerIndex,
          allowAllKeyword: true,
          issues: issues,
        );

        final seenThisWeek = weekOfficerSeen.putIfAbsent(week, () => {});
        for (final off in resolvedOfficers) {
          if (off.name == 'ALL') {
            parsed.add(
              AllocationSlot(
                id: _uuid.v4(),
                termTitle: config.termTitle,
                weekNumber: week,
                dayOfWeek: 'Saturday',
                scheduledDate: DateGuardrail.scheduledDateFor(
                  termStartDate: config.termStartDate,
                  weekNumber: week,
                  dayOfWeek: 'Saturday',
                ),
                category: AssessmentCategory.saturdaySchool,
                positionLabel: posLabel,
                dutyMode: DutyMode.classAssessment,
                officerId: null,
                officerName: 'ALL',
                department: dept,
                staffCodes: List<String>.from(codes),
              ),
            );
            continue;
          }

          final officerKey = off.id ?? off.name.toUpperCase();
          final prevCell = seenThisWeek[officerKey];
          if (prevCell != null) {
            issues.add(
              AllocationImportIssue(
                severity: AllocationIssueSeverity.error,
                sheetName: sheetSaturday,
                cellRef: cellRef,
                row: row,
                columnLetter: colLetter,
                foundValue: entry.rawText,
                problem:
                    'Double-booking: "${off.name}" is already assigned on Saturday Week $week in $sheetSaturday!$prevCell.',
                recommendation:
                    'Reassign either $sheetSaturday!$prevCell or $sheetSaturday!$cellRef to another Directorate Officer.',
              ),
            );
          } else {
            seenThisWeek[officerKey] = cellRef;
          }

          parsed.add(
            AllocationSlot(
              id: _uuid.v4(),
              termTitle: config.termTitle,
              weekNumber: week,
              dayOfWeek: 'Saturday',
              scheduledDate: DateGuardrail.scheduledDateFor(
                termStartDate: config.termStartDate,
                weekNumber: week,
                dayOfWeek: 'Saturday',
              ),
              category: AssessmentCategory.saturdaySchool,
              positionLabel: posLabel,
              dutyMode: DutyMode.classAssessment,
              officerId: off.id,
              officerName: off.name,
              department: dept,
              staffCodes: List<String>.from(codes),
            ),
          );
        }
      }
    }
  }

  static void _parseNightSheet({
    required OoxmlSheetData sheet,
    required AppraisalConfig config,
    required _StaffCodeIndex codeIndex,
    required _OfficerLookupIndex officerIndex,
    required Map<String, bool> residentById,
    required bool hasAnyResidentDefined,
    required List<AllocationSlot> parsed,
    required List<AllocationImportIssue> issues,
  }) {
    final a5 = sheet.textOf('A5');
    if (!a5.toUpperCase().contains('POSITION')) {
      issues.add(
        AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: sheetNight,
          cellRef: 'A5',
          row: 5,
          columnLetter: 'A',
          foundValue: a5,
          problem:
              'Header altered or rows shifted — expected "ASSESSMENT POSITION" in A5.',
          recommendation:
              'Restore "ASSESSMENT POSITION" in $sheetNight!A5 without shifting rows.',
        ),
      );
    }
    final b5 = sheet.textOf('B5');
    if (!b5.toUpperCase().contains('CODE')) {
      issues.add(
        AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: sheetNight,
          cellRef: 'B5',
          row: 5,
          columnLetter: 'B',
          foundValue: b5,
          problem:
              'Header altered or columns shifted — expected "ASSIGNED CODES" in B5.',
          recommendation: 'Restore "ASSIGNED CODES" in $sheetNight!B5.',
        ),
      );
    }

    final activeWeeks = config.totalWeeks.clamp(1, AllocationEngine.totalWeeks);
    final colSchedule = <int, ({int week, String token, String calendarDay})>{};
    const expectedTokens = ['MON', 'TUES', 'THURS', 'SAT/SUN'];
    const calendarDays = ['Monday', 'Tuesday', 'Thursday', 'Saturday'];

    for (var w = 1; w <= activeWeeks; w++) {
      final startCol = 2 + (w - 1) * 4;
      final wkColLetter = OoxmlCoords.indexToCol(startCol);
      final wkHeader = sheet.textAt(startCol, 4);
      final wk = _extractWeekNumber(wkHeader);
      if (wk != w) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetNight,
            cellRef: '${wkColLetter}4',
            row: 4,
            columnLetter: wkColLetter,
            foundValue: wkHeader,
            problem:
                'Expected week header "WEEK ${w.toString().padLeft(2, '0')}" in ${wkColLetter}4.',
            recommendation:
                'Restore $sheetNight!${wkColLetter}4 to "WEEK ${w.toString().padLeft(2, '0')}".',
          ),
        );
      }

      for (var dIdx = 0; dIdx < 4; dIdx++) {
        final colIdx = startCol + dIdx;
        final colLetter = OoxmlCoords.indexToCol(colIdx);
        final tok = sheet.textAt(colIdx, 5).toUpperCase();
        final normTok = _normalizeNightDayToken(tok);
        if (normTok == null) {
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetNight,
              cellRef: '${colLetter}5',
              row: 5,
              columnLetter: colLetter,
              foundValue: tok,
              problem:
                  'Invalid night day header "$tok" (expected "${expectedTokens[dIdx]}").',
              recommendation:
                  'Restore $sheetNight!${colLetter}5 to "${expectedTokens[dIdx]}".',
            ),
          );
        }
        colSchedule[colIdx] = (
          week: w,
          token: normTok ?? expectedTokens[dIdx],
          calendarDay: calendarDays[dIdx],
        );
      }
    }

    final colOfficerSeen = <int, Map<String, String>>{};
    final maxRow = sheet.maxRow > 13 ? sheet.maxRow : 13;

    for (var row = 6; row <= maxRow; row++) {
      final posText = sheet.textAt(0, row).trim().toUpperCase();
      if (posText.contains('NO NIGHT ASSESSMENT CODES')) {
        continue;
      }
      final rawCodes = sheet.textAt(1, row);
      final rowEntries = <({int colIdx, String rawText})>[];
      for (var colIdx = 2; colIdx < 2 + activeWeeks * 4; colIdx++) {
        final val = sheet.textAt(colIdx, row);
        if (val.isNotEmpty) {
          rowEntries.add((colIdx: colIdx, rawText: val));
        }
      }
      if (rawCodes.isEmpty && rowEntries.isEmpty) continue;
      if (row > 13 && rowEntries.isEmpty) continue;

      final isCbtRow = posText.contains('C.B.T') || posText.contains('CBT');
      final isFemaleHint = !isCbtRow &&
          (row == 7 || row == 8 || row == 10 || row == 13 || rawCodes.toUpperCase().contains('G'));

      final codes = _parseAndValidateCodesCell(
        sheetName: sheetNight,
        cellRef: 'B$row',
        row: row,
        colLetter: 'B',
        rawValue: rawCodes,
        defaultPrefixHint: isCbtRow ? 'CBT' : (isFemaleHint ? 'NIG-G' : 'NIG-B'),
        requireNonEmpty: rowEntries.isNotEmpty,
        codeIndex: codeIndex,
        issues: issues,
      );

      final isFemale = !isCbtRow &&
          (codes.isNotEmpty
              ? codes.any((c) => c.contains('-G') || RegExp(r'^\d+G$').hasMatch(c))
              : isFemaleHint);
      final dept = isCbtRow
          ? 'CBT SUPERVISION'
          : (isFemale ? 'FEMALE STUDENTS TUTORS' : 'MALE STUDENT TUTOR');

      for (final entry in rowEntries) {
        final colLetter = OoxmlCoords.indexToCol(entry.colIdx);
        final cellRef = '$colLetter$row';
        final sched = colSchedule[entry.colIdx];
        if (sched == null) continue;

        final resolvedOfficers = _validateOfficerCell(
          sheetName: sheetNight,
          cellRef: cellRef,
          row: row,
          colLetter: colLetter,
          rawText: entry.rawText,
          codeColumnHint: 'Column B (ASSIGNED CODES)',
          officerIndex: officerIndex,
          issues: issues,
        );

        final seenTonight = colOfficerSeen.putIfAbsent(entry.colIdx, () => {});
        for (final off in resolvedOfficers) {
          // Strict Non-Resident (Off School) Night Assessment Check!
          if (hasAnyResidentDefined &&
              off.id != null &&
              residentById[off.id] == false) {
            issues.add(
              AllocationImportIssue(
                severity: AllocationIssueSeverity.error,
                sheetName: sheetNight,
                cellRef: cellRef,
                row: row,
                columnLetter: colLetter,
                foundValue: off.name,
                problem:
                    'Residency violation: "${off.name}" is Off School (Non-Resident) and cannot be assigned to Night Assessment.',
                recommendation:
                    'Replace $sheetNight!$cellRef with an On School (Resident) officer or update Residency in Admin → Officers.',
              ),
            );
          }

          final officerKey = off.id ?? off.name.toUpperCase();
          final prevCell = seenTonight[officerKey];
          if (prevCell != null) {
            issues.add(
              AllocationImportIssue(
                severity: AllocationIssueSeverity.error,
                sheetName: sheetNight,
                cellRef: cellRef,
                row: row,
                columnLetter: colLetter,
                foundValue: entry.rawText,
                problem:
                    'Double-booking: "${off.name}" is already assigned on Week ${sched.week} ${sched.token} Night in $sheetNight!$prevCell.',
                recommendation:
                    'Reassign either $sheetNight!$prevCell or $sheetNight!$cellRef to another Directorate Officer.',
              ),
            );
          } else {
            seenTonight[officerKey] = cellRef;
          }

          parsed.add(
            AllocationSlot(
              id: _uuid.v4(),
              termTitle: config.termTitle,
              weekNumber: sched.week,
              dayOfWeek: 'Night',
              scheduledDate: DateGuardrail.scheduledDateFor(
                termStartDate: config.termStartDate,
                weekNumber: sched.week,
                dayOfWeek: sched.calendarDay,
              ),
              category: AssessmentCategory.nightSchool,
              positionLabel: isCbtRow
                  ? 'NIGHT C.B.T (${sched.token})'
                  : 'NIGHT CLASSROOM (${sched.token})',
              dutyMode: DutyMode.classAssessment,
              officerId: off.id,
              officerName: off.name,
              department: dept,
              staffCodes: List<String>.from(codes),
            ),
          );
        }
      }
    }
  }

  // ===========================================================================
  // CELL VALIDATORS (CODES & OFFICERS)
  // ===========================================================================

  static List<String> _parseAndValidateCodesCell({
    required String sheetName,
    required String cellRef,
    required int row,
    required String colLetter,
    required String rawValue,
    required String defaultPrefixHint,
    required bool requireNonEmpty,
    required _StaffCodeIndex codeIndex,
    required List<AllocationImportIssue> issues,
  }) {
    final trimmed = rawValue.trim();

    if (trimmed.isEmpty) {
      if (requireNonEmpty) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetName,
            cellRef: cellRef,
            row: row,
            columnLetter: colLetter,
            foundValue: '',
            problem:
                'Missing Assigned Codes on a row that has Directorate Officers scheduled.',
            recommendation:
                'Enter comma-separated staff codes in $sheetName!$cellRef (e.g. PRI-01, PRI-02) or clear the officers on Row $row.',
          ),
        );
      }
      return const [];
    }

    final upper = trimmed.toUpperCase();
    for (final err in _excelErrorTokens) {
      if (upper.contains(err)) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetName,
            cellRef: cellRef,
            row: row,
            columnLetter: colLetter,
            foundValue: trimmed,
            problem: 'Cell contains Excel formula error "$err".',
            recommendation:
                'Replace $sheetName!$cellRef with plain comma-separated staff codes.',
          ),
        );
        return const [];
      }
    }

    var depth = 0;
    var unbalanced = false;
    for (var i = 0; i < trimmed.length; i++) {
      final ch = trimmed[i];
      if (ch == '(') depth++;
      if (ch == ')') {
        depth--;
        if (depth < 0) {
          unbalanced = true;
          break;
        }
      }
    }
    if (unbalanced || depth != 0) {
      issues.add(
        AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: sheetName,
          cellRef: cellRef,
          row: row,
          columnLetter: colLetter,
          foundValue: trimmed,
          problem: 'Unbalanced parentheses in Assigned Codes.',
          recommendation:
              'Ensure every "(" has a matching ")" in $sheetName!$cellRef — e.g. "SEC (1, 2, 3)" or "SEC-01, SEC-02".',
        ),
      );
      return const [];
    }

    final badSym = RegExp(r'[@$%=?!*#\[\]{}|\\<>]').firstMatch(trimmed);
    if (badSym != null) {
      issues.add(
        AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: sheetName,
          cellRef: cellRef,
          row: row,
          columnLetter: colLetter,
          foundValue: trimmed,
          problem:
              'Unexpected symbol "${badSym.group(0)}" found in Assigned Codes.',
          recommendation:
              'Remove "${badSym.group(0)}" from $sheetName!$cellRef and separate codes with commas only.',
        ),
      );
      return const [];
    }

    final parsedCodes = _expandStaffCodes(
      trimmed,
      defaultPrefixHint: defaultPrefixHint,
      codeIndex: codeIndex,
    );

    if (parsedCodes.isEmpty && requireNonEmpty) {
      issues.add(
        AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: sheetName,
          cellRef: cellRef,
          row: row,
          columnLetter: colLetter,
          foundValue: trimmed,
          problem: 'No valid staff codes could be parsed from "$trimmed".',
          recommendation:
              'Enter valid comma-separated staff codes in $sheetName!$cellRef (e.g. SEC-01, SEC-02, SEC-03).',
        ),
      );
      return const [];
    }

    if (codeIndex.hasRegistry) {
      final unknown = <String>[];
      for (final c in parsedCodes) {
        if (!codeIndex.contains(c)) {
          unknown.add(c);
        }
      }
      if (unknown.isNotEmpty) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.warning,
            sheetName: sheetName,
            cellRef: cellRef,
            row: row,
            columnLetter: colLetter,
            foundValue: unknown.join(', '),
            problem:
                'Unrecognized staff code(s): ${unknown.join(', ')} (not in current Teachers registry).',
            recommendation:
                'Verify code spelling in $sheetName!$cellRef or add the staff member(s) in Admin → Teachers.',
          ),
        );
      }
    }

    return parsedCodes;
  }

  /// Expands canonical lists (`PRI-01, PRI-02`), dropdown selections
  /// (`PRI-01 - ORYA EMMANUEL`), and shorthand groups (`SEC (73) PRI (1,2,3)`).
  static List<String> _expandStaffCodes(
    String raw, {
    required String defaultPrefixHint,
    required _StaffCodeIndex codeIndex,
  }) {
    final result = <String>[];
    final seen = <String>{};

    void addResolved(String token, String? groupPrefix) {
      var t = token.trim().toUpperCase();
      if (t.isEmpty) return;
      // Support dropdown format `"PRI-01 - ORYA EMMANUEL"`
      final dashMatch = RegExp(r'^([A-Z0-9\-]+)\s+-\s+.+$').firstMatch(t);
      if (dashMatch != null) {
        t = dashMatch.group(1)!.trim();
      }
      final stripped = t.replaceAll('.', '');
      if (stripped == 'CBT') {
        if (seen.add('C.B.T')) result.add('C.B.T');
        return;
      }
      if (stripped == 'LAB' || stripped == 'LABS') return;

      final resolved = codeIndex.resolveToken(
        t,
        groupPrefix: groupPrefix,
        defaultPrefixHint: defaultPrefixHint,
      );
      if (resolved.isNotEmpty && seen.add(resolved)) {
        result.add(resolved);
      }
    }

    if (raw.contains('(')) {
      final groupPattern = RegExp(r'([A-Za-z]+)?\s*\(([^()]*)\)');
      final matches = groupPattern.allMatches(raw).toList();
      if (matches.isNotEmpty) {
        for (final m in matches) {
          var prefix = (m.group(1) ?? '').trim().toUpperCase();
          final inside = (m.group(2) ?? '').trim();
          if (inside.isEmpty) continue;
          final parts = inside.split(RegExp(r'[,;/\s]+')).where((e) => e.isNotEmpty);
          for (final p in parts) {
            final embedded = RegExp(r'^([A-Za-z]+)-?(\d+[A-Za-z]?)$').firstMatch(p);
            if (embedded != null && prefix.isEmpty) {
              prefix = embedded.group(1)!.toUpperCase();
              addResolved(p, prefix);
            } else {
              addResolved(p, prefix.isEmpty ? null : prefix);
            }
          }
        }
        return result;
      }
    }

    final parts = raw.split(RegExp(r'[,;/]+')).where((e) => e.trim().isNotEmpty);
    for (final p in parts) {
      final token = p.trim();
      // Handle `CODE - NAME` before checking internal spaces
      if (RegExp(r'^[A-Za-z0-9\-]+\s+-\s+').hasMatch(token)) {
        addResolved(token, null);
      } else if (token.contains(' ') && !token.contains('(')) {
        for (final sub in token.split(RegExp(r'\s+'))) {
          addResolved(sub, null);
        }
      } else {
        addResolved(token, null);
      }
    }
    return result;
  }

  static List<({String? id, String name})> _validateOfficerCell({
    required String sheetName,
    required String cellRef,
    required int row,
    required String colLetter,
    required String rawText,
    required String codeColumnHint,
    required _OfficerLookupIndex officerIndex,
    bool allowAllKeyword = false,
    required List<AllocationImportIssue> issues,
  }) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return const [];

    final upper = trimmed.toUpperCase();
    if (allowAllKeyword && upper == 'ALL') {
      return const [(id: null, name: 'ALL')];
    }
    if (_ignoredOfficerTokens.contains(upper)) {
      return const [];
    }

    for (final err in _excelErrorTokens) {
      if (upper.contains(err)) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetName,
            cellRef: cellRef,
            row: row,
            columnLetter: colLetter,
            foundValue: trimmed,
            problem: 'Officer cell contains Excel error "$err".',
            recommendation:
                'Replace $sheetName!$cellRef with a valid Directorate Officer name.',
          ),
        );
        return const [];
      }
    }

    final looksLikeCodesOrNumbers =
        RegExp(r'^[\d,\s\-./()]+$').hasMatch(trimmed) ||
            RegExp(r'^(NUR|PRI|SEC|NIG|SAT|JCB)[\-\s]?\d+', caseSensitive: false)
                .hasMatch(trimmed);
    if (looksLikeCodesOrNumbers) {
      issues.add(
        AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: sheetName,
          cellRef: cellRef,
          row: row,
          columnLetter: colLetter,
          foundValue: trimmed,
          problem:
              'Found numeric value or staff code "$trimmed" inside a Directorate Officer column.',
          recommendation:
              'Move staff codes to $codeColumnHint and enter a Directorate Officer name in $sheetName!$cellRef.',
        ),
      );
      return const [];
    }

    final parts = trimmed
        .split('/')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final resolved = <({String? id, String name})>[];
    for (final part in parts) {
      final partUpper = part.toUpperCase();
      if (_ignoredOfficerTokens.contains(partUpper)) continue;

      if (!officerIndex.hasProfiles) {
        resolved.add((id: null, name: partUpper));
        continue;
      }

      final match = officerIndex.lookup(part);
      if (match.profile?.isLeadership == true) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetName,
            cellRef: cellRef,
            row: row,
            columnLetter: colLetter,
            foundValue: part,
            problem:
                '"${match.profile!.fullName}" is marked as Directorate Leadership and is excluded from allocations.',
            recommendation:
                'Replace $sheetName!$cellRef with a non-leadership assessing officer, or set Leadership = No in Admin → Config.',
          ),
        );
        continue;
      }
      switch (match.kind) {
        case _OfficerMatchKind.matchedActive:
          resolved.add((id: match.profile!.id, name: match.profile!.fullName));
        case _OfficerMatchKind.matchedSuspended:
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetName,
              cellRef: cellRef,
              row: row,
              columnLetter: colLetter,
              foundValue: part,
              problem:
                  'Officer "${match.profile!.fullName}" is currently Suspended.',
              recommendation:
                  'Replace $sheetName!$cellRef with an active Directorate Officer or reactivate "${match.profile!.fullName}" in Admin → Officers.',
            ),
          );
        case _OfficerMatchKind.matchedAdmin:
          resolved.add((id: match.profile!.id, name: match.profile!.fullName));
        case _OfficerMatchKind.ambiguous:
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetName,
              cellRef: cellRef,
              row: row,
              columnLetter: colLetter,
              foundValue: part,
              problem:
                  'Ambiguous officer name "$part" matches multiple officers: ${match.candidates.join(', ')}.',
              recommendation:
                  'Enter the full officer name in $sheetName!$cellRef so the system assigns the right account.',
            ),
          );
        case _OfficerMatchKind.fuzzySuggestion:
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetName,
              cellRef: cellRef,
              row: row,
              columnLetter: colLetter,
              foundValue: part,
              problem: 'Unrecognized officer name "$part".',
              recommendation:
                  'Did you mean "${match.suggestion!.fullName}"? Fix the spelling in $sheetName!$cellRef.',
            ),
          );
        case _OfficerMatchKind.notFound:
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetName,
              cellRef: cellRef,
              row: row,
              columnLetter: colLetter,
              foundValue: part,
              problem:
                  'Officer "$part" does not exist in the Directorate Officers database.',
              recommendation:
                  'Check the spelling in $sheetName!$cellRef or create this officer account under Admin → Officers first.',
            ),
          );
      }
    }

    return resolved;
  }

  // ===========================================================================
  // STABLE RECONCILIATION & DIFF COMPUTATION (PINS EDITED CELLS)
  // ===========================================================================

  static (List<AllocationSlot>, List<AllocationDiffItem>) _reconcileAndDiff({
    required List<AllocationSlot> parsedSlots,
    required List<AllocationSlot> existingSlots,
  }) {
    final resultSlots = List<AllocationSlot>.from(parsedSlots);
    final claimedExisting = <String>{};
    final matchedParsedIndices = <int>{};
    final diffs = <AllocationDiffItem>[];

    String bucketKey(AllocationSlot s) =>
        '${s.weekNumber}|${s.dayOfWeek.trim().toLowerCase()}|${s.category.name}';

    final existingByBucket = <String, List<AllocationSlot>>{};
    for (final e in existingSlots) {
      existingByBucket.putIfAbsent(bucketKey(e), () => []).add(e);
    }

    // Pass 1: Exact matches (zero diff — keep original pinned flag)
    for (var i = 0; i < resultSlots.length; i++) {
      final p = resultSlots[i];
      final candidates = existingByBucket[bucketKey(p)] ?? const [];
      for (final prev in candidates) {
        if (claimedExisting.contains(prev.id)) continue;
        if (!_slotsDiffer(prev, p)) {
          resultSlots[i] = p.copyWith(
            id: prev.id,
            isManuallyPinned: prev.isManuallyPinned,
          );
          claimedExisting.add(prev.id);
          matchedParsedIndices.add(i);
          break;
        }
      }
    }

    // Pass 2: Same position + same code set (officer changed -> mark pinned!)
    for (var i = 0; i < resultSlots.length; i++) {
      if (matchedParsedIndices.contains(i)) continue;
      final p = resultSlots[i];
      final pPos = _normalizePositionLabel(p.positionLabel);
      final pCodes = _codeSetKey(p.staffCodes);
      final candidates = existingByBucket[bucketKey(p)] ?? const [];
      for (final prev in candidates) {
        if (claimedExisting.contains(prev.id)) continue;
        if (_normalizePositionLabel(prev.positionLabel) == pPos &&
            _codeSetKey(prev.staffCodes) == pCodes) {
          final linked = p.copyWith(id: prev.id, isManuallyPinned: true);
          resultSlots[i] = linked;
          claimedExisting.add(prev.id);
          matchedParsedIndices.add(i);
          diffs.add(
            AllocationDiffItem(
              type: AllocationDiffType.modified,
              slot: linked,
              previousSlot: prev,
            ),
          );
          break;
        }
      }
    }

    // Pass 3: Same position + same officer (codes changed -> mark pinned!)
    for (var i = 0; i < resultSlots.length; i++) {
      if (matchedParsedIndices.contains(i)) continue;
      final p = resultSlots[i];
      final pPos = _normalizePositionLabel(p.positionLabel);
      final pOff = p.officerName.trim().toUpperCase();
      final candidates = existingByBucket[bucketKey(p)] ?? const [];
      for (final prev in candidates) {
        if (claimedExisting.contains(prev.id)) continue;
        if (_normalizePositionLabel(prev.positionLabel) == pPos &&
            prev.officerName.trim().toUpperCase() == pOff) {
          final linked = p.copyWith(id: prev.id, isManuallyPinned: true);
          resultSlots[i] = linked;
          claimedExisting.add(prev.id);
          matchedParsedIndices.add(i);
          diffs.add(
            AllocationDiffItem(
              type: AllocationDiffType.modified,
              slot: linked,
              previousSlot: prev,
            ),
          );
          break;
        }
      }
    }

    // Pass 4: Same position + highest code overlap
    for (var i = 0; i < resultSlots.length; i++) {
      if (matchedParsedIndices.contains(i)) continue;
      final p = resultSlots[i];
      final pPos = _normalizePositionLabel(p.positionLabel);
      final pSet = p.staffCodes.map((c) => c.trim().toUpperCase()).toSet();
      final candidates = existingByBucket[bucketKey(p)] ?? const [];
      AllocationSlot? best;
      var bestOverlap = 0;
      for (final prev in candidates) {
        if (claimedExisting.contains(prev.id)) continue;
        if (_normalizePositionLabel(prev.positionLabel) != pPos) continue;
        final overlap = prev.staffCodes
            .map((c) => c.trim().toUpperCase())
            .where(pSet.contains)
            .length;
        if (overlap > bestOverlap) {
          bestOverlap = overlap;
          best = prev;
        }
      }
      if (best != null) {
        final linked = p.copyWith(id: best.id, isManuallyPinned: true);
        resultSlots[i] = linked;
        claimedExisting.add(best.id);
        matchedParsedIndices.add(i);
        diffs.add(
          AllocationDiffItem(
            type: AllocationDiffType.modified,
            slot: linked,
            previousSlot: best,
          ),
        );
      }
    }

    for (var i = 0; i < resultSlots.length; i++) {
      if (!matchedParsedIndices.contains(i)) {
        final pinnedAdded = resultSlots[i].copyWith(isManuallyPinned: true);
        resultSlots[i] = pinnedAdded;
        diffs.add(
          AllocationDiffItem(
            type: AllocationDiffType.added,
            slot: pinnedAdded,
          ),
        );
      }
    }

    for (final prev in existingSlots) {
      if (!claimedExisting.contains(prev.id)) {
        diffs.add(
          AllocationDiffItem(type: AllocationDiffType.removed, slot: prev),
        );
      }
    }

    return (resultSlots, diffs);
  }

  static bool _slotsDiffer(AllocationSlot a, AllocationSlot b) {
    if (a.weekNumber != b.weekNumber ||
        a.dayOfWeek.trim().toLowerCase() != b.dayOfWeek.trim().toLowerCase() ||
        a.officerName.trim().toUpperCase() !=
            b.officerName.trim().toUpperCase() ||
        a.dutyMode != b.dutyMode ||
        _normalizePositionLabel(a.positionLabel) !=
            _normalizePositionLabel(b.positionLabel)) {
      return true;
    }
    return _codeSetKey(a.staffCodes) != _codeSetKey(b.staffCodes);
  }

  // ===========================================================================
  // HELPERS
  // ===========================================================================

  static String _normalizePositionLabel(String raw) =>
      raw.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');

  static List<String> _cleanCodes(List<String> codes) {
    final out = codes
        .map((c) => c.trim().toUpperCase())
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList()
      ..sort(compareStaffCodesNaturally);
    return out;
  }

  static String _codeSetKey(List<String> codes) => _cleanCodes(codes).join('|');

  static int _weekdayIndex(String dayOfWeek) {
    return switch (dayOfWeek.trim().toLowerCase()) {
      'monday' || 'mon' => 0,
      'tuesday' || 'tue' || 'tues' => 1,
      'wednesday' || 'wed' => 2,
      'thursday' || 'thu' || 'thurs' => 3,
      _ => -1,
    };
  }

  static int _nightDayColumnOffset(AllocationSlot slot) {
    final posU = slot.positionLabel.toUpperCase();
    if (posU.contains('MON')) return 0;
    if (posU.contains('TUE')) return 1;
    if (posU.contains('THU') || posU.contains('WED') || posU.contains('FRI')) {
      return 2;
    }
    if (posU.contains('SAT') || posU.contains('SUN')) return 3;
    return switch (slot.scheduledDate.weekday) {
      DateTime.monday => 0,
      DateTime.tuesday => 1,
      DateTime.thursday => 2,
      _ => 3,
    };
  }

  static int _locationOrderRank(String posLabel) {
    final u = posLabel.toUpperCase();
    if (u.contains('NUR')) return 0;
    if (u.contains('PRIMARY CONT')) return 1;
    if (u.contains('PRI/SEC')) return 2;
    if (u.contains('(PRI)')) return 3;
    if (u.contains('SNR SEC')) return 4;
    if (u.contains('JNR SEC')) return 5;
    return 6;
  }

  static int _matchDynamicWeekdayRowIndex({
    required AllocationSlot slot,
    required List<
            ({
              String posLabel,
              AssessmentCategory cat,
              DutyMode dutyMode,
              List<String> codes,
            })>
        groups,
    required List<List<String>> rowCanonicalCodes,
    required Set<int> usedRowsToday,
  }) {
    final slotLabel = _normalizePositionLabel(slot.positionLabel);
    final slotCodes = _cleanCodes(slot.staffCodes).toSet();

    var bestRow = -1;
    var bestScore = -1;

    for (var i = 0; i < groups.length; i++) {
      final grp = groups[i];
      final posLabel = _normalizePositionLabel(grp.posLabel);
      final rowCodes = rowCanonicalCodes[i];

      var score = 0;
      if (!usedRowsToday.contains(i)) score += 1000;
      if (posLabel == slotLabel) score += 200;
      if (grp.cat == slot.category) score += 40;
      if (grp.dutyMode == slot.dutyMode) score += 20;

      if (rowCodes.isNotEmpty && slotCodes.isNotEmpty) {
        final overlap = rowCodes.where(slotCodes.contains).length;
        score += overlap * 50;
        if (overlap == rowCodes.length && overlap == slotCodes.length) {
          score += 500;
        }
      }

      if (score > bestScore) {
        bestScore = score;
        bestRow = i;
      }
    }
    return bestRow;
  }

  static int? _extractWeekNumber(String header) {
    final m = RegExp(r'(?:WEEK|WK)\s*0*(\d+)', caseSensitive: false)
        .firstMatch(header.trim());
    if (m == null) return null;
    return int.tryParse(m.group(1)!);
  }

  static DateTime? _parseDateCell(OoxmlReadCell? cell) {
    if (cell == null) return null;
    if (cell.numericValue != null) {
      return OoxmlCoords.fromExcelDateSerial(cell.numericValue!);
    }
    final txt = cell.text.trim();
    if (txt.isEmpty) return null;
    final iso = DateTime.tryParse(txt);
    if (iso != null) return DateTime(iso.year, iso.month, iso.day);
    final dmy = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{2,4})$').firstMatch(txt);
    if (dmy != null) {
      final d = int.parse(dmy.group(1)!);
      final mo = int.parse(dmy.group(2)!);
      var y = int.parse(dmy.group(3)!);
      if (y < 100) y += 2000;
      if (mo >= 1 && mo <= 12 && d >= 1 && d <= 31) {
        return DateTime(y, mo, d);
      }
    }
    return null;
  }

  static String? _normalizeNightDayToken(String raw) {
    final u = raw.trim().toUpperCase();
    if (u == 'MON' || u == 'MONDAY') return 'MON';
    if (u == 'TUES' || u == 'TUE' || u == 'TUESDAY') return 'TUES';
    if (u == 'THURS' || u == 'THU' || u == 'THURSDAY') return 'THURS';
    if (u == 'SAT/SUN' || u == 'SAT' || u == 'SUN' || u == 'SATURDAY') {
      return 'SAT/SUN';
    }
    return null;
  }

  static AssessmentCategory _inferWeekdayCategory(
    String positionLabel,
    String rawCodes,
  ) {
    final pU = positionLabel.toUpperCase();
    if (pU.contains('PRI/SEC') || pU.contains('NUR') || pU.contains('PRI')) {
      return AssessmentCategory.nurseryPrimary;
    }
    if (pU.contains('SEC')) return AssessmentCategory.secondary;
    final cU = rawCodes.toUpperCase();
    if (cU.contains('SEC')) return AssessmentCategory.secondary;
    return AssessmentCategory.nurseryPrimary;
  }

  static DutyMode _inferDutyMode(String positionLabel) {
    final pU = positionLabel.toUpperCase();
    if (pU.contains('CONT') || pU.contains('CONTROL')) {
      return DutyMode.controlRoom;
    }
    return DutyMode.classAssessment;
  }

  static String _prefixHintForPosition(
    String positionLabel,
    AssessmentCategory cat,
  ) {
    final pU = positionLabel.toUpperCase();
    if (pU.contains('NUR')) return 'NUR';
    if (cat == AssessmentCategory.secondary) return 'SEC';
    return 'PRI';
  }

  static String? _closestSheetName(String expected, Set<String> present) {
    String? best;
    var bestScore = 0.0;
    for (final name in present) {
      if (expectedSheets.contains(name)) continue;
      final score = TeacherIdentityMatcher.nameSimilarity(expected, name);
      if (score > bestScore) {
        bestScore = score;
        best = name;
      }
    }
    return bestScore >= 0.50 ? best : null;
  }
}

/// Convenience aliases matching the requested exporter/importer names.
typedef AllocationExcelExporter = AllocationExcelService;
typedef AllocationExcelImporter = AllocationExcelService;

class _StaffCodeIndex {
  _StaffCodeIndex._(
    this._byExact,
    this._byCompact,
    this._byNumericWithPrefix,
    this._teacherByCode,
  );

  final Set<String> _byExact;
  final Map<String, String> _byCompact;
  final Map<String, String> _byNumericWithPrefix;
  final Map<String, TeacherProfile> _teacherByCode;

  bool get hasRegistry => _byExact.isNotEmpty;

  factory _StaffCodeIndex.fromTeachers(List<TeacherProfile> teachers) {
    final exact = <String>{};
    final compact = <String, String>{};
    final numPref = <String, String>{};
    final tMap = <String, TeacherProfile>{};

    for (final t in teachers) {
      final code = t.code.trim().toUpperCase();
      if (code.isEmpty) continue;
      exact.add(code);
      tMap[code] = t;

      final noSep = code.replaceAll(RegExp(r'[\-\s]'), '');
      compact.putIfAbsent(noSep, () => code);

      final m = RegExp(r'^([A-Z]+(?:\-[A-Z])?)[\-\s]?0*(\d+[A-Z]?)$')
          .firstMatch(code);
      if (m != null) {
        final pref = m.group(1)!;
        final numPart = m.group(2)!;
        numPref.putIfAbsent('$pref|$numPart', () => code);
        if (pref == 'SAT-P') numPref.putIfAbsent('PRI|$numPart', () => code);
        if (pref == 'SAT-S') numPref.putIfAbsent('SEC|$numPart', () => code);
        if (pref == 'NIG-B') numPref.putIfAbsent('NIG|${numPart}B', () => code);
        if (pref == 'NIG-G') numPref.putIfAbsent('NIG|${numPart}G', () => code);
      }
    }
    return _StaffCodeIndex._(exact, compact, numPref, tMap);
  }

  bool contains(String code) => _byExact.contains(code.trim().toUpperCase());

  String resolveToken(
    String rawToken, {
    String? groupPrefix,
    required String defaultPrefixHint,
  }) {
    final t = rawToken.trim().toUpperCase();
    if (t.isEmpty) return '';
    if (_byExact.contains(t)) return t;

    final noSep = t.replaceAll(RegExp(r'[\-\s]'), '');
    if (_byCompact.containsKey(noSep)) return _byCompact[noSep]!;

    final strippedNum = t.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    if (groupPrefix != null && groupPrefix.isNotEmpty) {
      final key = '$groupPrefix|$strippedNum';
      if (_byNumericWithPrefix.containsKey(key)) {
        return _byNumericWithPrefix[key]!;
      }
    }

    final defaultKey = '$defaultPrefixHint|$strippedNum';
    if (_byNumericWithPrefix.containsKey(defaultKey)) {
      return _byNumericWithPrefix[defaultKey]!;
    }

    final nightMatch = RegExp(r'^0*(\d+)([BG])$').firstMatch(t);
    if (nightMatch != null) {
      final nKey = 'NIG|${nightMatch.group(1)}${nightMatch.group(2)}';
      if (_byNumericWithPrefix.containsKey(nKey)) {
        return _byNumericWithPrefix[nKey]!;
      }
    }

    if (RegExp(r'^\d+[A-Z]?$').hasMatch(t) &&
        groupPrefix != null &&
        groupPrefix.isNotEmpty) {
      return '$groupPrefix-$t';
    }
    return t;
  }

  String dominantDepartment(List<String> codes, String fallback) {
    final counts = <String, int>{};
    for (final c in codes) {
      final d = _teacherByCode[c]?.department.trim() ?? '';
      if (d.isEmpty) continue;
      counts[d] = (counts[d] ?? 0) + 1;
    }
    if (counts.isEmpty) return fallback;
    var best = fallback;
    var bestCount = -1;
    counts.forEach((k, v) {
      if (v > bestCount) {
        best = k;
        bestCount = v;
      }
    });
    return best;
  }
}

enum _OfficerMatchKind {
  matchedActive,
  matchedSuspended,
  matchedAdmin,
  ambiguous,
  fuzzySuggestion,
  notFound,
}

class _OfficerLookupResult {
  const _OfficerLookupResult._(
    this.kind, {
    this.profile,
    this.suggestion,
    this.candidates = const [],
  });

  final _OfficerMatchKind kind;
  final UserProfile? profile;
  final UserProfile? suggestion;
  final List<String> candidates;
}

class _OfficerLookupIndex {
  _OfficerLookupIndex._(this._profiles);

  final List<UserProfile> _profiles;

  bool get hasProfiles => _profiles.isNotEmpty;

  factory _OfficerLookupIndex.fromProfiles(List<UserProfile> profiles) =>
      _OfficerLookupIndex._(profiles);

  static String _norm(String raw) => raw
      .trim()
      .toUpperCase()
      .replaceAll('.', '')
      .replaceAll(RegExp(r'\s+'), ' ');

  _OfficerLookupResult lookup(String rawName) {
    final normQuery = _norm(rawName);
    if (normQuery.isEmpty) {
      return const _OfficerLookupResult._(_OfficerMatchKind.notFound);
    }

    for (final p in _profiles) {
      if (_norm(p.fullName) == normQuery) {
        return _classifyProfile(p);
      }
    }

    final queryTokens = normQuery.split(' ').where((t) => t.isNotEmpty).toList();
    if (queryTokens.length == 1) {
      final q = queryTokens.first;
      final firstTokenMatches = _profiles.where((p) {
        final tokens = _norm(p.fullName).split(' ');
        return tokens.isNotEmpty && tokens.first == q;
      }).toList();
      if (firstTokenMatches.length == 1) {
        return _classifyProfile(firstTokenMatches.first);
      }
      if (firstTokenMatches.length > 1) {
        return _OfficerLookupResult._(
          _OfficerMatchKind.ambiguous,
          candidates: firstTokenMatches.map((p) => p.fullName).toList(),
        );
      }
    }

    final directorateOnly =
        _profiles.where((p) => p.role == UserRole.directorate).toList();
    final pool = directorateOnly.isNotEmpty ? directorateOnly : _profiles;

    UserProfile? best;
    var bestScore = 0.0;
    for (final p in pool) {
      final score = TeacherIdentityMatcher.nameSimilarity(rawName, p.fullName);
      if (score > bestScore) {
        bestScore = score;
        best = p;
      }
    }

    if (best != null && bestScore >= 0.62) {
      return _OfficerLookupResult._(
        _OfficerMatchKind.fuzzySuggestion,
        suggestion: best,
      );
    }

    return const _OfficerLookupResult._(_OfficerMatchKind.notFound);
  }

  _OfficerLookupResult _classifyProfile(UserProfile p) {
    if (p.isSuspended) {
      return _OfficerLookupResult._(
        _OfficerMatchKind.matchedSuspended,
        profile: p,
      );
    }
    if (p.isAdmin) {
      return _OfficerLookupResult._(
        _OfficerMatchKind.matchedAdmin,
        profile: p,
      );
    }
    return _OfficerLookupResult._(
      _OfficerMatchKind.matchedActive,
      profile: p,
    );
  }
}
