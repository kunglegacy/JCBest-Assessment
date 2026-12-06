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
/// - **Export:** Surgically fills ONLY data cells in `WEEKDAY ASSESSMENT`,
///   `SATURDAY ASSESSMENT`, and `NIGHT ASSESSMENT` using
///   [OoxmlTemplateWorkbook], preserving 100% of original template colors,
///   borders, fonts, column widths, row heights, and merged headers.
/// - **Smart Import:** Reads edited workbooks with [OoxmlWorkbookReader] and
///   validates sheet names, structural headers, dates, code syntax, officer
///   identities (with fuzzy "Did you mean?" suggestions), and same-day
///   double-booking — emitting cell-exact [AllocationImportIssue] diagnostics.
class AllocationExcelService {
  const AllocationExcelService._();

  static const String templateAsset =
      'lib/TEMPLATE/JCBest_General_Allocations_Template.xlsx';

  static const String sheetWeekday = 'WEEKDAY ASSESSMENT';
  static const String sheetSaturday = 'SATURDAY ASSESSMENT';
  static const String sheetNight = 'NIGHT ASSESSMENT';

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
  // EXPORT (OFFICIAL TEMPLATE ONLY — ZERO VISUAL TAMPERING)
  // ===========================================================================

  /// Exports live [slots] directly into `JCBest_General_Allocations_Template.xlsx`
  /// across `WEEKDAY ASSESSMENT` (19 positions × Weeks 1–11 Mon–Thu),
  /// `SATURDAY ASSESSMENT` (6 groups × Weeks 1–11), and
  /// `NIGHT ASSESSMENT` (8 rows × Weeks 1–11 Mon/Tue/Thu/Sat-Sun).
  static Future<Uint8List> exportAllocationsWorkbook({
    required List<AllocationSlot> slots,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
    Uint8List? templateBytes,
  }) async {
    final bytes = await _loadTemplate(templateBytes);
    final wb = OoxmlTemplateWorkbook.fromBytes(bytes);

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
    );

    _populateSaturdaySheet(
      wb.sheet(sheetSaturday),
      slots: slots
          .where((s) => s.category == AssessmentCategory.saturdaySchool)
          .toList(),
      config: config,
    );

    _populateNightSheet(
      wb.sheet(sheetNight),
      slots: slots
          .where((s) => s.category == AssessmentCategory.nightSchool)
          .toList(),
      config: config,
    );

    return wb.encode();
  }

  static void _populateWeekdaySheet(
    OoxmlSheetEditor sheet, {
    required List<AllocationSlot> slots,
    required AppraisalConfig config,
  }) {
    if (config.schoolName.trim().isNotEmpty) {
      sheet.setString('A1', '${config.schoolName.trim().toUpperCase()}.');
    }

    // 1. Update Row 5 Excel serial dates for Weeks 1..11 (Mon..Thu => C5..AT5)
    for (var w = 1; w <= AllocationEngine.totalWeeks; w++) {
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

    // 2. Clear previous template officer cells C6:AT24 (keeping styles)
    for (var r = 6; r <= 24; r++) {
      for (var c = 2; c < 2 + AllocationEngine.totalWeeks * 4; c++) {
        sheet.clearCell('${OoxmlCoords.indexToCol(c)}$r');
      }
    }

    if (slots.isEmpty) return;

    // 3. Map distinct (positionLabel, staffCodes) groups onto the exact 19 rows
    final rowCount = AllocationEngine.kOfficialWeekdayPositions.length;
    final rowCanonicalCodes = List<List<String>>.generate(rowCount, (_) => []);

    // Collect distinct code sets per positionLabel, ordered naturally
    final groupsByLabel = <String, List<List<String>>>{};
    final seenKeyByLabel = <String, Set<String>>{};
    for (final s in slots) {
      final label = _normalizePositionLabel(s.positionLabel);
      final cleanCodes = _cleanCodes(s.staffCodes);
      if (cleanCodes.isEmpty) continue;
      final key = cleanCodes.join('|');
      final seen = seenKeyByLabel.putIfAbsent(label, () => <String>{});
      if (seen.add(key)) {
        groupsByLabel.putIfAbsent(label, () => []).add(cleanCodes);
      }
    }
    for (final list in groupsByLabel.values) {
      list.sort((a, b) {
        if (a.isEmpty && b.isEmpty) return 0;
        if (a.isEmpty) return 1;
        if (b.isEmpty) return -1;
        return compareStaffCodesNaturally(a.first, b.first);
      });
    }

    // Assign each official row 0..18 its canonical code group
    final cursorByLabel = <String, int>{};
    for (var i = 0; i < rowCount; i++) {
      final pos = AllocationEngine.kOfficialWeekdayPositions[i];
      final label = _normalizePositionLabel(pos.label);
      final groups = groupsByLabel[label];
      if (groups != null && groups.isNotEmpty) {
        final idx = cursorByLabel[label] ?? 0;
        if (idx < groups.length) {
          rowCanonicalCodes[i] = groups[idx];
          cursorByLabel[label] = idx + 1;
        }
      }
    }

    // Assign any remaining unplaced code groups to empty rows matching category
    for (final entry in groupsByLabel.entries) {
      final startIdx = cursorByLabel[entry.key] ?? 0;
      for (var g = startIdx; g < entry.value.length; g++) {
        final codes = entry.value[g];
        final isSec = codes.any((c) => c.startsWith('SEC'));
        final emptyRow = _findEmptyRow(
          rowCanonicalCodes,
          preferCategory: isSec
              ? AssessmentCategory.secondary
              : AssessmentCategory.nurseryPrimary,
        );
        if (emptyRow != -1) {
          rowCanonicalCodes[emptyRow] = codes;
        }
      }
    }

    // Write B6:B24 with assigned codes (preserving template position labels A6:A24)
    for (var i = 0; i < rowCount; i++) {
      final excelRow = 6 + i;
      if (rowCanonicalCodes[i].isNotEmpty) {
        sheet.setString('B$excelRow', rowCanonicalCodes[i].join(', '));
      } else {
        sheet.clearCell('B$excelRow');
      }
    }

    // 4. Populate officer names in C6:AT24
    final cellOfficers = <String, List<String>>{};
    final occupiedRowForDay = <String, Set<int>>{};

    for (final s in slots) {
      if (s.weekNumber < 1 || s.weekNumber > AllocationEngine.totalWeeks) {
        continue;
      }
      final dayIdx = _weekdayIndex(s.dayOfWeek);
      if (dayIdx == -1) continue;

      final dayKey = '${s.weekNumber}_$dayIdx';
      final usedRows = occupiedRowForDay.putIfAbsent(dayKey, () => <int>{});
      final targetRowIdx = _matchWeekdayRowIndex(
        slot: s,
        rowCanonicalCodes: rowCanonicalCodes,
        usedRowsToday: usedRows,
      );
      if (targetRowIdx == -1) continue;
      usedRows.add(targetRowIdx);

      // If this row didn't have canonical codes yet, seed it now
      if (rowCanonicalCodes[targetRowIdx].isEmpty && s.staffCodes.isNotEmpty) {
        rowCanonicalCodes[targetRowIdx] = _cleanCodes(s.staffCodes);
        sheet.setString(
          'B${6 + targetRowIdx}',
          rowCanonicalCodes[targetRowIdx].join(', '),
        );
      }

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
  }

  static void _populateSaturdaySheet(
    OoxmlSheetEditor sheet, {
    required List<AllocationSlot> slots,
    required AppraisalConfig config,
  }) {
    if (config.schoolName.trim().isNotEmpty) {
      sheet.setString('A1', '${config.schoolName.trim().toUpperCase()}.');
    }

    // Clear B5:L10 and set B11:L11 = ALL (Supervision row)
    for (var w = 1; w <= AllocationEngine.totalWeeks; w++) {
      final col = OoxmlCoords.indexToCol(w); // B=1 .. L=11
      for (var r = 5; r <= 10; r++) {
        sheet.clearCell('$col$r');
      }
      sheet.setString('${col}11', 'ALL');
    }

    if (slots.isEmpty) return;

    // Partition distinct Saturday code groups into 4 SEC rows (5..8) + 2 PRI rows (9..10)
    final secGroups = <List<String>>[];
    final priGroups = <List<String>>[];
    final seenSec = <String>{};
    final seenPri = <String>{};

    for (final s in slots) {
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

    final rowCodes = List<List<String>>.generate(6, (_) => []);
    for (var i = 0; i < 4 && i < secGroups.length; i++) {
      rowCodes[i] = secGroups[i];
    }
    for (var i = 0; i < 2 && i < priGroups.length; i++) {
      rowCodes[4 + i] = priGroups[i];
    }

    for (var i = 0; i < 6; i++) {
      final excelRow = 5 + i;
      final prefix = i < 4 ? 'SEC' : 'PRI';
      if (rowCodes[i].isNotEmpty) {
        sheet.setString('A$excelRow', '$prefix (${rowCodes[i].join(', ')})');
      } else {
        sheet.setString('A$excelRow', '$prefix ()');
      }
    }

    final cellOfficers = <String, List<String>>{};
    final usedRowsByWeek = <int, Set<int>>{};

    for (final s in slots) {
      if (s.weekNumber < 1 || s.weekNumber > AllocationEngine.totalWeeks) {
        continue;
      }
      final isPri = s.department.toUpperCase().contains('PRI') ||
          s.positionLabel.toUpperCase().contains('PRI');
      final rangeStart = isPri ? 4 : 0;
      final rangeEnd = isPri ? 6 : 4;
      final used = usedRowsByWeek.putIfAbsent(s.weekNumber, () => <int>{});
      final clean = _cleanCodes(s.staffCodes).toSet();

      var bestRow = -1;
      var bestScore = -1;
      for (var r = rangeStart; r < rangeEnd; r++) {
        final overlap = rowCodes[r].where(clean.contains).length;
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

  static void _populateNightSheet(
    OoxmlSheetEditor sheet, {
    required List<AllocationSlot> slots,
    required AppraisalConfig config,
  }) {
    if (config.schoolName.trim().isNotEmpty) {
      sheet.setString('A1', '${config.schoolName.trim().toUpperCase()}.');
    }

    // Clear C6:AT13
    for (var r = 6; r <= 13; r++) {
      for (var c = 2; c < 2 + AllocationEngine.totalWeeks * 4; c++) {
        sheet.clearCell('${OoxmlCoords.indexToCol(c)}$r');
      }
    }

    if (slots.isEmpty) return;

    final rowCodes = List<List<String>>.generate(8, (_) => []);
    final cellOfficers = <String, List<String>>{};

    for (final s in slots) {
      if (s.weekNumber < 1 || s.weekNumber > AllocationEngine.totalWeeks) {
        continue;
      }
      final nightSlotIdx = _nightDayColumnOffset(s); // 0=MON, 1=TUES, 2=THURS, 3=SAT/SUN
      final isFemale = s.department.toUpperCase().contains('FEMALE') ||
          s.staffCodes.any(
            (c) =>
                c.toUpperCase().contains('-G') || c.toUpperCase().endsWith('G'),
          );

      // Exact template row mapping (0..7 -> Excel R6..R13):
      // MON: R6 Boys (0), R7 Girls (1)
      // TUES: R8 Girls (2), R9 Boys (3)
      // THURS: R10 Girls (4), R11 Boys (5)
      // SAT/SUN: R12 Boys (6), R13 Girls (7)
      final rowIdx = switch (nightSlotIdx) {
        0 => isFemale ? 1 : 0,
        1 => isFemale ? 2 : 3,
        2 => isFemale ? 4 : 5,
        _ => isFemale ? 7 : 6,
      };

      if (rowCodes[rowIdx].isEmpty && s.staffCodes.isNotEmpty) {
        rowCodes[rowIdx] = _cleanCodes(s.staffCodes);
      }

      final colIdx = 2 + (s.weekNumber - 1) * 4 + nightSlotIdx;
      final cellRef = '${OoxmlCoords.indexToCol(colIdx)}${6 + rowIdx}';
      final name = s.officerName.trim().toUpperCase();
      if (name.isEmpty) continue;
      final list = cellOfficers.putIfAbsent(cellRef, () => <String>[]);
      if (!list.contains(name)) list.add(name);
    }

    for (var i = 0; i < 8; i++) {
      if (rowCodes[i].isNotEmpty) {
        sheet.setString('B${6 + i}', rowCodes[i].join(', '));
      } else {
        sheet.clearCell('B${6 + i}');
      }
    }

    cellOfficers.forEach((cellRef, officers) {
      sheet.setString(cellRef, officers.join('/'));
    });
  }

  // ===========================================================================
  // SMART IMPORT VALIDATOR & DIFF ENGINE
  // ===========================================================================

  /// Parses an Admin-edited `JCBest_General_Allocations_Template.xlsx`, runs
  /// comprehensive cell-level validation across all 3 sheets, and computes
  /// exact diffs against [existingSlots].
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

    // 1. Validate required worksheets exist (detect typos/renames!)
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
                  'Use the official General Allocations template exported from this app (must contain WEEKDAY ASSESSMENT, SATURDAY ASSESSMENT, and NIGHT ASSESSMENT).',
            ),
          );
        }
      }
    }

    // Build lookup indexes for smart code & officer validation
    final codeIndex = _StaffCodeIndex.fromTeachers(teachers);
    final officerIndex = _OfficerLookupIndex.fromProfiles(profiles);

    // 2. Parse & validate WEEKDAY ASSESSMENT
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

    // 3. Parse & validate SATURDAY ASSESSMENT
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

    // 4. Parse & validate NIGHT ASSESSMENT
    final nightSheet = reader.sheets[sheetNight];
    if (nightSheet != null) {
      _parseNightSheet(
        sheet: nightSheet,
        config: config,
        codeIndex: codeIndex,
        officerIndex: officerIndex,
        parsed: parsed,
        issues: issues,
      );
    }

    // 5. Compute exact diffs against existingSlots (matching stably by slot key)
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
    // Structural header checks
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

    // Parse & validate Week headers (R4) and Dates (R5) for Weeks 1..11
    final colSchedule = <int, ({int week, String dayOfWeek, DateTime date})>{};
    for (var w = 1; w <= AllocationEngine.totalWeeks; w++) {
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

        if (dateCell != null && dateCell.text.trim().isNotEmpty && parsedDate == null) {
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

    // Track per-column officer double-booking: colIdx -> {officerKey -> firstCellRef}
    final dayOfficerSeen = <int, Map<String, String>>{};
    final maxDataRow = sheet.maxRow > 24 ? sheet.maxRow : 24;

    for (var row = 6; row <= maxDataRow; row++) {
      final posText = sheet.textAt(0, row);
      final rawCodes = sheet.textAt(1, row);

      // Check whether any officer is entered on this row
      final rowEntries = <({int colIdx, String rawText})>[];
      for (var colIdx = 2; colIdx < 2 + AllocationEngine.totalWeeks * 4; colIdx++) {
        final val = sheet.textAt(colIdx, row);
        if (val.isNotEmpty) {
          rowEntries.add((colIdx: colIdx, rawText: val));
        }
      }

      if (posText.isEmpty && rawCodes.isEmpty && rowEntries.isEmpty) {
        continue;
      }

      // Skip extra trailing note rows beyond row 24 if no officers present
      if (row > 24 && rowEntries.isEmpty) continue;

      if (row > 24 && rowEntries.isNotEmpty) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.warning,
            sheetName: sheetWeekday,
            cellRef: 'A$row',
            row: row,
            columnLetter: 'A',
            foundValue: posText,
            problem:
                'Extra row found below the 19 official positions (Row 24).',
            recommendation:
                'Keep weekday positions within Rows 6–24 so template visuals stay aligned.',
          ),
        );
      }

      final fallbackPos = (row >= 6 && row <= 24)
          ? AllocationEngine.kOfficialWeekdayPositions[row - 6]
          : null;

      if (posText.isEmpty && rowEntries.isNotEmpty) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetWeekday,
            cellRef: 'A$row',
            row: row,
            columnLetter: 'A',
            foundValue: '',
            problem: 'Missing Assessment Position label on a row with assigned officers.',
            recommendation:
                'Enter the position label in $sheetWeekday!A$row${fallbackPos != null ? ' (e.g. "${fallbackPos.label}")' : ''}.',
          ),
        );
      }

      final posLabel =
          posText.isNotEmpty ? posText : (fallbackPos?.label ?? 'CLASSROOM');
      final rowCat = _inferWeekdayCategory(posLabel, rawCodes, fallbackPos);
      final rowDuty = _inferDutyMode(posLabel, fallbackPos);

      // Parse & validate codes in Col B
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
        fallbackPos?.defaultDepartment ??
            (rowCat == AssessmentCategory.secondary
                ? 'SECONDARY SCHOOL'
                : 'PRIMARY SCHOOL'),
      );

      // Parse & validate each officer cell in C..AT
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

    // Validate WK 1..11 headers in B4:L4
    final weekByCol = <int, int>{};
    for (var w = 1; w <= AllocationEngine.totalWeeks; w++) {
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
            recommendation:
                'Restore $sheetSaturday!${colLetter}4 to "WK $w".',
          ),
        );
      }
      weekByCol[colIdx] = wk ?? w;
    }

    final weekOfficerSeen = <int, Map<String, String>>{};

    for (var row = 5; row <= 10; row++) {
      final rawCodes = sheet.textAt(0, row);
      final rowEntries = <({int colIdx, String rawText})>[];
      for (var colIdx = 1; colIdx <= AllocationEngine.totalWeeks; colIdx++) {
        final val = sheet.textAt(colIdx, row);
        if (val.isNotEmpty) {
          rowEntries.add((colIdx: colIdx, rawText: val));
        }
      }
      if (rawCodes.isEmpty && rowEntries.isEmpty) continue;

      final isPri = rawCodes.toUpperCase().startsWith('PRI') || row >= 9;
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
        if (week < 1 || week > AllocationEngine.totalWeeks) continue;

        final resolvedOfficers = _validateOfficerCell(
          sheetName: sheetSaturday,
          cellRef: cellRef,
          row: row,
          colLetter: colLetter,
          rawText: entry.rawText,
          codeColumnHint: 'Column A (ASSIGNED CODES)',
          officerIndex: officerIndex,
          issues: issues,
        );

        final seenThisWeek = weekOfficerSeen.putIfAbsent(week, () => {});
        for (final off in resolvedOfficers) {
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
          recommendation:
              'Restore "ASSIGNED CODES" in $sheetNight!B5.',
        ),
      );
    }

    // Validate Week headers (R4) & MON/TUES/THURS/SAT/SUN headers (R5)
    final colSchedule = <int, ({int week, String token, String calendarDay})>{};
    const expectedTokens = ['MON', 'TUES', 'THURS', 'SAT/SUN'];
    const calendarDays = ['Monday', 'Tuesday', 'Thursday', 'Saturday'];

    for (var w = 1; w <= AllocationEngine.totalWeeks; w++) {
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
      final rawCodes = sheet.textAt(1, row);
      final rowEntries = <({int colIdx, String rawText})>[];
      for (var colIdx = 2; colIdx < 2 + AllocationEngine.totalWeeks * 4; colIdx++) {
        final val = sheet.textAt(colIdx, row);
        if (val.isNotEmpty) {
          rowEntries.add((colIdx: colIdx, rawText: val));
        }
      }
      if (rawCodes.isEmpty && rowEntries.isEmpty) continue;
      if (row > 13 && rowEntries.isEmpty) continue;

      final fallbackNight = (row >= 6 && row <= 13)
          ? AllocationEngine.kOfficialNightRows[row - 6]
          : null;

      final isFemaleHint = fallbackNight != null
          ? !fallbackNight.isMalePool
          : rawCodes.toUpperCase().contains('G');

      final codes = _parseAndValidateCodesCell(
        sheetName: sheetNight,
        cellRef: 'B$row',
        row: row,
        colLetter: 'B',
        rawValue: rawCodes,
        defaultPrefixHint: isFemaleHint ? 'NIG-G' : 'NIG-B',
        requireNonEmpty: rowEntries.isNotEmpty,
        codeIndex: codeIndex,
        issues: issues,
      );

      final isFemale = codes.isNotEmpty
          ? codes.any((c) => c.contains('-G') || c.endsWith('G'))
          : isFemaleHint;
      final dept = isFemale ? 'FEMALE STUDENTS TUTORS' : 'MALE STUDENT TUTOR';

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
              positionLabel: 'NIGHT CLASSROOM (${sched.token})',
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

    // Check Excel error values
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

    // Check unbalanced parentheses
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

    // Check disallowed symbols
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

    // Warn on unrecognized staff codes when teacher registry is populated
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

  /// Expands both canonical DB lists (`PRI-01, PRI-02, PRI-03`) and JC-BEST
  /// shorthand groups (`SEC (73) PRI (1, 2, 3, 4)`, `(NUR36, 37, 38) (PRI19, 20, 21)`,
  /// `19B/20B`, `1B, 7B, C.B.T`).
  static List<String> _expandStaffCodes(
    String raw, {
    required String defaultPrefixHint,
    required _StaffCodeIndex codeIndex,
  }) {
    final result = <String>[];
    final seen = <String>{};

    void addResolved(String token, String? groupPrefix) {
      final t = token.trim().toUpperCase();
      if (t.isEmpty) return;
      // Ignore supervision tags like C.B.T / CBT / LABS
      final stripped = t.replaceAll('.', '');
      if (stripped == 'CBT' || stripped == 'LAB' || stripped == 'LABS') return;

      final resolved = codeIndex.resolveToken(
        t,
        groupPrefix: groupPrefix,
        defaultPrefixHint: defaultPrefixHint,
      );
      if (resolved.isNotEmpty && seen.add(resolved)) {
        result.add(resolved);
      }
    }

    // Case 1: Contains parenthesized groups like `SEC (73) PRI (1,2,3)` or `(NUR36, 37) (PRI19, 20)`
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
            // Detect embedded prefix on first token like `(NUR36, 37, 38)`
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

    // Case 2: Standard comma/semicolon/slash-separated list
    final parts = raw.split(RegExp(r'[,;/]+')).where((e) => e.trim().isNotEmpty);
    for (final p in parts) {
      final token = p.trim();
      // Handle space-separated codes if no commas were used
      if (token.contains(' ') && !token.contains('(')) {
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
    required List<AllocationImportIssue> issues,
  }) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return const [];

    final upper = trimmed.toUpperCase();
    if (_ignoredOfficerTokens.contains(upper)) {
      return const [];
    }

    // 1. Excel error tokens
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

    // 2. Detect numbers or staff codes accidentally pasted into an officer cell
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

    // Support co-assigned officers separated by `/` (e.g. `CORDELIA/EDIDIONG`)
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
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.warning,
              sheetName: sheetName,
              cellRef: cellRef,
              row: row,
              columnLetter: colLetter,
              foundValue: part,
              problem:
                  '"${match.profile!.fullName}" has an Admin role rather than Directorate Officer.',
              recommendation:
                  'Confirm if an Admin should assess here or replace $sheetName!$cellRef with a Directorate Officer.',
            ),
          );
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
  // STABLE RECONCILIATION & DIFF COMPUTATION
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

    // Pass 1: Exact matches (zero diff)
    for (var i = 0; i < resultSlots.length; i++) {
      final p = resultSlots[i];
      final candidates = existingByBucket[bucketKey(p)] ?? const [];
      for (final prev in candidates) {
        if (claimedExisting.contains(prev.id)) continue;
        if (!_slotsDiffer(prev, p)) {
          resultSlots[i] = p.copyWith(id: prev.id);
          claimedExisting.add(prev.id);
          matchedParsedIndices.add(i);
          break;
        }
      }
    }

    // Pass 2: Same position + same code set (officer changed)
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
          final linked = p.copyWith(id: prev.id);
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

    // Pass 3: Same position + same officer (codes changed)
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
          final linked = p.copyWith(id: prev.id);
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

    // Pass 4: Same position + highest code overlap > 0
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
        final linked = p.copyWith(id: best.id);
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

    // Remaining unmatched parsed slots => added
    for (var i = 0; i < resultSlots.length; i++) {
      if (!matchedParsedIndices.contains(i)) {
        diffs.add(
          AllocationDiffItem(
            type: AllocationDiffType.added,
            slot: resultSlots[i],
          ),
        );
      }
    }

    // Remaining unclaimed existing slots => removed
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
    if (posU.contains('THU')) return 2;
    if (posU.contains('SAT') || posU.contains('SUN')) return 3;
    return switch (slot.scheduledDate.weekday) {
      DateTime.monday => 0,
      DateTime.tuesday => 1,
      DateTime.thursday => 2,
      _ => 3,
    };
  }

  static int _findEmptyRow(
    List<List<String>> rowCanonicalCodes, {
    required AssessmentCategory preferCategory,
  }) {
    for (var i = 0; i < rowCanonicalCodes.length; i++) {
      if (rowCanonicalCodes[i].isEmpty &&
          AllocationEngine.kOfficialWeekdayPositions[i].category ==
              preferCategory) {
        return i;
      }
    }
    for (var i = 0; i < rowCanonicalCodes.length; i++) {
      if (rowCanonicalCodes[i].isEmpty) return i;
    }
    return -1;
  }

  static int _matchWeekdayRowIndex({
    required AllocationSlot slot,
    required List<List<String>> rowCanonicalCodes,
    required Set<int> usedRowsToday,
  }) {
    final slotLabel = _normalizePositionLabel(slot.positionLabel);
    final slotCodes = _cleanCodes(slot.staffCodes).toSet();

    var bestRow = -1;
    var bestScore = -1;

    for (var i = 0; i < AllocationEngine.kOfficialWeekdayPositions.length; i++) {
      final pos = AllocationEngine.kOfficialWeekdayPositions[i];
      final posLabel = _normalizePositionLabel(pos.label);
      final rowCodes = rowCanonicalCodes[i];

      var score = 0;
      if (!usedRowsToday.contains(i)) score += 1000;
      if (posLabel == slotLabel) score += 200;
      if (pos.category == slot.category) score += 40;
      if (pos.dutyMode == slot.dutyMode) score += 20;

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
    // Support DD/MM/YYYY or DD-MM-YYYY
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
    OfficialWeekdayPosition? fallbackPos,
  ) {
    final pU = positionLabel.toUpperCase();
    if (pU.contains('PRI/SEC') || pU.contains('NUR') || pU.contains('PRI')) {
      return AssessmentCategory.nurseryPrimary;
    }
    if (pU.contains('SEC')) {
      return AssessmentCategory.secondary;
    }
    if (fallbackPos != null) return fallbackPos.category;
    final cU = rawCodes.toUpperCase();
    if (cU.contains('SEC')) return AssessmentCategory.secondary;
    return AssessmentCategory.nurseryPrimary;
  }

  static DutyMode _inferDutyMode(
    String positionLabel,
    OfficialWeekdayPosition? fallbackPos,
  ) {
    final pU = positionLabel.toUpperCase();
    if (pU.contains('CONT') || pU.contains('CONTROL')) {
      return DutyMode.controlRoom;
    }
    if (pU.contains('CLASS')) {
      return DutyMode.classAssessment;
    }
    return fallbackPos?.dutyMode ?? DutyMode.classAssessment;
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

// =============================================================================
// INTERNAL LOOKUP INDEXES FOR SMART VALIDATION
// =============================================================================

class _StaffCodeIndex {
  _StaffCodeIndex._(this._byExact, this._byCompact, this._byNumericWithPrefix,
      this._teacherByCode);

  final Set<String> _byExact;
  final Map<String, String> _byCompact; // e.g. 'NUR36' -> 'NUR-36'
  final Map<String, String> _byNumericWithPrefix; // e.g. 'PRI|5' -> 'PRI-05'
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

      // Index numeric suffix under prefix (e.g. PRI-05 -> PRI|5, SAT-P05 -> SAT-P|5 & PRI|5)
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

    // Night short form e.g. `1B` -> `NIG-B01`, `1G` -> `NIG-G01`
    final nightMatch = RegExp(r'^0*(\d+)([BG])$').firstMatch(t);
    if (nightMatch != null) {
      final nKey = 'NIG|${nightMatch.group(1)}${nightMatch.group(2)}';
      if (_byNumericWithPrefix.containsKey(nKey)) {
        return _byNumericWithPrefix[nKey]!;
      }
    }

    // Fallback: if purely numeric and groupPrefix supplied, synthesize clean code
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

    // 1. Exact normalized full name match
    for (final p in _profiles) {
      if (_norm(p.fullName) == normQuery) {
        return _classifyProfile(p);
      }
    }

    // 2. Exact first-name or token-prefix match (e.g. "GIFT" -> "GIFT ATADO")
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

    // 3. Fuzzy / phonetic suggestion against Directorate officers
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
