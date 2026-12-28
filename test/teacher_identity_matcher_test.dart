import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/services/teacher_identity_matcher.dart';

void main() {
  final staff = [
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

  test('Matches reversed names, 2-vs-3 names, typos, and phonetic variants', () {
    final m1 = TeacherIdentityMatcher.resolveIdentity(
      enteredName: 'Uguge Dorathy',
      staffRegistry: staff,
      existingSubmissions: const [],
    );
    expect(m1.staffId, equals('st_dorathy'));
    expect(m1.confidence, greaterThanOrEqualTo(0.99));

    final m2 = TeacherIdentityMatcher.resolveIdentity(
      enteredName: 'Chukwuma Osakwe',
      staffRegistry: staff,
      existingSubmissions: const [],
    );
    expect(m2.staffId, equals('st_osakwe'));
    expect(m2.confidence, greaterThanOrEqualTo(0.85));

    final m3 = TeacherIdentityMatcher.resolveIdentity(
      enteredName: 'Osakwe Mathais', // typo
      staffRegistry: staff,
      existingSubmissions: const [],
    );
    expect(m3.staffId, equals('st_osakwe'));
    expect(m3.confidence, greaterThanOrEqualTo(0.80));

    final m4 = TeacherIdentityMatcher.resolveIdentity(
      enteredName: 'Philimon Darshaka', // phonetic
      staffRegistry: staff,
      existingSubmissions: const [],
    );
    expect(m4.staffId, equals('st_philemon'));
    expect(m4.confidence, greaterThanOrEqualTo(0.88));

    final m5 = TeacherIdentityMatcher.resolveIdentity(
      enteredName: 'Shedrach Onyeke', // phonetic CH/CK
      staffRegistry: staff,
      existingSubmissions: const [],
    );
    expect(m5.staffId, equals('st_shedrack'));
    expect(m5.confidence, greaterThanOrEqualTo(0.88));
  });

  test('Links typos across prior assessments even without staff registry entry', () {
    final prior = [
      AssessmentSubmission(
        id: 'a1',
        teacherId: 'canon_adewale_john_olamide',
        canonicalTeacherKey: 'canon_adewale_john_olamide',
        enteredTeacherName: 'ADEWALE OLAMIDE JOHN',
        matchedTeacherName: 'ADEWALE OLAMIDE JOHN',
        officerName: 'CHIAMAKA',
        category: AssessmentCategory.secondary,
        weekNumber: 1,
        cycleNumber: 1,
        dayOfWeek: 'Monday',
        date: DateTime(2026, 9, 14),
        subScores: const {},
      ),
    ];

    final matched = TeacherIdentityMatcher.resolveIdentity(
      enteredName: 'Olamide Adwale', // 2-name subset + typo
      staffRegistry: const [],
      existingSubmissions: prior,
    );
    expect(matched.canonicalKey, equals('canon_adewale_john_olamide'));
    expect(matched.matchedTeacherNameOrFallback, equals('ADEWALE OLAMIDE JOHN'));
  });

  test('Code-first parsing, number+different-name warning, 23 emmanyel typo & 30% fallback', () {
    const staff = [
      StaffMember(
        id: 'st-23',
        staffCode: '23',
        name: 'EMMANUEL OKAFOR',
        department: 'Academic',
        staffGroup: 'Physical Sciences',
      ),
      StaffMember(
        id: 'st-24',
        staffCode: '24',
        name: 'EMMANUELA OJO',
        department: 'Academic',
        staffGroup: 'Languages',
      ),
      StaffMember(
        id: 'st-30',
        staffCode: '30',
        name: 'ABUBAKAR SULEIMAN',
        department: 'Academic',
        staffGroup: 'Social Sciences',
      ),
    ];

    for (final input in const [
      'emmauel(23)',
      'emmanuel 23',
      'emmael 23',
      'emmanu (23)',
      '23 emmanyel',
    ]) {
      final parsed = TeacherIdentityMatcher.parseNameAndCode(input);
      expect(parsed.extractedCode, equals('23'), reason: 'Failed code parse for $input');
      final matches = TeacherIdentityMatcher.suggestMatches(
        enteredName: input,
        staffRegistry: staff,
        existingSubmissions: const [],
      );
      expect(matches, isNotEmpty, reason: 'Expected matches for $input');
      expect(matches.first.staffCode, equals('23'));
      expect(matches.first.canonicalName, equals('EMMANUEL OKAFOR'));
      expect(matches.first.hasCodeNameMismatch, isFalse);
      // Should also surface EMMANUELA OJO for partial/typo emmanuel/emmanyel
      expect(
        matches.any((m) => m.canonicalName == 'EMMANUELA OJO'),
        isTrue,
        reason: 'Expected EMMANUELA OJO candidate for $input',
      );
    }

    // Number matches teacher (Code 23), but typed name is completely different (Abubakar)!
    final mismatchMatches = TeacherIdentityMatcher.suggestMatches(
      enteredName: 'Abubakar 23',
      staffRegistry: staff,
      existingSubmissions: const [],
    );
    expect(mismatchMatches.first.staffCode, equals('23'));
    expect(mismatchMatches.first.canonicalName, equals('EMMANUEL OKAFOR'));
    expect(mismatchMatches.first.isCodeMatch, isTrue);
    expect(mismatchMatches.first.hasCodeNameMismatch, isTrue);
    expect(mismatchMatches.first.codeMismatchWarning, contains('23'));
    expect(
      mismatchMatches.any((m) => m.canonicalName == 'ABUBAKAR SULEIMAN'),
      isTrue,
    );

    // 30% fallback rule when no match hits primary >= 55%
    final fallbackMatches = TeacherIdentityMatcher.suggestMatches(
      enteredName: 'EmmlOkf',
      staffRegistry: staff,
      existingSubmissions: const [],
    );
    expect(fallbackMatches, isNotEmpty);
    expect(fallbackMatches.first.confidence, greaterThanOrEqualTo(0.30));

    // Completely unrelated gibberish -> 0 candidates (< 30%)
    final none = TeacherIdentityMatcher.suggestMatches(
      enteredName: 'Xyzzy Qwerty',
      staffRegistry: staff,
      existingSubmissions: const [],
    );
    expect(none, isEmpty);
  });
}

extension on NameMatchCandidate {
  String get matchedTeacherNameOrFallback => canonicalName;
}
