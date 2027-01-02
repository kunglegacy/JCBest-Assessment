import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/assessment_models.dart';
import '../models/compliance_models.dart';
import '../models/phase2_models.dart';
import 'date_guardrail.dart';

/// Encapsulates all Supabase Auth, Shared-DB queries (`staff`, `classes`,
/// `subjects`, `reporting_periods`), Appraisal-specific tables (`appraisal_*`),
/// Realtime, and the `admin-manage-user` Edge Function.
class SupabaseService {
  SupabaseService({SupabaseClient? client}) : _clientOverride = client;

  final SupabaseClient? _clientOverride;
  SupabaseClient get _client => _clientOverride ?? Supabase.instance.client;

  static const Duration referenceCacheTtl = Duration(minutes: 5);

  static const String _profileCols =
      'user_id, email, full_name, app_role, duty_mode, status, phone, '
      'biometrics_enabled, secret_question, secret_answer, is_owner, '
      'is_resident, is_leadership, created_at';
  static const String _staffCols =
      'id, staff_code, name, department, staff_group, role, school_section, '
      'allocation_level, assigned_location, subjects, active, leadership_role, is_hod, '
      'is_head_staff, night_code, night_class_day, is_saturday_teacher, is_assessable_teacher';
  static const String _classCols = 'id, name, section, order_index';
  static const String _subjectCols = 'id, name, code, department, discipline_group';
  static const String _configCols =
      'school_name, term_title, term_start_date, current_week, current_cycle, '
      'nur_pri_divisor, sec_divisor, allocation_config';
  static const String _allocationCols =
      'id, term_title, week_number, day_of_week, scheduled_date, category, '
      'position_label, duty_mode, officer_user_id, officer_name, department, '
      'staff_codes';
  static const String _assessmentCols =
      'id, allocation_id, staff_id, canonical_teacher_key, staff_code, '
      'entered_teacher_name, matched_teacher_name, match_confidence, department, '
      'class_id, class_name, subject_id, subject_name, officer_user_id, '
      'officer_name, category, week_number, cycle_number, day_of_week, '
      'assessment_date, is_absent, sub_scores, raw_parameter_totals, '
      'total_raw_score, notes, term_title, started_at, completed_at, '
      'duration_seconds, submitted_at, assessment_context, submission_method, '
      'photo_attachments, teacher_name_snapshot, teacher_code_snapshot';
  static const String _historySlimCols =
      'id, allocation_id, staff_id, canonical_teacher_key, staff_code, '
      'entered_teacher_name, matched_teacher_name, department, class_name, '
      'subject_name, officer_user_id, officer_name, category, week_number, '
      'cycle_number, day_of_week, assessment_date, is_absent, sub_scores, '
      'total_raw_score, notes, term_title, started_at, completed_at, '
      'duration_seconds, submitted_at, assessment_context, submission_method, '
      'teacher_name_snapshot, teacher_code_snapshot';
  static const String _draftCols =
      'id, allocation_id, staff_id, canonical_teacher_key, staff_code, '
      'entered_teacher_name, matched_teacher_name, match_confidence, department, '
      'class_id, class_name, subject_id, subject_name, officer_user_id, '
      'officer_name, category, week_number, cycle_number, day_of_week, '
      'assessment_date, is_absent, sub_scores, notes, term_title, draft_type, '
      'started_at, completed_at, duration_seconds, updated_at, '
      'teacher_name_snapshot, teacher_code_snapshot';
  static const String _mercyUnlockCols =
      'id, term_id, week_number, assessment_date, schedule_type, officer_id, '
      'teacher_code, unlocked_by_admin_id, unlocked_at, expires_at, reason, '
      'is_used, used_at, export_token';
  static const String _mercyUnlockLegacyCols =
      'id, term_id, week_number, assessment_date, schedule_type, officer_id, '
      'teacher_code, unlocked_by_admin_id, unlocked_at, expires_at, reason';

  List<UserProfile>? _cachedProfiles;
  DateTime? _cachedProfilesAt;
  List<StaffMember>? _cachedStaff;
  DateTime? _cachedStaffAt;
  bool? _cachedStaffIncludeInactive;
  List<SchoolClass>? _cachedClasses;
  DateTime? _cachedClassesAt;
  List<SchoolSubject>? _cachedSubjects;
  DateTime? _cachedSubjectsAt;
  AppraisalConfig? _cachedConfig;
  DateTime? _cachedConfigAt;

  void invalidateReferenceCache() {
    _cachedProfiles = null;
    _cachedProfilesAt = null;
    _cachedStaff = null;
    _cachedStaffAt = null;
    _cachedStaffIncludeInactive = null;
    _cachedClasses = null;
    _cachedClassesAt = null;
    _cachedSubjects = null;
    _cachedSubjectsAt = null;
    _cachedConfig = null;
    _cachedConfigAt = null;
  }

  bool _isCacheFresh(DateTime? at) =>
      at != null && DateTime.now().difference(at) < referenceCacheTtl;

  bool _isMissingColumnError(Object e) {
    if (e is PostgrestException) {
      return e.code == '42703' ||
          e.code == 'PGRST204' ||
          e.message.contains('does not exist') ||
          e.message.contains('schema cache');
    }
    final msg = e.toString();
    return msg.contains('42703') ||
        msg.contains('PGRST204') ||
        msg.contains('does not exist');
  }

  Session? get currentSession => _client.auth.currentSession;
  User? get currentAuthUser => _client.auth.currentUser;

  Future<UserProfile?> signIn({
    required String email,
    required String password,
  }) async {
    final res = await _client.auth.signInWithPassword(
      email: email.trim().toLowerCase(),
      password: password,
    );
    final user = res.user;
    if (user == null) {
      throw Exception('Authentication failed. Check your email and password.');
    }
    return fetchProfile(user.id);
  }

  Future<void> signOut() async {
    await _client.auth.signOut();
  }

  Future<UserProfile?> fetchProfile(String userId) async {
    Map<String, dynamic>? data;
    try {
      data = await _client
          .from('appraisal_user_roles')
          .select(_profileCols)
          .eq('user_id', userId)
          .maybeSingle();
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      data = await _client
          .from('appraisal_user_roles')
          .select()
          .eq('user_id', userId)
          .maybeSingle();
    }
    if (data == null) return null;
    return UserProfile.fromJson(data);
  }

  Future<List<UserProfile>> fetchAllProfiles({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedProfiles != null &&
        _isCacheFresh(_cachedProfilesAt)) {
      return _cachedProfiles!;
    }
    dynamic rows;
    try {
      rows = await _client
          .from('appraisal_user_roles')
          .select(_profileCols)
          .order('app_role', ascending: true)
          .order('full_name', ascending: true);
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      rows = await _client
          .from('appraisal_user_roles')
          .select()
          .order('app_role', ascending: true)
          .order('full_name', ascending: true);
    }
    final list = (rows as List<dynamic>)
        .map((r) => UserProfile.fromJson(r as Map<String, dynamic>))
        .toList();
    _cachedProfiles = list;
    _cachedProfilesAt = DateTime.now();
    return list;
  }

  Future<UserProfile> updateOwnProfile({
    required String userId,
    required String fullName,
    required String phone,
    required bool biometricsEnabled,
  }) async {
    final row = await _client
        .from('appraisal_user_roles')
        .update({
          'full_name': fullName.trim().toUpperCase(),
          'phone': phone.trim(),
          'biometrics_enabled': biometricsEnabled,
        })
        .eq('user_id', userId)
        .select()
        .single();
    return UserProfile.fromJson(row);
  }

  Future<void> changeOwnPassword(String newPassword) async {
    if (newPassword.length < 6) {
      throw Exception('Password must be at least 6 characters.');
    }
    await _client.auth.updateUser(UserAttributes(password: newPassword));
  }

  Future<void> verifyCurrentPassword({
    required String email,
    required String password,
  }) async {
    if (password.isEmpty) {
      throw Exception('Enter your password to confirm.');
    }
    final res = await _client.auth.signInWithPassword(
      email: email.trim().toLowerCase(),
      password: password,
    );
    if (res.user == null) {
      throw Exception('Incorrect password.');
    }
  }

  Future<UserProfile> updateSecretQuestion({
    required String userId,
    required String question,
    required String answer,
    String? currentPassword,
  }) async {
    try {
      await _client.functions.invoke(
        'admin-manage-user',
        body: {
          'action': 'set_my_secret_question',
          'question': question.trim(),
          'answer': answer.trim(),
          if (currentPassword != null && currentPassword.isNotEmpty)
            'current_password': currentPassword,
        },
      );
      final refreshed = await fetchProfile(userId);
      if (refreshed != null) {
        return refreshed.copyWith(
          secretQuestion: question.trim(),
          secretAnswer: answer.trim(),
        );
      }
    } catch (_) {
      // Fallback to direct table update if Edge Function is unavailable
    }
    final row = await _client
        .from('appraisal_user_roles')
        .update({
          'secret_question': question.trim(),
          'secret_answer': answer.trim(),
        })
        .eq('user_id', userId)
        .select()
        .single();
    return UserProfile.fromJson(row);
  }

  Future<void> changePasswordWithSecret({
    required String secretAnswer,
    required String newPassword,
  }) async {
    final res = await _client.functions.invoke(
      'admin-manage-user',
      body: {
        'action': 'change_password_with_secret',
        'secret_answer': secretAnswer.trim(),
        'new_password': newPassword,
      },
    );
    _unwrapFunctionData(res);
  }

  /// Fetches synced avatars & secret-key status across Appraisal & Compliance.
  Future<Map<String, dynamic>> fetchUserSyncProfiles({
    bool includeAll = false,
  }) async {
    final res = await _client.functions.invoke(
      'admin-manage-user',
      body: {
        'action': 'get_user_sync_profiles',
        'include_all': includeAll,
      },
    );
    return _unwrapFunctionData(res);
  }

  /// Extracts canonical Backblaze object key from any stored URL/path format.
  static String normalizeB2ObjectKey(String rawUrl) {
    final raw = rawUrl.trim();
    if (raw.isEmpty) return '';
    if (raw.startsWith('/api/storage/b2/file')) {
      final uri = Uri.tryParse('http://localhost$raw');
      final p = uri?.queryParameters['path'] ?? '';
      if (p.isNotEmpty) return Uri.decodeComponent(p).replaceFirst(RegExp(r'^/+'), '');
    }
    if (raw.startsWith('b2://')) {
      final rest = raw.substring(5);
      final idx = rest.indexOf('/');
      return idx != -1 ? rest.substring(idx + 1).replaceFirst(RegExp(r'^/+'), '') : '';
    }
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      final uri = Uri.tryParse(raw);
      if (uri != null) {
        final m = RegExp(r'^/file/[^/]+/(.+)$').firstMatch(uri.path);
        if (m != null && m.group(1) != null) {
          return Uri.decodeComponent(m.group(1)!).replaceFirst(RegExp(r'^/+'), '');
        }
        // Cloudflare Worker proxy URLs (no /file/<bucket>/ prefix)
        if (uri.host.toLowerCase().contains('workers.dev')) {
          return Uri.decodeComponent(uri.path).replaceFirst(RegExp(r'^/+'), '');
        }
      }
      return '';
    }
    return raw.split('?').first.replaceFirst(RegExp(r'^/+'), '');
  }

  /// Batch-signs Backblaze object keys in a single Edge Function round trip.
  /// When [includeDataUrls] is true (default on Web), small avatar images are
  /// returned inline as `data:` URLs to avoid browser CORS blocks.
  Future<Map<String, String>> authorizeB2Downloads(
    List<String> rawKeys, {
    bool includeDataUrls = kIsWeb,
  }) async {
    final cleanKeys = rawKeys
        .map(normalizeB2ObjectKey)
        .where((k) => k.isNotEmpty)
        .toSet()
        .toList();
    if (cleanKeys.isEmpty) return const {};
    final res = await _client.functions.invoke(
      'b2-upload',
      body: {
        'action': 'authorize_downloads',
        'objectKeys': cleanKeys,
        if (includeDataUrls) 'includeDataUrls': true,
      },
    );
    final data = _unwrapFunctionData(res);
    final resolved = <String, String>{};
    final rawUrls = data['urls'];
    if (rawUrls is Map) {
      rawUrls.forEach((k, v) {
        final s = v.toString().trim();
        if (s.isNotEmpty) resolved[k.toString()] = s;
      });
    }
    if (includeDataUrls) {
      final rawDataUrls = data['dataUrls'];
      if (rawDataUrls is Map) {
        rawDataUrls.forEach((k, v) {
          final s = v.toString().trim();
          if (s.startsWith('data:image/')) {
            resolved[k.toString()] = s;
          }
        });
      }
    }
    return resolved;
  }

  /// Uploads a compressed user avatar directly to shared Backblaze B2 and syncs
  /// `public.user_roles.avatar_url` + `auth.users.user_metadata.avatar_url`.
  Future<Map<String, dynamic>> uploadUserAvatar({
    required String dataBase64,
    String contentType = 'image/jpeg',
  }) async {
    final res = await _client.functions.invoke(
      'b2-upload',
      body: {
        'action': 'upload_avatar',
        'contentType': contentType,
        'dataBase64': dataBase64,
      },
    );
    return _unwrapFunctionData(res);
  }

  /// Reads the Appraisal Android APK release metadata from the shared
  /// `public.app_releases` table (`id = 'appraisal_android_apk'`).
  Future<Map<String, String>> fetchAndroidAppRelease({
    String releaseId = 'appraisal_android_apk',
  }) async {
    try {
      final row = await _client
          .from('app_releases')
          .select('download_url, version, release_notes')
          .eq('id', releaseId)
          .maybeSingle();
      if (row == null) return const {};
      return {
        'download_url': (row['download_url'] ?? '').toString().trim(),
        'version': (row['version'] ?? '').toString().trim(),
        'release_notes': (row['release_notes'] ?? '').toString().trim(),
      };
    } catch (_) {
      return const {};
    }
  }

  /// Upserts the Appraisal Android APK release row in `public.app_releases`.
  Future<void> saveAndroidAppRelease({
    required String downloadUrl,
    String version = '',
    String releaseNotes = '',
    String releaseId = 'appraisal_android_apk',
  }) async {
    final cleanUrl = downloadUrl.trim();
    final uid = _client.auth.currentUser?.id;
    await _client.from('app_releases').upsert({
      'id': releaseId,
      'app_name': 'JC-BEST Appraisal',
      'download_url': cleanUrl,
      'file_name': 'JCBest_Appraisal.apk',
      'version': version.trim().isEmpty ? 'v1.0' : version.trim(),
      'package_name': 'com.jcbest.appraisal',
      'release_notes': releaseNotes.trim(),
      'is_active': cleanUrl.isNotEmpty,
      if (uid != null) 'updated_by': uid,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  /// Reads the Appraisal Android in-app auto-updater config from `public.app_config`.
  Future<Map<String, dynamic>> fetchAppUpdaterConfig({
    String appId = 'appraisal_android',
  }) async {
    try {
      final row = await _client
          .from('app_config')
          .select(
            'id, latest_version, version_code, allow_download, force_update, apk_url, release_notes',
          )
          .eq('id', appId)
          .maybeSingle();
      if (row == null) return const {};
      return Map<String, dynamic>.from(row);
    } catch (_) {
      return const {};
    }
  }

  /// Upserts the Appraisal Android in-app auto-updater config in `public.app_config`.
  Future<void> saveAppUpdaterConfig({
    required String latestVersion,
    required int versionCode,
    required bool allowDownload,
    required bool forceUpdate,
    required String apkUrl,
    required String releaseNotes,
    String appId = 'appraisal_android',
  }) async {
    final uid = _client.auth.currentUser?.id;
    await _client.from('app_config').upsert({
      'id': appId,
      'latest_version': latestVersion.trim().isEmpty ? '2.0.1' : latestVersion.trim(),
      'version_code': versionCode < 1 ? 1 : versionCode,
      'allow_download': allowDownload,
      'force_update': forceUpdate,
      'apk_url': apkUrl.trim(),
      'release_notes': releaseNotes.trim(),
      if (uid != null) 'updated_by': uid,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  /// Reads Compliance's canonical `public.system_settings` (`current_term`, `current_session`, `current_week`).
  Future<Map<String, String>> fetchComplianceSystemSettings() async {
    try {
      final rows = await _client
          .from('system_settings')
          .select('key, value')
          .inFilter('key', ['current_term', 'current_session', 'current_week']);
      final map = <String, String>{};
      for (final raw in (rows as List<dynamic>)) {
        final m = raw as Map<String, dynamic>;
        final k = (m['key'] ?? '').toString().trim();
        final v = (m['value'] ?? '').toString().trim();
        if (k.isNotEmpty && v.isNotEmpty && v != 'null') {
          map[k] = v;
        }
      }
      return map;
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, dynamic>> getSecretQuestionByEmail(String email) async {
    final res = await _client.functions.invoke(
      'admin-manage-user',
      body: {
        'action': 'get_secret_question',
        'email': email.trim().toLowerCase(),
      },
    );
    return _unwrapFunctionData(res);
  }

  Future<void> resetPasswordWithSecret({
    required String email,
    required String secretAnswer,
    required String newPassword,
  }) async {
    final res = await _client.functions.invoke(
      'admin-manage-user',
      body: {
        'action': 'reset_password_with_secret',
        'email': email.trim().toLowerCase(),
        'secret_answer': secretAnswer.trim(),
        'new_password': newPassword,
      },
    );
    _unwrapFunctionData(res);
  }

  /// Checks & logs OTP send against shared `ac_otp_rate_limits` RPC
  /// (max 3 codes per 24 hours per email and per browser/device session).
  Future<({bool allowed, int retryHours, String reason, int remaining})>
      checkAndLogOtpSend({
    required String email,
    required String deviceId,
    required String purpose,
  }) async {
    final res = await _client.rpc(
      'ac_check_and_log_otp_send',
      params: {
        'p_email': email.trim().toLowerCase(),
        'p_device_id': deviceId.trim(),
        'p_purpose': purpose.trim(),
      },
    );
    final data = res is Map
        ? Map<String, dynamic>.from(res)
        : <String, dynamic>{};
    final allowed = data['allowed'] != false;
    final retryHours = (data['retry_hours'] as num?)?.toInt() ?? 24;
    final remaining = (data['remaining'] as num?)?.toInt() ?? 0;
    final reason = (data['reason'] ?? 'ok').toString();
    return (
      allowed: allowed,
      retryHours: retryHours < 1 ? 1 : retryHours,
      reason: reason,
      remaining: remaining,
    );
  }

  Future<void> sendPasswordResetOtp(
    String email, {
    String? redirectTo,
  }) async {
    await _client.auth.resetPasswordForEmail(
      email.trim().toLowerCase(),
      redirectTo: redirectTo,
    );
  }

  Future<void> verifyRecoveryCodeAndResetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanCode = code.replaceAll(RegExp(r'\D'), '');
    if (cleanCode.length < 6) {
      throw Exception('Enter the 8-digit verification code from your email.');
    }
    try {
      await _client.auth.verifyOTP(
        email: cleanEmail,
        token: cleanCode,
        type: OtpType.recovery,
      );
    } on AuthException {
      await _client.auth.verifyOTP(
        email: cleanEmail,
        token: cleanCode,
        type: OtpType.email,
      );
    }
    await _client.auth.updateUser(UserAttributes(password: newPassword));
  }

  Future<void> sendSecretResetEmailOtp(String email) async {
    await _client.auth.signInWithOtp(
      email: email.trim().toLowerCase(),
      shouldCreateUser: false,
    );
  }

  Future<UserProfile> verifyOtpAndResetSecretQuestion({
    required String userId,
    required String email,
    required String code,
    required String question,
    required String answer,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanCode = code.replaceAll(RegExp(r'\D'), '');
    if (cleanCode.length < 6) {
      throw Exception('Enter the 8-digit verification code from your email.');
    }
    try {
      await _client.auth.verifyOTP(
        email: cleanEmail,
        token: cleanCode,
        type: OtpType.email,
      );
    } on AuthException {
      await _client.auth.verifyOTP(
        email: cleanEmail,
        token: cleanCode,
        type: OtpType.recovery,
      );
    }
    return updateSecretQuestion(
      userId: userId,
      question: question,
      answer: answer,
    );
  }

  /// Calls the `admin-manage-user` Edge Function (server holds secret key).
  Future<UserProfile> adminCreateUser({
    required String email,
    required String password,
    required String fullName,
    required UserRole role,
    required DutyMode dutyMode,
    bool isResident = false,
    bool isLeadership = false,
  }) async {
    final res = await _client.functions.invoke(
      'admin-manage-user',
      body: {
        'action': 'create',
        'email': email.trim().toLowerCase(),
        'password': password,
        'full_name': fullName.trim().toUpperCase(),
        'app_role': role.dbValue,
        'duty_mode': dutyMode.dbValue,
        'is_resident': isResident,
        'is_leadership': isLeadership,
      },
    );
    final data = _unwrapFunctionData(res);
    return UserProfile.fromJson(data['profile'] as Map<String, dynamic>);
  }

  Future<UserProfile> adminUpdateUser({
    required String userId,
    required String fullName,
    required UserRole role,
    required DutyMode dutyMode,
    required AccountStatus status,
    String phone = '',
    bool? isResident,
    bool? isLeadership,
  }) async {
    final res = await _client.functions.invoke(
      'admin-manage-user',
      body: {
        'action': 'update',
        'user_id': userId,
        'full_name': fullName.trim().toUpperCase(),
        'app_role': role.dbValue,
        'duty_mode': dutyMode.dbValue,
        'status': status.dbValue,
        'phone': phone.trim(),
        if (isResident != null) 'is_resident': isResident,
        if (isLeadership != null) 'is_leadership': isLeadership,
      },
    );
    final data = _unwrapFunctionData(res);
    return UserProfile.fromJson(data['profile'] as Map<String, dynamic>);
  }

  Future<UserProfile> adminSetUserStatus({
    required String userId,
    required AccountStatus status,
  }) async {
    final res = await _client.functions.invoke(
      'admin-manage-user',
      body: {
        'action': 'set_status',
        'user_id': userId,
        'status': status.dbValue,
      },
    );
    final data = _unwrapFunctionData(res);
    return UserProfile.fromJson(data['profile'] as Map<String, dynamic>);
  }

  Future<void> adminDeleteUser({required String userId}) async {
    final res = await _client.functions.invoke(
      'admin-manage-user',
      body: {
        'action': 'delete',
        'user_id': userId,
      },
    );
    _unwrapFunctionData(res);
  }

  Future<void> adminResetUserPassword({
    required String userId,
    String newPassword = '12345678',
  }) async {
    final res = await _client.functions.invoke(
      'admin-manage-user',
      body: {
        'action': 'reset_password',
        'user_id': userId,
        'new_password': newPassword,
      },
    );
    _unwrapFunctionData(res);
  }

  Future<UserProfile> adminResetSecretQuestion({
    required String userId,
  }) async {
    final res = await _client.functions.invoke(
      'admin-manage-user',
      body: {
        'action': 'reset_secret_question',
        'user_id': userId,
      },
    );
    final data = _unwrapFunctionData(res);
    return UserProfile.fromJson(data['profile'] as Map<String, dynamic>);
  }

  Map<String, dynamic> _unwrapFunctionData(FunctionResponse res) {
    final raw = res.data;
    if (raw is Map<String, dynamic>) {
      if (raw['error'] != null) {
        throw Exception(raw['error'].toString());
      }
      if (res.status >= 400) {
        throw Exception('Server returned ${res.status}');
      }
      return raw;
    }
    if (res.status >= 400) {
      throw Exception('Edge function error (${res.status})');
    }
    return const {};
  }

  // ---------------------------------------------------------------------------
  // SHARED SCHOOL REGISTRY TABLES (`public.staff`, `public.classes`, `public.subjects`)
  // ---------------------------------------------------------------------------
  Future<List<StaffMember>> fetchStaffRegistry({
    bool includeInactive = false,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh &&
        _cachedStaff != null &&
        _cachedStaffIncludeInactive == includeInactive &&
        _isCacheFresh(_cachedStaffAt)) {
      return _cachedStaff!;
    }
    dynamic rows;
    try {
      var query = _client.from('staff').select(_staffCols);
      if (!includeInactive) {
        query = query.eq('active', true);
      }
      rows = await query.order('name', ascending: true);
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      var query = _client.from('staff').select();
      if (!includeInactive) {
        query = query.eq('active', true);
      }
      rows = await query.order('name', ascending: true);
    }
    final list = (rows as List<dynamic>)
        .map((r) => StaffMember.fromJson(r as Map<String, dynamic>))
        .toList();
    _cachedStaff = list;
    _cachedStaffIncludeInactive = includeInactive;
    _cachedStaffAt = DateTime.now();
    return list;
  }

  Future<StaffMember> upsertStaffMember(StaffMember staff, {required bool isNew}) async {
    final effectiveRole = staff.leadershipRole == TeacherLeadershipRole.none
        ? (staff.role.trim().isEmpty ? 'Staff' : staff.role.trim())
        : staff.leadershipRole.label;
    final basePayload = {
      if (!isNew) 'id': staff.id,
      'staff_code': staff.staffCode.trim(),
      'name': staff.name.trim(),
      'department': staff.department.trim(),
      'staff_group': staff.staffGroup.trim(),
      'role': effectiveRole,
      'school_section': staff.schoolSection.trim(),
      'assigned_location': staff.assignedLocation.trim(),
      'subjects': staff.subjects.trim(),
      'status': staff.active ? 'Active' : 'Archived',
      'active': staff.active,
    };
    final fullPayload = {
      ...basePayload,
      if (staff.allocationLevel.trim().isNotEmpty)
        'allocation_level': staff.allocationLevel.trim(),
      'leadership_role': staff.leadershipRole.dbValue,
      'is_hod': staff.isHod,
      'is_head_staff': staff.isHeadStaff,
      'night_code': staff.nightCode.trim().toUpperCase(),
      'night_class_day': staff.nightClassDay.trim(),
      'is_saturday_teacher': staff.isSaturdayTeacher,
    };
    try {
      final row = isNew
          ? await _client.from('staff').insert(fullPayload).select().single()
          : await _client
              .from('staff')
              .update(fullPayload)
              .eq('id', staff.id)
              .select()
              .single();
      return StaffMember.fromJson(row);
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST204' ||
          e.message.contains('leadership_role') ||
          e.message.contains('is_hod') ||
          e.message.contains('is_head_staff') ||
          e.message.contains('night_code') ||
          e.message.contains('night_class_day') ||
          e.message.contains('is_saturday_teacher') ||
          e.message.contains('allocation_level')) {
        final row = isNew
            ? await _client.from('staff').insert(basePayload).select().single()
            : await _client
                .from('staff')
                .update(basePayload)
                .eq('id', staff.id)
                .select()
                .single();
        return StaffMember.fromJson(row);
      }
      rethrow;
    }
  }

  /// Permanently deletes one or more staff rows from `public.staff` regardless
  /// of historical records (preserving all history rows intact).
  Future<void> deleteStaffMembers(List<String> staffIds) async {
    if (staffIds.isEmpty) return;
    try {
      await _client.rpc(
        'appraisal_force_delete_staff',
        params: {'p_staff_ids': staffIds},
      );
      return;
    } on PostgrestException catch (e) {
      final msg = e.message.toLowerCase();
      if (e.code != 'PGRST202' &&
          e.code != '42883' &&
          !msg.contains('could not find the function')) {
        rethrow;
      }
    }
    await _client.from('staff').delete().inFilter('id', staffIds);
  }

  Future<void> deleteStaffMember(String staffId) async {
    await deleteStaffMembers([staffId]);
  }

  /// Queries live `public.appraisal_assessments` & `public.appraisal_drafts`
  /// for the active term to compute exact per-teacher record counts, active
  /// weeks spanned, and earliest assessment date before name change / delete.
  Future<Map<String, TeacherRecordSummary>> fetchTeacherRecordSummaries({
    required List<StaffMember> staffList,
    required String termTitle,
  }) async {
    if (staffList.isEmpty) return const {};

    Future<List<dynamic>> queryRows(
      String table, {
      required bool includeSnapshots,
    }) async {
      final cols = includeSnapshots
          ? (table == 'appraisal_assessments'
              ? 'id, staff_id, staff_code, teacher_code_snapshot, matched_teacher_name, entered_teacher_name, teacher_name_snapshot, week_number, assessment_date'
              : 'id, staff_id, staff_code, teacher_code_snapshot, matched_teacher_name, entered_teacher_name, teacher_name_snapshot, week_number')
          : (table == 'appraisal_assessments'
              ? 'id, staff_id, staff_code, matched_teacher_name, entered_teacher_name, week_number, assessment_date'
              : 'id, staff_id, staff_code, matched_teacher_name, entered_teacher_name, week_number');
      var q = _client.from(table).select(cols);
      if (termTitle.trim().isNotEmpty) {
        q = q.eq('term_title', termTitle.trim());
      }
      final res = await q;
      return res as List<dynamic>;
    }

    Future<List<dynamic>> safeQuery(String table) async {
      try {
        return await queryRows(table, includeSnapshots: true);
      } on PostgrestException catch (e) {
        if (e.code == 'PGRST204' ||
            e.code == '42703' ||
            e.message.contains('teacher_name_snapshot') ||
            e.message.contains('teacher_code_snapshot')) {
          return await queryRows(table, includeSnapshots: false);
        }
        rethrow;
      }
    }

    final assessRows = await safeQuery('appraisal_assessments');
    final draftRows = await safeQuery('appraisal_drafts');

    final inputs = <TeacherHistoryRowInput>[
      for (final raw in assessRows)
        if (raw is Map<String, dynamic>)
          (
            id: raw['id'].toString(),
            staffId: raw['staff_id'] as String?,
            staffCode: (raw['staff_code'] as String?) ?? '',
            snapshotCode: (raw['teacher_code_snapshot'] as String?) ?? '',
            matchedName: (raw['matched_teacher_name'] as String?) ?? '',
            enteredName: (raw['entered_teacher_name'] as String?) ?? '',
            snapshotName: (raw['teacher_name_snapshot'] as String?) ?? '',
            weekNumber: (raw['week_number'] as num?)?.toInt() ?? 0,
            date: raw['assessment_date'] != null
                ? DateTime.tryParse(raw['assessment_date'].toString())
                : null,
            isDraft: false,
          ),
      for (final raw in draftRows)
        if (raw is Map<String, dynamic>)
          (
            id: raw['id'].toString(),
            staffId: raw['staff_id'] as String?,
            staffCode: (raw['staff_code'] as String?) ?? '',
            snapshotCode: (raw['teacher_code_snapshot'] as String?) ?? '',
            matchedName: (raw['matched_teacher_name'] as String?) ?? '',
            enteredName: (raw['entered_teacher_name'] as String?) ?? '',
            snapshotName: (raw['teacher_name_snapshot'] as String?) ?? '',
            weekNumber: (raw['week_number'] as num?)?.toInt() ?? 0,
            date: null,
            isDraft: true,
          ),
    ];

    return TeacherRecordSummary.summarizeForStaffList(
      staffList: staffList,
      rows: inputs,
    );
  }

  /// Atomically deletes confirmed old appraisal records & drafts when an Admin
  /// replaces a teacher on an existing code and explicitly consents to clear old records.
  Future<void> removeTeacherOldRecords({
    required List<String> assessmentIds,
    required List<String> draftIds,
  }) async {
    if (assessmentIds.isEmpty && draftIds.isEmpty) return;
    try {
      await _client.rpc(
        'appraisal_remove_teacher_old_records',
        params: {
          'p_assessment_ids': assessmentIds,
          'p_draft_ids': draftIds,
        },
      );
      return;
    } on PostgrestException catch (e) {
      final msg = e.message.toLowerCase();
      if (e.code != 'PGRST202' &&
          e.code != '42883' &&
          !msg.contains('could not find the function')) {
        rethrow;
      }
    }
    await _deleteIdsInChunks('appraisal_assessments', assessmentIds);
    await _deleteIdsInChunks('appraisal_drafts', draftIds);
  }

  /// Atomically executes single or bulk teacher deletion with explicit per-teacher
  /// appraisal retention decisions. Kept records retain their snapshots and have
  /// `staff_id` safely set to NULL (`ON DELETE SET NULL`), never cascade-deleted.
  Future<void> deleteStaffWithConsent({
    required List<String> deleteStaffIds,
    required List<String> deleteRecordStaffIds,
    required List<String> deleteAssessmentIds,
    required List<String> deleteDraftIds,
  }) async {
    if (deleteStaffIds.isEmpty &&
        deleteRecordStaffIds.isEmpty &&
        deleteAssessmentIds.isEmpty &&
        deleteDraftIds.isEmpty) {
      return;
    }
    try {
      await _client.rpc(
        'appraisal_delete_staff_with_consent',
        params: {
          'p_delete_staff_ids': deleteStaffIds,
          'p_delete_record_staff_ids': deleteRecordStaffIds,
          'p_delete_assessment_ids': deleteAssessmentIds,
          'p_delete_draft_ids': deleteDraftIds,
        },
      );
      return;
    } on PostgrestException catch (e) {
      final msg = e.message.toLowerCase();
      if (e.code != 'PGRST202' &&
          e.code != '42883' &&
          !msg.contains('could not find the function')) {
        rethrow;
      }
    }

    await _deleteIdsInChunks('appraisal_assessments', deleteAssessmentIds);
    if (deleteRecordStaffIds.isNotEmpty) {
      await _client
          .from('appraisal_assessments')
          .delete()
          .inFilter('staff_id', deleteRecordStaffIds);
      await _client
          .from('appraisal_drafts')
          .delete()
          .inFilter('staff_id', deleteRecordStaffIds);
    }
    await _deleteIdsInChunks('appraisal_drafts', deleteDraftIds);
    await deleteStaffMembers(deleteStaffIds);
  }

  Future<void> _deleteIdsInChunks(String table, List<String> ids) async {
    if (ids.isEmpty) return;
    const chunkSize = 100;
    for (var i = 0; i < ids.length; i += chunkSize) {
      final slice = ids.sublist(
        i,
        (i + chunkSize) > ids.length ? ids.length : i + chunkSize,
      );
      await _client.from(table).delete().inFilter('id', slice);
    }
  }

  Future<void> concludeTermAndResetHistory({
    required String newTermTitle,
    required DateTime newTermStart,
  }) async {
    final dateStr = newTermStart.toIso8601String().split('T').first;
    try {
      await _client.rpc(
        'appraisal_conclude_term',
        params: {
          'p_new_term_title': newTermTitle.trim(),
          'p_new_term_start': dateStr,
        },
      );
    } catch (_) {
      await _client.from('appraisal_drafts').delete().neq('id', '__none__');
      await _client.from('appraisal_assessments').delete().neq('id', '__none__');
      await _client.from('appraisal_allocations').delete().neq('term_title', '__none__');
      await _client.from('appraisal_term_config').upsert({
        'id': 1,
        'term_title': newTermTitle.trim(),
        'term_start_date': dateStr,
        'current_week': 1,
        'current_cycle': 1,
      });
    }
  }

  Future<List<SchoolClass>> fetchClasses({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedClasses != null &&
        _isCacheFresh(_cachedClassesAt)) {
      return _cachedClasses!;
    }
    dynamic rows;
    try {
      rows = await _client
          .from('classes')
          .select(_classCols)
          .order('order_index', ascending: true)
          .order('name', ascending: true);
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      rows = await _client
          .from('classes')
          .select()
          .order('name', ascending: true);
    }
    final list = (rows as List<dynamic>)
        .map((r) => SchoolClass.fromJson(r as Map<String, dynamic>))
        .toList();
    _cachedClasses = list;
    _cachedClassesAt = DateTime.now();
    return list;
  }

  Future<List<SchoolSubject>> fetchSubjects({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedSubjects != null &&
        _isCacheFresh(_cachedSubjectsAt)) {
      return _cachedSubjects!;
    }
    dynamic rows;
    try {
      rows = await _client
          .from('subjects')
          .select(_subjectCols)
          .order('discipline_group', ascending: true)
          .order('name', ascending: true);
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      rows = await _client
          .from('subjects')
          .select()
          .order('name', ascending: true);
    }
    final list = (rows as List<dynamic>)
        .map((r) => SchoolSubject.fromJson(r as Map<String, dynamic>))
        .toList();
    _cachedSubjects = list;
    _cachedSubjectsAt = DateTime.now();
    return list;
  }

  Future<List<String>> fetchDisciplineGroups() async {
    final rows = await _client
        .from('academic_discipline_groups')
        .select('name')
        .order('order_index', ascending: true);
    return (rows as List<dynamic>)
        .map((r) => (r['name'] as String?)?.trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
  }

  Future<List<String>> fetchDivisions() async {
    final rows = await _client
        .from('divisions')
        .select('name')
        .eq('is_active', true)
        .order('order_index', ascending: true);
    return (rows as List<dynamic>)
        .map((r) => (r['name'] as String?)?.trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
  }

  // ---------------------------------------------------------------------------
  // APPRAISAL CONFIG, ALLOCATIONS, ASSESSMENTS & DRAFTS
  // ---------------------------------------------------------------------------
  Future<AppraisalConfig> fetchTermConfig({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedConfig != null &&
        _isCacheFresh(_cachedConfigAt)) {
      return _cachedConfig!;
    }
    Map<String, dynamic>? row;
    try {
      row = await _client
          .from('appraisal_term_config')
          .select(_configCols)
          .eq('id', 1)
          .maybeSingle();
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      row = await _client
          .from('appraisal_term_config')
          .select()
          .eq('id', 1)
          .maybeSingle();
    }
    if (row == null) return const AppraisalConfig();
    final allocCfg = row['allocation_config'] is Map
        ? Map<String, dynamic>.from(row['allocation_config'] as Map)
        : null;
    final cfg = AppraisalConfig.fromConfigMaps(
      schoolName:
          (row['school_name'] as String?) ?? 'JC-BEST SCHOOLS, INTERNATIONAL',
      termTitle: (row['term_title'] as String?) ?? 'FIRST TERM 2026/2027',
      termStartDate: row['term_start_date'] != null
          ? DateTime.tryParse(row['term_start_date'] as String)
          : null,
      currentWeek: (row['current_week'] as num?)?.toInt() ?? 1,
      currentCycle: (row['current_cycle'] as num?)?.toInt() ?? 1,
      nurPriDivisor: (row['nur_pri_divisor'] as num?)?.toDouble() ?? 113.0,
      secDivisor: (row['sec_divisor'] as num?)?.toDouble() ?? 115.0,
      allocationConfig: allocCfg,
    );
    _cachedConfig = cfg;
    _cachedConfigAt = DateTime.now();
    return cfg;
  }

  Future<void> saveTermConfig(AppraisalConfig config) async {
    invalidateReferenceCache();
    final payload = {
      'id': 1,
      'school_name': config.schoolName,
      'term_title': config.termTitle,
      'term_start_date':
          config.termStartDate.toIso8601String().split('T').first,
      'current_week': config.currentWeek,
      'current_cycle': config.currentCycle,
      'nur_pri_divisor': config.nurPriDivisor,
      'sec_divisor': config.secDivisor,
      'allocation_config': config.toAllocationConfigJson(),
    };
    try {
      await _client.from('appraisal_term_config').upsert(payload);
    } catch (e) {
      if (e.toString().contains('PGRST204') ||
          e.toString().contains('allocation_config')) {
        payload.remove('allocation_config');
        await _client.from('appraisal_term_config').upsert(payload);
      } else {
        rethrow;
      }
    }
  }

  Future<List<AllocationSlot>> fetchAllocations({
    required bool isAdmin,
    required String userId,
    String? termTitle,
    int? weekNumber,
    DateTime? scheduledDate,
  }) async {
    Future<dynamic> runQuery(String cols) {
      var query = _client.from('appraisal_allocations').select(cols);
      if (termTitle != null && termTitle.trim().isNotEmpty) {
        query = query.eq('term_title', termTitle.trim());
      }
      if (weekNumber != null) {
        query = query.eq('week_number', weekNumber);
      }
      if (scheduledDate != null) {
        query = query.eq('scheduled_date', DateGuardrail.formatYmd(scheduledDate));
      }
      return query
          .order('week_number', ascending: true)
          .order('scheduled_date', ascending: true);
    }

    dynamic rows;
    try {
      rows = await runQuery(_allocationCols);
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      rows = await runQuery('*');
    }
    return (rows as List<dynamic>)
        .map((r) => AllocationSlot.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  Future<void> replaceAllAllocations({
    required String termTitle,
    required List<AllocationSlot> slots,
    required String updatedByUserId,
  }) async {
    await _client
        .from('appraisal_allocations')
        .delete()
        .eq('term_title', termTitle);
    if (slots.isEmpty) return;

    const chunkSize = 100;
    for (var i = 0; i < slots.length; i += chunkSize) {
      final slice = slots.sublist(
        i,
        (i + chunkSize) > slots.length ? slots.length : i + chunkSize,
      );
      final payload = slice
          .map(
            (s) => {
              ...s.toJson(),
              'updated_by': updatedByUserId,
            },
          )
          .toList();
      await _client.from('appraisal_allocations').insert(payload);
    }
  }

  Future<List<AssessmentSubmission>> fetchAssessments({
    required bool isAdmin,
    required String userId,
    String? termTitle,
    int? weekNumber,
    DateTime? assessmentDate,
    int? offset,
    int? limit,
  }) async {
    Future<dynamic> runQuery(String cols) {
      var query = _client.from('appraisal_assessments').select(cols);
      if (!isAdmin) {
        query = query.eq('officer_user_id', userId);
      }
      if (termTitle != null && termTitle.trim().isNotEmpty) {
        query = query.eq('term_title', termTitle.trim());
      }
      if (weekNumber != null) {
        query = query.eq('week_number', weekNumber);
      }
      if (assessmentDate != null) {
        query = query.eq(
          'assessment_date',
          DateGuardrail.formatYmd(assessmentDate),
        );
      }
      final ordered = query.order('submitted_at', ascending: false);
      return (offset != null && limit != null && limit > 0)
          ? ordered.range(offset, offset + limit - 1)
          : ordered;
    }

    dynamic rows;
    try {
      rows = await runQuery(_assessmentCols);
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      rows = await runQuery('*');
    }
    return (rows as List<dynamic>)
        .map((r) => _assessmentFromDb(r as Map<String, dynamic>, isDraft: false))
        .toList();
  }

  /// Slim, server-filtered, paginated query for the History screen (skips
  /// heavy `sub_scores` / `raw_parameter_totals` JSONB blobs).
  Future<List<AssessmentSubmission>> fetchHistoryPage({
    required bool isAdmin,
    required String userId,
    required String termTitle,
    int? weekNumber,
    DateTime? assessmentDate,
    int offset = 0,
    int limit = 30,
  }) async {
    Future<dynamic> runQuery(String cols) {
      var query = _client.from('appraisal_assessments').select(cols);
      if (!isAdmin) {
        query = query.eq('officer_user_id', userId);
      }
      if (termTitle.trim().isNotEmpty) {
        query = query.eq('term_title', termTitle.trim());
      }
      if (weekNumber != null) {
        query = query.eq('week_number', weekNumber);
      }
      if (assessmentDate != null) {
        query = query.eq(
          'assessment_date',
          DateGuardrail.formatYmd(assessmentDate),
        );
      }
      return query
          .order('assessment_date', ascending: false)
          .order('submitted_at', ascending: false)
          .range(offset, offset + limit - 1);
    }

    dynamic rows;
    try {
      rows = await runQuery(_historySlimCols);
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      rows = await runQuery('*');
    }
    return (rows as List<dynamic>)
        .map((r) => _assessmentFromDb(r as Map<String, dynamic>, isDraft: false))
        .toList();
  }

  /// Lightweight RPC for History summary counters (`Submitted`, `Queued`,
  /// `Drafts`, `Avg Time` strictly excluding Drafts).
  Future<({int submittedCount, int queuedCount, int draftsCount, int avgDurationSeconds})?>
      fetchHistorySummaryCounts({
    required String termTitle,
    String? officerId,
    int? weekNumber,
    DateTime? assessmentDate,
  }) async {
    try {
      final raw = await _client.rpc(
        'get_history_summary_counts',
        params: {
          'p_term_title': termTitle,
          'p_officer_id': officerId,
          'p_week_number': weekNumber,
          'p_assessment_date': assessmentDate != null
              ? DateGuardrail.formatYmd(assessmentDate)
              : null,
        },
      );
      if (raw is Map) {
        final m = Map<String, dynamic>.from(raw);
        return (
          submittedCount: (m['submitted_count'] as num?)?.toInt() ?? 0,
          queuedCount: (m['queued_count'] as num?)?.toInt() ?? 0,
          draftsCount: (m['drafts_count'] as num?)?.toInt() ?? 0,
          avgDurationSeconds: (m['avg_duration_seconds'] as num?)?.toInt() ?? 0,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> upsertAssessment(AssessmentSubmission sub) async {
    if (DateGuardrail.isFutureDate(sub.date)) {
      throw Exception('Future-dated assessments cannot be submitted.');
    }
    final validationErr = DateGuardrail.validateSubmissionScores(
      isAbsent: sub.isAbsent,
      subScores: sub.subScores,
    );
    if (validationErr != null) {
      throw Exception(validationErr);
    }

    final basePayload = <String, dynamic>{
      'id': sub.id,
      'allocation_id': sub.allocationId,
      'staff_id': sub.staffId,
      'canonical_teacher_key': sub.canonicalTeacherKey.isNotEmpty
          ? sub.canonicalTeacherKey
          : sub.teacherId,
      'staff_code': sub.teacherCode,
      'entered_teacher_name': sub.enteredTeacherName,
      'matched_teacher_name': sub.matchedTeacherName,
      'match_confidence': sub.matchConfidence,
      'department': sub.department,
      'class_id': sub.classId,
      'class_name': sub.classRoom,
      'subject_id': sub.subjectId,
      'subject_name': sub.subject,
      'officer_user_id': sub.officerId.isEmpty ? null : sub.officerId,
      'officer_name': sub.officerName,
      'category': sub.category.name,
      'week_number': sub.weekNumber,
      'cycle_number': sub.cycleNumber,
      'day_of_week': sub.dayOfWeek,
      'assessment_date': sub.date.toIso8601String().split('T').first,
      'is_absent': sub.isAbsent,
      'sub_scores': {
        for (final e in sub.subScores.entries) e.key.toString(): e.value,
      },
      'raw_parameter_totals': sub.allRawParameterTotals,
      'total_raw_score': sub.totalRawScore,
      'notes': sub.notes,
      'term_title': sub.termTitle,
      'started_at': sub.startedAt?.toIso8601String(),
      'completed_at': sub.completedAt?.toIso8601String(),
      'duration_seconds': sub.durationSeconds,
      'submitted_at': (sub.completedAt ?? DateTime.now().toUtc()).toIso8601String(),
    };
    try {
      await _client.from('appraisal_assessments').upsert({
        ...basePayload,
        'assessment_context': sub.assessmentContext,
        'submission_method': sub.submissionMethod,
        'photo_attachments': sub.photoAttachments,
        'teacher_name_snapshot': sub.effectiveTeacherNameSnapshot,
        'teacher_code_snapshot': sub.effectiveTeacherCodeSnapshot,
      });
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST204' ||
          e.message.contains('teacher_name_snapshot') ||
          e.message.contains('teacher_code_snapshot') ||
          e.message.contains('submission_method') ||
          e.message.contains('assessment_context') ||
          e.message.contains('photo_attachments')) {
        try {
          await _client.from('appraisal_assessments').upsert({
            ...basePayload,
            'assessment_context':
                sub.isExcelUpload ? 'excel_upload' : sub.assessmentContext,
            'photo_attachments': sub.photoAttachments,
          });
        } on PostgrestException catch (_) {
          await _client.from('appraisal_assessments').upsert(basePayload);
        }
      } else {
        rethrow;
      }
    }
  }

  Future<void> deleteAssessment(String id) async {
    await _client.from('appraisal_assessments').delete().eq('id', id);
  }

  Future<List<AssessmentSubmission>> fetchDrafts({
    required bool isAdmin,
    required String userId,
    String? termTitle,
    int? weekNumber,
  }) async {
    Future<dynamic> runQuery(String cols) {
      var query = _client.from('appraisal_drafts').select(cols);
      if (!isAdmin) {
        query = query.eq('officer_user_id', userId);
      }
      if (termTitle != null && termTitle.trim().isNotEmpty) {
        query = query.eq('term_title', termTitle.trim());
      }
      if (weekNumber != null) {
        query = query.eq('week_number', weekNumber);
      }
      return query.order('updated_at', ascending: false);
    }

    dynamic rows;
    try {
      rows = await runQuery(_draftCols);
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      rows = await runQuery('*');
    }
    return (rows as List<dynamic>)
        .map((r) => _assessmentFromDb(r as Map<String, dynamic>, isDraft: true))
        .toList();
  }

  static const String _reviewLaterTag = '[REVIEW:LATER]';
  static const String _reviewPendingTag = '[REVIEW:PENDING]';

  static String _encodeDraftNotes(AssessmentSubmission draft) {
    final clean = draft.notes
        .replaceAll(_reviewLaterTag, '')
        .replaceAll(_reviewPendingTag, '')
        .trim();
    if (!draft.isManualReview) return clean;
    final tag = draft.isSavedForLaterReview
        ? _reviewLaterTag
        : _reviewPendingTag;
    return clean.isEmpty ? tag : '$tag $clean';
  }

  Future<void> upsertDraft(AssessmentSubmission draft) async {
    final effectiveOfficerId = draft.officerId.trim().isNotEmpty
        ? draft.officerId.trim()
        : (_client.auth.currentUser?.id ?? '');
    final encodedNotes = _encodeDraftNotes(draft);
    final basePayload = <String, dynamic>{
      'id': draft.id,
      'allocation_id': draft.allocationId,
      'staff_id': draft.staffId,
      'canonical_teacher_key': draft.canonicalTeacherKey.isNotEmpty
          ? draft.canonicalTeacherKey
          : draft.teacherId,
      'staff_code': draft.teacherCode,
      'entered_teacher_name': draft.enteredTeacherName,
      'matched_teacher_name': draft.matchedTeacherName,
      'match_confidence': draft.matchConfidence,
      'department': draft.department,
      'class_id': draft.classId,
      'class_name': draft.classRoom,
      'subject_id': draft.subjectId,
      'subject_name': draft.subject,
      'officer_user_id': effectiveOfficerId,
      'officer_name': draft.officerName,
      'category': draft.category.name,
      'week_number': draft.weekNumber,
      'cycle_number': draft.cycleNumber,
      'day_of_week': draft.dayOfWeek,
      'assessment_date': draft.date.toIso8601String().split('T').first,
      'is_absent': draft.isAbsent,
      'sub_scores': {
        for (final e in draft.subScores.entries) e.key.toString(): e.value,
      },
      'notes': encodedNotes,
      'term_title': draft.termTitle,
      'draft_type': draft.isQueuedOffline ? 'queued_offline' : 'manual',
      'started_at': draft.startedAt?.toIso8601String(),
      'completed_at': draft.completedAt?.toIso8601String(),
      'duration_seconds': draft.durationSeconds,
    };
    try {
      await _client.from('appraisal_drafts').upsert({
        ...basePayload,
        'assessment_context': draft.assessmentContext,
        'photo_attachments': draft.photoAttachments,
        'teacher_name_snapshot': draft.effectiveTeacherNameSnapshot,
        'teacher_code_snapshot': draft.effectiveTeacherCodeSnapshot,
      });
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST204' ||
          e.message.contains('teacher_name_snapshot') ||
          e.message.contains('teacher_code_snapshot') ||
          e.message.contains('assessment_context') ||
          e.message.contains('photo_attachments')) {
        await _client.from('appraisal_drafts').upsert(basePayload);
      } else {
        rethrow;
      }
    }
  }

  Future<void> deleteDraft(String id) async {
    await _client.from('appraisal_drafts').delete().eq('id', id);
  }

  RealtimeChannel subscribeToLiveUpdates({
    required void Function() onAnyChange,
  }) {
    final channel = _client.channel('jc_appraisal_live_sync');
    for (final tbl in const [
      'appraisal_assessments',
      'appraisal_allocations',
      'appraisal_user_roles',
      'appraisal_drafts',
      'assessment_mercy_unlocks',
      'compliance_reports',
      'user_roles',
      'notifications',
      'staff',
      'classes',
      'subjects',
    ]) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: tbl,
        callback: (_) => onAnyChange(),
      );
    }
    channel.subscribe();
    return channel;
  }

  void unsubscribeChannel(RealtimeChannel? channel) {
    if (channel != null) {
      _client.removeChannel(channel);
    }
  }

  AssessmentSubmission _assessmentFromDb(
    Map<String, dynamic> row, {
    required bool isDraft,
  }) {
    final rawScores = row['sub_scores'] as Map<String, dynamic>? ?? {};
    final parsed = <int, List<double>>{};
    for (final e in rawScores.entries) {
      parsed[int.parse(e.key)] =
          (e.value as List<dynamic>).map((v) => (v as num).toDouble()).toList();
    }
    final canonical = (row['canonical_teacher_key'] as String?) ??
        (row['staff_id'] as String?) ??
        (row['teacher_id'] as String?) ??
        '';
    final snapName = (row['teacher_name_snapshot'] as String?) ?? '';
    final snapCode = (row['teacher_code_snapshot'] as String?) ?? '';
    final rawCode = (row['staff_code'] as String?) ?? '';
    final rawMatched = (row['matched_teacher_name'] as String?) ?? '';
    final rawNotes = (row['notes'] as String?) ?? '';
    final cleanNotes = rawNotes
        .replaceAll(_reviewLaterTag, '')
        .replaceAll(_reviewPendingTag, '')
        .trim();
    final rowId = row['id'].toString();
    var resolvedContext =
        (row['assessment_context'] as String?) ?? 'class_assessment';
    if (isDraft &&
        (resolvedContext == 'class_assessment' || resolvedContext.isEmpty)) {
      if (rawNotes.contains(_reviewLaterTag)) {
        resolvedContext = AssessmentSubmission.contextManualReviewSavedLater;
      } else if (rawNotes.contains(_reviewPendingTag) ||
          rowId.startsWith('rev_')) {
        resolvedContext = AssessmentSubmission.contextManualReviewPending;
      }
    }
    return AssessmentSubmission(
      id: rowId,
      allocationId: row['allocation_id'] as String?,
      teacherId: canonical,
      canonicalTeacherKey: canonical,
      staffId: row['staff_id'] as String?,
      teacherCode: rawCode.isNotEmpty ? rawCode : snapCode,
      enteredTeacherName: (row['entered_teacher_name'] as String?) ?? '',
      matchedTeacherName: rawMatched.isNotEmpty ? rawMatched : snapName,
      matchConfidence: (row['match_confidence'] as num?)?.toDouble() ?? 1.0,
      department: (row['department'] as String?) ?? '',
      classId: row['class_id'] as String?,
      classRoom: (row['class_name'] as String?) ?? '',
      subjectId: row['subject_id'] as String?,
      subject: (row['subject_name'] as String?) ?? '',
      officerId: (row['officer_user_id'] as String?) ?? '',
      officerName: (row['officer_name'] as String?) ?? '',
      category: AssessmentCategory.values.firstWhere(
        (c) => c.name == row['category'],
        orElse: () => AssessmentCategory.nurseryPrimary,
      ),
      weekNumber: (row['week_number'] as num).toInt(),
      cycleNumber: (row['cycle_number'] as num?)?.toInt() ?? 1,
      dayOfWeek: (row['day_of_week'] as String?) ?? 'Monday',
      date: DateTime.parse(row['assessment_date'] as String),
      isAbsent: (row['is_absent'] as bool?) ?? false,
      subScores: parsed,
      notes: cleanNotes,
      termTitle: (row['term_title'] as String?) ?? '',
      startedAt: row['started_at'] != null
          ? DateTime.tryParse(row['started_at'] as String)
          : null,
      completedAt: row['completed_at'] != null
          ? DateTime.tryParse(row['completed_at'] as String)
          : (row['submitted_at'] != null
              ? DateTime.tryParse(row['submitted_at'] as String)
              : null),
      durationSeconds: (row['duration_seconds'] as num?)?.toInt() ?? 0,
      isDraft: isDraft,
      isQueuedOffline: isDraft &&
          (row['draft_type'] as String?) == 'queued_offline',
      synced: !isDraft,
      assessmentContext: resolvedContext,
      submissionMethod: (row['submission_method'] as String?) ??
          (rowId.startsWith('rev_') || resolvedContext == 'excel_upload'
              ? 'excel_upload'
              : 'app'),
      photoAttachments: ((row['photo_attachments'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      teacherNameSnapshot: snapName,
      teacherCodeSnapshot: snapCode,
    );
  }

  // ---------------------------------------------------------------------------
  // EVIDENCE UPLOAD & SHARED `public.compliance_reports` / `compliance_checks`
  // ---------------------------------------------------------------------------

  Future<List<ComplianceCheckItem>> fetchAcademicComplianceChecks() async {
    final rows = await _client
        .from('compliance_checks')
        .select(
          'id, area_id, name, check_code, division, area_name, description, order_index, is_active',
        )
        .ilike('area_id', 'academic')
        .eq('is_active', true)
        .order('order_index', ascending: true);
    return (rows as List<dynamic>)
        .map((r) => ComplianceCheckItem.fromJson(r as Map<String, dynamic>))
        .where((c) =>
            c.id.isNotEmpty &&
            c.name.isNotEmpty &&
            !c.id.toUpperCase().startsWith('DIS') &&
            c.areaId.toLowerCase() != 'discipline')
        .toList();
  }

  Future<String> uploadEvidenceToBackblaze(
    MediaEvidenceItem media, {
    String? reportId,
  }) async {
    if (media.uploadedUrl.isNotEmpty) return media.uploadedUrl;
    if (media.dataBase64.isEmpty) {
      throw Exception('Missing media bytes for evidence upload.');
    }
    final res = await _client.functions.invoke(
      'b2-upload',
      body: {
        'fileName': media.fileName,
        'contentType': media.contentType,
        'dataBase64': media.dataBase64,
        if (reportId != null && reportId.isNotEmpty) 'reportId': reportId,
      },
    );
    if (res.status >= 400) {
      final err = (res.data is Map && (res.data as Map)['error'] != null)
          ? (res.data as Map)['error'].toString()
          : 'Evidence upload failed (HTTP ${res.status})';
      throw Exception(err);
    }
    final data = res.data as Map<String, dynamic>?;
    final url = data?['url'] as String?;
    if (url == null || url.isEmpty) {
      throw Exception('Evidence upload did not return a download URL.');
    }
    return url;
  }

  Future<void> insertComplianceReport(ComplianceReport report) async {
    final payload = report.toDbInsertJson();
    final authUid = _client.auth.currentUser?.id;
    if (ComplianceReport.isValidUuid(authUid)) {
      payload['reported_by'] = authUid;
      payload['reporter_id'] = authUid;
    }

    try {
      await _client.from('compliance_reports').insert(payload);
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        // Already inserted into compliance_reports.
        return;
      }
      if (e.code == '23503' || e.code == '22P02') {
        // Retry removing ONLY the specific failing optional FK column.
        // Never remove `staff_id` on Academic reports (violates chk_compliance_reports_staff_integrity).
        final msg = '${e.message} ${e.details ?? ''}'.toLowerCase();
        final fallback = Map<String, dynamic>.from(payload);
        var removedAny = false;
        if (msg.contains('check_id') || msg.contains('compliance_checks')) {
          fallback.remove('check_id');
          removedAny = true;
        }
        if (msg.contains('class_id') || msg.contains('classes')) {
          fallback.remove('class_id');
          removedAny = true;
        }
        if (msg.contains('subject_id') || msg.contains('subjects')) {
          fallback.remove('subject_id');
          removedAny = true;
        }
        if (!removedAny) {
          fallback
            ..remove('check_id')
            ..remove('class_id')
            ..remove('subject_id');
        }
        try {
          await _client.from('compliance_reports').insert(fallback);
        } on PostgrestException catch (e2) {
          if (e2.code != '23505') rethrow;
        }
      } else {
        rethrow;
      }
    }

    // Notify Compliance Division super_admins in real-time via shared `notifications`
    try {
      await _client.from('notifications').insert({
        'event_key': 'new_sub_${report.id}',
        'type': 'NEW_SUBMISSION',
        'title': 'New Exception: ${report.staffName} (${report.staffCode})',
        'body': '${report.category}: ${report.exception}',
        'report_id': report.id,
        'recipient_role': 'super_admin',
        if (ComplianceReport.isValidUuid(payload['reported_by'] as String?))
          'actor_user_id': payload['reported_by'],
        'actor_name': report.reporterName,
        'metadata': {
          'source': 'appraisal',
          'report_number': report.reportNumber,
          'division': report.division,
          'week_number': report.weekNumber.clamp(1, 12),
        },
      });
    } catch (_) {}
  }

  /// Best-effort insert of an Appraisal notification into shared `public.notifications`
  /// so devices that were offline receive split/move/unlock/review alerts upon reconnecting.
  Future<void> insertAppraisalNotification({
    required String eventKey,
    required String type,
    required String title,
    required String body,
    required String route,
    required String recipientRole,
    String? recipientUserId,
    String? actorUserId,
    String? actorName,
  }) async {
    try {
      await _client.from('notifications').insert({
        'event_key': eventKey,
        'type': type,
        'title': title,
        'body': body,
        'recipient_role': recipientRole,
        if (ComplianceReport.isValidUuid(actorUserId)) 'actor_user_id': actorUserId,
        if (actorName != null && actorName.trim().isNotEmpty)
          'actor_name': actorName.trim(),
        'metadata': {
          'app': 'jc_appraisal',
          'route': route,
          if (recipientUserId != null && recipientUserId.isNotEmpty)
            'recipient_user_id': recipientUserId,
        },
      });
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> fetchRecentAppraisalNotifications({
    required String userId,
    required bool isAdmin,
  }) async {
    try {
      final rows = await _client
          .from('notifications')
          .select('event_key, type, title, body, recipient_role, metadata, created_at')
          .like('type', 'APPRAISAL_%')
          .order('created_at', ascending: false)
          .limit(50);
      final out = <Map<String, dynamic>>[];
      for (final raw in (rows as List<dynamic>)) {
        final m = Map<String, dynamic>.from(raw as Map);
        final role = (m['recipient_role'] as String?) ?? '';
        final meta = (m['metadata'] is Map)
            ? Map<String, dynamic>.from(m['metadata'] as Map)
            : const <String, dynamic>{};
        final targetUser = (meta['recipient_user_id'] as String?) ?? '';
        if (targetUser.isNotEmpty) {
          if (targetUser != userId) continue;
        } else if (isAdmin) {
          if (role != 'appraisal_admin' && role != 'super_admin') continue;
        } else {
          if (role != 'appraisal_officer') continue;
        }
        out.add(m);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<List<ComplianceReport>> fetchMyComplianceReports({
    required String userId,
  }) async {
    final rows = await _client
        .from('compliance_reports')
        .select()
        .or('reported_by.eq.$userId,reporter_id.eq.$userId')
        .order('created_at', ascending: false)
        .limit(60);
    return (rows as List<dynamic>)
        .map((r) => ComplianceReport.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  // ---------------------------------------------------------------------------
  // ADMIN-ONLY MISSED ASSESSMENT MERCY UNLOCKS (48H REOPEN WINDOW)
  // ---------------------------------------------------------------------------

  Future<List<AssessmentMercyUnlock>> fetchMercyUnlocks({
    required bool isAdmin,
    required String userId,
    String? termId,
  }) async {
    Future<dynamic> runQuery(String cols) {
      var query = _client.from('assessment_mercy_unlocks').select(cols);
      if (!isAdmin) {
        query = query.eq('officer_id', userId);
      }
      if (termId != null && termId.trim().isNotEmpty) {
        query = query.eq('term_id', termId.trim());
      }
      return query.order('unlocked_at', ascending: false);
    }

    try {
      dynamic rows;
      try {
        rows = await runQuery(_mercyUnlockCols);
      } catch (e) {
        if (!_isMissingColumnError(e)) rethrow;
        rows = await runQuery(_mercyUnlockLegacyCols);
      }
      return (rows as List<dynamic>)
          .map(
            (r) => AssessmentMercyUnlock.fromJson(r as Map<String, dynamic>),
          )
          .toList();
    } on PostgrestException catch (e) {
      // Gracefully tolerate unmigrated DBs until schema.sql is applied
      if (e.code == '42P01' || e.code == 'PGRST205') {
        return const [];
      }
      rethrow;
    }
  }

  Future<void> upsertMercyUnlocks(List<AssessmentMercyUnlock> unlocks) async {
    if (unlocks.isEmpty) return;
    try {
      await _client.from('assessment_mercy_unlocks').upsert(
            unlocks.map((u) => u.toDbJson()).toList(),
            onConflict:
                'term_id,assessment_date,schedule_type,officer_id,teacher_code',
          );
    } catch (e) {
      if (!_isMissingColumnError(e)) rethrow;
      await _client.from('assessment_mercy_unlocks').upsert(
            unlocks
                .map((u) => u.toDbJson(includeBackendTracking: false))
                .toList(),
            onConflict:
                'term_id,assessment_date,schedule_type,officer_id,teacher_code',
          );
    }
  }

  Future<void> deleteMercyUnlock(String unlockId) async {
    await _client
        .from('assessment_mercy_unlocks')
        .delete()
        .eq('id', unlockId);
  }
}
