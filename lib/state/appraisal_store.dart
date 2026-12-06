import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/assessment_models.dart';
import '../models/compliance_models.dart';
import '../models/phase2_models.dart';
import '../services/allocation_engine.dart';
import '../services/allocation_excel_service.dart';
import '../services/analytics_engine.dart';
import '../services/appraisal_excel_service.dart';
import '../services/daily_sheet_service.dart';
import '../services/date_guardrail.dart';
import '../services/file_export_helper.dart';
import '../services/offline_storage_service.dart';
import '../services/scoring_engine.dart';
import '../services/supabase_service.dart';
import '../services/teacher_identity_matcher.dart';

/// Live reactive application state backed by the shared JC-BEST Supabase
/// database (`staff`, `classes`, `subjects`) and dedicated `appraisal_*` tables.
/// Contains ZERO hardcoded demo submissions or demo officers.
class AppraisalStore extends ChangeNotifier {
  AppraisalStore({
    this.offlineTestMode = false,
    SupabaseService? supabaseService,
    OfflineStorageService? offlineStorage,
  })  : _supabase = supabaseService ?? SupabaseService(),
        _storage = offlineStorage ?? const OfflineStorageService();

  final bool offlineTestMode;
  final SupabaseService _supabase;
  final OfflineStorageService _storage;

  final List<StaffMember> _staffRegistry = [];
  final List<SchoolClass> _classes = [];
  final List<SchoolSubject> _subjects = [];
  final List<String> _disciplineGroups = [
    'Life Sciences',
    'Physical Sciences',
    'Social Sciences',
    'Languages',
  ];
  final List<String> _divisions = [
    'Academic',
    'CDS',
    'Operation',
    'Discipline',
  ];
  final List<AssessmentSubmission> _submissions = [];
  final List<AssessmentSubmission> _offlineDrafts = [];
  final List<AllocationSlot> _allocations = [];
  final List<AllocationSlot> _draftAllocations = [];
  final List<UserProfile> _allProfiles = [];
  final List<AuditLogEntry> _auditLogs = [];
  final List<ComplianceReport> _myComplianceReports = [];

  AppraisalConfig _config = const AppraisalConfig();
  UserProfile? _currentUser;
  bool _isOnline = true;
  bool _isLoading = false;
  bool _isSyncing = false;
  bool _isSuspendedBlocked = false;
  String? _authError;
  String? _lastBackupPath;
  DeviceBiometricSettings _deviceBiometrics = const DeviceBiometricSettings();

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  RealtimeChannel? _realtimeChannel;
  bool _disposed = false;

  // ---------------------------------------------------------------------------
  // GETTERS
  // ---------------------------------------------------------------------------
  List<StaffMember> get staffRegistry => List.unmodifiable(_staffRegistry);
  List<SchoolClass> get classes => List.unmodifiable(_classes);
  List<SchoolSubject> get subjects => List.unmodifiable(_subjects);
  List<String> get disciplineGroups => List.unmodifiable(_disciplineGroups);
  List<String> get divisions => List.unmodifiable(_divisions);
  List<AllocationSlot> get draftAllocations => List.unmodifiable(_draftAllocations);

  /// A term is locked once it has started and until Week 13 concludes (> Week 13).
  bool get isTermLocked {
    final today = DateGuardrail.dateOnly(DateTime.now());
    final start = DateGuardrail.dateOnly(_config.termStartDate);
    if (today.isBefore(start)) return false;
    return effectiveCurrentWeek <= 13;
  }

  /// Live canonical teacher profiles built from `public.staff` merged with any
  /// canonical teacher identities created via assessments (never demo data).
  List<TeacherProfile> get teachers => _buildCanonicalTeachers();

  List<AssessmentSubmission> get submissions =>
      List.unmodifiable(_submissions.reversed);
  List<AssessmentSubmission> get offlineDrafts =>
      List.unmodifiable(_offlineDrafts.reversed);
  List<AllocationSlot> get allocations => List.unmodifiable(_allocations);
  List<UserProfile> get allProfiles => List.unmodifiable(_allProfiles);
  List<AuditLogEntry> get auditLogs => List.unmodifiable(_auditLogs);
  List<ComplianceReport> get myComplianceReports =>
      List.unmodifiable(_myComplianceReports);
  List<ComplianceReport> get queuedComplianceReports =>
      _myComplianceReports.where((r) => !r.synced).toList();

  AppraisalConfig get config => _config;
  UserProfile? get currentUser => _currentUser;
  bool get isAuthenticated => _currentUser != null && !_currentUser!.isSuspended;
  bool get isAdmin => _currentUser?.isAdmin ?? false;
  bool get isDirectorate =>
      _currentUser != null && !_currentUser!.isAdmin;
  bool get isOnline => _isOnline;
  bool get isLoading => _isLoading;
  bool get isSyncing => _isSyncing;
  bool get isSuspendedBlocked => _isSuspendedBlocked;
  String? get authError => _authError;
  String? get lastBackupPath => _lastBackupPath;
  DeviceBiometricSettings get deviceBiometrics => _deviceBiometrics;

  List<AllocationSlot> get myAllocations {
    final user = _currentUser;
    if (user == null) return const [];
    final upperName = user.fullName.trim().toUpperCase();
    return _allocations
        .where(
          (a) =>
              a.officerId == user.id ||
              a.officerName.trim().toUpperCase() == upperName,
        )
        .toList();
  }

  List<AllocationSlot> get myTodayAllocations {
    final today = DateGuardrail.dateOnly(DateTime.now());
    return myAllocations
        .where((a) => DateGuardrail.dateOnly(a.scheduledDate) == today)
        .toList();
  }

  List<AssessmentSubmission> get queuedSubmissions =>
      _offlineDrafts.where((d) => d.isQueuedOffline).toList().reversed.toList();

  List<AssessmentSubmission> get manualDrafts =>
      _offlineDrafts.where((d) => !d.isQueuedOffline).toList().reversed.toList();

  int get effectiveCurrentWeek => _config.weekForDate(DateTime.now());

  List<AssessmentSubmission> get mySubmissions {
    final user = _currentUser;
    if (user == null) return const [];
    final upperName = user.fullName.trim().toUpperCase();
    return _submissions
        .where(
          (s) =>
              (s.termTitle.isEmpty || s.termTitle == _config.termTitle) &&
              (s.officerId == user.id ||
                  s.officerName.trim().toUpperCase() == upperName),
        )
        .toList()
        .reversed
        .toList();
  }

  Future<void> saveActiveAssessmentSession(Map<String, dynamic>? snapshot) async {
    final userId = _currentUser?.id;
    if (userId == null || offlineTestMode) return;
    await _storage.saveActiveSession(userId, snapshot);
  }

  Future<Map<String, dynamic>?> loadActiveAssessmentSession() async {
    final userId = _currentUser?.id;
    if (userId == null || offlineTestMode) return null;
    return _storage.loadActiveSession(userId);
  }

  // ---------------------------------------------------------------------------
  // INITIALIZATION & CONNECTIVITY
  // ---------------------------------------------------------------------------
  Future<void> initialize() async {
    if (offlineTestMode) return;
    _isLoading = true;
    notifyListeners();

    try {
      // 1. Parallel local cache hydration (0ms network wait so UI opens immediately)
      final results = await Future.wait<dynamic>([
        _storage.loadConfig(),
        _storage.loadStaffRegistry(),
        _storage.loadClasses(),
        _storage.loadSubjects(),
        _storage.loadAllocations(),
        _storage.loadSubmissions(),
        _storage.loadCachedProfile(),
      ]);

      final cachedConfig = results[0] as AppraisalConfig?;
      if (cachedConfig != null) _config = cachedConfig;

      final cachedStaff = results[1] as List<StaffMember>;
      if (cachedStaff.isNotEmpty) {
        _staffRegistry
          ..clear()
          ..addAll(cachedStaff);
      }
      final cachedClasses = results[2] as List<SchoolClass>;
      if (cachedClasses.isNotEmpty) {
        _classes
          ..clear()
          ..addAll(cachedClasses);
      }
      final cachedSubjects = results[3] as List<SchoolSubject>;
      if (cachedSubjects.isNotEmpty) {
        _subjects
          ..clear()
          ..addAll(cachedSubjects);
      }
      final cachedAllocs = results[4] as List<AllocationSlot>;
      if (cachedAllocs.isNotEmpty) {
        _allocations
          ..clear()
          ..addAll(cachedAllocs);
      }
      final cachedSubs = results[5] as List<AssessmentSubmission>;
      if (cachedSubs.isNotEmpty) {
        _submissions
          ..clear()
          ..addAll(cachedSubs);
      }

      final cachedProfile = results[6] as UserProfile?;
      if (cachedProfile != null && !cachedProfile.isSuspended) {
        await _applySignedInProfile(cachedProfile, offlineRestore: true);
      }
    } catch (_) {
      // Graceful fallback to Sign-In screen
    } finally {
      _isLoading = false;
      _safeNotify();
    }

    // 2. Non-blocking connectivity listener & background cloud sync
    unawaited(_initConnectivityAndBackgroundSync());
  }

  Future<void> _initConnectivityAndBackgroundSync() async {
    try {
      final results = await Connectivity().checkConnectivity();
      _isOnline = results.any((r) => r != ConnectivityResult.none);
      _connectivitySub = Connectivity().onConnectivityChanged.listen((res) {
        final onlineNow = res.any((r) => r != ConnectivityResult.none);
        if (onlineNow != _isOnline) {
          _isOnline = onlineNow;
          _safeNotify();
          if (onlineNow && isAuthenticated) {
            unawaited(refreshFromCloud());
            unawaited(syncPendingDrafts());
            unawaited(syncPendingComplianceReports());
          }
        }
      });
      _safeNotify();

      if (_isOnline) {
        Session? session;
        try {
          session = _supabase.currentSession;
        } catch (_) {}
        if (session != null) {
          await _hydrateAuthenticatedUser(session.user.id);
        } else if (isAuthenticated) {
          await refreshFromCloud();
          await syncPendingDrafts();
          await syncPendingComplianceReports();
        }
      }
    } catch (_) {
      // Stay operational in offline mode
    }
  }

  /// Helper for deterministic unit/widget tests without network calls.
  void seedTestSession({
    required UserProfile user,
    List<UserProfile>? profiles,
    List<AllocationSlot>? allocations,
    List<StaffMember>? staff,
    List<SchoolClass>? classes,
    List<SchoolSubject>? subjects,
    List<AssessmentSubmission>? submissions,
    bool online = true,
  }) {
    _currentUser = user;
    _isOnline = online;
    _isSuspendedBlocked = false;
    _authError = null;
    if (profiles != null) {
      _allProfiles
        ..clear()
        ..addAll(profiles);
    }
    if (allocations != null) {
      _allocations
        ..clear()
        ..addAll(allocations);
    }
    if (staff != null) {
      _staffRegistry
        ..clear()
        ..addAll(staff);
    }
    if (classes != null) {
      _classes
        ..clear()
        ..addAll(classes);
    }
    if (subjects != null) {
      _subjects
        ..clear()
        ..addAll(subjects);
    }
    if (submissions != null) {
      _submissions
        ..clear()
        ..addAll(submissions);
    }
    _safeNotify();
  }

  // ---------------------------------------------------------------------------
  // AUTHENTICATION & ACCOUNT SETTINGS
  // ---------------------------------------------------------------------------
  Future<bool> signIn({
    required String email,
    required String password,
  }) async {
    _isLoading = true;
    _authError = null;
    _isSuspendedBlocked = false;
    notifyListeners();

    try {
      final profile = await _supabase.signIn(email: email, password: password);
      if (profile == null) {
        await _supabase.signOut();
        _authError =
            'No Appraisal access profile is linked to this email. Contact the Head of Assessment.';
        return false;
      }
      if (profile.isSuspended) {
        await _supabase.signOut();
        await _storage.saveCachedProfile(null);
        _currentUser = null;
        _isSuspendedBlocked = true;
        _authError =
            'Your Appraisal portal access has been suspended by the Head of Assessment.';
        return false;
      }

      await _applySignedInProfile(profile);
      await _supabase.logAudit(
        actorId: profile.id,
        actorName: profile.fullName,
        action: 'user_signed_in',
        entityType: 'appraisal_user_roles',
        entityId: profile.id,
      );
      return true;
    } catch (e) {
      _authError = _friendlyError(e);
      return false;
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  Future<void> _hydrateAuthenticatedUser(String userId) async {
    try {
      if (_isOnline) {
        final profile = await _supabase.fetchProfile(userId);
        if (profile == null || profile.isSuspended) {
          await _supabase.signOut();
          await _storage.saveCachedProfile(null);
          _currentUser = null;
          _isSuspendedBlocked = profile?.isSuspended ?? false;
          if (_isSuspendedBlocked) {
            _authError =
                'Your Appraisal portal access has been suspended by the Head of Assessment.';
          }
          return;
        }
        await _applySignedInProfile(profile);
      } else {
        final cached = await _storage.loadCachedProfile();
        if (cached != null && cached.id == userId && !cached.isSuspended) {
          await _applySignedInProfile(cached, offlineRestore: true);
        }
      }
    } catch (_) {
      final cached = await _storage.loadCachedProfile();
      if (cached != null && cached.id == userId && !cached.isSuspended) {
        await _applySignedInProfile(cached, offlineRestore: true);
      }
    }
  }

  Future<void> _applySignedInProfile(
    UserProfile profile, {
    bool offlineRestore = false,
  }) async {
    _currentUser = profile;
    _isSuspendedBlocked = false;
    _authError = null;
    await _storage.saveCachedProfile(profile);

    final localDrafts = await _storage.loadOfflineDrafts(profile.id);
    _offlineDrafts
      ..clear()
      ..addAll(localDrafts);
    _lastBackupPath = await _storage.loadOfficerExcelBackupPath(profile.id);
    _deviceBiometrics = await _storage.loadDeviceBiometrics(profile.id);
    final localCompliance = await _storage.loadComplianceReports(profile.id);
    _myComplianceReports
      ..clear()
      ..addAll(localCompliance);

    if (!offlineRestore && _isOnline) {
      _safeNotify();
      unawaited(
        refreshFromCloud().then((_) async {
          _setupRealtime();
          if (_offlineDrafts.isNotEmpty) {
            await syncPendingDrafts();
          }
          if (queuedComplianceReports.isNotEmpty) {
            await syncPendingComplianceReports();
          }
        }),
      );
    } else {
      final cachedAllocs = await _storage.loadAllocations();
      if (cachedAllocs.isNotEmpty) {
        _allocations
          ..clear()
          ..addAll(cachedAllocs);
      }
      final cachedSubs = await _storage.loadSubmissions();
      if (cachedSubs.isNotEmpty) {
        _submissions
          ..clear()
          ..addAll(cachedSubs);
      }
    }
  }

  void _setupRealtime() {
    if (offlineTestMode) return;
    _supabase.unsubscribeChannel(_realtimeChannel);
    _realtimeChannel = _supabase.subscribeToLiveUpdates(
      onAnyChange: () {
        if (isAuthenticated && _isOnline) {
          unawaited(refreshFromCloud());
        }
      },
    );
  }

  Future<void> refreshFromCloud() async {
    final user = _currentUser;
    if (user == null || !_isOnline || offlineTestMode) return;

    try {
      final latestProfile = await _supabase.fetchProfile(user.id);
      if (latestProfile == null || latestProfile.isSuspended) {
        await signOut();
        _isSuspendedBlocked = true;
        _authError = 'Your account was suspended by the Head of Assessment.';
        _safeNotify();
        return;
      }
      _currentUser = latestProfile;
      await _storage.saveCachedProfile(latestProfile);

      // Fetch term config + shared registries + allocations + assessments in parallel
      final coreFuture = Future.wait<dynamic>([
        _supabase.fetchTermConfig(),
        _supabase.fetchStaffRegistry(includeInactive: latestProfile.isAdmin),
        _supabase.fetchClasses(),
        _supabase.fetchSubjects(),
        _supabase.fetchDisciplineGroups().catchError((_) => <String>[]),
        _supabase.fetchDivisions().catchError((_) => <String>[]),
        _supabase.fetchAllocations(
          isAdmin: latestProfile.isAdmin,
          userId: latestProfile.id,
        ),
        _supabase.fetchAssessments(
          isAdmin: latestProfile.isAdmin,
          userId: latestProfile.id,
        ),
        if (latestProfile.isAdmin) _supabase.fetchAllProfiles(),
        if (latestProfile.isAdmin) _supabase.fetchAuditLogs(),
      ]);

      final batch = await coreFuture;

      final remoteConfig = batch[0] as AppraisalConfig;
      if (_config.termTitle.isNotEmpty &&
          remoteConfig.termTitle.isNotEmpty &&
          remoteConfig.termTitle != _config.termTitle) {
        _allocations.clear();
        _submissions.clear();
        _offlineDrafts.clear();
        await _storage.clearTermCachesForUser(latestProfile.id);
      }
      _config = remoteConfig;

      final staff = batch[1] as List<StaffMember>;
      _staffRegistry
        ..clear()
        ..addAll(staff);

      final cls = batch[2] as List<SchoolClass>;
      _classes
        ..clear()
        ..addAll(cls);

      final subj = batch[3] as List<SchoolSubject>;
      _subjects
        ..clear()
        ..addAll(subj);

      final groups = batch[4] as List<String>;
      if (groups.isNotEmpty) {
        _disciplineGroups
          ..clear()
          ..addAll(groups);
      }

      final divs = batch[5] as List<String>;
      if (divs.isNotEmpty) {
        _divisions
          ..clear()
          ..addAll(divs);
      }

      final remoteAllocations = batch[6] as List<AllocationSlot>;
      _allocations
        ..clear()
        ..addAll(remoteAllocations);

      final remoteAssessments = batch[7] as List<AssessmentSubmission>;
      _submissions
        ..clear()
        ..addAll(
          remoteAssessments.where(
            (s) => s.termTitle.isEmpty || s.termTitle == _config.termTitle,
          ),
        );

      if (latestProfile.isAdmin) {
        final profiles = batch[8] as List<UserProfile>;
        _allProfiles
          ..clear()
          ..addAll(profiles);
        final logs = batch[9] as List<AuditLogEntry>;
        _auditLogs
          ..clear()
          ..addAll(logs);
      }

      unawaited(_storage.saveConfig(remoteConfig));
      unawaited(_storage.saveStaffRegistry(staff));
      unawaited(_storage.saveClasses(cls));
      unawaited(_storage.saveSubjects(subj));
      unawaited(_storage.saveAllocations(_allocations));
      unawaited(_storage.saveSubmissions(_submissions));

      // Merge remote drafts for this term without discarding unsynced local queued items
      try {
        final remoteDrafts = await _supabase.fetchDrafts(
          isAdmin: latestProfile.isAdmin,
          userId: latestProfile.id,
        );
        final localMap = <String, AssessmentSubmission>{
          for (final d in _offlineDrafts) d.id: d,
        };
        for (final rd in remoteDrafts) {
          if (rd.termTitle.isEmpty || rd.termTitle == _config.termTitle) {
            localMap.putIfAbsent(rd.id, () => rd);
          }
        }
        _offlineDrafts
          ..clear()
          ..addAll(localMap.values);
        await _storage.saveOfflineDrafts(latestProfile.id, _offlineDrafts);
      } catch (_) {}

      // Fetch user's own sent compliance exceptions for their History tab only
      try {
        final remoteReports = await _supabase.fetchMyComplianceReports(
          userId: latestProfile.id,
        );
        final queuedLocal = _myComplianceReports.where((r) => !r.synced).toList();
        final merged = <String, ComplianceReport>{
          for (final r in remoteReports) r.id: r,
          for (final q in queuedLocal) q.id: q,
        };
        _myComplianceReports
          ..clear()
          ..addAll(merged.values);
        _myComplianceReports.sort(
          (a, b) => (b.createdAt ?? b.incidentDate)
              .compareTo(a.createdAt ?? a.incidentDate),
        );
        await _storage.saveComplianceReports(
          latestProfile.id,
          _myComplianceReports,
        );
      } catch (_) {}
    } catch (_) {
      // Keep local cache if network drops mid-refresh
    }
    _safeNotify();
  }

  Future<void> updateOwnProfile({
    required String fullName,
    required String phone,
    required bool biometricsEnabled,
  }) async {
    final user = _currentUser;
    if (user == null) return;
    // Neither Officers nor Admins can edit their own name in Profile.
    final effectiveName = user.fullName;
    if (offlineTestMode) {
      _currentUser = user.copyWith(
        fullName: effectiveName,
        phone: phone.trim(),
        biometricsEnabled: biometricsEnabled,
      );
      _safeNotify();
      return;
    }
    final updated = await _supabase.updateOwnProfile(
      userId: user.id,
      fullName: effectiveName,
      phone: phone,
      biometricsEnabled: biometricsEnabled,
    );
    _currentUser = updated;
    await _storage.saveCachedProfile(updated);
    _safeNotify();
  }

  Future<void> changePassword(String newPassword) async {
    if (offlineTestMode) return;
    await _supabase.changeOwnPassword(newPassword);
  }

  /// Verifies the currently signed-in user's password before enabling or
  /// configuring per-device biometrics.
  Future<void> verifyCurrentPassword(String password) async {
    final user = _currentUser;
    if (user == null) {
      throw Exception('You must be signed in to verify your password.');
    }
    if (offlineTestMode) return;
    await _supabase.verifyCurrentPassword(
      email: user.email,
      password: password,
    );
  }

  /// Persists biometrics & lock policy (`Always Open`, `24 Hours`, `Always Lock`)
  /// strictly on this unique device (never synced to the database).
  Future<void> saveDeviceBiometrics(DeviceBiometricSettings settings) async {
    final user = _currentUser;
    _deviceBiometrics = settings;
    if (user != null) {
      await _storage.saveDeviceBiometrics(user.id, settings);
    }
    _safeNotify();
  }

  /// Records a successful biometric unlock timestamp on this unique device.
  Future<void> markBiometricUnlockedNow() async {
    final updated = _deviceBiometrics.copyWith(
      lastUnlockedAt: DateTime.now(),
    );
    await saveDeviceBiometrics(updated);
  }

  Future<void> saveSecretQuestion({
    required String question,
    required String answer,
  }) async {
    final user = _currentUser;
    if (user == null) return;
    final cleanQ = question.trim();
    final cleanA = answer.trim();
    if (cleanQ.isEmpty || cleanA.isEmpty) {
      throw Exception('Both a secret question and secret answer are required.');
    }
    if (offlineTestMode) {
      _currentUser = user.copyWith(
        secretQuestion: cleanQ,
        secretAnswer: cleanA,
      );
      _safeNotify();
      return;
    }
    final updated = await _supabase.updateSecretQuestion(
      userId: user.id,
      question: cleanQ,
      answer: cleanA,
    );
    _currentUser = updated;
    await _storage.saveCachedProfile(updated);
    _safeNotify();
  }

  Future<Map<String, dynamic>> getSecretQuestionByEmail(String email) async {
    if (offlineTestMode) {
      return {'found': false, 'has_question': false, 'secret_question': ''};
    }
    return _supabase.getSecretQuestionByEmail(email);
  }

  Future<void> resetPasswordWithSecret({
    required String email,
    required String secretAnswer,
    required String newPassword,
  }) async {
    if (offlineTestMode) return;
    await _supabase.resetPasswordWithSecret(
      email: email,
      secretAnswer: secretAnswer,
      newPassword: newPassword,
    );
  }

  Future<void> signOut() async {
    _supabase.unsubscribeChannel(_realtimeChannel);
    _realtimeChannel = null;
    if (!offlineTestMode) {
      try {
        await _supabase.signOut();
      } catch (_) {}
    }
    await _storage.saveCachedProfile(null);
    _currentUser = null;
    _allProfiles.clear();
    _allocations.clear();
    _auditLogs.clear();
    _offlineDrafts.clear();
    _submissions.clear();
    _myComplianceReports.clear();
    _authError = null;
    _deviceBiometrics = const DeviceBiometricSettings();
    _safeNotify();
  }

  // ---------------------------------------------------------------------------
  // AI TEACHER IDENTITY MATCHING & CANONICAL ROSTER RESOLUTION
  // ---------------------------------------------------------------------------
  List<NameMatchCandidate> suggestTeacherMatches({
    required String enteredName,
    String? staffCode,
    String? department,
    String? subjectGroup,
  }) {
    return TeacherIdentityMatcher.suggestMatches(
      enteredName: enteredName,
      staffCode: staffCode,
      department: department,
      subjectGroup: subjectGroup,
      staffRegistry: _staffRegistry,
      existingSubmissions: [..._submissions, ..._offlineDrafts],
    );
  }

  NameMatchCandidate resolveTeacherIdentity({
    required String enteredName,
    String? staffCode,
    String? department,
    String? subjectGroup,
  }) {
    return TeacherIdentityMatcher.resolveIdentity(
      enteredName: enteredName,
      staffCode: staffCode,
      department: department,
      subjectGroup: subjectGroup,
      staffRegistry: _staffRegistry,
      existingSubmissions: [..._submissions, ..._offlineDrafts],
    );
  }

  List<TeacherProfile> _buildCanonicalTeachers() {
    return AnalyticsEngine.buildCanonicalTeachers(
      staffRegistry: _staffRegistry,
      submissions: _submissions,
    );
  }

  // ---------------------------------------------------------------------------
  // ASSESSMENT SUBMISSION, TWO-TYPE DRAFTS & TIMER RECORDING
  // ---------------------------------------------------------------------------

  /// Type 2 Draft: officer explicitly clicked "Save Draft".
  /// - Preserves startedAt (timer keeps running!)
  /// - NEVER auto-submits when online
  /// - Does NOT download an Excel file
  Future<void> saveOfflineDraft(AssessmentSubmission submission) async {
    final guardrailError = _validateSubmission(submission);
    if (guardrailError != null) {
      throw Exception(guardrailError);
    }

    final resolved = _attachCanonicalIdentity(submission);
    final draft = _copyWithFlags(
      resolved,
      isDraft: true,
      synced: false,
      isQueuedOffline: false,
      termTitle: _config.termTitle,
      completedAt: null,
      durationSeconds: 0,
    );

    _offlineDrafts.removeWhere((d) => d.id == draft.id);
    _offlineDrafts.add(draft);

    final userId = _currentUser?.id ?? draft.officerId;
    await _storage.saveOfflineDrafts(userId, _offlineDrafts);
    if (_isOnline && !offlineTestMode && _currentUser != null) {
      try {
        await _supabase.upsertDraft(draft);
      } catch (_) {}
    }
    _safeNotify();
  }

  /// Type 1 Draft (offline submit) OR Live Submit (online submit).
  /// - Stops the timer immediately (`completedAt` + `durationSeconds` locked in).
  /// - If offline, queues as locked Type 1 draft that auto-uploads when online
  ///   (NO Excel download).
  Future<bool> submitAssessment(
    AssessmentSubmission submission, {
    List<ComplianceReport> stagedExceptions = const [],
  }) async {
    final guardrailError = _validateSubmission(submission);
    if (guardrailError != null) {
      throw Exception(guardrailError);
    }

    final nowUtc = DateTime.now().toUtc();
    final started = submission.startedAt ?? nowUtc;
    final completed = submission.completedAt ?? nowUtc;
    final durSecs = submission.durationSeconds > 0
        ? submission.durationSeconds
        : completed.difference(started).inSeconds.clamp(0, 86400);

    final resolved = _attachCanonicalIdentity(submission);
    final finalized = _copyWithFlags(
      resolved,
      isDraft: false,
      synced: _isOnline && !offlineTestMode,
      isQueuedOffline: false,
      termTitle: _config.termTitle,
      startedAt: started,
      completedAt: completed,
      durationSeconds: durSecs,
    );

    if (_isOnline && !offlineTestMode && _currentUser != null) {
      try {
        await _supabase.upsertAssessment(finalized);
        try {
          await _supabase.deleteDraft(finalized.id);
        } catch (_) {}
        await _supabase.logAudit(
          actorId: _currentUser!.id,
          actorName: _currentUser!.fullName,
          action: 'assessment_submitted',
          entityType: 'appraisal_assessments',
          entityId: finalized.id,
          details: {
            'staff_code': finalized.teacherCode,
            'teacher': finalized.matchedTeacherName,
            'class': finalized.classRoom,
            'subject': finalized.subject,
            'week': finalized.weekNumber,
            'day': finalized.dayOfWeek,
            'duration_seconds': finalized.durationSeconds,
            'is_absent': finalized.isAbsent,
          },
        );
        _offlineDrafts.removeWhere((d) => d.id == finalized.id);
        _submissions.removeWhere((s) => s.id == finalized.id);
        _submissions.add(finalized);
        await _storage.saveOfflineDrafts(_currentUser!.id, _offlineDrafts);
        await _storage.saveSubmissions(_submissions);
        await saveActiveAssessmentSession(null);
        for (final ex in stagedExceptions) {
          await submitComplianceReport(ex);
        }
        _safeNotify();
        return true;
      } catch (_) {
        // Network dropped mid-submit -> fall through to Type 1 offline queue
      }
    }

    if (offlineTestMode) {
      _offlineDrafts.removeWhere((d) => d.id == finalized.id);
      _submissions.removeWhere((s) => s.id == finalized.id);
      _submissions.add(finalized);
      _safeNotify();
      return true;
    }

    // Type 1: Queued Offline Submission (locked from editing, auto-uploads online)
    final queued = _copyWithFlags(
      finalized,
      isDraft: true,
      synced: false,
      isQueuedOffline: true,
      termTitle: _config.termTitle,
      startedAt: started,
      completedAt: completed,
      durationSeconds: durSecs,
    );
    _offlineDrafts.removeWhere((d) => d.id == queued.id);
    _offlineDrafts.add(queued);
    final userId = _currentUser?.id ?? queued.officerId;
    await _storage.saveOfflineDrafts(userId, _offlineDrafts);
    await saveActiveAssessmentSession(null);
    for (final ex in stagedExceptions) {
      await submitComplianceReport(ex);
    }
    _safeNotify();
    return false;
  }

  AssessmentSubmission _attachCanonicalIdentity(AssessmentSubmission sub) {
    if (sub.canonicalTeacherKey.isNotEmpty &&
        sub.matchedTeacherName.isNotEmpty) {
      return sub;
    }
    final rawName = sub.enteredTeacherName.isNotEmpty
        ? sub.enteredTeacherName
        : sub.matchedTeacherName;
    final match = resolveTeacherIdentity(
      enteredName: rawName,
      staffCode: sub.teacherCode,
      department: sub.department,
    );
    final canonicalId = match.canonicalKey;
    return AssessmentSubmission(
      id: sub.id,
      teacherId: canonicalId,
      canonicalTeacherKey: canonicalId,
      staffId: match.staffId ?? sub.staffId,
      teacherCode:
          sub.teacherCode.isNotEmpty ? sub.teacherCode : match.staffCode,
      enteredTeacherName: rawName.trim().toUpperCase(),
      matchedTeacherName: match.canonicalName.isNotEmpty
          ? match.canonicalName
          : rawName.trim().toUpperCase(),
      matchConfidence: match.confidence,
      department: sub.department.isNotEmpty
          ? sub.department
          : (match.department.isNotEmpty
              ? match.department
              : 'GENERAL DEPARTMENT'),
      classId: sub.classId,
      classRoom: sub.classRoom,
      subjectId: sub.subjectId,
      subject: sub.subject,
      officerId: sub.officerId.isNotEmpty
          ? sub.officerId
          : (_currentUser?.id ?? ''),
      officerName: sub.officerName.isNotEmpty
          ? sub.officerName
          : (_currentUser?.fullName ?? ''),
      allocationId: sub.allocationId,
      category: sub.category,
      weekNumber: sub.weekNumber,
      cycleNumber: sub.cycleNumber,
      dayOfWeek: sub.dayOfWeek,
      date: sub.date,
      isAbsent: sub.isAbsent,
      subScores: sub.subScores,
      notes: sub.notes,
      isDraft: sub.isDraft,
      synced: sub.synced,
      termTitle: sub.termTitle.isNotEmpty ? sub.termTitle : _config.termTitle,
      startedAt: sub.startedAt,
      completedAt: sub.completedAt,
      durationSeconds: sub.durationSeconds,
      isQueuedOffline: sub.isQueuedOffline,
      assessmentContext: _resolveAssessmentContext(sub),
      photoAttachments: sub.photoAttachments,
    );
  }

  String _resolveAssessmentContext(AssessmentSubmission sub) {
    if (sub.assessmentContext == 'control_room') return 'control_room';
    if (sub.allocationId != null) {
      for (final slot in _allocations) {
        if (slot.id == sub.allocationId) {
          if (slot.dutyMode == DutyMode.controlRoom ||
              slot.positionLabel.toUpperCase().contains('CONTROL')) {
            return 'control_room';
          }
          return 'class_assessment';
        }
      }
    }
    return sub.assessmentContext;
  }

  bool isControlRoomSubmission(AssessmentSubmission s) =>
      _resolveAssessmentContext(s) == 'control_room';

  AssessmentSubmission _copyWithFlags(
    AssessmentSubmission s, {
    required bool isDraft,
    required bool synced,
    bool? isQueuedOffline,
    String? termTitle,
    DateTime? startedAt,
    DateTime? completedAt,
    int? durationSeconds,
  }) {
    return AssessmentSubmission(
      id: s.id,
      teacherId: s.teacherId,
      canonicalTeacherKey: s.canonicalTeacherKey,
      staffId: s.staffId,
      teacherCode: s.teacherCode,
      enteredTeacherName: s.enteredTeacherName,
      matchedTeacherName: s.matchedTeacherName,
      matchConfidence: s.matchConfidence,
      department: s.department,
      classId: s.classId,
      classRoom: s.classRoom,
      subjectId: s.subjectId,
      subject: s.subject,
      officerId: s.officerId.isNotEmpty ? s.officerId : (_currentUser?.id ?? ''),
      officerName: s.officerName,
      allocationId: s.allocationId,
      category: s.category,
      weekNumber: s.weekNumber,
      cycleNumber: s.cycleNumber,
      dayOfWeek: s.dayOfWeek,
      date: s.date,
      isAbsent: s.isAbsent,
      subScores: s.subScores,
      notes: s.notes,
      isDraft: isDraft,
      synced: synced,
      isQueuedOffline: isQueuedOffline ?? s.isQueuedOffline,
      termTitle: termTitle ?? s.termTitle,
      startedAt: startedAt ?? s.startedAt,
      completedAt: completedAt ?? s.completedAt,
      durationSeconds: durationSeconds ?? s.durationSeconds,
      assessmentContext: s.assessmentContext,
      photoAttachments: s.photoAttachments,
    );
  }

  Future<int> syncPendingDrafts() async {
    final user = _currentUser;
    final queued = _offlineDrafts.where((d) => d.isQueuedOffline).toList();
    if (user == null || !_isOnline || _isSyncing || queued.isEmpty) {
      return 0;
    }

    _isSyncing = true;
    _safeNotify();
    var syncedCount = 0;

    try {
      for (final draft in queued) {
        if (DateGuardrail.isFutureDate(draft.date)) continue;
        final submitted = _copyWithFlags(
          draft,
          isDraft: false,
          synced: true,
          isQueuedOffline: false,
        );
        try {
          if (!offlineTestMode) {
            await _supabase.upsertAssessment(submitted);
            try {
              await _supabase.deleteDraft(draft.id);
            } catch (_) {}
          }
          _offlineDrafts.removeWhere((d) => d.id == draft.id);
          _submissions.removeWhere((s) => s.id == submitted.id);
          _submissions.add(submitted);
          syncedCount++;
        } catch (_) {
          // Keep unsynced queued assessment safely on-device for next retry
          continue;
        }
      }

      if (syncedCount > 0 && !offlineTestMode) {
        await _supabase.logAudit(
          actorId: user.id,
          actorName: user.fullName,
          action: 'offline_queued_synced',
          entityType: 'appraisal_assessments',
          details: {'count': syncedCount},
        );
      }

      await _storage.saveOfflineDrafts(user.id, _offlineDrafts);
      await _storage.saveSubmissions(_submissions);
    } finally {
      _isSyncing = false;
      _safeNotify();
    }

    return syncedCount;
  }

  /// Sends a non-compliance exception directly to shared `public.compliance_reports`
  /// after compressing & uploading evidence to Backblaze B2 (or queues offline if no signal).
  /// Completely isolated from appraisal scores and appraisal Admin.
  Future<bool> submitComplianceReport(ComplianceReport report) async {
    final user = _currentUser;
    if (user == null) {
      throw Exception('You must be signed in to report an exception.');
    }

    if (offlineTestMode) {
      _myComplianceReports.insert(0, report.copyWith(synced: true));
      _safeNotify();
      return true;
    }

    if (_isOnline) {
      try {
        final uploaded = await _uploadAndFinalizeComplianceReport(report);
        _myComplianceReports.removeWhere((r) => r.id == uploaded.id);
        _myComplianceReports.insert(0, uploaded);
        await _storage.saveComplianceReports(user.id, _myComplianceReports);
        _safeNotify();
        return true;
      } catch (_) {
        // Network or B2 unreachable mid-request -> queue offline seamlessly
      }
    }

    final queued = report.copyWith(synced: false);
    _myComplianceReports.removeWhere((r) => r.id == queued.id);
    _myComplianceReports.insert(0, queued);
    await _storage.saveComplianceReports(user.id, _myComplianceReports);
    _safeNotify();
    return false;
  }

  Future<ComplianceReport> _uploadAndFinalizeComplianceReport(
    ComplianceReport report,
  ) async {
    final urls = <String>[...report.evidenceUrls.where((u) => u.isNotEmpty)];
    final types = <String>[...report.evidenceTypes];
    final notes = <Map<String, dynamic>>[...report.evidenceNotes];
    final fileNames = <String>[
      if (report.evidenceName.isNotEmpty) report.evidenceName,
    ];

    for (final media in report.pendingMedia) {
      final url = await _supabase.uploadEvidenceToBackblaze(
        media,
        reportId: report.id,
      );
      urls.add(url);
      types.add(media.mediaType);
      fileNames.add(media.fileName);
      notes.add({
        'file_name': media.fileName,
        'media_type': media.mediaType,
        'url': url,
        'original_bytes': media.originalBytes,
        'compressed_bytes': media.compressedBytes,
        'saved_pct': media.savedPercentage.round(),
        if (media.caption.isNotEmpty) 'caption': media.caption,
      });
    }

    String aggregateType = 'none';
    if (types.isNotEmpty) {
      final hasImg = types.contains('image');
      final hasVid = types.contains('video');
      if (hasImg && hasVid) {
        aggregateType = 'mixed';
      } else {
        aggregateType = types.first;
      }
    }

    final finalized = report.copyWith(
      evidenceUrl: urls.firstOrNull ?? '',
      evidenceType: aggregateType,
      evidenceUrls: urls,
      evidenceTypes: types,
      evidenceName: fileNames.join(', '),
      evidenceNotes: notes,
      pendingMedia: const [],
      synced: true,
    );

    await _supabase.insertComplianceReport(finalized);
    return finalized;
  }

  Future<int> syncPendingComplianceReports() async {
    final user = _currentUser;
    final pending = _myComplianceReports.where((r) => !r.synced).toList();
    if (user == null || !_isOnline || pending.isEmpty || offlineTestMode) {
      return 0;
    }

    var syncedCount = 0;
    for (final item in pending) {
      try {
        final uploaded = await _uploadAndFinalizeComplianceReport(item);
        final idx = _myComplianceReports.indexWhere((r) => r.id == uploaded.id);
        if (idx != -1) {
          _myComplianceReports[idx] = uploaded;
        }
        syncedCount++;
      } catch (_) {
        continue;
      }
    }
    if (syncedCount > 0) {
      await _storage.saveComplianceReports(user.id, _myComplianceReports);
      _safeNotify();
    }
    return syncedCount;
  }

  String? _validateSubmission(AssessmentSubmission submission) {
    if (submission.enteredTeacherName.trim().isEmpty &&
        submission.matchedTeacherName.trim().isEmpty &&
        submission.teacherId.trim().isEmpty) {
      return 'Enter the teacher name being assessed.';
    }
    if (DateGuardrail.isFutureDate(submission.date)) {
      return 'Future dates cannot be assessed or submitted early.';
    }
    return DateGuardrail.validateSubmissionScores(
      isAbsent: submission.isAbsent,
      subScores: submission.subScores,
    );
  }

  CodeAssessmentStatus statusForAllocationCode(
    AllocationSlot slot,
    String code, {
    DateTime? now,
  }) {
    if (DateGuardrail.isFutureDate(slot.scheduledDate, now: now)) {
      return CodeAssessmentStatus.lockedFuture;
    }
    final normCode = code.trim().toUpperCase();
    final userId = _currentUser?.id ?? '';
    final officerUpper = (_currentUser?.fullName ?? '').trim().toUpperCase();

    bool matchesTarget(AssessmentSubmission s) {
      final sameOfficer = (userId.isNotEmpty && s.officerId == userId) ||
          s.officerName.trim().toUpperCase() == officerUpper;
      final sameCode = s.teacherCode.trim().toUpperCase() == normCode;
      final sameSlot = s.allocationId == slot.id ||
          (s.weekNumber == slot.weekNumber &&
              s.dayOfWeek.toLowerCase() == slot.dayOfWeek.toLowerCase() &&
              s.category == slot.category);
      return sameOfficer && sameCode && sameSlot;
    }

    if (_submissions.any(matchesTarget)) {
      return CodeAssessmentStatus.completed;
    }
    if (_offlineDrafts.any(matchesTarget)) {
      return CodeAssessmentStatus.draftOffline;
    }
    return CodeAssessmentStatus.pending;
  }

  // ---------------------------------------------------------------------------
  // ROLE-SPLIT ANALYTICS (ADMIN EXECUTIVE vs DIRECTORATE PERSONAL)
  // ---------------------------------------------------------------------------
  PeriodAnalyticsReport computeAdminAnalytics({
    DateTime? specificDay,
    int? weekNumber,
    DateTime? startDate,
    DateTime? endDate,
  }) {
    return AnalyticsEngine.computeAdminAnalytics(
      staffRegistry: _staffRegistry,
      profiles: _allProfiles,
      allocations: _allocations,
      submissions: _submissions,
      drafts: _offlineDrafts,
      config: _config,
      specificDay: specificDay,
      weekNumber: weekNumber,
      startDate: startDate,
      endDate: endDate,
    );
  }

  OfficerPersonalAnalytics computeDirectoratePersonalAnalytics() {
    return AnalyticsEngine.computeDirectoratePersonalAnalytics(
      staffRegistry: _staffRegistry,
      mySubmissions: mySubmissions,
      offlineDraftsCount: _offlineDrafts.length,
      config: _config,
    );
  }

  // ---------------------------------------------------------------------------
  // ADMIN: 11-WEEK ALLOCATIONS & EXCEL ROUND-TRIP
  // ---------------------------------------------------------------------------
  Future<List<AllocationSlot>> generateNineWeekAllocations() async {
    final slots = AllocationEngine.generateAllocationPlan(
      officers: _allProfiles,
      teachers: teachers,
      config: _config,
    );
    if (slots.isEmpty) {
      throw Exception(
        'At least one active Directorate user is required to generate allocations.',
      );
    }
    await applyImportedAllocations(
      slots,
      auditAction: 'allocations_auto_generated',
    );
    return slots;
  }

  AllocationDiffResult previewExcelImport(Uint8List bytes) {
    return AllocationExcelService.parseAndDiffAllocationsWorkbook(
      bytes: bytes,
      existingSlots: _allocations,
      profiles: _allProfiles,
      teachers: teachers,
      config: _config,
    );
  }

  Future<void> applyImportedAllocations(
    List<AllocationSlot> slots, {
    String auditAction = 'allocations_excel_synced',
  }) async {
    _isLoading = true;
    _safeNotify();
    try {
      if (!offlineTestMode && _isOnline && _currentUser != null) {
        await _supabase.replaceAllAllocations(
          termTitle: _config.termTitle,
          slots: slots,
          updatedByUserId: _currentUser!.id,
        );
        await _supabase.logAudit(
          actorId: _currentUser!.id,
          actorName: _currentUser!.fullName,
          action: auditAction,
          entityType: 'appraisal_allocations',
          details: {'slot_count': slots.length, 'term': _config.termTitle},
        );
      }
      _allocations
        ..clear()
        ..addAll(slots);
      await _storage.saveAllocations(_allocations);
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  /// Generates an 11-week allocation plan into a local draft WITHOUT committing
  /// to Supabase yet. Admin reviews via Excel, then explicitly types COMMIT CHANGES.
  List<AllocationSlot> generateDraftAllocations() {
    final slots = AllocationEngine.generateAllocationPlan(
      officers: _allProfiles,
      teachers: teachers,
      config: _config,
    );
    if (slots.isEmpty) {
      throw Exception(
        'At least one active Directorate user is required to generate allocations.',
      );
    }
    _draftAllocations
      ..clear()
      ..addAll(slots);
    _safeNotify();
    return slots;
  }

  void discardDraftAllocations() {
    _draftAllocations.clear();
    _safeNotify();
  }

  Future<String> downloadDraftAllocationsWorkbook() async {
    final target =
        _draftAllocations.isNotEmpty ? _draftAllocations : _allocations;
    final bytes = await AllocationExcelService.exportAllocationsWorkbook(
      slots: target,
      teachers: teachers,
      config: _config,
    );
    return saveOrDownloadFile(bytes, 'JCBest_General_Allocations_Draft.xlsx');
  }

  Future<int> pushDraftAllocations() async {
    if (_draftAllocations.isEmpty) {
      throw Exception('No generated allocation draft to push.');
    }
    final toPush = List<AllocationSlot>.from(_draftAllocations);
    await applyImportedAllocations(
      toPush,
      auditAction: 'allocations_committed_to_db',
    );
    _draftAllocations.clear();
    _safeNotify();
    return toPush.length;
  }

  Future<String> downloadAllocationsWorkbook() async {
    final target =
        _allocations.isNotEmpty ? _allocations : _draftAllocations;
    final bytes = await AllocationExcelService.exportAllocationsWorkbook(
      slots: target,
      teachers: teachers,
      config: _config,
    );
    return saveOrDownloadFile(bytes, 'JCBest_General_Allocations.xlsx');
  }

  /// Assigns or moves [code] into [targetOfficer]'s slot on ([weekNumber], [dayOfWeek]).
  /// Removes [code] from any other officer on that same day and recalculates counts.
  Future<void> assignCodeToOfficerInPlan({
    required int weekNumber,
    required String dayOfWeek,
    required String code,
    required UserProfile targetOfficer,
    StaffMember? staff,
  }) async {
    final cleanCode = code.trim().toUpperCase();
    if (cleanCode.isEmpty) {
      throw Exception('Select a teacher code to assign.');
    }
    final resolvedStaff = staff ??
        _staffRegistry
            .where((s) => s.staffCode.trim().toUpperCase() == cleanCode)
            .firstOrNull;
    final workingOnDraft = _draftAllocations.isNotEmpty;
    final sourceList = workingOnDraft ? _draftAllocations : _allocations;

    final updated = AllocationEngine.assignCodeToOfficer(
      slots: sourceList,
      weekNumber: weekNumber,
      dayOfWeek: dayOfWeek,
      code: cleanCode,
      targetOfficer: targetOfficer,
      config: _config,
      staff: resolvedStaff,
    );

    if (workingOnDraft) {
      _draftAllocations
        ..clear()
        ..addAll(updated);
      _safeNotify();
    } else {
      await applyImportedAllocations(
        updated,
        auditAction: 'allocation_code_assigned',
      );
    }
  }

  /// Unassigns [sourceSlot]'s codes for that officer & day and distributes them
  /// 1-per-round across [eligibleOfficers] prioritizing same/closest department.
  Future<Map<String, List<String>>> splitOfficerAllocationSlot({
    required AllocationSlot sourceSlot,
    required List<UserProfile> eligibleOfficers,
  }) async {
    if (sourceSlot.staffCodes.isEmpty) {
      throw Exception('This allocation slot has no teacher codes to split.');
    }
    final activeRecipients = eligibleOfficers
        .where(
          (o) =>
              !o.isAdmin &&
              o.isActive &&
              o.id != sourceSlot.officerId &&
              o.fullName.trim().toUpperCase() !=
                  sourceSlot.officerName.trim().toUpperCase(),
        )
        .toList();
    if (activeRecipients.isEmpty) {
      throw Exception(
        'Select at least one other active Directorate officer to split among.',
      );
    }

    final workingOnDraft = _draftAllocations.isNotEmpty;
    final sourceList = workingOnDraft ? _draftAllocations : _allocations;

    final result = AllocationEngine.splitSlotAcrossOfficers(
      slots: sourceList,
      sourceSlot: sourceSlot,
      eligibleOfficers: activeRecipients,
      staffRegistry: _staffRegistry,
    );

    if (workingOnDraft) {
      _draftAllocations
        ..clear()
        ..addAll(result.updatedSlots);
      _safeNotify();
    } else {
      await applyImportedAllocations(
        result.updatedSlots,
        auditAction: 'allocation_slot_split',
      );
    }
    return result.assignmentsByOfficer;
  }

  // ---------------------------------------------------------------------------
  // ADMIN: USER MANAGEMENT (via Edge Function) & ACTIVITY MONITORING
  // ---------------------------------------------------------------------------
  Future<UserProfile> createUser({
    required String fullName,
    required String email,
    required String password,
    required UserRole role,
    required DutyMode dutyMode,
  }) async {
    final created = await _supabase.adminCreateUser(
      email: email,
      password: password,
      fullName: fullName,
      role: role,
      dutyMode: dutyMode,
    );
    _allProfiles.removeWhere((p) => p.id == created.id);
    _allProfiles.add(created);
    await refreshFromCloud();
    _safeNotify();
    return created;
  }

  Future<void> toggleUserStatus(UserProfile user) async {
    final nextStatus =
        user.isActive ? AccountStatus.suspended : AccountStatus.active;
    final updated = await _supabase.adminSetUserStatus(
      userId: user.id,
      status: nextStatus,
    );
    final idx = _allProfiles.indexWhere((p) => p.id == updated.id);
    if (idx != -1) {
      _allProfiles[idx] = updated;
    }
    await refreshFromCloud();
    _safeNotify();
  }

  Future<void> deleteUser(UserProfile user) async {
    await _supabase.adminDeleteUser(userId: user.id);
    _allProfiles.removeWhere((p) => p.id == user.id);
    await refreshFromCloud();
    _safeNotify();
  }

  Future<void> resetUserPasswordToDefault(UserProfile user) async {
    if (offlineTestMode) return;
    await _supabase.adminResetUserPassword(
      userId: user.id,
      newPassword: '12345678',
    );
    await refreshFromCloud();
    _safeNotify();
  }

  Future<UserProfile> updateUserByAdmin({
    required String userId,
    required String fullName,
    required UserRole role,
    required DutyMode dutyMode,
    required AccountStatus status,
    String phone = '',
  }) async {
    final updated = await _supabase.adminUpdateUser(
      userId: userId,
      fullName: fullName,
      role: role,
      dutyMode: dutyMode,
      status: status,
      phone: phone,
    );
    final idx = _allProfiles.indexWhere((p) => p.id == updated.id);
    if (idx != -1) {
      _allProfiles[idx] = updated;
    } else {
      _allProfiles.add(updated);
    }
    if (_currentUser?.id == updated.id) {
      _currentUser = updated;
      await _storage.saveCachedProfile(updated);
    }
    _safeNotify();
    return updated;
  }

  Future<StaffMember> saveStaffMember(
    StaffMember staff, {
    required bool isNew,
  }) async {
    final saved = await _supabase.upsertStaffMember(staff, isNew: isNew);
    final idx = _staffRegistry.indexWhere((s) => s.id == saved.id);
    if (idx != -1) {
      _staffRegistry[idx] = saved;
    } else {
      _staffRegistry.add(saved);
    }
    await _storage.saveStaffRegistry(_staffRegistry);
    if (_currentUser != null) {
      await _supabase.logAudit(
        actorId: _currentUser!.id,
        actorName: _currentUser!.fullName,
        action: isNew ? 'staff_added' : 'staff_updated',
        entityType: 'staff',
        entityId: saved.id,
        details: {'name': saved.name, 'staff_code': saved.staffCode},
      );
    }
    _safeNotify();
    return saved;
  }

  Future<void> deleteStaffMember(StaffMember staff) async {
    if (!offlineTestMode && _isOnline) {
      await _supabase.deleteStaffMember(staff.id);
      if (_currentUser != null) {
        await _supabase.logAudit(
          actorId: _currentUser!.id,
          actorName: _currentUser!.fullName,
          action: 'staff_deleted',
          entityType: 'staff',
          entityId: staff.id,
          details: {'name': staff.name, 'staff_code': staff.staffCode},
        );
      }
    }
    _staffRegistry.removeWhere((s) => s.id == staff.id);
    await _storage.saveStaffRegistry(_staffRegistry);
    _safeNotify();
  }

  Future<void> concludeTermAndStartNewTerm({
    required String newTermTitle,
    required DateTime newTermStart,
  }) async {
    final cleanTitle = newTermTitle.trim();
    if (cleanTitle.isEmpty) {
      throw Exception('Enter the new term title.');
    }
    if (!offlineTestMode && _isOnline && isAdmin) {
      await _supabase.concludeTermAndResetHistory(
        newTermTitle: cleanTitle,
        newTermStart: newTermStart,
      );
    }
    _allocations.clear();
    _submissions.clear();
    _offlineDrafts.clear();
    _config = _config.copyWith(
      termTitle: cleanTitle,
      termStartDate: newTermStart,
      currentWeek: 1,
      currentCycle: 1,
    );
    if (_currentUser != null && !offlineTestMode) {
      await _storage.clearTermCachesForUser(_currentUser!.id);
    }
    await _storage.saveConfig(_config);
    _safeNotify();
  }

  /// Counts and details all allocations + submissions for a specific teacher,
  /// powering the `15/26` ratio and drill-down in Admin Panel -> Teachers.
  List<({AllocationSlot slot, AssessmentSubmission? submission, bool isMissed})>
      allocationHistoryForStaff(StaffMember staff) {
    final normCode = staff.staffCode.trim().toUpperCase();
    final today = DateGuardrail.dateOnly(DateTime.now());
    final out =
        <({AllocationSlot slot, AssessmentSubmission? submission, bool isMissed})>[];

    for (final slot in _allocations) {
      final hasCode = slot.staffCodes.any(
        (c) => c.trim().toUpperCase() == normCode,
      );
      if (!hasCode) continue;

      AssessmentSubmission? matchSub;
      for (final sub in _submissions) {
        final sameStaff = sub.staffId == staff.id ||
            sub.teacherCode.trim().toUpperCase() == normCode;
        final sameSlot = sub.allocationId == slot.id ||
            (sub.weekNumber == slot.weekNumber &&
                sub.dayOfWeek.toLowerCase() == slot.dayOfWeek.toLowerCase() &&
                sub.category == slot.category);
        if (sameStaff && sameSlot) {
          matchSub = sub;
          break;
        }
      }
      final slotDate = DateGuardrail.dateOnly(slot.scheduledDate);
      final isMissed = matchSub == null && slotDate.isBefore(today);
      out.add((slot: slot, submission: matchSub, isMissed: isMissed));
    }

    out.sort((a, b) => a.slot.scheduledDate.compareTo(b.slot.scheduledDate));
    return out;
  }

  List<AssessmentSubmission> submissionsForStaffMember(StaffMember staff) {
    final normCode = staff.staffCode.trim().toUpperCase();
    final normName = staff.name.trim().toUpperCase();
    return _submissions
        .where(
          (s) =>
              s.staffId == staff.id ||
              (normCode.isNotEmpty &&
                  s.teacherCode.trim().toUpperCase() == normCode) ||
              s.matchedTeacherName.trim().toUpperCase() == normName,
        )
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
  }

  List<OfficerActivitySummary> computeOfficerActivity({
    int? weekNumber,
    String? dayOfWeek,
    DateTime? specificDay,
    DateTime? startDate,
    DateTime? endDate,
  }) {
    final dirOfficers = _allProfiles
        .where((p) => p.role == UserRole.directorate)
        .toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));

    bool matchesFilter(DateTime dt, int wk, String day) {
      final d = DateGuardrail.dateOnly(dt);
      if (specificDay != null && d != DateGuardrail.dateOnly(specificDay)) {
        return false;
      }
      if (weekNumber != null && wk != weekNumber) return false;
      if (dayOfWeek != null && day.toLowerCase() != dayOfWeek.toLowerCase()) {
        return false;
      }
      if (startDate != null && d.isBefore(DateGuardrail.dateOnly(startDate))) {
        return false;
      }
      if (endDate != null && d.isAfter(DateGuardrail.dateOnly(endDate))) {
        return false;
      }
      return true;
    }

    return dirOfficers.map((officer) {
      final officerNameUpper = officer.fullName.trim().toUpperCase();
      final matchingSlots = _allocations.where((a) {
        final matchOfficer = a.officerId == officer.id ||
            a.officerName.trim().toUpperCase() == officerNameUpper;
        return matchOfficer &&
            matchesFilter(a.scheduledDate, a.weekNumber, a.dayOfWeek);
      }).toList();

      final allocatedCodes = matchingSlots.fold<int>(
        0,
        (sum, slot) => sum + slot.staffCodes.length,
      );

      final completed = _submissions.where((s) {
        final matchOfficer = s.officerId == officer.id ||
            s.officerName.trim().toUpperCase() == officerNameUpper;
        return matchOfficer &&
            matchesFilter(s.date, s.weekNumber, s.dayOfWeek);
      }).length;

      final drafts = _offlineDrafts.where((d) {
        final matchOfficer = d.officerId == officer.id ||
            d.officerName.trim().toUpperCase() == officerNameUpper;
        return matchOfficer &&
            matchesFilter(d.date, d.weekNumber, d.dayOfWeek);
      }).length;

      return OfficerActivitySummary(
        officer: officer,
        allocatedSlots: matchingSlots.length,
        allocatedCodes: allocatedCodes,
        completedAssessments: completed,
        offlineDrafts: drafts,
      );
    }).toList();
  }

  // ---------------------------------------------------------------------------
  // EXCEL EXPORTS (OFFICIAL TEMPLATES ONLY — ZERO CUSTOM SHEETS)
  // ---------------------------------------------------------------------------
  Future<String> exportDepartmentExcel(DepartmentAppraisalReport report) async {
    return exportCategoryWorkbook(report.category);
  }

  Future<String> exportDailyAssessmentWorkbook({
    required String officerName,
    required int weekNumber,
  }) async {
    final bytes = await AppraisalExcelService.exportDailyAssessmentWorkbook(
      officerName: officerName,
      weekNumber: weekNumber,
      submissions: _submissions,
      teachers: teachers,
      config: _config,
    );
    final safeOfficer = officerName.trim().isEmpty
        ? 'ALL_OFFICERS'
        : officerName
            .trim()
            .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
            .toUpperCase();
    return saveOrDownloadFile(
      bytes,
      'JCBest_Daily_Assessment_${safeOfficer}_Wk$weekNumber.xlsx',
    );
  }

  Future<String> exportCategoryWorkbook(AssessmentCategory category) async {
    final currentTeachers = teachers;
    late Uint8List bytes;
    late String filename;
    switch (category) {
      case AssessmentCategory.nurseryPrimary:
        bytes = await AppraisalExcelService.exportNurPriWorkbook(
          teachers: currentTeachers,
          submissions: _submissions,
          config: _config,
          officers: _allProfiles,
        );
        filename = 'JCBest_Nursery_Primary_Assessment.xlsx';
      case AssessmentCategory.secondary:
        bytes = await AppraisalExcelService.exportSecWorkbook(
          teachers: currentTeachers,
          submissions: _submissions,
          config: _config,
          officers: _allProfiles,
        );
        filename = 'JCBest_Secondary_Assessment.xlsx';
      case AssessmentCategory.nightSchool:
        bytes = await AppraisalExcelService.exportNightSchoolWorkbook(
          teachers: currentTeachers,
          submissions: _submissions,
          config: _config,
          officers: _allProfiles,
        );
        filename = 'JCBest_Night_Assessment.xlsx';
      case AssessmentCategory.saturdaySchool:
        bytes = await AppraisalExcelService.exportSaturdaySchoolWorkbook(
          teachers: currentTeachers,
          submissions: _submissions,
          config: _config,
          officers: _allProfiles,
        );
        filename = 'JCBest_Saturday_Assessment.xlsx';
    }
    return saveOrDownloadFile(bytes, filename);
  }

  Future<String> exportMasterAppraisalWorkbook() async {
    final bytes = await AppraisalExcelService.exportMasterAppraisalWorkbook(
      teachers: teachers,
      submissions: _submissions,
      config: _config,
    );
    return saveOrDownloadFile(
      bytes,
      'JCBest_Teachers_Appraisal.xlsx',
    );
  }

  // ---------------------------------------------------------------------------
  // OFFICER PERSONALIZED WEEKLY DAILY SHEET DOWNLOAD & CONTENT-BASED UPLOAD
  // ---------------------------------------------------------------------------
  Future<String> downloadMyWeeklyDailySheet({
    required int weekNumber,
    UserProfile? forOfficer,
  }) async {
    final targetOfficer = forOfficer ?? _currentUser;
    if (targetOfficer == null) {
      throw Exception('Sign in to download your assessment sheet.');
    }
    final bytes = await DailySheetService.generateOfficerWeeklyWorkbook(
      officer: targetOfficer,
      weekNumber: weekNumber,
      allocations: _allocations,
      teachers: teachers,
      staffRegistry: _staffRegistry,
      classes: _classes,
      subjects: _subjects,
      config: _config,
    );
    final safeName = targetOfficer.fullName
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .toUpperCase();
    return saveOrDownloadFile(
      bytes,
      'JCBest_Daily_${safeName}_Week$weekNumber.xlsx',
    );
  }

  DailySheetImportResult previewDailySheetUpload(Uint8List bytes) {
    final user = _currentUser;
    if (user == null) {
      return const DailySheetImportResult(
        submissions: [],
        issues: [
          AllocationImportIssue(
            severity: AllocationIssueSeverity.error,
            sheetName: 'Workbook',
            cellRef: '',
            row: 0,
            columnLetter: '',
            foundValue: '',
            problem: 'You must be signed in to upload assessments.',
            recommendation: 'Sign in and try uploading again.',
          ),
        ],
        detectedWeek: null,
        detectedOfficerName: '',
        skippedBlankColumns: 0,
        duplicateCount: 0,
      );
    }
    return DailySheetService.parseDailyAssessmentWorkbook(
      bytes: bytes,
      currentUser: user,
      teachers: teachers,
      staffRegistry: _staffRegistry,
      classes: _classes,
      subjects: _subjects,
      existingSubmissions: _submissions,
      config: _config,
    );
  }

  Future<int> commitDailySheetUpload(
    List<AssessmentSubmission> uploaded,
  ) async {
    if (uploaded.isEmpty) return 0;
    var saved = 0;
    for (final sub in uploaded) {
      if (!offlineTestMode && _isOnline) {
        await _supabase.upsertAssessment(sub);
      }
      _submissions.removeWhere(
        (e) =>
            e.weekNumber == sub.weekNumber &&
            e.dayOfWeek.trim().toLowerCase() ==
                sub.dayOfWeek.trim().toLowerCase() &&
            e.teacherId == sub.teacherId &&
            e.officerName.trim().toUpperCase() ==
                sub.officerName.trim().toUpperCase(),
      );
      _submissions.insert(0, sub);
      saved++;
    }
    await _storage.saveSubmissions(_submissions);
    if (!offlineTestMode && _isOnline && _currentUser != null) {
      await _supabase.logAudit(
        actorId: _currentUser!.id,
        actorName: _currentUser!.fullName,
        action: 'daily_sheet_excel_uploaded',
        entityType: 'appraisal_assessments',
        details: {
          'count': saved,
          'week': uploaded.first.weekNumber,
        },
      );
    }
    _safeNotify();
    return saved;
  }

  // ---------------------------------------------------------------------------
  // SCORING & LOOKUP HELPERS (Live Data Only)
  // ---------------------------------------------------------------------------
  Future<void> updateConfig(AppraisalConfig next) async {
    _config = next;
    await _storage.saveConfig(next);
    if (!offlineTestMode && _isOnline && isAdmin) {
      try {
        await _supabase.saveTermConfig(next);
      } catch (_) {}
    }
    _safeNotify();
  }

  Future<void> removeSubmission(String id) async {
    _submissions.removeWhere((s) => s.id == id);
    if (!offlineTestMode && _isOnline && isAdmin) {
      try {
        await _supabase.deleteAssessment(id);
      } catch (_) {}
    }
    _safeNotify();
  }

  List<TeacherProfile> teachersForCategory(AssessmentCategory category) {
    return teachers.where((t) => t.category == category).toList();
  }

  TeacherProfile? findTeacherById(String id) {
    for (final t in teachers) {
      if (t.id == id) return t;
    }
    return null;
  }

  List<AssessmentSubmission> submissionsForTeacher(
    String teacherId,
    AssessmentCategory category,
  ) {
    return _submissions
        .where(
          (s) =>
              (s.teacherId == teacherId ||
                  s.canonicalTeacherKey == teacherId) &&
              s.category == category,
        )
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
  }

  List<DepartmentAppraisalReport> reportsForCategory(
    AssessmentCategory category,
  ) {
    return ScoringEngine.computeDepartmentReports(
      category: category,
      teachers: teachers,
      submissions: _submissions,
      config: _config,
    );
  }

  int assessedTeacherCountForCategory(AssessmentCategory category) {
    return _submissions
        .where((s) => s.category == category && !s.isAbsent)
        .map((s) => s.canonicalTeacherKey.isNotEmpty
            ? s.canonicalTeacherKey
            : s.teacherId)
        .toSet()
        .length;
  }

  double averageScoreForCategory(AssessmentCategory category) {
    final reports = reportsForCategory(category);
    final assessed = <TeacherAppraisalResult>[];
    for (final r in reports) {
      for (final t in r.rankedTeachers) {
        if (t.hasScores) assessed.add(t);
      }
    }
    if (assessed.isEmpty) return 0.0;
    var sum = 0.0;
    for (final t in assessed) {
      sum += t.finalTotal;
    }
    return sum / assessed.length;
  }

  String _friendlyError(Object err) {
    final msg = err.toString();
    if (msg.contains('Invalid login credentials')) {
      return 'Invalid email or password.';
    }
    return msg.replaceFirst('Exception: ', '');
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _connectivitySub?.cancel();
    _supabase.unsubscribeChannel(_realtimeChannel);
    super.dispose();
  }
}
