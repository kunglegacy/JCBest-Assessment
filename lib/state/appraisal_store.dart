import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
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
  final List<AssessmentMercyUnlock> _mercyUnlocks = [];

  AppraisalConfig _config = const AppraisalConfig();
  AllocationResult? _lastAllocationResult;
  UserProfile? _currentUser;
  bool _isOnline = true;
  bool _isLoading = false;
  bool _isSyncing = false;
  bool _isSuspendedBlocked = false;
  String? _authError;
  String? _lastBackupPath;
  DeviceBiometricSettings _deviceBiometrics = const DeviceBiometricSettings();
  ThemeMode _themeMode = ThemeMode.dark;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  RealtimeChannel? _realtimeChannel;
  final StreamController<({String message, bool isError})> _backgroundNoticeCtrl =
      StreamController<({String message, bool isError})>.broadcast();
  bool _disposed = false;

  Stream<({String message, bool isError})> get backgroundNotices =>
      _backgroundNoticeCtrl.stream;

  void _emitBackgroundNotice(String message, {bool isError = false}) {
    if (!_disposed && !_backgroundNoticeCtrl.isClosed) {
      _backgroundNoticeCtrl.add((message: message, isError: isError));
    }
  }

  // ---------------------------------------------------------------------------
  // GETTERS
  // ---------------------------------------------------------------------------
  List<StaffMember> get staffRegistry => List.unmodifiable(_staffRegistry);
  List<SchoolClass> get classes => List.unmodifiable(_classes);
  List<SchoolSubject> get subjects => List.unmodifiable(_subjects);
  List<String> get disciplineGroups => List.unmodifiable(_disciplineGroups);
  List<String> get divisions => List.unmodifiable(_divisions);
  List<AllocationSlot> get draftAllocations => List.unmodifiable(_draftAllocations);
  List<AssessmentMercyUnlock> get mercyUnlocks => List.unmodifiable(_mercyUnlocks);
  ThemeMode get themeMode => _themeMode;

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    _safeNotify();
    if (!offlineTestMode) {
      await _storage.saveThemeModeKey(mode.name);
    }
  }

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
  AllocationEngineConfig get engineConfig =>
      AllocationEngineConfig.fromAppraisalConfig(_config);
  AllocationResult? get lastAllocationResult => _lastAllocationResult;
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
    final today = DateGuardrail.todayLagos();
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

      final savedTheme = await _storage.loadThemeModeKey();
      if (savedTheme == 'light') {
        _themeMode = ThemeMode.light;
      } else if (savedTheme == 'system') {
        _themeMode = ThemeMode.system;
      } else if (savedTheme == 'dark') {
        _themeMode = ThemeMode.dark;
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

  void invalidateReferenceCache() {
    _supabase.invalidateReferenceCache();
  }

  /// Fetches a paginated, server-filtered slice of History assessments
  /// (explicit slim columns, zero `select('*')`) when online, falling back
  /// seamlessly to local cached submissions when offline or in tests.
  Future<List<AssessmentSubmission>> loadHistoryPage({
    int? weekNumber,
    DateTime? assessmentDate,
    int offset = 0,
    int limit = 30,
  }) async {
    final user = _currentUser;
    if (user == null) return const [];
    if (!offlineTestMode && _isOnline) {
      try {
        return await _supabase.fetchHistoryPage(
          isAdmin: user.isAdmin,
          userId: user.id,
          termTitle: _config.termTitle,
          weekNumber: weekNumber,
          assessmentDate: assessmentDate,
          offset: offset,
          limit: limit,
        );
      } catch (_) {}
    }
    final local = mySubmissions.where((s) {
      if (weekNumber != null && s.weekNumber != weekNumber) return false;
      if (assessmentDate != null &&
          DateGuardrail.dateOnly(s.date) !=
              DateGuardrail.dateOnly(assessmentDate)) {
        return false;
      }
      return true;
    }).toList();
    if (offset >= local.length) return const [];
    final end = (offset + limit) > local.length ? local.length : offset + limit;
    return local.sublist(offset, end);
  }

  /// Fetches server-side History summary counters via RPC when online,
  /// computing Avg Time strictly from Submitted assessments (never Drafts).
  Future<({int submittedCount, int queuedCount, int draftsCount, int avgDurationSeconds})?>
      fetchHistorySummaryCounts({
    int? weekNumber,
    DateTime? assessmentDate,
  }) async {
    final user = _currentUser;
    if (user == null || offlineTestMode || !_isOnline) return null;
    return _supabase.fetchHistorySummaryCounts(
      termTitle: _config.termTitle,
      officerId: user.isAdmin ? null : user.id,
      weekNumber: weekNumber,
      assessmentDate: assessmentDate,
    );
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
    List<AssessmentMercyUnlock>? mercyUnlocks,
    AppraisalConfig? config,
    bool online = true,
  }) {
    _currentUser = user;
    _isOnline = online;
    _isSuspendedBlocked = false;
    _authError = null;
    if (config != null) {
      _config = config;
    }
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
    if (mercyUnlocks != null) {
      _mercyUnlocks
        ..clear()
        ..addAll(mercyUnlocks);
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
    if (profile.biometricsEnabled && !_deviceBiometrics.onboarded) {
      _deviceBiometrics = _deviceBiometrics.copyWith(onboarded: true);
      unawaited(_storage.saveDeviceBiometrics(profile.id, _deviceBiometrics));
    }
    final localCompliance = await _storage.loadComplianceReports(profile.id);
    _myComplianceReports
      ..clear()
      ..addAll(localCompliance);
    final localUnlocks = await _storage.loadMercyUnlocks(profile.id);
    _mercyUnlocks
      ..clear()
      ..addAll(localUnlocks);

    // Load all cached allocations, submissions, staff, classes, subjects, config
    // immediately on login so offline access & sheet downloads work seamlessly.
    await _hydrateCachedTermData();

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
      _safeNotify();
    }
  }

  Future<void> _hydrateCachedTermData() async {
    try {
      final results = await Future.wait<dynamic>([
        _storage.loadConfig(),
        _storage.loadStaffRegistry(),
        _storage.loadClasses(),
        _storage.loadSubjects(),
        _storage.loadAllocations(),
        _storage.loadSubmissions(),
      ]);
      final cachedCfg = results[0] as AppraisalConfig?;
      if (cachedCfg != null) {
        _config = cachedCfg;
      }
      final cachedStaff = results[1] as List<StaffMember>;
      if (cachedStaff.isNotEmpty && _staffRegistry.isEmpty) {
        _staffRegistry.addAll(cachedStaff);
      }
      final cachedClasses = results[2] as List<SchoolClass>;
      if (cachedClasses.isNotEmpty && _classes.isEmpty) {
        _classes.addAll(cachedClasses);
      }
      final cachedSubjects = results[3] as List<SchoolSubject>;
      if (cachedSubjects.isNotEmpty && _subjects.isEmpty) {
        _subjects.addAll(cachedSubjects);
      }
      final cachedAllocs = results[4] as List<AllocationSlot>;
      if (cachedAllocs.isNotEmpty && _allocations.isEmpty) {
        _allocations.addAll(cachedAllocs);
      }
      final cachedSubs = results[5] as List<AssessmentSubmission>;
      if (cachedSubs.isNotEmpty && _submissions.isEmpty) {
        _submissions.addAll(cachedSubs);
      }
    } catch (_) {}
  }

  Future<void> _cacheDailyTemplateInBackground() async {
    try {
      final existing = await _storage.loadDailyTemplateBytes();
      if (existing != null && existing.isNotEmpty) return;
      final data =
          await rootBundle.load(AppraisalExcelService.dailyTemplateAsset);
      await _storage.saveDailyTemplateBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } catch (_) {}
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

      // Load active term config first so allocations/assessments use the live term_title
      final remoteConfig = await _supabase.fetchTermConfig();
      if (_config.termTitle.isNotEmpty &&
          remoteConfig.termTitle.isNotEmpty &&
          remoteConfig.termTitle != _config.termTitle) {
        _allocations.clear();
        _submissions.clear();
        _offlineDrafts.clear();
        await _storage.clearTermCachesForUser(latestProfile.id);
      }
      _config = remoteConfig;

      // Fetch shared registries + allocations + assessments in parallel (with
      // isolated catchError guards on secondary tables so one failure never empties the UI)
      final coreFuture = Future.wait<dynamic>([
        _supabase.fetchStaffRegistry(includeInactive: latestProfile.isAdmin),
        _supabase.fetchClasses(),
        _supabase.fetchSubjects(),
        _supabase.fetchDisciplineGroups().catchError((_) => <String>[]),
        _supabase.fetchDivisions().catchError((_) => <String>[]),
        _supabase.fetchAllocations(
          isAdmin: latestProfile.isAdmin,
          userId: latestProfile.id,
          termTitle: remoteConfig.termTitle,
        ),
        _supabase.fetchAssessments(
          isAdmin: latestProfile.isAdmin,
          userId: latestProfile.id,
          termTitle: remoteConfig.termTitle,
        ),
        _supabase
            .fetchMercyUnlocks(
              isAdmin: latestProfile.isAdmin,
              userId: latestProfile.id,
              termId: remoteConfig.termTitle,
            )
            .catchError((_) => <AssessmentMercyUnlock>[]),
        if (latestProfile.isAdmin) _supabase.fetchAllProfiles(),
        if (latestProfile.isAdmin)
          _supabase.fetchAuditLogs().catchError((_) => <AuditLogEntry>[]),
      ]);

      final batch = await coreFuture;

      final staff = batch[0] as List<StaffMember>;
      _staffRegistry
        ..clear()
        ..addAll(staff);

      final cls = batch[1] as List<SchoolClass>;
      _classes
        ..clear()
        ..addAll(cls);

      final subj = batch[2] as List<SchoolSubject>;
      _subjects
        ..clear()
        ..addAll(subj);

      final groups = batch[3] as List<String>;
      if (groups.isNotEmpty) {
        _disciplineGroups
          ..clear()
          ..addAll(groups);
      }

      final divs = batch[4] as List<String>;
      if (divs.isNotEmpty) {
        _divisions
          ..clear()
          ..addAll(divs);
      }

      final remoteAllocations = batch[5] as List<AllocationSlot>;
      _allocations
        ..clear()
        ..addAll(remoteAllocations);

      final remoteAssessments = batch[6] as List<AssessmentSubmission>;
      _submissions
        ..clear()
        ..addAll(
          remoteAssessments.where(
            (s) => s.termTitle.isEmpty || s.termTitle == _config.termTitle,
          ),
        );

      final remoteUnlocks = batch[7] as List<AssessmentMercyUnlock>;
      _mercyUnlocks
        ..clear()
        ..addAll(remoteUnlocks);
      unawaited(_storage.saveMercyUnlocks(latestProfile.id, remoteUnlocks));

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
      unawaited(_cacheDailyTemplateInBackground());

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
      if (settings.enabled &&
          !user.biometricsEnabled &&
          !offlineTestMode &&
          _isOnline) {
        try {
          final updated = await _supabase.updateOwnProfile(
            userId: user.id,
            fullName: user.fullName,
            phone: user.phone,
            biometricsEnabled: true,
          );
          _currentUser = updated;
          await _storage.saveCachedProfile(updated);
        } catch (_) {}
      }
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
      final actor = _currentUser!;
      _offlineDrafts.removeWhere((d) => d.id == finalized.id);
      _submissions.removeWhere((s) => s.id == finalized.id);
      _submissions.add(finalized);
      for (final ex in stagedExceptions) {
        _myComplianceReports.removeWhere((r) => r.id == ex.id);
        _myComplianceReports.insert(0, ex.copyWith(synced: false));
      }
      unawaited(_storage.saveOfflineDrafts(actor.id, _offlineDrafts));
      unawaited(_storage.saveSubmissions(_submissions));
      if (stagedExceptions.isNotEmpty) {
        unawaited(_storage.saveComplianceReports(actor.id, _myComplianceReports));
      }
      unawaited(saveActiveAssessmentSession(null));
      _safeNotify();

      unawaited(() async {
        try {
          await _supabase.upsertAssessment(finalized);
          try {
            await _supabase.deleteDraft(finalized.id);
          } catch (_) {}
          await _supabase.logAudit(
            actorId: actor.id,
            actorName: actor.fullName,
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
          for (final ex in stagedExceptions) {
            await _syncComplianceReportInBackground(ex, actor.id, quiet: true);
          }
          _emitBackgroundNotice(
            'Synced ${finalized.matchedTeacherName} to cloud.',
          );
        } catch (e) {
          // Move to Type 1 offline queue if background sync failed
          _submissions.removeWhere((s) => s.id == finalized.id);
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
          await _storage.saveOfflineDrafts(actor.id, _offlineDrafts);
          await _storage.saveSubmissions(_submissions);
          _safeNotify();
          _emitBackgroundNotice(
            'Cloud sync failed for ${finalized.matchedTeacherName} — queued offline.',
            isError: true,
          );
        }
      }());
      return true;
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
      submissionMethod: sub.submissionMethod,
      photoAttachments: sub.photoAttachments,
      teacherNameSnapshot: sub.teacherNameSnapshot.isNotEmpty
          ? sub.teacherNameSnapshot
          : (match.canonicalName.isNotEmpty
              ? match.canonicalName
              : rawName.trim().toUpperCase()),
      teacherCodeSnapshot: sub.teacherCodeSnapshot.isNotEmpty
          ? sub.teacherCodeSnapshot
          : (sub.teacherCode.isNotEmpty ? sub.teacherCode : match.staffCode),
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
      submissionMethod: s.submissionMethod,
      photoAttachments: s.photoAttachments,
      teacherNameSnapshot: s.effectiveTeacherNameSnapshot,
      teacherCodeSnapshot: s.effectiveTeacherCodeSnapshot,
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

    final queued = report.copyWith(synced: false);
    _myComplianceReports.removeWhere((r) => r.id == queued.id);
    _myComplianceReports.insert(0, queued);
    unawaited(_storage.saveComplianceReports(user.id, _myComplianceReports));
    _safeNotify();

    if (_isOnline) {
      unawaited(_syncComplianceReportInBackground(queued, user.id));
      return true;
    }
    return false;
  }

  Future<void> _syncComplianceReportInBackground(
    ComplianceReport report,
    String userId, {
    bool quiet = false,
  }) async {
    try {
      final uploaded = await _uploadAndFinalizeComplianceReport(report);
      _myComplianceReports.removeWhere((r) => r.id == uploaded.id);
      _myComplianceReports.insert(0, uploaded);
      await _storage.saveComplianceReports(userId, _myComplianceReports);
      _safeNotify();
      if (!quiet) {
        _emitBackgroundNotice(
          'Exception report for ${uploaded.staffName} synced.',
        );
      }
    } catch (e) {
      debugPrint('submitComplianceReport failed (queued offline): $e');
      if (!quiet) {
        _emitBackgroundNotice(
          'Exception sync failed — queued offline.',
          isError: true,
        );
      }
    }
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

  AssessmentMercyUnlock? activeMercyUnlockFor({
    required AllocationSlot slot,
    required String teacherCode,
    DateTime? now,
  }) {
    if (slot.category == AssessmentCategory.saturdaySchool ||
        slot.category == AssessmentCategory.nightSchool) {
      return null;
    }
    final officerId = (slot.officerId ?? '').trim().isNotEmpty
        ? slot.officerId!.trim()
        : (_currentUser?.id ?? '').trim();
    final scheduleType = AssessmentMercyUnlock.scheduleTypeForSlot(slot);
    for (final u in _mercyUnlocks) {
      if (!u.isActive(now: now)) continue;
      if (u.matchesTarget(
        officerId: officerId,
        teacherCode: teacherCode,
        assessmentDate: slot.scheduledDate,
        scheduleType: scheduleType,
      )) {
        return u;
      }
    }
    return null;
  }

  bool isMercyUnlockedForSlot(
    AllocationSlot slot,
    String teacherCode, {
    DateTime? now,
  }) =>
      activeMercyUnlockFor(
        slot: slot,
        teacherCode: teacherCode,
        now: now,
      ) !=
      null;

  Future<void> unlockMissedAssessments({
    required List<({AllocationSlot slot, String teacherCode})> targets,
    String reason = '',
    DateTime? now,
  }) async {
    final admin = _currentUser;
    if (admin == null || !admin.isAdmin) {
      throw Exception('Only Admins can reopen missed assessments.');
    }
    if (targets.isEmpty) return;

    final unlockedAt = (now ?? DateTime.now()).toUtc();
    final expiresAt = unlockedAt.add(const Duration(hours: 48));
    final termId = _config.termTitle.trim();
    final created = <AssessmentMercyUnlock>[];

    for (final item in targets) {
      final slot = item.slot;
      if (slot.category == AssessmentCategory.saturdaySchool ||
          slot.category == AssessmentCategory.nightSchool) {
        continue;
      }
      final code = item.teacherCode.trim().toUpperCase();
      final officerId = (slot.officerId ?? '').trim();
      if (officerId.isEmpty || code.isEmpty) continue;
      final scheduleType = AssessmentMercyUnlock.scheduleTypeForSlot(slot);

      final existingIdx = _mercyUnlocks.indexWhere(
        (u) => u.matchesTarget(
          officerId: officerId,
          teacherCode: code,
          assessmentDate: slot.scheduledDate,
          scheduleType: scheduleType,
        ),
      );
      final id = existingIdx >= 0
          ? _mercyUnlocks[existingIdx].id
          : const Uuid().v4();
      final unlock = AssessmentMercyUnlock(
        id: id,
        termId: termId,
        weekNumber: slot.weekNumber,
        assessmentDate: DateGuardrail.dateOnly(slot.scheduledDate),
        scheduleType: scheduleType,
        officerId: officerId,
        teacherCode: code,
        unlockedByAdminId: admin.id,
        unlockedAt: unlockedAt,
        expiresAt: expiresAt,
        reason: reason.trim().isEmpty ? null : reason.trim(),
      );
      if (existingIdx >= 0) {
        _mercyUnlocks[existingIdx] = unlock;
      } else {
        _mercyUnlocks.insert(0, unlock);
      }
      created.add(unlock);
    }

    if (created.isEmpty) {
      throw Exception(
        'Saturday and Night assessments cannot be reopened once missed.',
      );
    }

    _safeNotify();
    if (!offlineTestMode) {
      unawaited(_storage.saveMercyUnlocks(admin.id, _mercyUnlocks));
      if (_isOnline && created.isNotEmpty) {
        unawaited(() async {
          try {
            await _supabase.upsertMercyUnlocks(created);
            _emitBackgroundNotice(
              'Unlocked ${created.length} missed code(s) for 48h.',
            );
          } catch (e) {
            _emitBackgroundNotice('Unlock sync failed: $e', isError: true);
          }
        }());
      }
    }
  }

  Future<void> relockMissedAssessment(String unlockId) async {
    final admin = _currentUser;
    if (admin == null || !admin.isAdmin) {
      throw Exception('Only Admins can relock missed assessments.');
    }
    _mercyUnlocks.removeWhere((u) => u.id == unlockId);
    _safeNotify();
    if (!offlineTestMode) {
      unawaited(_storage.saveMercyUnlocks(admin.id, _mercyUnlocks));
      if (_isOnline) {
        unawaited(() async {
          try {
            await _supabase.deleteMercyUnlock(unlockId);
            _emitBackgroundNotice('Relocked missed code.');
          } catch (e) {
            _emitBackgroundNotice('Relock sync failed: $e', isError: true);
          }
        }());
      }
    }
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
    if (DateGuardrail.isPastDate(slot.scheduledDate, now: now)) {
      if (_offlineDrafts.any((d) => d.isQueuedOffline && matchesTarget(d))) {
        return CodeAssessmentStatus.draftOffline;
      }
      if (activeMercyUnlockFor(
            slot: slot,
            teacherCode: normCode,
            now: now,
          ) !=
          null) {
        return CodeAssessmentStatus.unlockedMercy;
      }
      return CodeAssessmentStatus.missedPast;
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
    final result = AllocationEngine.generateTermPlan(
      profiles: _allProfiles,
      teachers: teachers,
      appConfig: _config,
      staffRegistry: _staffRegistry,
      engineConfig: engineConfig,
    );
    _lastAllocationResult = result;
    final slots = result.allSlots;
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
      _lastAllocationResult = null;
      await _storage.saveAllocations(_allocations);
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  /// Generates an 11-week allocation plan into a local draft WITHOUT committing
  /// to Supabase yet. Admin reviews via Excel, then explicitly types COMMIT CHANGES.
  List<AllocationSlot> generateDraftAllocations() {
    final result = AllocationEngine.generateTermPlan(
      profiles: _allProfiles,
      teachers: teachers,
      appConfig: _config,
      staffRegistry: _staffRegistry,
      engineConfig: engineConfig,
    );
    _lastAllocationResult = result;
    final slots = result.allSlots;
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

  /// Freezes all weeks `< fromWeek` AND all `isManuallyPinned == true` slots,
  /// then re-optimizes remaining weeks across current active Directorate officers.
  AllocationResult rebalanceFutureAllocations({required int fromWeek}) {
    final sourceList =
        _draftAllocations.isNotEmpty ? _draftAllocations : _allocations;
    if (sourceList.isEmpty) {
      throw Exception(
        'Generate or load an allocation schedule before rebalancing future weeks.',
      );
    }
    final result = AllocationEngine.rebalanceFutureWeeks(
      fromWeek: fromWeek,
      currentSlots: sourceList,
      profiles: _allProfiles,
      teachers: teachers,
      appConfig: _config,
      staffRegistry: _staffRegistry,
      engineConfig: engineConfig,
    );
    _lastAllocationResult = result;
    _draftAllocations
      ..clear()
      ..addAll(result.allSlots);
    _safeNotify();
    return result;
  }

  /// Computes cumulative SDU effort ledgers and 100% teacher coverage audit
  /// across the currently active (draft or published) allocation schedule.
  AllocationResult computeAllocationAudit() {
    final activeSlots =
        _draftAllocations.isNotEmpty ? _draftAllocations : _allocations;
    if (_lastAllocationResult != null &&
        _lastAllocationResult!.allSlots.length == activeSlots.length) {
      return _lastAllocationResult!;
    }
    final audited = AllocationEngine.rebalanceFutureWeeks(
      fromWeek: 999,
      currentSlots: activeSlots,
      profiles: _allProfiles,
      teachers: teachers,
      appConfig: _config,
      staffRegistry: _staffRegistry,
      engineConfig: engineConfig,
    );
    _lastAllocationResult = audited;
    return audited;
  }

  void discardDraftAllocations() {
    _draftAllocations.clear();
    _lastAllocationResult = null;
    _safeNotify();
  }

  Future<String> downloadDraftAllocationsWorkbook() async {
    final target =
        _draftAllocations.isNotEmpty ? _draftAllocations : _allocations;
    final bytes = await AllocationExcelService.exportAllocationsWorkbook(
      slots: target,
      teachers: teachers,
      config: _config,
      officers: _allProfiles,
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

  Future<String> downloadAllocationsWorkbook({Set<int>? weekNumbers}) async {
    final base = _allocations.isNotEmpty ? _allocations : _draftAllocations;
    final target = weekNumbers == null
        ? base
        : base.where((s) => weekNumbers.contains(s.weekNumber)).toList();
    final bytes = await AllocationExcelService.exportAllocationsWorkbook(
      slots: target,
      teachers: teachers,
      config: _config,
      officers: _allProfiles,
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
      _lastAllocationResult = null;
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
              o.isEligibleForAllocation &&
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
      _lastAllocationResult = null;
      _safeNotify();
    } else {
      await applyImportedAllocations(
        result.updatedSlots,
        auditAction: 'allocation_slot_split',
      );
    }
    return result.assignmentsByOfficer;
  }

  /// Appends [code] to [targetSlot] (or moves it from a conflicting slot when
  /// [moveFromConflict] is `true`), keeping all existing codes intact and pinned.
  Future<void> appendOrMoveCodeInSlot({
    required AllocationSlot targetSlot,
    required String code,
    bool moveFromConflict = false,
  }) async {
    final workingOnDraft = _draftAllocations.isNotEmpty;
    final sourceList = workingOnDraft ? _draftAllocations : _allocations;
    final res = AllocationEngine.appendOrMoveCodeInSlot(
      slots: sourceList,
      targetSlot: targetSlot,
      code: code,
      moveFromConflict: moveFromConflict,
    );
    if (workingOnDraft) {
      _draftAllocations
        ..clear()
        ..addAll(res.updatedSlots);
      _lastAllocationResult = null;
      _safeNotify();
    } else {
      await applyImportedAllocations(
        res.updatedSlots,
        auditAction: 'allocation_code_appended_or_moved',
      );
    }
  }

  /// Removes a single [code] from [targetSlot] without clearing other codes.
  Future<void> removeCodeFromSlot({
    required AllocationSlot targetSlot,
    required String code,
  }) async {
    final workingOnDraft = _draftAllocations.isNotEmpty;
    final sourceList = workingOnDraft ? _draftAllocations : _allocations;
    final updated = AllocationEngine.removeCodeFromSlot(
      slots: sourceList,
      targetSlot: targetSlot,
      code: code,
    );
    if (workingOnDraft) {
      _draftAllocations
        ..clear()
        ..addAll(updated);
      _lastAllocationResult = null;
      _safeNotify();
    } else {
      await applyImportedAllocations(
        updated,
        auditAction: 'allocation_code_removed',
      );
    }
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
    bool isResident = false,
    bool isLeadership = false,
  }) async {
    final created = await _supabase.adminCreateUser(
      email: email,
      password: password,
      fullName: fullName,
      role: role,
      dutyMode: dutyMode,
      isResident: isResident,
      isLeadership: isLeadership,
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
    final backup = List<UserProfile>.from(_allProfiles);
    _allProfiles.removeWhere((p) => p.id == user.id);
    _safeNotify();
    if (offlineTestMode) return;
    unawaited(() async {
      try {
        await _supabase.adminDeleteUser(userId: user.id);
        await refreshFromCloud();
        _emitBackgroundNotice('Deleted user ${user.fullName}.');
      } catch (e) {
        _allProfiles
          ..clear()
          ..addAll(backup);
        _safeNotify();
        _emitBackgroundNotice(
          'Failed to delete ${user.fullName}: $e',
          isError: true,
        );
      }
    }());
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

  Future<UserProfile> resetUserSecretQuestion(UserProfile user) async {
    if (offlineTestMode) {
      final updated = user.copyWith(secretQuestion: '', secretAnswer: '');
      final idx = _allProfiles.indexWhere((p) => p.id == updated.id);
      if (idx != -1) _allProfiles[idx] = updated;
      if (_currentUser?.id == updated.id) _currentUser = updated;
      _safeNotify();
      return updated;
    }
    final updated = await _supabase.adminResetSecretQuestion(userId: user.id);
    final idx = _allProfiles.indexWhere((p) => p.id == updated.id);
    if (idx != -1) {
      _allProfiles[idx] = updated;
    }
    if (_currentUser?.id == updated.id) {
      _currentUser = updated;
      await _storage.saveCachedProfile(updated);
    }
    _safeNotify();
    return updated;
  }

  Future<UserProfile> updateUserByAdmin({
    required String userId,
    required String fullName,
    required UserRole role,
    required DutyMode dutyMode,
    required AccountStatus status,
    String phone = '',
    bool? isResident,
    bool? isLeadership,
  }) async {
    if (offlineTestMode) {
      final idx = _allProfiles.indexWhere((p) => p.id == userId);
      final base = idx != -1 ? _allProfiles[idx] : _currentUser!;
      final updated = base.copyWith(
        fullName: fullName.trim().toUpperCase(),
        role: role,
        dutyMode: dutyMode,
        status: status,
        phone: phone.trim(),
        isResident: isResident ?? base.isResident,
        isLeadership: isLeadership ?? base.isLeadership,
      );
      if (idx != -1) {
        _allProfiles[idx] = updated;
      } else {
        _allProfiles.add(updated);
      }
      if (_currentUser?.id == updated.id) _currentUser = updated;
      _safeNotify();
      return updated;
    }
    final updated = await _supabase.adminUpdateUser(
      userId: userId,
      fullName: fullName,
      role: role,
      dutyMode: dutyMode,
      status: status,
      phone: phone,
      isResident: isResident,
      isLeadership: isLeadership,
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

  /// Quick Admin toggle for Officer Residency (`On School`/`Off School`) or
  /// Directorate Leadership (`Yes`/`No`, including on Admin's own profile).
  Future<UserProfile> quickUpdateOfficerFlags(
    UserProfile user, {
    bool? isResident,
    bool? isLeadership,
  }) async {
    return updateUserByAdmin(
      userId: user.id,
      fullName: user.fullName,
      role: user.role,
      dutyMode: user.dutyMode,
      status: user.status,
      phone: user.phone,
      isResident: isResident ?? user.isResident,
      isLeadership: isLeadership ?? user.isLeadership,
    );
  }

  Future<StaffMember> saveStaffMember(
    StaffMember staff, {
    required bool isNew,
  }) async {
    return saveStaffMemberWithConsent(
      staff,
      isNew: isNew,
    );
  }

  /// Queries live Supabase (or local offline cache when offline/testing) for exact
  /// appraisal record counts, distinct active weeks covered, and earliest date
  /// per selected teacher prior to Name-Change or Single/Bulk Delete consent.
  Future<Map<String, TeacherRecordSummary>> inspectTeacherAppraisalHistory(
    List<StaffMember> staffList,
  ) async {
    if (staffList.isEmpty) return const {};
    if (!offlineTestMode && _isOnline) {
      try {
        return await _supabase.fetchTeacherRecordSummaries(
          staffList: staffList,
          termTitle: _config.termTitle,
        );
      } catch (_) {
        // Graceful fallback to local synced submissions when temporarily unreachable
      }
    }

    final term = _config.termTitle.trim();
    final rows = <TeacherHistoryRowInput>[
      for (final s in _submissions)
        if (term.isEmpty || s.termTitle.isEmpty || s.termTitle == term)
          (
            id: s.id,
            staffId: s.staffId,
            staffCode: s.teacherCode,
            snapshotCode: s.teacherCodeSnapshot,
            matchedName: s.matchedTeacherName,
            enteredName: s.enteredTeacherName,
            snapshotName: s.teacherNameSnapshot,
            weekNumber: s.weekNumber,
            date: s.date,
            isDraft: false,
          ),
      for (final d in _offlineDrafts)
        if (term.isEmpty || d.termTitle.isEmpty || d.termTitle == term)
          (
            id: d.id,
            staffId: d.staffId,
            staffCode: d.teacherCode,
            snapshotCode: d.teacherCodeSnapshot,
            matchedName: d.matchedTeacherName,
            enteredName: d.enteredTeacherName,
            snapshotName: d.teacherNameSnapshot,
            weekNumber: d.weekNumber,
            date: d.date,
            isDraft: true,
          ),
    ];
    return TeacherRecordSummary.summarizeForStaffList(
      staffList: staffList,
      rows: rows,
    );
  }

  Future<StaffMember> saveStaffMemberWithConsent(
    StaffMember staff, {
    required bool isNew,
    bool removeOldRecords = false,
    TeacherRecordSummary? oldRecordSummary,
  }) async {
    if (removeOldRecords && oldRecordSummary != null) {
      final assessIds = oldRecordSummary.assessmentIds;
      final draftIds = oldRecordSummary.draftIds;
      if (assessIds.isNotEmpty || draftIds.isNotEmpty) {
        if (!offlineTestMode && _isOnline) {
          await _supabase.removeTeacherOldRecords(
            assessmentIds: assessIds,
            draftIds: draftIds,
          );
        }
        final assessSet = assessIds.toSet();
        final draftSet = draftIds.toSet();
        _submissions.removeWhere((s) => assessSet.contains(s.id));
        _offlineDrafts.removeWhere((d) => draftSet.contains(d.id));
        if (!offlineTestMode) {
          await _storage.saveSubmissions(_submissions);
          if (_currentUser != null) {
            await _storage.saveOfflineDrafts(_currentUser!.id, _offlineDrafts);
          }
        }
      }
    }

    late final StaffMember saved;
    if (offlineTestMode) {
      saved = staff.id.trim().isEmpty
          ? staff.copyWith(
              id: 'staff-${DateTime.now().microsecondsSinceEpoch}',
            )
          : staff;
    } else {
      saved = await _supabase.upsertStaffMember(staff, isNew: isNew);
    }

    final idx = _staffRegistry.indexWhere((s) => s.id == saved.id);
    if (idx != -1) {
      _staffRegistry[idx] = saved;
    } else {
      _staffRegistry.add(saved);
    }
    if (!offlineTestMode) {
      await _storage.saveStaffRegistry(_staffRegistry);
      if (_currentUser != null) {
        await _supabase.logAudit(
          actorId: _currentUser!.id,
          actorName: _currentUser!.fullName,
          action: isNew
              ? 'staff_added'
              : (removeOldRecords
                  ? 'staff_replaced_old_records_removed'
                  : 'staff_updated'),
          entityType: 'staff',
          entityId: saved.id,
          details: {
            'name': saved.name,
            'staff_code': saved.staffCode,
            if (removeOldRecords && oldRecordSummary != null)
              'removed_records': oldRecordSummary.recordCount,
          },
        );
      }
    }
    _safeNotify();
    return saved;
  }

  /// Optimistically removes [staff] from UI immediately and permanently deletes
  /// it in the background (preserving history). Restores it and rethrows on failure.
  Future<void> deleteStaffMember(StaffMember staff) async {
    await deleteStaffMembers([staff]);
  }

  /// Optimistically removes all [staffItems] from UI immediately and permanently
  /// deletes them in the background. Restores them and rethrows on failure.
  Future<int> deleteStaffMembers(List<StaffMember> staffItems) async {
    return deleteStaffWithConsent(
      staffToDelete: staffItems,
      summariesByStaffId: const {},
      deleteRecordsForStaffIds: const {},
    );
  }

  /// Executes single or bulk teacher deletion with explicit Admin retention
  /// choices: teachers in [deleteRecordsForStaffIds] have their appraisal
  /// records removed too; all other deleted teachers keep 100% of their
  /// appraisal records intact with preserved name/code snapshots (`staffId = null`).
  Future<({int deletedTeachers, int deletedHistories, int keptHistories})>
      _applyLocalStaffDeleteWithConsent({
    required List<StaffMember> staffToDelete,
    required Map<String, TeacherRecordSummary> summariesByStaffId,
    required Set<String> deleteRecordsForStaffIds,
  }) async {
    final idsToDelete = staffToDelete.map((s) => s.id).toSet();
    final deleteAssessmentIds = <String>{};
    final deleteDraftIds = <String>{};
    var deletedHistories = 0;
    var keptHistories = 0;

    for (final staff in staffToDelete) {
      final summary = summariesByStaffId[staff.id];
      final shouldDeleteRecords = deleteRecordsForStaffIds.contains(staff.id);
      if (summary != null && summary.hasRecords) {
        if (shouldDeleteRecords) {
          deletedHistories++;
          deleteAssessmentIds.addAll(summary.assessmentIds);
          deleteDraftIds.addAll(summary.draftIds);
        } else {
          keptHistories++;
        }
      } else if (shouldDeleteRecords && summary != null) {
        deleteDraftIds.addAll(summary.draftIds);
      }
    }

    _staffRegistry.removeWhere((s) => idsToDelete.contains(s.id));
    if (deleteAssessmentIds.isNotEmpty) {
      _submissions.removeWhere((s) => deleteAssessmentIds.contains(s.id));
    }
    if (deleteDraftIds.isNotEmpty) {
      _offlineDrafts.removeWhere((d) => deleteDraftIds.contains(d.id));
    }
    // Unlink kept local submissions from removed staffId while preserving immutable name/code snapshots
    for (var i = 0; i < _submissions.length; i++) {
      final s = _submissions[i];
      if (s.staffId != null && idsToDelete.contains(s.staffId)) {
        _submissions[i] = s.copyWithoutStaffLink();
      }
    }
    for (var i = 0; i < _offlineDrafts.length; i++) {
      final d = _offlineDrafts[i];
      if (d.staffId != null && idsToDelete.contains(d.staffId)) {
        _offlineDrafts[i] = d.copyWithoutStaffLink();
      }
    }
    return (
      deletedTeachers: idsToDelete.length,
      deletedHistories: deletedHistories,
      keptHistories: keptHistories,
    );
  }

  Future<int> deleteStaffWithConsent({
    required List<StaffMember> staffToDelete,
    required Map<String, TeacherRecordSummary> summariesByStaffId,
    required Set<String> deleteRecordsForStaffIds,
  }) async {
    if (staffToDelete.isEmpty) return 0;
    final idsToDelete = staffToDelete.map((s) => s.id).toSet();
    final staffBackup = [
      for (final s in _staffRegistry)
        if (idsToDelete.contains(s.id)) s,
    ];
    final submissionsBackup = List<AssessmentSubmission>.from(_submissions);
    final draftsBackup = List<AssessmentSubmission>.from(_offlineDrafts);

    final deleteRecordStaffIds = <String>{
      for (final s in staffToDelete)
        if (deleteRecordsForStaffIds.contains(s.id)) s.id,
    };
    final deleteAssessmentIds = <String>{
      for (final sid in deleteRecordStaffIds)
        ...(summariesByStaffId[sid]?.assessmentIds ?? const []),
    };
    final deleteDraftIds = <String>{
      for (final sid in deleteRecordStaffIds)
        ...(summariesByStaffId[sid]?.draftIds ?? const []),
    };

    final counts = await _applyLocalStaffDeleteWithConsent(
      staffToDelete: staffToDelete,
      summariesByStaffId: summariesByStaffId,
      deleteRecordsForStaffIds: deleteRecordsForStaffIds,
    );
    _safeNotify();

    if (!offlineTestMode) {
      unawaited(_storage.saveStaffRegistry(_staffRegistry));
      unawaited(_storage.saveSubmissions(_submissions));
      if (_currentUser != null) {
        unawaited(_storage.saveOfflineDrafts(_currentUser!.id, _offlineDrafts));
      }
      if (_isOnline) {
        final actor = _currentUser;
        unawaited(() async {
          try {
            await _supabase.deleteStaffWithConsent(
              deleteStaffIds: idsToDelete.toList(),
              deleteRecordStaffIds: deleteRecordStaffIds.toList(),
              deleteAssessmentIds: deleteAssessmentIds.toList(),
              deleteDraftIds: deleteDraftIds.toList(),
            );
            if (actor != null) {
              unawaited(
                _supabase
                    .logAudit(
                      actorId: actor.id,
                      actorName: actor.fullName,
                      action: deleteAssessmentIds.isNotEmpty
                          ? 'staff_deleted_with_consented_records'
                          : 'staff_permanently_deleted',
                      entityType: 'staff',
                      entityId:
                          idsToDelete.length == 1 ? idsToDelete.first : null,
                      details: {
                        'count': counts.deletedTeachers,
                        'deleted_histories': counts.deletedHistories,
                        'kept_histories': counts.keptHistories,
                        'names': staffToDelete.map((s) => s.name).toList(),
                      },
                    )
                    .catchError((_) {}),
              );
            }
            _emitBackgroundNotice(
              'Deleted ${counts.deletedTeachers} teacher(s) from cloud.',
            );
          } catch (e) {
            for (final s in staffBackup) {
              if (!_staffRegistry.any((existing) => existing.id == s.id)) {
                _staffRegistry.add(s);
              }
            }
            _submissions
              ..clear()
              ..addAll(submissionsBackup);
            _offlineDrafts
              ..clear()
              ..addAll(draftsBackup);
            _safeNotify();
            _emitBackgroundNotice(
              'Cloud delete failed — restored ${counts.deletedTeachers} teacher(s).',
              isError: true,
            );
          }
        }());
      }
    }
    return counts.deletedTeachers;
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
    final filename = DailySheetService.downloadFilename(
      officerName: officerName.trim().isEmpty ? 'ALL OFFICERS' : officerName,
      weekNumber: weekNumber,
    );
    return saveOrDownloadFile(bytes, filename);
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
    if (!targetOfficer.isAdmin && weekNumber > effectiveCurrentWeek + 2) {
      throw Exception(
        'Future assessment sheets beyond Week ${effectiveCurrentWeek + 2} are not yet available.',
      );
    }
    var cachedTpl = await _storage.loadDailyTemplateBytes();
    if (cachedTpl == null || cachedTpl.isEmpty) {
      try {
        final data =
            await rootBundle.load(AppraisalExcelService.dailyTemplateAsset);
        cachedTpl =
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        unawaited(_storage.saveDailyTemplateBytes(cachedTpl));
      } catch (_) {}
    }
    final submittedRecords = <AssessmentSubmission>[
      ..._submissions,
      ..._offlineDrafts.where((d) => !d.isDraft || d.isQueuedOffline),
    ];
    final bytes = await DailySheetService.generateOfficerWeeklyWorkbook(
      officer: targetOfficer,
      weekNumber: weekNumber,
      allocations: _allocations,
      teachers: teachers,
      staffRegistry: _staffRegistry,
      classes: _classes,
      subjects: _subjects,
      config: _config,
      existingSubmissions: submittedRecords,
      mercyUnlocks: _mercyUnlocks,
      templateBytes: cachedTpl,
    );
    final filename = DailySheetService.downloadFilename(
      officerName: targetOfficer.fullName,
      weekNumber: weekNumber,
    );
    return saveOrDownloadFile(bytes, filename);
  }

  DailySheetImportResult previewDailySheetUpload(
    Uint8List bytes, {
    DateTime? now,
  }) {
    final user = _currentUser;
    if (user == null) {
      const err = AllocationImportIssue(
        severity: AllocationIssueSeverity.error,
        sheetName: 'Workbook',
        cellRef: '',
        row: 0,
        columnLetter: '',
        foundValue: '',
        problem: 'You must be signed in to upload assessments.',
        recommendation: 'Sign in and try uploading again.',
      );
      return const DailySheetImportResult(
        submissions: [],
        issues: [err],
        groupedErrors: [
          DailySheetGroupedError(
            dayOfWeek: 'Sign In',
            headerTitle: 'Sign In Required',
            reasons: ['You must be signed in to upload assessments.'],
            fixes: ['Sign in to your account and upload the file again.'],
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
      allocations: _allocations,
      mercyUnlocks: _mercyUnlocks,
      now: now,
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
    _backgroundNoticeCtrl.close();
    super.dispose();
  }
}
