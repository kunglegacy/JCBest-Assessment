import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/compliance_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/services/allocation_engine.dart';
import 'package:jc_appraisal_app/services/analytics_engine.dart';
import 'package:jc_appraisal_app/services/media_compression_service.dart';
import 'package:jc_appraisal_app/state/appraisal_store.dart';

void main() {
  group('DeviceBiometricSettings', () {
    test('alwaysOpen never requires unlock', () {
      const s = DeviceBiometricSettings(
        onboarded: true,
        enabled: false,
        lockMode: BiometricLockMode.alwaysOpen,
      );
      expect(s.requiresBiometricUnlockNow(), isFalse);
    });

    test('alwaysLock always requires unlock when enabled', () {
      final s = DeviceBiometricSettings(
        onboarded: true,
        enabled: true,
        lockMode: BiometricLockMode.alwaysLock,
        lastUnlockedAt: DateTime.now().toUtc(),
      );
      expect(s.requiresBiometricUnlockNow(), isTrue);
    });

    test('every24Hours unlocks within 24h and locks at >= 24h boundary', () {
      final t0 = DateTime.utc(2026, 12, 5, 8, 0, 0);
      final s = DeviceBiometricSettings(
        onboarded: true,
        enabled: true,
        lockMode: BiometricLockMode.every24Hours,
        lastUnlockedAt: t0,
      );
      expect(
        s.requiresBiometricUnlockNow(now: t0.add(const Duration(hours: 23, minutes: 59))),
        isFalse,
      );
      expect(
        s.requiresBiometricUnlockNow(now: t0.add(const Duration(hours: 24))),
        isTrue,
      );

      final roundTrip = DeviceBiometricSettings.fromJson(s.toJson());
      expect(roundTrip.lockMode, BiometricLockMode.every24Hours);
      expect(roundTrip.enabled, isTrue);
      expect(roundTrip.onboarded, isTrue);
    });
  });

  group('AllocationEngine code reassignment & department-aware split', () {
    UserProfile makeOfficer(String id, String name) => UserProfile(
          id: id,
          email: '$id@jcbest.edu.ng',
          fullName: name,
          role: UserRole.directorate,
          dutyMode: DutyMode.classAssessment,
          status: AccountStatus.active,
          createdAt: DateTime(2026, 9, 1),
        );

    test('assignCodeToOfficer moves code from previous officer on same week/day', () {
      final store = AppraisalStore(offlineTestMode: true);
      final offB = makeOfficer('off-b', 'OFFICER BETA');
      final offD = makeOfficer('off-d', 'OFFICER DELTA');

      final initialSlots = [
        AllocationSlot(
          id: 'slot-b',
          termTitle: store.config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Tuesday',
          scheduledDate: DateTime(2026, 9, 22),
          category: AssessmentCategory.secondary,
          positionLabel: 'CLASSROOM',
          dutyMode: DutyMode.classAssessment,
          officerId: offB.id,
          officerName: offB.fullName,
          department: 'LANGUAGES',
          staffCodes: const ['T101', 'T102'],
        ),
        AllocationSlot(
          id: 'slot-d',
          termTitle: store.config.termTitle,
          weekNumber: 2,
          dayOfWeek: 'Tuesday',
          scheduledDate: DateTime(2026, 9, 22),
          category: AssessmentCategory.secondary,
          positionLabel: 'CLASSROOM',
          dutyMode: DutyMode.classAssessment,
          officerId: offD.id,
          officerName: offD.fullName,
          department: 'SOCIAL SCIENCES',
          staffCodes: const ['T201'],
        ),
      ];

      final updated = AllocationEngine.assignCodeToOfficer(
        slots: initialSlots,
        weekNumber: 2,
        dayOfWeek: 'Tuesday',
        code: 'T101',
        targetOfficer: offD,
        config: store.config,
      );

      final betaSlot = updated.firstWhere((s) => s.officerId == offB.id);
      final deltaSlot = updated.firstWhere((s) => s.officerId == offD.id);
      expect(betaSlot.staffCodes, equals(['T102']));
      expect(deltaSlot.staffCodes, containsAll(['T201', 'T101']));
      expect(deltaSlot.staffCodes.length, 2);
    });

    test('splitSlotAcrossOfficers enforces 1-per-round & Languages -> Social Sciences affinity', () {
      final offA = makeOfficer('off-a', 'OFFICER ALPHA');
      final offSoc = makeOfficer('off-soc', 'OFFICER SOCIAL');
      final offPhy = makeOfficer('off-phy', 'OFFICER PHYSICS');

      final sourceSlot = AllocationSlot(
        id: 'slot-a',
        termTitle: 'FIRST TERM 2026/2027',
        weekNumber: 1,
        dayOfWeek: 'Monday',
        scheduledDate: DateTime(2026, 9, 14),
        category: AssessmentCategory.secondary,
        positionLabel: 'CLASSROOM',
        dutyMode: DutyMode.classAssessment,
        officerId: offA.id,
        officerName: offA.fullName,
        department: 'LANGUAGES',
        staffCodes: const ['ENG1', 'BIO1'],
      );

      final existingSlots = [
        sourceSlot,
        AllocationSlot(
          id: 'slot-soc',
          termTitle: 'FIRST TERM 2026/2027',
          weekNumber: 1,
          dayOfWeek: 'Monday',
          scheduledDate: DateTime(2026, 9, 14),
          category: AssessmentCategory.secondary,
          positionLabel: 'CLASSROOM',
          dutyMode: DutyMode.classAssessment,
          officerId: offSoc.id,
          officerName: offSoc.fullName,
          department: 'SOCIAL SCIENCES',
          staffCodes: const ['SOC9'],
        ),
        AllocationSlot(
          id: 'slot-phy',
          termTitle: 'FIRST TERM 2026/2027',
          weekNumber: 1,
          dayOfWeek: 'Monday',
          scheduledDate: DateTime(2026, 9, 14),
          category: AssessmentCategory.secondary,
          positionLabel: 'CLASSROOM',
          dutyMode: DutyMode.classAssessment,
          officerId: offPhy.id,
          officerName: offPhy.fullName,
          department: 'PHYSICAL SCIENCES',
          staffCodes: const ['PHY9'],
        ),
      ];

      final staffRegistry = [
        const StaffMember(
          id: 's1',
          staffCode: 'ENG1',
          name: 'Teacher English',
          department: 'Academic',
          staffGroup: 'LANGUAGES',
        ),
        const StaffMember(
          id: 's2',
          staffCode: 'BIO1',
          name: 'Teacher Biology',
          department: 'Academic',
          staffGroup: 'LIFE SCIENCES',
        ),
      ];

      final res = AllocationEngine.splitSlotAcrossOfficers(
        slots: existingSlots,
        sourceSlot: sourceSlot,
        eligibleOfficers: [offSoc, offPhy],
        staffRegistry: staffRegistry,
        rng: Random(42),
      );

      // Source slot is unassigned/removed
      expect(res.updatedSlots.any((s) => s.id == sourceSlot.id), isFalse);
      // 1-code-per-round across 2 officers for 2 codes
      expect(res.assignmentsByOfficer[offSoc.fullName]?.length, 1);
      expect(res.assignmentsByOfficer[offPhy.fullName]?.length, 1);
      // Languages -> Social Sciences, Life Sciences -> Physical Sciences
      expect(res.assignmentsByOfficer[offSoc.fullName], equals(['ENG1']));
      expect(res.assignmentsByOfficer[offPhy.fullName], equals(['BIO1']));
    });

    test('compareStaffCodesNaturally orders 1, 2, 3, ..., 10 chronologically', () {
      final codes = ['10', '2', '1', '20', '3', 'T12', 'T2'];
      codes.sort(compareStaffCodesNaturally);
      expect(codes, equals(['1', '2', '3', '10', '20', 'T2', 'T12']));
    });

    test('Control Room vs Class timing stays separated with no limit on Control Room', () {
      final scores = <int, List<double>>{
        for (var i = 0; i < kAssessmentRubric.length; i++)
          i: List<double>.filled(kAssessmentRubric[i].subParameters.length, 3.0),
      };
      final classFast = AssessmentSubmission(
        id: 'c1',
        teacherId: 't1',
        officerName: 'OFFICER ONE',
        category: AssessmentCategory.secondary,
        weekNumber: 1,
        cycleNumber: 1,
        dayOfWeek: 'Monday',
        date: DateTime(2026, 9, 14),
        subScores: scores,
        durationSeconds: 600, // 10m -> under 15m non-compliant
        assessmentContext: 'class_assessment',
      );
      final classTarget = AssessmentSubmission(
        id: 'c2',
        teacherId: 't2',
        officerName: 'OFFICER ONE',
        category: AssessmentCategory.secondary,
        weekNumber: 1,
        cycleNumber: 1,
        dayOfWeek: 'Monday',
        date: DateTime(2026, 9, 14),
        subScores: scores,
        durationSeconds: 1200, // 20m -> onTarget
        assessmentContext: 'class_assessment',
      );
      final ctrlLong = AssessmentSubmission(
        id: 'r1',
        teacherId: 't3',
        officerName: 'OFFICER TWO',
        category: AssessmentCategory.secondary,
        weekNumber: 1,
        cycleNumber: 1,
        dayOfWeek: 'Monday',
        date: DateTime(2026, 9, 14),
        subScores: scores,
        durationSeconds: 5400, // 90m -> Control Room has no max limit
        assessmentContext: 'control_room',
      );

      expect(classFast.durationCompliance, DurationCompliance.underMin);
      expect(classTarget.durationCompliance, DurationCompliance.onTarget);
      expect(ctrlLong.durationCompliance, DurationCompliance.onTarget);

      final report = AnalyticsEngine.computeAdminAnalytics(
        staffRegistry: const [],
        profiles: const [],
        allocations: const [],
        submissions: [classFast, classTarget, ctrlLong],
        drafts: const [],
        config: const AppraisalConfig(),
      );

      expect(report.classAssessmentsCount, 2);
      expect(report.classAverageDurationSeconds, 900); // (600 + 1200) / 2
      expect(report.controlRoomAssessmentsCount, 1);
      expect(report.controlRoomAverageDurationSeconds, 5400);
      expect(report.underMinCount, 1);
      expect(report.onTargetCount, 1);
      expect(report.overMaxCount, 0);
    });

    test('MediaCompressionService compresses large camera photo (~80%+) & ComplianceReport maps exact columns', () async {
      // Simulate a realistic 2400x1800 multi-detail high-quality camera JPEG (~400KB+ synthetic / real photos 3MB+)
      final rawCanvas = img.Image(width: 2400, height: 1800);
      final rng = Random(7);
      for (var y = 0; y < rawCanvas.height; y += 2) {
        for (var x = 0; x < rawCanvas.width; x += 2) {
          rawCanvas.setPixelRgb(
            x,
            y,
            (x + rng.nextInt(90)) % 255,
            (y + rng.nextInt(90)) % 255,
            ((x ^ y) + rng.nextInt(90)) % 255,
          );
        }
      }
      final rawJpg = Uint8List.fromList(img.encodeJpg(rawCanvas, quality: 96));

      final compressed = await MediaCompressionService.compressImageBytes(
        rawJpg,
        fileName: 'class_evidence.png',
      );
      expect(compressed.mediaType, 'image');
      expect(compressed.contentType, 'image/jpeg');
      expect(compressed.fileName, 'class_evidence.jpg');
      expect(compressed.compressedBytes, lessThan(compressed.originalBytes));
      expect(compressed.savedPercentage, greaterThan(70.0));

      final report = ComplianceReport(
        id: 'rep-1',
        reportNumber: 'CMP-20261205-00001',
        reporterName: 'CHIAMAKA',
        reporterRole: 'Directorate Officer',
        incidentDate: DateTime(2026, 12, 5),
        weekNumber: 12,
        term: 'FIRST TERM 2026/2027',
        exception: 'Late to Class',
        effect: 'Learning Time Lost',
        severity: 'HIGH',
        category: 'ATTENDANCE',
        division: 'Academic',
        violationLevel: 3,
        staffName: 'IDAH ESTHER',
        staffCode: '343',
        className: 'JSS 2A',
        subject: 'MATHEMATICS',
        evidenceUrl: 'https://f000.backblazeb2.com/file/jcbest/test.jpg',
        evidenceType: 'image',
        evidenceUrls: const ['https://f000.backblazeb2.com/file/jcbest/test.jpg'],
        evidenceTypes: const ['image'],
      );
      final db = report.toDbInsertJson();
      expect(db['report_number'], 'CMP-20261205-00001');
      expect(db['staff_name'], 'IDAH ESTHER');
      expect(db['staff_code'], '343');
      expect(db['class_name'], 'JSS 2A');
      expect(db['subject'], 'MATHEMATICS');
      expect(db['exception'], 'Late to Class');
      expect(db['effect'], 'Learning Time Lost');
      expect(db['status'], 'OPEN');
      expect(db['review_status'], 'UNSEEN');
      expect(db['is_seen'], isFalse);
      expect(db['violation_level'], 3);
    });

    test('Highest and Lowest rankings never overlap even with 1 or 2 teachers', () {
      Map<int, List<double>> uniformScores(double v) => {
            for (var i = 0; i < kAssessmentRubric.length; i++)
              i: List<double>.filled(
                kAssessmentRubric[i].subParameters.length,
                v,
              ),
          };

      final t1 = AssessmentSubmission(
        id: 'sub-1',
        teacherId: 't-high',
        teacherCode: '343',
        enteredTeacherName: 'NELSON UGBOJA',
        matchedTeacherName: 'NELSON UGBOJA',
        officerName: 'GIFT ATADO',
        category: AssessmentCategory.nurseryPrimary,
        weekNumber: 1,
        cycleNumber: 1,
        dayOfWeek: 'Monday',
        date: DateTime(2026, 9, 14),
        subScores: uniformScores(3.5),
      );
      final t2 = AssessmentSubmission(
        id: 'sub-2',
        teacherId: 't-low',
        teacherCode: '101',
        enteredTeacherName: 'LOWER TEACHER',
        matchedTeacherName: 'LOWER TEACHER',
        officerName: 'GIFT ATADO',
        category: AssessmentCategory.nurseryPrimary,
        weekNumber: 1,
        cycleNumber: 1,
        dayOfWeek: 'Monday',
        date: DateTime(2026, 9, 14),
        subScores: uniformScores(1.5),
      );

      // With 1 teacher: only in Highest, NEVER in Lowest
      final singleAdmin = AnalyticsEngine.computeAdminAnalytics(
        staffRegistry: const [],
        profiles: const [],
        allocations: const [],
        submissions: [t1],
        drafts: const [],
        config: const AppraisalConfig(),
      );
      expect(singleAdmin.top10Overall.length, 1);
      expect(singleAdmin.lowestOverall, isEmpty);

      final singlePersonal = AnalyticsEngine.computeDirectoratePersonalAnalytics(
        staffRegistry: const [],
        mySubmissions: [t1],
        offlineDraftsCount: 0,
        config: const AppraisalConfig(),
      );
      expect(singlePersonal.top5Highest.length, 1);
      expect(singlePersonal.top4Lowest, isEmpty);

      // With 2 teachers: Top gets highest (#1), Lowest gets lower (#2), zero overlap
      final twoAdmin = AnalyticsEngine.computeAdminAnalytics(
        staffRegistry: const [],
        profiles: const [],
        allocations: const [],
        submissions: [t1, t2],
        drafts: const [],
        config: const AppraisalConfig(),
      );
      expect(twoAdmin.top10Overall.map((e) => e.teacher.code), equals(['343']));
      expect(twoAdmin.lowestOverall.map((e) => e.teacher.code), equals(['101']));
    });

    test('UserProfile.hasSecretQuestion requires both question and answer', () {
      final emptyProfile = UserProfile(
        id: 'u1',
        email: 'a@jc.edu',
        fullName: 'A',
        role: UserRole.directorate,
        dutyMode: DutyMode.classAssessment,
        status: AccountStatus.active,
        createdAt: DateTime(2026),
      );
      expect(emptyProfile.hasSecretQuestion, isFalse);

      final configured = emptyProfile.copyWith(
        secretQuestion: 'Favorite animal?',
        secretAnswer: 'Eagle',
      );
      expect(configured.hasSecretQuestion, isTrue);
      expect(
        UserProfile.fromJson(configured.toJson()).secretQuestion,
        'Favorite animal?',
      );
      expect(
        UserProfile.fromJson(configured.toJson()).secretAnswer,
        'Eagle',
      );
    });

    test('Academic department deduplication, division filtering, and true average overview', () async {
      final uniform3 = <int, List<double>>{
        for (var i = 0; i < kAssessmentRubric.length; i++)
          i: List<double>.filled(kAssessmentRubric[i].subParameters.length, 3.0),
      };
      final store = AppraisalStore(offlineTestMode: true)
        ..seedTestSession(
          user: UserProfile(
            id: 'admin-1',
            email: 'admin@jcbest.edu.ng',
            fullName: 'ADMIN',
            role: UserRole.superAdmin,
            dutyMode: DutyMode.controlRoom,
            status: AccountStatus.active,
            isOwner: true,
            createdAt: DateTime(2026, 9, 1),
          ),
          staff: const [
            StaffMember(
              id: 'u-phys-1',
              staffCode: '6',
              name: 'Ayogu Eze',
              department: 'Academic',
              staffGroup: 'Physical Sciences',
              schoolSection: 'NURSERY_KG',
            ),
            StaffMember(
              id: 'u-lang-1',
              staffCode: '7',
              name: 'Okoye Patience',
              department: 'Academic',
              staffGroup: 'Languages',
              schoolSection: 'SENIOR_PRIMARY',
            ),
            StaffMember(
              id: 'u-transport-1',
              staffCode: 'T-01',
              name: 'Driver One',
              department: 'Operation',
              staffGroup: 'Transport',
              schoolSection: 'SENIOR_PRIMARY',
            ),
            StaffMember(
              id: 'u-cds-1',
              staffCode: 'C-01',
              name: 'CDS Officer',
              department: 'CDS',
              staffGroup: 'General',
              schoolSection: 'SENIOR_PRIMARY',
            ),
          ],
          submissions: [
            // Submission saved with 'staff_' prefix and mixed-case 'Physical Sciences'
            // (historically caused duplicate 'PHYSICAL SCIENCES' & 'Physical Sciences' tabs!)
            AssessmentSubmission(
              id: 'sub-dup-test',
              teacherId: 'staff_u-phys-1',
              canonicalTeacherKey: 'staff_u-phys-1',
              staffId: 'u-phys-1',
              teacherCode: '6',
              enteredTeacherName: 'AYOGU EZE',
              matchedTeacherName: 'AYOGU EZE',
              department: 'Physical Sciences',
              officerId: 'off-1',
              officerName: 'IFEANYI',
              category: AssessmentCategory.nurseryPrimary,
              weekNumber: 1,
              cycleNumber: 1,
              dayOfWeek: 'Monday',
              date: DateTime(2026, 9, 14),
              subScores: uniform3,
            ),
          ],
        );

      final npReports = store.reportsForCategory(AssessmentCategory.nurseryPrimary);
      final deptNames = npReports.map((r) => r.departmentName).toList();
      expect(deptNames, contains('PHYSICAL SCIENCES'));
      expect(deptNames, contains('LANGUAGES'));
      expect(
        deptNames.where((d) => d.toUpperCase() == 'PHYSICAL SCIENCES').length,
        equals(1),
        reason: 'Physical Sciences must never appear twice with different casing',
      );
      expect(deptNames.any((d) => d.toUpperCase().contains('TRANSPORT')), isFalse);
      expect(deptNames.any((d) => d.toUpperCase().contains('CDS')), isFalse);
      expect(deptNames.any((d) => d.toUpperCase().contains('OPERATION')), isFalse);

      // Assessed submission must attach cleanly to the canonical staff profile (not Pending!)
      final physReport = npReports.firstWhere(
        (r) => r.departmentName == 'PHYSICAL SCIENCES',
      );
      expect(physReport.rankedTeachers.length, equals(1));
      expect(physReport.rankedTeachers.first.hasScores, isTrue);

      // Analysis Top 5 by Department only includes academic departments
      final analytics = store.computeAdminAnalytics();
      expect(
        analytics.top5ByDepartment.keys.toList(),
        equals(['PHYSICAL SCIENCES']),
      );

      // Appraisal Overview averageScoreForCategory must return Average (~2.0..4.0), NOT Total (~20+)
      final overviewAvg =
          store.averageScoreForCategory(AssessmentCategory.nurseryPrimary);
      expect(overviewAvg, greaterThan(0));
      expect(overviewAvg, lessThan(5.0));
      expect(
        overviewAvg,
        closeTo(physReport.rankedTeachers.first.finalAverage, 0.001),
      );
    });
  });
}
