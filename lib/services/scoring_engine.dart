import '../models/assessment_models.dart';

/// Pure-Dart appraisal engine that reproduces the exact Excel formulas across:
/// - `Ifeanyi Okeke week 7.xlsx` (raw parameter sums)
/// - `FIRST TERM 2627 NUR-PRI ASSESSMENT (2).xlsx` (`mean * unit * (4/113)`)
/// - `FIRST TERM 2627 SEC ASSESSMENT (3).xlsx` (`mean * unit * (4/115)`)
/// - `NIGHT SCHOOL FIRST TERM ASSESSMENT 2627 (3).xlsx` (direct mean)
/// - `SATURDAY SCHOOL FIRST TERM ASSESSMENT 2627 (2).xlsx` (direct mean)
/// - `FIRST TERM 2627 TEACHER'S APPRAISAL (2).xlsx` (final rankings & dept averages)
class ScoringEngine {
  const ScoringEngine._();

  static const int parameterCount = 10;

  /// Computes the projected weighted (for weekday) or raw (for Night/Saturday)
  /// 10-parameter score for a single submission preview in the Quick Assess UI.
  static List<double> projectSingleSubmission({
    required AssessmentSubmission submission,
    required AppraisalConfig config,
  }) {
    if (submission.isAbsent) {
      return List<double>.filled(parameterCount, 0.0);
    }
    final divisor = config.divisorFor(submission.category);
    return List<double>.generate(parameterCount, (i) {
      final raw = submission.rawParameterTotal(i);
      if (!submission.category.isWeighted) return raw;
      return raw * kAssessmentRubric[i].unitWeight * (4.0 / divisor);
    });
  }

  /// Computes one cycle (e.g. Cycle 1 or Cycle 2) for a teacher.
  /// Absent submissions are counted in [absentCount] and excluded from numeric
  /// averages, matching Excel `AVERAGE(...)` ignoring text `"ABSENT"`.
  static CycleScoreSummary? computeCycleSummary({
    required int cycleNumber,
    required AssessmentCategory category,
    required List<AssessmentSubmission> cycleSubmissions,
    required AppraisalConfig config,
  }) {
    if (cycleSubmissions.isEmpty) return null;

    final active = cycleSubmissions.where((s) => !s.isAbsent).toList();
    final absentCount = cycleSubmissions.length - active.length;
    if (active.isEmpty) {
      return CycleScoreSummary(
        cycleNumber: cycleNumber,
        evaluatorCount: 0,
        absentCount: absentCount,
        meanRawByParameter: List<double>.filled(parameterCount, 0.0),
        finalByParameter: List<double>.filled(parameterCount, 0.0),
        total: 0.0,
        average: 0.0,
      );
    }

    final divisor = config.divisorFor(category);
    final meanRaw = List<double>.filled(parameterCount, 0.0);
    final finalVals = List<double>.filled(parameterCount, 0.0);

    for (var p = 0; p < parameterCount; p++) {
      var sum = 0.0;
      for (final sub in active) {
        sum += sub.rawParameterTotal(p);
      }
      final mean = sum / active.length;
      meanRaw[p] = mean;
      if (category.isWeighted) {
        finalVals[p] = mean * kAssessmentRubric[p].unitWeight * (4.0 / divisor);
      } else {
        finalVals[p] = mean;
      }
    }

    var total = 0.0;
    for (final v in finalVals) {
      total += v;
    }

    return CycleScoreSummary(
      cycleNumber: cycleNumber,
      evaluatorCount: active.length,
      absentCount: absentCount,
      meanRawByParameter: meanRaw,
      finalByParameter: finalVals,
      total: total,
      average: total / parameterCount,
    );
  }

  static final RegExp _nonTeachingOpRegex = RegExp(
    r'\b(TRANSPORT|SECURITY|MINDERS?|DISCIPLINE|MENTORSHIP|OPERATIONS?|CLEANERS?|DRIVERS?|JANITORS?|MAINTENANCE|NON[\s\-]TEACHING|CANTEEN|KITCHEN|CLINIC|NURSES?|GATEKEEPERS?|HOSTEL|BURSARY|ACCOUNTS?|ACCOUNTING|WELFARE|MEDICAL|LIBRARY)\b',
  );

  static const Set<String> _divisionAndFallbackNames = {
    'ACADEMIC',
    'GENERAL',
    'GENERAL DEPARTMENT',
    'CDS',
    'C.D.S',
    'CDS DIVISION',
    'C.D.S DIVISION',
    'OPERATION',
    'OPERATIONS',
    'DISCIPLINE',
    'ADMIN',
    'ADMINISTRATION',
    'NON-ACADEMIC',
    'NON ACADEMIC',
  };

  /// Strips optional `'staff_'` identity prefix so `'staff_<uuid>'` and
  /// `'<uuid>'` match identically across `public.staff` and submissions.
  static String stripStaffKeyPrefix(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('staff_')) {
      return trimmed.substring(6);
    }
    return trimmed;
  }

  /// Returns `true` when [raw] represents a school division (e.g. `Academic`,
  /// `CDS`, `Operation`, `Discipline`) or non-teaching operational unit
  /// (`Transport`, `Security`, `Kitchen`, etc.) rather than an academic
  /// teaching department.
  static bool isNonAcademicDepartmentOrDivision(
    String raw, {
    AssessmentCategory? category,
  }) {
    final u = raw.trim().replaceAll(RegExp(r'\s+'), ' ').toUpperCase();
    if (u.isEmpty) return true;

    if (category == AssessmentCategory.nightSchool &&
        (u == 'MALE WING' ||
            u == 'FEMALE WING' ||
            u.contains('MALE STUDENT') ||
            u.contains('FEMALE STUDENT'))) {
      return false;
    }

    if (category == AssessmentCategory.saturdaySchool &&
        (u.startsWith('PRIMARY ') || u.startsWith('SECONDARY '))) {
      final spaceIdx = u.indexOf(' ');
      final suffix = spaceIdx > 0 ? u.substring(spaceIdx + 1).trim() : '';
      if (suffix.isEmpty) return true;
      return isNonAcademicDepartmentOrDivision(suffix);
    }

    if (u.contains('C.D.S') ||
        u == 'CDS' ||
        u.contains('CDS DIVISION') ||
        _divisionAndFallbackNames.contains(u)) {
      return true;
    }
    return _nonTeachingOpRegex.hasMatch(u);
  }

  /// Returns `true` strictly for academic teaching departments (plus Night
  /// School Male/Female wings and Saturday School sections when [category]
  /// matches).
  static bool isAcademicDepartmentName(
    String raw, {
    AssessmentCategory? category,
  }) {
    return !isNonAcademicDepartmentOrDivision(raw, category: category);
  }

  /// Canonicalizes casing and common singular/plural/suffix variants so
  /// e.g. `'Physical Sciences'` and `'PHYSICAL SCIENCES'` always merge into a
  /// single department bucket. Returns `''` for non-academic/division entries.
  static String canonicalAcademicDepartment(
    String raw, {
    AssessmentCategory? category,
  }) {
    final u = raw.trim().replaceAll(RegExp(r'\s+'), ' ').toUpperCase();
    if (isNonAcademicDepartmentOrDivision(u, category: category)) return '';

    if (category == AssessmentCategory.nightSchool) {
      if (u == 'FEMALE WING' || u.contains('FEMALE')) return 'FEMALE WING';
      if (u == 'MALE WING' || u.contains('MALE')) return 'MALE WING';
    }

    if (category == AssessmentCategory.saturdaySchool &&
        (u.startsWith('PRIMARY ') || u.startsWith('SECONDARY '))) {
      final isPri = u.startsWith('PRIMARY ');
      final prefix = isPri ? 'PRIMARY' : 'SECONDARY';
      final suffix = u.substring(prefix.length).trim();
      final normSuffix = canonicalAcademicDepartment(suffix);
      return normSuffix.isEmpty ? '' : '$prefix $normSuffix';
    }

    if (u.contains('; UK ') || u == 'HEADS OF DEPARTMENT' || u == 'SENIOR STAFFS') {
      return u;
    }

    switch (u) {
      case 'PHYSICAL SCIENCE':
      case 'PHYSICAL SCIENCES':
      case 'PHYSICAL SCIENCES DEPARTMENT':
      case 'PHYSICAL SCIENCE DEPARTMENT':
        return 'PHYSICAL SCIENCES';
      case 'LIFE SCIENCE':
      case 'LIFE SCIENCES':
      case 'LIFE SCIENCES DEPARTMENT':
      case 'LIFE SCIENCE DEPARTMENT':
        return 'LIFE SCIENCES';
      case 'SOCIAL SCIENCE':
      case 'SOCIAL SCIENCES':
      case 'SOCIAL SCIENCE DEPARTMENT':
      case 'SOCIAL SCIENCES DEPARTMENT':
        return 'SOCIAL SCIENCES';
      case 'LANGUAGE':
      case 'LANGUAGES':
      case 'LANGUAGE DEPARTMENT':
      case 'LANGUAGES DEPARTMENT':
        return 'LANGUAGES';
      case 'SCIENCE':
      case 'SCIENCES':
      case 'SCIENCE DEPARTMENT':
        return 'SCIENCE';
      case 'NURSERY':
      case 'NURSERY/KG':
      case 'NURSERY DEPARTMENT':
        return 'NURSERY';
    }

    if (u.endsWith(' DEPARTMENT')) {
      return u.substring(0, u.length - ' DEPARTMENT'.length).trim();
    }
    return u;
  }

  static bool submissionMatchesTeacher(
    AssessmentSubmission s,
    TeacherProfile teacher,
  ) {
    final tId = stripStaffKeyPrefix(teacher.id);
    final sId = stripStaffKeyPrefix(s.teacherId);
    final sCanon = stripStaffKeyPrefix(s.canonicalTeacherKey);
    final sStaff = stripStaffKeyPrefix(s.staffId ?? '');
    if (tId.isNotEmpty &&
        (sId == tId || sCanon == tId || sStaff == tId)) {
      return true;
    }
    final tCode = teacher.code.trim().toUpperCase();
    final sCode = s.teacherCode.trim().toUpperCase();
    if (tCode.isNotEmpty && sCode.isNotEmpty && tCode == sCode) {
      return true;
    }
    final tName = teacher.name.trim().toUpperCase();
    final sName = s.matchedTeacherName.trim().toUpperCase();
    if (tName.isNotEmpty && sName.isNotEmpty && tName == sName) {
      return true;
    }
    return false;
  }

  /// Computes the full term appraisal for a single teacher across all their
  /// submissions matching [teacher.category].
  static TeacherAppraisalResult computeTeacherAppraisal({
    required TeacherProfile teacher,
    required List<AssessmentSubmission> allSubmissions,
    required AppraisalConfig config,
  }) {
    final matching = allSubmissions
        .where(
          (s) =>
              s.category == teacher.category &&
              submissionMatchesTeacher(s, teacher),
        )
        .toList();

    if (matching.isEmpty) {
      return TeacherAppraisalResult(
        teacher: teacher,
        cycles: const [],
        finalByParameter: List<double>.filled(parameterCount, 0.0),
        finalTotal: 0.0,
        finalAverage: 0.0,
        totalEvaluations: 0,
        totalAbsences: 0,
      );
    }

    final totalAbsences = matching.where((s) => s.isAbsent).length;
    final totalEvaluations = matching.length - totalAbsences;

    if (!teacher.category.isWeighted) {
      // Night School and Saturday School average directly across all active
      // evaluator submissions in that category (no multi-cycle weighted step).
      final summary = computeCycleSummary(
        cycleNumber: 1,
        category: teacher.category,
        cycleSubmissions: matching,
        config: config,
      );
      if (summary == null || summary.evaluatorCount == 0) {
        return TeacherAppraisalResult(
          teacher: teacher,
          cycles: summary == null ? const [] : [summary],
          finalByParameter: List<double>.filled(parameterCount, 0.0),
          finalTotal: 0.0,
          finalAverage: 0.0,
          totalEvaluations: 0,
          totalAbsences: totalAbsences,
        );
      }
      return TeacherAppraisalResult(
        teacher: teacher,
        cycles: [summary],
        finalByParameter: summary.finalByParameter,
        finalTotal: summary.total,
        finalAverage: summary.average,
        totalEvaluations: totalEvaluations,
        totalAbsences: totalAbsences,
      );
    }

    // Weekday (Nursery/Primary & Secondary): group by cycleNumber, compute
    // weighted scores per cycle, then average active cycles.
    final byCycle = <int, List<AssessmentSubmission>>{};
    for (final s in matching) {
      byCycle.putIfAbsent(s.cycleNumber, () => []).add(s);
    }

    final sortedCycleNumbers = byCycle.keys.toList()..sort();
    final cycleSummaries = <CycleScoreSummary>[];
    for (final cNum in sortedCycleNumbers) {
      final summary = computeCycleSummary(
        cycleNumber: cNum,
        category: teacher.category,
        cycleSubmissions: byCycle[cNum]!,
        config: config,
      );
      if (summary != null) {
        cycleSummaries.add(summary);
      }
    }

    final activeCycles =
        cycleSummaries.where((c) => c.evaluatorCount > 0).toList();
    if (activeCycles.isEmpty) {
      return TeacherAppraisalResult(
        teacher: teacher,
        cycles: cycleSummaries,
        finalByParameter: List<double>.filled(parameterCount, 0.0),
        finalTotal: 0.0,
        finalAverage: 0.0,
        totalEvaluations: 0,
        totalAbsences: totalAbsences,
      );
    }

    final finalParams = List<double>.filled(parameterCount, 0.0);
    for (var p = 0; p < parameterCount; p++) {
      var sum = 0.0;
      for (final c in activeCycles) {
        sum += c.finalByParameter[p];
      }
      finalParams[p] = sum / activeCycles.length;
    }

    var finalTotal = 0.0;
    for (final v in finalParams) {
      finalTotal += v;
    }

    return TeacherAppraisalResult(
      teacher: teacher,
      cycles: cycleSummaries,
      finalByParameter: finalParams,
      finalTotal: finalTotal,
      finalAverage: finalTotal / parameterCount,
      totalEvaluations: totalEvaluations,
      totalAbsences: totalAbsences,
    );
  }

  /// Computes ranked department appraisal reports for a given [category],
  /// matching `Dept. Monthly AVG.` / `FIRST TERM 2627 TEACHER'S APPRAISAL`.
  static List<DepartmentAppraisalReport> computeDepartmentReports({
    required AssessmentCategory category,
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
  }) {
    final categoryTeachers =
        teachers.where((t) => t.category == category).toList();

    // Preserve natural canonical academic department insertion order and
    // exclude non-academic / division-only entries.
    final deptMap = <String, List<TeacherProfile>>{};
    for (final t in categoryTeachers) {
      final canonDept = canonicalAcademicDepartment(
        t.department,
        category: category,
      );
      if (canonDept.isEmpty) continue;
      final normalizedTeacher = t.department == canonDept
          ? t
          : t.copyWith(department: canonDept);
      deptMap.putIfAbsent(canonDept, () => []).add(normalizedTeacher);
    }

    final reports = <DepartmentAppraisalReport>[];
    for (final entry in deptMap.entries) {
      final results = entry.value
          .map(
            (t) => computeTeacherAppraisal(
              teacher: t,
              allSubmissions: submissions,
              config: config,
            ),
          )
          .toList();

      // Sort descending by finalTotal (assessed teachers first, then alpha).
      results.sort((a, b) {
        if (a.hasScores != b.hasScores) return a.hasScores ? -1 : 1;
        final cmp = b.finalTotal.compareTo(a.finalTotal);
        if (cmp != 0) return cmp;
        return a.teacher.name.compareTo(b.teacher.name);
      });

      final assessed = results.where((r) => r.hasScores).toList();
      final deptParams = List<double>.filled(parameterCount, 0.0);
      var deptTotalAvg = 0.0;
      var deptOverallAvg = 0.0;

      if (assessed.isNotEmpty) {
        for (var p = 0; p < parameterCount; p++) {
          var sum = 0.0;
          for (final r in assessed) {
            sum += r.finalByParameter[p];
          }
          deptParams[p] = sum / assessed.length;
          deptTotalAvg += deptParams[p];
        }
        deptOverallAvg = deptTotalAvg / parameterCount;
      }

      reports.add(
        DepartmentAppraisalReport(
          departmentName: entry.key,
          category: category,
          rankedTeachers: results,
          departmentParameterAverages: deptParams,
          departmentTotalAverage: deptTotalAvg,
          departmentOverallAverage: deptOverallAvg,
          assessedTeacherCount: assessed.length,
        ),
      );
    }

    return reports;
  }

  /// Computes HOD executive appraisal rows matching the `HEADS OF DEPARTMENT`
  /// table in `JCBest_Secondary_Assessment_Template.xlsx` and
  /// `JCBest_Teachers_Appraisal_Template.xlsx`:
  /// `TOTAL = SUM(HOD personal avg, DEPT avg)`, `AVERAGE = AVERAGE(HOD, DEPT)`.
  static List<HodAppraisalSummary> computeHodSummaries({
    required AssessmentCategory category,
    required List<TeacherProfile> teachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
  }) {
    final deptReports = computeDepartmentReports(
      category: category,
      teachers: teachers,
      submissions: submissions,
      config: config,
    );
    final deptAvgByName = <String, double>{
      for (final r in deptReports)
        r.departmentName.trim().toUpperCase(): r.departmentOverallAverage,
    };

    final hodTeachers = teachers
        .where((t) => t.category == category && t.isHod)
        .toList();

    final summaries = <HodAppraisalSummary>[];
    for (final hod in hodTeachers) {
      final personal = computeTeacherAppraisal(
        teacher: hod,
        allSubmissions: submissions,
        config: config,
      );
      final deptKey = hod.department.trim().toUpperCase();
      final deptAvg = deptAvgByName[deptKey] ?? 0.0;
      final hodAvg = personal.finalAverage;
      final total = hodAvg + deptAvg;
      final avg = total / 2.0;
      summaries.add(
        HodAppraisalSummary(
          teacher: hod,
          departmentName: hod.department,
          hodPersonalAverage: hodAvg,
          departmentAverage: deptAvg,
          total: total,
          average: avg,
          hasScores: personal.hasScores,
        ),
      );
    }

    summaries.sort((a, b) {
      final cmp = b.average.compareTo(a.average);
      if (cmp != 0) return cmp;
      return a.teacher.name.compareTo(b.teacher.name);
    });
    return summaries;
  }

  /// Legacy CSV formatter kept only for diagnostic/test utility.
  static String exportDepartmentReportCsv({
    required DepartmentAppraisalReport report,
    required AppraisalConfig config,
  }) {
    final buf = StringBuffer();
    buf.writeln(config.schoolName);
    buf.writeln('${config.termTitle} - ${report.category.label.toUpperCase()}');
    buf.writeln(report.departmentName);

    final headers = [
      'S/N',
      'NAME OF TEACHER',
      for (final p in kAssessmentRubric) p.shortHeader,
      'TOTAL',
      'AVERAGE',
      'EVALUATIONS',
    ];
    buf.writeln(headers.map(_csvEscape).join(','));

    for (var i = 0; i < report.rankedTeachers.length; i++) {
      final r = report.rankedTeachers[i];
      if (!r.hasScores) {
        buf.writeln([
          '${i + 1}',
          r.teacher.name,
          for (var p = 0; p < parameterCount; p++) '',
          '',
          '',
          '0',
        ].map(_csvEscape).join(','));
      } else {
        buf.writeln([
          '${i + 1}',
          r.teacher.name,
          for (final v in r.finalByParameter) v.toStringAsFixed(4),
          r.finalTotal.toStringAsFixed(4),
          r.finalAverage.toStringAsFixed(4),
          '${r.totalEvaluations}',
        ].map(_csvEscape).join(','));
      }
    }

    buf.writeln([
      '',
      'DEPARTMENT AVERAGE',
      for (final v in report.departmentParameterAverages) v.toStringAsFixed(4),
      report.departmentTotalAverage.toStringAsFixed(4),
      report.departmentOverallAverage.toStringAsFixed(4),
      '${report.assessedTeacherCount}',
    ].map(_csvEscape).join(','));

    return buf.toString();
  }

  static String _csvEscape(String value) {
    if (value.contains(',') || value.contains('"') || value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }
}
