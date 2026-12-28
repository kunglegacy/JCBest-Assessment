import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/data/school_roster.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/services/appraisal_excel_service.dart';
import 'package:jc_appraisal_app/services/ooxml_template_engine.dart';

void main() {
  test(
      'Admin Daily Assessment export populates allocated teacher names across days even with zero submissions',
      () async {
    final tplBytes =
        File('lib/TEMPLATE/JCBest_Daily_Assessment_Template.xlsx')
            .readAsBytesSync();
    final t1 = kSeedTeachers[0];
    final t2 = kSeedTeachers[1];
    final t3 = kSeedTeachers[2];

    final allocations = [
      AllocationSlot(
        id: 'slot-mon',
        termTitle: 'FIRST TERM 2026/2027',
        weekNumber: 2,
        dayOfWeek: 'Monday',
        scheduledDate: DateTime(2026, 9, 21),
        category: AssessmentCategory.nurseryPrimary,
        positionLabel: 'NURSERY',
        dutyMode: DutyMode.classAssessment,
        officerId: 'off-1',
        officerName: 'IFEANYI OKEKE',
        department: 'NURSERY',
        staffCodes: [t1.code, t2.code],
      ),
      AllocationSlot(
        id: 'slot-tue',
        termTitle: 'FIRST TERM 2026/2027',
        weekNumber: 2,
        dayOfWeek: 'Tuesday',
        scheduledDate: DateTime(2026, 9, 22),
        category: AssessmentCategory.nurseryPrimary,
        positionLabel: 'PRIMARY',
        dutyMode: DutyMode.classAssessment,
        officerId: 'off-1',
        officerName: 'IFEANYI OKEKE',
        department: 'PRIMARY',
        staffCodes: [t3.code],
      ),
    ];

    final outBytes = await AppraisalExcelService.exportDailyAssessmentWorkbook(
      officerName: 'IFEANYI OKEKE',
      officerId: 'off-1',
      weekNumber: 2,
      submissions: const [],
      teachers: [t1, t2, t3],
      config: const AppraisalConfig(),
      allocations: allocations,
      templateBytes: Uint8List.fromList(tplBytes),
    );

    final reader = OoxmlWorkbookReader.fromBytes(outBytes);
    final mon = reader.sheets['MONDAY']!;
    final tue = reader.sheets['TUESDAY']!;

    final monRow7 = [mon.textOf('D7'), mon.textOf('E7')];
    expect(monRow7.any((v) => v.contains(t1.name)), isTrue);
    expect(monRow7.any((v) => v.contains(t2.name)), isTrue);
    expect(mon.textOf('E4'), isNotEmpty);

    expect(tue.textOf('D7'), contains(t3.name));
    expect(tue.textOf('E4'), isNotEmpty);
  });
}
