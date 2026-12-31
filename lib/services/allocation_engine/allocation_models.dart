import '../../models/assessment_models.dart';
import '../../models/phase2_models.dart';

/// Teacher school section used by dynamic effort-weighted bucketing.
enum TeacherSection {
  nursery,
  primary,
  juniorSec,
  seniorSec,
}

/// Physical/operational assessment location driving target code capacity and SDU weight.
enum LocationCategory {
  nurseryControlRoom,
  primaryControlRoom,
  classroomPriSec,
  classroomPri,
  jnrSecControlRoom,
  snrSecControlRoom,
  classroomSec,
}

/// Gender wing used for Night Assessment pairing (`B` vs `G` + `C.B.T`).
enum NightGenderWing {
  boys,
  girls,
  mixed,
}

/// Officer entity consumed by the circular effort-weighted allocation scheduler.
class Officer {
  const Officer({
    required this.id,
    required this.name,
    required this.isResident,
    this.isActive = true,
    this.isLeadership = false,
    this.joinedWeek = 1,
    this.leftWeek,
    this.dutyMode = DutyMode.classAssessment,
  });

  final String id;
  final String name;
  final bool isResident;
  final bool isActive;
  final bool isLeadership;
  final int joinedWeek;
  final int? leftWeek;
  final DutyMode dutyMode;

  bool isEligibleForWeek(int weekNumber) {
    if (!isActive || isLeadership) return false;
    if (weekNumber < joinedWeek) return false;
    if (leftWeek != null && weekNumber > leftWeek!) return false;
    return true;
  }

  factory Officer.fromUserProfile(
    UserProfile p, {
    int joinedWeek = 1,
    int? leftWeek,
  }) {
    return Officer(
      id: p.id,
      name: p.fullName.trim().toUpperCase(),
      isResident: p.isResident,
      isActive: p.isActive,
      isLeadership: p.isLeadership,
      joinedWeek: joinedWeek,
      leftWeek: leftWeek,
      dutyMode: p.dutyMode,
    );
  }
}

/// Canonical teacher entry for Weekday, Saturday, and Night allocations.
class TeacherCode {
  const TeacherCode({
    required this.code,
    required this.teacherName,
    required this.section,
    required this.departmentId,
    required this.locationCategory,
    this.nightCode = '',
    this.nightDayOfWeek = '',
    this.isSaturdayTeacher = false,
    this.genderWing = NightGenderWing.mixed,
    this.programCategory = AssessmentCategory.nurseryPrimary,
    this.schoolLevel = TeacherSchoolLevel.seniorSecondary,
    this.allocationLevel = TeacherAllocationLevel.seniorSecondary,
  });

  final String code;
  final String teacherName;
  final TeacherSection section;
  final String departmentId;
  final LocationCategory locationCategory;
  final String nightCode;
  final String nightDayOfWeek;
  final bool isSaturdayTeacher;
  final NightGenderWing genderWing;
  final AssessmentCategory programCategory;
  final TeacherSchoolLevel schoolLevel;
  final TeacherAllocationLevel allocationLevel;

  /// Chronological dropdown label: e.g. `"PRI-01 - ORYA EMMANUEL"`.
  String get formattedDropdownLabel {
    final c = code.trim().toUpperCase();
    final n = teacherName.trim().toUpperCase();
    if (n.isEmpty || n == c) return c;
    return '$c - $n';
  }

  /// Returns `true` for non-teaching operational staff (Transport, Security,
  /// Minders, Discipline, Mentorship, Operations, etc.) unless explicitly
  /// tagged `isAssessableTeacher == true` in the database.
  static bool isNonTeachingOperational(
    TeacherProfile t, {
    StaffMember? staff,
  }) {
    if (staff?.isAssessableTeacher == true) return false;
    if (staff?.isAssessableTeacher == false) return true;

    final hay = [
      t.code,
      t.name,
      t.department,
      staff?.staffCode ?? '',
      staff?.department ?? '',
      staff?.staffGroup ?? '',
      staff?.role ?? '',
      staff?.schoolSection ?? '',
    ].join(' ').toUpperCase();

    if (hay.contains('JCB-O-')) return true;
    final opRegex = RegExp(
      r'\b(TRANSPORT|SECURITY|MINDERS?|DISCIPLINE|MENTORSHIP|OPERATIONS?|CLEANERS?|DRIVERS?|JANITORS?|MAINTENANCE|NON[\s\-]TEACHING|CANTEEN|KITCHEN|CLINIC|NURSES?|GATEKEEPERS?)\b',
    );
    return opRegex.hasMatch(hay);
  }

  /// Parses a Night School code into `(baseCode, wing)` so matching `B` & `G`
  /// cohorts (e.g. `33B` + `33G`, `NIG-B01` + `NIG-G01`) pair onto the same night.
  static ({String baseCode, NightGenderWing wing}) parseNightCohort(
    String rawCode, {
    String department = '',
  }) {
    final c = rawCode.trim().toUpperCase();
    final wing = inferWing(c, department: department);
    final mSuffix = RegExp(r'^([A-Z0-9\-]*?\d+)[BG]$').firstMatch(c);
    if (mSuffix != null) {
      return (baseCode: mSuffix.group(1)!, wing: wing);
    }
    final mPrefix = RegExp(r'^NIG-[BG](\d+)$').firstMatch(c);
    if (mPrefix != null) {
      return (baseCode: 'NIG-${mPrefix.group(1)!}', wing: wing);
    }
    final mDigits = RegExp(r'(\d+)').firstMatch(c);
    return (
      baseCode: mDigits != null ? mDigits.group(1)! : c,
      wing: wing,
    );
  }

  static NightGenderWing inferWing(String code, {String department = ''}) {
    final c = code.trim().toUpperCase();
    final d = department.trim().toUpperCase();
    if (d.contains('FEMALE') ||
        RegExp(r'(?:^|-)NIG-G|^\d+G$|\d+G\b').hasMatch(c)) {
      return NightGenderWing.girls;
    }
    if (d.contains('MALE') ||
        RegExp(r'(?:^|-)NIG-B|^\d+B$|\d+B\b').hasMatch(c)) {
      return NightGenderWing.boys;
    }
    if (c.contains('G') && !c.contains('NIG') && !c.contains('ENG')) {
      return NightGenderWing.girls;
    }
    if (c.contains('B')) return NightGenderWing.boys;
    return NightGenderWing.mixed;
  }

  factory TeacherCode.fromTeacherProfile(
    TeacherProfile t, {
    StaffMember? staff,
  }) {
    final code = t.code.trim().toUpperCase();
    final dept = t.department.trim().toUpperCase();
    final level = staff?.schoolLevelEnum ??
        TeacherSchoolLevelX.fromRaw(
          t.leadershipRole.contains('JUNIOR_PRIMARY')
              ? 'JUNIOR_PRIMARY'
              : t.leadershipRole.contains('SENIOR_PRIMARY')
                  ? 'SENIOR_PRIMARY'
                  : t.leadershipRole.contains('JUNIOR_SECONDARY')
                      ? 'JUNIOR_SECONDARY'
                      : t.leadershipRole.contains('SENIOR_SECONDARY')
                          ? 'SENIOR_SECONDARY'
                          : '',
          staffCode: code,
        );

    final allocLevel = staff != null
        ? staff.allocationLevelEnum
        : TeacherAllocationLevelX.fromRaw(
            level.dbValue,
            staffCode: code,
          );

    final TeacherSection section;
    if (allocLevel == TeacherAllocationLevel.nurseryKg ||
        code.startsWith('NUR') ||
        dept.contains('NURSERY')) {
      section = TeacherSection.nursery;
    } else if (allocLevel == TeacherAllocationLevel.juniorPrimary ||
        allocLevel == TeacherAllocationLevel.seniorPrimary ||
        allocLevel == TeacherAllocationLevel.snrJnrPrimary ||
        t.category == AssessmentCategory.nurseryPrimary ||
        code.startsWith('PRI') ||
        code.startsWith('SAT-P')) {
      section = TeacherSection.primary;
    } else if (allocLevel == TeacherAllocationLevel.juniorSecondary ||
        (allocLevel != TeacherAllocationLevel.snrJnrSecondary &&
            allocLevel != TeacherAllocationLevel.seniorSecondary &&
            (dept.contains('JNR') || dept.contains('JUNIOR')))) {
      section = TeacherSection.juniorSec;
    } else {
      section = TeacherSection.seniorSec;
    }

    final LocationCategory locCat;
    final assignedLoc = (staff?.assignedLocation ?? '').trim().toUpperCase();
    final isControlHint = assignedLoc.contains('CONT');
    if (section == TeacherSection.nursery) {
      locCat = LocationCategory.nurseryControlRoom;
    } else if (section == TeacherSection.primary) {
      locCat = isControlHint || dept.contains('PRIMARY CONT')
          ? LocationCategory.primaryControlRoom
          : LocationCategory.classroomPri;
    } else if (allocLevel == TeacherAllocationLevel.juniorSecondary) {
      locCat = isControlHint
          ? LocationCategory.jnrSecControlRoom
          : LocationCategory.classroomSec;
    } else if (allocLevel == TeacherAllocationLevel.snrJnrSecondary) {
      locCat = LocationCategory.classroomSec;
    } else {
      locCat = isControlHint
          ? LocationCategory.snrSecControlRoom
          : LocationCategory.classroomSec;
    }

    final nCode = (staff?.nightCode ?? '').trim().toUpperCase().isNotEmpty
        ? staff!.nightCode.trim().toUpperCase()
        : (t.category == AssessmentCategory.nightSchool ? code : '');
    final nDay = (staff?.nightClassDay ?? '').trim();

    return TeacherCode(
      code: code,
      teacherName: t.name.trim().toUpperCase(),
      section: section,
      departmentId: dept.isEmpty ? 'GENERAL' : dept,
      locationCategory: locCat,
      nightCode: nCode,
      nightDayOfWeek: nDay,
      isSaturdayTeacher:
          (staff?.isSaturdayTeacher ?? false) ||
              t.category == AssessmentCategory.saturdaySchool,
      genderWing: inferWing(
        nCode.isNotEmpty ? nCode : code,
        department: dept,
      ),
      programCategory: t.category,
      schoolLevel: level,
      allocationLevel: allocLevel,
    );
  }
}

/// Capacity & effort-equivalency profile per [LocationCategory].
class LocationProfile {
  const LocationProfile({
    required this.category,
    required this.positionLabel,
    required this.dutyMode,
    required this.programCategory,
    required this.baseCapacity,
    required this.effortPerCode,
  });

  final LocationCategory category;
  final String positionLabel;
  final DutyMode dutyMode;
  final AssessmentCategory programCategory;
  final int baseCapacity;
  final double effortPerCode;

  double effortFor(int codeCount) => codeCount * effortPerCode;
}

/// Configurable engine settings (9-week default, editable Saturday/Night weeks, CBT days & weights).
class AllocationEngineConfig {
  const AllocationEngineConfig({
    this.startWeek = 1,
    this.endWeek = 9,
    this.weekdayNames = const ['Monday', 'Tuesday', 'Wednesday', 'Thursday'],
    this.cbtDays = const ['Monday'],
    this.saturdayStartWeek = 2,
    this.saturdayEndWeek = 9,
    this.saturdayAllSupervisionWeeks = const {5, 8},
    this.saturdayGroupCount = 6,
    this.nightStartWeek = 2,
    this.nightEndWeek = 9,
    this.defaultNightDays = const ['Monday', 'Tuesday', 'Thursday', 'Saturday'],
    this.saturdayShiftSdu = 1.00,
    this.nightShiftSdu = 0.85,
    this.locationProfiles = defaultLocationProfiles,
  });

  final int startWeek;
  final int endWeek;
  final List<String> weekdayNames;
  final List<String> cbtDays;
  final int saturdayStartWeek;
  final int saturdayEndWeek;
  final Set<int> saturdayAllSupervisionWeeks;
  final int saturdayGroupCount;
  final int nightStartWeek;
  final int nightEndWeek;
  final List<String> defaultNightDays;
  final double saturdayShiftSdu;
  final double nightShiftSdu;
  final Map<LocationCategory, LocationProfile> locationProfiles;

  bool isCbtDay(String dayName) {
    final norm = _normDayKey(dayName);
    if (norm.isEmpty) return false;
    return cbtDays.any((d) => _normDayKey(d) == norm);
  }

  static String _normDayKey(String raw) {
    final u = raw.trim().toLowerCase();
    if (u.startsWith('mon')) return 'monday';
    if (u.startsWith('tue')) return 'tuesday';
    if (u.startsWith('wed')) return 'wednesday';
    if (u.startsWith('thu')) return 'thursday';
    if (u.startsWith('fri')) return 'friday';
    if (u.startsWith('sat') || u.startsWith('sun')) return 'saturday';
    return u;
  }

  factory AllocationEngineConfig.fromAppraisalConfig(
    AppraisalConfig appConfig,
  ) {
    final profiles =
        Map<LocationCategory, LocationProfile>.from(defaultLocationProfiles);
    appConfig.locationCapacities.forEach((key, cap) {
      if (cap <= 0) return;
      for (final cat in LocationCategory.values) {
        if (cat.name == key) {
          final base = profiles[cat]!;
          profiles[cat] = LocationProfile(
            category: base.category,
            positionLabel: base.positionLabel,
            dutyMode: base.dutyMode,
            programCategory: base.programCategory,
            baseCapacity: cap,
            effortPerCode: 1.0 / cap,
          );
        }
      }
    });

    final totalWks = appConfig.totalWeeks.clamp(1, 11);
    return AllocationEngineConfig(
      startWeek: 1,
      endWeek: totalWks,
      weekdayNames: appConfig.activeWeekdayNames.isNotEmpty
          ? appConfig.activeWeekdayNames
          : const ['Monday', 'Tuesday', 'Wednesday', 'Thursday'],
      cbtDays: appConfig.cbtDays,
      saturdayStartWeek: appConfig.saturdayStartWeek.clamp(1, totalWks),
      saturdayEndWeek: appConfig.saturdayEndWeek.clamp(1, totalWks),
      saturdayAllSupervisionWeeks: appConfig.saturdayAllWeeks
          .where((w) => w >= 1 && w <= totalWks)
          .toSet(),
      nightStartWeek: appConfig.nightStartWeek.clamp(1, totalWks),
      nightEndWeek: appConfig.nightEndWeek.clamp(1, totalWks),
      defaultNightDays: appConfig.nightDays.isNotEmpty
          ? appConfig.nightDays
          : const ['Monday', 'Tuesday', 'Thursday', 'Saturday'],
      locationProfiles: profiles,
    );
  }

  static const Map<LocationCategory, LocationProfile> defaultLocationProfiles = {
    LocationCategory.classroomSec: LocationProfile(
      category: LocationCategory.classroomSec,
      positionLabel: 'CLASSROOM (SEC)',
      dutyMode: DutyMode.classAssessment,
      programCategory: AssessmentCategory.secondary,
      baseCapacity: 5,
      effortPerCode: 0.200,
    ),
    LocationCategory.jnrSecControlRoom: LocationProfile(
      category: LocationCategory.jnrSecControlRoom,
      positionLabel: 'JNR SEC CONT.ROOM',
      dutyMode: DutyMode.controlRoom,
      programCategory: AssessmentCategory.secondary,
      baseCapacity: 7,
      effortPerCode: 1.0 / 7.0, // ~0.143 (aligned with SNR SEC. CONT.ROOM)
    ),
    LocationCategory.classroomPriSec: LocationProfile(
      category: LocationCategory.classroomPriSec,
      positionLabel: 'CLASSROOM (PRI/SEC)',
      dutyMode: DutyMode.classAssessment,
      programCategory: AssessmentCategory.nurseryPrimary,
      baseCapacity: 5,
      effortPerCode: 0.200,
    ),
    LocationCategory.nurseryControlRoom: LocationProfile(
      category: LocationCategory.nurseryControlRoom,
      positionLabel: 'NURSERY CONT.ROOM/PHYSICAL',
      dutyMode: DutyMode.controlRoom,
      programCategory: AssessmentCategory.nurseryPrimary,
      baseCapacity: 6,
      effortPerCode: 1.0 / 6.0, // ~0.167
    ),
    LocationCategory.snrSecControlRoom: LocationProfile(
      category: LocationCategory.snrSecControlRoom,
      positionLabel: 'SNR SEC. CONT.ROOM',
      dutyMode: DutyMode.controlRoom,
      programCategory: AssessmentCategory.secondary,
      baseCapacity: 7,
      effortPerCode: 1.0 / 7.0, // ~0.143
    ),
    LocationCategory.primaryControlRoom: LocationProfile(
      category: LocationCategory.primaryControlRoom,
      positionLabel: 'PRIMARY CONT.ROOM',
      dutyMode: DutyMode.controlRoom,
      programCategory: AssessmentCategory.nurseryPrimary,
      baseCapacity: 7,
      effortPerCode: 1.0 / 7.0, // ~0.143
    ),
    LocationCategory.classroomPri: LocationProfile(
      category: LocationCategory.classroomPri,
      positionLabel: 'CLASSROOM (PRI)',
      dutyMode: DutyMode.classAssessment,
      programCategory: AssessmentCategory.nurseryPrimary,
      baseCapacity: 7,
      effortPerCode: 1.0 / 7.0, // ~0.143
    ),
  };

  LocationProfile profileFor(LocationCategory cat) =>
      locationProfiles[cat] ?? defaultLocationProfiles[cat]!;
}

/// One dynamically sized row of teacher codes assigned as a daily unit.
class AllocationBucket {
  const AllocationBucket({
    required this.rowIndex,
    required this.locationCategory,
    required this.positionLabel,
    required this.dutyMode,
    required this.programCategory,
    required this.departmentId,
    required this.teachers,
    required this.weightedEffort,
  });

  final int rowIndex;
  final LocationCategory locationCategory;
  final String positionLabel;
  final DutyMode dutyMode;
  final AssessmentCategory programCategory;
  final String departmentId;
  final List<TeacherCode> teachers;
  final double weightedEffort;

  List<String> get codes => teachers.map((t) => t.code).toList();
}

/// Cumulative cross-schedule Standardized Daily Effort Unit (SDU) ledger.
class OfficerEffortLedger {
  const OfficerEffortLedger({
    required this.officerId,
    required this.officerName,
    required this.isResident,
    required this.weekdaySDU,
    required this.saturdaySDU,
    required this.nightSDU,
    required this.rawCodeCount,
    required this.weekdayShifts,
    required this.saturdayShifts,
    required this.nightShifts,
  });

  final String officerId;
  final String officerName;
  final bool isResident;
  final double weekdaySDU;
  final double saturdaySDU;
  final double nightSDU;
  final int rawCodeCount;
  final int weekdayShifts;
  final int saturdayShifts;
  final int nightShifts;

  double get totalSDU => weekdaySDU + saturdaySDU + nightSDU;
}

/// Coverage verification report across the full generated term schedule.
class CoverageReport {
  const CoverageReport({
    required this.uncoveredTeacherCodes,
    required this.duplicateCodesPerDay,
    required this.officerTeacherCoverageMatrix,
    required this.coveragePercentByOfficer,
  });

  final List<String> uncoveredTeacherCodes;
  final Map<String, List<String>> duplicateCodesPerDay;
  final Map<String, Map<String, int>> officerTeacherCoverageMatrix;
  final Map<String, double> coveragePercentByOfficer;
}

/// Complete output of an allocation engine run with diagnostics & ledgers.
class AllocationResult {
  const AllocationResult({
    required this.weekdaySchedule,
    required this.saturdaySchedule,
    required this.nightSchedule,
    required this.buckets,
    required this.effortSummaryByOfficer,
    required this.coverageReport,
    required this.warnings,
  });

  final List<AllocationSlot> weekdaySchedule;
  final List<AllocationSlot> saturdaySchedule;
  final List<AllocationSlot> nightSchedule;
  final List<AllocationBucket> buckets;
  final Map<String, OfficerEffortLedger> effortSummaryByOfficer;
  final CoverageReport coverageReport;
  final List<String> warnings;

  List<AllocationSlot> get allSlots => [
        ...weekdaySchedule,
        ...saturdaySchedule,
        ...nightSchedule,
      ];
}
