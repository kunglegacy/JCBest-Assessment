import 'dart:convert';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/assessment_models.dart';
import '../models/compliance_models.dart';
import '../models/phase2_models.dart';
import 'file_export_helper.dart';

/// Persists offline drafts, cached shared-DB tables (`staff`, `classes`,
/// `subjects`), cached allocations/assessments, and the per-user offline `.xlsx` backup.
class OfflineStorageService {
  const OfflineStorageService();

  static const String _profileKey = 'jc_cached_profile_v3';
  static const String _staffKey = 'jc_cached_staff_v3';
  static const String _classesKey = 'jc_cached_classes_v3';
  static const String _subjectsKey = 'jc_cached_subjects_v3';
  static const String _configKey = 'jc_cached_config_v3';
  static const String _allocationsKey = 'jc_cached_allocations_v3';
  static const String _submissionsKey = 'jc_cached_submissions_v3';
  static const String _pendingReviewsKey = 'jc_pending_reviews_v1';
  static const String _dailyTemplateB64Key = 'jc_cached_daily_tpl_b64_v1';
  static const String _themeModeKey = 'jc_app_theme_mode_v1';

  String _draftsKeyForUser(String userId) => 'jc_offline_drafts_v3_$userId';
  String _activeSessionKeyForUser(String userId) => 'jc_active_session_v3_$userId';
  String _biometricKeyForUser(String userId) => 'jc_device_biometrics_v1_$userId';
  String _backupB64KeyForUser(String userId) => 'jc_offline_xlsx_b64_v3_$userId';
  String _backupPathKeyForUser(String userId) => 'jc_offline_xlsx_path_v3_$userId';
  String _firedNotifsKeyForUser(String userId) => 'jc_fired_notifs_v1_$userId';
  String _knownAllocCodesKeyForUser(String userId) => 'jc_known_allocs_v1_$userId';
  String _lastOnlineSyncKeyForUser(String userId) => 'jc_last_online_notif_sync_v1_$userId';

  Future<DateTime?> loadLastOnlineNotificationSync(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_lastOnlineSyncKeyForUser(userId));
    return raw == null || raw.isEmpty ? null : DateTime.tryParse(raw);
  }

  Future<void> saveLastOnlineNotificationSync(
    String userId,
    DateTime utcTime,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _lastOnlineSyncKeyForUser(userId),
      utcTime.toUtc().toIso8601String(),
    );
  }

  Future<Set<String>> loadFiredNotificationKeys(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_firedNotifsKeyForUser(userId));
    if (raw == null) return <String>{};
    return raw.toSet();
  }

  Future<void> saveFiredNotificationKeys(
    String userId,
    Set<String> keys,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final bounded = keys.length > 300
        ? keys.skip(keys.length - 300).toList()
        : keys.toList();
    await prefs.setStringList(_firedNotifsKeyForUser(userId), bounded);
  }

  Future<Set<String>?> loadKnownOfficerAllocKeys(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_knownAllocCodesKeyForUser(userId));
    return raw?.toSet();
  }

  Future<void> saveKnownOfficerAllocKeys(
    String userId,
    Set<String> keys,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_knownAllocCodesKeyForUser(userId), keys.toList());
  }

  Future<void> saveThemeModeKey(String modeKey) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, modeKey);
  }

  Future<String?> loadThemeModeKey() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_themeModeKey);
  }

  Future<void> saveDeviceBiometrics(
    String userId,
    DeviceBiometricSettings settings,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _biometricKeyForUser(userId),
      jsonEncode(settings.toJson()),
    );
  }

  Future<DeviceBiometricSettings> loadDeviceBiometrics(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_biometricKeyForUser(userId));
    if (raw == null || raw.isEmpty) {
      return const DeviceBiometricSettings();
    }
    try {
      return DeviceBiometricSettings.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return const DeviceBiometricSettings();
    }
  }

  Future<void> saveActiveSession(
    String userId,
    Map<String, dynamic>? session,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _activeSessionKeyForUser(userId);
    if (session == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, jsonEncode(session));
    }
  }

  Future<Map<String, dynamic>?> loadActiveSession(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_activeSessionKeyForUser(userId));
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearTermCachesForUser(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_allocationsKey);
    await prefs.remove(_submissionsKey);
    await prefs.remove(_draftsKeyForUser(userId));
    await prefs.remove(_activeSessionKeyForUser(userId));
    await prefs.remove(_backupB64KeyForUser(userId));
    await prefs.remove(_backupPathKeyForUser(userId));
  }

  Future<void> saveCachedProfile(UserProfile? profile) async {
    final prefs = await SharedPreferences.getInstance();
    if (profile == null) {
      await prefs.remove(_profileKey);
    } else {
      await prefs.setString(_profileKey, jsonEncode(profile.toJson()));
    }
  }

  Future<UserProfile?> loadCachedProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_profileKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return UserProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveStaffRegistry(List<StaffMember> staff) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _staffKey,
      jsonEncode(staff.map((s) => s.toJson()).toList()),
    );
  }

  Future<List<StaffMember>> loadStaffRegistry() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_staffKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => StaffMember.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveClasses(List<SchoolClass> classes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _classesKey,
      jsonEncode(classes.map((c) => c.toJson()).toList()),
    );
  }

  Future<List<SchoolClass>> loadClasses() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_classesKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => SchoolClass.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveSubjects(List<SchoolSubject> subjects) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _subjectsKey,
      jsonEncode(subjects.map((s) => s.toJson()).toList()),
    );
  }

  Future<List<SchoolSubject>> loadSubjects() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_subjectsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => SchoolSubject.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveConfig(AppraisalConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _configKey,
      jsonEncode({
        'termTitle': config.termTitle,
        'schoolName': config.schoolName,
        'termStartDate': config.termStartDate.toIso8601String(),
        'currentWeek': config.currentWeek,
        'currentCycle': config.currentCycle,
        'nurPriDivisor': config.nurPriDivisor,
        'secDivisor': config.secDivisor,
        'allocationConfig': config.toAllocationConfigJson(),
      }),
    );
  }

  Future<AppraisalConfig?> loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_configKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final allocCfg = map['allocationConfig'] is Map
          ? Map<String, dynamic>.from(map['allocationConfig'] as Map)
          : null;
      return AppraisalConfig.fromConfigMaps(
        termTitle: (map['termTitle'] as String?) ?? 'FIRST TERM 2026/2027',
        schoolName: (map['schoolName'] as String?) ??
            'JC-BEST SCHOOLS, INTERNATIONAL',
        termStartDate: map['termStartDate'] != null
            ? DateTime.tryParse(map['termStartDate'] as String)
            : null,
        currentWeek: (map['currentWeek'] as num?)?.toInt() ?? 1,
        currentCycle: (map['currentCycle'] as num?)?.toInt() ?? 1,
        nurPriDivisor: (map['nurPriDivisor'] as num?)?.toDouble() ?? 113.0,
        secDivisor: (map['secDivisor'] as num?)?.toDouble() ?? 115.0,
        allocationConfig: allocCfg,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveAllocations(List<AllocationSlot> allocations) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _allocationsKey,
      jsonEncode(allocations.map((a) => a.toJson()).toList()),
    );
  }

  Future<List<AllocationSlot>> loadAllocations() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_allocationsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => AllocationSlot.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveSubmissions(List<AssessmentSubmission> submissions) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _submissionsKey,
      jsonEncode(submissions.map((s) => s.toJson()).toList()),
    );
  }

  Future<List<AssessmentSubmission>> loadSubmissions() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_submissionsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => AssessmentSubmission.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> savePendingReviews(List<AssessmentSubmission> reviews) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _pendingReviewsKey,
      jsonEncode(reviews.map((r) => r.toJson()).toList()),
    );
  }

  Future<List<AssessmentSubmission>> loadPendingReviews() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_pendingReviewsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => AssessmentSubmission.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveOfflineDrafts(
    String userId,
    List<AssessmentSubmission> drafts,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _draftsKeyForUser(userId),
      jsonEncode(drafts.map((d) => d.toJson()).toList()),
    );
  }

  Future<List<AssessmentSubmission>> loadOfflineDrafts(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_draftsKeyForUser(userId));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => AssessmentSubmission.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<String> persistOfficerExcelBackup({
    required String userId,
    required String officerName,
    required Uint8List xlsxBytes,
  }) async {
    final safeName = officerName
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .toUpperCase();
    final filename = '${safeName}_OFFLINE_ASSESSMENTS.xlsx';
    final path = await writeOfflineBackupFile(xlsxBytes, filename);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_backupB64KeyForUser(userId), base64Encode(xlsxBytes));
    await prefs.setString(_backupPathKeyForUser(userId), path);
    return path;
  }

  Future<Uint8List?> loadOfficerExcelBackupBytes(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final b64 = prefs.getString(_backupB64KeyForUser(userId));
    if (b64 == null || b64.isEmpty) return null;
    try {
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  Future<String?> loadOfficerExcelBackupPath(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_backupPathKeyForUser(userId));
  }

  String _complianceKeyForUser(String userId) =>
      'jc_compliance_reports_v1_$userId';

  Future<void> saveComplianceReports(
    String userId,
    List<ComplianceReport> reports,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      await prefs.setString(
        _complianceKeyForUser(userId),
        jsonEncode(reports.map((r) => r.toLocalJson()).toList()),
      );
    } catch (_) {
      // Fallback if Safari/localStorage quota is exceeded by large video payloads:
      // strip heavy base64 video payloads while preserving photo previews & metadata.
      final slim = reports.map((r) {
        final lightMedia = r.pendingMedia
            .where((m) => m.mediaType == 'image' || m.compressedBytes < 900000)
            .toList();
        return r.copyWith(pendingMedia: lightMedia).toLocalJson();
      }).toList();
      try {
        await prefs.setString(_complianceKeyForUser(userId), jsonEncode(slim));
      } catch (_) {}
    }
  }

  Future<List<ComplianceReport>> loadComplianceReports(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_complianceKeyForUser(userId));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => ComplianceReport.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveDailyTemplateBytes(Uint8List bytes) async {
    if (bytes.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    try {
      await prefs.setString(_dailyTemplateB64Key, base64Encode(bytes));
    } catch (_) {}
  }

  Future<Uint8List?> loadDailyTemplateBytes() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_dailyTemplateB64Key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return base64Decode(raw);
    } catch (_) {
      return null;
    }
  }

  String _mercyUnlocksKeyForUser(String userId) =>
      'jc_mercy_unlocks_v1_$userId';

  Future<void> saveMercyUnlocks(
    String userId,
    List<AssessmentMercyUnlock> unlocks,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _mercyUnlocksKeyForUser(userId),
      jsonEncode(unlocks.map((u) => u.toDbJson()).toList()),
    );
  }

  Future<List<AssessmentMercyUnlock>> loadMercyUnlocks(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_mercyUnlocksKeyForUser(userId));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => AssessmentMercyUnlock.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
