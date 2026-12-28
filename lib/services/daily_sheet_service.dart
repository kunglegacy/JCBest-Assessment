import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:uuid/uuid.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'appraisal_excel_service.dart';
import 'date_guardrail.dart';
import 'ooxml_template_engine.dart';
import 'teacher_identity_matcher.dart';

/// Unassessed teacher on a past day cleanly logged as Missed (never an error).
class DailySheetMissedEntry {
  const DailySheetMissedEntry({
    required this.dayOfWeek,
    required this.date,
    required this.teacherName,
    required this.teacherCode,
  });

  final String dayOfWeek;
  final DateTime date;
  final String teacherName;
  final String teacherCode;
}

class DailySheetAlreadyRecordedEntry {
  const DailySheetAlreadyRecordedEntry({
    required this.dayOfWeek,
    required this.teacherName,
    required this.teacherCode,
  });

  final String dayOfWeek;
  final String teacherName;
  final String teacherCode;
}

/// One plain-English error card grouped strictly per `(Day, Teacher)` or future Day.
/// Never contains Excel cell coordinates (`MONDAY!I52`, `Row 52`, `Col I`).
class DailySheetGroupedError {
  const DailySheetGroupedError({
    required this.dayOfWeek,
    required this.headerTitle,
    required this.reasons,
    required this.fixes,
    this.teacherName = '',
    this.teacherCode = '',
    this.isFutureDayError = false,
  });

  final String dayOfWeek;
  final String headerTitle;
  final List<String> reasons;
  final List<String> fixes;
  final String teacherName;
  final String teacherCode;
  final bool isFutureDayError;
}

/// Result of parsing and validating an Officer-uploaded Daily Assessment `.xlsx`.
class DailySheetImportResult {
  const DailySheetImportResult({
    required this.submissions,
    required this.issues,
    required this.detectedWeek,
    required this.detectedOfficerName,
    required this.skippedBlankColumns,
    required this.duplicateCount,
    this.manualReviewSubmissions = const [],
    this.missedEntries = const [],
    this.alreadyRecordedEntries = const [],
    this.groupedErrors = const [],
  });

  final List<AssessmentSubmission> submissions;
  final List<AssessmentSubmission> manualReviewSubmissions;
  final List<AllocationImportIssue> issues;
  final int? detectedWeek;
  final String detectedOfficerName;
  final int skippedBlankColumns;
  final int duplicateCount;
  final List<DailySheetMissedEntry> missedEntries;
  final List<DailySheetAlreadyRecordedEntry> alreadyRecordedEntries;
  final List<DailySheetGroupedError> groupedErrors;

  List<AllocationImportIssue> get errorIssues => issues
      .where((i) => i.severity == AllocationIssueSeverity.error)
      .toList();

  List<AllocationImportIssue> get warningIssues => issues
      .where((i) => i.severity == AllocationIssueSeverity.warning)
      .toList();

  List<DailySheetGroupedError> get groupedErrorCards => groupedErrors;

  bool get hasErrors => errorIssues.isNotEmpty || groupedErrors.isNotEmpty;
}

/// Generates personalized, password-protected (`12345678`) Officer Weekly Daily
/// Assessment Excel workbooks with dynamic per-teacher Class & Subject dropdown
/// lists, and parses uploaded filled sheets purely by **content** (ignoring
/// filename).
class DailySheetService {
  const DailySheetService._();

  static const String sheetProtectionPassword = '12345678';

  /// Generates the clean officer-specific filename requested:
  /// e.g. `"IFEANYI OKEKE WEEK 1.xlsx"`.
  static String downloadFilename({
    required String officerName,
    required int weekNumber,
  }) {
    final cleanName = officerName
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .toUpperCase();
    final safeName = cleanName.isEmpty ? 'OFFICER' : cleanName;
    return '$safeName WEEK $weekNumber.xlsx';
  }

  /// Chronological class comparator from Nursery/KG -> Junior/Senior Primary ->
  /// Junior Secondary -> Senior Secondary.
  static int compareClassesChronologically(SchoolClass a, SchoolClass b) {
    final keyA = _classSortTuple(a);
    final keyB = _classSortTuple(b);
    final tierCmp = keyA.tier.compareTo(keyB.tier);
    if (tierCmp != 0) return tierCmp;
    final gradeCmp = keyA.grade.compareTo(keyB.grade);
    if (gradeCmp != 0) return gradeCmp;
    final armCmp = compareStaffCodesNaturally(a.name, b.name);
    if (armCmp != 0) return armCmp;
    return a.orderIndex.compareTo(b.orderIndex);
  }

  static ({int tier, int grade}) _classSortTuple(SchoolClass c) {
    final n = c.name.trim().toUpperCase();
    final s = c.section.trim().toUpperCase();
    final lvl = c.level.trim().toUpperCase();
    final numMatch = RegExp(r'(\d+)').firstMatch('$n $lvl');
    final numVal = numMatch != null ? (int.tryParse(numMatch.group(1)!) ?? 0) : 0;

    if (n.contains('CRECHE') || n.contains('PLAY') || lvl.contains('CRECHE')) {
      return (tier: 0, grade: 0);
    }
    if (n.contains('KG') ||
        n.contains('PRE') ||
        n.contains('NUR') ||
        s.contains('NUR')) {
      final isKg = n.contains('KG');
      return (tier: isKg ? 1 : 2, grade: numVal);
    }
    if (n.contains('JSS') ||
        n.contains('JS ') ||
        RegExp(r'\bJS\d').hasMatch(n) ||
        s.contains('JUNIOR_SEC') ||
        s.contains('JNR_SEC')) {
      return (tier: 4, grade: numVal);
    }
    if (n.contains('SSS') ||
        n.contains('SS ') ||
        RegExp(r'\bSS\d').hasMatch(n) ||
        s.contains('SENIOR_SEC') ||
        s.contains('SNR_SEC')) {
      return (tier: 5, grade: numVal);
    }
    if (n.contains('BASIC') ||
        n.contains('PRY') ||
        n.contains('PRI') ||
        s.contains('PRI')) {
      if (numVal >= 7 && numVal <= 9) {
        return (tier: 4, grade: numVal - 6);
      }
      if (numVal >= 10) {
        return (tier: 5, grade: numVal - 9);
      }
      return (tier: 3, grade: numVal);
    }
    if (s.contains('SEC')) {
      return (tier: 5, grade: numVal);
    }
    if (c.orderIndex > 0) {
      return (tier: 3, grade: c.orderIndex);
    }
    return (tier: 6, grade: numVal);
  }

  static const Map<String, ({String dayOfWeek, String collationSheet})>
      dailySheetMap = {
    'MONDAY': (dayOfWeek: 'Monday', collationSheet: 'M. COLLATION'),
    'TUESDAY': (dayOfWeek: 'Tuesday', collationSheet: 'T. COLLATION'),
    'WEDNESDAY': (dayOfWeek: 'Wednesday', collationSheet: 'W. COLLATION'),
    'THURSDAY': (dayOfWeek: 'Thursday', collationSheet: 'TH. COLLATION'),
    'SATURDAY': (dayOfWeek: 'Saturday', collationSheet: 'S. COLLATION'),
    'NIGHT': (dayOfWeek: 'Night', collationSheet: 'N.COLLATION'),
  };

  /// Exact 49 sub-parameter row numbers in the upgraded
  /// `JCBest_Daily_Assessment_Template.xlsx` (Row 7 = Teacher Name,
  /// Row 8 = Class, Row 9 = Subject; total rows 15,21,27,33,39,45,51,56,62,68).
  static const List<List<int>> subParamRows = [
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

  static const Set<String> _excelErrors = {
    '#REF!',
    '#NAME?',
    '#VALUE!',
    '#N/A',
    '#DIV/0!',
    '#NUM!',
    '#NULL!',
  };

  static const Uuid _uuid = Uuid();

  static Future<Uint8List> _loadTemplate(Uint8List? overrideBytes) async {
    if (overrideBytes != null) return overrideBytes;
    final data = await rootBundle.load(AppraisalExcelService.dailyTemplateAsset);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  // ===========================================================================
  // 1. OFFICER PERSONALIZED WEEKLY SHEET EXPORT
  //    - Populates Officer Name (M4), Week (H4), Date (E4), and Teacher Names (R7)
  //    - Dynamically builds per-teacher Class (R8) & Department Subject (R9)
  //      Excel Data Validation Dropdown Lists backed by veryHidden `_LISTS`
  //    - Locks all formulas, headers, week, officer, and teacher names with
  //      sheet protection password `12345678`
  // ===========================================================================
  @Deprecated(
    'Use BackendExcelService.exportAssessmentSheet via AppraisalStore.downloadMyWeeklyDailySheet instead.',
  )
  static Future<Uint8List> generateOfficerWeeklyWorkbook({
    required UserProfile officer,
    required int weekNumber,
    required List<AllocationSlot> allocations,
    required List<TeacherProfile> teachers,
    required List<StaffMember> staffRegistry,
    required List<SchoolClass> classes,
    required List<SchoolSubject> subjects,
    required AppraisalConfig config,
    List<AssessmentSubmission> existingSubmissions = const [],
    List<AssessmentMercyUnlock> mercyUnlocks = const [],
    DateTime? now,
    Uint8List? templateBytes,
  }) async {
    final bytes = await _loadTemplate(templateBytes);
    final wb = OoxmlTemplateWorkbook.fromBytes(bytes);

    // Hidden dropdown-backing sheet (protected with password 12345678)
    final listsSheet = wb.addHiddenSheet(
      name: '_LISTS',
      state: 'veryHidden',
      protectionPassword: sheetProtectionPassword,
    );
    final downloadedAtUtc = (now ?? DateTime.now()).toUtc();
    listsSheet.setString('ZZ1', '__DOWNLOADED_AT_UTC__');
    listsSheet.setString('ZZ2', downloadedAtUtc.toIso8601String());
    final listRangeCache = <String, String>{};
    var nextListColIdx = 0;

    String registerListRange(String headerLabel, List<String> items) {
      final cleaned = items
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
      if (cleaned.isEmpty) return '';
      final key = cleaned.join('\u0001');
      final existing = listRangeCache[key];
      if (existing != null) return existing;

      final col = OoxmlCoords.indexToCol(nextListColIdx++);
      listsSheet.setString('${col}1', headerLabel);
      for (var i = 0; i < cleaned.length; i++) {
        listsSheet.setString('$col${i + 2}', cleaned[i]);
      }
      final range = "'_LISTS'!\$${col}\$2:\$${col}\$${cleaned.length + 1}";
      listRangeCache[key] = range;
      return range;
    }

    // Build lookup maps for resolving codes -> TeacherProfile & StaffMember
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
        if (s.nightCode.trim().isNotEmpty && teacherByCode.containsKey(s.staffCode.trim().toUpperCase()))
          s.nightCode.trim().toUpperCase(): teacherByCode[s.staffCode.trim().toUpperCase()]!,
    };
    final staffByNightCode = <String, StaffMember>{
      for (final s in staffRegistry)
        if (s.nightCode.trim().isNotEmpty) s.nightCode.trim().toUpperCase(): s,
    };

    final officerUpper = officer.fullName.trim().toUpperCase();
    final myWeekSlots = allocations.where((slot) {
      if (slot.weekNumber != weekNumber) return false;
      return slot.officerId == officer.id ||
          slot.officerName.trim().toUpperCase() == officerUpper;
    }).toList();

    final sortedAllClasses = List<SchoolClass>.from(classes)
      ..sort(compareClassesChronologically);
    final manualAllClasses = <String>[
      'NIL',
      ...sortedAllClasses
          .map((c) => c.name.trim())
          .where((n) => n.isNotEmpty && n.toUpperCase() != 'NIL'),
    ];
    final sortedAllSubjects = List<SchoolSubject>.from(subjects)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final manualAllSubjects = <String>[
      'NIL',
      ...sortedAllSubjects
          .map((s) => s.name.trim())
          .where((n) => n.isNotEmpty && n.toUpperCase() != 'NIL'),
    ];
    final manualClassRange =
        registerListRange('CLS_MANUAL_ALL', manualAllClasses);
    final manualSubjectRange =
        registerListRange('SUB_MANUAL_ALL', manualAllSubjects);
    var sheetMetaIdx = 0;

    for (final entry in dailySheetMap.entries) {
      final sheetName = entry.key;
      final dayName = entry.value.dayOfWeek;
      final colSheetName = entry.value.collationSheet;
      final sheet = wb.sheet(sheetName);
      final colSheet = wb.sheet(colSheetName);

      // Find officer's slots for this specific day
      final daySlots = myWeekSlots.where((s) {
        if (sheetName == 'NIGHT') {
          return s.category == AssessmentCategory.nightSchool ||
              s.dayOfWeek.trim().toLowerCase() == 'night';
        }
        if (sheetName == 'SATURDAY') {
          return s.category == AssessmentCategory.saturdaySchool ||
              s.dayOfWeek.trim().toLowerCase() == 'saturday';
        }
        return s.dayOfWeek.trim().toLowerCase() == dayName.toLowerCase() &&
            s.category != AssessmentCategory.nightSchool &&
            s.category != AssessmentCategory.saturdaySchool;
      }).toList();

      final scheduledDate = daySlots.isNotEmpty
          ? daySlots.first.scheduledDate
          : DateGuardrail.scheduledDateFor(
              termStartDate: config.termStartDate,
              weekNumber: weekNumber,
              dayOfWeek: dayName,
            );

      // Lock metadata headers
      sheet.setExcelDate('E4', scheduledDate);
      sheet.setString('H4', 'WEEK: $weekNumber');
      sheet.setString('M4', officerUpper);

      // Clear previous data in D..R (Rows 7, 8, 9, and all 49 score rows)
      for (var slotIdx = 0; slotIdx < 15; slotIdx++) {
        final col = OoxmlCoords.indexToCol(3 + slotIdx);
        sheet.clearCell('${col}7');
        sheet.clearCell('${col}8');
        sheet.clearCell('${col}9');
        for (final rowGroup in subParamRows) {
          for (final r in rowGroup) {
            sheet.clearCell('$col$r');
          }
        }
      }

      // Collect unique allocated teacher entries for this day (preserving slot context)
      final assignedEntries = <({
        String code,
        TeacherProfile? teacher,
        StaffMember? staff,
        AllocationSlot slot,
      })>[];
      final seenCodes = <String>{};
      for (final slot in daySlots) {
        final ordered = List<String>.from(slot.staffCodes)
          ..sort(compareStaffCodesNaturally);
        for (final rawCode in ordered) {
          final code = rawCode.trim().toUpperCase();
          if (code.isEmpty || !seenCodes.add(code)) continue;
          final resolvedTeacher = teacherByCode[code] ?? teacherByNightCode[code];
          final resolvedStaff = staffByCode[code] ?? staffByNightCode[code];
          assignedEntries.add((
            code: code,
            teacher: resolvedTeacher,
            staff: resolvedStaff,
            slot: slot,
          ));
        }
      }

      // Match existing online/queued submissions by this officer for this week & day
      final daySubmissions = existingSubmissions.where((sub) {
        if (sub.weekNumber != weekNumber) return false;
        final matchesOfficer = (officer.id.isNotEmpty && sub.officerId == officer.id) ||
            sub.officerName.trim().toUpperCase() == officerUpper;
        if (!matchesOfficer) return false;
        if (sheetName == 'NIGHT') {
          return sub.category == AssessmentCategory.nightSchool ||
              sub.dayOfWeek.trim().toLowerCase() == 'night';
        }
        if (sheetName == 'SATURDAY') {
          return sub.category == AssessmentCategory.saturdaySchool ||
              sub.dayOfWeek.trim().toLowerCase() == 'saturday';
        }
        return sub.dayOfWeek.trim().toLowerCase() == dayName.toLowerCase() &&
            sub.category != AssessmentCategory.nightSchool &&
            sub.category != AssessmentCategory.saturdaySchool;
      }).toList();

      // Include any past submitted teachers for this day even if their slot changed
      for (final sub in daySubmissions) {
        final code = sub.teacherCode.trim().toUpperCase();
        if (code.isNotEmpty && !seenCodes.add(code)) continue;
        if (code.isEmpty && seenCodes.contains(sub.teacherId.toUpperCase())) {
          continue;
        }
        final resolvedTeacher = teacherByCode[code] ??
            teacherByNightCode[code] ??
            teachers.cast<TeacherProfile?>().firstWhere(
                  (t) => t!.id == sub.teacherId,
                  orElse: () => null,
                );
        final resolvedStaff = staffByCode[code] ?? staffByNightCode[code];
        assignedEntries.add((
          code: code.isNotEmpty ? code : sub.teacherId.toUpperCase(),
          teacher: resolvedTeacher,
          staff: resolvedStaff,
          slot: AllocationSlot(
            id: 'submitted-${sub.id}',
            termTitle: config.termTitle,
            weekNumber: weekNumber,
            dayOfWeek: dayName,
            scheduledDate: scheduledDate,
            category: sub.category,
            positionLabel: sub.category.label,
            dutyMode: officer.dutyMode,
            officerId: officer.id,
            officerName: officerUpper,
            department: sub.department,
            staffCodes: [if (code.isNotEmpty) code],
          ),
        ));
      }

      AssessmentSubmission? findSubmissionFor(
        String code,
        TeacherProfile? teacher,
      ) {
        final cUpper = code.trim().toUpperCase();
        for (final sub in daySubmissions) {
          if (cUpper.isNotEmpty &&
              sub.teacherCode.trim().toUpperCase() == cUpper) {
            return sub;
          }
          if (teacher != null &&
              teacher.id.isNotEmpty &&
              sub.teacherId == teacher.id) {
            return sub;
          }
        }
        return null;
      }

      // 1. Keep auto-filled allocated teacher names (Row 7) strictly LOCKED,
      //    while opening unallocated "Other Teacher" columns (Rows 7, 8, 9 & scores)
      //    for manual teacher input on active/upcoming days. Formulas stay LOCKED.
      final activeColCount =
          assignedEntries.length > 15 ? 15 : assignedEntries.length;
      final openCols = <String>[];
      final allocatedColLetters = <String>[];
      final dayScheduleType = sheetName == 'NIGHT'
          ? 'night'
          : (sheetName == 'SATURDAY' ? 'saturday' : 'weekday');
      final dayDateOnly = DateGuardrail.dateOnly(scheduledDate);
      final dayIsPast = DateGuardrail.isPastDate(dayDateOnly, now: now);
      final dayHasMercy = dayIsPast &&
          dayScheduleType == 'weekday' &&
          mercyUnlocks.any(
            (u) =>
                u.isActive(now: now) &&
                u.officerId == officer.id &&
                u.scheduleType == dayScheduleType &&
                DateGuardrail.dateOnly(u.assessmentDate) == dayDateOnly,
          );
      final dayPastLocked = dayIsPast && !dayHasMercy;

      for (var colOffset = 0; colOffset < 15; colOffset++) {
        final col = OoxmlCoords.indexToCol(3 + colOffset);
        final isAllocatedCol = colOffset < activeColCount;
        final entryItem = isAllocatedCol ? assignedEntries[colOffset] : null;
        if (isAllocatedCol) {
          allocatedColLetters.add(col);
        }
        final existingSub = entryItem != null
            ? findSubmissionFor(entryItem.code, entryItem.teacher)
            : null;
        var lockedPastWithoutMercy = false;
        if (entryItem != null && existingSub == null) {
          final entryDate = DateGuardrail.dateOnly(entryItem.slot.scheduledDate);
          if (DateGuardrail.isPastDate(entryDate, now: now)) {
            final scheduleType =
                AssessmentMercyUnlock.scheduleTypeForSlot(entryItem.slot);
            final allowMercy =
                entryItem.slot.category != AssessmentCategory.saturdaySchool &&
                    entryItem.slot.category != AssessmentCategory.nightSchool;
            final hasMercy = allowMercy &&
                mercyUnlocks.any(
              (u) =>
                  u.isActive(now: now) &&
                  u.matchesTarget(
                    officerId: officer.id,
                    teacherCode: entryItem.code,
                    assessmentDate: entryDate,
                    scheduleType: scheduleType,
                  ),
            );
            if (!hasMercy) {
              lockedPastWithoutMercy = true;
            }
          }
        }
        final shouldLockEntry = isAllocatedCol
            ? (existingSub != null || lockedPastWithoutMercy)
            : dayPastLocked;
        if (!shouldLockEntry) {
          openCols.add(col);
        }
        // Auto-filled allocated teacher names (Row 7) stay strictly locked;
        // unallocated manual "Other Teacher" columns unlock Row 7 for typing.
        sheet.setCellLocked('${col}7', locked: isAllocatedCol ? true : dayPastLocked);
        sheet.setCellLocked('${col}8', locked: shouldLockEntry);
        sheet.setCellLocked('${col}9', locked: shouldLockEntry);
        for (final rowGroup in subParamRows) {
          for (final r in rowGroup) {
            sheet.setCellLocked('$col$r', locked: shouldLockEntry);
          }
        }
        if (!isAllocatedCol && !shouldLockEntry) {
          if (manualClassRange.isNotEmpty) {
            sheet.addListDataValidation(
              sqref: '${col}8',
              formulaRange: manualClassRange,
              promptTitle: 'Other Teacher Class',
              prompt: 'Type teacher name above, then choose Class (or NIL).',
              errorTitle: 'Invalid Class',
              error: 'Please select a valid class from the dropdown list.',
            );
          }
          if (manualSubjectRange.isNotEmpty) {
            sheet.addListDataValidation(
              sqref: '${col}9',
              formulaRange: manualSubjectRange,
              promptTitle: 'Other Teacher Subject',
              prompt: 'Choose Subject (or NIL) for manual teacher.',
              errorTitle: 'Invalid Subject',
              error: 'Please select a valid subject from the dropdown list.',
            );
          }
        }
      }
      listsSheet.setString(
        'ZX${++sheetMetaIdx}',
        '$sheetName|${allocatedColLetters.join(",")}',
      );

      // Restrict decimal score 0..4 validation strictly to open (unsubmitted) teacher columns
      if (openCols.isEmpty) {
        sheet.setDecimalValidationSqref('');
      } else {
        final sqrefs = <String>[];
        for (final openCol in openCols) {
          sqrefs.addAll([
            '${openCol}10:${openCol}14',
            '${openCol}16:${openCol}20',
            '${openCol}22:${openCol}26',
            '${openCol}28:${openCol}32',
            '${openCol}34:${openCol}38',
            '${openCol}40:${openCol}44',
            '${openCol}46:${openCol}50',
            '${openCol}52:${openCol}55',
            '${openCol}57:${openCol}61',
            '${openCol}63:${openCol}67',
          ]);
        }
        sheet.setDecimalValidationSqref(sqrefs.join(' '));
      }

      // Populate up to 15 teacher columns (D..R)
      for (var i = 0; i < activeColCount; i++) {
        final item = assignedEntries[i];
        final col = OoxmlCoords.indexToCol(3 + i);
        final isCbtEntry = item.code.toUpperCase() == 'CBT' ||
            item.slot.positionLabel.toUpperCase().contains('CBT') ||
            item.slot.department.toUpperCase().contains('CBT') ||
            (item.staff?.department.toUpperCase().contains('CBT') ?? false);
        if (isCbtEntry) {
          // CBT is view-only (not assessable): auto-fill as NIL and keep locked
          sheet.setString('${col}7', 'CBT');
          sheet.setString('${col}8', 'NIL');
          sheet.setString('${col}9', 'NIL');
          sheet.setCellLocked('${col}7', locked: true);
          sheet.setCellLocked('${col}8', locked: true);
          sheet.setCellLocked('${col}9', locked: true);
          continue;
        }
        final displayName = item.teacher?.name.trim().isNotEmpty == true
            ? '${item.teacher!.name.trim()} (${item.code})'
            : (item.staff?.name.trim().isNotEmpty == true
                ? '${item.staff!.name.trim()} (${item.code})'
                : item.code);

        // Row 7 (LOCKED): Teacher Name + Code
        sheet.setString('${col}7', displayName);

        final existingSub = findSubmissionFor(item.code, item.teacher);
        if (existingSub != null) {
          // Pre-fill submitted assessment (view-only & locked!)
          final clsLabel = existingSub.isAbsent
              ? (existingSub.classRoom.trim().isNotEmpty
                  ? existingSub.classRoom.trim()
                  : 'ABSENT')
              : existingSub.classRoom.trim();
          final subjLabel = existingSub.isAbsent
              ? (existingSub.notes.trim().isNotEmpty
                  ? existingSub.notes.trim()
                  : 'ABSENT')
              : existingSub.subject.trim();
          if (clsLabel.isNotEmpty) {
            sheet.setString('${col}8', clsLabel);
          }
          if (subjLabel.isNotEmpty) {
            sheet.setString('${col}9', subjLabel);
          }
          for (var pIdx = 0; pIdx < subParamRows.length; pIdx++) {
            final rows = subParamRows[pIdx];
            final scores = existingSub.subScores[pIdx] ?? const <double>[];
            for (var spIdx = 0; spIdx < rows.length; spIdx++) {
              final val = spIdx < scores.length ? scores[spIdx] : 0.0;
              sheet.setNumber('$col${rows[spIdx]}', val);
            }
          }
          continue;
        }

        // Row 8 (UNLOCKED): Dynamic Class dropdown filtered to THIS teacher's section
        // (automatically adapts if Admin moved a code or split another officer's slot!)
        final filteredClasses = <String>[
          'NIL',
          ..._classesForTeacher(
            code: item.code,
            teacher: item.teacher,
            staff: item.staff,
            slot: item.slot,
            allClasses: classes,
          ).where((c) => c.trim().toUpperCase() != 'NIL'),
        ];
        final classRange = registerListRange(
          'CLS_${item.code}',
          filteredClasses,
        );
        if (classRange.isNotEmpty) {
          sheet.addListDataValidation(
            sqref: '${col}8',
            formulaRange: classRange,
            promptTitle: 'Select Class',
            prompt: 'Choose the class for $displayName',
            errorTitle: 'Invalid Class',
            error: 'Please select a valid class from the dropdown list.',
          );
        }

        // Row 9 (UNLOCKED): Dynamic Subject dropdown filtered to THIS teacher's department
        final filteredSubjects = <String>[
          'NIL',
          ..._subjectsForTeacher(
            teacher: item.teacher,
            staff: item.staff,
            slot: item.slot,
            allSubjects: subjects,
          ).where((s) => s.trim().toUpperCase() != 'NIL'),
        ];
        final subjectRange = registerListRange(
          'SUB_${item.code}',
          filteredSubjects,
        );
        if (subjectRange.isNotEmpty) {
          sheet.addListDataValidation(
            sqref: '${col}9',
            formulaRange: subjectRange,
            promptTitle: 'Select Subject',
            prompt: 'Choose a subject for $displayName',
            errorTitle: 'Invalid Subject',
            error: 'Please select a valid subject from the dropdown list.',
          );
        }
      }

      final dayBounds = sheet.detectContentBounds();
      final lastDayRow = dayBounds.maxRowIdx > 68 ? dayBounds.maxRowIdx : 68;
      final lastDayCol = dayBounds.maxColIdx > 17 ? dayBounds.maxColIdx : 17;
      sheet.clearFormulaCachedValues();
      sheet.trimSheetToBounds(maxColIdx: lastDayCol, maxRowIdx: lastDayRow);
      sheet.lockFormulaCells();
      sheet.setSheetProtectionPassword(sheetProtectionPassword);

      final colBounds = colSheet.detectContentBounds();
      final lastColRow = colBounds.maxRowIdx > 13 ? colBounds.maxRowIdx : 13;
      final lastColIdx = colBounds.maxColIdx > 15 ? colBounds.maxColIdx : 15;
      colSheet.clearFormulaCachedValues();
      colSheet.trimSheetToBounds(maxColIdx: lastColIdx, maxRowIdx: lastColRow);
      colSheet.lockFormulaCells();
      colSheet.setSheetProtectionPassword(sheetProtectionPassword);
    }

    return wb.encode();
  }

  /// Filters official classes to ONLY the section matching THIS teacher
  /// (Nursery vs Primary vs Secondary), dynamically adjusting even when Admin
  /// moves a code from another section into this officer's slot.
  static List<String> _classesForTeacher({
    required String code,
    required TeacherProfile? teacher,
    required StaffMember? staff,
    required AllocationSlot slot,
    required List<SchoolClass> allClasses,
  }) {
    final sectionKind = _inferSectionKind(
      code: code,
      teacher: teacher,
      staff: staff,
      slot: slot,
    );

    if (allClasses.isEmpty) {
      return switch (sectionKind) {
        'NURSERY' => const ['Creche', 'Nursery 1', 'Nursery 2', 'Nursery 3'],
        'PRIMARY' => const [
            'Basic 1A',
            'Basic 2A',
            'Basic 3A',
            'Basic 4A',
            'Basic 5A',
            'Basic 6A',
          ],
        _ => const ['JSS 1A', 'JSS 2A', 'JSS 3A', 'SSS 1A', 'SSS 2A', 'SSS 3A'],
      };
    }

    final sorted = List<SchoolClass>.from(allClasses)
      ..sort(compareClassesChronologically);

    final matched = sorted.where((c) {
      final sec = c.section.toUpperCase();
      final nameU = c.name.toUpperCase();
      if (sectionKind == 'NURSERY') {
        return sec.contains('NUR') ||
            nameU.contains('NUR') ||
            nameU.contains('CRECHE') ||
            nameU.contains('KG') ||
            nameU.contains('PRE');
      }
      if (sectionKind == 'PRIMARY') {
        return (sec.contains('PRI') && !sec.contains('SEC')) ||
            RegExp(r'^(BASIC\s*[1-6]|PRY|PRIMARY|YEAR\s*[1-6])\b')
                .hasMatch(nameU);
      }
      // SECONDARY
      return sec.contains('SEC') ||
          RegExp(r'^(JSS|SSS|JS\s*\d|SS\s*\d|BASIC\s*[7-9]|YEAR\s*(7|8|9|10|11|12))\b')
              .hasMatch(nameU);
    }).map((c) => c.name.trim()).where((n) => n.isNotEmpty).toList();

    if (matched.isNotEmpty) return matched;
    // Fallback to all classes so dropdown is never empty
    return sorted
        .map((c) => c.name.trim())
        .where((n) => n.isNotEmpty)
        .toList();
  }

  static String _inferSectionKind({
    required String code,
    required TeacherProfile? teacher,
    required StaffMember? staff,
    required AllocationSlot slot,
  }) {
    final cU = code.toUpperCase();
    final secU = (staff?.schoolSection ?? '').toUpperCase();
    final deptU = (teacher?.department ?? staff?.effectiveDepartment() ?? '')
        .toUpperCase();

    // 1. Explicit teacher code / staff section takes highest priority (handles moved/split codes!)
    if (cU.startsWith('NUR') || secU.contains('NUR') || deptU.contains('NURSERY')) {
      return 'NURSERY';
    }
    if (cU.startsWith('PRI') ||
        cU.startsWith('SAT-P') ||
        secU.contains('PRI')) {
      return 'PRIMARY';
    }
    if (cU.startsWith('SEC') ||
        cU.startsWith('SAT-S') ||
        secU.contains('SEC')) {
      return 'SECONDARY';
    }
    if (teacher != null) {
      if (teacher.category == AssessmentCategory.nurseryPrimary) {
        return deptU.contains('NURSERY') ? 'NURSERY' : 'PRIMARY';
      }
      if (teacher.category == AssessmentCategory.secondary) {
        return 'SECONDARY';
      }
    }

    // 2. Fallback to slot position label
    final posU = slot.positionLabel.toUpperCase();
    if (posU.contains('NUR')) return 'NURSERY';
    if (posU.contains('PRI') && !posU.contains('SEC')) return 'PRIMARY';
    return 'SECONDARY';
  }

  /// Filters official subjects to ONLY the subjects matching THIS teacher's
  /// department / discipline group (plus any explicit subjects assigned to the
  /// staff member).
  static List<String> _subjectsForTeacher({
    required TeacherProfile? teacher,
    required StaffMember? staff,
    required AllocationSlot slot,
    required List<SchoolSubject> allSubjects,
  }) {
    final deptRaw = _normalizeDeptKey(
      teacher?.department.trim().isNotEmpty == true
          ? teacher!.department
          : (staff?.effectiveDepartment() ?? slot.department),
    );

    // Explicit subjects assigned directly on the staff record (comma/semicolon-separated)
    final explicitStaffSubjects = (staff?.subjects ?? '')
        .split(RegExp(r'[,;/]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    if (allSubjects.isEmpty) {
      return explicitStaffSubjects.isNotEmpty
          ? explicitStaffSubjects
          : const [
              'Mathematics',
              'English Language',
              'Basic Science',
              'Social Studies',
            ];
    }

    final sorted = List<SchoolSubject>.from(allSubjects)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    final matched = <String>[];
    final seenUpper = <String>{};

    // Prioritize teacher's own subjects if they match official subjects
    final sortedExplicit = List<String>.from(explicitStaffSubjects)
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    for (final raw in sortedExplicit) {
      final official = sorted.cast<SchoolSubject?>().firstWhere(
            (s) => s!.name.trim().toUpperCase() == raw.toUpperCase(),
            orElse: () => null,
          );
      final name = official?.name.trim() ?? raw;
      if (seenUpper.add(name.toUpperCase())) matched.add(name);
    }

    // Match strictly against exact database `department` / `discipline_group` values
    if (deptRaw.isNotEmpty) {
      for (final s in sorted) {
        final sDept = _normalizeDeptKey(s.department);
        final sDisc = _normalizeDeptKey(s.disciplineGroup);
        final directMatch = (sDept.isNotEmpty && sDept == deptRaw) ||
            (sDisc.isNotEmpty && sDisc == deptRaw);
        if (directMatch && seenUpper.add(s.name.trim().toUpperCase())) {
          matched.add(s.name.trim());
        }
      }
    }

    if (matched.isNotEmpty) {
      matched.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return matched;
    }
    // Fallback: return all official subjects so dropdown is never blank
    return sorted
        .map((s) => s.name.trim())
        .where((n) => n.isNotEmpty)
        .toList();
  }

  static String _normalizeDeptKey(String raw) {
    return raw.trim().replaceAll(RegExp(r'\s+'), ' ').toUpperCase();
  }

  // ===========================================================================
  // 2. CONTENT-BASED SMART DAILY ASSESSMENT UPLOADER
  //    - Completely ignores the file name
  //    - Validates locked Week (H4), Officer (M4), Date (E4), Parameter Rows,
  //      Teacher Name (R7), Class (R8), Subject (R9), and all 49 scores (0..4)
  //    - Tags every parsed record with `submissionMethod: 'excel_upload'`
  // ===========================================================================
  @Deprecated(
    'Use BackendExcelService.importAssessmentSheet via AppraisalStore.uploadOfficerDailySheetViaBackend instead.',
  )
  static DailySheetImportResult parseDailyAssessmentWorkbook({
    required Uint8List bytes,
    required UserProfile currentUser,
    required List<TeacherProfile> teachers,
    required List<StaffMember> staffRegistry,
    required List<SchoolClass> classes,
    required List<SchoolSubject> subjects,
    required List<AssessmentSubmission> existingSubmissions,
    required AppraisalConfig config,
    List<AllocationSlot> allocations = const [],
    List<AssessmentMercyUnlock> mercyUnlocks = const [],
    DateTime? now,
  }) {
    final OoxmlWorkbookReader reader;
    try {
      reader = OoxmlWorkbookReader.fromBytes(bytes);
    } catch (_) {
      const msg =
          'Could not read this file. Please choose the Excel assessment sheet you downloaded from the Sheets page.';
      const fix =
          'Download a fresh assessment sheet from the Sheets page, enter scores in Excel, save it, and try again.';
      return const DailySheetImportResult(
        submissions: [],
        issues: [
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: 'Workbook',
            cellRef: '',
            row: 0,
            columnLetter: '',
            foundValue: '',
            problem: msg,
            recommendation: fix,
          ),
        ],
        groupedErrors: [
          DailySheetGroupedError(
            dayOfWeek: 'File',
            headerTitle: 'Unable to Open Assessment File',
            reasons: [msg],
            fixes: [fix],
          ),
        ],
        detectedWeek: null,
        detectedOfficerName: '',
        skippedBlankColumns: 0,
        duplicateCount: 0,
      );
    }

    final issues = <AllocationImportIssue>[];
    final submissions = <AssessmentSubmission>[];
    final manualReviewSubmissions = <AssessmentSubmission>[];
    final missedEntries = <DailySheetMissedEntry>[];
    final alreadyRecordedEntries = <DailySheetAlreadyRecordedEntry>[];
    final groupedMap = <String, ({
      String dayOfWeek,
      String headerTitle,
      String teacherName,
      String teacherCode,
      bool isFutureDayError,
      List<String> reasons,
      List<String> fixes,
    })>{};

    void recordGroupedError({
      required String groupKey,
      required String dayOfWeek,
      required String headerTitle,
      required String reason,
      required String fix,
      String teacherName = '',
      String teacherCode = '',
      bool isFutureDayError = false,
      String sheetName = 'Workbook',
      String cellRef = '',
      int row = 0,
      String colLetter = '',
      String foundValue = '',
      bool emitIssue = true,
    }) {
      final g = groupedMap.putIfAbsent(
        groupKey,
        () => (
          dayOfWeek: dayOfWeek,
          headerTitle: headerTitle,
          teacherName: teacherName,
          teacherCode: teacherCode,
          isFutureDayError: isFutureDayError,
          reasons: <String>[],
          fixes: <String>[],
        ),
      );
      if (reason.trim().isNotEmpty && !g.reasons.contains(reason.trim())) {
        g.reasons.add(reason.trim());
      }
      if (fix.trim().isNotEmpty && !g.fixes.contains(fix.trim())) {
        g.fixes.add(fix.trim());
      }
      if (emitIssue) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetName,
            cellRef: cellRef,
            row: row,
            columnLetter: colLetter,
            foundValue: foundValue,
            problem: reason,
            recommendation: fix,
          ),
        );
      }
    }

    var skippedBlankColumns = 0;
    var duplicateCount = 0;
    int? detectedWeek;
    var detectedOfficer = '';
    final today = DateGuardrail.todayLagos(now: now);

    // Build day tabs list (Daily Monday..Thursday, optional Friday, Saturday, Night)
    final tabEntries = <MapEntry<String, ({String dayOfWeek, String collationSheet})>>[
      ...dailySheetMap.entries,
      if (reader.sheets.containsKey('FRIDAY') &&
          !dailySheetMap.containsKey('FRIDAY'))
        const MapEntry(
          'FRIDAY',
          (dayOfWeek: 'Friday', collationSheet: 'F. COLLATION'),
        ),
    ];

    // Verify at least one official daily sheet exists
    final foundDailySheets = tabEntries
        .where((e) => reader.sheets.containsKey(e.key))
        .toList();
    if (foundDailySheets.isEmpty) {
      const msg =
          'This file does not look like an Officer Assessment Sheet (Monday–Thursday, Saturday, or Night tabs are missing).';
      const fix =
          'Upload the personalized assessment sheet downloaded from your Sheets page.';
      recordGroupedError(
        groupKey: 'workbook|missing_tabs',
        dayOfWeek: 'File',
        headerTitle: 'Wrong File Uploaded',
        reason: msg,
        fix: fix,
        foundValue: reader.sheetOrder.join(', '),
      );
      return DailySheetImportResult(
        submissions: const [],
        issues: issues,
        groupedErrors: [
          for (final g in groupedMap.values)
            DailySheetGroupedError(
              dayOfWeek: g.dayOfWeek,
              headerTitle: g.headerTitle,
              reasons: g.reasons,
              fixes: g.fixes,
              teacherName: g.teacherName,
              teacherCode: g.teacherCode,
              isFutureDayError: g.isFutureDayError,
            ),
        ],
        detectedWeek: null,
        detectedOfficerName: '',
        skippedBlankColumns: 0,
        duplicateCount: 0,
      );
    }

    // Indexes for teacher/class/subject resolution (supports both Day & Night codes!)
    final teacherByCode = <String, TeacherProfile>{
      for (final t in teachers)
        if (t.code.trim().isNotEmpty) t.code.trim().toUpperCase(): t,
    };
    for (final s in staffRegistry) {
      final nCode = s.nightCode.trim().toUpperCase();
      final dCode = s.staffCode.trim().toUpperCase();
      if (nCode.isNotEmpty && teacherByCode.containsKey(dCode)) {
        teacherByCode.putIfAbsent(nCode, () => teacherByCode[dCode]!);
      }
    }
    final teacherByName = <String, TeacherProfile>{
      for (final t in teachers) t.name.trim().toUpperCase(): t,
    };
    final classIdByName = <String, String>{
      for (final c in classes) c.name.trim().toUpperCase(): c.id,
    };
    final subjectIdByName = <String, String>{
      for (final s in subjects) s.name.trim().toUpperCase(): s.id,
    };

    String normSubDay(AssessmentSubmission e) {
      if (e.category == AssessmentCategory.nightSchool) return 'night';
      if (e.category == AssessmentCategory.saturdaySchool) return 'saturday';
      return e.dayOfWeek.trim().toLowerCase();
    }

    // Existing submission dedup keys: week|day|teacherId|officerUpper & week|day|teacherCode|officerUpper
    final existingKeys = <String>{
      for (final e in existingSubmissions) ...[
        '${e.weekNumber}|${normSubDay(e)}|${e.teacherId}|${e.officerName.trim().toUpperCase()}',
        '${e.weekNumber}|${e.dayOfWeek.trim().toLowerCase()}|${e.teacherId}|${e.officerName.trim().toUpperCase()}',
        if (e.teacherCode.trim().isNotEmpty) ...[
          '${e.weekNumber}|${normSubDay(e)}|${e.teacherCode.trim().toUpperCase()}|${e.officerName.trim().toUpperCase()}',
          '${e.weekNumber}|${e.dayOfWeek.trim().toLowerCase()}|${e.teacherCode.trim().toUpperCase()}|${e.officerName.trim().toUpperCase()}',
        ],
      ],
    };

    // Read hidden `downloaded_at` UTC timestamp & allocated column layout
    DateTime? downloadedAtLagosDate;
    final allocatedColsBySheet = <String, Set<String>>{};
    for (final metaName in const ['_LISTS', '_METADATA_LISTS']) {
      final metaSheet = reader.sheets[metaName];
      if (metaSheet == null) continue;
      final rawTs = metaSheet.textOf('ZZ2').trim();
      final parsedTs = rawTs.isNotEmpty ? DateTime.tryParse(rawTs) : null;
      if (parsedTs != null) {
        downloadedAtLagosDate ??= DateGuardrail.todayLagos(now: parsedTs);
      }
      for (var r = 1; r <= 20; r++) {
        final rawAlloc = metaSheet.textOf('ZX$r').trim();
        if (!rawAlloc.contains('|')) continue;
        final pipeIdx = rawAlloc.indexOf('|');
        final sName = rawAlloc.substring(0, pipeIdx).trim().toUpperCase();
        final colsCsv = rawAlloc.substring(pipeIdx + 1).trim();
        if (sName.isNotEmpty) {
          allocatedColsBySheet[sName] = colsCsv
              .split(',')
              .map((c) => c.trim().toUpperCase())
              .where((c) => c.isNotEmpty)
              .toSet();
        }
      }
    }

    for (final entry in tabEntries) {
      final sheetName = entry.key;
      final dayName = entry.value.dayOfWeek;
      final sheet = reader.sheets[sheetName];
      if (sheet == null) continue;

      // 1. Validate parameter header structure (Teacher Name, Class, Subject)
      final c7 = sheet.textOf('C7').toUpperCase();
      final c8 = sheet.textOf('C8').toUpperCase();
      final c9 = sheet.textOf('C9').toUpperCase();
      if (!c7.contains('TEACHER') ||
          !c8.contains('CLASS') ||
          !c9.contains('SUBJECT')) {
        recordGroupedError(
          groupKey: '$dayName|structure_header',
          dayOfWeek: dayName,
          headerTitle: '$dayName — Modified Sheet Layout',
          reason:
              'The Teacher, Class, and Subject rows on $dayName were moved or deleted.',
          fix:
              'Download a fresh assessment sheet from the Sheets page and do not insert or delete rows.',
          sheetName: sheetName,
          cellRef: 'C7',
          row: 7,
          colLetter: 'C',
          foundValue: '$c7 / $c8 / $c9',
        );
        continue;
      }

      // Check parameter row anchors
      final r10Label = sheet.textOf('C10');
      final r67Label = sheet.textOf('C67');
      if (r10Label.isEmpty || r67Label.isEmpty) {
        recordGroupedError(
          groupKey: '$dayName|structure_params',
          dayOfWeek: dayName,
          headerTitle: '$dayName — Modified Sheet Layout',
          reason: 'Some assessment rubric rows on $dayName are missing or shifted.',
          fix:
              'Download a fresh assessment sheet from the Sheets page and enter scores without deleting rows.',
          sheetName: sheetName,
          cellRef: r10Label.isEmpty ? 'C10' : 'C67',
          row: r10Label.isEmpty ? 10 : 67,
          colLetter: 'C',
        );
        continue;
      }

      // 2. Read & validate locked WEEK
      final weekRaw = sheet.textOf('H4');
      final weekMatch = RegExp(r'(\d+)').firstMatch(weekRaw);
      final sheetWeek =
          weekMatch != null ? int.tryParse(weekMatch.group(1)!) : null;
      if (sheetWeek == null || sheetWeek < 1 || sheetWeek > 11) {
        recordGroupedError(
          groupKey: '$dayName|week_header',
          dayOfWeek: dayName,
          headerTitle: '$dayName — Missing Week Number',
          reason: 'The week number on $dayName is missing or not valid.',
          fix:
              'Re-download your assessment sheet from the Sheets page so the Week number is filled in automatically.',
          sheetName: sheetName,
          cellRef: 'H4',
          row: 4,
          colLetter: 'H',
          foundValue: weekRaw,
        );
        continue;
      }
      detectedWeek ??= sheetWeek;

      // 3. Read & validate locked OFFICER
      final officerRaw = sheet.textOf('M4').trim();
      if (officerRaw.isEmpty || officerRaw.toUpperCase() == 'NAME') {
        recordGroupedError(
          groupKey: '$dayName|officer_missing',
          dayOfWeek: dayName,
          headerTitle: '$dayName — Missing Officer Name',
          reason: 'Your officer name on $dayName is missing.',
          fix:
              'Download your personal assessment sheet from the Sheets page so your name is pre-filled.',
          sheetName: sheetName,
          cellRef: 'M4',
          row: 4,
          colLetter: 'M',
          foundValue: officerRaw,
        );
        continue;
      }
      if (detectedOfficer.isEmpty) detectedOfficer = officerRaw.toUpperCase();

      // Enforce officer ownership for Directorate users (Admins may upload on behalf of officers)
      if (!currentUser.isAdmin) {
        final sim = TeacherIdentityMatcher.nameSimilarity(
          officerRaw,
          currentUser.fullName,
        );
        if (sim < 0.80) {
          recordGroupedError(
            groupKey: '$dayName|wrong_officer',
            dayOfWeek: dayName,
            headerTitle: '$dayName — Sheet Belongs to Another Officer',
            reason:
                'This sheet belongs to "$officerRaw", not your signed-in account "${currentUser.fullName}".',
            fix: 'Upload only your own downloaded assessment sheet.',
            sheetName: sheetName,
            cellRef: 'M4',
            row: 4,
            colLetter: 'M',
            foundValue: officerRaw,
          );
          continue;
        }
      }

      // 4. Canonical calendar date resolver anchored to termStartDate + sheetWeek
      DateTime resolveColumnDate({TeacherProfile? teacher}) {
        if (sheetName == 'NIGHT') {
          final tCode = teacher?.code.trim().toUpperCase() ?? '';
          var nCode = '';
          if (tCode.isNotEmpty) {
            for (final st in staffRegistry) {
              if (st.staffCode.trim().toUpperCase() == tCode &&
                  st.nightCode.trim().isNotEmpty) {
                nCode = st.nightCode.trim().toUpperCase();
                break;
              }
            }
          }
          final officerUpper = officerRaw.toUpperCase();
          for (final a in allocations) {
            if (a.weekNumber != sheetWeek) continue;
            if (a.category != AssessmentCategory.nightSchool &&
                a.dayOfWeek.trim().toLowerCase() != 'night') {
              continue;
            }
            final matchesOfficer =
                (currentUser.id.isNotEmpty && a.officerId == currentUser.id) ||
                    a.officerName.trim().toUpperCase() == officerUpper;
            if (!matchesOfficer) continue;
            final codes = a.staffCodes.map((c) => c.trim().toUpperCase()).toSet();
            if ((tCode.isNotEmpty && codes.contains(tCode)) ||
                (nCode.isNotEmpty && codes.contains(nCode))) {
              return DateGuardrail.dateOnly(a.scheduledDate);
            }
          }
          final parsedE4 = _parseDate(sheet.cell('E4'));
          if (parsedE4 != null) return DateGuardrail.dateOnly(parsedE4);
          return DateGuardrail.scheduledDateFor(
            termStartDate: config.termStartDate,
            weekNumber: sheetWeek,
            dayOfWeek: 'Night',
          );
        }
        return DateGuardrail.scheduledDateFor(
          termStartDate: config.termStartDate,
          weekNumber: sheetWeek,
          dayOfWeek: dayName,
        );
      }

      // Pre-scan cols 3..17 to see whether the officer started filling this day sheet
      var dayHasNewActivity = false;
      final officerKeyScan = officerRaw.isNotEmpty
          ? officerRaw.toUpperCase()
          : currentUser.fullName.trim().toUpperCase();
      for (var colIdx = 3; colIdx <= 17; colIdx++) {
        final tRaw = sheet.textAt(colIdx, 7);
        if (tRaw.isEmpty) continue;
        final cRaw = sheet.textAt(colIdx, 8).trim();
        final sRaw = sheet.textAt(colIdx, 9).trim();
        var sCount = 0;
        for (final group in subParamRows) {
          for (final r in group) {
            if (sheet.textAt(colIdx, r).isNotEmpty) {
              sCount++;
            }
          }
        }
        final rt = _resolveTeacher(
          rawHeader: tRaw,
          sheetName: sheetName,
          teacherByCode: teacherByCode,
          teacherByName: teacherByName,
          allTeachers: teachers,
        );
        final isDup = rt != null &&
            (existingKeys.contains(
                  '$sheetWeek|${dayName.toLowerCase()}|${rt.id}|$officerKeyScan',
                ) ||
                existingKeys.contains(
                  '$sheetWeek|${dayName.toLowerCase()}|${rt.code.trim().toUpperCase()}|$officerKeyScan',
                ));
        if (isDup) continue;
        if (sCount > 0 || cRaw.isNotEmpty || sRaw.isNotEmpty) {
          dayHasNewActivity = true;
          break;
        }
      }

      // 5. Scan teacher columns D..R (cols 3..17)
      final allocatedColsForSheet =
          allocatedColsBySheet[sheetName.toUpperCase()];
      for (var colIdx = 3; colIdx <= 17; colIdx++) {
        final col = OoxmlCoords.indexToCol(colIdx);
        final teacherRaw = sheet.textAt(colIdx, 7);
        final classRaw = sheet.textAt(colIdx, 8);
        final subjectRaw = sheet.textAt(colIdx, 9);

        final isManualSlot = allocatedColsForSheet != null &&
            !allocatedColsForSheet.contains(col.toUpperCase());

        var filledScoreCount = 0;
        for (final group in subParamRows) {
          for (final r in group) {
            if (sheet.textAt(colIdx, r).isNotEmpty) {
              filledScoreCount++;
            }
          }
        }

        if (isManualSlot &&
            teacherRaw.trim().isEmpty &&
            filledScoreCount == 0 &&
            classRaw.trim().isEmpty &&
            subjectRaw.trim().isEmpty) {
          skippedBlankColumns++;
          continue;
        }

        final resolvedTeacher = (!isManualSlot && teacherRaw.isNotEmpty)
            ? _resolveTeacher(
                rawHeader: teacherRaw,
                sheetName: sheetName,
                teacherByCode: teacherByCode,
                teacherByName: teacherByName,
                allTeachers: teachers,
              )
            : null;

        final parsedDate = resolveColumnDate(teacher: resolvedTeacher);
        final isFutureCol = parsedDate.isAfter(today);
        final isPastCol = parsedDate.isBefore(today);

        // Rule A: Future days (`assessmentDate > today`)
        if (isFutureCol) {
          if (filledScoreCount == 0) {
            skippedBlankColumns++;
            continue;
          }
          final effectiveDayLabel = sheetName == 'NIGHT'
              ? 'Night (${DateGuardrail.formatDayAndDate(parsedDate)})'
              : dayName;
          final formattedDate = DateGuardrail.formatReadableDate(parsedDate);
          recordGroupedError(
            groupKey: 'future|$dayName|${DateGuardrail.formatYmd(parsedDate)}',
            dayOfWeek: dayName,
            headerTitle: '$dayName — Assessment Day Has Not Arrived',
            reason:
                'You entered scores for $effectiveDayLabel ($formattedDate), which has not reached yet. Assessments can only be recorded on or after the scheduled day.',
            fix:
                'Open your assessment sheet, clear all scores entered under $dayName, and upload the file again.',
            isFutureDayError: true,
            sheetName: sheetName,
            cellRef: '${col}10',
            row: 10,
            colLetter: col,
          );
          continue;
        }

        // Smart Hybrid Merge: skip entries already submitted in-app / previously uploaded
        // BEFORE Case 1 (Missed) or Case 3 (Partial) checks so prior online work is never
        // overwritten or falsely flagged as missed!
        if (resolvedTeacher != null) {
          final officerKey = officerRaw.isNotEmpty
              ? officerRaw.toUpperCase()
              : currentUser.fullName.trim().toUpperCase();
          final idKey =
              '$sheetWeek|${dayName.toLowerCase()}|${resolvedTeacher.id}|$officerKey';
          final codeKey =
              '$sheetWeek|${dayName.toLowerCase()}|${resolvedTeacher.code.trim().toUpperCase()}|$officerKey';
          if (existingKeys.contains(idKey) || existingKeys.contains(codeKey)) {
            duplicateCount++;
            alreadyRecordedEntries.add(
              DailySheetAlreadyRecordedEntry(
                dayOfWeek: dayName,
                teacherName: resolvedTeacher.name,
                teacherCode: resolvedTeacher.code,
              ),
            );
            continue;
          }
        }

        final isClassNil = classRaw.trim().toUpperCase() == 'NIL';
        final isSubjectNil = subjectRaw.trim().toUpperCase() == 'NIL';
        final hasNil = isClassNil || isSubjectNil;
        final cleanNilName = resolvedTeacher?.name ??
            teacherRaw
                .replaceFirst(RegExp(r'\s*\([^()]+\)\s*$'), '')
                .trim()
                .toUpperCase();
        final nilCodeMatch = RegExp(r'\(([^()]+)\)\s*$').firstMatch(teacherRaw);
        final cleanNilCode = resolvedTeacher?.code ??
            (nilCodeMatch != null
                ? nilCodeMatch.group(1)!.trim().toUpperCase()
                : '');

        // Handle NIL selected on Class and/or Subject
        if (hasNil) {
          if (filledScoreCount == 0) {
            missedEntries.add(
              DailySheetMissedEntry(
                dayOfWeek: dayName,
                date: parsedDate,
                teacherName: cleanNilName,
                teacherCode: cleanNilCode,
              ),
            );
            continue;
          }
          final nilFields = isClassNil && isSubjectNil
              ? 'Class and Subject'
              : (isClassNil ? 'Class' : 'Subject');
          final codeTag = cleanNilCode.isNotEmpty ? ' (Code $cleanNilCode)' : '';
          recordGroupedError(
            groupKey:
                '$dayName|nil_conflict_${cleanNilCode.isNotEmpty ? cleanNilCode : col}',
            dayOfWeek: dayName,
            headerTitle: '$dayName • $cleanNilName$codeTag — NIL Conflict',
            teacherName: cleanNilName,
            teacherCode: cleanNilCode,
            reason:
                '$nilFields is set to NIL for $cleanNilName on $dayName, but $filledScoreCount sub-parameter score(s) were also entered.',
            fix:
                'If $cleanNilName was not assessed, delete all sub-parameter scores so NIL marks them as Missed. Otherwise, replace NIL with the actual $nilFields.',
            sheetName: sheetName,
            cellRef: '${col}8',
            row: 8,
            colLetter: col,
          );
          continue;
        }

        // Case 1: Completely Blank Teacher (`0` sub-parameters filled)
        if (filledScoreCount == 0) {
          if (teacherRaw.isEmpty) {
            skippedBlankColumns++;
            continue;
          }
          if (dayHasNewActivity) {
            // Do not penalize past-locked teachers (not pre-downloaded & no mercy unlock)
            // because the officer cannot edit or select NIL on locked columns.
            final isPastLocked = isPastCol &&
                downloadedAtLagosDate != null &&
                downloadedAtLagosDate.isAfter(parsedDate) &&
                !() {
                  final scheduleType = sheetName == 'NIGHT'
                      ? 'night'
                      : (sheetName == 'SATURDAY' ? 'saturday' : 'weekday');
                  if (scheduleType == 'saturday' || scheduleType == 'night') {
                    return false;
                  }
                  final candidateCodes = <String>{
                    if (cleanNilCode.isNotEmpty) cleanNilCode,
                  };
                  return mercyUnlocks.any(
                    (u) =>
                        u.isActive(now: now) &&
                        candidateCodes.any(
                          (c) => u.matchesTarget(
                            officerId: currentUser.id,
                            teacherCode: c,
                            assessmentDate: parsedDate,
                            scheduleType: scheduleType,
                          ),
                        ),
                  );
                }();
            if (!isPastLocked) {
              final codeTag =
                  cleanNilCode.isNotEmpty ? ' (Code $cleanNilCode)' : '';
              recordGroupedError(
                groupKey:
                    '$dayName|unfilled_${cleanNilCode.isNotEmpty ? cleanNilCode : col}',
                dayOfWeek: dayName,
                headerTitle: '$dayName • $cleanNilName$codeTag — Left Unfilled',
                teacherName: cleanNilName,
                teacherCode: cleanNilCode,
                reason:
                    '$cleanNilName on $dayName was left unfilled while other assessments on $dayName were entered, and NIL was not selected.',
                fix:
                    'Complete Class, Subject, and all 49 sub-parameters for $cleanNilName, or select NIL in Class or Subject if the teacher was not assessed.',
                sheetName: sheetName,
                cellRef: '${col}8',
                row: 8,
                colLetter: col,
              );
              continue;
            }
          }
          if (isPastCol) {
            missedEntries.add(
              DailySheetMissedEntry(
                dayOfWeek: dayName,
                date: parsedDate,
                teacherName: cleanNilName,
                teacherCode: cleanNilCode,
              ),
            );
          } else {
            skippedBlankColumns++;
          }
          continue;
        }

        // Rule B2: Past-day lock check (must either be pre-downloaded before day passed OR Mercy-unlocked).
        // Skip for manual / unlinked "Other Teacher" entries: they are not yet linked to a database
        // teacher, so they go straight to Admin Review instead of being rejected as locked.
        if (!isManualSlot &&
            resolvedTeacher != null &&
            isPastCol &&
            filledScoreCount > 0 &&
            downloadedAtLagosDate != null) {
          final isPreDownloaded = !downloadedAtLagosDate.isAfter(parsedDate);
          if (!isPreDownloaded) {
            final scheduleType = sheetName == 'NIGHT'
                ? 'night'
                : (sheetName == 'SATURDAY' ? 'saturday' : 'weekday');
            final codeMatch = RegExp(r'\(([^()]+)\)\s*$').firstMatch(teacherRaw);
            final parenCode =
                codeMatch != null ? codeMatch.group(1)!.trim().toUpperCase() : '';
            final candidateCodes = <String>{
              if (resolvedTeacher.code.trim().isNotEmpty)
                resolvedTeacher.code.trim().toUpperCase(),
              if (parenCode.isNotEmpty) parenCode,
            };
            final allowMercy = scheduleType != 'saturday' && scheduleType != 'night';
            final hasMercy = allowMercy &&
                mercyUnlocks.any(
              (u) =>
                  u.isActive(now: now) &&
                  candidateCodes.any(
                    (c) => u.matchesTarget(
                      officerId: currentUser.id,
                      teacherCode: c,
                      assessmentDate: parsedDate,
                      scheduleType: scheduleType,
                    ),
                  ),
            );
            if (!hasMercy) {
              final teacherLabel = resolvedTeacher.name;
              final codeTag = candidateCodes.isNotEmpty
                  ? ' (Code ${candidateCodes.first})'
                  : '';
              final dateLabel = DateGuardrail.formatReadableDate(parsedDate);
              recordGroupedError(
                groupKey:
                    '$dayName|locked_past_${candidateCodes.isNotEmpty ? candidateCodes.first : col}',
                dayOfWeek: dayName,
                headerTitle: '$dayName • ${teacherLabel.toUpperCase()}$codeTag',
                teacherName: teacherLabel,
                teacherCode:
                    candidateCodes.isNotEmpty ? candidateCodes.first : '',
                reason:
                    'Scores were entered for $teacherLabel on $dayName ($dateLabel), which has already passed and is locked.',
                fix:
                    'This sheet was downloaded after $dayName had passed. Ask an Admin to unlock $teacherLabel for $dayName before re-uploading, or clear those scores.',
                sheetName: sheetName,
                cellRef: '${col}10',
                row: 10,
                colLetter: col,
              );
              continue;
            }
          }
        }

        // Scores were entered without a Teacher Name
        if (teacherRaw.trim().isEmpty) {
          recordGroupedError(
            groupKey: '$dayName|unnamed_$col',
            dayOfWeek: dayName,
            headerTitle: '$dayName • Missing Teacher Name',
            reason: isManualSlot
                ? 'Scores were entered in an Other Teacher column on $dayName without typing the teacher\'s name.'
                : 'Scores were entered on $dayName under a column with no teacher assigned.',
            fix: isManualSlot
                ? 'Open your sheet on $dayName, type the teacher\'s full name at the top of that column, or clear its scores.'
                : 'Open your sheet on $dayName and enter scores only under pre-filled teachers or typed Other Teacher columns.',
            sheetName: sheetName,
            cellRef: '${col}7',
            row: 7,
            colLetter: col,
          );
          continue;
        }

        final isManualReviewEntry = isManualSlot || resolvedTeacher == null;
        final manualTeacherName = teacherRaw
            .replaceFirst(RegExp(r'\s*\([^()]+\)\s*$'), '')
            .trim();
        final teacherDisplay = isManualReviewEntry
            ? manualTeacherName
            : resolvedTeacher.name;
        final teacherCode =
            isManualReviewEntry ? '' : resolvedTeacher.code.trim();
        final teacherHeader = isManualReviewEntry
            ? '$dayName • ${teacherDisplay.toUpperCase()} (Other Teacher)'
            : (teacherCode.isNotEmpty
                ? '$dayName • ${teacherDisplay.toUpperCase()} (Code $teacherCode)'
                : '$dayName • ${teacherDisplay.toUpperCase()}');
        final teacherGroupKey = isManualReviewEntry
            ? '$dayName|manual_$col'
            : '$dayName|teacher_${resolvedTeacher.id}';

        // Validate Class & Subject + all 49 sub-parameter scores
        var colHasError = false;
        final missingClass = classRaw.isEmpty;
        final missingSubject = subjectRaw.isEmpty;

        if (missingClass) {
          colHasError = true;
          recordGroupedError(
            groupKey: teacherGroupKey,
            dayOfWeek: dayName,
            headerTitle: teacherHeader,
            teacherName: teacherDisplay,
            teacherCode: teacherCode,
            reason: 'Class is missing for $teacherDisplay on $dayName.',
            fix:
                'Open your sheet on $dayName, find $teacherDisplay, and choose a Class from the list.',
            sheetName: sheetName,
            cellRef: '${col}8',
            row: 8,
            colLetter: col,
          );
        }
        if (missingSubject) {
          colHasError = true;
          recordGroupedError(
            groupKey: teacherGroupKey,
            dayOfWeek: dayName,
            headerTitle: teacherHeader,
            teacherName: teacherDisplay,
            teacherCode: teacherCode,
            reason: 'Subject is missing for $teacherDisplay on $dayName.',
            fix:
                'Open your sheet on $dayName, find $teacherDisplay, and choose a Subject from the list.',
            sheetName: sheetName,
            cellRef: '${col}9',
            row: 9,
            colLetter: col,
          );
        }

        final subScores = <int, List<double>>{};
        var missingItemCount = 0;
        final missingParamNames = <String>[];
        String? firstMissingRef;
        var firstMissingRow = 10;

        for (var pIdx = 0; pIdx < subParamRows.length; pIdx++) {
          final rows = subParamRows[pIdx];
          final pScores = <double>[];
          final paramTitle = kAssessmentRubric[pIdx].title;

          for (var spIdx = 0; spIdx < rows.length; spIdx++) {
            final r = rows[spIdx];
            final cellRef = '$col$r';
            final cell = sheet.cell(cellRef);
            final txt = (cell?.text ?? '').trim();

            if (txt.isEmpty) {
              colHasError = true;
              missingItemCount++;
              if (!missingParamNames.contains(paramTitle)) {
                missingParamNames.add(paramTitle);
              }
              firstMissingRef ??= cellRef;
              if (firstMissingRef == cellRef) firstMissingRow = r;
              continue;
            }

            if (_excelErrors.contains(txt.toUpperCase())) {
              colHasError = true;
              recordGroupedError(
                groupKey: teacherGroupKey,
                dayOfWeek: dayName,
                headerTitle: teacherHeader,
                teacherName: teacherDisplay,
                teacherCode: teacherCode,
                reason:
                    'An invalid score ("$txt") was entered for $teacherDisplay under $paramTitle on $dayName.',
                fix:
                    'Open your sheet on $dayName, find $teacherDisplay, and change the score to a number between 0 and 4.',
                sheetName: sheetName,
                cellRef: cellRef,
                row: r,
                colLetter: col,
                foundValue: txt,
              );
              continue;
            }

            final val = cell?.numericValue ?? double.tryParse(txt);
            if (val == null || val.isNaN || val.isInfinite) {
              colHasError = true;
              recordGroupedError(
                groupKey: teacherGroupKey,
                dayOfWeek: dayName,
                headerTitle: teacherHeader,
                teacherName: teacherDisplay,
                teacherCode: teacherCode,
                reason:
                    'An invalid score ("$txt") was entered for $teacherDisplay under $paramTitle on $dayName.',
                fix:
                    'Open your sheet on $dayName, find $teacherDisplay, and change the score to a number between 0 and 4.',
                sheetName: sheetName,
                cellRef: cellRef,
                row: r,
                colLetter: col,
                foundValue: txt,
              );
              continue;
            }

            if (val < 0.0 || val > 4.0) {
              colHasError = true;
              recordGroupedError(
                groupKey: teacherGroupKey,
                dayOfWeek: dayName,
                headerTitle: teacherHeader,
                teacherName: teacherDisplay,
                teacherCode: teacherCode,
                reason:
                    'An invalid score ("$val") was entered for $teacherDisplay under $paramTitle on $dayName.',
                fix:
                    'Open your sheet on $dayName, find $teacherDisplay, and change the score to a number between 0 and 4.',
                sheetName: sheetName,
                cellRef: cellRef,
                row: r,
                colLetter: col,
                foundValue: val.toString(),
              );
              continue;
            }

            pScores.add(DateGuardrail.sanitizeSubScore(val));
          }
          subScores[pIdx] = pScores;
        }

        // Group ALL missing sub-items for this teacher into ONE plain-English card/error
        if (missingItemCount > 0) {
          final paramSummary = missingParamNames.join(', ');
          recordGroupedError(
            groupKey: teacherGroupKey,
            dayOfWeek: dayName,
            headerTitle: teacherHeader,
            teacherName: teacherDisplay,
            teacherCode: teacherCode,
            reason:
                'You started scoring $teacherDisplay for $dayName, but left $missingItemCount sub-parameter(s) blank ($paramSummary).',
            fix:
                'Open your sheet on $dayName, find $teacherDisplay, and fill in scores between 0 and 4 for all remaining sub-parameters—or clear all scores for $teacherDisplay on $dayName if you did not assess them.',
            sheetName: sheetName,
            cellRef: firstMissingRef ?? '${col}10',
            row: firstMissingRow,
            colLetter: col,
          );
        }

        if (colHasError) continue;

        if (isManualReviewEntry) {
          final category = sheetName == 'NIGHT'
              ? AssessmentCategory.nightSchool
              : (sheetName == 'SATURDAY'
                  ? AssessmentCategory.saturdaySchool
                  : AssessmentCategory.secondary);
          final suggestions = TeacherIdentityMatcher.suggestMatches(
            enteredName: manualTeacherName,
            subjectGroup: subjectRaw,
            staffRegistry: staffRegistry,
            existingSubmissions: existingSubmissions,
            limit: 5,
          );
          final safeSlug = manualTeacherName
              .toLowerCase()
              .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
              .replaceAll(RegExp(r'^_+|_+$'), '');
          manualReviewSubmissions.add(
            AssessmentSubmission(
              id: 'rev_${_uuid.v4()}',
              teacherId:
                  'manual_${safeSlug.isEmpty ? 'teacher' : safeSlug}',
              teacherCode: '',
              enteredTeacherName: manualTeacherName,
              matchedTeacherName: '',
              canonicalTeacherKey: '',
              staffId: null,
              matchConfidence:
                  suggestions.isNotEmpty ? suggestions.first.confidence : 0.0,
              department: '',
              officerId: currentUser.isAdmin ? '' : currentUser.id,
              officerName: currentUser.isAdmin
                  ? officerRaw.toUpperCase()
                  : currentUser.fullName,
              category: category,
              weekNumber: sheetWeek,
              cycleNumber: sheetWeek <= 6 ? 1 : 2,
              dayOfWeek: dayName,
              date: parsedDate,
              classId: classIdByName[classRaw.toUpperCase()],
              classRoom: classRaw,
              subjectId: subjectIdByName[subjectRaw.toUpperCase()],
              subject: subjectRaw,
              isAbsent: false,
              subScores: subScores,
              termTitle: config.termTitle,
              isDraft: true,
              isQueuedOffline: false,
              completedAt: DateTime.now().toUtc(),
              assessmentContext: AssessmentSubmission.contextManualReviewPending,
              submissionMethod: 'excel_upload',
              teacherNameSnapshot: manualTeacherName,
              teacherCodeSnapshot: '',
            ),
          );
          continue;
        }

        final category = sheetName == 'NIGHT'
            ? AssessmentCategory.nightSchool
            : (sheetName == 'SATURDAY'
                ? AssessmentCategory.saturdaySchool
                : resolvedTeacher.category);

        final matchedStaff = staffRegistry.cast<StaffMember?>().firstWhere(
              (s) =>
                  s!.staffCode.trim().toUpperCase() ==
                  resolvedTeacher.code.trim().toUpperCase(),
              orElse: () => null,
            );

        submissions.add(
          AssessmentSubmission(
            id: _uuid.v4(),
            teacherId: resolvedTeacher.id,
            teacherCode: resolvedTeacher.code,
            enteredTeacherName: teacherRaw,
            matchedTeacherName: resolvedTeacher.name,
            canonicalTeacherKey: resolvedTeacher.id,
            staffId: matchedStaff?.id,
            matchConfidence: 1.0,
            department: resolvedTeacher.department,
            officerId: currentUser.isAdmin ? '' : currentUser.id,
            officerName: currentUser.isAdmin
                ? officerRaw.toUpperCase()
                : currentUser.fullName,
            category: category,
            weekNumber: sheetWeek,
            cycleNumber: sheetWeek <= 6 ? 1 : 2,
            dayOfWeek: dayName,
            date: parsedDate,
            classId: classIdByName[classRaw.toUpperCase()],
            classRoom: classRaw,
            subjectId: subjectIdByName[subjectRaw.toUpperCase()],
            subject: subjectRaw,
            isAbsent: false,
            subScores: subScores,
            termTitle: config.termTitle,
            completedAt: DateTime.now().toUtc(),
            assessmentContext: 'class_assessment',
            submissionMethod: 'excel_upload',
            teacherNameSnapshot: resolvedTeacher.name,
            teacherCodeSnapshot: resolvedTeacher.code,
          ),
        );
      }
    }

    if (submissions.isEmpty &&
        manualReviewSubmissions.isEmpty &&
        issues.isEmpty &&
        missedEntries.isEmpty &&
        duplicateCount == 0) {
      recordGroupedError(
        groupKey: 'workbook|empty',
        dayOfWeek: 'Workbook',
        headerTitle: 'No Completed Assessments Found',
        reason: 'No scored teacher columns were found in this file.',
        fix:
            'Enter scores between 0 and 4, Class, and Subject for at least one teacher before uploading.',
      );
    }

    final groupedErrors = [
      for (final g in groupedMap.values)
        DailySheetGroupedError(
          dayOfWeek: g.dayOfWeek,
          headerTitle: g.headerTitle,
          reasons: List<String>.unmodifiable(g.reasons),
          fixes: List<String>.unmodifiable(g.fixes),
          teacherName: g.teacherName,
          teacherCode: g.teacherCode,
          isFutureDayError: g.isFutureDayError,
        ),
    ];

    return DailySheetImportResult(
      submissions: submissions,
      manualReviewSubmissions: manualReviewSubmissions,
      issues: issues,
      groupedErrors: groupedErrors,
      missedEntries: missedEntries,
      alreadyRecordedEntries: alreadyRecordedEntries,
      detectedWeek: detectedWeek,
      detectedOfficerName: detectedOfficer,
      skippedBlankColumns: skippedBlankColumns,
      duplicateCount: duplicateCount,
    );
  }

  static TeacherProfile? _resolveTeacher({
    required String rawHeader,
    required String sheetName,
    required Map<String, TeacherProfile> teacherByCode,
    required Map<String, TeacherProfile> teacherByName,
    required List<TeacherProfile> allTeachers,
  }) {
    final trimmed = rawHeader.trim();
    // 1. Check embedded `(CODE)` suffix e.g. `ORYA EMMANUEL (PRI-01)`
    final codeMatch = RegExp(r'\(([^()]+)\)\s*$').firstMatch(trimmed);
    if (codeMatch != null) {
      final code = codeMatch.group(1)!.trim().toUpperCase();
      if (teacherByCode.containsKey(code)) {
        return teacherByCode[code];
      }
    }

    // 2. Direct code match
    final upper = trimmed.toUpperCase();
    if (teacherByCode.containsKey(upper)) return teacherByCode[upper];

    // 3. Exact name match (stripping trailing code parens if present)
    final nameOnly =
        trimmed.replaceFirst(RegExp(r'\s*\([^()]+\)\s*$'), '').trim().toUpperCase();
    if (teacherByName.containsKey(nameOnly)) return teacherByName[nameOnly];

    // 4. Fuzzy match using TeacherIdentityMatcher
    TeacherProfile? best;
    var bestScore = 0.0;
    for (final t in allTeachers) {
      final sim = TeacherIdentityMatcher.nameSimilarity(nameOnly, t.name);
      if (sim > bestScore) {
        bestScore = sim;
        best = t;
      }
    }
    return bestScore >= 0.78 ? best : null;
  }

  static DateTime? _parseDate(OoxmlReadCell? cell) {
    if (cell == null) return null;
    if (cell.numericValue != null) {
      return OoxmlCoords.fromExcelDateSerial(cell.numericValue!);
    }
    final txt = cell.text.trim();
    if (txt.isEmpty || txt == '00/00/0000') return null;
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
}
