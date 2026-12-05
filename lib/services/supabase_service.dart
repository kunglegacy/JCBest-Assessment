import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import 'date_guardrail.dart';

/// Encapsulates all Supabase Auth, Shared-DB queries (`staff`, `classes`,
/// `subjects`, `reporting_periods`), Appraisal-specific tables (`appraisal_*`),
/// Realtime, and the `admin-manage-user` Edge Function.
class SupabaseService {
  SupabaseService({SupabaseClient? client}) : _clientOverride = client;

  final SupabaseClient? _clientOverride;
  SupabaseClient get _client => _clientOverride ?? Supabase.instance.client;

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
    final data = await _client
        .from('appraisal_user_roles')
        .select()
        .eq('user_id', userId)
        .maybeSingle();
    if (data == null) return null;
    return UserProfile.fromJson(data);
  }

  Future<List<UserProfile>> fetchAllProfiles() async {
    final rows = await _client
        .from('appraisal_user_roles')
        .select()
        .order('app_role', ascending: true)
        .order('full_name', ascending: true);
    return (rows as List<dynamic>)
        .map((r) => UserProfile.fromJson(r as Map<String, dynamic>))
        .toList();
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

  /// Calls the `admin-manage-user` Edge Function (server holds secret key).
  Future<UserProfile> adminCreateUser({
    required String email,
    required String password,
    required String fullName,
    required UserRole role,
    required DutyMode dutyMode,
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
  Future<List<StaffMember>> fetchStaffRegistry({bool includeInactive = false}) async {
    var query = _client.from('staff').select();
    if (!includeInactive) {
      query = query.eq('active', true);
    }
    final rows = await query.order('name', ascending: true);
    return (rows as List<dynamic>)
        .map((r) => StaffMember.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  Future<StaffMember> upsertStaffMember(StaffMember staff, {required bool isNew}) async {
    final payload = {
      if (!isNew) 'id': staff.id,
      'staff_code': staff.staffCode.trim(),
      'name': staff.name.trim(),
      'department': staff.department.trim(),
      'staff_group': staff.staffGroup.trim(),
      'role': staff.role.trim(),
      'school_section': staff.schoolSection.trim(),
      'assigned_location': staff.assignedLocation.trim(),
      'subjects': staff.subjects.trim(),
      'status': staff.active ? 'Active' : 'Archived',
      'active': staff.active,
    };
    final row = isNew
        ? await _client.from('staff').insert(payload).select().single()
        : await _client
            .from('staff')
            .update(payload)
            .eq('id', staff.id)
            .select()
            .single();
    return StaffMember.fromJson(row);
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

  Future<List<SchoolClass>> fetchClasses() async {
    final rows = await _client
        .from('classes')
        .select()
        .order('order_index', ascending: true)
        .order('name', ascending: true);
    return (rows as List<dynamic>)
        .map((r) => SchoolClass.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  Future<List<SchoolSubject>> fetchSubjects() async {
    final rows = await _client
        .from('subjects')
        .select()
        .order('discipline_group', ascending: true)
        .order('name', ascending: true);
    return (rows as List<dynamic>)
        .map((r) => SchoolSubject.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  // ---------------------------------------------------------------------------
  // APPRAISAL CONFIG, ALLOCATIONS, ASSESSMENTS & DRAFTS
  // ---------------------------------------------------------------------------
  Future<AppraisalConfig> fetchTermConfig() async {
    final row = await _client
        .from('appraisal_term_config')
        .select()
        .eq('id', 1)
        .maybeSingle();
    if (row == null) return const AppraisalConfig();
    return AppraisalConfig(
      schoolName: (row['school_name'] as String?) ?? 'JC-BEST SCHOOLS, INTERNATIONAL',
      termTitle: (row['term_title'] as String?) ?? 'FIRST TERM 2026/2027',
      termStartDate: row['term_start_date'] != null
          ? DateTime.tryParse(row['term_start_date'] as String)
          : null,
      currentWeek: (row['current_week'] as num?)?.toInt() ?? 1,
      currentCycle: (row['current_cycle'] as num?)?.toInt() ?? 1,
      nurPriDivisor: (row['nur_pri_divisor'] as num?)?.toDouble() ?? 113.0,
      secDivisor: (row['sec_divisor'] as num?)?.toDouble() ?? 115.0,
    );
  }

  Future<void> saveTermConfig(AppraisalConfig config) async {
    await _client.from('appraisal_term_config').upsert({
      'id': 1,
      'school_name': config.schoolName,
      'term_title': config.termTitle,
      'term_start_date':
          config.termStartDate.toIso8601String().split('T').first,
      'current_week': config.currentWeek,
      'current_cycle': config.currentCycle,
      'nur_pri_divisor': config.nurPriDivisor,
      'sec_divisor': config.secDivisor,
    });
  }

  Future<List<AllocationSlot>> fetchAllocations({
    required bool isAdmin,
    required String userId,
  }) async {
    var query = _client.from('appraisal_allocations').select();
    if (!isAdmin) {
      query = query.eq('officer_user_id', userId);
    }
    final rows = await query
        .order('week_number', ascending: true)
        .order('scheduled_date', ascending: true);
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
  }) async {
    var query = _client.from('appraisal_assessments').select();
    if (!isAdmin) {
      query = query.eq('officer_user_id', userId);
    }
    final rows = await query.order('submitted_at', ascending: false);
    return (rows as List<dynamic>)
        .map((r) => _assessmentFromDb(r as Map<String, dynamic>, isDraft: false))
        .toList();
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

    await _client.from('appraisal_assessments').upsert({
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
    });
  }

  Future<void> deleteAssessment(String id) async {
    await _client.from('appraisal_assessments').delete().eq('id', id);
  }

  Future<List<AssessmentSubmission>> fetchDrafts({
    required bool isAdmin,
    required String userId,
  }) async {
    var query = _client.from('appraisal_drafts').select();
    if (!isAdmin) {
      query = query.eq('officer_user_id', userId);
    }
    final rows = await query.order('updated_at', ascending: false);
    return (rows as List<dynamic>)
        .map((r) => _assessmentFromDb(r as Map<String, dynamic>, isDraft: true))
        .toList();
  }

  Future<void> upsertDraft(AssessmentSubmission draft) async {
    await _client.from('appraisal_drafts').upsert({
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
      'officer_user_id': draft.officerId,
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
      'notes': draft.notes,
      'term_title': draft.termTitle,
      'draft_type': draft.isQueuedOffline ? 'queued_offline' : 'manual',
      'started_at': draft.startedAt?.toIso8601String(),
      'completed_at': draft.completedAt?.toIso8601String(),
      'duration_seconds': draft.durationSeconds,
    });
  }

  Future<void> deleteDraft(String id) async {
    await _client.from('appraisal_drafts').delete().eq('id', id);
  }

  Future<List<AuditLogEntry>> fetchAuditLogs({int limit = 100}) async {
    final rows = await _client
        .from('appraisal_audit_logs')
        .select()
        .order('created_at', ascending: false)
        .limit(limit);
    return (rows as List<dynamic>)
        .map((r) => AuditLogEntry.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  Future<void> logAudit({
    required String actorId,
    required String actorName,
    required String action,
    required String entityType,
    String? entityId,
    Map<String, dynamic> details = const {},
  }) async {
    try {
      await _client.from('appraisal_audit_logs').insert({
        'actor_user_id': actorId,
        'actor_name': actorName,
        'action': action,
        'entity_type': entityType,
        'entity_id': entityId,
        'details': details,
      });
    } catch (_) {}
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
    return AssessmentSubmission(
      id: row['id'].toString(),
      allocationId: row['allocation_id'] as String?,
      teacherId: canonical,
      canonicalTeacherKey: canonical,
      staffId: row['staff_id'] as String?,
      teacherCode: (row['staff_code'] as String?) ?? '',
      enteredTeacherName: (row['entered_teacher_name'] as String?) ?? '',
      matchedTeacherName: (row['matched_teacher_name'] as String?) ?? '',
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
      notes: (row['notes'] as String?) ?? '',
      termTitle: (row['term_title'] as String?) ?? '',
      startedAt: row['started_at'] != null
          ? DateTime.tryParse(row['started_at'] as String)
          : null,
      completedAt: row['completed_at'] != null
          ? DateTime.tryParse(row['completed_at'] as String)
          : null,
      durationSeconds: (row['duration_seconds'] as num?)?.toInt() ?? 0,
      isDraft: isDraft,
      isQueuedOffline: isDraft &&
          (row['draft_type'] as String?) == 'queued_offline',
      synced: !isDraft,
    );
  }
}
