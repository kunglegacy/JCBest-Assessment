import '../lib/data/school_roster.dart';
import '../lib/models/assessment_models.dart';
import '../lib/services/scoring_engine.dart';

void expectClose(double actual, double expected, String label, {double tol = 1e-9}) {
  final diff = (actual - expected).abs();
  if (diff > tol) {
    throw StateError(
      'FAILED [$label]: expected $expected, got $actual (diff=$diff)',
    );
  }
  print('PASS [$label]: $actual');
}

void main() {
  const config = AppraisalConfig();
  final submissions = buildSeedSubmissions();

  // 1. Verify Rubric integrity (10 parameters, 49 sub-parameters, unit weights sum=50)
  if (kAssessmentRubric.length != 10) {
    throw StateError('Expected 10 parameters, got ${kAssessmentRubric.length}');
  }
  final totalSub = kAssessmentRubric.fold<int>(
    0,
    (sum, p) => sum + p.subParameters.length,
  );
  if (totalSub != 49) {
    throw StateError('Expected 49 sub-parameters, got $totalSub');
  }
  final unitSum = kAssessmentRubric.fold<int>(
    0,
    (sum, p) => sum + p.unitWeight,
  );
  if (unitSum != 50) {
    throw StateError('Expected unit weight sum 50, got $unitSum');
  }
  print('PASS [Rubric Integrity]: 10 params, 49 sub-items, unit sum = 50');

  // 2. Verify Ifeanyi Okeke Week 7 MONDAY -> Osakwe Mathias .C. (CHUKWUMA OSAKWE)
  final osakweSub = submissions.firstWhere((s) => s.id == 'seed_ifeanyi_wk7_osakwe');
  expectClose(osakweSub.rawParameterTotal(0), 16.2, 'Osakwe Param 1 Raw');
  expectClose(osakweSub.rawParameterTotal(1), 16.0, 'Osakwe Param 2 Raw');
  expectClose(osakweSub.rawParameterTotal(2), 13.1, 'Osakwe Param 3 Raw');
  expectClose(osakweSub.rawParameterTotal(7), 0.0, 'Osakwe Param 8 Raw');
  expectClose(osakweSub.rawParameterTotal(9), 16.2, 'Osakwe Param 10 Raw');

  // 3. Verify IDAH ESTHER Cycle 1 NUR-PRI exact Excel values (4/113)
  final idah = kSeedTeachers.firstWhere((t) => t.id == 'np_idah_esther');
  final idahResult = ScoringEngine.computeTeacherAppraisal(
    teacher: idah,
    allSubmissions: submissions,
    config: config,
  );
  // Exact Excel Row 25 values from FIRST TERM 2627 NUR-PRI ASSESSMENT (2).xlsx -> IDAH ESTHER
  const expectedIdah = [
    1.1334513274336283,
    2.190442477876106,
    3.6771681415929203,
    3.6523893805309733,
    2.023362831858407,
    3.4665486725663717,
    2.711504424778761,
    0.7702654867256637,
    1.5051327433628319,
    3.3578761061946903,
  ];
  for (var i = 0; i < 10; i++) {
    expectClose(
      idahResult.finalByParameter[i],
      expectedIdah[i],
      'IDAH ESTHER Param ${i + 1}',
    );
  }

  // 4. Verify ALADE EMMANUEL Cycle 1 SECONDARY exact Excel values (4/115)
  final alade = kSeedTeachers.firstWhere((t) => t.id == 'sec_alade_emmanuel');
  final aladeResult = ScoringEngine.computeTeacherAppraisal(
    teacher: alade,
    allSubmissions: submissions,
    config: config,
  );
  // Exact Excel Row 25 values from FIRST TERM 2627 SEC ASSESSMENT (3).xlsx -> ALADE EMMANUEL
  const expectedAlade = [
    1.199304347826087,
    2.3248695652173913,
    3.941913043478261,
    3.893217391304348,
    2.2497391304347827,
    3.871304347826087,
    2.9408695652173913,
    1.4344347826086956,
    0.9210434782608696,
    3.472695652173913,
  ];
  for (var i = 0; i < 10; i++) {
    expectClose(
      aladeResult.finalByParameter[i],
      expectedAlade[i],
      'ALADE EMMANUEL Param ${i + 1}',
    );
  }

  // 5. Verify Saturday School direct average (TITE JOHN -> 149.0 total, 14.9 avg)
  final titeSat = kSeedTeachers.firstWhere((t) => t.id == 'sat_tite_john');
  final titeSatResult = ScoringEngine.computeTeacherAppraisal(
    teacher: titeSat,
    allSubmissions: submissions,
    config: config,
  );
  expectClose(titeSatResult.finalTotal, 149.0, 'TITE JOHN Saturday Total');
  expectClose(titeSatResult.finalAverage, 14.9, 'TITE JOHN Saturday Avg');

  // 6. Verify Absent exclusion: adding an ABSENT submission does NOT alter IDAH ESTHER's average
  final withAbsent = [
    ...submissions,
    AssessmentSubmission.fromParameterTotals(
      id: 'absent_test',
      teacherId: 'np_idah_esther',
      officerName: 'GIFT',
      category: AssessmentCategory.nurseryPrimary,
      weekNumber: 4,
      cycleNumber: 1,
      dayOfWeek: 'Thursday',
      date: DateTime(2026, 10, 1),
      isAbsent: true,
      parameterTotals: List<double>.filled(10, 0.0),
    ),
  ];
  final idahWithAbsent = ScoringEngine.computeTeacherAppraisal(
    teacher: idah,
    allSubmissions: withAbsent,
    config: config,
  );
  expectClose(
    idahWithAbsent.finalTotal,
    idahResult.finalTotal,
    'Absent Exclusion Total Unchanged',
  );
  if (idahWithAbsent.totalAbsences != 1) {
    throw StateError('Expected totalAbsences == 1');
  }
  print('PASS [Absent Exclusion]: totalAbsences=1, averages preserved');

  // 7. Verify Department Report sorting & CSV export
  final nurReports = ScoringEngine.computeDepartmentReports(
    category: AssessmentCategory.nurseryPrimary,
    teachers: kSeedTeachers,
    submissions: submissions,
    config: config,
  );
  if (nurReports.length != 5) {
    throw StateError('Expected 5 Nursery/Primary departments, got ${nurReports.length}');
  }
  final csv = ScoringEngine.exportDepartmentReportCsv(
    report: nurReports.first,
    config: config,
  );
  if (!csv.contains('DEPARTMENT AVERAGE') || !csv.contains('APP-2')) {
    throw StateError('CSV export missing expected headers or summary row');
  }
  print('PASS [Department Reports & CSV]: ${nurReports.length} NUR-PRI departments verified');
  print('\nALL EXCEL PARITY & SCORING CHECKS PASSED!');
}
