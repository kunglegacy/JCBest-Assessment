import 'assessment_models.dart';
import '../utils/staff_code_sorter.dart';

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

enum BiometricLockMode {
  alwaysOpen,
  every24Hours,
  alwaysLock,
}

extension BiometricLockModeX on BiometricLockMode {
  String get key {
    switch (this) {
      case BiometricLockMode.alwaysOpen:
        return 'alwaysOpen';
      case BiometricLockMode.every24Hours:
        return 'every24Hours';
      case BiometricLockMode.alwaysLock:
        return 'alwaysLock';
    }
  }

  String get label {
    switch (this) {
      case BiometricLockMode.alwaysOpen:
        return 'Always Open';
      case BiometricLockMode.every24Hours:
        return 'Every 24 Hours';
      case BiometricLockMode.alwaysLock:
        return 'Always Lock';
    }
  }

  static BiometricLockMode fromKey(String? raw) {
    switch (raw) {
      case 'alwaysOpen':
        return BiometricLockMode.alwaysOpen;
      case 'every24Hours':
        return BiometricLockMode.every24Hours;
      case 'alwaysLock':
        return BiometricLockMode.alwaysLock;
      default:
        return BiometricLockMode.alwaysOpen;
    }
  }
}

class DeviceBiometricSettings {
  const DeviceBiometricSettings({
    this.onboarded = false,
    this.enabled = false,
    this.lockMode = BiometricLockMode.alwaysOpen,
    this.lastUnlockedAt,
  });

  final bool onboarded;
  final bool enabled;
  final BiometricLockMode lockMode;
  final DateTime? lastUnlockedAt;

  bool requiresBiometricUnlockNow({DateTime? now}) {
    if (!enabled || lockMode == BiometricLockMode.alwaysOpen) return false;
    if (lockMode == BiometricLockMode.alwaysLock) return true;
    final last = lastUnlockedAt;
    if (last == null) return true;
    return (now ?? DateTime.now().toUtc()).difference(last) >=
        const Duration(hours: 24);
  }

  DeviceBiometricSettings copyWith({
    bool? onboarded,
    bool? enabled,
    BiometricLockMode? lockMode,
    DateTime? lastUnlockedAt,
  }) {
    return DeviceBiometricSettings(
      onboarded: onboarded ?? this.onboarded,
      enabled: enabled ?? this.enabled,
      lockMode: lockMode ?? this.lockMode,
      lastUnlockedAt: lastUnlockedAt ?? this.lastUnlockedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'onboarded': onboarded,
        'enabled': enabled,
        'lockMode': lockMode.key,
        'lastUnlockedAt': lastUnlockedAt?.toIso8601String(),
      };

  factory DeviceBiometricSettings.fromJson(Map<String, dynamic> json) {
    return DeviceBiometricSettings(
      onboarded: (json['onboarded'] as bool?) ?? false,
      enabled: (json['enabled'] as bool?) ?? false,
      lockMode: BiometricLockModeX.fromKey(json['lockMode'] as String?),
      lastUnlockedAt: json['lastUnlockedAt'] != null
          ? DateTime.tryParse(json['lastUnlockedAt'] as String)
          : null,
    );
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
    this.secretQuestion = '',
    this.secretAnswer = '',
    this.isOwner = false,
    this.isResident = false,
    this.isLeadership = false,
    this.avatarUrl = '',
    this.avatarUpdatedAt = '',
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
  final String secretQuestion;
  final String secretAnswer;
  final bool isOwner;

  /// `true` = On School (resident, eligible for Night Assessment).
  /// `false` = Off School (non-resident, prioritized for Saturday, never Night).
  final bool isResident;

  /// `true` = Directorate Leadership (strictly excluded from Weekday, Saturday,
  /// Night allocations, officer effort ledgers, and Excel officer dropdowns).
  final bool isLeadership;

  /// Synced profile image key/URL from shared `public.user_roles.avatar_url`.
  final String avatarUrl;
  final String avatarUpdatedAt;

  String get residencyLabel => isResident ? 'On School' : 'Off School';
  String get leadershipLabel => isLeadership ? 'Yes' : 'No';
  bool get isEligibleForAllocation => isActive && !isLeadership;

  /// True for regular Directorate Officers AND the Appraisal Owner (who
  /// participates as a normal Directorate Officer in disguise with hidden
  /// super-admin privileges).
  bool get isDirectorateOfficer => role == UserRole.directorate || isOwner;

  bool get hasSecretQuestion =>
      secretQuestion.trim().isNotEmpty && secretAnswer.trim().isNotEmpty;

  bool get isAdmin =>
      role == UserRole.admin || role == UserRole.superAdmin || isOwner;

  bool get isSuperAdmin =>
      role == UserRole.superAdmin || isOwner;

  /// Formal display role label for UI lists and badges.
  /// When viewed by a non-owner (e.g. Head of Assessment), the Appraisal Owner
  /// is displayed as "Directorate Officer" so formally there appears to be
  /// only one Head of Assessment. Actual privileges remain unchanged.
  String displayRoleLabelFor(UserProfile? viewer) {
    final viewerIsOwner = viewer?.isOwner == true;
    if (isOwner && !viewerIsOwner) {
      return UserRole.directorate.label;
    }
    return role.label;
  }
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
    String? secretQuestion,
    String? secretAnswer,
    bool? isOwner,
    bool? isResident,
    bool? isLeadership,
    String? avatarUrl,
    String? avatarUpdatedAt,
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
      secretQuestion: secretQuestion ?? this.secretQuestion,
      secretAnswer: secretAnswer ?? this.secretAnswer,
      isOwner: isOwner ?? this.isOwner,
      isResident: isResident ?? this.isResident,
      isLeadership: isLeadership ?? this.isLeadership,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      avatarUpdatedAt: avatarUpdatedAt ?? this.avatarUpdatedAt,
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
        'secret_question': secretQuestion,
        'secret_answer': secretAnswer,
        'is_owner': isOwner,
        'is_resident': isResident,
        'is_leadership': isLeadership,
        'avatar_url': avatarUrl,
        'avatar_updated_at': avatarUpdatedAt,
        'created_at': createdAt.toIso8601String(),
      };

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final resRaw = json['is_resident'] ?? json['isResident'] ?? json['residency'];
    final parsedResident = switch (resRaw) {
      bool b => b,
      String s => s.trim().toLowerCase().contains('on'),
      _ => false,
    };
    final leadRaw = json['is_leadership'] ?? json['isLeadership'];
    final parsedLeadership = switch (leadRaw) {
      bool b => b,
      String s => s.trim().toLowerCase() == 'true' || s.trim().toLowerCase() == 'yes',
      _ => false,
    };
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
      secretQuestion: (json['secret_question'] as String?) ?? '',
      secretAnswer: (json['secret_answer'] as String?) ?? '',
      isOwner: (json['is_owner'] as bool?) ?? false,
      isResident: parsedResident,
      isLeadership: parsedLeadership,
      avatarUrl: (json['avatar_url'] as String?) ?? '',
      avatarUpdatedAt: (json['avatar_updated_at'] as String?) ?? '',
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}

/// Leadership designation for teachers in `public.staff`.
/// HODs and Principals/Head Teachers are automatically classified as Head Staff.
enum TeacherLeadershipRole {
  none,
  hod,
  vicePrincipalJuniorSecondary,
  vicePrincipalSeniorSecondary,
  headTeacherJuniorPrimary,
  headTeacherSeniorPrimary,
}

extension TeacherLeadershipRoleX on TeacherLeadershipRole {
  String get dbValue {
    switch (this) {
      case TeacherLeadershipRole.none:
        return '';
      case TeacherLeadershipRole.hod:
        return 'HOD';
      case TeacherLeadershipRole.vicePrincipalJuniorSecondary:
        return 'VICE_PRINCIPAL_JUNIOR_SECONDARY';
      case TeacherLeadershipRole.vicePrincipalSeniorSecondary:
        return 'VICE_PRINCIPAL_SENIOR_SECONDARY';
      case TeacherLeadershipRole.headTeacherJuniorPrimary:
        return 'HEAD_TEACHER_JUNIOR_PRIMARY';
      case TeacherLeadershipRole.headTeacherSeniorPrimary:
        return 'HEAD_TEACHER_SENIOR_PRIMARY';
    }
  }

  String get label {
    switch (this) {
      case TeacherLeadershipRole.none:
        return 'Regular Teacher';
      case TeacherLeadershipRole.hod:
        return 'HOD (Head of Department)';
      case TeacherLeadershipRole.vicePrincipalJuniorSecondary:
        return 'Vice Principal Junior Secondary';
      case TeacherLeadershipRole.vicePrincipalSeniorSecondary:
        return 'Vice Principal Senior Secondary';
      case TeacherLeadershipRole.headTeacherJuniorPrimary:
        return 'Head Teacher Junior Primary';
      case TeacherLeadershipRole.headTeacherSeniorPrimary:
        return 'Head Teacher Senior Primary';
    }
  }

  String get shortLabel {
    switch (this) {
      case TeacherLeadershipRole.none:
        return '';
      case TeacherLeadershipRole.hod:
        return 'HOD';
      case TeacherLeadershipRole.vicePrincipalJuniorSecondary:
        return 'VP Junior Sec';
      case TeacherLeadershipRole.vicePrincipalSeniorSecondary:
        return 'VP Senior Sec';
      case TeacherLeadershipRole.headTeacherJuniorPrimary:
        return 'Head Teacher Jnr Pri';
      case TeacherLeadershipRole.headTeacherSeniorPrimary:
        return 'Head Teacher Snr Pri';
    }
  }

  bool get isHod => this == TeacherLeadershipRole.hod;

  bool get isPrincipalOrHeadTeacher =>
      this == TeacherLeadershipRole.vicePrincipalJuniorSecondary ||
      this == TeacherLeadershipRole.vicePrincipalSeniorSecondary ||
      this == TeacherLeadershipRole.headTeacherJuniorPrimary ||
      this == TeacherLeadershipRole.headTeacherSeniorPrimary;

  /// HODs and Principals/Head Teachers are automatically Head Staff.
  bool get isHeadStaff => this != TeacherLeadershipRole.none;

  static TeacherLeadershipRole fromRaw(String? raw, {bool isHodFlag = false}) {
    final norm = (raw ?? '')
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-/]+'), '_');
    if (norm.contains('VICE_PRINCIPAL') && norm.contains('JUNIOR')) {
      return TeacherLeadershipRole.vicePrincipalJuniorSecondary;
    }
    if (norm.contains('VICE_PRINCIPAL') && norm.contains('SENIOR')) {
      return TeacherLeadershipRole.vicePrincipalSeniorSecondary;
    }
    if (norm.contains('VP') && norm.contains('JUNIOR')) {
      return TeacherLeadershipRole.vicePrincipalJuniorSecondary;
    }
    if (norm.contains('VP') && norm.contains('SENIOR')) {
      return TeacherLeadershipRole.vicePrincipalSeniorSecondary;
    }
    if (norm.contains('HEAD_TEACHER') && norm.contains('JUNIOR')) {
      return TeacherLeadershipRole.headTeacherJuniorPrimary;
    }
    if (norm.contains('HEAD_TEACHER') && norm.contains('SENIOR')) {
      return TeacherLeadershipRole.headTeacherSeniorPrimary;
    }
    if (norm == 'HOD' ||
        norm.startsWith('HOD_') ||
        norm.contains('HEAD_OF_DEPARTMENT') ||
        isHodFlag) {
      return TeacherLeadershipRole.hod;
    }
    return TeacherLeadershipRole.none;
  }
}

/// Explicit School Level for every teacher in `public.staff`, powering
/// section-accurate allocation bucketing & Class dropdown filtering.
enum TeacherSchoolLevel {
  nurseryKg,
  juniorPrimary,
  seniorPrimary,
  juniorSecondary,
  seniorSecondary,
}

extension TeacherSchoolLevelX on TeacherSchoolLevel {
  String get dbValue {
    switch (this) {
      case TeacherSchoolLevel.nurseryKg:
        return 'NURSERY_KG';
      case TeacherSchoolLevel.juniorPrimary:
        return 'JUNIOR_PRIMARY';
      case TeacherSchoolLevel.seniorPrimary:
        return 'SENIOR_PRIMARY';
      case TeacherSchoolLevel.juniorSecondary:
        return 'JUNIOR_SECONDARY';
      case TeacherSchoolLevel.seniorSecondary:
        return 'SENIOR_SECONDARY';
    }
  }

  String get label {
    switch (this) {
      case TeacherSchoolLevel.nurseryKg:
        return 'NURSERY/KG';
      case TeacherSchoolLevel.juniorPrimary:
        return 'JUNIOR PRIMARY';
      case TeacherSchoolLevel.seniorPrimary:
        return 'SENIOR PRIMARY';
      case TeacherSchoolLevel.juniorSecondary:
        return 'JUNIOR SECONDARY';
      case TeacherSchoolLevel.seniorSecondary:
        return 'SENIOR SECONDARY';
    }
  }

  static TeacherSchoolLevel fromRaw(String? raw, {String staffCode = ''}) {
    final norm = (raw ?? '')
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-/]+'), '_');
    if (norm.contains('NURSERY') ||
        norm.contains('NURSARY') ||
        norm.contains('KG') ||
        norm.contains('CRECHE')) {
      return TeacherSchoolLevel.nurseryKg;
    }
    if (norm.contains('JUNIOR') && norm.contains('PRI')) {
      return TeacherSchoolLevel.juniorPrimary;
    }
    if (norm.contains('SENIOR') && norm.contains('PRI')) {
      return TeacherSchoolLevel.seniorPrimary;
    }
    if (norm.contains('PRI')) {
      return TeacherSchoolLevel.seniorPrimary;
    }
    if (norm.contains('JUNIOR') && norm.contains('SEC')) {
      return TeacherSchoolLevel.juniorSecondary;
    }
    if (norm.contains('SENIOR') && norm.contains('SEC')) {
      return TeacherSchoolLevel.seniorSecondary;
    }
    final codeU = staffCode.trim().toUpperCase();
    if (codeU.startsWith('NUR')) return TeacherSchoolLevel.nurseryKg;
    if (codeU.startsWith('PRI')) return TeacherSchoolLevel.seniorPrimary;
    return TeacherSchoolLevel.seniorSecondary;
  }
}

/// Separate allocation-only level stored in `public.staff.allocation_level`.
/// Keeps `school_section` untouched for Compliance & Appraisal Excel analysis.
enum TeacherAllocationLevel {
  nurseryKg,
  juniorPrimary,
  seniorPrimary,
  snrJnrPrimary,
  juniorSecondary,
  seniorSecondary,
  snrJnrSecondary,
}

extension TeacherAllocationLevelX on TeacherAllocationLevel {
  String get dbValue {
    switch (this) {
      case TeacherAllocationLevel.nurseryKg:
        return 'NURSERY_KG';
      case TeacherAllocationLevel.juniorPrimary:
        return 'JUNIOR_PRIMARY';
      case TeacherAllocationLevel.seniorPrimary:
        return 'SENIOR_PRIMARY';
      case TeacherAllocationLevel.snrJnrPrimary:
        return 'SNR_JNR_PRIMARY';
      case TeacherAllocationLevel.juniorSecondary:
        return 'JUNIOR_SECONDARY';
      case TeacherAllocationLevel.seniorSecondary:
        return 'SENIOR_SECONDARY';
      case TeacherAllocationLevel.snrJnrSecondary:
        return 'SNR_JNR_SECONDARY';
    }
  }

  String get label {
    switch (this) {
      case TeacherAllocationLevel.nurseryKg:
        return 'NUR/KG';
      case TeacherAllocationLevel.juniorPrimary:
        return 'JNR PRI';
      case TeacherAllocationLevel.seniorPrimary:
        return 'SENIOR PRI';
      case TeacherAllocationLevel.snrJnrPrimary:
        return 'SNR/JNR PRI';
      case TeacherAllocationLevel.juniorSecondary:
        return 'JNR SEC';
      case TeacherAllocationLevel.seniorSecondary:
        return 'SNR SEC';
      case TeacherAllocationLevel.snrJnrSecondary:
        return 'SNR/JNR SEC';
    }
  }

  static TeacherAllocationLevel fromRaw(
    String? raw, {
    String? fallbackSection,
    String staffCode = '',
  }) {
    final norm = (raw ?? '')
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-/]+'), '_');
    if (norm.isNotEmpty) {
      if (norm == 'SNR_JNR_PRIMARY' ||
          norm == 'JNR_SNR_PRIMARY' ||
          (norm.contains('SNR') && norm.contains('JNR') && norm.contains('PRI')) ||
          (norm.contains('SENIOR') && norm.contains('JUNIOR') && norm.contains('PRI'))) {
        return TeacherAllocationLevel.snrJnrPrimary;
      }
      if (norm == 'SNR_JNR_SECONDARY' ||
          norm == 'JNR_SNR_SECONDARY' ||
          (norm.contains('SNR') && norm.contains('JNR') && norm.contains('SEC')) ||
          (norm.contains('SENIOR') && norm.contains('JUNIOR') && norm.contains('SEC'))) {
        return TeacherAllocationLevel.snrJnrSecondary;
      }
      if (norm.contains('NURSERY') ||
          norm.contains('NURSARY') ||
          norm.contains('NUR') ||
          norm.contains('KG') ||
          norm.contains('CRECHE')) {
        return TeacherAllocationLevel.nurseryKg;
      }
      if ((norm.contains('JUNIOR') || norm.contains('JNR')) && norm.contains('PRI')) {
        return TeacherAllocationLevel.juniorPrimary;
      }
      if ((norm.contains('SENIOR') || norm.contains('SNR')) && norm.contains('PRI')) {
        return TeacherAllocationLevel.seniorPrimary;
      }
      if (norm.contains('PRI')) {
        return TeacherAllocationLevel.seniorPrimary;
      }
      if ((norm.contains('JUNIOR') || norm.contains('JNR')) && norm.contains('SEC')) {
        return TeacherAllocationLevel.juniorSecondary;
      }
      if ((norm.contains('SENIOR') || norm.contains('SNR')) && norm.contains('SEC')) {
        return TeacherAllocationLevel.seniorSecondary;
      }
    }
    final fallback = TeacherSchoolLevelX.fromRaw(
      fallbackSection,
      staffCode: staffCode,
    );
    switch (fallback) {
      case TeacherSchoolLevel.nurseryKg:
        return TeacherAllocationLevel.nurseryKg;
      case TeacherSchoolLevel.juniorPrimary:
        return TeacherAllocationLevel.juniorPrimary;
      case TeacherSchoolLevel.seniorPrimary:
        return TeacherAllocationLevel.seniorPrimary;
      case TeacherSchoolLevel.juniorSecondary:
        return TeacherAllocationLevel.juniorSecondary;
      case TeacherSchoolLevel.seniorSecondary:
        return TeacherAllocationLevel.seniorSecondary;
    }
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
    this.allocationLevel = '',
    this.assignedLocation = '',
    this.subjects = '',
    this.active = true,
    this.leadershipRole = TeacherLeadershipRole.none,
    this.nightCode = '',
    this.nightClassDay = '',
    this.isSaturdayTeacher = false,
    this.isAssessableTeacher,
    bool? isHeadStaff,
  }) : _explicitHeadStaff = isHeadStaff ?? false;

  final String id;
  final String staffCode;
  final String name;
  final String department;
  final String staffGroup;
  final String role;
  final String schoolSection;

  /// Separate allocation-only level (`public.staff.allocation_level`).
  /// Does not affect Compliance or Appraisal Excel analysis.
  final String allocationLevel;
  final String assignedLocation;
  final String subjects;
  final bool active;
  final TeacherLeadershipRole leadershipRole;

  /// Night School tutor code (e.g. `1B`, `7G`, `12B`) when the teacher takes
  /// Night classes. Determines Boys (`B`) vs Girls (`G`) wing eligibility.
  final String nightCode;

  /// Day of Night Class (`Monday` .. `Sunday`, or `''` if not applicable).
  final String nightClassDay;

  /// Explicit DB override for teaching eligibility (`null` = auto-filter ops codes).
  final bool? isAssessableTeacher;

  /// Whether this teacher is explicitly selected for Saturday School assessments.
  final bool isSaturdayTeacher;
  final bool _explicitHeadStaff;

  bool get isHod => leadershipRole.isHod;

  /// HODs and Principals/Head Teachers are automatically Head Staff.
  bool get isHeadStaff => leadershipRole.isHeadStaff || _explicitHeadStaff;

  bool get hasNightDuty => nightCode.trim().isNotEmpty;

  TeacherSchoolLevel get schoolLevelEnum =>
      TeacherSchoolLevelX.fromRaw(schoolSection, staffCode: staffCode);

  TeacherAllocationLevel get allocationLevelEnum =>
      TeacherAllocationLevelX.fromRaw(
        allocationLevel,
        fallbackSection: schoolSection,
        staffCode: staffCode,
      );

  /// Returns the department name if this staff member is an HOD, else empty.
  String get hodDepartment => isHod ? effectiveDepartment() : '';

  StaffMember copyWith({
    String? id,
    String? staffCode,
    String? name,
    String? department,
    String? staffGroup,
    String? role,
    String? schoolSection,
    String? allocationLevel,
    String? assignedLocation,
    String? subjects,
    bool? active,
    TeacherLeadershipRole? leadershipRole,
    String? nightCode,
    String? nightClassDay,
    bool? isSaturdayTeacher,
    bool? isAssessableTeacher,
    bool? isHeadStaff,
  }) {
    final nextLead = leadershipRole ?? this.leadershipRole;
    return StaffMember(
      id: id ?? this.id,
      staffCode: staffCode ?? this.staffCode,
      name: name ?? this.name,
      department: department ?? this.department,
      staffGroup: staffGroup ?? this.staffGroup,
      role: role ?? this.role,
      schoolSection: schoolSection ?? this.schoolSection,
      allocationLevel: allocationLevel ?? this.allocationLevel,
      assignedLocation: assignedLocation ?? this.assignedLocation,
      subjects: subjects ?? this.subjects,
      active: active ?? this.active,
      leadershipRole: nextLead,
      nightCode: nightCode ?? this.nightCode,
      nightClassDay: nightClassDay ?? this.nightClassDay,
      isSaturdayTeacher: isSaturdayTeacher ?? this.isSaturdayTeacher,
      isAssessableTeacher: isAssessableTeacher ?? this.isAssessableTeacher,
      isHeadStaff: isHeadStaff ?? (nextLead.isHeadStaff || _explicitHeadStaff),
    );
  }

  AssessmentCategory inferCategory() {
    final sec = schoolSection.toUpperCase();
    final grp = staffGroup.toUpperCase();
    final code = staffCode.toUpperCase();
    if (leadershipRole == TeacherLeadershipRole.headTeacherJuniorPrimary ||
        leadershipRole == TeacherLeadershipRole.headTeacherSeniorPrimary) {
      return AssessmentCategory.nurseryPrimary;
    }
    if (leadershipRole == TeacherLeadershipRole.vicePrincipalJuniorSecondary ||
        leadershipRole == TeacherLeadershipRole.vicePrincipalSeniorSecondary) {
      return AssessmentCategory.secondary;
    }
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
        'role': leadershipRole == TeacherLeadershipRole.none
            ? role
            : leadershipRole.label,
        'school_section': schoolSection,
        if (allocationLevel.trim().isNotEmpty)
          'allocation_level': allocationLevel.trim(),
        'assigned_location': assignedLocation,
        'subjects': subjects,
        'active': active,
        'leadership_role': leadershipRole.dbValue,
        'night_code': nightCode,
        'night_class_day': nightClassDay,
        'is_saturday_teacher': isSaturdayTeacher,
        if (isAssessableTeacher != null)
          'is_assessable_teacher': isAssessableTeacher,
        'is_hod': isHod,
        'is_head_staff': isHeadStaff,
      };

  factory StaffMember.fromJson(Map<String, dynamic> json) {
    final roleStr = (json['role'] as String?) ?? 'Staff';
    final leadRaw = (json['leadership_role'] as String?) ?? '';
    final isHodFlag = (json['is_hod'] as bool?) ?? false;
    final parsedLead = TeacherLeadershipRoleX.fromRaw(
      leadRaw.trim().isNotEmpty ? leadRaw : roleStr,
      isHodFlag: isHodFlag,
    );
    final explicitHead = (json['is_head_staff'] as bool?) ?? false;
    final satRaw = json['is_saturday_teacher'] ?? json['isSaturdayTeacher'];
    final assessRaw = json['is_assessable_teacher'] ?? json['isAssessableTeacher'];
    return StaffMember(
      id: json['id'].toString(),
      staffCode: (json['staff_code'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      department: (json['department'] as String?) ?? 'Academic',
      staffGroup: (json['staff_group'] as String?) ?? 'General',
      role: roleStr,
      schoolSection: (json['school_section'] as String?) ?? 'SENIOR_SECONDARY',
      allocationLevel: (json['allocation_level'] as String?) ?? '',
      assignedLocation: (json['assigned_location'] as String?) ?? '',
      subjects: (json['subjects'] as String?) ?? '',
      active: (json['active'] as bool?) ?? true,
      leadershipRole: parsedLead,
      nightCode: (json['night_code'] as String?) ?? '',
      nightClassDay: (json['night_class_day'] as String?) ?? '',
      isSaturdayTeacher: satRaw is bool ? satRaw : false,
      isAssessableTeacher: assessRaw is bool ? assessRaw : null,
      isHeadStaff: explicitHead || parsedLead.isHeadStaff,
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
    this.isCodeMatch = false,
    this.hasCodeNameMismatch = false,
    this.codeMismatchWarning,
    this.isFallbackMatch = false,
  });

  final String canonicalKey;
  final String canonicalName;
  final double confidence;
  final String matchReason;
  final String? staffId;
  final String staffCode;
  final String department;
  final bool isCodeMatch;
  final bool hasCodeNameMismatch;
  final String? codeMismatchWarning;
  final bool isFallbackMatch;

  bool get isAutoLinked => confidence >= 0.78 && !hasCodeNameMismatch;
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
    this.isManuallyPinned = false,
    this.weightedEffort = 1.0,
  });

  final String id;
  final String termTitle;
  final int weekNumber; // 1..11
  final String dayOfWeek; // Monday..Sunday, Night, Saturday
  final DateTime scheduledDate;
  final AssessmentCategory category;
  final String positionLabel;
  final DutyMode dutyMode;
  final String? officerId;
  final String officerName;
  final String department;
  final List<String> staffCodes;
  final bool isManuallyPinned;
  final double weightedEffort;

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
    bool? isManuallyPinned,
    double? weightedEffort,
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
      isManuallyPinned: isManuallyPinned ?? this.isManuallyPinned,
      weightedEffort: weightedEffort ?? this.weightedEffort,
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
        'is_manually_pinned': isManuallyPinned,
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
      isManuallyPinned:
          (json['is_manually_pinned'] as bool?) ??
          (json['isManuallyPinned'] as bool?) ??
          false,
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

enum AllocationIssueSeverity { error, warning }

/// Structured cell-level validation diagnostic emitted by the Smart Allocation
/// Excel Importer so Admin knows the exact sheet, row, column, cause, and
/// recommended fix.
class AllocationImportIssue {
  const AllocationImportIssue({
    required this.severity,
    required this.sheetName,
    required this.cellRef,
    required this.row,
    required this.columnLetter,
    required this.foundValue,
    required this.problem,
    required this.recommendation,
  });

  final AllocationIssueSeverity severity;
  final String sheetName;
  final String cellRef; // e.g. "E12" or "" for workbook/sheet-level
  final int row; // 1-based Excel row (0 if workbook/sheet-level)
  final String columnLetter; // e.g. "E"
  final String foundValue;
  final String problem;
  final String recommendation;

  String get locationLabel {
    if (cellRef.isNotEmpty) {
      return '$sheetName!$cellRef (Row $row, Col $columnLetter)';
    }
    if (row > 0) return '$sheetName (Row $row)';
    return sheetName;
  }

  String toSummaryLine() =>
      '$locationLabel — $problem Fix: $recommendation';
}

class AllocationDiffResult {
  const AllocationDiffResult({
    required this.parsedSlots,
    required this.diffs,
    required this.warnings,
    required this.errors,
    this.issues = const [],
  });

  final List<AllocationSlot> parsedSlots;
  final List<AllocationDiffItem> diffs;
  final List<String> warnings;
  final List<String> errors;
  final List<AllocationImportIssue> issues;

  List<AllocationImportIssue> get errorIssues => issues
      .where((i) => i.severity == AllocationIssueSeverity.error)
      .toList();

  List<AllocationImportIssue> get warningIssues => issues
      .where((i) => i.severity == AllocationIssueSeverity.warning)
      .toList();

  bool get hasErrors => errors.isNotEmpty || errorIssues.isNotEmpty;
  int get addedCount =>
      diffs.where((d) => d.type == AllocationDiffType.added).length;
  int get modifiedCount =>
      diffs.where((d) => d.type == AllocationDiffType.modified).length;
  int get removedCount =>
      diffs.where((d) => d.type == AllocationDiffType.removed).length;
}

enum CodeAssessmentStatus {
  completed,
  draftOffline,
  pending,
  lockedFuture,
  missedPast,
  unlockedMercy,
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
    this.classAssessments = 0,
    this.classAvgDurationSeconds = 0,
    this.controlRoomAssessments = 0,
    this.controlRoomAvgDurationSeconds = 0,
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
  final int classAssessments;
  final int classAvgDurationSeconds;
  final int controlRoomAssessments;
  final int controlRoomAvgDurationSeconds;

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
    this.classAssessmentsCount = 0,
    this.classAverageDurationSeconds = 0,
    this.controlRoomAssessmentsCount = 0,
    this.controlRoomAverageDurationSeconds = 0,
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
  final int classAssessmentsCount;
  final int classAverageDurationSeconds;
  final int controlRoomAssessmentsCount;
  final int controlRoomAverageDurationSeconds;
}

/// Compares staff codes strictly in natural ascending numerical order
/// (`1, 2, 3, ..., 9, 10, 50, 100`), handling prefixed codes (`STF-02`) cleanly
/// and placing purely non-numeric codes alphabetically at the end.
int compareStaffCodesNaturally(String a, String b) =>
    StaffCodeSorter.compareCodes(a, b);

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

/// Minimal row shape consumed by [TeacherRecordSummary.summarizeForStaffList]
/// so Supabase DB queries and local offline cache share one exact aggregator.
typedef TeacherHistoryRowInput = ({
  String id,
  String? staffId,
  String staffCode,
  String snapshotCode,
  String matchedName,
  String enteredName,
  String snapshotName,
  int weekNumber,
  DateTime? date,
  bool isDraft,
});

/// Aggregated appraisal history metadata for one [StaffMember], used to drive
/// Admin consent dialogs on Teacher Name Change, Single Delete, and Bulk Delete.
class TeacherRecordSummary {
  const TeacherRecordSummary({
    required this.staffId,
    required this.teacherName,
    required this.teacherCode,
    required this.recordCount,
    required this.weeksRecorded,
    this.firstRecordDate,
    this.assessmentIds = const [],
    this.draftIds = const [],
  });

  final String staffId;
  final String teacherName;
  final String teacherCode;
  final int recordCount;
  final int weeksRecorded;
  final DateTime? firstRecordDate;
  final List<String> assessmentIds;
  final List<String> draftIds;

  bool get hasRecords => recordCount > 0;

  String get firstRecordDateLabel {
    final dt = firstRecordDate;
    if (dt == null) return '—';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }

  /// Shared single-source matcher linking an appraisal/draft row to [staff].
  static bool recordMatchesStaff({
    required StaffMember staff,
    String? recordStaffId,
    required String recordCode,
    required String recordSnapshotCode,
    required String recordMatchedName,
    required String recordEnteredName,
    required String recordSnapshotName,
  }) {
    final sid = (recordStaffId ?? '').trim();
    if (sid.isNotEmpty) {
      return sid == staff.id;
    }
    final normStaffName = staff.name.trim().toLowerCase();
    final normStaffCode = staff.staffCode.trim().toUpperCase();
    final candidates = <String>{
      recordSnapshotName.trim().toLowerCase(),
      recordMatchedName.trim().toLowerCase(),
      recordEnteredName.trim().toLowerCase(),
    }..remove('');

    final codes = <String>{
      recordSnapshotCode.trim().toUpperCase(),
      recordCode.trim().toUpperCase(),
    }..remove('');

    if (normStaffName.isNotEmpty && candidates.contains(normStaffName)) {
      return true;
    }
    if (normStaffCode.isNotEmpty && codes.contains(normStaffCode)) {
      // Unlinked code-matched records belong to this staff member unless they
      // carry an explicitly different teacher name snapshot from prior staff.
      return candidates.isEmpty;
    }
    return false;
  }

  static Map<String, TeacherRecordSummary> summarizeForStaffList({
    required List<StaffMember> staffList,
    required List<TeacherHistoryRowInput> rows,
  }) {
    final out = <String, TeacherRecordSummary>{};
    for (final staff in staffList) {
      final assessmentIds = <String>[];
      final draftIds = <String>[];
      final weeks = <int>{};
      DateTime? earliest;

      for (final row in rows) {
        if (!recordMatchesStaff(
          staff: staff,
          recordStaffId: row.staffId,
          recordCode: row.staffCode,
          recordSnapshotCode: row.snapshotCode,
          recordMatchedName: row.matchedName,
          recordEnteredName: row.enteredName,
          recordSnapshotName: row.snapshotName,
        )) {
          continue;
        }
        if (row.isDraft) {
          if (!draftIds.contains(row.id)) draftIds.add(row.id);
          continue;
        }
        if (!assessmentIds.contains(row.id)) {
          assessmentIds.add(row.id);
          if (row.weekNumber > 0) weeks.add(row.weekNumber);
          final dt = row.date;
          if (dt != null && (earliest == null || dt.isBefore(earliest))) {
            earliest = dt;
          }
        }
      }

      out[staff.id] = TeacherRecordSummary(
        staffId: staff.id,
        teacherName: staff.name.trim(),
        teacherCode: staff.staffCode.trim(),
        recordCount: assessmentIds.length,
        weeksRecorded: weeks.length,
        firstRecordDate: earliest,
        assessmentIds: List<String>.unmodifiable(assessmentIds),
        draftIds: List<String>.unmodifiable(draftIds),
      );
    }
    return out;
  }
}

/// Admin-granted 48-hour (2-day) mercy unlock for a specific missed
/// `(officer, teacherCode, assessmentDate, scheduleType)` assessment.
class AssessmentMercyUnlock {
  const AssessmentMercyUnlock({
    required this.id,
    required this.termId,
    required this.weekNumber,
    required this.assessmentDate,
    required this.scheduleType,
    required this.officerId,
    required this.teacherCode,
    this.unlockedByAdminId,
    required this.unlockedAt,
    required this.expiresAt,
    this.reason,
    this.isUsed = false,
    this.usedAt,
    this.exportToken,
  });

  final String id;
  final String termId;
  final int weekNumber;
  final DateTime assessmentDate;
  final String scheduleType; // 'weekday' | 'saturday' | 'night'
  final String officerId;
  final String teacherCode;
  final String? unlockedByAdminId;
  final DateTime unlockedAt;
  final DateTime expiresAt;
  final String? reason;
  final bool isUsed;
  final DateTime? usedAt;
  final String? exportToken;

  bool isActive({DateTime? now}) {
    if (isUsed) return false;
    final ref = (now ?? DateTime.now()).toUtc();
    final exp = expiresAt.toUtc();
    return !ref.isAfter(exp);
  }

  String remainingLabel({DateTime? now}) {
    if (isUsed) return 'Used';
    final ref = (now ?? DateTime.now()).toUtc();
    final diff = expiresAt.toUtc().difference(ref);
    if (diff.isNegative) return 'Expired';
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final mins = diff.inMinutes % 60;
    if (days > 0) return '${days}d ${hours}h';
    if (hours > 0) return '${hours}h ${mins}m';
    return '${mins.clamp(1, 59)}m';
  }

  static String scheduleTypeForSlot(AllocationSlot slot) {
    final dayLower = slot.dayOfWeek.trim().toLowerCase();
    if (slot.category == AssessmentCategory.nightSchool || dayLower == 'night') {
      return 'night';
    }
    if (slot.category == AssessmentCategory.saturdaySchool ||
        dayLower.contains('sat') ||
        dayLower.contains('sun')) {
      return 'saturday';
    }
    return 'weekday';
  }

  bool matchesTarget({
    required String officerId,
    required String teacherCode,
    required DateTime assessmentDate,
    required String scheduleType,
  }) {
    if (this.officerId.trim() != officerId.trim()) return false;
    if (this.teacherCode.trim().toUpperCase() !=
        teacherCode.trim().toUpperCase()) {
      return false;
    }
    if (this.scheduleType.trim().toLowerCase() !=
        scheduleType.trim().toLowerCase()) {
      return false;
    }
    return this.assessmentDate.year == assessmentDate.year &&
        this.assessmentDate.month == assessmentDate.month &&
        this.assessmentDate.day == assessmentDate.day;
  }

  Map<String, dynamic> toDbJson({bool includeBackendTracking = true}) => {
        'id': id,
        'term_id': termId,
        'week_number': weekNumber,
        'assessment_date': assessmentDate.toIso8601String().split('T').first,
        'schedule_type': scheduleType,
        'officer_id': officerId,
        'teacher_code': teacherCode.trim().toUpperCase(),
        'unlocked_by_admin_id': unlockedByAdminId,
        'unlocked_at': unlockedAt.toUtc().toIso8601String(),
        'expires_at': expiresAt.toUtc().toIso8601String(),
        if (reason != null && reason!.trim().isNotEmpty) 'reason': reason!.trim(),
        if (includeBackendTracking) 'is_used': isUsed,
        if (includeBackendTracking && usedAt != null)
          'used_at': usedAt!.toUtc().toIso8601String(),
        if (includeBackendTracking &&
            exportToken != null &&
            exportToken!.trim().isNotEmpty)
          'export_token': exportToken!.trim(),
      };

  factory AssessmentMercyUnlock.fromJson(Map<String, dynamic> json) {
    final rawDate = (json['assessment_date'] as String?) ?? '';
    final parsedDate = DateTime.tryParse(rawDate) ?? DateTime.now();
    return AssessmentMercyUnlock(
      id: (json['id'] ?? '').toString(),
      termId: (json['term_id'] as String?) ?? '',
      weekNumber: (json['week_number'] as num?)?.toInt() ?? 1,
      assessmentDate: DateTime(parsedDate.year, parsedDate.month, parsedDate.day),
      scheduleType: (json['schedule_type'] as String?) ?? 'weekday',
      officerId: (json['officer_id'] ?? '').toString(),
      teacherCode: (json['teacher_code'] as String?) ?? '',
      unlockedByAdminId: json['unlocked_by_admin_id']?.toString(),
      unlockedAt: json['unlocked_at'] != null
          ? DateTime.tryParse(json['unlocked_at'] as String)?.toUtc() ??
              DateTime.now().toUtc()
          : DateTime.now().toUtc(),
      expiresAt: json['expires_at'] != null
          ? DateTime.tryParse(json['expires_at'] as String)?.toUtc() ??
              DateTime.now().toUtc()
          : DateTime.now().toUtc(),
      reason: json['reason'] as String?,
      isUsed: json['is_used'] == true,
      usedAt: json['used_at'] != null
          ? DateTime.tryParse(json['used_at'].toString())?.toUtc()
          : null,
      exportToken: json['export_token'] as String?,
    );
  }
}
