import 'assessment_models.dart';

/// Separate user role system exclusively for the Appraisal app (`appraisal_user_roles`),
/// completely isolated from the Compliance Management app's `public.user_roles`.
enum UserRole {
  superAdmin,
  admin,
  directorate,
}

extension UserRoleX on UserRole {
  String get dbValue {
    switch (this) {
      case UserRole.superAdmin:
        return 'appraisal_super_admin';
      case UserRole.admin:
        return 'appraisal_admin';
      case UserRole.directorate:
        return 'appraisal_officer';
    }
  }

  String get label {
    switch (this) {
      case UserRole.superAdmin:
        return 'Super Admin (Appraisal Owner)';
      case UserRole.admin:
        return 'Admin (Head of Assessment)';
      case UserRole.directorate:
        return 'Directorate Officer';
    }
  }

  static UserRole fromDb(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    if (norm == 'appraisal_super_admin' || norm == 'super_admin') {
      return UserRole.superAdmin;
    }
    if (norm == 'appraisal_admin' || norm == 'admin') {
      return UserRole.admin;
    }
    return UserRole.directorate;
  }
}

enum AccountStatus {
  active,
  suspended,
}

extension AccountStatusX on AccountStatus {
  String get dbValue => this == AccountStatus.suspended ? 'suspended' : 'active';

  String get label =>
      this == AccountStatus.suspended ? 'Suspended' : 'Active';

  static AccountStatus fromDb(String? raw) {
    return raw == 'suspended' ? AccountStatus.suspended : AccountStatus.active;
  }
}

enum DutyMode {
  controlRoom,
  classAssessment,
}

extension DutyModeX on DutyMode {
  String get dbValue =>
      this == DutyMode.controlRoom ? 'control_room' : 'class_assessment';

  String get label =>
      this == DutyMode.controlRoom ? 'Control Room' : 'Class Assessment';

  int get minQuota => this == DutyMode.controlRoom ? 7 : 5;
  int get maxQuota => this == DutyMode.controlRoom ? 8 : 6;

  static DutyMode fromDb(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    if (norm == 'control_room' || norm == 'control room') {
      return DutyMode.controlRoom;
    }
    return DutyMode.classAssessment;
  }
}

class UserProfile {
  const UserProfile({
    required this.id,
    required this.email,
    required this.fullName,
    required this.role,
    required this.dutyMode,
    required this.status,
    required this.createdAt,
    this.phone = '',
    this.biometricsEnabled = false,
    this.isOwner = false,
  });

  /// Supabase Auth `user_id` (`auth.users.id`).
  final String id;
  final String email;
  final String fullName;
  final UserRole role;
  final DutyMode dutyMode;
  final AccountStatus status;
  final DateTime createdAt;
  final String phone;
  final bool biometricsEnabled;
  final bool isOwner;

  bool get isAdmin =>
      role == UserRole.admin || role == UserRole.superAdmin || isOwner;
  bool get isActive => status == AccountStatus.active;
  bool get isSuspended => status == AccountStatus.suspended;

  UserProfile copyWith({
    String? id,
    String? email,
    String? fullName,
    UserRole? role,
    DutyMode? dutyMode,
    AccountStatus? status,
    DateTime? createdAt,
    String? phone,
    bool? biometricsEnabled,
    bool? isOwner,
  }) {
    return UserProfile(
      id: id ?? this.id,
      email: email ?? this.email,
      fullName: fullName ?? this.fullName,
      role: role ?? this.role,
      dutyMode: dutyMode ?? this.dutyMode,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      phone: phone ?? this.phone,
      biometricsEnabled: biometricsEnabled ?? this.biometricsEnabled,
      isOwner: isOwner ?? this.isOwner,
    );
  }

  Map<String, dynamic> toJson() => {
        'user_id': id,
        'email': email,
        'full_name': fullName,
        'app_role': role.dbValue,
        'duty_mode': dutyMode.dbValue,
        'status': status.dbValue,
        'phone': phone,
        'biometrics_enabled': biometricsEnabled,
        'is_owner': isOwner,
        'created_at': createdAt.toIso8601String(),
      };

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: (json['user_id'] as String?) ?? (json['id'] as String?) ?? '',
      email: (json['email'] as String?) ?? '',
      fullName: (json['full_name'] as String?) ?? (json['fullName'] as String?) ?? '',
      role: UserRoleX.fromDb(
        (json['app_role'] as String?) ?? (json['role'] as String?),
      ),
      dutyMode: DutyModeX.fromDb(
        (json['duty_mode'] as String?) ?? (json['dutyMode'] as String?),
      ),
      status: AccountStatusX.fromDb(json['status'] as String?),
      phone: (json['phone'] as String?) ?? '',
      biometricsEnabled: (json['biometrics_enabled'] as bool?) ?? false,
      isOwner: (json['is_owner'] as bool?) ?? false,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}

/// Shared `public.staff` table record.
class StaffMember {
  const StaffMember({
    required this.id,
    required this.staffCode,
    required this.name,
    required this.department,
    this.staffGroup = 'General',
    this.role = 'Staff',
    this.schoolSection = 'SENIOR_SECONDARY',
    this.assignedLocation = '',
    this.subjects = '',
    this.active = true,
  });

  final String id;
  final String staffCode;
  final String name;
  final String department;
  final String staffGroup;
  final String role;
  final String schoolSection;
  final String assignedLocation;
  final String subjects;
  final bool active;

  StaffMember copyWith({
    String? id,
    String? staffCode,
    String? name,
    String? department,
    String? staffGroup,
    String? role,
    String? schoolSection,
    String? assignedLocation,
    String? subjects,
    bool? active,
  }) {
    return StaffMember(
      id: id ?? this.id,
      staffCode: staffCode ?? this.staffCode,
      name: name ?? this.name,
      department: department ?? this.department,
      staffGroup: staffGroup ?? this.staffGroup,
      role: role ?? this.role,
      schoolSection: schoolSection ?? this.schoolSection,
      assignedLocation: assignedLocation ?? this.assignedLocation,
      subjects: subjects ?? this.subjects,
      active: active ?? this.active,
    );
  }

  AssessmentCategory inferCategory() {
    final sec = schoolSection.toUpperCase();
    final grp = staffGroup.toUpperCase();
    final code = staffCode.toUpperCase();
    if (code.startsWith('NIG') || grp.contains('NIGHT')) {
      return AssessmentCategory.nightSchool;
    }
    if (code.startsWith('SAT') || grp.contains('SATURDAY')) {
      return AssessmentCategory.saturdaySchool;
    }
    if (sec.contains('NUR') ||
        sec.contains('PRI') ||
        code.startsWith('NUR') ||
        code.startsWith('PRI')) {
      return AssessmentCategory.nurseryPrimary;
    }
    return AssessmentCategory.secondary;
  }

  String effectiveDepartment() {
    if (staffGroup.trim().isNotEmpty && staffGroup != 'General') {
      return staffGroup.toUpperCase();
    }
    return department.toUpperCase();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'staff_code': staffCode,
        'name': name,
        'department': department,
        'staff_group': staffGroup,
        'role': role,
        'school_section': schoolSection,
        'assigned_location': assignedLocation,
        'subjects': subjects,
        'active': active,
      };

  factory StaffMember.fromJson(Map<String, dynamic> json) {
    return StaffMember(
      id: json['id'].toString(),
      staffCode: (json['staff_code'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      department: (json['department'] as String?) ?? 'Academic',
      staffGroup: (json['staff_group'] as String?) ?? 'General',
      role: (json['role'] as String?) ?? 'Staff',
      schoolSection: (json['school_section'] as String?) ?? 'SENIOR_SECONDARY',
      assignedLocation: (json['assigned_location'] as String?) ?? '',
      subjects: (json['subjects'] as String?) ?? '',
      active: (json['active'] as bool?) ?? true,
    );
  }
}

/// Shared `public.classes` table record.
class SchoolClass {
  const SchoolClass({
    required this.id,
    required this.name,
    this.level = '',
    this.arm = '',
    this.section = 'SENIOR_SECONDARY',
    this.orderIndex = 0,
  });

  final String id;
  final String name;
  final String level;
  final String arm;
  final String section;
  final int orderIndex;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'level': level,
        'arm': arm,
        'section': section,
        'order_index': orderIndex,
      };

  factory SchoolClass.fromJson(Map<String, dynamic> json) {
    return SchoolClass(
      id: json['id'].toString(),
      name: (json['name'] as String?) ?? '',
      level: (json['level'] as String?) ?? '',
      arm: (json['arm'] as String?) ?? '',
      section: (json['section'] as String?) ?? 'SENIOR_SECONDARY',
      orderIndex: (json['order_index'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Shared `public.subjects` table record (40 official subjects).
class SchoolSubject {
  const SchoolSubject({
    required this.id,
    required this.name,
    required this.code,
    this.department = 'Academic',
    this.disciplineGroup = '',
  });

  final String id;
  final String name;
  final String code;
  final String department;
  final String disciplineGroup;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'code': code,
        'department': department,
        'discipline_group': disciplineGroup,
      };

  factory SchoolSubject.fromJson(Map<String, dynamic> json) {
    return SchoolSubject(
      id: json['id'].toString(),
      name: (json['name'] as String?) ?? '',
      code: (json['code'] as String?) ?? '',
      department: (json['department'] as String?) ?? 'Academic',
      disciplineGroup: (json['discipline_group'] as String?) ?? '',
    );
  }
}

/// Output of the built-in AI fuzzy/phonetic teacher name resolution engine.
class NameMatchCandidate {
  const NameMatchCandidate({
    required this.canonicalKey,
    required this.canonicalName,
    required this.confidence,
    required this.matchReason,
    this.staffId,
    this.staffCode = '',
    this.department = '',
  });

  final String canonicalKey;
  final String canonicalName;
  final double confidence;
  final String matchReason;
  final String? staffId;
  final String staffCode;
  final String department;

  bool get isAutoLinked => confidence >= 0.78;
}

class AllocationSlot {
  const AllocationSlot({
    required this.id,
    required this.termTitle,
    required this.weekNumber,
    required this.dayOfWeek,
    required this.scheduledDate,
    required this.category,
    required this.positionLabel,
    required this.dutyMode,
    this.officerId,
    required this.officerName,
    required this.department,
    required this.staffCodes,
  });

  final String id;
  final String termTitle;
  final int weekNumber; // 1..9
  final String dayOfWeek; // Monday..Friday, Night, Saturday
  final DateTime scheduledDate;
  final AssessmentCategory category;
  final String positionLabel;
  final DutyMode dutyMode;
  final String? officerId;
  final String officerName;
  final String department;
  final List<String> staffCodes;

  AllocationSlot copyWith({
    String? id,
    String? termTitle,
    int? weekNumber,
    String? dayOfWeek,
    DateTime? scheduledDate,
    AssessmentCategory? category,
    String? positionLabel,
    DutyMode? dutyMode,
    String? officerId,
    String? officerName,
    String? department,
    List<String>? staffCodes,
  }) {
    return AllocationSlot(
      id: id ?? this.id,
      termTitle: termTitle ?? this.termTitle,
      weekNumber: weekNumber ?? this.weekNumber,
      dayOfWeek: dayOfWeek ?? this.dayOfWeek,
      scheduledDate: scheduledDate ?? this.scheduledDate,
      category: category ?? this.category,
      positionLabel: positionLabel ?? this.positionLabel,
      dutyMode: dutyMode ?? this.dutyMode,
      officerId: officerId ?? this.officerId,
      officerName: officerName ?? this.officerName,
      department: department ?? this.department,
      staffCodes: staffCodes ?? this.staffCodes,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'term_title': termTitle,
        'week_number': weekNumber,
        'day_of_week': dayOfWeek,
        'scheduled_date': scheduledDate.toIso8601String().split('T').first,
        'category': category.name,
        'position_label': positionLabel,
        'duty_mode': dutyMode.dbValue,
        'officer_user_id': officerId,
        'officer_name': officerName,
        'department': department,
        'staff_codes': staffCodes,
      };

  factory AllocationSlot.fromJson(Map<String, dynamic> json) {
    final codesRaw = json['staff_codes'] ?? json['staffCodes'] ?? const <dynamic>[];
    return AllocationSlot(
      id: json['id'].toString(),
      termTitle: (json['term_title'] as String?) ??
          (json['termTitle'] as String?) ??
          'FIRST TERM 2026/2027',
      weekNumber: (json['week_number'] as num?)?.toInt() ??
          (json['weekNumber'] as num?)?.toInt() ??
          1,
      dayOfWeek: (json['day_of_week'] as String?) ??
          (json['dayOfWeek'] as String?) ??
          'Monday',
      scheduledDate: DateTime.parse(
        ((json['scheduled_date'] ?? json['scheduledDate']) as String),
      ),
      category: AssessmentCategory.values.firstWhere(
        (c) => c.name == json['category'],
        orElse: () => AssessmentCategory.nurseryPrimary,
      ),
      positionLabel: (json['position_label'] as String?) ??
          (json['positionLabel'] as String?) ??
          'CLASSROOM',
      dutyMode: DutyModeX.fromDb(
        (json['duty_mode'] as String?) ?? (json['dutyMode'] as String?),
      ),
      officerId:
          (json['officer_user_id'] ?? json['officer_id'] ?? json['officerId'])
              as String?,
      officerName: (json['officer_name'] as String?) ??
          (json['officerName'] as String?) ??
          '',
      department: (json['department'] as String?) ?? '',
      staffCodes: (codesRaw as List<dynamic>).map((e) => e.toString()).toList(),
    );
  }
}

enum AllocationDiffType { added, modified, removed }

class AllocationDiffItem {
  const AllocationDiffItem({
    required this.type,
    required this.slot,
    this.previousSlot,
  });

  final AllocationDiffType type;
  final AllocationSlot slot;
  final AllocationSlot? previousSlot;
}

class AllocationDiffResult {
  const AllocationDiffResult({
    required this.parsedSlots,
    required this.diffs,
    required this.warnings,
    required this.errors,
  });

  final List<AllocationSlot> parsedSlots;
  final List<AllocationDiffItem> diffs;
  final List<String> warnings;
  final List<String> errors;

  bool get hasErrors => errors.isNotEmpty;
  int get addedCount =>
      diffs.where((d) => d.type == AllocationDiffType.added).length;
  int get modifiedCount =>
      diffs.where((d) => d.type == AllocationDiffType.modified).length;
  int get removedCount =>
      diffs.where((d) => d.type == AllocationDiffType.removed).length;
}

class AuditLogEntry {
  const AuditLogEntry({
    required this.id,
    this.actorId,
    required this.actorName,
    required this.action,
    required this.entityType,
    this.entityId,
    required this.details,
    required this.createdAt,
  });

  final String id;
  final String? actorId;
  final String actorName;
  final String action;
  final String entityType;
  final String? entityId;
  final Map<String, dynamic> details;
  final DateTime createdAt;

  factory AuditLogEntry.fromJson(Map<String, dynamic> json) {
    return AuditLogEntry(
      id: json['id'].toString(),
      actorId: (json['actor_user_id'] ?? json['actor_id']) as String?,
      actorName: (json['actor_name'] as String?) ?? 'SYSTEM',
      action: (json['action'] as String?) ?? '',
      entityType: (json['entity_type'] as String?) ?? '',
      entityId: json['entity_id'] as String?,
      details: (json['details'] as Map<String, dynamic>?) ?? const {},
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}

enum CodeAssessmentStatus {
  completed,
  draftOffline,
  pending,
  lockedFuture,
}

class OfficerActivitySummary {
  const OfficerActivitySummary({
    required this.officer,
    required this.allocatedSlots,
    required this.allocatedCodes,
    required this.completedAssessments,
    required this.offlineDrafts,
    this.underMinCount = 0,
    this.onTargetCount = 0,
    this.overMaxCount = 0,
    this.averageDurationSeconds = 0,
  });

  final UserProfile officer;
  final int allocatedSlots;
  final int allocatedCodes;
  final int completedAssessments;
  final int offlineDrafts;
  final int underMinCount;
  final int onTargetCount;
  final int overMaxCount;
  final int averageDurationSeconds;

  int get pendingCodes =>
      (allocatedCodes - completedAssessments).clamp(0, allocatedCodes);

  double get completionRate =>
      allocatedCodes == 0 ? 0.0 : (completedAssessments / allocatedCodes).clamp(0.0, 1.0);
}

/// Admin analytics for a filtered Day / Week / Period.
class PeriodAnalyticsReport {
  const PeriodAnalyticsReport({
    required this.totalAssessments,
    required this.absentCount,
    required this.schoolAverage,
    required this.top10Overall,
    this.lowestOverall = const [],
    required this.top5ByDepartment,
    required this.departmentReports,
    required this.parameterAverages,
    required this.officerActivities,
    required this.recentAssessments,
    this.underMinCount = 0,
    this.onTargetCount = 0,
    this.overMaxCount = 0,
    this.averageDurationSeconds = 0,
  });

  final int totalAssessments;
  final int absentCount;
  final double schoolAverage;
  final List<TeacherAppraisalResult> top10Overall;
  final List<TeacherAppraisalResult> lowestOverall;
  final Map<String, List<TeacherAppraisalResult>> top5ByDepartment;
  final List<DepartmentAppraisalReport> departmentReports;
  final List<double> parameterAverages; // length 10 (normalized 0..4)
  final List<OfficerActivitySummary> officerActivities;
  final List<AssessmentSubmission> recentAssessments;
  final int underMinCount;
  final int onTargetCount;
  final int overMaxCount;
  final int averageDurationSeconds;
}

/// Directorate officer front-facing personal analytics.
class OfficerPersonalAnalytics {
  const OfficerPersonalAnalytics({
    required this.completedToday,
    required this.completedThisWeek,
    required this.completedTotal,
    required this.offlineDraftsCount,
    required this.top5Highest,
    required this.top4Lowest,
    required this.recentAssessments,
  });

  final int completedToday;
  final int completedThisWeek;
  final int completedTotal;
  final int offlineDraftsCount;
  final List<TeacherAppraisalResult> top5Highest;
  final List<TeacherAppraisalResult> top4Lowest;
  final List<AssessmentSubmission> recentAssessments;
}
