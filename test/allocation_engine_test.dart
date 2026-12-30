import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/data/school_roster.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/screens/admin_teachers_screen.dart';
import 'package:jc_appraisal_app/services/allocation_engine.dart';
import 'package:jc_appraisal_app/services/allocation_excel_service.dart';
import 'package:jc_appraisal_app/services/ooxml_template_engine.dart';
import 'package:xml/xml.dart';

List<UserProfile> _buildOfficers(
  int count, {
  int residentCount = 10,
  bool adminIsLeadership = true,
}) {
  return [
    UserProfile(
      id: 'admin-0',
      email: 'head@jcbest.edu.ng',
      fullName: 'HEAD OF ASSESSMENT',
      role: UserRole.admin,
      dutyMode: DutyMode.controlRoom,
      status: AccountStatus.active,
      isResident: true,
      isLeadership: adminIsLeadership,
      createdAt: DateTime(2026, 9, 1),
    ),
    UserProfile(
      id: 'dir-suspended',
      email: 'suspended@jcbest.edu.ng',
      fullName: 'SUSPENDED OFFICER',
      role: UserRole.directorate,
      dutyMode: DutyMode.classAssessment,
      status: AccountStatus.suspended,
      isResident: true,
      createdAt: DateTime(2026, 9, 1),
    ),
    for (var i = 0; i < count; i++)
      UserProfile(
        id: 'dir-$i',
        email: 'officer$i@jcbest.edu.ng',
        fullName: 'OFFICER_${(i + 1).toString().padLeft(2, '0')}',
        role: UserRole.directorate,
        dutyMode: i.isEven ? DutyMode.controlRoom : DutyMode.classAssessment,
        status: AccountStatus.active,
        isResident: i < residentCount,
        isLeadership: false,
        createdAt: DateTime(2026, 9, 1),
      ),
  ];
}

void main() {
  const config = AppraisalConfig(totalWeeks: 9);

  test('1. Leadership Exclusion: toggling isLeadership=true on Admin & Officer removes them from Weekday, Saturday, Night, ledgers, and Excel dropdowns', () async {
    final baseOfficers = _buildOfficers(12, residentCount: 6, adminIsLeadership: true);
    // Mark OFFICER_01 as Leadership too
    final officers = [
      for (final o in baseOfficers)
        if (o.fullName == 'OFFICER_01') o.copyWith(isLeadership: true) else o,
    ];

    final result = AllocationEngine.generateTermPlan(
      profiles: officers,
      teachers: kSeedTeachers,
      appConfig: config,
    );

    final allNames = result.allSlots.map((s) => s.officerName.toUpperCase()).toSet();
    expect(allNames.contains('HEAD OF ASSESSMENT'), isFalse);
    expect(allNames.contains('OFFICER_01'), isFalse);
    expect(allNames.contains('SUSPENDED OFFICER'), isFalse);
    expect(result.effortSummaryByOfficer.values.any((l) => l.officerName == 'OFFICER_01'), isFalse);
    expect(result.effortSummaryByOfficer.values.any((l) => l.officerName == 'HEAD OF ASSESSMENT'), isFalse);
    // 12 - 1 leadership = 11 active assessing officers -> 11 weekday rows/day
    expect(result.buckets.length, equals(11));

    // Export to Excel and verify Leadership officers are excluded from _METADATA_LISTS dropdowns
    final tplBytes = File('lib/TEMPLATE/JCBest_General_Allocations_Template.xlsx').readAsBytesSync();
    final excelBytes = await AllocationExcelService.exportAllocationsWorkbook(
      slots: result.allSlots,
      teachers: kSeedTeachers,
      config: config,
      officers: officers,
      templateBytes: tplBytes,
    );
    final reader = OoxmlWorkbookReader.fromBytes(excelBytes);
    final metaValues = reader.sheets['_METADATA_LISTS']!.cells.values
        .map((c) => c.text.trim().toUpperCase())
        .toSet();
    expect(metaValues.contains('HEAD OF ASSESSMENT'), isFalse);
    expect(metaValues.contains('OFFICER_01'), isFalse);
    expect(metaValues.contains('OFFICER_02'), isTrue);

    // Toggling Admin to isLeadership = false includes them in the assessing pool cleanly
    final withActiveAdmin = _buildOfficers(10, residentCount: 5, adminIsLeadership: false);
    final resAdminActive = AllocationEngine.generateTermPlan(
      profiles: withActiveAdmin,
      teachers: kSeedTeachers,
      appConfig: config,
    );
    expect(resAdminActive.buckets.length, equals(11));
    expect(
      resAdminActive.allSlots.any((s) => s.officerName == 'HEAD OF ASSESSMENT'),
      isTrue,
    );
  });

  test('2. Secondary Control Room & Canonical Order: 80+ Secondary & <10 Primary/Nursery still generates SNR SEC. CONT.ROOM, JNR SEC CONT.ROOM, and CLASSROOM (SEC) with zero duplicates or ops codes', () {
    final officers = _buildOfficers(11, residentCount: 5);
    final teachers = <TeacherProfile>[
      // 3 Nursery, 5 Primary
      for (var i = 1; i <= 3; i++)
        TeacherProfile(
          id: 'nur-$i',
          code: 'NUR-0$i',
          name: 'NUR TEACHER $i',
          category: AssessmentCategory.nurseryPrimary,
          department: 'NURSERY DEPARTMENT',
        ),
      for (var i = 1; i <= 5; i++)
        TeacherProfile(
          id: 'pri-$i',
          code: 'PRI-0$i',
          name: 'PRI TEACHER $i',
          category: AssessmentCategory.nurseryPrimary,
          department: 'PRIMARY DEPARTMENT',
        ),
      // 84 Secondary teachers (including duplicate code '7' to verify dedup)
      for (var i = 1; i <= 84; i++)
        TeacherProfile(
          id: 'sec-$i',
          code: '$i',
          name: 'SEC TEACHER $i',
          category: AssessmentCategory.secondary,
          department: i % 2 == 0 ? 'PHYSICAL SCIENCES' : 'SOCIAL SCIENCES',
        ),
      const TeacherProfile(
        id: 'sec-dup-7',
        code: '7',
        name: 'DUPLICATE CODE 7',
        category: AssessmentCategory.secondary,
        department: 'PHYSICAL SCIENCES',
      ),
      // Non-teaching operational staff (must be excluded!)
      const TeacherProfile(
        id: 'op-1',
        code: 'JCB-O-001',
        name: 'TRANSPORT UNIT',
        category: AssessmentCategory.secondary,
        department: 'TRANSPORT',
      ),
      const TeacherProfile(
        id: 'op-2',
        code: 'SEC-OP-2',
        name: 'SECURITY GATE',
        category: AssessmentCategory.secondary,
        department: 'SECURITY',
      ),
      const TeacherProfile(
        id: 'op-3',
        code: 'MND-01',
        name: 'HOSTEL MINDERS',
        category: AssessmentCategory.secondary,
        department: 'MINDERS',
      ),
    ];

    final result = AllocationEngine.generateTermPlan(
      profiles: officers,
      teachers: teachers,
      appConfig: config,
    );

    final labels = result.buckets.map((b) => b.positionLabel).toList();
    expect(result.buckets.length, equals(11));
    expect(labels, contains('SNR SEC. CONT.ROOM'));
    expect(labels, contains('JNR SEC CONT.ROOM'));
    expect(labels, contains('CLASSROOM (SEC)'));

    // Verify canonical top-to-bottom ordering
    int rankOf(String label) {
      if (label.contains('NUR')) return 0;
      if (label.contains('PRIMARY CONT')) return 1;
      if (label.contains('PRI/SEC')) return 2;
      if (label.contains('(PRI)')) return 3;
      if (label.contains('SNR SEC')) return 4;
      if (label.contains('JNR SEC')) return 5;
      return 6;
    }

    for (var i = 1; i < labels.length; i++) {
      expect(
        rankOf(labels[i]),
        greaterThanOrEqualTo(rankOf(labels[i - 1])),
        reason: 'Out-of-order positions: $labels',
      );
    }

    // Control Room absorbs >= Secondary Classroom code count per row (7:5 ratio)
    final snrCtrlCount = result.buckets
        .firstWhere((b) => b.positionLabel == 'SNR SEC. CONT.ROOM')
        .codes
        .length;
    final maxSecClsCount = result.buckets
        .where((b) => b.positionLabel == 'CLASSROOM (SEC)')
        .map((b) => b.codes.length)
        .reduce((a, b) => a > b ? a : b);
    expect(snrCtrlCount, greaterThanOrEqualTo(maxSecClsCount));

    // Zero non-teaching ops codes, zero duplicates, 100% assessable coverage
    final allAssignedCodes = result.buckets.expand((b) => b.codes).toList();
    expect(allAssignedCodes.contains('JCB-O-001'), isFalse);
    expect(allAssignedCodes.contains('SEC-OP-2'), isFalse);
    expect(allAssignedCodes.contains('MND-01'), isFalse);
    expect(allAssignedCodes.toSet().length, equals(allAssignedCodes.length));
    expect(allAssignedCodes.length, equals(3 + 5 + 84));
    expect(result.coverageReport.uncoveredTeacherCodes, isEmpty);
    expect(result.coverageReport.duplicateCodesPerDay, isEmpty);

    // Verify clean diagonal circular shift: every officer appears once/day and shifts cleanly by 1 row/day
    final wk1Mon = result.weekdaySchedule
        .where((s) => s.weekNumber == 1 && s.dayOfWeek == 'Monday')
        .toList();
    final wk1Tue = result.weekdaySchedule
        .where((s) => s.weekNumber == 1 && s.dayOfWeek == 'Tuesday')
        .toList();
    expect(wk1Mon.length, equals(11));
    expect(wk1Tue.length, equals(11));
    for (var r = 0; r < 11; r++) {
      expect(wk1Tue[r].officerName, equals(wk1Mon[(r + 1) % 11].officerName));
    }
  });

  test('3. Night DB-Only, B/G Same-Night Pairing, Custom CBT Day, and Rotating 3-Resident Pool', () async {
    final officers = _buildOfficers(6, residentCount: 3);
    const staffRegistry = [
      StaffMember(
        id: 'n1',
        staffCode: 'T-33B',
        nightCode: '33B',
        name: 'MR 33 BOYS',
        department: 'MALE STUDENT TUTOR',
      ),
      StaffMember(
        id: 'n2',
        staffCode: 'T-33G',
        nightCode: '33G',
        name: 'MRS 33 GIRLS',
        department: 'FEMALE STUDENTS TUTORS',
      ),
      StaffMember(
        id: 'n3',
        staffCode: 'T-23B',
        nightCode: '23B',
        name: 'MR 23 BOYS',
        department: 'MALE STUDENT TUTOR',
      ),
    ];
    final teachers = [
      for (final s in staffRegistry)
        TeacherProfile(
          id: s.id,
          code: s.staffCode,
          name: s.name,
          category: AssessmentCategory.secondary,
          department: s.department,
        ),
    ];

    // Configure CBT strictly on Tuesday (NOT Monday!)
    const tuesdayCbtConfig = AppraisalConfig(
      totalWeeks: 9,
      cbtDays: ['Tuesday'],
      nightStartWeek: 2,
      nightEndWeek: 9,
    );

    final result = AllocationEngine.generateTermPlan(
      profiles: officers,
      teachers: teachers,
      staffRegistry: staffRegistry,
      appConfig: tuesdayCbtConfig,
    );

    expect(result.nightSchedule, isNotEmpty);

    // Zero hardcoded/dummy codes like 1B, 7B, 12B, 14B, NIG-B01
    final allNightCodes = result.nightSchedule.expand((s) => s.staffCodes).toSet();
    expect(allNightCodes.contains('1B'), isFalse);
    expect(allNightCodes.contains('7B'), isFalse);
    expect(allNightCodes.contains('12B'), isFalse);
    expect(allNightCodes.contains('NIG-B01'), isFalse);
    expect(allNightCodes, containsAll(['33B', '33G', '23B', 'C.B.T']));

    // 33B and 33G MUST appear on the EXACT SAME NIGHT (adjacent Boys/Girls rows!)
    final wk2Night =
        result.nightSchedule.where((s) => s.weekNumber == 2).toList();
    final slot33B = wk2Night.firstWhere((s) => s.staffCodes.contains('33B'));
    final slot33G = wk2Night.firstWhere((s) => s.staffCodes.contains('33G'));
    expect(slot33B.positionLabel, equals(slot33G.positionLabel));
    expect(slot33B.officerName, isNot(equals(slot33G.officerName)));

    // C.B.T appears ONLY on Tuesday (TUES), NOT on Monday (MON)!
    for (final s in wk2Night) {
      if (s.positionLabel.contains('(TUES)')) {
        expect(s.staffCodes, contains('C.B.T'));
      } else {
        expect(s.staffCodes.contains('C.B.T'), isFalse);
      }
    }

    // Resident rotation: no officer stuck on the exact same night+wing 3 weeks in a row
    final bySlotKey = <String, List<String>>{};
    for (var w = 2; w <= 9; w++) {
      for (final s in result.nightSchedule.where((n) => n.weekNumber == w)) {
        final key = '${s.positionLabel}|${s.department}';
        bySlotKey.putIfAbsent(key, () => []).add(s.officerName);
      }
    }
    bySlotKey.forEach((key, seq) {
      for (var i = 2; i < seq.length; i++) {
        expect(
          seq[i] == seq[i - 1] && seq[i - 1] == seq[i - 2],
          isFalse,
          reason: 'Officer ${seq[i]} stuck 3 weeks straight on $key: $seq',
        );
      }
    });

    // Empty Night DB -> empty nightSchedule + empty state in Excel (zero dummy codes!)
    final emptyNightRes = AllocationEngine.generateTermPlan(
      profiles: officers,
      teachers: [
        const TeacherProfile(
          id: 'only-day',
          code: 'SEC-01',
          name: 'DAY ONLY',
          category: AssessmentCategory.secondary,
          department: 'PHYSICAL SCIENCES',
        ),
      ],
      appConfig: tuesdayCbtConfig,
    );
    expect(emptyNightRes.nightSchedule, isEmpty);
    expect(
      emptyNightRes.warnings.any((w) => w.contains('No Night assessment codes')),
      isTrue,
    );
    final tplBytes = File('lib/TEMPLATE/JCBest_General_Allocations_Template.xlsx').readAsBytesSync();
    final emptyNightXlsx = await AllocationExcelService.exportAllocationsWorkbook(
      slots: emptyNightRes.allSlots,
      teachers: const [],
      config: tuesdayCbtConfig,
      officers: officers,
      templateBytes: tplBytes,
    );
    final emptyNightReader = OoxmlWorkbookReader.fromBytes(emptyNightXlsx);
    final nightSheet = emptyNightReader.sheets['NIGHT ASSESSMENT']!;
    expect(nightSheet.textOf('A6'), contains('No Night assessment codes'));
    expect(nightSheet.textOf('B6'), isEmpty);
    expect(nightSheet.textOf('B7'), isEmpty);
  });

  test('4. Assigned Codes Append Mode, Duplicate Detection, Cross-Row Move, & Single-Code Remove', () {
    final slotA = AllocationSlot(
      id: 'row-1',
      termTitle: config.termTitle,
      weekNumber: 1,
      dayOfWeek: 'Monday',
      scheduledDate: DateTime(2026, 9, 14),
      category: AssessmentCategory.secondary,
      positionLabel: 'SNR SEC. CONT.ROOM',
      dutyMode: DutyMode.controlRoom,
      officerId: 'dir-0',
      officerName: 'OFFICER_01',
      department: 'PHYSICAL SCIENCES',
      staffCodes: const ['14', '15', '16'],
    );
    final slotB = AllocationSlot(
      id: 'row-2',
      termTitle: config.termTitle,
      weekNumber: 1,
      dayOfWeek: 'Monday',
      scheduledDate: DateTime(2026, 9, 14),
      category: AssessmentCategory.secondary,
      positionLabel: 'CLASSROOM (SEC)',
      dutyMode: DutyMode.classAssessment,
      officerId: 'dir-1',
      officerName: 'OFFICER_02',
      department: 'SOCIAL SCIENCES',
      staffCodes: const ['20', '21'],
    );
    final slots = [slotA, slotB];

    // A. Append new code '22' -> preserves '14, 15, 16' and appends '22'
    final appended = AllocationEngine.appendOrMoveCodeInSlot(
      slots: slots,
      targetSlot: slotA,
      code: '22',
    );
    expect(appended.alreadyPresent, isFalse);
    expect(appended.movedFromSlot, isNull);
    expect(
      appended.updatedSlots.firstWhere((s) => s.id == 'row-1').staffCodes,
      equals(['14', '15', '16', '22']),
    );

    // B. Re-adding existing code '15' in same row -> alreadyPresent == true, untouched
    final sameRowDup = AllocationEngine.appendOrMoveCodeInSlot(
      slots: appended.updatedSlots,
      targetSlot: appended.updatedSlots.firstWhere((s) => s.id == 'row-1'),
      code: '15',
    );
    expect(sameRowDup.alreadyPresent, isTrue);

    // C. Selecting '20' (currently in Row 2 CLASSROOM (SEC)) on Row 1 -> detects conflict cleanly!
    final inspection = AllocationEngine.inspectCodePlacementInDay(
      slots: appended.updatedSlots,
      targetSlot: appended.updatedSlots.firstWhere((s) => s.id == 'row-1'),
      code: '20',
    );
    expect(inspection.alreadyInTarget, isFalse);
    expect(inspection.existingSlot?.id, equals('row-2'));
    expect(inspection.rowNumber, equals(2));

    // D. Confirmed Move Here -> removes '20' from Row 2 and appends to Row 1
    final moved = AllocationEngine.appendOrMoveCodeInSlot(
      slots: appended.updatedSlots,
      targetSlot: appended.updatedSlots.firstWhere((s) => s.id == 'row-1'),
      code: '20',
      moveFromConflict: true,
    );
    expect(
      moved.updatedSlots.firstWhere((s) => s.id == 'row-1').staffCodes,
      equals(['14', '15', '16', '22', '20']),
    );
    expect(
      moved.updatedSlots.firstWhere((s) => s.id == 'row-2').staffCodes,
      equals(['21']),
    );

    // E. Single-code remove deletes only '15' without wiping row
    final removed = AllocationEngine.removeCodeFromSlot(
      slots: moved.updatedSlots,
      targetSlot: moved.updatedSlots.firstWhere((s) => s.id == 'row-1'),
      code: '15',
    );
    expect(
      removed.firstWhere((s) => s.id == 'row-1').staffCodes,
      equals(['14', '16', '22', '20']),
    );
  });

  test('5. Config Total Weeks & Excel Sync: zero trailing blank Week 10/11 columns when configured to 9 weeks', () async {
    final officers = _buildOfficers(19, residentCount: 10);
    const cfg9 = AppraisalConfig(
      totalWeeks: 9,
      saturdayStartWeek: 2,
      saturdayEndWeek: 9,
      nightStartWeek: 2,
      nightEndWeek: 9,
      saturdayAllWeeks: {5, 8},
    );

    final result = AllocationEngine.generateTermPlan(
      profiles: officers,
      teachers: kSeedTeachers,
      appConfig: cfg9,
    );

    expect(result.weekdaySchedule.map((s) => s.weekNumber).toSet(), {1, 2, 3, 4, 5, 6, 7, 8, 9});
    expect(result.saturdaySchedule.map((s) => s.weekNumber).toSet(), {2, 3, 4, 5, 6, 7, 8, 9});
    expect(result.nightSchedule.map((s) => s.weekNumber).toSet(), {2, 3, 4, 5, 6, 7, 8, 9});
    expect(result.allSlots.any((s) => s.weekNumber > 9), isFalse);

    final tplBytes = File('lib/TEMPLATE/JCBest_General_Allocations_Template.xlsx').readAsBytesSync();
    final bytes = await AllocationExcelService.exportAllocationsWorkbook(
      slots: result.allSlots,
      teachers: kSeedTeachers,
      config: cfg9,
      officers: officers,
      templateBytes: tplBytes,
    );

    final reader = OoxmlWorkbookReader.fromBytes(bytes);
    final weekday = reader.sheets['WEEKDAY ASSESSMENT']!;
    // Week 9 Thursday = col index 2 + 8*4 + 3 = 37 (AL); Week 10 Mon = col 38 (AM) MUST be blank!
    expect(weekday.textOf('AL5'), isNotEmpty);
    expect(weekday.textOf('AM4'), isEmpty);
    expect(weekday.textOf('AM5'), isEmpty);
    expect(weekday.textOf('AM6'), isEmpty);

    // Saturday WK 10 (Col K) & WK 11 (Col L) MUST be blank!
    final sat = reader.sheets['SATURDAY ASSESSMENT']!;
    expect(sat.textOf('J4'), isNotEmpty);
    expect(sat.textOf('K4'), isEmpty);
    expect(sat.textOf('L4'), isEmpty);

    // Round-trip re-import produces 0 errors & 0 diffs
    final diff = AllocationExcelService.parseAndDiffAllocationsWorkbook(
      bytes: bytes,
      existingSlots: result.allSlots,
      profiles: officers,
      teachers: kSeedTeachers,
      config: cfg9,
    );
    expect(diff.hasErrors, isFalse, reason: diff.errors.join('\n'));
    expect(diff.diffs, isEmpty);
  });

  test('Freeze Past / Rebalance Future & Dynamic N-Bucketing (16 -> 19 -> 22)', () {
    final initialOfficers = _buildOfficers(19, residentCount: 10);
    final week1Plan = AllocationEngine.generateTermPlan(
      profiles: initialOfficers,
      teachers: kSeedTeachers,
      appConfig: config,
    );

    final pinnedTarget = week1Plan.allSlots.firstWhere(
      (s) =>
          s.weekNumber == 6 &&
          s.dayOfWeek == 'Monday' &&
          s.category == AssessmentCategory.secondary,
    );
    final withPin = [
      for (final s in week1Plan.allSlots)
        if (s.id == pinnedTarget.id) s.copyWith(isManuallyPinned: true) else s,
    ];

    final reducedOfficers = _buildOfficers(16, residentCount: 8);
    final wk4Rebalanced = AllocationEngine.rebalanceFutureWeeks(
      fromWeek: 4,
      currentSlots: withPin,
      profiles: reducedOfficers,
      teachers: kSeedTeachers,
      appConfig: config,
    );
    expect(
      wk4Rebalanced.weekdaySchedule
          .where((s) => s.weekNumber == 2 && s.dayOfWeek == 'Monday')
          .length,
      equals(19),
    );
    expect(
      wk4Rebalanced.weekdaySchedule.any(
        (s) => s.id == pinnedTarget.id && s.isManuallyPinned,
      ),
      isTrue,
    );

    final expandedOfficers = _buildOfficers(22, residentCount: 11);
    final wk7Rebalanced = AllocationEngine.rebalanceFutureWeeks(
      fromWeek: 7,
      currentSlots: wk4Rebalanced.allSlots,
      profiles: expandedOfficers,
      teachers: kSeedTeachers,
      appConfig: config,
    );
    expect(
      wk7Rebalanced.weekdaySchedule
          .where((s) => s.weekNumber == 8 && s.dayOfWeek == 'Monday')
          .length,
      equals(22),
    );
    expect(wk7Rebalanced.coverageReport.uncoveredTeacherCodes, isEmpty);
  });

  group('Final Perfection Pass (Fixes 1–6)', () {
    test('nightDayDropdownRestrictionTest: strictly None, Monday, Tuesday, Thursday, Sat/Sun', () {
      final values =
          AdminTeachersScreen.validNightClassDays.map((e) => e.value).toList();
      expect(
        values,
        equals(const ['', 'Monday', 'Tuesday', 'Thursday', 'Sat/Sun']),
      );
      expect(values.contains('Wednesday'), isFalse);
      expect(values.contains('Friday'), isFalse);
      expect(values.contains('Saturday'), isFalse);
      expect(values.contains('Sunday'), isFalse);

      expect(AdminTeachersScreen.normalizeNightClassDayValue('Friday'), equals(''));
      expect(AdminTeachersScreen.normalizeNightClassDayValue('Wednesday'), equals(''));
      expect(AdminTeachersScreen.normalizeNightClassDayValue('Sunday'), equals('Sat/Sun'));
      expect(AdminTeachersScreen.normalizeNightClassDayValue('Saturday'), equals('Sat/Sun'));
      expect(AdminTeachersScreen.normalizeNightClassDayValue('Sat/Sun'), equals('Sat/Sun'));
      expect(AdminTeachersScreen.normalizeNightClassDayValue('Monday'), equals('Monday'));
      expect(AdminTeachersScreen.normalizeNightClassDayValue('Tuesday'), equals('Tuesday'));
      expect(AdminTeachersScreen.normalizeNightClassDayValue('Thursday'), equals('Thursday'));
    });

    test('weekdayDiagonalContinuityTest: 1-step circular rotation across all 36 days & Excel export row parity', () async {
      final officers = _buildOfficers(11, residentCount: 5);
      final result = AllocationEngine.generateTermPlan(
        profiles: officers,
        teachers: kSeedTeachers,
        appConfig: config,
      );

      final nRows = result.buckets.length;
      expect(nRows, equals(11));

      const dayOrder = ['Monday', 'Tuesday', 'Wednesday', 'Thursday'];
      final days = <List<AllocationSlot>>[];
      for (var w = 1; w <= 9; w++) {
        for (final day in dayOrder) {
          final daySlots = result.weekdaySchedule
              .where((s) => s.weekNumber == w && s.dayOfWeek == day)
              .toList();
          expect(daySlots.length, equals(nRows), reason: 'Week $w $day row count');
          expect(
            daySlots.map((s) => s.officerName).toSet().length,
            equals(nRows),
            reason: 'Double-booked officer in Week $w $day',
          );
          for (var r = 0; r < nRows; r++) {
            expect(daySlots[r].positionLabel, equals(result.buckets[r].positionLabel));
            expect(daySlots[r].staffCodes, equals(result.buckets[r].codes));
          }
          days.add(daySlots);
        }
      }
      expect(days.length, equals(36));

      // Strict 1-step circular diagonal continuity across all 36 days (including week boundaries)
      for (var d = 1; d < days.length; d++) {
        for (var r = 0; r < nRows; r++) {
          expect(
            days[d][r].officerName,
            equals(days[d - 1][(r + 1) % nRows].officerName),
            reason: 'Diagonal break at day $d row $r',
          );
        }
      }

      // Export to Excel and verify exact row & day parity against exported grid
      final tplBytes =
          File('lib/TEMPLATE/JCBest_General_Allocations_Template.xlsx').readAsBytesSync();
      final bytes = await AllocationExcelService.exportAllocationsWorkbook(
        slots: result.allSlots,
        teachers: kSeedTeachers,
        config: config,
        officers: officers,
        templateBytes: tplBytes,
      );
      final reader = OoxmlWorkbookReader.fromBytes(bytes);
      final weekdaySheet = reader.sheets['WEEKDAY ASSESSMENT']!;

      for (var d = 0; d < days.length; d++) {
        final colLetter = _colLetter0Based(2 + d);
        for (var r = 0; r < nRows; r++) {
          final ref = '$colLetter${6 + r}';
          expect(
            weekdaySheet.textOf(ref),
            equals(days[d][r].officerName),
            reason: 'Excel cell $ref diverged from engine day $d row $r',
          );
        }
      }
    });

    test('weekdayEffortBalanceTest: SNR weighted ~1.4x SEC classroom while JNR matches SEC classroom', () {
      final officers = _buildOfficers(11, residentCount: 5);
      final teachers = <TeacherProfile>[
        for (var i = 1; i <= 3; i++)
          TeacherProfile(
            id: 'nur-$i',
            code: 'NUR-${i.toString().padLeft(2, '0')}',
            name: 'NURSERY TEACHER $i',
            category: AssessmentCategory.nurseryPrimary,
            department: 'NURSERY',
          ),
        for (var i = 1; i <= 5; i++)
          TeacherProfile(
            id: 'pri-$i',
            code: 'PRI-${i.toString().padLeft(2, '0')}',
            name: 'PRIMARY TEACHER $i',
            category: AssessmentCategory.nurseryPrimary,
            department: 'PRIMARY',
          ),
        for (var i = 1; i <= 75; i++)
          TeacherProfile(
            id: 'sec-$i',
            code: 'SEC-${i.toString().padLeft(2, '0')}',
            name: 'SECONDARY TEACHER $i',
            category: AssessmentCategory.secondary,
            department: i.isEven ? 'PHYSICAL SCIENCES' : 'LANGUAGES',
          ),
      ];

      final result = AllocationEngine.generateTermPlan(
        profiles: officers,
        teachers: teachers,
        appConfig: config,
      );

      final snrCount = result.buckets
          .firstWhere((b) => b.positionLabel == 'SNR SEC. CONT.ROOM')
          .codes
          .length;
      final jnrCount = result.buckets
          .firstWhere((b) => b.positionLabel == 'JNR SEC CONT.ROOM')
          .codes
          .length;
      final secClsCounts = result.buckets
          .where((b) => b.positionLabel == 'CLASSROOM (SEC)')
          .map((b) => b.codes.length)
          .toList();
      final minSecCls = secClsCounts.reduce((a, b) => a < b ? a : b);
      final maxSecCls = secClsCounts.reduce((a, b) => a > b ? a : b);

      // SNR baseCapacity 7 vs CLASSROOM (SEC) 5 -> ~1.4x more codes than SEC classroom
      expect(snrCount, greaterThan(maxSecCls));
      // JNR baseCapacity 5 matches CLASSROOM (SEC) baseCapacity 5 -> balanced count
      expect(jnrCount, greaterThanOrEqualTo(minSecCls));
      expect(jnrCount, lessThanOrEqualTo(maxSecCls));
    });

    test('nightZeroSameWeekDoubleShiftTest: 4 residents across 3 weekly slots over 8 weeks => exact 6 shifts each & 0 same-week repeats', () {
      final officers = _buildOfficers(6, residentCount: 4);
      const staffRegistry = [
        StaffMember(
          id: 'n1',
          staffCode: 'T-33B',
          nightCode: '33B',
          nightClassDay: 'Monday',
          name: 'MR 33 BOYS',
          department: 'MALE STUDENT TUTOR',
        ),
        StaffMember(
          id: 'n2',
          staffCode: 'T-33G',
          nightCode: '33G',
          nightClassDay: 'Monday',
          name: 'MRS 33 GIRLS',
          department: 'FEMALE STUDENTS TUTORS',
        ),
      ];
      final teachers = [
        for (final s in staffRegistry)
          TeacherProfile(
            id: s.id,
            code: s.staffCode,
            name: s.name,
            category: AssessmentCategory.secondary,
            department: s.department,
          ),
      ];
      const nightCfg = AppraisalConfig(
        totalWeeks: 9,
        cbtDays: ['Thursday'],
        nightStartWeek: 2,
        nightEndWeek: 9,
      );

      final result = AllocationEngine.generateTermPlan(
        profiles: officers,
        teachers: teachers,
        staffRegistry: staffRegistry,
        appConfig: nightCfg,
      );

      // 3 weekly slots (MON Boys 33B, MON Girls 33G, dedicated NIGHT C.B.T (THURS)) x 8 weeks = 24
      expect(result.nightSchedule.length, equals(24));

      final shiftCounts = <String, int>{};
      for (var w = 2; w <= 9; w++) {
        final wkSlots =
            result.nightSchedule.where((s) => s.weekNumber == w).toList();
        expect(wkSlots.length, equals(3), reason: 'Week $w should have 3 Night slots');
        expect(
          wkSlots.any(
            (s) =>
                s.positionLabel.contains('C.B.T') &&
                s.positionLabel.contains('(THURS)') &&
                s.staffCodes.contains('C.B.T'),
          ),
          isTrue,
          reason: 'Week $w missing dedicated NIGHT C.B.T (THURS)',
        );
        // Zero same-week double shifts!
        final wkOfficers = wkSlots.map((s) => s.officerName).toList();
        expect(
          wkOfficers.toSet().length,
          equals(wkOfficers.length),
          reason: 'Same-week Night double shift in Week $w: $wkOfficers',
        );
        for (final name in wkOfficers) {
          shiftCounts[name] = (shiftCounts[name] ?? 0) + 1;
        }
      }

      expect(shiftCounts.length, equals(4));
      for (final entry in shiftCounts.entries) {
        expect(
          entry.value,
          equals(6),
          reason: 'Expected exact 6 shifts for ${entry.key}, got $shiftCounts',
        );
      }
    });

    test('saturdayDynamicPrimaryCollapseTest: <=8 Primary codes collapse to 1 row & expand Secondary to 5 rows', () {
      final officers = _buildOfficers(11, residentCount: 6);
      final teachers = <TeacherProfile>[
        for (var i = 1; i <= 5; i++)
          TeacherProfile(
            id: 'pri-$i',
            code: 'PRI-${i.toString().padLeft(2, '0')}',
            name: 'PRIMARY TEACHER $i',
            category: AssessmentCategory.nurseryPrimary,
            department: 'PRIMARY',
          ),
        for (var i = 1; i <= 64; i++)
          TeacherProfile(
            id: 'sec-$i',
            code: 'SEC-${i.toString().padLeft(2, '0')}',
            name: 'SECONDARY TEACHER $i',
            category: AssessmentCategory.secondary,
            department: 'MATHEMATICS',
          ),
      ];
      const satCfg = AppraisalConfig(
        totalWeeks: 9,
        saturdayStartWeek: 2,
        saturdayEndWeek: 9,
        saturdayAllWeeks: {},
      );

      final result = AllocationEngine.generateTermPlan(
        profiles: officers,
        teachers: teachers,
        appConfig: satCfg,
      );

      final wk2Sat =
          result.saturdaySchedule.where((s) => s.weekNumber == 2).toList();
      final priRows =
          wk2Sat.where((s) => s.positionLabel == 'SATURDAY PRI').toList();
      final secRows =
          wk2Sat.where((s) => s.positionLabel == 'SATURDAY SEC').toList();

      expect(priRows.length, equals(1));
      expect(priRows.single.staffCodes.length, equals(5));
      expect(secRows.length, equals(5));
      expect(
        secRows.expand((s) => s.staffCodes).length,
        equals(64),
      );
      for (final row in secRows) {
        expect(row.staffCodes.length, inInclusiveRange(12, 13));
      }
    });

    test('excelCleanBoundsAndProtectionTest: trimmed bounds, strict Assigned Codes locking, zero validation on codes', () async {
      final officers = _buildOfficers(11, residentCount: 4);
      const staffRegistry = [
        StaffMember(
          id: 'n1',
          staffCode: 'T-33B',
          nightCode: '33B',
          nightClassDay: 'Monday',
          name: 'MR 33 BOYS',
          department: 'MALE STUDENT TUTOR',
        ),
        StaffMember(
          id: 'n2',
          staffCode: 'T-33G',
          nightCode: '33G',
          nightClassDay: 'Monday',
          name: 'MRS 33 GIRLS',
          department: 'FEMALE STUDENTS TUTORS',
        ),
      ];
      final teachers = <TeacherProfile>[
        for (final s in staffRegistry)
          TeacherProfile(
            id: s.id,
            code: s.staffCode,
            name: s.name,
            category: AssessmentCategory.secondary,
            department: s.department,
          ),
        for (var i = 1; i <= 3; i++)
          TeacherProfile(
            id: 'nur-$i',
            code: 'NUR-${i.toString().padLeft(2, '0')}',
            name: 'NURSERY TEACHER $i',
            category: AssessmentCategory.nurseryPrimary,
            department: 'NURSERY',
          ),
        for (var i = 1; i <= 5; i++)
          TeacherProfile(
            id: 'pri-$i',
            code: 'PRI-${i.toString().padLeft(2, '0')}',
            name: 'PRIMARY TEACHER $i',
            category: AssessmentCategory.nurseryPrimary,
            department: 'PRIMARY',
          ),
        for (var i = 1; i <= 60; i++)
          TeacherProfile(
            id: 'sec-$i',
            code: 'SEC-${i.toString().padLeft(2, '0')}',
            name: 'SECONDARY TEACHER $i',
            category: AssessmentCategory.secondary,
            department: 'SCIENCES',
          ),
      ];
      const exportCfg = AppraisalConfig(
        totalWeeks: 9,
        cbtDays: ['Thursday'],
        saturdayStartWeek: 2,
        saturdayEndWeek: 9,
        saturdayAllWeeks: {5, 8},
        nightStartWeek: 2,
        nightEndWeek: 9,
      );

      final testStaff = [
        ...staffRegistry,
        for (var i = 1; i <= 5; i++)
          StaffMember(
            id: 'pri-$i',
            staffCode: 'PRI-${i.toString().padLeft(2, '0')}',
            name: 'PRIMARY TEACHER $i',
            department: 'Academic',
            schoolSection: 'SENIOR_PRIMARY',
            active: true,
            isSaturdayTeacher: true,
          ),
        for (var i = 1; i <= 12; i++)
          StaffMember(
            id: 'sec-$i',
            staffCode: 'SEC-${i.toString().padLeft(2, '0')}',
            name: 'SECONDARY TEACHER $i',
            department: 'Academic',
            schoolSection: 'SENIOR_SECONDARY',
            active: true,
            isSaturdayTeacher: true,
          ),
      ];

      final result = AllocationEngine.generateTermPlan(
        profiles: officers,
        teachers: teachers,
        staffRegistry: testStaff,
        appConfig: exportCfg,
      );

      final tplBytes =
          File('lib/TEMPLATE/JCBest_General_Allocations_Template.xlsx').readAsBytesSync();
      final bytes = await AllocationExcelService.exportAllocationsWorkbook(
        slots: result.allSlots,
        teachers: teachers,
        config: exportCfg,
        officers: officers,
        templateBytes: tplBytes,
      );

      final archive = ZipDecoder().decodeBytes(bytes);
      final stylesXml = XmlDocument.parse(
        String.fromCharCodes(
          archive.files.firstWhere((f) => f.name == 'xl/styles.xml').content as List<int>,
        ),
      );
      final wbXml = XmlDocument.parse(
        String.fromCharCodes(
          archive.files.firstWhere((f) => f.name == 'xl/workbook.xml').content as List<int>,
        ),
      );
      final relsXml = XmlDocument.parse(
        String.fromCharCodes(
          archive.files.firstWhere((f) => f.name == 'xl/_rels/workbook.xml.rels').content as List<int>,
        ),
      );

      XmlDocument sheetXmlNamed(String sheetName) {
        final sheetEl = wbXml
            .findAllElements('sheet')
            .firstWhere((e) => e.getAttribute('name') == sheetName);
        final rId = sheetEl.getAttribute('r:id');
        final relEl = relsXml
            .findAllElements('Relationship')
            .firstWhere((e) => e.getAttribute('Id') == rId);
        final target = relEl.getAttribute('Target')!.replaceFirst(RegExp(r'^/?xl/'), '');
        final entry = archive.files.firstWhere(
          (f) => f.name == 'xl/$target' || f.name == target,
        );
        return XmlDocument.parse(String.fromCharCodes(entry.content as List<int>));
      }

      // 1. WEEKDAY ASSESSMENT: maxCol == 38 (AL), maxRow == 16 (5 header + 11 buckets)
      final wkDoc = sheetXmlNamed('WEEKDAY ASSESSMENT');
      _assertCleanBounds(
        wkDoc,
        sheetName: 'WEEKDAY ASSESSMENT',
        expectedMaxCol1Based: 38,
        expectedMaxRow: 16,
      );
      expect(_isCellLocked(wkDoc, stylesXml, 'A6'), isTrue);
      expect(_isCellLocked(wkDoc, stylesXml, 'B6'), isTrue);
      expect(_isCellLocked(wkDoc, stylesXml, 'B16'), isTrue);
      expect(_isCellLocked(wkDoc, stylesXml, 'C6'), isFalse);
      expect(_hasValidationOnCell(wkDoc, 2, 6), isFalse, reason: 'B6 Assigned Codes must have NO dropdown');
      expect(_validationErrorStyleOnCell(wkDoc, 3, 6), equals('stop'));

      // 2. SATURDAY ASSESSMENT: maxCol == 10 (J), maxRow <= 13
      final satDoc = sheetXmlNamed('SATURDAY ASSESSMENT');
      _assertCleanBounds(
        satDoc,
        sheetName: 'SATURDAY ASSESSMENT',
        expectedMaxCol1Based: 10,
        expectedMaxRow: 13,
      );
      expect(_isCellLocked(satDoc, stylesXml, 'A5'), isTrue);
      expect(_isCellLocked(satDoc, stylesXml, 'A11'), isTrue);
      expect(_isCellLocked(satDoc, stylesXml, 'B5'), isFalse);
      expect(_hasValidationOnCell(satDoc, 1, 5), isFalse, reason: 'A5 Saturday Assigned Codes must have NO dropdown');
      expect(_validationErrorStyleOnCell(satDoc, 2, 5), equals('stop'));

      // 3. NIGHT ASSESSMENT: 3 weekly slots -> maxCol == 38 (AL), maxRow == 5 + 3 = 8
      final nightDoc = sheetXmlNamed('NIGHT ASSESSMENT');
      _assertCleanBounds(
        nightDoc,
        sheetName: 'NIGHT ASSESSMENT',
        expectedMaxCol1Based: 38,
        expectedMaxRow: 8,
      );
      expect(_isCellLocked(nightDoc, stylesXml, 'A6'), isTrue);
      expect(_isCellLocked(nightDoc, stylesXml, 'B6'), isTrue);
      expect(_isCellLocked(nightDoc, stylesXml, 'B8'), isTrue);
      expect(_isCellLocked(nightDoc, stylesXml, 'C6'), isFalse);
      expect(_hasValidationOnCell(nightDoc, 2, 6), isFalse, reason: 'B6 Night Assigned Codes must have NO dropdown');
      expect(_validationErrorStyleOnCell(nightDoc, 3, 6), equals('stop'));
    });

    test('jnrSecControlRoomAlignedWithClassroomTest: 16 officers + kSeedTeachers => JNR carries 6-7 vs SNR 8-9', () {
      final officers = _buildOfficers(16, residentCount: 8);
      final result = AllocationEngine.generateTermPlan(
        profiles: officers,
        teachers: kSeedTeachers,
        appConfig: config,
      );

      final snrCounts = result.buckets
          .where((b) => b.positionLabel == 'SNR SEC. CONT.ROOM')
          .map((b) => b.codes.length)
          .toList();
      final jnrCounts = result.buckets
          .where((b) => b.positionLabel == 'JNR SEC CONT.ROOM')
          .map((b) => b.codes.length)
          .toList();
      final clsCounts = result.buckets
          .where((b) => b.positionLabel == 'CLASSROOM (SEC)')
          .map((b) => b.codes.length)
          .toList();

      expect(snrCounts, isNotEmpty);
      expect(jnrCounts, isNotEmpty);
      expect(clsCounts, isNotEmpty);

      final minCls = clsCounts.reduce((a, b) => a < b ? a : b);
      final maxCls = clsCounts.reduce((a, b) => a > b ? a : b);
      for (final j in jnrCounts) {
        expect(j, inInclusiveRange(minCls, maxCls));
        expect(j, inInclusiveRange(6, 7));
      }
      for (final s in snrCounts) {
        expect(s, inInclusiveRange(8, 10));
        expect(s, greaterThan(maxCls));
      }
    });
  });
}

String _colLetter0Based(int col0) {
  var c = col0 + 1;
  var out = '';
  while (c > 0) {
    final rem = (c - 1) % 26;
    out = String.fromCharCode(65 + rem) + out;
    c = (c - 1) ~/ 26;
  }
  return out;
}

({int col, int row}) _parseRef(String ref) {
  final m = RegExp(r'^([A-Z]+)(\d+)$').firstMatch(ref.replaceAll('\$', ''))!;
  var col = 0;
  for (final code in m.group(1)!.codeUnits) {
    col = col * 26 + (code - 64);
  }
  return (col: col, row: int.parse(m.group(2)!));
}

void _assertCleanBounds(
  XmlDocument doc, {
  required String sheetName,
  required int expectedMaxCol1Based,
  required int expectedMaxRow,
}) {
  final dimRef = doc.findAllElements('dimension').single.getAttribute('ref')!;
  final dimEnd = dimRef.contains(':') ? dimRef.split(':').last : dimRef;
  final parsedDimEnd = _parseRef(dimEnd);
  expect(
    parsedDimEnd.col,
    equals(expectedMaxCol1Based),
    reason: '$sheetName <dimension> ref=$dimRef col',
  );
  expect(
    parsedDimEnd.row,
    equals(expectedMaxRow),
    reason: '$sheetName <dimension> ref=$dimRef row',
  );

  var hasTrailingHiddenCols = false;
  for (final colEl in doc.findAllElements('col')) {
    final minAttr = int.parse(colEl.getAttribute('min') ?? '0');
    final maxAttr = int.parse(colEl.getAttribute('max') ?? '0');
    final isHidden = colEl.getAttribute('hidden') == '1';
    if (isHidden &&
        minAttr == expectedMaxCol1Based + 1 &&
        maxAttr == 16384) {
      hasTrailingHiddenCols = true;
      continue;
    }
    expect(
      maxAttr,
      lessThanOrEqualTo(expectedMaxCol1Based),
      reason: '$sheetName visible <col max="$maxAttr"> exceeds $expectedMaxCol1Based',
    );
  }
  expect(
    hasTrailingHiddenCols,
    isTrue,
    reason: '$sheetName must hide trailing columns ${expectedMaxCol1Based + 1}..16384',
  );

  final sheetView = doc.findAllElements('sheetView').first;
  expect(
    sheetView.getAttribute('showGridLines'),
    equals('0'),
    reason: '$sheetName must set showGridLines="0"',
  );

  var maxCellCol = 0;
  var maxVisibleRow = 0;
  var hiddenBufferRows = 0;
  for (final rowEl in doc.findAllElements('row')) {
    final r = int.parse(rowEl.getAttribute('r')!);
    final isHiddenRow = rowEl.getAttribute('hidden') == '1';
    if (isHiddenRow && r > expectedMaxRow) {
      hiddenBufferRows++;
      expect(rowEl.getAttribute('ht'), equals('0'));
      expect(rowEl.findAllElements('c'), isEmpty);
      continue;
    }
    if (r > maxVisibleRow) maxVisibleRow = r;
    expect(
      r,
      lessThanOrEqualTo(expectedMaxRow),
      reason: '$sheetName visible <row r="$r"> exceeds $expectedMaxRow',
    );
    for (final cEl in rowEl.findAllElements('c')) {
      final pos = _parseRef(cEl.getAttribute('r')!);
      if (pos.col > maxCellCol) maxCellCol = pos.col;
      expect(
        pos.col,
        lessThanOrEqualTo(expectedMaxCol1Based),
        reason: '$sheetName cell ${cEl.getAttribute('r')} col exceeds $expectedMaxCol1Based',
      );
      expect(
        pos.row,
        lessThanOrEqualTo(expectedMaxRow),
        reason: '$sheetName cell ${cEl.getAttribute('r')} row exceeds $expectedMaxRow',
      );
    }
  }
  expect(maxCellCol, equals(expectedMaxCol1Based), reason: '$sheetName maxCellCol');
  expect(maxVisibleRow, equals(expectedMaxRow), reason: '$sheetName maxRow');
  expect(hiddenBufferRows, equals(1000), reason: '$sheetName hidden buffer rows');
}

bool _isCellLocked(XmlDocument sheetDoc, XmlDocument stylesDoc, String ref) {
  final cell = sheetDoc.findAllElements('c').firstWhere((c) => c.getAttribute('r') == ref);
  final styleIdx = int.parse(cell.getAttribute('s') ?? '0');
  final cellXfs = stylesDoc.findAllElements('cellXfs').single.findElements('xf').toList();
  final xf = cellXfs[styleIdx];
  final prot = xf.findElements('protection').firstOrNull;
  if (prot == null) return true; // OOXML default when protection enabled
  return prot.getAttribute('locked') != '0';
}

bool _hasValidationOnCell(XmlDocument sheetDoc, int col1Based, int row1Based) {
  return _validationOnCell(sheetDoc, col1Based, row1Based) != null;
}

String? _validationErrorStyleOnCell(XmlDocument sheetDoc, int col1Based, int row1Based) {
  final dv = _validationOnCell(sheetDoc, col1Based, row1Based);
  return dv?.getAttribute('errorStyle') ?? 'stop';
}

XmlElement? _validationOnCell(XmlDocument sheetDoc, int col1Based, int row1Based) {
  for (final dv in sheetDoc.findAllElements('dataValidation')) {
    final sqref = (dv.getAttribute('sqref') ?? '').trim();
    for (final token in sqref.split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;
      final parts = token.split(':');
      final start = _parseRef(parts.first);
      final end = parts.length > 1 ? _parseRef(parts.last) : start;
      if (col1Based >= start.col &&
          col1Based <= end.col &&
          row1Based >= start.row &&
          row1Based <= end.row) {
        return dv;
      }
    }
  }
  return null;
}
