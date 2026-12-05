import 'dart:typed_data';
import 'package:excel/excel.dart';
import 'package:uuid/uuid.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'date_guardrail.dart';

/// Exports and imports 9-week allocation workbooks modeled on
/// `FINAL GENERAL ALLOCATIONS 1ST TERM 2627.xlsx`, supporting Admin manual
/// review/editing in Excel and round-trip auto-sync back into Supabase.
class AllocationExcelService {
  const AllocationExcelService._();

  static const Uuid _uuid = Uuid();

  static final CellStyle _titleStyle = CellStyle(
    bold: true,
    fontSize: 13,
    fontColorHex: ExcelColor.white,
    backgroundColorHex: ExcelColor.fromHexString('#0F172A'),
    horizontalAlign: HorizontalAlign.Center,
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

  static final CellStyle _subHeaderStyle = CellStyle(
    bold: true,
    fontSize: 10,
    fontColorHex: ExcelColor.fromHexString('#0F172A'),
    backgroundColorHex: ExcelColor.fromHexString('#BAE6FD'),
    horizontalAlign: HorizontalAlign.Center,
    verticalAlign: VerticalAlign.Center,
  );

  /// Exports a styled multi-sheet `.xlsx` allocation workbook:
  /// - `WEEKDAY MATRIX`: Visual schedule modeled on `FINAL GENERAL ALLOCATIONS`
  /// - `WEEKDAY SCHEDULE`: Editable round-trip table for Mon-Fri slots
  /// - `SATURDAY ASSESSMENT`: Editable round-trip table for Saturday slots
  /// - `NIGHT ASSESSMENT`: Editable round-trip table for Night School slots
  /// - `STAFF CODE DIRECTORY`: Reference lookup of all teacher codes
  static Uint8List exportAllocationsWorkbook({
    required List<AllocationSlot> slots,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
  }) {
    final excel = Excel.createExcel();

    _buildWeekdayMatrixSheet(excel, slots, config);
    _buildScheduleSheet(
      excel: excel,
      sheetName: 'WEEKDAY SCHEDULE',
      title: '${config.schoolName} — WEEKDAY ALLOCATION SCHEDULE (WEEKS 1–9)',
      slots: slots
          .where(
            (s) =>
                s.category == AssessmentCategory.nurseryPrimary ||
                s.category == AssessmentCategory.secondary,
          )
          .toList(),
    );
    _buildScheduleSheet(
      excel: excel,
      sheetName: 'SATURDAY ASSESSMENT',
      title: '${config.schoolName} — SATURDAY SCHOOL ALLOCATION (WEEKS 1–9)',
      slots: slots
          .where((s) => s.category == AssessmentCategory.saturdaySchool)
          .toList(),
    );
    _buildScheduleSheet(
      excel: excel,
      sheetName: 'NIGHT ASSESSMENT',
      title: '${config.schoolName} — NIGHT SCHOOL ALLOCATION (WEEKS 1–9)',
      slots: slots
          .where((s) => s.category == AssessmentCategory.nightSchool)
          .toList(),
    );
    _buildDirectorySheet(excel, teachers);

    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    final encoded = excel.save();
    return Uint8List.fromList(encoded ?? const []);
  }

  static void _buildWeekdayMatrixSheet(
    Excel excel,
    List<AllocationSlot> slots,
    AppraisalConfig config,
  ) {
    final sheet = excel['WEEKDAY MATRIX'];
    final weekdaySlots = slots
        .where(
          (s) =>
              s.category == AssessmentCategory.nurseryPrimary ||
              s.category == AssessmentCategory.secondary,
        )
        .toList();

    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: 9, rowIndex: 0),
    );
    _setCell(
      sheet,
      0,
      0,
      TextCellValue('${config.schoolName} — ${config.termTitle}'),
      style: _titleStyle,
    );

    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1),
      CellIndex.indexByColumnRow(columnIndex: 9, rowIndex: 1),
    );
    _setCell(
      sheet,
      0,
      1,
      TextCellValue('WEEKDAY ASSESSMENT MATRIX (EDIT DETAIL TABS TO RE-IMPORT)'),
      style: _subHeaderStyle,
    );

    const headers = [
      'WEEK',
      'DAY',
      'DATE',
      'PROGRAM',
      'DUTY MODE',
      'ASSESSMENT POSITION',
      'DEPARTMENT',
      'CODE COUNT',
      'ASSIGNED CODES',
      'DIRECTORATE OFFICER',
    ];
    for (var c = 0; c < headers.length; c++) {
      _setCell(sheet, c, 3, TextCellValue(headers[c]), style: _headerStyle);
    }

    weekdaySlots.sort((a, b) {
      final w = a.weekNumber.compareTo(b.weekNumber);
      if (w != 0) return w;
      final d = a.scheduledDate.compareTo(b.scheduledDate);
      if (d != 0) return d;
      return a.officerName.compareTo(b.officerName);
    });

    for (var i = 0; i < weekdaySlots.length; i++) {
      final s = weekdaySlots[i];
      final r = i + 4;
      _setCell(sheet, 0, r, TextCellValue('WEEK ${s.weekNumber}'));
      _setCell(sheet, 1, r, TextCellValue(s.dayOfWeek.toUpperCase()));
      _setCell(
        sheet,
        2,
        r,
        TextCellValue(s.scheduledDate.toIso8601String().split('T').first),
      );
      _setCell(sheet, 3, r, TextCellValue(_categoryCode(s.category)));
      _setCell(sheet, 4, r, TextCellValue(s.dutyMode.label));
      _setCell(sheet, 5, r, TextCellValue(s.positionLabel));
      _setCell(sheet, 6, r, TextCellValue(s.department));
      _setCell(sheet, 7, r, IntCellValue(s.staffCodes.length));
      _setCell(sheet, 8, r, TextCellValue(s.staffCodes.join(', ')));
      _setCell(sheet, 9, r, TextCellValue(s.officerName));
    }
  }

  static void _buildScheduleSheet({
    required Excel excel,
    required String sheetName,
    required String title,
    required List<AllocationSlot> slots,
  }) {
    final sheet = excel[sheetName];
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: 9, rowIndex: 0),
    );
    _setCell(sheet, 0, 0, TextCellValue(title), style: _titleStyle);

    const headers = [
      'SLOT_ID',
      'WEEK',
      'DAY',
      'DATE',
      'PROGRAM',
      'DUTY_TAG',
      'POSITION',
      'DEPARTMENT',
      'DIRECTORATE_OFFICER',
      'ASSIGNED_CODES',
    ];
    for (var c = 0; c < headers.length; c++) {
      _setCell(sheet, c, 2, TextCellValue(headers[c]), style: _headerStyle);
    }

    final sorted = List<AllocationSlot>.from(slots)
      ..sort((a, b) {
        final w = a.weekNumber.compareTo(b.weekNumber);
        if (w != 0) return w;
        final d = a.scheduledDate.compareTo(b.scheduledDate);
        if (d != 0) return d;
        return a.officerName.compareTo(b.officerName);
      });

    for (var i = 0; i < sorted.length; i++) {
      final s = sorted[i];
      final r = i + 3;
      _setCell(sheet, 0, r, TextCellValue(s.id));
      _setCell(sheet, 1, r, IntCellValue(s.weekNumber));
      _setCell(sheet, 2, r, TextCellValue(s.dayOfWeek));
      _setCell(
        sheet,
        3,
        r,
        TextCellValue(s.scheduledDate.toIso8601String().split('T').first),
      );
      _setCell(sheet, 4, r, TextCellValue(_categoryCode(s.category)));
      _setCell(sheet, 5, r, TextCellValue(s.dutyMode.label));
      _setCell(sheet, 6, r, TextCellValue(s.positionLabel));
      _setCell(sheet, 7, r, TextCellValue(s.department));
      _setCell(sheet, 8, r, TextCellValue(s.officerName));
      _setCell(sheet, 9, r, TextCellValue(s.staffCodes.join(', ')));
    }
  }

  static void _buildDirectorySheet(Excel excel, List<TeacherProfile> teachers) {
    final sheet = excel['STAFF CODE DIRECTORY'];
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 0),
    );
    _setCell(
      sheet,
      0,
      0,
      TextCellValue('TEACHER STAFF CODE REFERENCE DIRECTORY'),
      style: _titleStyle,
    );

    const headers = ['STAFF CODE', 'TEACHER NAME', 'PROGRAM', 'DEPARTMENT'];
    for (var c = 0; c < headers.length; c++) {
      _setCell(sheet, c, 2, TextCellValue(headers[c]), style: _headerStyle);
    }

    final sorted = List<TeacherProfile>.from(teachers)
      ..sort((a, b) => a.code.compareTo(b.code));
    for (var i = 0; i < sorted.length; i++) {
      final t = sorted[i];
      final r = i + 3;
      _setCell(sheet, 0, r, TextCellValue(t.code));
      _setCell(sheet, 1, r, TextCellValue(t.name));
      _setCell(sheet, 2, r, TextCellValue(_categoryCode(t.category)));
      _setCell(sheet, 3, r, TextCellValue(t.department));
    }
  }

  /// Parses an Admin-edited allocation `.xlsx` workbook, validates officer names
  /// and teacher codes, and computes exact diffs against [existingSlots].
  static AllocationDiffResult parseAndDiffAllocationsWorkbook({
    required Uint8List bytes,
    required List<AllocationSlot> existingSlots,
    required List<UserProfile> profiles,
    required List<TeacherProfile> teachers,
    required AppraisalConfig config,
  }) {
    final Excel excel;
    try {
      excel = Excel.decodeBytes(bytes);
    } catch (e) {
      return AllocationDiffResult(
        parsedSlots: const [],
        diffs: const [],
        warnings: const [],
        errors: ['Could not read Excel file: $e'],
      );
    }

    final officerByName = <String, UserProfile>{
      for (final p in profiles) p.fullName.trim().toUpperCase(): p,
    };
    final validCodes = <String>{
      for (final t in teachers)
        if (t.code.trim().isNotEmpty) t.code.trim().toUpperCase(),
    };
    final existingById = <String, AllocationSlot>{
      for (final s in existingSlots) s.id: s,
    };

    const targetSheets = [
      'WEEKDAY SCHEDULE',
      'SATURDAY ASSESSMENT',
      'NIGHT ASSESSMENT',
    ];

    final parsed = <AllocationSlot>[];
    final warnings = <String>[];
    final errors = <String>[];

    var foundAnyScheduleSheet = false;

    for (final sheetName in targetSheets) {
      final sheet = excel.sheets[sheetName];
      if (sheet == null) continue;
      foundAnyScheduleSheet = true;

      for (var r = 3; r < sheet.maxRows; r++) {
        final row = sheet.row(r);
        final rowVals = List<String>.generate(
          10,
          (c) => c < row.length ? _cellAsString(row[c]?.value) : '',
        );
        if (rowVals.every((v) => v.isEmpty)) continue;

        final rawId = rowVals[0];
        final weekStr = rowVals[1];
        final dayStr = rowVals[2];
        final dateStr = rowVals[3];
        final progStr = rowVals[4];
        final dutyStr = rowVals[5];
        final posStr = rowVals[6];
        final deptStr = rowVals[7];
        final officerStr = rowVals[8].trim().toUpperCase();
        final codesRaw = rowVals[9];

        final week = int.tryParse(weekStr.replaceAll(RegExp(r'[^0-9]'), ''));
        if (week == null || week < 1 || week > 9) {
          errors.add('$sheetName row ${r + 1}: Invalid week "$weekStr" (must be 1..9).');
          continue;
        }
        if (officerStr.isEmpty) {
          errors.add('$sheetName row ${r + 1}: Missing Directorate Officer name.');
          continue;
        }

        final category = _parseCategory(progStr, sheetName);
        final dutyMode = DutyModeX.fromDb(dutyStr);
        final dayOfWeek = dayStr.isEmpty
            ? (category == AssessmentCategory.nightSchool
                ? 'Night'
                : category == AssessmentCategory.saturdaySchool
                    ? 'Saturday'
                    : 'Monday')
            : dayStr;

        DateTime? parsedDate = DateTime.tryParse(dateStr);
        parsedDate ??= DateGuardrail.scheduledDateFor(
          termStartDate: config.termStartDate,
          weekNumber: week,
          dayOfWeek: dayOfWeek,
        );

        final codes = codesRaw
            .split(RegExp(r'[,;\s]+'))
            .map((e) => e.trim().toUpperCase())
            .where((e) => e.isNotEmpty)
            .toList();

        for (final code in codes) {
          if (!validCodes.contains(code)) {
            warnings.add(
              '$sheetName row ${r + 1}: Unknown staff code "$code" kept as entered.',
            );
          }
        }

        final matchedProfile = officerByName[officerStr];
        if (matchedProfile == null) {
          warnings.add(
            '$sheetName row ${r + 1}: Officer "$officerStr" has no matching active profile yet.',
          );
        }

        final id = rawId.isNotEmpty ? rawId : _uuid.v4();
        parsed.add(
          AllocationSlot(
            id: id,
            termTitle: config.termTitle,
            weekNumber: week,
            dayOfWeek: dayOfWeek,
            scheduledDate: parsedDate,
            category: category,
            positionLabel: posStr.isEmpty ? 'CLASSROOM' : posStr,
            dutyMode: dutyMode,
            officerId: matchedProfile?.id,
            officerName: matchedProfile?.fullName ?? officerStr,
            department: deptStr,
            staffCodes: codes,
          ),
        );
      }
    }

    if (!foundAnyScheduleSheet) {
      errors.add(
        'Missing schedule sheets (WEEKDAY SCHEDULE, SATURDAY ASSESSMENT, or NIGHT ASSESSMENT). Download the template workbook first.',
      );
    }

    // Compute diffs vs existingSlots
    final diffs = <AllocationDiffItem>[];
    final seenIds = <String>{};

    for (final slot in parsed) {
      seenIds.add(slot.id);
      final prev = existingById[slot.id];
      if (prev == null) {
        diffs.add(
          AllocationDiffItem(type: AllocationDiffType.added, slot: slot),
        );
      } else if (_slotsDiffer(prev, slot)) {
        diffs.add(
          AllocationDiffItem(
            type: AllocationDiffType.modified,
            slot: slot,
            previousSlot: prev,
          ),
        );
      }
    }

    for (final prev in existingSlots) {
      if (!seenIds.contains(prev.id)) {
        diffs.add(
          AllocationDiffItem(type: AllocationDiffType.removed, slot: prev),
        );
      }
    }

    return AllocationDiffResult(
      parsedSlots: parsed,
      diffs: diffs,
      warnings: warnings,
      errors: errors,
    );
  }

  static bool _slotsDiffer(AllocationSlot a, AllocationSlot b) {
    if (a.weekNumber != b.weekNumber ||
        a.dayOfWeek != b.dayOfWeek ||
        a.officerName != b.officerName ||
        a.officerId != b.officerId ||
        a.department != b.department ||
        a.dutyMode != b.dutyMode ||
        a.positionLabel != b.positionLabel) {
      return true;
    }
    if (a.staffCodes.length != b.staffCodes.length) return true;
    for (var i = 0; i < a.staffCodes.length; i++) {
      if (a.staffCodes[i] != b.staffCodes[i]) return true;
    }
    return false;
  }

  static String _categoryCode(AssessmentCategory c) {
    switch (c) {
      case AssessmentCategory.nurseryPrimary:
        return 'NUR-PRI';
      case AssessmentCategory.secondary:
        return 'SEC';
      case AssessmentCategory.nightSchool:
        return 'NIGHT';
      case AssessmentCategory.saturdaySchool:
        return 'SATURDAY';
    }
  }

  static AssessmentCategory _parseCategory(String raw, String sheetName) {
    final norm = raw.trim().toUpperCase();
    if (norm.contains('SEC')) return AssessmentCategory.secondary;
    if (norm.contains('NIGHT')) return AssessmentCategory.nightSchool;
    if (norm.contains('SAT')) return AssessmentCategory.saturdaySchool;
    if (norm.contains('NUR') || norm.contains('PRI')) {
      return AssessmentCategory.nurseryPrimary;
    }
    if (sheetName.contains('SATURDAY')) return AssessmentCategory.saturdaySchool;
    if (sheetName.contains('NIGHT')) return AssessmentCategory.nightSchool;
    return AssessmentCategory.nurseryPrimary;
  }

  static String _cellAsString(CellValue? value) {
    if (value == null) return '';
    return switch (value) {
      TextCellValue(:final value) => value.text ?? '',
      IntCellValue(:final value) => value.toString(),
      DoubleCellValue(:final value) =>
        value == value.roundToDouble() ? value.toInt().toString() : value.toString(),
      BoolCellValue(:final value) => value.toString(),
      DateCellValue(:final year, :final month, :final day) =>
        '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}',
      DateTimeCellValue(:final year, :final month, :final day) =>
        '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}',
      _ => value.toString(),
    }.trim();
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
