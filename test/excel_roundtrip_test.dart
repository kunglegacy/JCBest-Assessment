import 'dart:typed_data';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/data/school_roster.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/services/allocation_engine.dart';
import 'package:jc_appraisal_app/services/allocation_excel_service.dart';
import 'package:jc_appraisal_app/services/appraisal_excel_service.dart';

void main() {
  const config = AppraisalConfig();

  test('Allocation Excel export -> manual edit -> re-upload detects exact diffs cleanly', () {
    final officers = [
      UserProfile(
        id: 'u1',
        email: 'ifeanyi@jcbest.edu.ng',
        fullName: 'IFEANYI',
        role: UserRole.directorate,
        dutyMode: DutyMode.controlRoom,
        status: AccountStatus.active,
        createdAt: DateTime(2026, 9, 1),
      ),
      UserProfile(
        id: 'u2',
        email: 'faith@jcbest.edu.ng',
        fullName: 'FAITH',
        role: UserRole.directorate,
        dutyMode: DutyMode.classAssessment,
        status: AccountStatus.active,
        createdAt: DateTime(2026, 9, 1),
      ),
      UserProfile(
        id: 'u3',
        email: 'chisom@jcbest.edu.ng',
        fullName: 'CHISOM',
        role: UserRole.directorate,
        dutyMode: DutyMode.classAssessment,
        status: AccountStatus.active,
        createdAt: DateTime(2026, 9, 1),
      ),
    ];

    final generated = AllocationEngine.generateNineWeekPlan(
      officers: officers,
      teachers: kSeedTeachers,
      config: config,
    );

    final bytes = AllocationExcelService.exportAllocationsWorkbook(
      slots: generated,
      teachers: kSeedTeachers,
      config: config,
    );
    expect(bytes.isNotEmpty, isTrue);

    // Simulate Admin opening Excel and changing row 4 (index 3) officer & codes
    final workbook = Excel.decodeBytes(bytes);
    expect(workbook.sheets.keys, contains('WEEKDAY MATRIX'));
    expect(workbook.sheets.keys, contains('WEEKDAY SCHEDULE'));
    expect(workbook.sheets.keys, contains('SATURDAY ASSESSMENT'));
    expect(workbook.sheets.keys, contains('NIGHT ASSESSMENT'));
    expect(workbook.sheets.keys, contains('STAFF CODE DIRECTORY'));

    final schedule = workbook.sheets['WEEKDAY SCHEDULE']!;
    schedule
        .cell(CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: 3))
        .value = TextCellValue('FAITH');
    schedule
        .cell(CellIndex.indexByColumnRow(columnIndex: 9, rowIndex: 3))
        .value = TextCellValue('PRI-01, PRI-02, SEC-01');

    final editedBytes = Uint8List.fromList(workbook.save()!);
    final diff = AllocationExcelService.parseAndDiffAllocationsWorkbook(
      bytes: editedBytes,
      existingSlots: generated,
      profiles: officers,
      teachers: kSeedTeachers,
      config: config,
    );

    expect(diff.hasErrors, isFalse);
    expect(diff.parsedSlots.length, equals(generated.length));
    expect(diff.modifiedCount, equals(1));
    expect(diff.diffs.first.slot.officerName, equals('FAITH'));
    expect(diff.diffs.first.slot.staffCodes, equals(['PRI-01', 'PRI-02', 'SEC-01']));
  });

  test('All 5 Admin appraisal .xlsx exports and offline backup .xlsx decode cleanly', () {
    final submissions = buildSeedSubmissions();

    final nurPriBytes = AppraisalExcelService.exportNurPriWorkbook(
      teachers: kSeedTeachers,
      submissions: submissions,
      config: config,
    );
    final secBytes = AppraisalExcelService.exportSecWorkbook(
      teachers: kSeedTeachers,
      submissions: submissions,
      config: config,
    );
    final nightBytes = AppraisalExcelService.exportNightSchoolWorkbook(
      teachers: kSeedTeachers,
      submissions: submissions,
      config: config,
    );
    final satBytes = AppraisalExcelService.exportSaturdaySchoolWorkbook(
      teachers: kSeedTeachers,
      submissions: submissions,
      config: config,
    );
    final masterBytes = AppraisalExcelService.exportMasterAppraisalWorkbook(
      teachers: kSeedTeachers,
      submissions: submissions,
      config: config,
    );
    final backupBytes = AppraisalExcelService.exportOfficerOfflineBackupWorkbook(
      officerName: 'IFEANYI',
      records: submissions.where((s) => s.officerName == 'IFEANYI').toList(),
      teachers: kSeedTeachers,
      config: config,
    );

    final nurPriWb = Excel.decodeBytes(nurPriBytes);
    expect(
      nurPriWb.sheets.keys,
      containsAll(['Dept. Monthly AVG.', 'WEEKLY AVERAGE', 'RAW SUBMISSIONS']),
    );

    final secWb = Excel.decodeBytes(secBytes);
    expect(
      secWb.sheets.keys,
      containsAll(['Dept. Monthly AVG.SEC', 'WEEKLY AVERAGE', 'RAW SUBMISSIONS']),
    );

    final nightWb = Excel.decodeBytes(nightBytes);
    expect(
      nightWb.sheets.keys,
      containsAll(['GENERAL AVERAGE', 'MALE INPUTATIONS', 'FEMALE INPUTATIONS']),
    );

    final satWb = Excel.decodeBytes(satBytes);
    expect(
      satWb.sheets.keys,
      containsAll(['GENERAL AVERAGE', 'PRIMARY INPUTATIONS', 'SECONDARY INPUTATIONS']),
    );

    final masterWb = Excel.decodeBytes(masterBytes);
    expect(
      masterWb.sheets.keys,
      containsAll([
        '10 PARAMETERS',
        'NURSERY-PRIMARY SCHOOL AVERAGE',
        'SECONDARY SCHOOL AVERAGE',
        'NIGHT SCHOOL AVERAGE',
        'SATURDAY SCHOOL AVERAGE',
      ]),
    );

    final backupWb = Excel.decodeBytes(backupBytes);
    expect(
      backupWb.sheets.keys,
      containsAll(['SUMMARY', 'SUB-PARAMETER DETAIL']),
    );
  });
}
