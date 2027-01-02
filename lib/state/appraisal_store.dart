import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../models/assessment_models.dart';
import '../models/compliance_models.dart';
import '../models/phase2_models.dart';
import '../services/allocation_engine.dart';
import '../services/allocation_excel_service.dart';
import '../services/analytics_engine.dart';
import '../services/appraisal_excel_service.dart';
import '../services/backend_excel_service.dart';
import '../services/daily_sheet_service.dart';
import '../services/date_guardrail.dart';
import '../services/device_notification_bridge.dart';
import '../services/file_export_helper.dart';
import '../services/notification_schedule_engine.dart';
import '../services/offline_storage_service.dart';
import '../services/scoring_engine.dart';
import '../services/supabase_service.dart';
import '../services/teacher_identity_matcher.dart';
import '../utils/staff_code_sorter.dart';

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
  final BackendExcelService _backendExcel = BackendExcelService();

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
  final List<AssessmentSubmission> _pendingReviews = [];
  final List<AllocationSlot> _allocations = [];
  final List<AllocationSlot> _draftAllocations = [];
  final List<UserProfile> _allProfiles = [];
  final List<ComplianceReport> _myComplianceReports = [];
  final Map<String, ({String url, DateTime expiresAt})> _signedAvatarUrls = {};
  final Map<String, bool> _secretKeyStatusMap = {};
  String _complianceTerm = '';
  String _complianceSession = '';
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
  Timer? _notificationEvalTimer;
  final Set<String> _firedNotificationKeys = <String>{};
  Set<String>? _knownOfficerAllocKeys;
  DateTime? _lastOnlineNotifSync;
  final List<DeviceNotificationEvent> _remotePushQueue = [];
  final List<DeviceNotificationEvent> recentDispatchedNotifications = [];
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
  List<StaffMember> get staffRegistry {
    final sorted = List<StaffMember>.from(_staffRegistry)
      ..sort(
        (a, b) => StaffCodeSorter.compareByCodeThenName(
          codeA: a.staffCode,
          nameA: a.name,
          codeB: b.staffCode,
          nameB: b.name,
        ),
      );
    return List.unmodifiable(sorted);
  }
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
  List<ComplianceReport> get myComplianceReports =>
      List.unmodifiable(_myComplianceReports);
  List<ComplianceReport> get queuedComplianceReports =>
      _myComplianceReports.where((r) => !r.synced).toList();

  /// Canonical Compliance term ("First Term" / "Second Term" / "Third Term")
  /// synced from shared `public.system_settings` with fallback to `config.termTitle`.
  String get complianceTerm => _complianceTerm.isNotEmpty
      ? ComplianceReport.normalizeTermLabel(_complianceTerm)
      : ComplianceReport.normalizeTermLabel(_config.termTitle);

  /// Canonical Compliance session (e.g. "2026/2027").
  String get complianceSession {
    if (_complianceSession.isNotEmpty) return _complianceSession;
    final m = RegExp(r'\d{4}/\d{4}').firstMatch(_config.termTitle);
    return m?.group(0) ?? '2026/2027';
  }

  /// Resolves the best displayable profile picture URL for [user] from the
  /// shared Backblaze B2 avatar cache (inline data URL on Web, signed URL on
  /// mobile, or direct HTTP/blob/data URL if already resolved).
  String? resolvedAvatarUrlFor(UserProfile? user) {
    if (user == null) return null;
    final raw = user.avatarUrl.trim();
    if (raw.isEmpty) return null;
    if (raw.startsWith('data:') || raw.startsWith('blob:')) {
      return raw;
    }
    final key = SupabaseService.normalizeB2ObjectKey(raw);
    if (key.isNotEmpty) {
      final cached = _signedAvatarUrls[key];
      if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
        return cached.url;
      }
    }
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return raw;
    }
    return null;
  }

  bool hasSecretKeyConfigured(UserProfile user) =>
      _secretKeyStatusMap[user.id] ?? user.hasSecretQuestion;

  Future<void> syncUserAvatarsAndSecretStatus() async {
    final user = _currentUser;
    if (user == null || offlineTestMode || !_isOnline) return;

    // 1. Canonical Compliance term/session settings (independent error boundary)
    try {
      final compSettings = await _supabase.fetchComplianceSystemSettings();
      final t = compSettings['current_term'] ?? '';
      final s = compSettings['current_session'] ?? '';
      if (t.isNotEmpty) _complianceTerm = t;
      if (s.isNotEmpty) _complianceSession = s;
    } catch (e) {
      debugPrint('syncUserAvatarsAndSecretStatus: settings sync skipped: $e');
    }

    // 2. Synced user profiles & avatar object keys (independent error boundary)
    final avatarKeysToSign = <String>[];
    if (user.avatarUrl.trim().isNotEmpty) {
      avatarKeysToSign.add(user.avatarUrl.trim());
    }
    for (final p in _allProfiles) {
      if (p.avatarUrl.trim().isNotEmpty) {
        avatarKeysToSign.add(p.avatarUrl.trim());
      }
    }

    try {
      final syncData = await _supabase.fetchUserSyncProfiles(
        includeAll: user.isAdmin,
      );
      final rawProfiles = syncData['profiles'];
      if (rawProfiles is Map) {
        rawProfiles.forEach((uidKey, value) {
          if (value is! Map) return;
          final uid = uidKey.toString();
          final avatar = (value['avatar_url'] ?? '').toString().trim();
          final avatarAt = (value['avatar_updated_at'] ?? '').toString().trim();
          final hasSecret = value['has_secret_question'] == true;
          final secretQ = (value['secret_question'] ?? '').toString().trim();

          _secretKeyStatusMap[uid] = hasSecret;
          if (avatar.isNotEmpty) avatarKeysToSign.add(avatar);

          if (_currentUser?.id == uid) {
            final effectiveAvatar =
                avatar.isNotEmpty ? avatar : _currentUser!.avatarUrl;
            _currentUser = _currentUser!.copyWith(
              avatarUrl: effectiveAvatar,
              avatarUpdatedAt: avatarAt.isNotEmpty
                  ? avatarAt
                  : _currentUser!.avatarUpdatedAt,
              secretQuestion: hasSecret && secretQ.isNotEmpty
                  ? secretQ
                  : _currentUser!.secretQuestion,
            );
            unawaited(_storage.saveCachedProfile(_currentUser));
          }
          final idx = _allProfiles.indexWhere((p) => p.id == uid);
          if (idx != -1) {
            final effectiveAvatar =
                avatar.isNotEmpty ? avatar : _allProfiles[idx].avatarUrl;
            _allProfiles[idx] = _allProfiles[idx].copyWith(
              avatarUrl: effectiveAvatar,
              avatarUpdatedAt: avatarAt.isNotEmpty
                  ? avatarAt
                  : _allProfiles[idx].avatarUpdatedAt,
              secretQuestion: hasSecret && secretQ.isNotEmpty
                  ? secretQ
                  : _allProfiles[idx].secretQuestion,
            );
          }
        });
      }
    } catch (e) {
      debugPrint('syncUserAvatarsAndSecretStatus: profile sync failed: $e');
    }

    // 3. Batch-authorize B2 downloads (returns inline data URLs on Web to avoid CORS)
    final needSign = avatarKeysToSign
        .map(SupabaseService.normalizeB2ObjectKey)
        .where((k) {
          if (k.isEmpty) return false;
          final cached = _signedAvatarUrls[k];
          if (cached == null || DateTime.now().isAfter(cached.expiresAt)) {
            return true;
          }
          if (kIsWeb && !cached.url.startsWith('data:image/')) {
            return true;
          }
          return false;
        })
        .toSet()
        .toList();

    if (needSign.isNotEmpty) {
      try {
        final signedMap = await _supabase.authorizeB2Downloads(
          needSign,
          includeDataUrls: kIsWeb,
        );
        final expiry = DateTime.now().add(const Duration(minutes: 45));
        signedMap.forEach((key, url) {
          _signedAvatarUrls[key] = (url: url, expiresAt: expiry);
        });
      } catch (e) {
        debugPrint('syncUserAvatarsAndSecretStatus: avatar sign failed: $e');
      }
    }

    _safeNotify();
  }

  /// Compresses and uploads the signed-in user's profile picture to shared
  /// Backblaze B2 storage so Compliance Web, Compliance Android, and Appraisal
  /// all display the updated photo immediately.
  Future<void> uploadOwnAvatar(Uint8List rawBytes) async {
    final user = _currentUser;
    if (user == null) {
      throw Exception('You must be signed in to update your photo.');
    }
    if (offlineTestMode) return;

    Uint8List jpegBytes = rawBytes;
    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded != null) {
        final resized = (decoded.width > 320 || decoded.height > 320)
            ? img.copyResize(
                decoded,
                width: decoded.width >= decoded.height ? 320 : null,
                height: decoded.height > decoded.width ? 320 : null,
              )
            : decoded;
        jpegBytes = Uint8List.fromList(img.encodeJpg(resized, quality: 78));
      }
    } catch (_) {}

    final res = await _supabase.uploadUserAvatar(
      dataBase64: base64Encode(jpegBytes),
      contentType: 'image/jpeg',
    );
    final objectKey = (res['objectKey'] ?? '').toString().trim();
    final signedUrl = (res['signedUrl'] ?? '').toString().trim();
    final updatedAt = (res['avatarUpdatedAt'] ?? '').toString().trim();
    final inlineDataUrl = kIsWeb
        ? 'data:image/jpeg;base64,${base64Encode(jpegBytes)}'
        : '';
    final preferredUrl = inlineDataUrl.isNotEmpty ? inlineDataUrl : signedUrl;
    if (objectKey.isNotEmpty && preferredUrl.isNotEmpty) {
      _signedAvatarUrls[objectKey] = (
        url: preferredUrl,
        expiresAt: DateTime.now().add(const Duration(minutes: 45)),
      );
    }
    final updated = user.copyWith(
      avatarUrl: objectKey,
      avatarUpdatedAt: updatedAt,
    );
    _currentUser = updated;
    final idx = _allProfiles.indexWhere((p) => p.id == updated.id);
    if (idx != -1) _allProfiles[idx] = updated;
    await _storage.saveCachedProfile(updated);
    _safeNotify();
  }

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

  List<AllocationSlot> allocationsForOfficer(UserProfile? officer) {
    if (officer == null) return const [];
    final upperName = officer.fullName.trim().toUpperCase();
    return _allocations
        .where(
          (a) =>
              a.officerId == officer.id ||
              a.officerName.trim().toUpperCase() == upperName,
        )
        .toList();
  }

  /// Whether the current signed-in user is allowed to see/download [weekNumber].
  /// Admins always see every week for management.
  bool isWeekVisibleToCurrentUser(int weekNumber) {
    if (isAdmin) return true;
    return _config.isWeekVisibleToOfficers(weekNumber);
  }

  /// Updates which weeks (1..totalWeeks) non-admin officers are allowed to view
  /// and download sheets for. Saves immediately on UI and syncs to Supabase.
  Future<void> setVisibleWeeksForOfficers(Set<int> weeks) async {
    if (!isAdmin) {
      throw Exception('Only Admins can change week visibility.');
    }
    final cleaned = weeks
        .where((w) => w >= 1 && w <= _config.totalWeeks.clamp(1, 14))
        .toSet();
    final next = _config.copyWith(visibleWeeks: cleaned);
    await updateConfig(next);
  }

  List<AllocationSlot> get myAllocations {
    final slots = allocationsForOfficer(_currentUser);
    if (isAdmin) return slots;
    return slots.where((a) => _config.isWeekVisibleToOfficers(a.weekNumber)).toList();
  }

  List<AllocationSlot> get myTodayAllocations {
    final today = DateGuardrail.todayLagos();
    return myAllocations
        .where((a) => DateGuardrail.dateOnly(a.scheduledDate) == today)
        .toList();
  }

  List<AssessmentSubmission> get queuedSubmissions =>
      _offlineDrafts
          .where((d) => d.isQueuedOffline && !d.isManualReview)
          .toList()
          .reversed
          .toList();

  List<AssessmentSubmission> get manualDrafts =>
      _offlineDrafts
          .where((d) => !d.isQueuedOffline && !d.isManualReview)
          .toList()
          .reversed
          .toList();

  List<AssessmentSubmission> get pendingReviewSubmissions {
    return _pendingReviews
        .where(
          (r) =>
              r.termTitle.isEmpty ||
              _config.termTitle.isEmpty ||
              r.termTitle == _config.termTitle,
        )
        .toList()
        .reversed
        .toList();
  }

  int get pendingReviewCount => pendingReviewSubmissions.length;

  List<AssessmentSubmission> get myPendingReviewSubmissions {
    final user = _currentUser;
    if (user == null) return const [];
    final upperName = user.fullName.trim().toUpperCase();
    return pendingReviewSubmissions
        .where(
          (r) =>
              (user.id.isNotEmpty && r.officerId == user.id) ||
              r.officerName.trim().toUpperCase() == upperName,
        )
        .toList();
  }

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
          final wasOffline = !_isOnline;
          _isOnline = onlineNow;
          _safeNotify();
          if (onlineNow && isAuthenticated) {
            if (wasOffline) {
              unawaited(() async {
                await refreshFromCloud();
                await syncPendingDrafts();
                await syncPendingComplianceReports();
                await evaluateNotificationsNow(dispatchToOs: !offlineTestMode);
              }());
            } else {
              unawaited(refreshFromCloud());
            }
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
    List<AssessmentSubmission>? pendingReviews,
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
    if (pendingReviews != null) {
      _pendingReviews
        ..clear()
        ..addAll(pendingReviews);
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
    _firedNotificationKeys
      ..clear()
      ..addAll(await _storage.loadFiredNotificationKeys(profile.id));
    _knownOfficerAllocKeys = await _storage.loadKnownOfficerAllocKeys(profile.id);
    _lastOnlineNotifSync =
        await _storage.loadLastOnlineNotificationSync(profile.id);

    // Load all cached allocations, submissions, staff, classes, subjects, config
    // immediately on login so offline access & sheet downloads work seamlessly.
    await _hydrateCachedTermData();
    _startNotificationMonitor();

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
      unawaited(evaluateNotificationsNow(dispatchToOs: !offlineTestMode));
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
        _storage.loadPendingReviews(),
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
      final cachedReviews = results[6] as List<AssessmentSubmission>;
      if (cachedReviews.isNotEmpty && _pendingReviews.isEmpty) {
        _pendingReviews.addAll(cachedReviews);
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

      final rawGroups = batch[3] as List<String>;
      final academicGroups = <String>[];
      final seenGroupKeys = <String>{};
      for (final g in rawGroups) {
        final trimmed = g.trim();
        if (trimmed.isEmpty) continue;
        if (!ScoringEngine.isAcademicDepartmentName(trimmed)) continue;
        final key = ScoringEngine.canonicalAcademicDepartment(trimmed);
        if (key.isNotEmpty && seenGroupKeys.add(key)) {
          academicGroups.add(trimmed);
        }
      }
      if (academicGroups.isNotEmpty) {
        _disciplineGroups
          ..clear()
          ..addAll(academicGroups);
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
      }

      unawaited(_storage.saveConfig(remoteConfig));
      unawaited(_storage.saveStaffRegistry(staff));
      unawaited(_storage.saveClasses(cls));
      unawaited(_storage.saveSubjects(subj));
      unawaited(_storage.saveAllocations(_allocations));
      unawaited(_storage.saveSubmissions(_submissions));
      unawaited(_cacheDailyTemplateInBackground());

      // Merge remote drafts & manual-review items for this term without discarding unsynced local items
      try {
        final remoteDrafts = await _supabase.fetchDrafts(
          isAdmin: latestProfile.isAdmin,
          userId: latestProfile.id,
        );
        final localDraftMap = <String, AssessmentSubmission>{
          for (final d in _offlineDrafts)
            if (!d.isManualReview) d.id: d,
        };
        final remoteReviewMap = <String, AssessmentSubmission>{};
        for (final rd in remoteDrafts) {
          if (rd.termTitle.isNotEmpty && rd.termTitle != _config.termTitle) {
            continue;
          }
          if (rd.isManualReview) {
            remoteReviewMap[rd.id] = rd;
          } else {
            localDraftMap.putIfAbsent(rd.id, () => rd);
          }
        }
        // Keep locally unsynced pending reviews (`synced == false`) plus remote live reviews
        for (final localRev in _pendingReviews) {
          if (!localRev.synced) {
            remoteReviewMap.putIfAbsent(localRev.id, () => localRev);
          }
        }
        _offlineDrafts
          ..clear()
          ..addAll(localDraftMap.values);
        _pendingReviews
          ..clear()
          ..addAll(remoteReviewMap.values);
        await _storage.saveOfflineDrafts(latestProfile.id, _offlineDrafts);
        await _storage.savePendingReviews(_pendingReviews);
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

      // Sync shared Compliance profile pictures, secret-key status & canonical term/session
      unawaited(syncUserAvatarsAndSecretStatus());

      // Fetch cross-device push notifications (split/move/unlock/review) emitted while offline
      try {
        final remoteNotifs = await _supabase.fetchRecentAppraisalNotifications(
          userId: latestProfile.id,
          isAdmin: latestProfile.isAdmin,
        );
        for (final row in remoteNotifs) {
          final key = (row['event_key'] as String?) ?? '';
          final title = (row['title'] as String?) ?? '';
          final body = (row['body'] as String?) ?? '';
          final meta = (row['metadata'] is Map)
              ? Map<String, dynamic>.from(row['metadata'] as Map)
              : const <String, dynamic>{};
          final route = (meta['route'] as String?) ?? '';
          if (key.isEmpty || title.isEmpty) continue;
          _remotePushQueue.add(
            DeviceNotificationEvent(
              key: key,
              id: NotificationScheduleEngine.stableIdForKey(key),
              title: title,
              body: body,
              route: route,
            ),
          );
        }
      } catch (_) {}
    } catch (_) {
      // Keep local cache if network drops mid-refresh
    }
    _safeNotify();
    unawaited(evaluateNotificationsNow(dispatchToOs: !offlineTestMode));
  }

  /// Simulates or updates online/offline state and pushes pending/catch-up
  /// notifications immediately when coming back online.
  Future<List<DeviceNotificationEvent>> setOnlineStatusForTest(
    bool online, {
    DateTime? now,
  }) async {
    final wasOffline = !_isOnline;
    _isOnline = online;
    _safeNotify();
    if (online && wasOffline && isAuthenticated) {
      if (!offlineTestMode) {
        await refreshFromCloud();
        await syncPendingDrafts();
        await syncPendingComplianceReports();
      }
      return evaluateNotificationsNow(
        now: now,
        dispatchToOs: !offlineTestMode,
      );
    }
    return const [];
  }

  void _startNotificationMonitor() {
    _notificationEvalTimer?.cancel();
    if (offlineTestMode) return;
    _notificationEvalTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => unawaited(evaluateNotificationsNow()),
    );
  }

  /// Evaluates all time-based & event-based OS notifications for the signed-in user,
  /// triggers any new device notifications once, and schedules upcoming OS alarms.
  Future<List<DeviceNotificationEvent>> evaluateNotificationsNow({
    DateTime? now,
    bool dispatchToOs = true,
  }) async {
    final user = _currentUser;
    if (user == null || _disposed || !_isOnline) return const [];

    final candidates = <DeviceNotificationEvent>[
      ..._remotePushQueue,
      ...NotificationScheduleEngine.evaluateDueNotifications(
        user: user,
        config: _config,
        allocations: _allocations,
        submissions: _submissions,
        pendingReviews: _pendingReviews,
        staffRegistry: _staffRegistry,
        mercyUnlocks: _mercyUnlocks,
        now: now,
        catchUpSince: _lastOnlineNotifSync,
      ),
    ];
    _remotePushQueue.clear();

    // Detect newly split/moved codes assigned to this officer
    if (!user.isAdmin) {
      final myCurrent = myAllocations;
      final currentPairs = <String, ({AllocationSlot slot, String code})>{};
      for (final slot in myCurrent) {
        for (final raw in slot.staffCodes) {
          final c = raw.trim().toUpperCase();
          if (c.isEmpty) continue;
          currentPairs['${slot.id}|$c'] = (slot: slot, code: c);
        }
      }
      if (_knownOfficerAllocKeys == null) {
        if (currentPairs.isNotEmpty) {
          _knownOfficerAllocKeys = currentPairs.keys.toSet();
          if (!offlineTestMode) {
            unawaited(
              _storage.saveKnownOfficerAllocKeys(
                user.id,
                _knownOfficerAllocKeys!,
              ),
            );
          }
        }
      } else {
        final addedKeys = currentPairs.keys
            .where((k) => !_knownOfficerAllocKeys!.contains(k))
            .toList();
        if (addedKeys.isNotEmpty && addedKeys.length <= 20) {
          final staffNameByCode = <String, String>{};
          for (final s in _staffRegistry) {
            if (s.staffCode.trim().isNotEmpty) {
              staffNameByCode[s.staffCode.trim().toUpperCase()] = s.name.trim();
            }
            if (s.nightCode.trim().isNotEmpty) {
              staffNameByCode[s.nightCode.trim().toUpperCase()] = s.name.trim();
            }
          }
          for (final k in addedKeys) {
            final entry = currentPairs[k]!;
            candidates.add(
              NotificationScheduleEngine.buildCodeAssignedNotification(
                officerId: user.id,
                slot: entry.slot,
                code: entry.code,
                teacherName: staffNameByCode[entry.code] ?? '',
              ),
            );
          }
        }
        _knownOfficerAllocKeys = currentPairs.keys.toSet();
        if (!offlineTestMode) {
          unawaited(
            _storage.saveKnownOfficerAllocKeys(user.id, _knownOfficerAllocKeys!),
          );
        }
      }
    }

    final newlyDispatched = <DeviceNotificationEvent>[];
    var keysChanged = false;
    for (final ev in candidates) {
      if (_firedNotificationKeys.contains(ev.key)) continue;
      _firedNotificationKeys.add(ev.key);
      keysChanged = true;
      newlyDispatched.add(ev);
      recentDispatchedNotifications.insert(0, ev);
      if (recentDispatchedNotifications.length > 50) {
        recentDispatchedNotifications.removeLast();
      }
      if (dispatchToOs) {
        unawaited(
          DeviceNotificationBridge.showNotification(
            id: ev.id,
            title: ev.title,
            body: ev.body,
            route: ev.route,
            tag: ev.key,
          ),
        );
      }
    }

    if (keysChanged && !offlineTestMode) {
      unawaited(_storage.saveFiredNotificationKeys(user.id, _firedNotificationKeys));
    }

    _lastOnlineNotifSync = (now ?? DateTime.now()).toUtc();
    if (!offlineTestMode) {
      unawaited(
        _storage.saveLastOnlineNotificationSync(
          user.id,
          _lastOnlineNotifSync!,
        ),
      );
    }

    if (dispatchToOs && !offlineTestMode) {
      final alarms = NotificationScheduleEngine.buildUpcomingScheduledAlarms(
        user: user,
        config: _config,
        allocations: _allocations,
        submissions: _submissions,
        staffRegistry: _staffRegistry,
        now: now,
      );
      for (final alarm in alarms) {
        if (alarm.triggerAt != null) {
          unawaited(
            DeviceNotificationBridge.scheduleNotification(
              id: alarm.id,
              title: alarm.title,
              body: alarm.body,
              route: alarm.route,
              triggerAt: alarm.triggerAt!,
              tag: alarm.key,
            ),
          );
        }
      }
    }
    return newlyDispatched;
  }

  /// Test & runtime helper: initializes the officer allocation baseline explicitly.
  void seedKnownOfficerAllocationsBaseline(List<AllocationSlot> baseline) {
    final keys = <String>{};
    for (final slot in baseline) {
      for (final raw in slot.staffCodes) {
        final c = raw.trim().toUpperCase();
        if (c.isNotEmpty) keys.add('${slot.id}|$c');
      }
    }
    _knownOfficerAllocKeys = keys;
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

  Future<void> changePasswordWithSecret({
    required String secretAnswer,
    required String newPassword,
  }) async {
    if (offlineTestMode) return;
    await _supabase.changePasswordWithSecret(
      secretAnswer: secretAnswer,
      newPassword: newPassword,
    );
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
    _secretKeyStatusMap[updated.id] = true;
    await _storage.saveCachedProfile(updated);
    _safeNotify();
  }

  Future<Map<String, dynamic>> getSecretQuestionByEmail(String email) async {
    if (offlineTestMode) {
      return {'found': false, 'has_question': false, 'secret_question': ''};
    }
    return _supabase.getSecretQuestionByEmail(email);
  }

  static const String _prefOtpDeviceIdKey = 'jc_otp_device_session_id_v1';
  static const String _prefOtpHistoryKey = 'jc_otp_send_history_v1';

  Future<String> _getOrCreateOtpDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_prefOtpDeviceIdKey) ?? '';
    if (id.trim().isEmpty) {
      id = const Uuid().v4();
      await prefs.setString(_prefOtpDeviceIdKey, id);
    }
    return id;
  }

  Future<void> _enforceOtpRateLimit({
    required String email,
    required String purpose,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      throw Exception('Enter a valid email address.');
    }
    final deviceId = await _getOrCreateOtpDeviceId();
    const maxSends = 3;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    const windowMs = 24 * 60 * 60 * 1000;

    if (!offlineTestMode) {
      try {
        final dbRes = await _supabase.checkAndLogOtpSend(
          email: cleanEmail,
          deviceId: deviceId,
          purpose: purpose,
        );
        if (!dbRes.allowed) {
          final hrs = dbRes.retryHours;
          final hrLabel = hrs == 1 ? '1 hour' : '$hrs hours';
          if (dbRes.reason == 'device') {
            throw Exception(
              'You have reached the daily code limit (3 per 24 hours) on this browser/device. Please try again in $hrLabel.',
            );
          }
          throw Exception(
            'You have reached the daily code limit (3 per 24 hours) for $cleanEmail. Please try again in $hrLabel.',
          );
        }
      } catch (e) {
        if (e.toString().contains('daily code limit')) rethrow;
      }
    }

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefOtpHistoryKey);
    Map<String, dynamic> hist = {};
    if (raw != null && raw.isNotEmpty) {
      try {
        hist = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {}
    }

    List<int> prune(dynamic list) {
      if (list is! List) return <int>[];
      return list
          .map((e) => (e as num).toInt())
          .where((ts) => nowMs - ts < windowMs)
          .toList()
        ..sort();
    }

    final emailKey = 'email:$cleanEmail';
    final deviceKey = 'device:$deviceId';
    final emailTimes = prune(hist[emailKey]);
    final deviceTimes = prune(hist[deviceKey]);

    if (emailTimes.length >= maxSends) {
      final remainingMs = windowMs - (nowMs - emailTimes.first);
      final hrs = (remainingMs / 3600000.0).ceil().clamp(1, 24);
      final hrLabel = hrs == 1 ? '1 hour' : '$hrs hours';
      throw Exception(
        'You have reached the daily code limit (3 per 24 hours) for $cleanEmail. Please try again in $hrLabel.',
      );
    }
    if (deviceTimes.length >= maxSends) {
      final remainingMs = windowMs - (nowMs - deviceTimes.first);
      final hrs = (remainingMs / 3600000.0).ceil().clamp(1, 24);
      final hrLabel = hrs == 1 ? '1 hour' : '$hrs hours';
      throw Exception(
        'You have reached the daily code limit (3 per 24 hours) on this browser/device. Please try again in $hrLabel.',
      );
    }

    emailTimes.add(nowMs);
    deviceTimes.add(nowMs);
    hist[emailKey] = emailTimes;
    hist[deviceKey] = deviceTimes;
    await prefs.setString(_prefOtpHistoryKey, jsonEncode(hist));
  }

  Future<void> sendPasswordResetOtp(
    String email, {
    String? redirectTo,
  }) async {
    await _enforceOtpRateLimit(email: email, purpose: 'password_reset');
    if (offlineTestMode) return;
    await _supabase.sendPasswordResetOtp(email, redirectTo: redirectTo);
  }

  Future<void> verifyRecoveryCodeAndResetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    if (offlineTestMode) return;
    await _supabase.verifyRecoveryCodeAndResetPassword(
      email: email,
      code: code,
      newPassword: newPassword,
    );
  }

  Future<void> sendSecretResetEmailOtp() async {
    final user = _currentUser;
    if (user == null) throw Exception('Sign in required.');
    await _enforceOtpRateLimit(
      email: user.email,
      purpose: 'secret_code_reset',
    );
    if (offlineTestMode) return;
    await _supabase.sendSecretResetEmailOtp(user.email);
  }

  Future<void> verifyOtpAndResetSecretQuestion({
    required String code,
    required String question,
    required String answer,
  }) async {
    final user = _currentUser;
    if (user == null) throw Exception('Sign in required.');
    final cleanQ = question.trim();
    final cleanA = answer.trim();
    if (cleanQ.length < 5 || cleanA.length < 2) {
      throw Exception(
        'Enter a secret question (min 5 chars) and answer (min 2 chars).',
      );
    }
    if (offlineTestMode) {
      _currentUser = user.copyWith(secretQuestion: cleanQ, secretAnswer: cleanA);
      _safeNotify();
      return;
    }
    final updated = await _supabase.verifyOtpAndResetSecretQuestion(
      userId: user.id,
      email: user.email,
      code: code,
      question: cleanQ,
      answer: cleanA,
    );
    _currentUser = updated;
    _secretKeyStatusMap[updated.id] = true;
    await _storage.saveCachedProfile(updated);
    _safeNotify();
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
    _notificationEvalTimer?.cancel();
    _notificationEvalTimer = null;
    _firedNotificationKeys.clear();
    _knownOfficerAllocKeys = null;
    _lastOnlineNotifSync = null;
    _remotePushQueue.clear();
    recentDispatchedNotifications.clear();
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
    _offlineDrafts.clear();
    _pendingReviews.clear();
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
    int limit = 5,
  }) {
    return TeacherIdentityMatcher.suggestMatches(
      enteredName: enteredName,
      staffCode: staffCode,
      department: department,
      subjectGroup: subjectGroup,
      staffRegistry: _staffRegistry,
      existingSubmissions: [..._submissions, ..._offlineDrafts],
      limit: limit,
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
    final list = AnalyticsEngine.buildCanonicalTeachers(
      staffRegistry: _staffRegistry,
      submissions: _submissions,
      subjects: _subjects,
    ).toList()
      ..sort(
        (a, b) => StaffCodeSorter.compareByCodeThenName(
          codeA: a.code,
          nameA: a.name,
          codeB: b.code,
          nameB: b.name,
        ),
      );
    return list;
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
      durationSeconds: resolved.durationSeconds,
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
    String? assessmentContext,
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
      assessmentContext: assessmentContext ?? s.assessmentContext,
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

      await _storage.saveOfflineDrafts(user.id, _offlineDrafts);
      await _storage.saveSubmissions(_submissions);
    } finally {
      _isSyncing = false;
      _safeNotify();
    }

    return syncedCount;
  }

  /// Fetches active Academic exception categories live from `public.compliance_checks`
  /// (`area_id = 'academic'`).
  Future<List<ComplianceCheckItem>> fetchAcademicComplianceChecks() async {
    if (offlineTestMode) return const [];
    return _supabase.fetchAcademicComplianceChecks();
  }

  /// Sends a non-compliance exception directly to shared `public.compliance_reports`
  /// after compressing & uploading evidence (or queues offline if no signal).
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
        'No valid missed officer/teacher codes were selected to unlock.',
      );
    }

    _safeNotify();
    unawaited(evaluateNotificationsNow(dispatchToOs: !offlineTestMode));
    if (!offlineTestMode) {
      unawaited(_storage.saveMercyUnlocks(admin.id, _mercyUnlocks));
      if (_isOnline && created.isNotEmpty) {
        unawaited(() async {
          try {
            await _supabase.upsertMercyUnlocks(created);
            for (final u in created) {
              final code = u.teacherCode.trim().toUpperCase();
              final dateYmd = DateGuardrail.formatYmd(u.assessmentDate);
              await _supabase.insertAppraisalNotification(
                eventKey:
                    'off_unlock_${u.id}_${u.unlockedAt.millisecondsSinceEpoch}',
                type: 'APPRAISAL_MERCY_UNLOCK',
                title: 'Assessment Unlocked — Complete Before 48 Hours',
                body:
                    'Code $code (${u.scheduleType} • ${DateGuardrail.formatReadableDate(u.assessmentDate)}) has been unlocked. Go and complete it before 48 hours.',
                route:
                    'jc://officer/assess?date=$dateYmd&category=${u.scheduleType}&code=$code',
                recipientRole: 'appraisal_officer',
                recipientUserId: u.officerId,
                actorUserId: admin.id,
                actorName: admin.fullName,
              );
            }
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
      subjects: _subjects,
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

  Future<String> downloadDraftAllocationsWorkbook({bool share = false}) async {
    final target =
        _draftAllocations.isNotEmpty ? _draftAllocations : _allocations;
    final bytes = await AllocationExcelService.exportAllocationsWorkbook(
      slots: target,
      teachers: teachers,
      config: _config,
      officers: _allProfiles,
    );
    return saveOrDownloadFile(
      bytes,
      'JCBest_General_Allocations_Draft.xlsx',
      share: share,
    );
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

  Future<String> downloadAllocationsWorkbook({
    Set<int>? weekNumbers,
    bool share = true,
  }) async {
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
    return saveOrDownloadFile(
      bytes,
      'JCBest_General_Allocations.xlsx',
      share: share,
    );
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
    if (!workingOnDraft) {
      unawaited(evaluateNotificationsNow(dispatchToOs: !offlineTestMode));
      if (!offlineTestMode && _isOnline) {
        final targetOfficerNames = result.assignmentsByOfficer.keys.toSet();
        for (final slot in result.updatedSlots) {
          if (slot.weekNumber != sourceSlot.weekNumber ||
              slot.scheduledDate != sourceSlot.scheduledDate) {
            continue;
          }
          final offUpper = slot.officerName.trim().toUpperCase();
          if (!targetOfficerNames.contains(offUpper)) continue;
          final assignedCodes = result.assignmentsByOfficer[offUpper] ?? const [];
          for (final c in assignedCodes) {
            final ev = NotificationScheduleEngine.buildCodeAssignedNotification(
              officerId: slot.officerId ?? offUpper,
              slot: slot,
              code: c,
              teacherName: '',
            );
            unawaited(
              _supabase.insertAppraisalNotification(
                eventKey: ev.key,
                type: 'APPRAISAL_CODE_ADDED',
                title: ev.title,
                body: ev.body,
                route: ev.route,
                recipientRole: 'appraisal_officer',
                recipientUserId: slot.officerId,
                actorUserId: _currentUser?.id,
                actorName: _currentUser?.fullName,
              ),
            );
          }
        }
      }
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
      unawaited(evaluateNotificationsNow(dispatchToOs: !offlineTestMode));
      if (!offlineTestMode && _isOnline) {
        final ev = NotificationScheduleEngine.buildCodeAssignedNotification(
          officerId: targetSlot.officerId ?? targetSlot.officerName,
          slot: targetSlot,
          code: code,
          teacherName: '',
        );
        unawaited(
          _supabase.insertAppraisalNotification(
            eventKey: ev.key,
            type: 'APPRAISAL_CODE_ADDED',
            title: ev.title,
            body: ev.body,
            route: ev.route,
            recipientRole: 'appraisal_officer',
            recipientUserId: targetSlot.officerId,
            actorUserId: _currentUser?.id,
            actorName: _currentUser?.fullName,
          ),
        );
      }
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
    _secretKeyStatusMap[updated.id] = false;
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
        unawaited(() async {
          try {
            await _supabase.deleteStaffWithConsent(
              deleteStaffIds: idsToDelete.toList(),
              deleteRecordStaffIds: deleteRecordStaffIds.toList(),
              deleteAssessmentIds: deleteAssessmentIds.toList(),
              deleteDraftIds: deleteDraftIds.toList(),
            );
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
        .where((p) => p.isDirectorateOfficer)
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
    bool share = true,
  }) async {
    final upper = officerName.trim().toUpperCase();
    String? officerId;
    if (upper.isNotEmpty) {
      final matchedProfile = _allProfiles.cast<UserProfile?>().firstWhere(
            (p) => p!.fullName.trim().toUpperCase() == upper,
            orElse: () => null,
          );
      officerId = matchedProfile?.id;
    }
    final bytes = await AppraisalExcelService.exportDailyAssessmentWorkbook(
      officerName: officerName,
      officerId: officerId,
      weekNumber: weekNumber,
      submissions: _submissions,
      teachers: teachers,
      config: _config,
      allocations: _allocations,
      staffRegistry: _staffRegistry,
    );
    final filename = DailySheetService.downloadFilename(
      officerName: officerName.trim().isEmpty ? 'ALL OFFICERS' : officerName,
      weekNumber: weekNumber,
    );
    return saveOrDownloadFile(bytes, filename, share: share);
  }

  Future<String> exportCategoryWorkbook(
    AssessmentCategory category, {
    bool share = true,
  }) async {
    final currentTeachers = teachersForCategory(category);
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
    return saveOrDownloadFile(bytes, filename, share: share);
  }

  Future<String> exportMasterAppraisalWorkbook({bool share = true}) async {
    final bytes = await AppraisalExcelService.exportMasterAppraisalWorkbook(
      teachers: teachers,
      submissions: _submissions,
      config: _config,
    );
    return saveOrDownloadFile(
      bytes,
      'JCBest_Teachers_Appraisal.xlsx',
      share: share,
    );
  }

  // ---------------------------------------------------------------------------
  // OFFICER PERSONALIZED WEEKLY DAILY SHEET DOWNLOAD & BACKEND EXCEL UPLOAD
  // ---------------------------------------------------------------------------
  Future<String> downloadMyWeeklyDailySheet({
    required int weekNumber,
    UserProfile? forOfficer,
  }) async {
    final targetOfficer = forOfficer ?? _currentUser;
    if (targetOfficer == null) {
      throw Exception('Sign in to download your assessment sheet.');
    }
    final callerIsAdmin = _currentUser?.isAdmin ?? false;
    if (!callerIsAdmin) {
      if (_config.visibleWeeks != null &&
          !_config.isWeekVisibleToOfficers(weekNumber)) {
        throw Exception(
          'Week $weekNumber has not been enabled by Admin yet and cannot be downloaded.',
        );
      }
      if (_config.visibleWeeks == null &&
          weekNumber > effectiveCurrentWeek + 2) {
        throw Exception(
          'Future assessment sheets beyond Week ${effectiveCurrentWeek + 2} are not yet available.',
        );
      }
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
    if (cachedTpl == null || cachedTpl.isEmpty) {
      throw Exception(
        'Master Excel template (JCBest_Daily_Assessment_Template.xlsx) could not be loaded.',
      );
    }
    final fallbackFilename = DailySheetService.downloadFilename(
      officerName: targetOfficer.fullName,
      weekNumber: weekNumber,
    );

    if (!offlineTestMode) {
      if (!_isOnline) {
        throw Exception(
          'Internet connection is required so the server can lock deadlines and protect your assessment sheet.',
        );
      }
      try {
        final exported = await _backendExcel.exportAssessmentSheet(
          templateBytes: cachedTpl,
          weekNumber: weekNumber,
          fallbackFilename: fallbackFilename,
          targetOfficerId: callerIsAdmin ? targetOfficer.id : null,
          termTitle: _config.termTitle,
        );
        return saveOrDownloadFile(exported.bytes, exported.filename);
      } catch (e) {
        final msg = e.toString().toUpperCase();
        final isWorkerLimit = msg.contains('WORKER_RESOURCE_LIMIT') ||
            msg.contains('HTTP 546') ||
            msg.contains('COMPUTE RESOURCES');
        if (!isWorkerLimit) {
          rethrow;
        }
        // Seamless fallback: build the exact same protected OOXML workbook
        // locally using live server-synced allocations, submissions & unlocks.
      }
    }

    final submittedRecords = <AssessmentSubmission>[
      ..._submissions,
      ..._offlineDrafts.where((d) => !d.isDraft || d.isQueuedOffline),
    ];
    // ignore: deprecated_member_use_from_same_package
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
    return saveOrDownloadFile(bytes, fallbackFilename);
  }

  /// Uploads a filled `.xlsx` assessment sheet directly to the backend
  /// `import-assessment-sheet` Edge Function, which validates `_meta`,
  /// enforces server-time deadlines and admin mercy unlocks, saves valid rows,
  /// and returns a structured Saved / Skipped / Blocked summary.
  Future<BackendExcelImportSummary> uploadOfficerDailySheetViaBackend({
    required Uint8List bytes,
    required String fileName,
  }) async {
    final user = _currentUser;
    if (user == null) {
      throw Exception('You must be signed in to upload assessments.');
    }
    if (offlineTestMode || !_isOnline) {
      throw Exception(
        'Internet connection is required to validate and import assessment sheets on the server.',
      );
    }

    final summary = await _backendExcel.importAssessmentSheet(
      fileBytes: bytes,
      fileName: fileName,
    );

    // Refresh local state from Supabase so History, Review, and Unlocks reflect changes immediately
    if (summary.hasSavedAny) {
      unawaited(refreshFromCloud());
    }
    return summary;
  }

  @Deprecated('Use uploadOfficerDailySheetViaBackend instead.')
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
    // ignore: deprecated_member_use_from_same_package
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
    List<AssessmentSubmission> uploaded, {
    List<AssessmentSubmission> manualReviews = const [],
  }) async {
    var saved = 0;
    if (uploaded.isNotEmpty) {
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
      _safeNotify();
    }
    if (manualReviews.isNotEmpty) {
      await queueManualReviewSubmissions(manualReviews);
      saved += manualReviews.length;
    }
    return saved;
  }

  /// Stores manually typed "Other Teacher" sheet entries into the Admin Review
  /// queue without blocking normal Excel uploads, and shows them in Officer History
  /// as `Assessment on Review`.
  Future<void> queueManualReviewSubmissions(
    List<AssessmentSubmission> reviews,
  ) async {
    if (reviews.isEmpty) return;
    final actorId = _currentUser?.id ?? '';
    final normalized = <AssessmentSubmission>[];
    for (final rev in reviews) {
      var resolvedOfficerId = rev.officerId.trim();
      if (resolvedOfficerId.isEmpty && rev.officerName.trim().isNotEmpty) {
        final upperOff = rev.officerName.trim().toUpperCase();
        for (final p in _allProfiles) {
          if (p.fullName.trim().toUpperCase() == upperOff) {
            resolvedOfficerId = p.id;
            break;
          }
        }
      }
      if (resolvedOfficerId.isEmpty) {
        resolvedOfficerId = actorId;
      }
      final item = AssessmentSubmission(
        id: rev.id.startsWith('rev_') ? rev.id : 'rev_${rev.id}',
        teacherId: rev.teacherId,
        officerName: rev.officerName,
        officerId: resolvedOfficerId,
        category: rev.category,
        weekNumber: rev.weekNumber,
        cycleNumber: rev.cycleNumber,
        dayOfWeek: rev.dayOfWeek,
        date: rev.date,
        classRoom: rev.classRoom,
        classId: rev.classId,
        subject: rev.subject,
        subjectId: rev.subjectId,
        isAbsent: rev.isAbsent,
        subScores: rev.subScores,
        notes: rev.notes,
        enteredTeacherName: rev.enteredTeacherName,
        matchedTeacherName: rev.matchedTeacherName,
        canonicalTeacherKey: rev.canonicalTeacherKey,
        staffId: rev.staffId,
        matchConfidence: rev.matchConfidence,
        department: rev.department,
        termTitle: rev.termTitle.isNotEmpty ? rev.termTitle : _config.termTitle,
        isDraft: true,
        synced: offlineTestMode || _isOnline,
        isQueuedOffline: false,
        startedAt: rev.startedAt,
        completedAt: rev.completedAt ?? DateTime.now().toUtc(),
        durationSeconds: rev.durationSeconds,
        assessmentContext: rev.isSavedForLaterReview
            ? AssessmentSubmission.contextManualReviewSavedLater
            : AssessmentSubmission.contextManualReviewPending,
        submissionMethod: 'excel_upload',
        teacherNameSnapshot: rev.enteredTeacherName,
        teacherCodeSnapshot: '',
      );
      _pendingReviews.removeWhere((e) => e.id == item.id);
      _pendingReviews.add(item);
      normalized.add(item);
    }
    _safeNotify();
    await _storage.savePendingReviews(_pendingReviews);
    unawaited(evaluateNotificationsNow(dispatchToOs: !offlineTestMode));

    if (!offlineTestMode && _isOnline) {
      for (final item in normalized) {
        try {
          await _supabase.upsertDraft(item);
        } catch (_) {}
      }
      final latest = normalized.first;
      unawaited(
        _supabase.insertAppraisalNotification(
          eventKey: 'admin_review_${latest.id}_${normalized.length}',
          type: 'APPRAISAL_MANUAL_REVIEW',
          title: 'Manual Teacher Review Needed (${normalized.length})',
          body:
              '${latest.enteredTeacherName} (Wk ${latest.weekNumber} ${latest.dayOfWeek}) assessed by ${latest.officerName} awaits verification.',
          route: 'jc://admin/review',
          recipientRole: 'appraisal_admin',
          actorUserId: _currentUser?.id,
          actorName: _currentUser?.fullName ?? latest.officerName,
        ),
      );
    }
  }

  /// Links a pending manual teacher review assessment to a verified [staff] member,
  /// immediately saving it into `submissions` under the original officer & teacher.
  Future<AssessmentSubmission> resolveManualReviewWithStaff({
    required AssessmentSubmission review,
    required StaffMember staff,
  }) async {
    final cleanName = staff.name.trim();
    final isNight = review.category == AssessmentCategory.nightSchool;
    final isSat = review.category == AssessmentCategory.saturdaySchool;
    final resolvedCategory = isNight
        ? AssessmentCategory.nightSchool
        : (isSat
            ? AssessmentCategory.saturdaySchool
            : (staff.schoolLevelEnum == TeacherSchoolLevel.nurseryKg ||
                    staff.schoolLevelEnum == TeacherSchoolLevel.juniorPrimary ||
                    staff.schoolLevelEnum == TeacherSchoolLevel.seniorPrimary
                ? AssessmentCategory.nurseryPrimary
                : AssessmentCategory.secondary));
    final resolvedCode = isNight && staff.nightCode.trim().isNotEmpty
        ? staff.nightCode.trim()
        : staff.staffCode.trim();

    final finalized = AssessmentSubmission(
      id: const Uuid().v4(),
      teacherId: staff.id,
      canonicalTeacherKey: staff.id,
      staffId: staff.id,
      teacherCode: resolvedCode,
      enteredTeacherName: review.enteredTeacherName.isNotEmpty
          ? review.enteredTeacherName
          : cleanName,
      matchedTeacherName: cleanName,
      matchConfidence: 1.0,
      department: staff.effectiveDepartment(),
      officerId: review.officerId,
      officerName: review.officerName,
      category: resolvedCategory,
      weekNumber: review.weekNumber,
      cycleNumber: review.cycleNumber,
      dayOfWeek: review.dayOfWeek,
      date: review.date,
      classId: review.classId,
      classRoom: review.classRoom,
      subjectId: review.subjectId,
      subject: review.subject,
      isAbsent: review.isAbsent,
      subScores: review.subScores,
      notes: review.notes,
      termTitle: review.termTitle.isNotEmpty ? review.termTitle : _config.termTitle,
      startedAt: review.startedAt,
      completedAt: review.completedAt ?? DateTime.now().toUtc(),
      durationSeconds: review.durationSeconds,
      isDraft: false,
      synced: true,
      isQueuedOffline: false,
      assessmentContext: 'class_assessment',
      submissionMethod: review.submissionMethod.isNotEmpty
          ? review.submissionMethod
          : 'excel_upload',
      photoAttachments: review.photoAttachments,
      teacherNameSnapshot: cleanName,
      teacherCodeSnapshot: resolvedCode,
    );

    // Optimistic immediate UI update
    _pendingReviews.removeWhere((e) => e.id == review.id);
    _submissions.insert(0, finalized);
    _safeNotify();
    await _storage.savePendingReviews(_pendingReviews);
    await _storage.saveSubmissions(_submissions);

    if (!offlineTestMode && _isOnline) {
      await _supabase.upsertAssessment(finalized);
      try {
        await _supabase.deleteDraft(review.id);
      } catch (_) {}
    }
    return finalized;
  }

  /// Creates a new [StaffMember] (optionally edited from typed manual name)
  /// and immediately links & saves [review] under that new teacher.
  Future<AssessmentSubmission> addStaffAndLinkReview({
    required AssessmentSubmission review,
    required StaffMember newStaff,
  }) async {
    final saved = await saveStaffMemberWithConsent(
      newStaff,
      isNew: true,
    );
    return resolveManualReviewWithStaff(review: review, staff: saved);
  }

  /// Replaces the teacher name on an existing coded [targetStaff] row and
  /// immediately links & saves [review] under that updated teacher.
  Future<AssessmentSubmission> replaceStaffNameInCodeAndLinkReview({
    required AssessmentSubmission review,
    required StaffMember targetStaff,
    required String newName,
  }) async {
    final trimmed = newName.trim();
    final updated = await saveStaffMemberWithConsent(
      targetStaff.copyWith(name: trimmed),
      isNew: false,
    );
    return resolveManualReviewWithStaff(review: review, staff: updated);
  }

  /// Marks [review] as "Saved for Later" so Admin can revisit it later.
  Future<void> saveManualReviewForLater(AssessmentSubmission review) async {
    final updated = _copyWithFlags(
      review,
      isDraft: true,
      synced: offlineTestMode || _isOnline,
      isQueuedOffline: false,
      assessmentContext: AssessmentSubmission.contextManualReviewSavedLater,
    );
    final idx = _pendingReviews.indexWhere((e) => e.id == review.id);
    if (idx >= 0) {
      _pendingReviews[idx] = updated;
    } else {
      _pendingReviews.add(updated);
    }
    _safeNotify();
    await _storage.savePendingReviews(_pendingReviews);
    unawaited(evaluateNotificationsNow(dispatchToOs: !offlineTestMode));

    if (!offlineTestMode && _isOnline) {
      await _supabase.upsertDraft(updated);
    }
  }

  /// Permanently deletes a manual teacher review assessment.
  Future<void> deleteManualReview(AssessmentSubmission review) async {
    _pendingReviews.removeWhere((e) => e.id == review.id);
    _safeNotify();
    await _storage.savePendingReviews(_pendingReviews);
    unawaited(evaluateNotificationsNow(dispatchToOs: !offlineTestMode));

    if (!offlineTestMode && _isOnline) {
      try {
        await _supabase.deleteDraft(review.id);
      } catch (_) {}
    }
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
    if (category == AssessmentCategory.nightSchool) {
      final result = <TeacherProfile>[];
      final seen = <String>{};
      final allocatedCodes = <String>{
        for (final s in _allocations)
          if (s.category == AssessmentCategory.nightSchool)
            for (final c in s.staffCodes) c.trim().toUpperCase(),
      };
      for (final s in _staffRegistry) {
        if (!s.active) continue;
        if (s.isAssessableTeacher == false) continue;
        if (s.staffCode.toUpperCase().contains('JCB-O-')) continue;
        final grp = s.staffGroup.trim();
        final deptUpper = s.department.trim().toUpperCase();
        if (s.isAssessableTeacher != true) {
          if (grp.isNotEmpty &&
              grp.toLowerCase() != 'general' &&
              ScoringEngine.isNonAcademicDepartmentOrDivision(
                grp,
                category: AssessmentCategory.nightSchool,
              )) {
            continue;
          }
          if (deptUpper.isNotEmpty &&
              deptUpper != 'ACADEMIC' &&
              ScoringEngine.isNonAcademicDepartmentOrDivision(
                deptUpper,
                category: AssessmentCategory.nightSchool,
              )) {
            continue;
          }
        }
        final nCode = s.nightCode.trim().toUpperCase();
        final normCode = s.staffCode.trim().toUpperCase();
        final isNight = s.hasNightDuty ||
            s.inferCategory() == AssessmentCategory.nightSchool ||
            (nCode.isNotEmpty && allocatedCodes.contains(nCode)) ||
            (normCode.isNotEmpty && allocatedCodes.contains(normCode));
        if (!isNight || !seen.add(s.id)) continue;
        final isFemale = nCode.endsWith('G') ||
            s.staffGroup.toUpperCase().contains('FEMALE') ||
            s.department.toUpperCase().contains('FEMALE');
        result.add(
          TeacherProfile(
            id: s.id,
            code: nCode.isNotEmpty ? nCode : s.staffCode,
            name: s.name.trim().toUpperCase(),
            category: AssessmentCategory.nightSchool,
            department: isFemale ? 'FEMALE WING' : 'MALE WING',
            subjectHint: s.subjects,
            leadershipRole: s.leadershipRole.dbValue,
            isHod: s.isHod,
            isHeadStaff: s.isHeadStaff,
          ),
        );
      }
      for (final sub in _submissions) {
        if (sub.category != AssessmentCategory.nightSchool) continue;
        final key = sub.canonicalTeacherKey.isNotEmpty
            ? sub.canonicalTeacherKey
            : sub.teacherId;
        if (key.isEmpty || !seen.add(key)) continue;
        result.add(
          TeacherProfile(
            id: key,
            code: sub.teacherCode,
            name: (sub.matchedTeacherName.isNotEmpty
                    ? sub.matchedTeacherName
                    : sub.enteredTeacherName)
                .trim()
                .toUpperCase(),
            category: AssessmentCategory.nightSchool,
            department: sub.department,
            subjectHint: sub.subject,
          ),
        );
      }
      return result;
    }

    if (category == AssessmentCategory.saturdaySchool) {
      final result = <TeacherProfile>[];
      final seen = <String>{};
      final allocatedCodes = <String>{
        for (final s in _allocations)
          if (s.category == AssessmentCategory.saturdaySchool)
            for (final c in s.staffCodes) c.trim().toUpperCase(),
      };
      final subStaffIds = <String>{
        for (final s in _submissions)
          if (s.category == AssessmentCategory.saturdaySchool) s.teacherId,
      };
      final base = teachers;
      for (final t in base) {
        final normCode = t.code.trim().toUpperCase();
        final explicit = t.category == AssessmentCategory.saturdaySchool ||
            allocatedCodes.contains(normCode) ||
            subStaffIds.contains(t.id);
        if (!explicit || !seen.add(t.id)) continue;
        result.add(
          t.category == AssessmentCategory.saturdaySchool
              ? t
              : TeacherProfile(
                  id: t.id,
                  code: t.code,
                  name: t.name,
                  category: AssessmentCategory.saturdaySchool,
                  department: t.category == AssessmentCategory.nurseryPrimary
                      ? 'PRIMARY ${t.department}'
                      : 'SECONDARY ${t.department}',
                  subjectHint: t.subjectHint,
                  leadershipRole: t.leadershipRole,
                  isHod: t.isHod,
                  isHeadStaff: t.isHeadStaff,
                ),
        );
      }
      if (result.isEmpty) {
        // Fallback before Saturday allocations exist: include active teaching staff
        for (final t in base) {
          if (t.category != AssessmentCategory.nurseryPrimary &&
              t.category != AssessmentCategory.secondary) {
            continue;
          }
          if (!seen.add(t.id)) continue;
          result.add(
            TeacherProfile(
              id: t.id,
              code: t.code,
              name: t.name,
              category: AssessmentCategory.saturdaySchool,
              department: t.category == AssessmentCategory.nurseryPrimary
                  ? 'PRIMARY ${t.department}'
                  : 'SECONDARY ${t.department}',
              subjectHint: t.subjectHint,
              leadershipRole: t.leadershipRole,
              isHod: t.isHod,
              isHeadStaff: t.isHeadStaff,
            ),
          );
        }
      }
      return result;
    }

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
    final cleanId = ScoringEngine.stripStaffKeyPrefix(teacherId);
    return _submissions
        .where(
          (s) =>
              (ScoringEngine.stripStaffKeyPrefix(s.teacherId) == cleanId ||
                  ScoringEngine.stripStaffKeyPrefix(s.canonicalTeacherKey) ==
                      cleanId ||
                  ScoringEngine.stripStaffKeyPrefix(s.staffId ?? '') ==
                      cleanId) &&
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
      teachers: teachersForCategory(category),
      submissions: _submissions,
      config: _config,
    );
  }

  int assessedTeacherCountForCategory(AssessmentCategory category) {
    return _submissions
        .where((s) => s.category == category && !s.isAbsent)
        .map((s) {
          final id = (s.staffId != null && s.staffId!.isNotEmpty)
              ? s.staffId!
              : (s.canonicalTeacherKey.isNotEmpty
                  ? s.canonicalTeacherKey
                  : s.teacherId);
          return ScoringEngine.stripStaffKeyPrefix(id);
        })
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
      sum += t.finalAverage;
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
    _notificationEvalTimer?.cancel();
    _connectivitySub?.cancel();
    _supabase.unsubscribeChannel(_realtimeChannel);
    _backgroundNoticeCtrl.close();
    super.dispose();
  }
}
