import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:uuid/uuid.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'appraisal_excel_service.dart';
import 'date_guardrail.dart';
import 'ooxml_template_engine.dart';
import 'teacher_identity_matcher.dart';

/// Result of parsing and validating an Officer-uploaded Daily Assessment `.xlsx`.
class DailySheetImportResult {
  const DailySheetImportResult({
    required this.submissions,
    required this.issues,
    required this.detectedWeek,
    required this.detectedOfficerName,
    required this.skippedBlankColumns,
    required this.duplicateCount,
  });

  final List<AssessmentSubmission> submissions;
  final List<AllocationImportIssue> issues;
  final int? detectedWeek;
  final String detectedOfficerName;
  final int skippedBlankColumns;
  final int duplicateCount;

  List<AllocationImportIssue> get errorIssues => issues
      .where((i) => i.severity == AllocationIssueSeverity.error)
      .toList();

  List<AllocationImportIssue> get warningIssues => issues
      .where((i) => i.severity == AllocationIssueSeverity.warning)
      .toList();

  bool get hasErrors => errorIssues.isNotEmpty;
}

/// Generates personalized, password-protected (`12345678`) Officer Weekly Daily
/// Assessment Excel workbooks with dynamic per-teacher Class & Subject dropdown
/// lists, and parses uploaded filled sheets purely by **content** (ignoring
/// filename).
class DailySheetService {
  const DailySheetService._();

  static const String sheetProtectionPassword = '12345678';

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
  static Future<Uint8List> generateOfficerWeeklyWorkbook({
    required UserProfile officer,
    required int weekNumber,
    required List<AllocationSlot> allocations,
    required List<TeacherProfile> teachers,
    required List<StaffMember> staffRegistry,
    required List<SchoolClass> classes,
    required List<SchoolSubject> subjects,
    required AppraisalConfig config,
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

    final officerUpper = officer.fullName.trim().toUpperCase();
    final myWeekSlots = allocations.where((slot) {
      if (slot.weekNumber != weekNumber) return false;
      return slot.officerId == officer.id ||
          slot.officerName.trim().toUpperCase() == officerUpper;
    }).toList();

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
          assignedEntries.add((
            code: code,
            teacher: teacherByCode[code],
            staff: staffByCode[code],
            slot: slot,
          ));
        }
      }

      // Populate up to 15 teacher columns (D..R) with dynamic Class & Subject dropdowns
      for (var i = 0; i < assignedEntries.length && i < 15; i++) {
        final item = assignedEntries[i];
        final col = OoxmlCoords.indexToCol(3 + i);
        final displayName = item.teacher?.name.trim().isNotEmpty == true
            ? '${item.teacher!.name.trim()} (${item.code})'
            : (item.staff?.name.trim().isNotEmpty == true
                ? '${item.staff!.name.trim()} (${item.code})'
                : item.code);

        // Row 7 (LOCKED): Teacher Name + Code
        sheet.setString('${col}7', displayName);

        // Row 8 (UNLOCKED): Dynamic Class dropdown filtered to THIS teacher's section
        // (automatically adapts if Admin moved a code or split another officer's slot!)
        final filteredClasses = _classesForTeacher(
          code: item.code,
          teacher: item.teacher,
          staff: item.staff,
          slot: item.slot,
          allClasses: classes,
        );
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
        final filteredSubjects = _subjectsForTeacher(
          teacher: item.teacher,
          staff: item.staff,
          slot: item.slot,
          allSubjects: subjects,
        );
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

      sheet.clearFormulaCachedValues();
      sheet.setSheetProtectionPassword(sheetProtectionPassword);
      colSheet.clearFormulaCachedValues();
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
      ..sort((a, b) {
        final o = a.orderIndex.compareTo(b.orderIndex);
        return o != 0 ? o : a.name.compareTo(b.name);
      });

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
    final deptRaw = (teacher?.department.trim().isNotEmpty == true
            ? teacher!.department
            : (staff?.effectiveDepartment() ?? slot.department))
        .toUpperCase();

    final bucket = _normalizeDepartmentBucket(deptRaw);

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
      ..sort((a, b) => a.name.compareTo(b.name));

    final matched = <String>[];
    final seenUpper = <String>{};

    // Prioritize teacher's own subjects if they match official subjects
    for (final raw in explicitStaffSubjects) {
      final official = sorted.cast<SchoolSubject?>().firstWhere(
            (s) => s!.name.trim().toUpperCase() == raw.toUpperCase(),
            orElse: () => null,
          );
      final name = official?.name.trim() ?? raw;
      if (seenUpper.add(name.toUpperCase())) matched.add(name);
    }

    // Match official subjects belonging to this teacher's department/discipline group
    if (bucket.isNotEmpty && bucket != 'GENERAL') {
      for (final s in sorted) {
        final sGroup = _normalizeDepartmentBucket(
          '${s.disciplineGroup} ${s.department} ${s.name}',
        );
        final rawGroup = '${s.disciplineGroup} ${s.department}'.toUpperCase();
        final directMatch =
            sGroup == bucket || rawGroup.contains(bucket) || deptRaw.contains(s.disciplineGroup.toUpperCase()) && s.disciplineGroup.trim().isNotEmpty;
        if (directMatch && seenUpper.add(s.name.trim().toUpperCase())) {
          matched.add(s.name.trim());
        }
      }
    }

    if (matched.isNotEmpty) return matched;
    // Fallback: return all official subjects so dropdown is never blank
    return sorted
        .map((s) => s.name.trim())
        .where((n) => n.isNotEmpty)
        .toList();
  }

  static String _normalizeDepartmentBucket(String raw) {
    final u = raw.toUpperCase();
    if (u.contains('LANG') ||
        u.contains('ENGLISH') ||
        u.contains('FRENCH') ||
        u.contains('IGBO') ||
        u.contains('LIT') ||
        u.contains('PHONIC') ||
        u.contains('GRAMMAR') ||
        u.contains('COMPOSITION')) {
      return 'LANGUAGES';
    }
    if (u.contains('LIFE') ||
        u.contains('BIOL') ||
        u.contains('AGRIC') ||
        u.contains('HOME ECON') ||
        u.contains('HEALTH') ||
        u.contains('PHE')) {
      return 'LIFE SCIENCES';
    }
    if (u.contains('PHYS') ||
        u.contains('MATH') ||
        u.contains('CHEM') ||
        u.contains('COMP') ||
        u.contains('ICT') ||
        u.contains('TECH') ||
        u.contains('FURTHER')) {
      return 'PHYSICAL SCIENCES';
    }
    if (u.contains('SOCIAL') ||
        u.contains('CIVIC') ||
        u.contains('ECON') ||
        u.contains('COMMERCE') ||
        u.contains('ACCOUNT') ||
        u.contains('GOV') ||
        u.contains('HIST') ||
        u.contains('GEOG') ||
        u.contains('CRS') ||
        u.contains('BUSINESS')) {
      return 'SOCIAL SCIENCES';
    }
    if (u.contains('SCIENCE') || u.contains('SCI')) {
      return 'SCIENCE';
    }
    if (u.contains('NURSERY')) {
      return 'NURSERY';
    }
    if (u.contains('ART') || u.contains('MUSIC') || u.contains('CCA')) {
      return 'ARTS';
    }
    return 'GENERAL';
  }

  // ===========================================================================
  // 2. CONTENT-BASED SMART DAILY ASSESSMENT UPLOADER
  //    - Completely ignores the file name
  //    - Validates locked Week (H4), Officer (M4), Date (E4), Parameter Rows,
  //      Teacher Name (R7), Class (R8), Subject (R9), and all 49 scores (0..4)
  //    - Tags every parsed record with `submissionMethod: 'excel_upload'`
  // ===========================================================================
  static DailySheetImportResult parseDailyAssessmentWorkbook({
    required Uint8List bytes,
    required UserProfile currentUser,
    required List<TeacherProfile> teachers,
    required List<StaffMember> staffRegistry,
    required List<SchoolClass> classes,
    required List<SchoolSubject> subjects,
    required List<AssessmentSubmission> existingSubmissions,
    required AppraisalConfig config,
  }) {
    final OoxmlWorkbookReader reader;
    try {
      reader = OoxmlWorkbookReader.fromBytes(bytes);
    } catch (e) {
      return DailySheetImportResult(
        submissions: const [],
        issues: [
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: 'Workbook',
            cellRef: '',
            row: 0,
            columnLetter: '',
            foundValue: '',
            problem: 'Could not open file as a valid .xlsx Excel workbook ($e).',
            recommendation:
                'Download your Daily Assessment sheet from this screen, enter scores in Excel, save as .xlsx, and upload again.',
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
    var skippedBlankColumns = 0;
    var duplicateCount = 0;
    int? detectedWeek;
    var detectedOfficer = '';

    // Verify at least one official daily sheet exists
    final foundDailySheets = dailySheetMap.keys
        .where((name) => reader.sheets.containsKey(name))
        .toList();
    if (foundDailySheets.isEmpty) {
      issues.add(
        AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: 'Workbook',
          cellRef: '',
          row: 0,
          columnLetter: '',
          foundValue: reader.sheetOrder.join(', '),
          problem:
              'None of the official daily assessment tabs (MONDAY, TUESDAY, WEDNESDAY, THURSDAY, SATURDAY, NIGHT) were found.',
          recommendation:
              'Upload a Daily Assessment workbook downloaded from the Sheets tab (not a General Allocations or Appraisal file).',
        ),
      );
      return DailySheetImportResult(
        submissions: const [],
        issues: issues,
        detectedWeek: null,
        detectedOfficerName: '',
        skippedBlankColumns: 0,
        duplicateCount: 0,
      );
    }

    // Indexes for teacher/class/subject resolution
    final teacherByCode = <String, TeacherProfile>{
      for (final t in teachers)
        if (t.code.trim().isNotEmpty) t.code.trim().toUpperCase(): t,
    };
    final teacherByName = <String, TeacherProfile>{
      for (final t in teachers) t.name.trim().toUpperCase(): t,
    };
    final classIdByName = <String, String>{
      for (final c in classes) c.name.trim().toUpperCase(): c.id,
    };
    final subjectIdByName = <String, String>{
      for (final s in subjects) s.name.trim().toUpperCase(): s.id,
    };

    // Existing submission dedup key: week|day|teacherId|officerUpper
    final existingKeys = <String>{
      for (final e in existingSubmissions)
        '${e.weekNumber}|${e.dayOfWeek.trim().toLowerCase()}|${e.teacherId}|${e.officerName.trim().toUpperCase()}',
    };

    for (final entry in dailySheetMap.entries) {
      final sheetName = entry.key;
      final dayName = entry.value.dayOfWeek;
      final sheet = reader.sheets[sheetName];
      if (sheet == null) continue;

      // 1. Validate parameter header structure (Rows 6, 7, 8, 9, 10)
      final c7 = sheet.textOf('C7').toUpperCase();
      final c8 = sheet.textOf('C8').toUpperCase();
      final c9 = sheet.textOf('C9').toUpperCase();
      if (!c7.contains('TEACHER') ||
          !c8.contains('CLASS') ||
          !c9.contains('SUBJECT')) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetName,
            cellRef: 'C7',
            row: 7,
            columnLetter: 'C',
            foundValue: '$c7 / $c8 / $c9',
            problem:
                'Template header rows (C7=TEACHER NAME, C8=CLASS, C9=SUBJECT) are missing or shifted.',
            recommendation:
                'Download a fresh Daily Assessment sheet from the Sheets screen and do not insert or delete rows.',
          ),
        );
        continue;
      }

      // Check parameter row anchors (Row 10 = sub-param 1, Row 67 = sub-param 49)
      final r10Label = sheet.textOf('C10');
      final r67Label = sheet.textOf('C67');
      if (r10Label.isEmpty || r67Label.isEmpty) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetName,
            cellRef: r10Label.isEmpty ? 'C10' : 'C67',
            row: r10Label.isEmpty ? 10 : 67,
            columnLetter: 'C',
            foundValue: '',
            problem: 'Parameter breakdown rows are missing or shifted.',
            recommendation:
                'Use an unmodified Daily Assessment template downloaded from the app.',
          ),
        );
        continue;
      }

      // 2. Read & validate locked WEEK (H4)
      final weekRaw = sheet.textOf('H4');
      final weekMatch = RegExp(r'(\d+)').firstMatch(weekRaw);
      final sheetWeek =
          weekMatch != null ? int.tryParse(weekMatch.group(1)!) : null;
      if (sheetWeek == null || sheetWeek < 1 || sheetWeek > 11) {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetName,
            cellRef: 'H4',
            row: 4,
            columnLetter: 'H',
            foundValue: weekRaw,
            problem:
                'Invalid or missing Week number "$weekRaw" (must be between Week 1 and Week 11).',
            recommendation:
                'Re-download the sheet from the Sheets screen so the locked Week header is populated automatically.',
          ),
        );
        continue;
      }
      detectedWeek ??= sheetWeek;

      // 3. Read & validate locked OFFICER (M4)
      final officerRaw = sheet.textOf('M4').trim();
      if (officerRaw.isEmpty || officerRaw.toUpperCase() == 'NAME') {
        issues.add(
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: sheetName,
            cellRef: 'M4',
            row: 4,
            columnLetter: 'M',
            foundValue: officerRaw,
            problem: 'Officer Name is missing in M4.',
            recommendation:
                'Download your personalized sheet from the Sheets screen so your Officer Name is auto-filled.',
          ),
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
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetName,
              cellRef: 'M4',
              row: 4,
              columnLetter: 'M',
              foundValue: officerRaw,
              problem:
                  'This sheet belongs to "$officerRaw", not your logged-in account "${currentUser.fullName}".',
              recommendation:
                  'Upload only your own downloaded Daily Assessment sheet.',
            ),
          );
          continue;
        }
      }

      // 4. Parse Date (E4) with safe fallback to scheduledDateFor
      final dateCell = sheet.cell('E4');
      final parsedDate = _parseDate(dateCell) ??
          DateGuardrail.scheduledDateFor(
            termStartDate: config.termStartDate,
            weekNumber: sheetWeek,
            dayOfWeek: dayName,
          );

      // 5. Scan teacher columns D..R (cols 3..17)
      for (var colIdx = 3; colIdx <= 17; colIdx++) {
        final col = OoxmlCoords.indexToCol(colIdx);
        final teacherRaw = sheet.textAt(colIdx, 7);
        final classRaw = sheet.textAt(colIdx, 8);
        final subjectRaw = sheet.textAt(colIdx, 9);

        // Check if ANY of the 49 score cells has content
        var filledScoreCount = 0;
        for (final group in subParamRows) {
          for (final r in group) {
            if (sheet.textAt(colIdx, r).isNotEmpty) {
              filledScoreCount++;
            }
          }
        }

        // Completely blank score column -> skip silently (not assessed yet)
        if (filledScoreCount == 0) {
          skippedBlankColumns++;
          continue;
        }

        // Validate Teacher Name (Row 7)
        if (teacherRaw.isEmpty) {
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetName,
              cellRef: '${col}7',
              row: 7,
              columnLetter: col,
              foundValue: '',
              problem:
                  'Scores were entered in Column $col, but Teacher Name (${col}7) is empty.',
              recommendation:
                  'Enter scores only under pre-filled teacher columns from your downloaded sheet.',
            ),
          );
          continue;
        }

        // Resolve teacher from `(CODE)` suffix, exact name, or fuzzy matcher
        final resolvedTeacher = _resolveTeacher(
          rawHeader: teacherRaw,
          sheetName: sheetName,
          teacherByCode: teacherByCode,
          teacherByName: teacherByName,
          allTeachers: teachers,
        );
        if (resolvedTeacher == null) {
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetName,
              cellRef: '${col}7',
              row: 7,
              columnLetter: col,
              foundValue: teacherRaw,
              problem:
                  'Teacher "$teacherRaw" could not be matched to any teacher in the school database.',
              recommendation:
                  'Do not alter teacher names in Row 7; re-download the sheet or add the teacher in Admin → Teachers.',
            ),
          );
          continue;
        }

        // Validate Class (Row 8) & Subject (Row 9)
        var colHasError = false;
        if (classRaw.isEmpty) {
          colHasError = true;
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetName,
              cellRef: '${col}8',
              row: 8,
              columnLetter: col,
              foundValue: '',
              problem:
                  'Class is missing for "${resolvedTeacher.name}" in $sheetName!${col}8.',
              recommendation:
                  'Select a Class from the dropdown in $sheetName!${col}8 and re-upload.',
            ),
          );
        }
        if (subjectRaw.isEmpty) {
          colHasError = true;
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.error,
              sheetName: sheetName,
              cellRef: '${col}9',
              row: 9,
              columnLetter: col,
              foundValue: '',
              problem:
                  'Subject is missing for "${resolvedTeacher.name}" in $sheetName!${col}9.',
              recommendation:
                  'Select a Subject from the dropdown in $sheetName!${col}9 and re-upload.',
            ),
          );
        }

        // Validate all 49 sub-parameter scores (0.0..4.0, no blanks, no text/errors)
        final subScores = <int, List<double>>{};
        for (var pIdx = 0; pIdx < subParamRows.length; pIdx++) {
          final rows = subParamRows[pIdx];
          final pScores = <double>[];
          for (var spIdx = 0; spIdx < rows.length; spIdx++) {
            final r = rows[spIdx];
            final cellRef = '$col$r';
            final cell = sheet.cell(cellRef);
            final txt = (cell?.text ?? '').trim();

            if (txt.isEmpty) {
              colHasError = true;
              issues.add(
                AllocationImportIssue(
                  severity: AllocationIssueSeverity.error,
                  sheetName: sheetName,
                  cellRef: cellRef,
                  row: r,
                  columnLetter: col,
                  foundValue: '',
                  problem:
                      'Missing score for "${resolvedTeacher.name}" (${kAssessmentRubric[pIdx].title}, item ${spIdx + 1}).',
                  recommendation:
                      'Enter a score between 0.0 and 4.0 in $sheetName!$cellRef.',
                ),
              );
              continue;
            }

            if (_excelErrors.contains(txt.toUpperCase())) {
              colHasError = true;
              issues.add(
                AllocationImportIssue(
                  severity: AllocationIssueSeverity.error,
                  sheetName: sheetName,
                  cellRef: cellRef,
                  row: r,
                  columnLetter: col,
                  foundValue: txt,
                  problem: 'Excel error "$txt" found in score cell.',
                  recommendation:
                      'Replace $sheetName!$cellRef with a number from 0.0 to 4.0.',
                ),
              );
              continue;
            }

            final val = cell?.numericValue ?? double.tryParse(txt);
            if (val == null || val.isNaN || val.isInfinite) {
              colHasError = true;
              issues.add(
                AllocationImportIssue(
                  severity: AllocationIssueSeverity.error,
                  sheetName: sheetName,
                  cellRef: cellRef,
                  row: r,
                  columnLetter: col,
                  foundValue: txt,
                  problem:
                      'Non-numeric score "$txt" for "${resolvedTeacher.name}".',
                  recommendation:
                      'Enter a valid number between 0.0 and 4.0 in $sheetName!$cellRef.',
                ),
              );
              continue;
            }

            if (val < 0.0 || val > 4.0) {
              colHasError = true;
              issues.add(
                AllocationImportIssue(
                  severity: AllocationIssueSeverity.error,
                  sheetName: sheetName,
                  cellRef: cellRef,
                  row: r,
                  columnLetter: col,
                  foundValue: val.toString(),
                  problem:
                      'Score $val is out of range (allowed range is 0.0 to 4.0).',
                  recommendation:
                      'Change $sheetName!$cellRef to a value between 0.0 and 4.0.',
                ),
              );
              continue;
            }

            pScores.add(DateGuardrail.sanitizeSubScore(val));
          }
          subScores[pIdx] = pScores;
        }

        if (colHasError) continue;

        final category = sheetName == 'NIGHT'
            ? AssessmentCategory.nightSchool
            : (sheetName == 'SATURDAY'
                ? AssessmentCategory.saturdaySchool
                : resolvedTeacher.category);

        final dedupKey =
            '$sheetWeek|${dayName.toLowerCase()}|${resolvedTeacher.id}|${officerRaw.toUpperCase()}';
        if (existingKeys.contains(dedupKey)) {
          duplicateCount++;
          issues.add(
            AllocationImportIssue(
              severity: AllocationIssueSeverity.warning,
              sheetName: sheetName,
              cellRef: '${col}7',
              row: 7,
              columnLetter: col,
              foundValue: resolvedTeacher.name,
              problem:
                  'An assessment for "${resolvedTeacher.name}" on Week $sheetWeek $dayName already exists.',
              recommendation:
                  'Uploading will add/update this record. Verify you are not double-submitting.',
            ),
          );
        }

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
          ),
        );
      }
    }

    if (submissions.isEmpty && issues.isEmpty) {
      issues.add(
        const AllocationImportIssue(
          severity: AllocationIssueSeverity.error,
          sheetName: 'Workbook',
          cellRef: '',
          row: 0,
          columnLetter: '',
          foundValue: '',
          problem: 'No scored teacher columns were found in this workbook.',
          recommendation:
              'Enter scores (0.0–4.0), Class, and Subject for at least one teacher before uploading.',
        ),
      );
    }

    return DailySheetImportResult(
      submissions: submissions,
      issues: issues,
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
