import 'dart:typed_data';
import 'package:excel/excel.dart';
import 'package:jc_appraisal_app/data/school_roster.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/services/allocation_engine.dart';
import 'package:jc_appraisal_app/services/allocation_excel_service.dart';
import 'package:jc_appraisal_app/services/analytics_engine.dart';
import 'package:jc_appraisal_app/services/appraisal_excel_service.dart';
import 'package:jc_appraisal_app/services/date_guardrail.dart';
import 'package:jc_appraisal_app/services/scoring_engine.dart';
import 'package:jc_appraisal_app/services/teacher_identity_matcher.dart';

void _expect(bool condition, String label, [String detail = '']) {
  if (!condition) {
    throw AssertionError('FAIL [$label]: $detail');
  }
  print('PASS [$label]${detail.isNotEmpty ? ': $detail' : ''}');
}

List<UserProfile> _buildOfficers(int count) {
  return [
    UserProfile(
      id: 'admin-0',
      email: 'ifeanyiof360@gmail.com',
      fullName: 'HEAD OF ASSESSMENT',
      role: UserRole.superAdmin,
      dutyMode: DutyMode.controlRoom,
      status: AccountStatus.active,
      isOwner: true,
      createdAt: DateTime(2026, 9, 1),
    ),
    UserProfile(
      id: 'dir-suspended',
      email: 'suspended@jcbest.edu.ng',
      fullName: 'SUSPENDED OFFICER',
      role: UserRole.directorate,
      dutyMode: DutyMode.classAssessment,
      status: AccountStatus.suspended,
      createdAt: DateTime(2026, 9, 1),
    ),
    for (var i = 0; i < count; i++)
      UserProfile(
        id: 'dir-$i',
        email: 'officer$i@jcbest.edu.ng',
        fullName: 'OFFICER_${i + 1}',
        role: UserRole.directorate,
        dutyMode: i.isEven ? DutyMode.controlRoom : DutyMode.classAssessment,
        status: AccountStatus.active,
        createdAt: DateTime(2026, 9, 1),
      ),
  ];
}

void main() {
  const config = AppraisalConfig();

  // 1. Fresh canonical roster starts empty with zero demo data
  final emptyTeachers = AnalyticsEngine.buildCanonicalTeachers(
    staffRegistry: const [],
    submissions: const [],
  );
  _expect(
    emptyTeachers.isEmpty,
    'Zero Demo Data on Fresh Canonical Roster',
  );

  // 2. AI Fuzzy Name Matcher verification
  final staffList = [
    const StaffMember(
      id: 'st_osakwe',
      staffCode: 'SEC-07',
      name: 'OSAKWE MATHIAS CHUKWUMA',
      department: 'Academic',
      staffGroup: 'PHYSICAL SCIENCES DEPARTMENT; UK COLLEGE',
      subjects: 'Mathematics',
    ),
    const StaffMember(
      id: 'st_dorathy',
      staffCode: 'PRI-02',
      name: 'DORATHY UGUGE',
      department: 'Academic',
      staffGroup: 'LANGUAGES DEPARTMENT; UK PRIMARY',
      subjects: 'Comprehension',
    ),
    const StaffMember(
      id: 'st_philemon',
      staffCode: 'SEC-16',
      name: 'PHILEMON DARSHAKA',
      department: 'Academic',
      staffGroup: 'PHYSICAL SCIENCES DEPARTMENT; UK COLLEGE',
      subjects: 'Physics',
    ),
    const StaffMember(
      id: 'st_shedrack',
      staffCode: 'PRI-15',
      name: 'SHEDRACK ONYEKE',
      department: 'Academic',
      staffGroup: 'SCIENCE DEPARTMENT; UK PRIMARY',
      subjects: 'BST (Biology)',
    ),
  ];

  final mReversed = TeacherIdentityMatcher.resolveIdentity(
    enteredName: 'Uguge Dorathy',
    staffRegistry: staffList,
    existingSubmissions: const [],
  );
  final mSubset = TeacherIdentityMatcher.resolveIdentity(
    enteredName: 'Chukwuma Osakwe',
    staffRegistry: staffList,
    existingSubmissions: const [],
  );
  final mTypo = TeacherIdentityMatcher.resolveIdentity(
    enteredName: 'Osakwe Mathais',
    staffRegistry: staffList,
    existingSubmissions: const [],
  );
  final mPhonetic1 = TeacherIdentityMatcher.resolveIdentity(
    enteredName: 'Philimon Darshaka',
    staffRegistry: staffList,
    existingSubmissions: const [],
  );
  final mPhonetic2 = TeacherIdentityMatcher.resolveIdentity(
    enteredName: 'Shedrach Onyeke',
    staffRegistry: staffList,
    existingSubmissions: const [],
  );
  _expect(
    mReversed.staffId == 'st_dorathy' &&
        mSubset.staffId == 'st_osakwe' &&
        mTypo.staffId == 'st_osakwe' &&
        mPhonetic1.staffId == 'st_philemon' &&
        mPhonetic2.staffId == 'st_shedrack',
    'AI Fuzzy & Phonetic Name Matching (1/2/3 names & typos)',
  );

  // 3. 9-Week Allocation Engine Rules (works both with staff pool and empty pool)
  final slots8 = AllocationEngine.generateNineWeekPlan(
    officers: _buildOfficers(8),
    teachers: kSeedTeachers,
    config: config,
  );
  final slotsEmptyPool = AllocationEngine.generateNineWeekPlan(
    officers: _buildOfficers(4),
    teachers: const [],
    config: config,
  );
  _expect(
    slots8.map((s) => s.weekNumber).toSet().length == 9 &&
        slotsEmptyPool.map((s) => s.weekNumber).toSet().length == 9,
    '9-Week Coverage (Weeks 1-9)',
    '${slots8.length} slots (roster), ${slotsEmptyPool.length} slots (code pool)',
  );
  _expect(
    !slots8.any((s) => s.officerName == 'SUSPENDED OFFICER') &&
        !slots8.any((s) => s.officerName == 'HEAD OF ASSESSMENT'),
    'Active Directorate Filter',
  );

  final weekday8 = slots8
      .where(
        (s) =>
            s.category == AssessmentCategory.nurseryPrimary ||
            s.category == AssessmentCategory.secondary,
      )
      .toList();
  final allQuotasValid = weekday8.every(
    (s) => s.dutyMode == DutyMode.controlRoom
        ? (s.staffCodes.length >= 7 && s.staffCodes.length <= 8)
        : (s.staffCodes.length >= 5 && s.staffCodes.length <= 6),
  );
  _expect(allQuotasValid, 'All Weekday Quotas (CR 7-8, Class 5-6)');

  // 4. Role-Split Analytics (Admin Top 10 / Top 5 Dept vs Directorate Top 5 High / Top 4 Low)
  final officers2 = _buildOfficers(2);
  final officer1 = officers2[2];
  final liveSubs = [
    AssessmentSubmission.fromParameterTotals(
      id: 'live_1',
      teacherId: 'st_osakwe',
      canonicalTeacherKey: 'st_osakwe',
      staffId: 'st_osakwe',
      teacherCode: 'SEC-07',
      enteredTeacherName: 'Osakwe Mathais',
      matchedTeacherName: 'OSAKWE MATHIAS CHUKWUMA',
      department: 'PHYSICAL SCIENCES DEPARTMENT; UK COLLEGE',
      officerId: officer1.id,
      officerName: officer1.fullName,
      category: AssessmentCategory.secondary,
      weekNumber: 1,
      cycleNumber: 1,
      dayOfWeek: 'Monday',
      date: DateTime(2026, 9, 14),
      parameterTotals: const [18, 18, 18, 18, 18, 18, 18, 14, 18, 18],
    ),
    AssessmentSubmission.fromParameterTotals(
      id: 'live_2',
      teacherId: 'st_dorathy',
      canonicalTeacherKey: 'st_dorathy',
      staffId: 'st_dorathy',
      teacherCode: 'PRI-02',
      enteredTeacherName: 'Uguge Dorathy',
      matchedTeacherName: 'DORATHY UGUGE',
      department: 'LANGUAGES DEPARTMENT; UK PRIMARY',
      officerId: officer1.id,
      officerName: officer1.fullName,
      category: AssessmentCategory.nurseryPrimary,
      weekNumber: 1,
      cycleNumber: 1,
      dayOfWeek: 'Tuesday',
      date: DateTime(2026, 9, 15),
      parameterTotals: const [12, 12, 12, 12, 12, 12, 12, 10, 12, 12],
    ),
  ];
  final adminAnalytics = AnalyticsEngine.computeAdminAnalytics(
    staffRegistry: staffList,
    profiles: officers2,
    allocations: const [],
    submissions: liveSubs,
    drafts: const [],
    config: config,
    weekNumber: 1,
  );
  _expect(
    adminAnalytics.totalAssessments == 2 &&
        adminAnalytics.top10Overall.length == 2 &&
        adminAnalytics.top5ByDepartment.length == 2,
    'Admin Executive Analytics (Top 10 Overall & Top 5 by Dept)',
  );

  final personal = AnalyticsEngine.computeDirectoratePersonalAnalytics(
    staffRegistry: staffList,
    mySubmissions: liveSubs,
    offlineDraftsCount: 0,
    config: config,
  );
  _expect(
    personal.completedTotal == 2 &&
        personal.top5Highest.length == 2 &&
        personal.top4Lowest.length == 2 &&
        personal.top5Highest.first.teacher.id == 'st_osakwe' &&
        personal.top4Lowest.first.teacher.id == 'st_dorathy',
    'Directorate Personal Analytics (Top 5 Highest & Top 4 Lowest)',
  );

  // 5. Excel Allocation Round-Trip + Single-Dept Excel Export + All 5 Appraisal Exports
  final officers3 = _buildOfficers(3)
      .where((o) => o.role == UserRole.directorate && o.isActive)
      .toList();
  final gen3 = AllocationEngine.generateNineWeekPlan(
    officers: officers3,
    teachers: kSeedTeachers,
    config: config,
  );
  final allocBytes = AllocationExcelService.exportAllocationsWorkbook(
    slots: gen3,
    teachers: kSeedTeachers,
    config: config,
  );
  final wb = Excel.decodeBytes(allocBytes);
  final sched = wb.sheets['WEEKDAY SCHEDULE']!;
  sched.cell(CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: 3)).value =
      TextCellValue('OFFICER_2');
  sched.cell(CellIndex.indexByColumnRow(columnIndex: 9, rowIndex: 3)).value =
      TextCellValue('PRI-01, PRI-02, SEC-01');
  final editedBytes = Uint8List.fromList(wb.save()!);
  final diff = AllocationExcelService.parseAndDiffAllocationsWorkbook(
    bytes: editedBytes,
    existingSlots: gen3,
    profiles: officers3,
    teachers: kSeedTeachers,
    config: config,
  );
  _expect(
    !diff.hasErrors &&
        diff.modifiedCount == 1 &&
        diff.parsedSlots.length == gen3.length,
    'Allocation Excel Round-Trip & Diff',
  );

  final subs = buildSeedSubmissions();
  final deptRep = ScoringEngine.computeDepartmentReports(
    category: AssessmentCategory.nurseryPrimary,
    teachers: kSeedTeachers,
    submissions: subs,
    config: config,
  ).first;
  final singleDeptWb = Excel.decodeBytes(
    AppraisalExcelService.exportSingleDepartmentWorkbook(
      report: deptRep,
      config: config,
    ),
  );
  final mWb = Excel.decodeBytes(AppraisalExcelService.exportMasterAppraisalWorkbook(
    teachers: kSeedTeachers,
    submissions: subs,
    config: config,
  ));
  _expect(
    singleDeptWb.sheets.isNotEmpty &&
        mWb.sheets.containsKey('10 PARAMETERS') &&
        mWb.sheets.containsKey('NURSERY-PRIMARY SCHOOL AVERAGE'),
    'Real .xlsx Department & Master Appraisal Exports',
  );

  // 6. Future-Date & 0.0-4.0 Mark Guardrails
  final now = DateTime(2026, 10, 20, 12, 0);
  _expect(
    DateGuardrail.isFutureDate(DateTime(2026, 10, 21), now: now) &&
        !DateGuardrail.isFutureDate(DateTime(2026, 10, 20), now: now) &&
        DateGuardrail.validateSubScoreInput('4.0') == null &&
        DateGuardrail.validateSubScoreInput('4.1') != null,
    'Future-Date & 0.0-4.0 Mark Guardrails',
  );

  // 7. Assessment Duration Recording (15-30m compliance), Week 1 anchor & Lowest Teachers
  final subShort = AssessmentSubmission(
    id: 'dur-1',
    teacherId: 't1',
    officerName: 'OFFICER_1',
    category: AssessmentCategory.nurseryPrimary,
    weekNumber: 1,
    cycleNumber: 1,
    dayOfWeek: 'Monday',
    date: now,
    subScores: const {0: [3.0, 3.0, 3.0, 3.0, 3.0]},
    durationSeconds: 10 * 60,
  );
  final subOk = AssessmentSubmission(
    id: 'dur-2',
    teacherId: 't2',
    officerName: 'OFFICER_1',
    category: AssessmentCategory.nurseryPrimary,
    weekNumber: 1,
    cycleNumber: 1,
    dayOfWeek: 'Monday',
    date: now,
    subScores: const {0: [3.0, 3.0, 3.0, 3.0, 3.0]},
    durationSeconds: 22 * 60,
  );
  final subOver = AssessmentSubmission(
    id: 'dur-3',
    teacherId: 't3',
    officerName: 'OFFICER_1',
    category: AssessmentCategory.nurseryPrimary,
    weekNumber: 1,
    cycleNumber: 1,
    dayOfWeek: 'Monday',
    date: now,
    subScores: const {0: [3.0, 3.0, 3.0, 3.0, 3.0]},
    durationSeconds: 35 * 60,
  );
  _expect(
    subShort.durationCompliance == DurationCompliance.underMin &&
        subOk.durationCompliance == DurationCompliance.onTarget &&
        subOver.durationCompliance == DurationCompliance.overMax &&
        config.weekForDate(config.termStartDate) == 1 &&
        config.weekForDate(config.termStartDate.add(const Duration(days: 7))) == 2,
    'Assessment Timing Compliance (15-30m) & Week 1 Term Anchor',
  );

  final fullReport = AnalyticsEngine.computeAdminAnalytics(
    staffRegistry: staffList,
    profiles: officers2,
    allocations: const [],
    submissions: subs,
    drafts: const [],
    config: config,
  );
  _expect(
    fullReport.lowestOverall.isNotEmpty &&
        fullReport.top10Overall.first.finalAverage >=
            fullReport.lowestOverall.first.finalAverage,
    'Admin Lowest Scoring Teachers Analytics',
  );

  print('\nALL PRODUCTION OVERHAUL CHECKS PASSED!');
}
