/// Pure-Dart domain models and the exact JC-BEST Schools 10-parameter rubric.
library;

import '../utils/duration_formatter.dart';

enum AssessmentCategory {
  nurseryPrimary,
  secondary,
  nightSchool,
  saturdaySchool,
}

extension AssessmentCategoryX on AssessmentCategory {
  String get label {
    switch (this) {
      case AssessmentCategory.nurseryPrimary:
        return 'Nursery / Primary';
      case AssessmentCategory.secondary:
        return 'Secondary';
      case AssessmentCategory.nightSchool:
        return 'Night School';
      case AssessmentCategory.saturdaySchool:
        return 'Saturday School';
    }
  }

  String get shortLabel {
    switch (this) {
      case AssessmentCategory.nurseryPrimary:
        return 'Nur / Pri';
      case AssessmentCategory.secondary:
        return 'Secondary';
      case AssessmentCategory.nightSchool:
        return 'Night';
      case AssessmentCategory.saturdaySchool:
        return 'Saturday';
    }
  }

  String get scheduleType {
    switch (this) {
      case AssessmentCategory.nurseryPrimary:
      case AssessmentCategory.secondary:
        return 'Weekday Weighted';
      case AssessmentCategory.nightSchool:
      case AssessmentCategory.saturdaySchool:
        return 'Special Direct Avg';
    }
  }

  bool get isWeighted {
    switch (this) {
      case AssessmentCategory.nurseryPrimary:
      case AssessmentCategory.secondary:
        return true;
      case AssessmentCategory.nightSchool:
      case AssessmentCategory.saturdaySchool:
        return false;
    }
  }
}

enum RatingBand {
  poor,
  fair,
  average,
  veryGood,
  excellent,
}

extension RatingBandX on RatingBand {
  String get label {
    switch (this) {
      case RatingBand.poor:
        return 'Poor';
      case RatingBand.fair:
        return 'Fair';
      case RatingBand.average:
        return 'Average';
      case RatingBand.veryGood:
        return 'Very Good';
      case RatingBand.excellent:
        return 'Excellent';
    }
  }

  /// Evaluates a 0.0 - 4.0 score using the exact Excel header scale:
  /// (Below 1) poor; (1.0 - 1.9) fair; (2.0 - 2.4) average;
  /// (2.5 - 3.4) very good; (3.5 - 4.0) excellent.
  static RatingBand fromSubScore(double score) {
    if (score < 1.0) return RatingBand.poor;
    if (score < 2.0) return RatingBand.fair;
    if (score < 2.5) return RatingBand.average;
    if (score < 3.5) return RatingBand.veryGood;
    return RatingBand.excellent;
  }

  /// Evaluates a parameter raw average (normalized to 0 - 4 scale).
  static RatingBand fromParameterAverage(double rawScore, int subCount) {
    if (subCount <= 0) return RatingBand.poor;
    return fromSubScore(rawScore / subCount);
  }
}

class SubParameter {
  const SubParameter({
    required this.index,
    required this.title,
  });

  final int index;
  final String title;
}

class AssessmentParameter {
  const AssessmentParameter({
    required this.number,
    required this.title,
    required this.shortHeader,
    required this.unitWeight,
    required this.subParameters,
  });

  final int number; // 1..10
  final String title;
  final String shortHeader; // Matches FIRST TERM 2627 TEACHER'S APPRAISAL
  final int unitWeight;
  final List<SubParameter> subParameters;

  double get maxRawScore => subParameters.length * 4.0;
}

/// Exact 10 parameters (49 sub-parameters) from
/// `Ifeanyi Okeke week 7.xlsx` (MONDAY) and `FIRST TERM 2627 TEACHER'S APPRAISAL (2).xlsx`.
const List<AssessmentParameter> kAssessmentRubric = [
  AssessmentParameter(
    number: 1,
    title: 'Appearance',
    shortHeader: 'APP-2',
    unitWeight: 2,
    subParameters: [
      SubParameter(index: 0, title: 'Decent dressing & hairstyle'),
      SubParameter(index: 1, title: 'Welcoming demeanor'),
      SubParameter(index: 2, title: 'Neatness'),
      SubParameter(index: 3, title: 'Confidence'),
      SubParameter(index: 4, title: 'Professional outlook'),
    ],
  ),
  AssessmentParameter(
    number: 2,
    title: 'Tutorial Time Management',
    shortHeader: 'TIME-4',
    unitWeight: 4,
    subParameters: [
      SubParameter(index: 0, title: 'Measurable and achievable objectives'),
      SubParameter(index: 1, title: 'Structure and sequence of objectives'),
      SubParameter(index: 2, title: 'Clear and communicable objectives'),
      SubParameter(index: 3, title: 'Balanced pacing activities'),
      SubParameter(index: 4, title: 'Good coverage'),
    ],
  ),
  AssessmentParameter(
    number: 3,
    title: 'Class Management & Discipline',
    shortHeader: 'CLASS.M-7',
    unitWeight: 7,
    subParameters: [
      SubParameter(index: 0, title: 'Clean and well arranged classroom'),
      SubParameter(index: 1, title: 'Effective class control'),
      SubParameter(index: 2, title: 'Regulated question and answering'),
      SubParameter(index: 3, title: 'Use of Instructional material'),
      SubParameter(index: 4, title: 'Good sitting posture and attentiveness'),
    ],
  ),
  AssessmentParameter(
    number: 4,
    title: 'Teaching Knowledge & Job Communication',
    shortHeader: 'TEACH.K-7',
    unitWeight: 7,
    subParameters: [
      SubParameter(
        index: 0,
        title: 'Audible, clarity of word and board usage',
      ),
      SubParameter(index: 1, title: 'Good evaluation techniques'),
      SubParameter(index: 2, title: 'Reward as a motivational tool'),
      SubParameter(index: 3, title: 'Emphasis with illustration on objective'),
      SubParameter(index: 4, title: 'Application with several techniques'),
    ],
  ),
  AssessmentParameter(
    number: 5,
    title: 'Critical Thinking',
    shortHeader: 'CRIT.THI-4',
    unitWeight: 4,
    subParameters: [
      SubParameter(index: 0, title: 'Self regulation and explanation'),
      SubParameter(index: 1, title: 'Analysis'),
      SubParameter(index: 2, title: 'Synthesis'),
      SubParameter(index: 3, title: 'Inference/deductions'),
      SubParameter(index: 4, title: 'Evaluations'),
    ],
  ),
  AssessmentParameter(
    number: 6,
    title: 'Knowledge of Teaching Topic',
    shortHeader: 'KNOW TOP-7',
    unitWeight: 7,
    subParameters: [
      SubParameter(index: 0, title: 'Subject Mastery'),
      SubParameter(index: 1, title: 'Subject terminology and usage'),
      SubParameter(
        index: 2,
        title: 'Use of examples from standard exams (WAEC, NECO, JAMB)',
      ),
      SubParameter(index: 3, title: 'Well defined application to everyday life'),
      SubParameter(index: 4, title: 'Quality referencing note'),
    ],
  ),
  AssessmentParameter(
    number: 7,
    title: "Focus on Pupil/Student's Satisfaction",
    shortHeader: 'FOCUS STU-5',
    unitWeight: 5,
    subParameters: [
      SubParameter(index: 0, title: 'Answering with good illustration'),
      SubParameter(index: 1, title: 'Non-ambiguous words'),
      SubParameter(index: 2, title: 'Proper use of eye contact'),
      SubParameter(index: 3, title: 'Paying attention to every part of the class'),
      SubParameter(index: 4, title: 'Active involvement of all students'),
    ],
  ),
  AssessmentParameter(
    number: 8,
    title: 'Value Addition / Innovation',
    shortHeader: 'VALUE AD-4',
    unitWeight: 4,
    subParameters: [
      SubParameter(index: 0, title: 'Appropriate instructional material'),
      SubParameter(
        index: 1,
        title: 'Use of visual aids (Video/Pictures/Live presentation)',
      ),
      SubParameter(index: 2, title: 'Innovation'),
      SubParameter(index: 3, title: 'Presentation to explain concept'),
    ],
  ),
  AssessmentParameter(
    number: 9,
    title: 'Flexible Grouping',
    shortHeader: 'FLEX.GRP-4',
    unitWeight: 4,
    subParameters: [
      SubParameter(index: 0, title: 'Group size of five at most'),
      SubParameter(index: 1, title: 'Gender mixture'),
      SubParameter(index: 2, title: 'Mixed intelligence'),
      SubParameter(index: 3, title: 'Focused on the challenged students'),
      SubParameter(index: 4, title: 'Student facilitation/independency'),
    ],
  ),
  AssessmentParameter(
    number: 10,
    title: 'Output Quality of Work / Note Checking',
    shortHeader: 'NOTE CHE-6',
    unitWeight: 6,
    subParameters: [
      SubParameter(index: 0, title: 'Content and tutorial delivery'),
      SubParameter(index: 1, title: 'Quality written note'),
      SubParameter(index: 2, title: 'Inspection on sample notes'),
      SubParameter(index: 3, title: 'Matching scheme & content'),
      SubParameter(index: 4, title: 'Home work on selected topic'),
    ],
  ),
];

enum OfficerRole {
  directorateOfficer,
  headOfAssessment,
}

class DirectorateOfficer {
  const DirectorateOfficer({
    required this.id,
    required this.name,
    this.role = OfficerRole.directorateOfficer,
  });

  final String id;
  final String name;
  final OfficerRole role;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'role': role.name,
      };

  factory DirectorateOfficer.fromJson(Map<String, dynamic> json) {
    return DirectorateOfficer(
      id: json['id'] as String,
      name: json['name'] as String,
      role: OfficerRole.values.firstWhere(
        (r) => r.name == json['role'],
        orElse: () => OfficerRole.directorateOfficer,
      ),
    );
  }
}

class TeacherProfile {
  const TeacherProfile({
    required this.id,
    required this.name,
    required this.category,
    required this.department,
    this.subjectHint = '',
    this.code = '',
    this.leadershipRole = '',
    this.isHod = false,
    this.isHeadStaff = false,
  });

  final String id;
  final String name;
  final AssessmentCategory category;
  final String department;
  final String subjectHint;

  /// Teacher allocation code (e.g. `PRI 12`, `SEC 44`, `1B`).
  final String code;

  /// Leadership role code (e.g. `HOD`, `VICE_PRINCIPAL_JUNIOR_SECONDARY`,
  /// `VICE_PRINCIPAL_SENIOR_SECONDARY`, `HEAD_TEACHER_JUNIOR_PRIMARY`,
  /// `HEAD_TEACHER_SENIOR_PRIMARY`).
  final String leadershipRole;
  final bool isHod;

  /// HODs and Principals/Head Teachers are automatically Head Staff.
  final bool isHeadStaff;

  bool get isPrincipalOrHeadTeacher =>
      leadershipRole.contains('VICE_PRINCIPAL') ||
      leadershipRole.contains('HEAD_TEACHER');

  TeacherProfile copyWith({
    String? id,
    String? name,
    AssessmentCategory? category,
    String? department,
    String? subjectHint,
    String? code,
    String? leadershipRole,
    bool? isHod,
    bool? isHeadStaff,
  }) {
    final nextLead = leadershipRole ?? this.leadershipRole;
    final nextHod = isHod ?? (nextLead == 'HOD' || this.isHod);
    final nextHead = isHeadStaff ?? (nextHod || nextLead.isNotEmpty || this.isHeadStaff);
    return TeacherProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      department: department ?? this.department,
      subjectHint: subjectHint ?? this.subjectHint,
      code: code ?? this.code,
      leadershipRole: nextLead,
      isHod: nextHod,
      isHeadStaff: nextHead,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category.name,
        'department': department,
        'subjectHint': subjectHint,
        'code': code,
        'leadershipRole': leadershipRole,
        'isHod': isHod,
        'isHeadStaff': isHeadStaff,
      };

  factory TeacherProfile.fromJson(Map<String, dynamic> json) {
    final lead = (json['leadershipRole'] as String?) ?? '';
    final hod = (json['isHod'] as bool?) ?? (lead == 'HOD');
    final head = (json['isHeadStaff'] as bool?) ?? (hod || lead.isNotEmpty);
    return TeacherProfile(
      id: json['id'] as String,
      name: json['name'] as String,
      category: AssessmentCategory.values.firstWhere(
        (c) => c.name == json['category'],
        orElse: () => AssessmentCategory.nurseryPrimary,
      ),
      department: json['department'] as String,
      subjectHint: (json['subjectHint'] as String?) ?? '',
      code: (json['code'] as String?) ?? '',
      leadershipRole: lead,
      isHod: hod,
      isHeadStaff: head,
    );
  }
}

enum DurationCompliance {
  underMin,
  onTarget,
  overMax,
  unrecorded,
}

extension DurationComplianceX on DurationCompliance {
  String get label {
    switch (this) {
      case DurationCompliance.underMin:
        return 'Under 15m';
      case DurationCompliance.onTarget:
        return '15–40m';
      case DurationCompliance.overMax:
        return 'Over 40m';
      case DurationCompliance.unrecorded:
        return '—';
    }
  }
}

class AssessmentSubmission {
  AssessmentSubmission({
    required this.id,
    required this.teacherId,
    required this.officerName,
    required this.category,
    required this.weekNumber,
    required this.cycleNumber,
    required this.dayOfWeek,
    required this.date,
    this.classRoom = '',
    this.subject = '',
    this.isAbsent = false,
    required Map<int, List<double>> subScores,
    this.notes = '',
    this.teacherCode = '',
    this.officerId = '',
    this.allocationId,
    this.isDraft = false,
    this.synced = true,
    this.enteredTeacherName = '',
    this.matchedTeacherName = '',
    this.canonicalTeacherKey = '',
    this.staffId,
    this.matchConfidence = 1.0,
    this.department = '',
    this.classId,
    this.subjectId,
    this.termTitle = '',
    this.startedAt,
    this.completedAt,
    this.durationSeconds = 0,
    this.isQueuedOffline = false,
    this.assessmentContext = 'class_assessment',
    this.submissionMethod = 'app',
    this.photoAttachments = const [],
    this.teacherNameSnapshot = '',
    this.teacherCodeSnapshot = '',
  }) : subScores = {
          for (final entry in subScores.entries)
            entry.key: List<double>.unmodifiable(entry.value),
        };

  final String id;
  final String teacherId;
  final String officerName;
  final AssessmentCategory category;
  final int weekNumber;
  final int cycleNumber;
  final String dayOfWeek;
  final DateTime date;
  final String classRoom;
  final String subject;
  final bool isAbsent;

  /// Key = 0..9 parameter index, Value = list of sub-parameter scores (0.0..4.0).
  final Map<int, List<double>> subScores;
  final String notes;
  final String teacherCode;
  final String officerId;
  final String? allocationId;
  final bool isDraft;
  final bool synced;
  final String enteredTeacherName;
  final String matchedTeacherName;
  final String canonicalTeacherKey;
  final String? staffId;
  final double matchConfidence;
  final String department;
  final String? classId;
  final String? subjectId;
  final String termTitle;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final int durationSeconds;

  /// Type 1 draft: Officer tapped Submit while offline -> locked from editing,
  /// auto-syncs when online. Type 2 draft (`isDraft == true && !isQueuedOffline`):
  /// Officer tapped Save Draft -> editable via Continue Session, timer continues.
  final bool isQueuedOffline;

  /// Identifies whether this assessment took place in `'control_room'` (no timing limits)
  /// or `'class_assessment'` (15-30m target compliance).
  final String assessmentContext;

  /// Records how this assessment was submitted: `'app'` (in-app form) or
  /// `'excel_upload'` (uploaded via Daily Assessment Excel sheet).
  final String submissionMethod;

  /// Optional camera/gallery observation photos encoded as JPEG base64 strings.
  final List<String> photoAttachments;

  /// Immutable teacher name/code snapshots retained even if the staff row is deleted.
  final String teacherNameSnapshot;
  final String teacherCodeSnapshot;

  String get effectiveTeacherNameSnapshot => teacherNameSnapshot.trim().isNotEmpty
      ? teacherNameSnapshot.trim()
      : (matchedTeacherName.trim().isNotEmpty
          ? matchedTeacherName.trim()
          : enteredTeacherName.trim());

  String get effectiveTeacherCodeSnapshot => teacherCodeSnapshot.trim().isNotEmpty
      ? teacherCodeSnapshot.trim()
      : teacherCode.trim();

  AssessmentSubmission copyWithoutStaffLink() {
    return AssessmentSubmission(
      id: id,
      teacherId: teacherId,
      officerName: officerName,
      category: category,
      weekNumber: weekNumber,
      cycleNumber: cycleNumber,
      dayOfWeek: dayOfWeek,
      date: date,
      classRoom: classRoom,
      subject: subject,
      isAbsent: isAbsent,
      subScores: subScores,
      notes: notes,
      teacherCode: teacherCode,
      officerId: officerId,
      allocationId: allocationId,
      isDraft: isDraft,
      synced: synced,
      enteredTeacherName: enteredTeacherName,
      matchedTeacherName: matchedTeacherName,
      canonicalTeacherKey: canonicalTeacherKey,
      staffId: null,
      matchConfidence: matchConfidence,
      department: department,
      classId: classId,
      subjectId: subjectId,
      termTitle: termTitle,
      startedAt: startedAt,
      completedAt: completedAt,
      durationSeconds: durationSeconds,
      isQueuedOffline: isQueuedOffline,
      assessmentContext: assessmentContext,
      submissionMethod: submissionMethod,
      photoAttachments: photoAttachments,
      teacherNameSnapshot: effectiveTeacherNameSnapshot,
      teacherCodeSnapshot: effectiveTeacherCodeSnapshot,
    );
  }

  static const String contextManualReviewPending = 'manual_review_pending';
  static const String contextManualReviewSavedLater = 'manual_review_later';

  bool get isControlRoom => assessmentContext == 'control_room';
  bool get isManualReview =>
      assessmentContext == contextManualReviewPending ||
      assessmentContext == contextManualReviewSavedLater ||
      id.startsWith('rev_');
  bool get isSavedForLaterReview =>
      assessmentContext == contextManualReviewSavedLater;
  bool get isExcelUpload =>
      submissionMethod == 'excel_upload' ||
      assessmentContext == 'excel_upload';
  String get methodBadgeLabel => isExcelUpload ? 'Excel Upload' : 'In-App';

  static const int minCompliantSeconds = 15 * 60;
  static const int maxCompliantSeconds = 40 * 60;

  int get effectiveDurationSeconds {
    if (durationSeconds > 0) {
      return isDraft && !isQueuedOffline
          ? durationSeconds.clamp(0, DurationFormatter.maxDraftSessionSeconds)
          : durationSeconds;
    }
    if (startedAt != null && completedAt != null) {
      return completedAt!.difference(startedAt!).inSeconds.clamp(0, 86400);
    }
    if (startedAt != null && isDraft && !isQueuedOffline) {
      return DateTime.now()
          .toUtc()
          .difference(startedAt!)
          .inSeconds
          .clamp(0, DurationFormatter.maxDraftSessionSeconds);
    }
    return 0;
  }

  String get formattedDuration {
    final secs = effectiveDurationSeconds;
    if (secs <= 0 && startedAt == null) return '—';
    return DurationFormatter.formatSeconds(secs);
  }

  DurationCompliance get durationCompliance {
    final secs = effectiveDurationSeconds;
    if (secs <= 0 && startedAt == null) return DurationCompliance.unrecorded;
    if (isControlRoom) return DurationCompliance.onTarget;
    if (secs < minCompliantSeconds) return DurationCompliance.underMin;
    if (secs > maxCompliantSeconds) return DurationCompliance.overMax;
    return DurationCompliance.onTarget;
  }

  /// Raw sum for parameter [paramIndex] (0..9). Returns 0.0 if absent.
  double rawParameterTotal(int paramIndex) {
    if (isAbsent) return 0.0;
    final list = subScores[paramIndex];
    if (list == null || list.isEmpty) return 0.0;
    var sum = 0.0;
    for (final v in list) {
      sum += v;
    }
    return sum;
  }

  /// All 10 raw parameter totals in order.
  List<double> get allRawParameterTotals =>
      List<double>.generate(kAssessmentRubric.length, rawParameterTotal);

  double get totalRawScore {
    if (isAbsent) return 0.0;
    var sum = 0.0;
    for (var i = 0; i < kAssessmentRubric.length; i++) {
      sum += rawParameterTotal(i);
    }
    return sum;
  }

  /// Builds a submission directly from 10 pre-collated parameter totals
  /// (for importing historical Excel collation rows).
  factory AssessmentSubmission.fromParameterTotals({
    required String id,
    required String teacherId,
    required String officerName,
    required AssessmentCategory category,
    required int weekNumber,
    required int cycleNumber,
    required String dayOfWeek,
    required DateTime date,
    String classRoom = '',
    String subject = '',
    bool isAbsent = false,
    required List<double> parameterTotals,
    String notes = '',
    String teacherCode = '',
    String officerId = '',
    String? allocationId,
    bool isDraft = false,
    bool synced = true,
    String enteredTeacherName = '',
    String matchedTeacherName = '',
    String canonicalTeacherKey = '',
    String? staffId,
    double matchConfidence = 1.0,
    String department = '',
    String? classId,
    String? subjectId,
  }) {
    assert(parameterTotals.length == kAssessmentRubric.length);
    final map = <int, List<double>>{};
    for (var i = 0; i < kAssessmentRubric.length; i++) {
      final count = kAssessmentRubric[i].subParameters.length;
      final each = isAbsent ? 0.0 : parameterTotals[i] / count;
      map[i] = List<double>.filled(count, each);
    }
    return AssessmentSubmission(
      id: id,
      teacherId: teacherId,
      officerName: officerName,
      category: category,
      weekNumber: weekNumber,
      cycleNumber: cycleNumber,
      dayOfWeek: dayOfWeek,
      date: date,
      classRoom: classRoom,
      subject: subject,
      isAbsent: isAbsent,
      subScores: map,
      notes: notes,
      teacherCode: teacherCode,
      officerId: officerId,
      allocationId: allocationId,
      isDraft: isDraft,
      synced: synced,
      enteredTeacherName: enteredTeacherName,
      matchedTeacherName: matchedTeacherName,
      canonicalTeacherKey: canonicalTeacherKey,
      staffId: staffId,
      matchConfidence: matchConfidence,
      department: department,
      classId: classId,
      subjectId: subjectId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'teacherId': teacherId,
        'teacherCode': teacherCode,
        'officerId': officerId,
        'allocationId': allocationId,
        'officerName': officerName,
        'category': category.name,
        'weekNumber': weekNumber,
        'cycleNumber': cycleNumber,
        'dayOfWeek': dayOfWeek,
        'date': date.toIso8601String(),
        'classRoom': classRoom,
        'subject': subject,
        'isAbsent': isAbsent,
        'subScores': {
          for (final e in subScores.entries) e.key.toString(): e.value,
        },
        'notes': notes,
        'isDraft': isDraft,
        'synced': synced,
        'enteredTeacherName': enteredTeacherName,
        'matchedTeacherName': matchedTeacherName,
        'canonicalTeacherKey': canonicalTeacherKey,
        'staffId': staffId,
        'matchConfidence': matchConfidence,
        'department': department,
        'classId': classId,
        'subjectId': subjectId,
        'termTitle': termTitle,
        'startedAt': startedAt?.toIso8601String(),
        'completedAt': completedAt?.toIso8601String(),
        'durationSeconds': durationSeconds,
        'isQueuedOffline': isQueuedOffline,
        'assessmentContext': assessmentContext,
        'submissionMethod': submissionMethod,
        'photoAttachments': photoAttachments,
        'teacherNameSnapshot': effectiveTeacherNameSnapshot,
        'teacherCodeSnapshot': effectiveTeacherCodeSnapshot,
      };

  factory AssessmentSubmission.fromJson(Map<String, dynamic> json) {
    final rawMap = json['subScores'] as Map<String, dynamic>? ?? {};
    final parsed = <int, List<double>>{};
    for (final e in rawMap.entries) {
      parsed[int.parse(e.key)] =
          (e.value as List<dynamic>).map((n) => (n as num).toDouble()).toList();
    }
    return AssessmentSubmission(
      id: json['id'] as String,
      teacherId: json['teacherId'] as String,
      officerName: json['officerName'] as String,
      category: AssessmentCategory.values.firstWhere(
        (c) => c.name == json['category'],
        orElse: () => AssessmentCategory.nurseryPrimary,
      ),
      weekNumber: json['weekNumber'] as int,
      cycleNumber: json['cycleNumber'] as int,
      dayOfWeek: json['dayOfWeek'] as String,
      date: DateTime.parse(json['date'] as String),
      classRoom: (json['classRoom'] as String?) ?? '',
      subject: (json['subject'] as String?) ?? '',
      isAbsent: (json['isAbsent'] as bool?) ?? false,
      subScores: parsed,
      notes: (json['notes'] as String?) ?? '',
      teacherCode: (json['teacherCode'] as String?) ?? '',
      officerId: (json['officerId'] as String?) ?? '',
      allocationId: json['allocationId'] as String?,
      isDraft: (json['isDraft'] as bool?) ?? false,
      synced: (json['synced'] as bool?) ?? true,
      enteredTeacherName: (json['enteredTeacherName'] as String?) ?? '',
      matchedTeacherName: (json['matchedTeacherName'] as String?) ?? '',
      canonicalTeacherKey: (json['canonicalTeacherKey'] as String?) ?? '',
      staffId: json['staffId'] as String?,
      matchConfidence: (json['matchConfidence'] as num?)?.toDouble() ?? 1.0,
      department: (json['department'] as String?) ?? '',
      classId: json['classId'] as String?,
      subjectId: json['subjectId'] as String?,
      termTitle: (json['termTitle'] as String?) ?? '',
      startedAt: json['startedAt'] != null
          ? DateTime.tryParse(json['startedAt'] as String)
          : null,
      completedAt: json['completedAt'] != null
          ? DateTime.tryParse(json['completedAt'] as String)
          : null,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      isQueuedOffline: (json['isQueuedOffline'] as bool?) ?? false,
      assessmentContext:
          (json['assessmentContext'] as String?) ?? 'class_assessment',
      submissionMethod: (json['submissionMethod'] as String?) ??
          (((json['assessmentContext'] as String?) == 'excel_upload')
              ? 'excel_upload'
              : 'app'),
      photoAttachments: ((json['photoAttachments'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      teacherNameSnapshot: (json['teacherNameSnapshot'] as String?) ?? '',
      teacherCodeSnapshot: (json['teacherCodeSnapshot'] as String?) ?? '',
    );
  }
}

class AppraisalConfig {
  const AppraisalConfig({
    this.termTitle = 'FIRST TERM 2026/2027',
    this.schoolName = 'JC-BEST SCHOOLS, INTERNATIONAL',
    DateTime? termStartDate,
    this.currentWeek = 7,
    this.currentCycle = 2,
    this.nurPriDivisor = 113.0,
    this.secDivisor = 115.0,
    this.totalWeeks = 9,
    this.activeWeekdayNames = const ['Monday', 'Tuesday', 'Wednesday', 'Thursday'],
    this.cbtDays = const ['Monday'],
    this.saturdayStartWeek = 2,
    this.saturdayEndWeek = 9,
    this.saturdayAllWeeks = const {5, 8},
    this.nightStartWeek = 2,
    this.nightEndWeek = 9,
    this.nightDays = const ['Monday', 'Tuesday', 'Thursday', 'Saturday'],
    this.locationCapacities = const {},
    this.defaultDeleteRecordsWeekThreshold = 7,
    this.visibleWeeks,
    this.androidAppUrl = '',
    this.androidAppVersion = '',
    this.androidAppNotes = '',
  }) : _termStartDate = termStartDate;

  final String termTitle;
  final String schoolName;
  final DateTime? _termStartDate;
  DateTime get termStartDate => _termStartDate ?? DateTime(2026, 9, 14);
  final int currentWeek;
  final int currentCycle;

  /// Exact Excel denominator for Nursery/Primary weighted formula: `4 / 113`.
  final double nurPriDivisor;

  /// Exact Excel denominator for Secondary weighted formula: `4 / 115`.
  final double secDivisor;

  /// Exact number of active assessment weeks configured in Admin Config (e.g., 9).
  final int totalWeeks;

  /// Active weekday assessment days (e.g. Mon..Thu).
  final List<String> activeWeekdayNames;

  /// Configured CBT day(s) (`Monday`, `Tuesday`, `Wednesday`, `Thursday`, `Friday`, `Saturday`).
  final List<String> cbtDays;

  final int saturdayStartWeek;
  final int saturdayEndWeek;
  final Set<int> saturdayAllWeeks;
  final int nightStartWeek;
  final int nightEndWeek;
  final List<String> nightDays;

  /// Optional Admin overrides for LocationCategory base capacity (`classroomSec` -> 5, etc.).
  final Map<String, int> locationCapacities;

  /// Default minimum weeks threshold used in Bulk Teacher Deletion Consent Dialog.
  final int defaultDeleteRecordsWeekThreshold;

  /// Explicit set of weeks (1..totalWeeks) that non-admin officers are allowed
  /// to view and download sheets for. When `null`, visibility has not yet been
  /// restricted by Admin (all weeks 1..totalWeeks are visible). When non-null
  /// (including empty `{}`), ONLY the weeks inside this set are visible to users.
  final Set<int>? visibleWeeks;

  /// Owner-managed Android APK download metadata stored inside `allocation_config`.
  final String androidAppUrl;
  final String androidAppVersion;
  final String androidAppNotes;

  /// Returns `true` when [weekNumber] is the current calendar week, a past
  /// week, or the upcoming week starting within the next 3 days (Fri–Sun,
  /// West Africa Time UTC+1), so officers never see an empty allocation if an
  /// admin forgets to manually open the next week.
  bool isWeekAutoOpened(int weekNumber, {DateTime? now}) {
    if (weekNumber < 1 || weekNumber > totalWeeks) return false;
    final ref = now ?? DateTime.now().toUtc().add(const Duration(hours: 1));
    final activeWeek = weekForDate(ref);
    if (weekNumber <= activeWeek) return true;
    return ref.weekday >= DateTime.friday && weekNumber == activeWeek + 1;
  }

  bool isWeekVisibleToOfficers(int weekNumber, {DateTime? now}) {
    if (isWeekAutoOpened(weekNumber, now: now)) return true;
    final allowed = visibleWeeks;
    if (allowed == null) return true;
    return allowed.contains(weekNumber);
  }

  Set<int> get effectiveVisibleWeeks {
    final base =
        visibleWeeks ?? Set<int>.from(List.generate(totalWeeks, (i) => i + 1));
    final result = Set<int>.from(base);
    for (var wk = 1; wk <= totalWeeks; wk++) {
      if (isWeekAutoOpened(wk)) {
        result.add(wk);
      }
    }
    return result;
  }

  String get cbtDaysSummary {
    if (cbtDays.isEmpty) return 'None';
    String shortDay(String d) {
      final u = d.trim().toLowerCase();
      if (u.startsWith('mon')) return 'Mon';
      if (u.startsWith('tue')) return 'Tue';
      if (u.startsWith('wed')) return 'Wed';
      if (u.startsWith('thu')) return 'Thu';
      if (u.startsWith('fri')) return 'Fri';
      if (u.startsWith('sat') || u.startsWith('sun')) return 'Sat/Sun';
      return d;
    }

    return cbtDays.map(shortDay).join(', ');
  }

  Map<String, dynamic> toAllocationConfigJson() => {
        'total_weeks': totalWeeks,
        'active_weekday_names': activeWeekdayNames,
        'cbt_days': cbtDays,
        'saturday_start_week': saturdayStartWeek,
        'saturday_end_week': saturdayEndWeek,
        'saturday_all_weeks': saturdayAllWeeks.toList()..sort(),
        'night_start_week': nightStartWeek,
        'night_end_week': nightEndWeek,
        'night_days': nightDays,
        'location_capacities': locationCapacities,
        'delete_records_week_threshold': defaultDeleteRecordsWeekThreshold,
        if (visibleWeeks != null)
          'visible_weeks': (visibleWeeks!.toList()..sort()),
        if (androidAppUrl.trim().isNotEmpty ||
            androidAppVersion.trim().isNotEmpty ||
            androidAppNotes.trim().isNotEmpty)
          'android_app': {
            'download_url': androidAppUrl.trim(),
            'version': androidAppVersion.trim(),
            'notes': androidAppNotes.trim(),
          },
      };

  static AppraisalConfig fromConfigMaps({
    required String schoolName,
    required String termTitle,
    DateTime? termStartDate,
    int currentWeek = 1,
    int currentCycle = 1,
    double nurPriDivisor = 113.0,
    double secDivisor = 115.0,
    Map<String, dynamic>? allocationConfig,
  }) {
    final ac = allocationConfig ?? const <String, dynamic>{};
    final totalWks = ((ac['total_weeks'] as num?)?.toInt() ?? 9).clamp(1, 11);
    final rawDays = (ac['active_weekday_names'] as List<dynamic>?)
        ?.map((e) => e.toString())
        .where((e) => e.trim().isNotEmpty)
        .toList();
    final rawCbt = (ac['cbt_days'] as List<dynamic>?)
        ?.map((e) => e.toString())
        .where((e) => e.trim().isNotEmpty)
        .toList();
    final rawSatAll = (ac['saturday_all_weeks'] as List<dynamic>?)
        ?.map((e) => (e as num).toInt())
        .where((w) => w >= 1 && w <= 11)
        .toSet();
    final rawNightDays = (ac['night_days'] as List<dynamic>?)
        ?.map((e) => e.toString())
        .where((e) => e.trim().isNotEmpty)
        .toList();
    final rawCaps = <String, int>{};
    if (ac['location_capacities'] is Map) {
      (ac['location_capacities'] as Map).forEach((k, v) {
        if (v is num && v.toInt() > 0) {
          rawCaps[k.toString()] = v.toInt();
        }
      });
    }
    Set<int>? parsedVisibleWeeks;
    if (ac.containsKey('visible_weeks') && ac['visible_weeks'] is List) {
      parsedVisibleWeeks = (ac['visible_weeks'] as List<dynamic>)
          .map((e) => (e as num).toInt())
          .where((w) => w >= 1 && w <= 14)
          .toSet();
    }
    return AppraisalConfig(
      schoolName: schoolName,
      termTitle: termTitle,
      termStartDate: termStartDate,
      currentWeek: currentWeek,
      currentCycle: currentCycle,
      nurPriDivisor: nurPriDivisor,
      secDivisor: secDivisor,
      totalWeeks: totalWks,
      activeWeekdayNames: rawDays != null && rawDays.isNotEmpty
          ? rawDays
          : const ['Monday', 'Tuesday', 'Wednesday', 'Thursday'],
      cbtDays: rawCbt ?? const ['Monday'],
      saturdayStartWeek:
          ((ac['saturday_start_week'] as num?)?.toInt() ?? 2).clamp(1, totalWks),
      saturdayEndWeek:
          ((ac['saturday_end_week'] as num?)?.toInt() ?? totalWks)
              .clamp(1, totalWks),
      saturdayAllWeeks: rawSatAll ?? const {5, 8},
      nightStartWeek:
          ((ac['night_start_week'] as num?)?.toInt() ?? 2).clamp(1, totalWks),
      nightEndWeek:
          ((ac['night_end_week'] as num?)?.toInt() ?? totalWks)
              .clamp(1, totalWks),
      nightDays: rawNightDays != null && rawNightDays.isNotEmpty
          ? rawNightDays
          : const ['Monday', 'Tuesday', 'Thursday', 'Saturday'],
      locationCapacities: rawCaps,
      defaultDeleteRecordsWeekThreshold:
          ((ac['delete_records_week_threshold'] as num?)?.toInt() ?? 7)
              .clamp(1, 14),
      visibleWeeks: parsedVisibleWeeks,
      androidAppUrl: (ac['android_app'] is Map)
          ? (ac['android_app']['download_url'] ?? '').toString().trim()
          : '',
      androidAppVersion: (ac['android_app'] is Map)
          ? (ac['android_app']['version'] ?? '').toString().trim()
          : '',
      androidAppNotes: (ac['android_app'] is Map)
          ? (ac['android_app']['notes'] ?? '').toString().trim()
          : '',
    );
  }

  double divisorFor(AssessmentCategory category) {
    switch (category) {
      case AssessmentCategory.nurseryPrimary:
        return nurPriDivisor;
      case AssessmentCategory.secondary:
        return secDivisor;
      case AssessmentCategory.nightSchool:
      case AssessmentCategory.saturdaySchool:
        return 1.0;
    }
  }

  /// Week 1 is always the week the term commences ([termStartDate]).
  int weekForDate(DateTime date) {
    final startMidnight = DateTime(
      termStartDate.year,
      termStartDate.month,
      termStartDate.day,
    );
    final week1Monday = startMidnight.subtract(
      Duration(days: startMidnight.weekday - DateTime.monday),
    );
    final target = DateTime(date.year, date.month, date.day);
    final diffDays = target.difference(week1Monday).inDays;
    if (diffDays < 0) return 1;
    return (diffDays ~/ 7 + 1).clamp(1, 14);
  }

  AppraisalConfig copyWith({
    String? termTitle,
    String? schoolName,
    DateTime? termStartDate,
    int? currentWeek,
    int? currentCycle,
    double? nurPriDivisor,
    double? secDivisor,
    int? totalWeeks,
    List<String>? activeWeekdayNames,
    List<String>? cbtDays,
    int? saturdayStartWeek,
    int? saturdayEndWeek,
    Set<int>? saturdayAllWeeks,
    int? nightStartWeek,
    int? nightEndWeek,
    List<String>? nightDays,
    Map<String, int>? locationCapacities,
    int? defaultDeleteRecordsWeekThreshold,
    Set<int>? visibleWeeks,
    bool clearVisibleWeeks = false,
    String? androidAppUrl,
    String? androidAppVersion,
    String? androidAppNotes,
  }) {
    final nextTotalWeeks = (totalWeeks ?? this.totalWeeks).clamp(1, 11);
    return AppraisalConfig(
      termTitle: termTitle ?? this.termTitle,
      schoolName: schoolName ?? this.schoolName,
      termStartDate: termStartDate ?? this.termStartDate,
      currentWeek: currentWeek ?? this.currentWeek,
      currentCycle: currentCycle ?? this.currentCycle,
      nurPriDivisor: nurPriDivisor ?? this.nurPriDivisor,
      secDivisor: secDivisor ?? this.secDivisor,
      totalWeeks: nextTotalWeeks,
      activeWeekdayNames: activeWeekdayNames ?? this.activeWeekdayNames,
      cbtDays: cbtDays ?? this.cbtDays,
      saturdayStartWeek:
          (saturdayStartWeek ?? this.saturdayStartWeek).clamp(1, nextTotalWeeks),
      saturdayEndWeek:
          (saturdayEndWeek ?? this.saturdayEndWeek).clamp(1, nextTotalWeeks),
      saturdayAllWeeks: saturdayAllWeeks ?? this.saturdayAllWeeks,
      nightStartWeek:
          (nightStartWeek ?? this.nightStartWeek).clamp(1, nextTotalWeeks),
      nightEndWeek:
          (nightEndWeek ?? this.nightEndWeek).clamp(1, nextTotalWeeks),
      nightDays: nightDays ?? this.nightDays,
      locationCapacities: locationCapacities ?? this.locationCapacities,
      defaultDeleteRecordsWeekThreshold: (defaultDeleteRecordsWeekThreshold ??
              this.defaultDeleteRecordsWeekThreshold)
          .clamp(1, 14),
      visibleWeeks: clearVisibleWeeks
          ? null
          : (visibleWeeks ?? this.visibleWeeks),
      androidAppUrl: androidAppUrl ?? this.androidAppUrl,
      androidAppVersion: androidAppVersion ?? this.androidAppVersion,
      androidAppNotes: androidAppNotes ?? this.androidAppNotes,
    );
  }
}

class CycleScoreSummary {
  const CycleScoreSummary({
    required this.cycleNumber,
    required this.evaluatorCount,
    required this.absentCount,
    required this.meanRawByParameter,
    required this.finalByParameter,
    required this.total,
    required this.average,
  });

  final int cycleNumber;
  final int evaluatorCount;
  final int absentCount;
  final List<double> meanRawByParameter; // length 10
  final List<double> finalByParameter; // length 10 (weighted for weekday, raw mean for special)
  final double total;
  final double average;
}

class TeacherAppraisalResult {
  const TeacherAppraisalResult({
    required this.teacher,
    required this.cycles,
    required this.finalByParameter,
    required this.finalTotal,
    required this.finalAverage,
    required this.totalEvaluations,
    required this.totalAbsences,
  });

  final TeacherProfile teacher;
  final List<CycleScoreSummary> cycles;
  final List<double> finalByParameter; // length 10
  final double finalTotal;
  final double finalAverage;
  final int totalEvaluations;
  final int totalAbsences;

  bool get hasScores => totalEvaluations > 0;

  /// Normalized 0.0 - 1.0 progress for ScoreRing visualization.
  double get normalizedProgress {
    if (!hasScores) return 0.0;
    if (teacher.category.isWeighted) {
      // Typical weighted max is ~3.5 - 3.6 average (35 - 36 total), cap at 4.0.
      return (finalAverage / 4.0).clamp(0.0, 1.0);
    } else {
      // Direct raw average max is 19.6 (196 / 10).
      return (finalAverage / 19.6).clamp(0.0, 1.0);
    }
  }

  RatingBand get ratingBand {
    if (!hasScores) return RatingBand.poor;
    if (teacher.category.isWeighted) {
      // Weighted average ~0 - 4.0 scale (matches 2.5+ very good, 3.0+ excellent).
      return RatingBandX.fromSubScore(finalAverage);
    } else {
      // Direct raw average across 10 parameters (~4.9 sub-items avg).
      return RatingBandX.fromSubScore(finalAverage / 4.9);
    }
  }
}

class DepartmentAppraisalReport {
  const DepartmentAppraisalReport({
    required this.departmentName,
    required this.category,
    required this.rankedTeachers,
    required this.departmentParameterAverages,
    required this.departmentTotalAverage,
    required this.departmentOverallAverage,
    required this.assessedTeacherCount,
  });

  final String departmentName;
  final AssessmentCategory category;
  final List<TeacherAppraisalResult> rankedTeachers;
  final List<double> departmentParameterAverages; // length 10
  final double departmentTotalAverage;
  final double departmentOverallAverage;
  final int assessedTeacherCount;
}

class HodAppraisalSummary {
  const HodAppraisalSummary({
    required this.teacher,
    required this.departmentName,
    required this.hodPersonalAverage,
    required this.departmentAverage,
    required this.total,
    required this.average,
    required this.hasScores,
  });

  final TeacherProfile teacher;
  final String departmentName;
  final double hodPersonalAverage;
  final double departmentAverage;
  final double total;
  final double average;
  final bool hasScores;
}
