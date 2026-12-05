import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/data/school_roster.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/services/scoring_engine.dart';

void main() {
  test('Nursery/Primary weighted formula matches IDAH ESTHER Excel sheet', () {
    const config = AppraisalConfig();
    final submissions = buildSeedSubmissions();
    final idah = kSeedTeachers.firstWhere((t) => t.id == 'np_idah_esther');

    final result = ScoringEngine.computeTeacherAppraisal(
      teacher: idah,
      allSubmissions: submissions,
      config: config,
    );

    expect(result.finalByParameter[0], closeTo(1.13345132743363, 1e-9));
    expect(result.finalByParameter[1], closeTo(2.19044247787611, 1e-9));
    expect(result.finalByParameter[9], closeTo(3.35787610619469, 1e-9));
  });

  test('Secondary weighted formula matches ALADE EMMANUEL Excel sheet', () {
    const config = AppraisalConfig();
    final submissions = buildSeedSubmissions();
    final alade = kSeedTeachers.firstWhere((t) => t.id == 'sec_alade_emmanuel');

    final result = ScoringEngine.computeTeacherAppraisal(
      teacher: alade,
      allSubmissions: submissions,
      config: config,
    );

    expect(result.finalByParameter[0], closeTo(1.19930434782609, 1e-9));
    expect(result.finalByParameter[1], closeTo(2.32486956521739, 1e-9));
    expect(result.finalByParameter[9], closeTo(3.47269565217391, 1e-9));
  });

  test('Saturday School direct average matches TITE JOHN Excel sheet', () {
    const config = AppraisalConfig();
    final submissions = buildSeedSubmissions();
    final tite = kSeedTeachers.firstWhere((t) => t.id == 'sat_tite_john');

    final result = ScoringEngine.computeTeacherAppraisal(
      teacher: tite,
      allSubmissions: submissions,
      config: config,
    );

    expect(result.finalTotal, closeTo(149.0, 1e-9));
    expect(result.finalAverage, closeTo(14.9, 1e-9));
  });
}
