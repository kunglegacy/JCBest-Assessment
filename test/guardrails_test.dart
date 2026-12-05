import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/services/date_guardrail.dart';

void main() {
  test('DateGuardrail strictly blocks future dates and permits today and past dates', () {
    final now = DateTime(2026, 10, 20, 14, 30);
    final todayMorning = DateTime(2026, 10, 20, 8, 0);
    final yesterday = DateTime(2026, 10, 19);
    final tomorrow = DateTime(2026, 10, 21);
    final nextWeek = DateTime(2026, 10, 27);

    expect(DateGuardrail.isFutureDate(todayMorning, now: now), isFalse);
    expect(DateGuardrail.canAssessDate(todayMorning, now: now), isTrue);

    expect(DateGuardrail.isFutureDate(yesterday, now: now), isFalse);
    expect(DateGuardrail.canAssessDate(yesterday, now: now), isTrue);

    expect(DateGuardrail.isFutureDate(tomorrow, now: now), isTrue);
    expect(DateGuardrail.canAssessDate(tomorrow, now: now), isFalse);

    expect(DateGuardrail.isFutureDate(nextWeek, now: now), isTrue);
    expect(DateGuardrail.canAssessDate(nextWeek, now: now), isFalse);
  });

  test('Sub-parameter validation rejects > 4.0 and < 0.0 and accepts 0.0..4.0', () {
    expect(DateGuardrail.validateSubScoreInput('0.0'), isNull);
    expect(DateGuardrail.validateSubScoreInput('2.7'), isNull);
    expect(DateGuardrail.validateSubScoreInput('4.0'), isNull);

    expect(DateGuardrail.validateSubScoreInput('4.1'), isNotNull);
    expect(DateGuardrail.validateSubScoreInput('5'), isNotNull);
    expect(DateGuardrail.validateSubScoreInput('-0.1'), isNotNull);
    expect(DateGuardrail.validateSubScoreInput('abc'), isNotNull);
    expect(DateGuardrail.validateSubScoreInput(''), isNotNull);

    expect(DateGuardrail.sanitizeSubScore(4.8), equals(4.0));
    expect(DateGuardrail.sanitizeSubScore(-1.2), equals(0.0));
    expect(DateGuardrail.sanitizeSubScore(3.45), equals(3.5));

    final invalidMap = {
      for (var i = 0; i < kAssessmentRubric.length; i++)
        i: List<double>.filled(kAssessmentRubric[i].subParameters.length, 3.0),
    };
    invalidMap[0]![0] = 4.5;
    expect(
      DateGuardrail.validateSubmissionScores(
        isAbsent: false,
        subScores: invalidMap,
      ),
      isNotNull,
    );
  });
}
