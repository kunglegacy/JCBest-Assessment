import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'date_guardrail.dart';
import 'scoring_engine.dart';

/// Pure-Dart analytics engine computing Admin Executive Analytics
/// (Top 10 Overall, Top 5 by Department, 10-Parameter School Strengths,
/// Directorate Assessments Done) and Directorate Personal Analytics
/// (Top 5 Highest, Top 4 Lowest).
class AnalyticsEngine {
  const AnalyticsEngine._();

  static bool isControlRoomSubmission(
    AssessmentSubmission s,
    List<AllocationSlot> allocations,
  ) {
    if (s.isControlRoom) return true;
    if (s.allocationId != null) {
      for (final slot in allocations) {
        if (slot.id == s.allocationId) {
          return slot.dutyMode == DutyMode.controlRoom ||
              slot.positionLabel.toUpperCase().contains('CONTROL');
        }
      }
    }
    return false;
  }

  static String resolveStaffAcademicDepartment(
    StaffMember s, {
    AssessmentCategory? category,
    List<SchoolSubject> subjects = const [],
  }) {
    if (!s.active) return '';
    if (s.isAssessableTeacher == false) return '';
    if (s.staffCode.toUpperCase().contains('JCB-O-')) return '';

    final grp = s.staffGroup.trim();
    final dept = s.department.trim();
    final deptUpper = dept.toUpperCase();
    final cat = category ?? s.inferCategory();

    // Exclude non-teaching operational roles/divisions unless explicitly opted in
    if (s.isAssessableTeacher != true) {
      if (grp.isNotEmpty &&
          grp.toLowerCase() != 'general' &&
          ScoringEngine.isNonAcademicDepartmentOrDivision(
            grp,
            category: cat,
          )) {
        return '';
      }
      if (deptUpper.isNotEmpty &&
          deptUpper != 'ACADEMIC' &&
          ScoringEngine.isNonAcademicDepartmentOrDivision(
            deptUpper,
            category: cat,
          )) {
        return '';
      }
      if (s.role.trim().toUpperCase() != 'STAFF' &&
          s.role.trim().toUpperCase() != 'TEACHER' &&
          ScoringEngine.isNonAcademicDepartmentOrDivision(
            s.role,
            category: cat,
          )) {
        return '';
      }
    }

    if (grp.isNotEmpty && grp.toLowerCase() != 'general') {
      final canon = ScoringEngine.canonicalAcademicDepartment(grp, category: cat);
      if (canon.isNotEmpty) return canon;
      return '';
    }

    if (dept.isNotEmpty && deptUpper != 'ACADEMIC') {
      final canon = ScoringEngine.canonicalAcademicDepartment(dept, category: cat);
      if (canon.isNotEmpty) return canon;
      return '';
    }

    // Fallback for teachers left under General/Academic: infer from assigned subjects or Nursery level
    if (s.subjects.trim().isNotEmpty && subjects.isNotEmpty) {
      final tokens = s.subjects
          .split(RegExp(r'[,;/]+'))
          .map((e) => e.trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
      for (final subj in subjects) {
        final sName = subj.name.trim().toLowerCase();
        if (tokens.any((t) => sName == t || sName.contains(t) || t.contains(sName))) {
          final canon = ScoringEngine.canonicalAcademicDepartment(
            subj.disciplineGroup,
            category: cat,
          );
          if (canon.isNotEmpty) return canon;
        }
      }
    }

    if (s.schoolLevelEnum == TeacherSchoolLevel.nurseryKg) {
      return 'NURSERY';
    }
    return '';
  }

  static List<TeacherProfile> buildCanonicalTeachers({
    required List<StaffMember> staffRegistry,
    required List<AssessmentSubmission> submissions,
    List<SchoolSubject> subjects = const [],
  }) {
    final map = <String, TeacherProfile>{};
    final excludedIds = <String>{};
    final excludedCodes = <String>{};
    final knownIdCats = <String>{};
    final knownCodeCats = <String>{};
    final knownNameCats = <String>{};

    for (final s in staffRegistry) {
      if (!s.active) continue;
      final cleanId = ScoringEngine.stripStaffKeyPrefix(s.id);
      final cleanCode = s.staffCode.trim().toUpperCase();
      final cat = s.inferCategory();
      final canonDept = resolveStaffAcademicDepartment(
        s,
        category: cat,
        subjects: subjects,
      );
      if (canonDept.isEmpty) {
        excludedIds.add(cleanId);
        if (cleanCode.isNotEmpty) excludedCodes.add(cleanCode);
        continue;
      }

      map[cleanId] = TeacherProfile(
        id: cleanId,
        code: s.staffCode,
        name: s.name.trim().toUpperCase(),
        category: cat,
        department: canonDept,
        subjectHint: s.subjects,
        leadershipRole: s.leadershipRole.dbValue,
        isHod: s.isHod,
        isHeadStaff: s.isHeadStaff,
      );
      knownIdCats.add('${cleanId}__${cat.name}');
      if (cleanCode.isNotEmpty) knownCodeCats.add('${cleanCode}__${cat.name}');
      final cleanName = s.name.trim().toUpperCase();
      if (cleanName.isNotEmpty) knownNameCats.add('${cleanName}__${cat.name}');
    }

    for (final sub in submissions) {
      final rawKey = sub.canonicalTeacherKey.isNotEmpty
          ? sub.canonicalTeacherKey
          : sub.teacherId;
      final key = ScoringEngine.stripStaffKeyPrefix(
        (sub.staffId != null && sub.staffId!.trim().isNotEmpty)
            ? sub.staffId!
            : rawKey,
      );
      if (key.isEmpty) continue;
      final sCode = sub.teacherCode.trim().toUpperCase();
      final sName = (sub.matchedTeacherName.isNotEmpty
              ? sub.matchedTeacherName
              : sub.enteredTeacherName)
          .trim()
          .toUpperCase();

      if (excludedIds.contains(key) ||
          (sCode.isNotEmpty && excludedCodes.contains(sCode))) {
        continue;
      }

      final idCat = '${key}__${sub.category.name}';
      final codeCat = sCode.isNotEmpty ? '${sCode}__${sub.category.name}' : '';
      final nameCat = sName.isNotEmpty ? '${sName}__${sub.category.name}' : '';
      if (knownIdCats.contains(idCat) ||
          (codeCat.isNotEmpty && knownCodeCats.contains(codeCat)) ||
          (nameCat.isNotEmpty && knownNameCats.contains(nameCat)) ||
          map.containsKey(idCat)) {
        continue;
      }

      final canonDept = ScoringEngine.canonicalAcademicDepartment(
        sub.department,
        category: sub.category,
      );
      if (canonDept.isEmpty) continue;

      final displayName = sName.isNotEmpty ? sName : key;
      map[idCat] = TeacherProfile(
        id: key,
        code: sub.teacherCode,
        name: displayName,
        category: sub.category,
        department: canonDept,
        subjectHint: sub.subject,
      );
      knownIdCats.add(idCat);
      if (codeCat.isNotEmpty) knownCodeCats.add(codeCat);
      if (nameCat.isNotEmpty) knownNameCats.add(nameCat);
    }

    return map.values.toList();
  }

  static List<OfficerActivitySummary> computeOfficerActivity({
    required List<UserProfile> profiles,
    required List<AllocationSlot> allocations,
    required List<AssessmentSubmission> submissions,
    required List<AssessmentSubmission> drafts,
    int? weekNumber,
    String? dayOfWeek,
    DateTime? specificDay,
    DateTime? startDate,
    DateTime? endDate,
  }) {
    final dirOfficers = profiles
        .where((p) => p.isDirectorateOfficer)
        .toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));

    bool matchesFilter(DateTime dt, int wk, String day) {
      final d = DateGuardrail.dateOnly(dt);
      if (specificDay != null && d != DateGuardrail.dateOnly(specificDay)) {
        return false;
      }
      if (weekNumber != null && wk != weekNumber) return false;
      if (dayOfWeek != null && day.toLowerCase() != dayOfWeek.toLowerCase()) {
        return false;
      }
      if (startDate != null && d.isBefore(DateGuardrail.dateOnly(startDate))) {
        return false;
      }
      if (endDate != null && d.isAfter(DateGuardrail.dateOnly(endDate))) {
        return false;
      }
      return true;
    }

    return dirOfficers.map((officer) {
      final officerNameUpper = officer.fullName.trim().toUpperCase();
      final matchingSlots = allocations.where((a) {
        final matchOfficer = a.officerId == officer.id ||
            a.officerName.trim().toUpperCase() == officerNameUpper;
        return matchOfficer &&
            matchesFilter(a.scheduledDate, a.weekNumber, a.dayOfWeek);
      }).toList();

      final allocatedCodes = matchingSlots.fold<int>(
        0,
        (sum, slot) => sum + slot.staffCodes.length,
      );

      final officerSubs = submissions.where((s) {
        final matchOfficer = s.officerId == officer.id ||
            s.officerName.trim().toUpperCase() == officerNameUpper;
        return matchOfficer &&
            matchesFilter(s.date, s.weekNumber, s.dayOfWeek);
      }).toList();
      final completed = officerSubs.length;

      var underMin = 0;
      var onTarget = 0;
      var overMax = 0;
      var durSum = 0;
      var durCount = 0;
      var classCount = 0;
      var classDurSum = 0;
      var classDurCount = 0;
      var ctrlCount = 0;
      var ctrlDurSum = 0;
      var ctrlDurCount = 0;
      for (final s in officerSubs) {
        final isCtrl = isControlRoomSubmission(s, allocations);
        final secs = s.effectiveDurationSeconds;
        if (secs > 0) {
          durSum += secs;
          durCount++;
        }
        if (isCtrl) {
          ctrlCount++;
          if (secs > 0) {
            ctrlDurSum += secs;
            ctrlDurCount++;
          }
        } else {
          classCount++;
          final comp = s.durationCompliance;
          if (comp == DurationCompliance.underMin) underMin++;
          if (comp == DurationCompliance.onTarget) onTarget++;
          if (comp == DurationCompliance.overMax) overMax++;
          if (secs > 0) {
            classDurSum += secs;
            classDurCount++;
          }
        }
      }

      final draftCount = drafts.where((d) {
        final matchOfficer = d.officerId == officer.id ||
            d.officerName.trim().toUpperCase() == officerNameUpper;
        return matchOfficer &&
            matchesFilter(d.date, d.weekNumber, d.dayOfWeek);
      }).length;

      return OfficerActivitySummary(
        officer: officer,
        allocatedSlots: matchingSlots.length,
        allocatedCodes: allocatedCodes,
        completedAssessments: completed,
        offlineDrafts: draftCount,
        underMinCount: underMin,
        onTargetCount: onTarget,
        overMaxCount: overMax,
        averageDurationSeconds: durCount == 0 ? 0 : (durSum / durCount).round(),
        classAssessments: classCount,
        classAvgDurationSeconds:
            classDurCount == 0 ? 0 : (classDurSum / classDurCount).round(),
        controlRoomAssessments: ctrlCount,
        controlRoomAvgDurationSeconds:
            ctrlDurCount == 0 ? 0 : (ctrlDurSum / ctrlDurCount).round(),
      );
    }).toList();
  }

  static ({
    List<DepartmentAppraisalReport> deptReports,
    List<TeacherAppraisalResult> allScoredResults,
  }) _collectAcademicResults({
    required List<StaffMember> staffRegistry,
    required List<TeacherProfile> canonicalTeachers,
    required List<AssessmentSubmission> submissions,
    required AppraisalConfig config,
  }) {
    final allResults = <TeacherAppraisalResult>[];
    final deptReports = <DepartmentAppraisalReport>[];

    for (final cat in AssessmentCategory.values) {
      final reps = ScoringEngine.computeDepartmentReports(
        category: cat,
        teachers: canonicalTeachers,
        submissions: submissions,
        config: config,
      );
      deptReports.addAll(reps);
      for (final rep in reps) {
        for (final t in rep.rankedTeachers) {
          if (t.hasScores) allResults.add(t);
        }
      }
    }

    // Preserve any uncategorized orphan submissions (department == '') in overall
    // leaderboards without exposing blank/non-academic department tabs.
    final seenIds = {
      for (final r in allResults)
        '${ScoringEngine.stripStaffKeyPrefix(r.teacher.id)}__${r.teacher.category.name}',
    };
    final excludedIds = {
      for (final s in staffRegistry)
        if (!s.active ||
            resolveStaffAcademicDepartment(s, category: s.inferCategory())
                .isEmpty)
          ScoringEngine.stripStaffKeyPrefix(s.id),
    };
    for (final sub in submissions) {
      if (sub.isAbsent || sub.department.trim().isNotEmpty) continue;
      final key = ScoringEngine.stripStaffKeyPrefix(
        (sub.staffId != null && sub.staffId!.trim().isNotEmpty)
            ? sub.staffId!
            : (sub.canonicalTeacherKey.isNotEmpty
                ? sub.canonicalTeacherKey
                : sub.teacherId),
      );
      if (key.isEmpty || excludedIds.contains(key)) continue;
      final idCat = '${key}__${sub.category.name}';
      if (!seenIds.add(idCat)) continue;
      final sName = (sub.matchedTeacherName.isNotEmpty
              ? sub.matchedTeacherName
              : sub.enteredTeacherName)
          .trim()
          .toUpperCase();
      final res = ScoringEngine.computeTeacherAppraisal(
        teacher: TeacherProfile(
          id: key,
          code: sub.teacherCode,
          name: sName.isNotEmpty ? sName : key,
          category: sub.category,
          department: '',
          subjectHint: sub.subject,
        ),
        allSubmissions: submissions,
        config: config,
      );
      if (res.hasScores) allResults.add(res);
    }

    return (deptReports: deptReports, allScoredResults: allResults);
  }

  static PeriodAnalyticsReport computeAdminAnalytics({
    required List<StaffMember> staffRegistry,
    required List<UserProfile> profiles,
    required List<AllocationSlot> allocations,
    required List<AssessmentSubmission> submissions,
    required List<AssessmentSubmission> drafts,
    required AppraisalConfig config,
    List<SchoolSubject> subjects = const [],
    DateTime? specificDay,
    int? weekNumber,
    DateTime? startDate,
    DateTime? endDate,
  }) {
    final filtered = submissions.where((s) {
      final d = DateGuardrail.dateOnly(s.date);
      if (specificDay != null && d != DateGuardrail.dateOnly(specificDay)) {
        return false;
      }
      if (weekNumber != null && s.weekNumber != weekNumber) {
        return false;
      }
      if (startDate != null && d.isBefore(DateGuardrail.dateOnly(startDate))) {
        return false;
      }
      if (endDate != null && d.isAfter(DateGuardrail.dateOnly(endDate))) {
        return false;
      }
      return true;
    }).toList();

    final canonicalTeachers = buildCanonicalTeachers(
      staffRegistry: staffRegistry,
      submissions: filtered,
      subjects: subjects,
    );
    final collected = _collectAcademicResults(
      staffRegistry: staffRegistry,
      canonicalTeachers: canonicalTeachers,
      submissions: filtered,
      config: config,
    );
    final allResults = collected.allScoredResults;
    final deptReports = collected.deptReports;

    allResults.sort((a, b) {
      final sa = a.teacher.category.isWeighted
          ? a.finalAverage
          : (a.finalAverage / 4.9);
      final sb = b.teacher.category.isWeighted
          ? b.finalAverage
          : (b.finalAverage / 4.9);
      return sb.compareTo(sa);
    });
    final topCount = allResults.length <= 1
        ? allResults.length
        : (allResults.length <= 10 ? (allResults.length / 2).ceil() : 10);
    final top10Overall = allResults.take(topCount).toList();
    final topIds = top10Overall
        .map((e) => '${e.teacher.id}__${e.teacher.category.name}')
        .toSet();
    final lowestSorted = List<TeacherAppraisalResult>.from(allResults)
      ..sort((a, b) {
        final sa = a.teacher.category.isWeighted
            ? a.finalAverage
            : (a.finalAverage / 4.9);
        final sb = b.teacher.category.isWeighted
            ? b.finalAverage
            : (b.finalAverage / 4.9);
        return sa.compareTo(sb);
      });
    final lowestOverall = lowestSorted
        .where((e) => !topIds.contains('${e.teacher.id}__${e.teacher.category.name}'))
        .take(10)
        .toList();

    final mergedDeptBuckets = <String, List<TeacherAppraisalResult>>{};
    for (final rep in deptReports) {
      final strictAcademic = ScoringEngine.canonicalAcademicDepartment(
        rep.departmentName,
      );
      if (strictAcademic.isEmpty) continue;
      final scored = rep.rankedTeachers.where((t) => t.hasScores).toList();
      if (scored.isNotEmpty) {
        mergedDeptBuckets.putIfAbsent(strictAcademic, () => []).addAll(scored);
      }
    }
    final top5ByDepartment = <String, List<TeacherAppraisalResult>>{};
    mergedDeptBuckets.forEach((deptName, list) {
      list.sort((a, b) {
        final sa = a.teacher.category.isWeighted
            ? a.finalAverage
            : (a.finalAverage / 4.9);
        final sb = b.teacher.category.isWeighted
            ? b.finalAverage
            : (b.finalAverage / 4.9);
        return sb.compareTo(sa);
      });
      top5ByDepartment[deptName] = list.take(5).toList();
    });

    final activeSubs = filtered.where((s) => !s.isAbsent).toList();
    final paramAvgs = List<double>.filled(10, 0.0);
    if (activeSubs.isNotEmpty) {
      for (var p = 0; p < 10; p++) {
        final subCount = kAssessmentRubric[p].subParameters.length;
        var sum = 0.0;
        for (final s in activeSubs) {
          sum += s.rawParameterTotal(p) / subCount;
        }
        paramAvgs[p] = sum / activeSubs.length;
      }
    }

    var schoolAvg = 0.0;
    if (allResults.isNotEmpty) {
      var sum = 0.0;
      for (final r in allResults) {
        sum += r.teacher.category.isWeighted
            ? r.finalAverage
            : (r.finalAverage / 4.9);
      }
      schoolAvg = sum / allResults.length;
    }

    final activities = computeOfficerActivity(
      profiles: profiles,
      allocations: allocations,
      submissions: submissions,
      drafts: drafts,
      weekNumber: weekNumber,
      specificDay: specificDay,
      startDate: startDate,
      endDate: endDate,
    );

    final recent = List<AssessmentSubmission>.from(filtered)
      ..sort((a, b) => b.date.compareTo(a.date));

    var underMin = 0;
    var onTarget = 0;
    var overMax = 0;
    var durSum = 0;
    var durCount = 0;
    var classCount = 0;
    var classDurSum = 0;
    var classDurCount = 0;
    var ctrlCount = 0;
    var ctrlDurSum = 0;
    var ctrlDurCount = 0;
    for (final s in filtered) {
      final isCtrl = isControlRoomSubmission(s, allocations);
      final secs = s.effectiveDurationSeconds;
      if (secs > 0) {
        durSum += secs;
        durCount++;
      }
      if (isCtrl) {
        ctrlCount++;
        if (secs > 0) {
          ctrlDurSum += secs;
          ctrlDurCount++;
        }
      } else {
        classCount++;
        final comp = s.durationCompliance;
        if (comp == DurationCompliance.underMin) underMin++;
        if (comp == DurationCompliance.onTarget) onTarget++;
        if (comp == DurationCompliance.overMax) overMax++;
        if (secs > 0) {
          classDurSum += secs;
          classDurCount++;
        }
      }
    }

    return PeriodAnalyticsReport(
      totalAssessments: filtered.length,
      absentCount: filtered.where((s) => s.isAbsent).length,
      schoolAverage: schoolAvg,
      top10Overall: top10Overall,
      lowestOverall: lowestOverall,
      top5ByDepartment: top5ByDepartment,
      departmentReports: deptReports,
      parameterAverages: paramAvgs,
      officerActivities: activities,
      recentAssessments: recent.take(15).toList(),
      underMinCount: underMin,
      onTargetCount: onTarget,
      overMaxCount: overMax,
      averageDurationSeconds: durCount == 0 ? 0 : (durSum / durCount).round(),
      classAssessmentsCount: classCount,
      classAverageDurationSeconds:
          classDurCount == 0 ? 0 : (classDurSum / classDurCount).round(),
      controlRoomAssessmentsCount: ctrlCount,
      controlRoomAverageDurationSeconds:
          ctrlDurCount == 0 ? 0 : (ctrlDurSum / ctrlDurCount).round(),
    );
  }

  static OfficerPersonalAnalytics computeDirectoratePersonalAnalytics({
    required List<StaffMember> staffRegistry,
    required List<AssessmentSubmission> mySubmissions,
    required int offlineDraftsCount,
    required AppraisalConfig config,
    DateTime? now,
  }) {
    final today = DateGuardrail.dateOnly(now ?? DateTime.now());
    final completedToday = mySubmissions
        .where((s) => DateGuardrail.dateOnly(s.date) == today)
        .length;
    final completedThisWeek = mySubmissions
        .where((s) => s.weekNumber == config.currentWeek)
        .length;

    final canonicalTeachers = buildCanonicalTeachers(
      staffRegistry: staffRegistry,
      submissions: mySubmissions,
    );
    final myResults = _collectAcademicResults(
      staffRegistry: staffRegistry,
      canonicalTeachers: canonicalTeachers,
      submissions: mySubmissions,
      config: config,
    ).allScoredResults;

    double normScore(TeacherAppraisalResult r) => r.teacher.category.isWeighted
        ? r.finalAverage
        : (r.finalAverage / 4.9);

    final highest = List<TeacherAppraisalResult>.from(myResults)
      ..sort((a, b) => normScore(b).compareTo(normScore(a)));
    final lowest = List<TeacherAppraisalResult>.from(myResults)
      ..sort((a, b) => normScore(a).compareTo(normScore(b)));

    final topCount = highest.length <= 1
        ? highest.length
        : (highest.length <= 5 ? (highest.length / 2).ceil() : 5);
    final top5Highest = highest.take(topCount).toList();
    final topIds = top5Highest
        .map((e) => '${e.teacher.id}__${e.teacher.category.name}')
        .toSet();
    final top4Lowest = lowest
        .where((e) => !topIds.contains('${e.teacher.id}__${e.teacher.category.name}'))
        .take(4)
        .toList();

    return OfficerPersonalAnalytics(
      completedToday: completedToday,
      completedThisWeek: completedThisWeek,
      completedTotal: mySubmissions.length,
      offlineDraftsCount: offlineDraftsCount,
      top5Highest: top5Highest,
      top4Lowest: top4Lowest,
      recentAssessments: mySubmissions.take(12).toList(),
    );
  }
}
