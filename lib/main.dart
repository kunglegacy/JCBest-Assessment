import 'dart:async';
import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'config/supabase_config.dart';
import 'models/assessment_models.dart';
import 'models/phase2_models.dart';
import 'screens/account_settings_screen.dart';
import 'screens/admin_analytics_screen.dart';
import 'screens/admin_export_center_screen.dart';
import 'screens/admin_panel_screen.dart';
import 'screens/appraisal_screen.dart';
import 'screens/assess_screen.dart';
import 'screens/device_security_setup_screen.dart';
import 'screens/directorate_home_screen.dart';
import 'screens/history_screen.dart';
import 'screens/officer_sheets_screen.dart';
import 'screens/sign_in_screen.dart';
import 'services/android_auto_update_service.dart';
import 'services/app_update_service.dart';
import 'services/date_guardrail.dart';
import 'services/device_notification_bridge.dart';
import 'services/web_biometrics.dart';
import 'services/web_theme_color.dart';
import 'services/web_url_router.dart';
import 'state/appraisal_store.dart';
import 'theme/glass_theme.dart';
import 'widgets/android_update_dialog.dart';
import 'widgets/glass_widgets.dart';
import 'widgets/user_avatar.dart';
import 'widgets/web_frontend_download_banner.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.publishableKey,
    ).timeout(const Duration(milliseconds: 250));
  } catch (_) {
    // Allow app to launch cleanly in milliseconds even if offline at startup
  }
  runApp(const JcAppraisalApp());
}

class JcAppraisalApp extends StatefulWidget {
  const JcAppraisalApp({
    super.key,
    this.store,
    this.initialNotificationRoute,
  });

  /// Optional injected store for deterministic automated tests.
  final AppraisalStore? store;
  final String? initialNotificationRoute;

  @override
  State<JcAppraisalApp> createState() => _JcAppraisalAppState();
}

class _JcAppraisalAppState extends State<JcAppraisalApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();
  late final AppraisalStore _store;
  StreamSubscription<({String message, bool isError})>? _noticeSub;
  StreamSubscription<String>? _notifTapSub;
  late final bool _ownsStore;
  int _tabIndex = 0;
  AssessmentCategory _activeCategory = AssessmentCategory.nurseryPrimary;
  AllocationSlot? _boundSlot;
  String? _boundTeacherCode;
  AssessmentSubmission? _draftToResume;
  bool _inAdminPanel = false;
  int _adminPanelInitialTab = 0;
  ({String? type, DateTime? date, int nonce})? _adminMissedRequest;
  int _missedRequestNonce = 0;
  int? _assessWeekFilter;
  String? _assessStageTypeFilter;
  String? _assessStageDayFilter;
  bool? _assessOnlyToday;
  int _assessRouteNonce = 0;
  String? _pendingNotificationRoute;
  String? _notifPermissionRequestedUserId;
  UserProfile? _adminAssessOfficer;
  bool _biometricUnlocked = false;
  bool _biometricPrompted = false;
  bool _isAuthenticatingBiometrics = false;
  int _biometricFailedAttempts = 0;
  bool _showBiometricPasswordFallback = false;
  bool _isVerifyingFallbackPassword = false;
  String? _biometricGateError;
  final TextEditingController _fallbackPasswordCtrl = TextEditingController();
  bool _wentToBackground = false;
  bool _webPathRestored = false;
  bool _activeSessionCheckedOnBoot = false;
  bool _showingOngoingPrompt = false;
  bool _showingAndroidUpdateDialog = false;
  Timer? _awayFromAssessTimer;
  String? _onboardPromptedUserId;
  String? _secretQuestionPromptedUserId;

  bool get _isCurrentlyOnAssessScreen =>
      (_store.isAdmin && _adminAssessOfficer != null) ||
      (!_store.isAdmin && !_inAdminPanel && _tabIndex == 1);

  void _syncCurrentWebPath() {
    if (!kIsWeb || !_store.isAuthenticated) return;
    if (_store.isAdmin) {
      if (_inAdminPanel) return; // AdminPanelScreen syncs its own /admin/* tab path
      if (_adminAssessOfficer != null) {
        syncWebPath('/admin/assess/${_adminAssessOfficer!.id}');
        return;
      }
      const adminPaths = [
        '/admin/analysis',
        '/admin/appraisal',
        '/admin/exports',
        '/account',
      ];
      final idx = _tabIndex.clamp(0, adminPaths.length - 1);
      syncWebPath(adminPaths[idx]);
    } else {
      const officerPaths = [
        '/home',
        '/assess',
        '/sheets',
        '/history',
        '/account',
      ];
      final idx = _tabIndex.clamp(0, officerPaths.length - 1);
      syncWebPath(officerPaths[idx]);
    }
  }

  void _tryRestoreInitialWebPath() {
    if (!kIsWeb || _webPathRestored || !_store.isAuthenticated) return;
    _webPathRestored = true;
    final path = getCurrentWebPath().toLowerCase().replaceAll(RegExp(r'/$'), '');
    if (path.isEmpty || path == '/') {
      _syncCurrentWebPath();
      return;
    }
    if (_store.isAdmin) {
      if (path.startsWith('/admin/assess/')) {
        final officerId = path.substring('/admin/assess/'.length).trim();
        final found = _store.allProfiles.cast<UserProfile?>().firstWhere(
              (p) => p?.id == officerId,
              orElse: () => null,
            );
        if (found != null) {
          _adminAssessOfficer = found;
          return;
        }
      }
      const panelMap = <String, int>{
        '/admin/dashboard': 0,
        '/admin': 0,
        '/admin/teachers': 1,
        '/admin/officers': 2,
        '/admin/allocations': 3,
        '/admin/unlocks': 4,
        '/admin/review': 5,
        '/admin/config': 6,
        '/admin/android-app': 7,
      };
      if (panelMap.containsKey(path)) {
        _inAdminPanel = true;
        _adminPanelInitialTab = panelMap[path]!;
        return;
      }
      if (path == '/admin/analysis') _tabIndex = 0;
      else if (path == '/admin/appraisal') _tabIndex = 1;
      else if (path == '/admin/exports') _tabIndex = 2;
      else if (path == '/account') _tabIndex = 3;
    } else {
      if (path == '/home') _tabIndex = 0;
      else if (path == '/assess') _tabIndex = 1;
      else if (path == '/sheets') _tabIndex = 2;
      else if (path == '/history') _tabIndex = 3;
      else if (path == '/account') _tabIndex = 4;
    }
  }

  Future<void> _resumeOngoingAssessment(Map<String, dynamic> snap) async {
    final actingId = ((snap['actingOfficerId'] as String?) ?? '').trim();
    final actingName = ((snap['actingOfficerName'] as String?) ?? '').trim().toLowerCase();
    final allocId = ((snap['allocationId'] as String?) ?? '').trim();
    final staffCode = ((snap['staffCode'] as String?) ?? '').trim().toUpperCase();
    final draftId = ((snap['draftId'] as String?) ?? '').trim();

    final matchedSlot = allocId.isNotEmpty
        ? _store.allocations.cast<AllocationSlot?>().firstWhere(
              (s) => s?.id == allocId,
              orElse: () => null,
            )
        : null;

    final matchedDraft = _store.manualDrafts.cast<AssessmentSubmission?>().firstWhere(
          (d) =>
              d != null &&
              ((draftId.isNotEmpty && d.id == draftId) ||
                  (allocId.isNotEmpty &&
                      d.allocationId == allocId &&
                      staffCode.isNotEmpty &&
                      d.teacherCode.trim().toUpperCase() == staffCode)),
          orElse: () => null,
        );

    if (_store.isAdmin) {
      UserProfile? officer;
      if (actingId.isNotEmpty) {
        officer = _store.allProfiles.cast<UserProfile?>().firstWhere(
              (p) => p?.id == actingId,
              orElse: () => null,
            );
      }
      if (officer == null && actingName.isNotEmpty) {
        officer = _store.allProfiles.cast<UserProfile?>().firstWhere(
              (p) => (p?.fullName ?? '').trim().toLowerCase() == actingName,
              orElse: () => null,
            );
      }
      if (officer == null && matchedSlot != null) {
        officer = _store.allProfiles.cast<UserProfile?>().firstWhere(
              (p) =>
                  ((matchedSlot.officerId ?? '').isNotEmpty &&
                      p?.id == matchedSlot.officerId) ||
                  (p?.fullName ?? '').trim().toLowerCase() ==
                      matchedSlot.officerName.trim().toLowerCase(),
              orElse: () => null,
            );
      }
      if (officer != null && mounted) {
        setState(() {
          _inAdminPanel = false;
          _adminAssessOfficer = officer;
          _boundSlot = matchedSlot;
          _boundTeacherCode = staffCode.isNotEmpty ? staffCode : null;
          _draftToResume = matchedDraft;
          _assessRouteNonce++;
        });
        return;
      }
    }
    if (mounted) {
      setState(() {
        _inAdminPanel = false;
        _boundSlot = matchedSlot;
        _boundTeacherCode = staffCode.isNotEmpty ? staffCode : null;
        _draftToResume = matchedDraft;
        _tabIndex = 1;
        _assessRouteNonce++;
      });
    }
  }

  Future<void> _showContinueAssessmentPrompt(Map<String, dynamic> snap) async {
    if (!mounted || _showingOngoingPrompt || _isCurrentlyOnAssessScreen) return;
    final ctx = _navKey.currentContext;
    if (ctx == null) return;
    _showingOngoingPrompt = true;
    final teacherName = ((snap['teacherName'] as String?) ?? '').trim();
    final code = ((snap['staffCode'] as String?) ?? '').trim().toUpperCase();
    final label = teacherName.isNotEmpty
        ? (code.isNotEmpty && !teacherName.contains(code) ? '$teacherName ($code)' : teacherName)
        : (code.isNotEmpty ? 'Code $code' : 'your current teacher');
    final isCtrl = (snap['isControlRoom'] as bool?) == true;
    try {
      final go = await showDialog<bool>(
        context: ctx,
        builder: (dCtx) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(dCtx),
          title: Row(
            children: [
              Icon(
                isCtrl ? Icons.videocam_rounded : Icons.timer_rounded,
                color: isCtrl ? GlassPalette.amber : GlassPalette.cyan,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Ongoing Assessment',
                  style: TextStyle(
                    color: GlassPalette.inkPrimary(dCtx),
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            'You have an ongoing ${isCtrl ? "Control Room " : ""}assessment for $label. Would you like to continue assessing now?',
            style: TextStyle(
              fontSize: 13.5,
              color: GlassPalette.inkSecondary(dCtx),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(false),
              child: const Text('Later'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.cyan,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: () => Navigator.of(dCtx).pop(true),
              child: const Text(
                'Continue Assessment',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      );
      if (go == true) {
        await _resumeOngoingAssessment(snap);
      }
    } finally {
      _showingOngoingPrompt = false;
    }
  }

  Future<void> _checkOngoingAssessmentOnResume({required bool fromAppResume}) async {
    if (!_store.isAuthenticated) return;
    final snap = await _store.loadActiveAssessmentSession();
    if (snap == null || !mounted) return;
    final snapDate = DateTime.tryParse((snap['date'] as String?) ?? '');
    if (snapDate == null ||
        DateGuardrail.isFutureDate(snapDate) ||
        DateGuardrail.isPastSixAmNextDayCutoff(snapDate)) {
      await _store.saveActiveAssessmentSession(null);
      await DeviceNotificationBridge.cancelScheduledNotification(9105);
      await DeviceNotificationBridge.cancelScheduledNotification(9130);
      await DeviceNotificationBridge.cancelScheduledNotification(9160);
      return;
    }
    if (_isCurrentlyOnAssessScreen) {
      _awayFromAssessTimer?.cancel();
      return;
    }
    final wasInAssess = (snap['inAssessScreen'] as bool?) == true;
    if (!fromAppResume && wasInAssess) {
      // On boot / cold restart while actively assessing: stay right in the assessment session room
      await _resumeOngoingAssessment(snap);
      return;
    }
    if (fromAppResume) {
      // Returned to app from background/lock while not on Assess screen: prompt immediately
      await _showContinueAssessmentPrompt(snap);
      return;
    }
  }

  void _syncAwayFromAssessTimer() {
    if (_isCurrentlyOnAssessScreen) {
      _awayFromAssessTimer?.cancel();
      _awayFromAssessTimer = null;
      return;
    }
    if (_awayFromAssessTimer?.isActive == true) return;
    _awayFromAssessTimer = Timer(const Duration(minutes: 2), () async {
      if (!mounted || _isCurrentlyOnAssessScreen || !_store.isAuthenticated) return;
      final snap = await _store.loadActiveAssessmentSession();
      if (snap == null) return;
      final snapDate = DateTime.tryParse((snap['date'] as String?) ?? '');
      if (snapDate == null ||
          DateGuardrail.isFutureDate(snapDate) ||
          DateGuardrail.isPastSixAmNextDayCutoff(snapDate)) {
        await _store.saveActiveAssessmentSession(null);
        await DeviceNotificationBridge.cancelScheduledNotification(9105);
        await DeviceNotificationBridge.cancelScheduledNotification(9130);
        await DeviceNotificationBridge.cancelScheduledNotification(9160);
        return;
      }
      await _showContinueAssessmentPrompt(snap);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsStore = widget.store == null;
    _store = widget.store ?? AppraisalStore();
    _pendingNotificationRoute = widget.initialNotificationRoute;
    if (!_store.offlineTestMode) {
      _store.initialize();
      AppUpdateService.instance.startMonitoring();
      _initDeviceNotifications();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_checkAndroidRemoteUpdate());
      });
    }
    _notifTapSub = DeviceNotificationBridge.onNotificationTap.listen((route) {
      handleNotificationRoute(route);
    });
    _noticeSub = _store.backgroundNotices.listen((notice) {
      final messenger = _scaffoldMessengerKey.currentState;
      if (messenger == null) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor:
              notice.isError ? GlassPalette.rose : GlassPalette.emerald,
          content: Text(
            notice.message,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    });
  }

  Future<void> _initDeviceNotifications() async {
    final launchRoute = await DeviceNotificationBridge.initialize();
    if (launchRoute != null && launchRoute.isNotEmpty) {
      handleNotificationRoute(launchRoute);
    }
  }

  Future<void> _checkAndroidRemoteUpdate() async {
    if (!AndroidAutoUpdateService.instance.isSupportedAndroid) return;
    if (AndroidAutoUpdateService.instance.hasPendingPermissionInstall) {
      final resumed = await AndroidAutoUpdateService.instance
          .resumePendingInstallIfPermitted();
      if (resumed) return;
    }
    if (_showingAndroidUpdateDialog) return;
    final cfg = await AndroidAutoUpdateService.instance.checkForUpdate();
    if (cfg == null || !mounted) return;
    final dialogCtx = _navKey.currentContext ?? context;
    if (!dialogCtx.mounted) return;
    _showingAndroidUpdateDialog = true;
    try {
      await showAndroidUpdateDialog(dialogCtx, cfg);
    } finally {
      _showingAndroidUpdateDialog = false;
    }
  }

  /// Deep-links tapped OS notifications (Android NotificationManager & Web/PWA)
  /// directly to the exact target Admin or Officer screen.
  void handleNotificationRoute(String rawRoute) {
    final trimmed = rawRoute.trim();
    if (trimmed.isEmpty) return;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return;

    if (!_store.isAuthenticated) {
      _pendingNotificationRoute = trimmed;
      return;
    }

    if (!mounted) return;
    setState(() {
      _pendingNotificationRoute = null;
      if (uri.host == 'admin' && _store.isAdmin) {
        _adminAssessOfficer = null;
        if (uri.path == '/review') {
          _inAdminPanel = true;
          _adminPanelInitialTab = 5;
          _adminMissedRequest = null;
        } else if (uri.path == '/unlocks') {
          _inAdminPanel = true;
          _adminPanelInitialTab = 4;
          _adminMissedRequest = null;
        } else if (uri.path == '/missed') {
          final type = uri.queryParameters['type'];
          final dateStr = uri.queryParameters['date'];
          final parsedDate = dateStr != null ? DateTime.tryParse(dateStr) : null;
          _inAdminPanel = true;
          _adminPanelInitialTab = 0;
          _adminMissedRequest = (
            type: type,
            date: parsedDate,
            nonce: ++_missedRequestNonce,
          );
        } else if (uri.path == '/appraisal') {
          _inAdminPanel = false;
          _tabIndex = 1; // Appraisal tab
        } else if (uri.path == '/assess') {
          unawaited(_store.loadActiveAssessmentSession().then((snap) {
            if (snap != null) _resumeOngoingAssessment(snap);
          }));
        }
      } else if (uri.host == 'officer' && !_store.isAdmin) {
        _inAdminPanel = false;
        _adminAssessOfficer = null;
        if (uri.path == '/assess') {
          final dateStr = uri.queryParameters['date'];
          final cat = (uri.queryParameters['category'] ?? '').toLowerCase();
          final code = uri.queryParameters['code'];
          final parsedDate = dateStr != null ? DateTime.tryParse(dateStr) : null;

          if (cat == 'night') {
            _activeCategory = AssessmentCategory.nightSchool;
          } else if (cat == 'saturday') {
            _activeCategory = AssessmentCategory.saturdaySchool;
          } else if (cat == 'weekday') {
            _activeCategory = AssessmentCategory.nurseryPrimary;
          }

          _boundSlot = null;
          _draftToResume = null;
          _boundTeacherCode =
              (code != null && code.trim().isNotEmpty) ? code.trim().toUpperCase() : null;
          _assessWeekFilter = parsedDate != null
              ? _store.config.weekForDate(parsedDate)
              : null;
          _assessStageTypeFilter = cat == 'night'
              ? 'night'
              : (cat == 'saturday'
                  ? 'saturday'
                  : (cat == 'weekday' ? 'weekdays' : null));
          _assessStageDayFilter =
              parsedDate != null ? DateGuardrail.formatYmd(parsedDate) : null;
          _assessOnlyToday = parsedDate != null
              ? (DateGuardrail.dateOnly(parsedDate) ==
                  DateGuardrail.todayLagos())
              : false;
          _assessRouteNonce++;
          _tabIndex = 1; // Assess tab
        }
      }
    });
  }

  @override
  void dispose() {
    _awayFromAssessTimer?.cancel();
    _noticeSub?.cancel();
    _notifTapSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (!_store.offlineTestMode) {
      AppUpdateService.instance.stopMonitoring();
    }
    if (_ownsStore) {
      _store.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_store.offlineTestMode) return;
    if (state == AppLifecycleState.paused) {
      if (!_isAuthenticatingBiometrics) {
        _wentToBackground = true;
      }
    } else if (state == AppLifecycleState.resumed) {
      AppUpdateService.instance.checkForUpdate();
      unawaited(_checkAndroidRemoteUpdate());
      if (_store.isAuthenticated) {
        unawaited(_store.evaluateNotificationsNow());
        unawaited(_checkOngoingAssessmentOnResume(fromAppResume: true));
      }
      final wasBackgrounded = _wentToBackground;
      _wentToBackground = false;
      if (wasBackgrounded &&
          !_isAuthenticatingBiometrics &&
          _store.isAuthenticated &&
          _store.deviceBiometrics.requiresBiometricUnlockNow()) {
        if (mounted) {
          setState(() {
            _biometricUnlocked = false;
            _biometricPrompted = false;
          });
        }
      }
    }
  }

  Future<void> _triggerBiometricUnlock() async {
    if (_isAuthenticatingBiometrics) return;
    _isAuthenticatingBiometrics = true;
    try {
      bool ok = false;
      if (kIsWeb) {
        final supported = await WebBiometrics.isAvailable();
        if (!supported) {
          await _store.markBiometricUnlockedNow();
          if (mounted) setState(() => _biometricUnlocked = true);
          return;
        }
        ok = await WebBiometrics.authenticate(
          userId: _store.currentUser?.id ?? 'user',
        );
      } else {
        final auth = LocalAuthentication();
        final supported =
            await auth.canCheckBiometrics || await auth.isDeviceSupported();
        if (!supported) {
          await _store.markBiometricUnlockedNow();
          if (mounted) setState(() => _biometricUnlocked = true);
          return;
        }
        ok = await auth.authenticate(
          localizedReason: 'Unlock JC-BEST Appraisal',
          options: const AuthenticationOptions(
            biometricOnly: false,
            stickyAuth: true,
          ),
        );
      }
      if (ok) {
        await _store.markBiometricUnlockedNow();
        if (mounted) {
          setState(() {
            _biometricUnlocked = true;
            _biometricFailedAttempts = 0;
            _showBiometricPasswordFallback = false;
            _biometricGateError = null;
            _fallbackPasswordCtrl.clear();
          });
        }
      } else if (mounted) {
        final nextFails = _biometricFailedAttempts + 1;
        setState(() {
          _biometricFailedAttempts = nextFails;
          if (nextFails >= 2) {
            _showBiometricPasswordFallback = true;
            _biometricGateError =
                'Biometrics failed twice. We recommend unlocking with your password below.';
          } else {
            _biometricGateError = 'Verification cancelled or failed. Try again.';
          }
        });
      }
    } catch (_) {
      if (mounted) {
        final nextFails = _biometricFailedAttempts + 1;
        setState(() {
          _biometricFailedAttempts = nextFails;
          if (nextFails >= 2) {
            _showBiometricPasswordFallback = true;
            _biometricGateError =
                'Biometrics failed twice. We recommend unlocking with your password below.';
          } else {
            _biometricGateError = 'Verification failed. Try again.';
          }
        });
      }
    } finally {
      _isAuthenticatingBiometrics = false;
    }
  }

  Future<void> _unlockWithFallbackPassword() async {
    final pwd = _fallbackPasswordCtrl.text;
    if (pwd.isEmpty || _isVerifyingFallbackPassword) return;
    setState(() {
      _isVerifyingFallbackPassword = true;
      _biometricGateError = null;
    });
    try {
      await _store.verifyCurrentPassword(pwd);
      await _store.markBiometricUnlockedNow();
      if (mounted) {
        setState(() {
          _biometricUnlocked = true;
          _biometricFailedAttempts = 0;
          _showBiometricPasswordFallback = false;
          _biometricGateError = null;
          _fallbackPasswordCtrl.clear();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _biometricGateError = 'Incorrect password. Please try again.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isVerifyingFallbackPassword = false);
      }
    }
  }

  Future<void> _triggerFirstDeviceBiometricOnboarding(String userId) async {
    if (_isAuthenticatingBiometrics) return;
    final navCtx = _navKey.currentContext;
    if (navCtx == null || !navCtx.mounted) return;
    _isAuthenticatingBiometrics = true;
    try {
      final enabled = await showBiometricSetupSheet(
        navCtx,
        _store,
        isFirstLogin: true,
      );
      if (enabled == true && mounted) {
        setState(() => _biometricUnlocked = true);
      }
    } finally {
      _isAuthenticatingBiometrics = false;
    }
  }

  Future<void> _promptSelectOfficerForAssess(BuildContext context) async {
    final officers = _store.allProfiles
        .where((p) => p.isDirectorateOfficer && p.isActive)
        .toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    if (officers.isEmpty) {
      _scaffoldMessengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text('No active Directorate Officers found to assess.'),
        ),
      );
      return;
    }
    final chosen = await showDialog<UserProfile>(
      context: _navKey.currentContext ?? context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GlassPalette.surfaceDialog(ctx),
        title: Text(
          'Select Officer to Assess For',
          style: TextStyle(
            color: GlassPalette.inkPrimary(ctx),
            fontWeight: FontWeight.w800,
            fontSize: 16,
          ),
        ),
        content: SizedBox(
          width: 380,
          height: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Assessments saved here go into the selected officer\'s history and count toward their allocation, tagged "Assessed by Head".',
                style: TextStyle(
                  fontSize: 12,
                  color: GlassPalette.inkSecondary(ctx),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.builder(
                  itemCount: officers.length,
                  itemBuilder: (_, i) {
                    final o = officers[i];
                    return ListTile(
                      dense: true,
                      leading: UserAvatar(
                        user: o,
                        imageUrl: _store.resolvedAvatarUrlFor(o),
                        size: 32,
                      ),
                      title: Text(
                        o.fullName,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: GlassPalette.inkPrimary(ctx),
                        ),
                      ),
                      subtitle: Text(
                        o.dutyMode.label,
                        style: TextStyle(
                          fontSize: 11,
                          color: GlassPalette.inkMuted(ctx),
                        ),
                      ),
                      onTap: () => Navigator.of(ctx).pop(o),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (chosen != null && mounted) {
      setState(() {
        _inAdminPanel = false;
        _adminAssessOfficer = chosen;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _store,
      builder: (context, _) {
        return MaterialApp(
          navigatorKey: _navKey,
          scaffoldMessengerKey: _scaffoldMessengerKey,
          title: 'JC-BEST Appraisal',
          debugShowCheckedModeBanner: false,
          theme: buildLightGlassTheme(),
          darkTheme: buildGlassTheme(),
          themeMode: _store.themeMode,
          builder: (ctx, child) {
            final isLight = Theme.of(ctx).brightness == Brightness.light;
            syncWebThemeColor(isLight: isLight);
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness:
                    isLight ? Brightness.dark : Brightness.light,
                statusBarBrightness:
                    isLight ? Brightness.light : Brightness.dark,
                systemNavigationBarColor: isLight
                    ? GlassPalette.lightBgBottom
                    : GlassPalette.bgDeep,
                systemNavigationBarIconBrightness:
                    isLight ? Brightness.dark : Brightness.light,
              ),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: Builder(
            builder: (context) {
              if (!_store.isAuthenticated) {
            _biometricUnlocked = false;
            _biometricPrompted = false;
            _onboardPromptedUserId = null;
            _secretQuestionPromptedUserId = null;
            _notifPermissionRequestedUserId = null;
            _inAdminPanel = false;
            _adminPanelInitialTab = 0;
            _adminMissedRequest = null;
            _adminAssessOfficer = null;
            _draftToResume = null;
            return GlassBackdrop(
              key: const ValueKey('root_glass_backdrop'),
              child: Scaffold(
                key: const ValueKey('route_sign_in'),
                backgroundColor: Colors.transparent,
                body: SafeArea(
                  child: SignInScreen(store: _store),
                ),
              ),
            );
          }

          final currentUserId = _store.currentUser?.id;
          final needsSecretQuestion = !_store.offlineTestMode &&
              !_store.isLoading &&
              currentUserId != null &&
              !(_store.currentUser?.hasSecretQuestion ?? true);

          final needsBiometricGate = !_store.offlineTestMode &&
              _store.deviceBiometrics.requiresBiometricUnlockNow() &&
              !_biometricUnlocked;

          if (!needsBiometricGate && needsSecretQuestion) {
            return GlassBackdrop(
              key: const ValueKey('root_glass_backdrop'),
              child: SecretQuestionSetupScreen(
                key: const ValueKey('route_secret_setup'),
                store: _store,
              ),
            );
          }

          final needsBiometricOnboarding = !needsBiometricGate &&
              !needsSecretQuestion &&
              !_store.offlineTestMode &&
              !_store.isLoading &&
              currentUserId != null &&
              !_store.deviceBiometrics.onboarded;

          if (needsBiometricOnboarding) {
            return GlassBackdrop(
              key: const ValueKey('root_glass_backdrop'),
              child: BiometricSetupScreen(
                key: const ValueKey('route_biometric_setup'),
                store: _store,
                isFirstLogin: true,
                onDone: () {
                  if (mounted) {
                    setState(() => _biometricUnlocked = true);
                  }
                },
              ),
            );
          }

          if (needsBiometricGate) {
            if (!_biometricPrompted) {
              _biometricPrompted = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _triggerBiometricUnlock();
              });
            }
            return GlassBackdrop(
              key: const ValueKey('root_glass_backdrop'),
              child: Scaffold(
                key: const ValueKey('route_biometric_gate'),
                backgroundColor: Colors.transparent,
                body: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: GlassCard(
                      padding: const EdgeInsets.all(28),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 360),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.fingerprint_rounded,
                              size: 56,
                              color: GlassPalette.accentInk(
                                context,
                                GlassPalette.cyan,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              'Biometric Unlock Required',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.inkPrimary(context),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Verify your identity to access JC-BEST Appraisal.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: GlassPalette.inkMuted(context),
                              ),
                            ),
                            if (_biometricGateError != null) ...[
                              const SizedBox(height: 14),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.redAccent.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: Colors.redAccent.withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Text(
                                  _biometricGateError!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.redAccent,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 18),
                            if (_showBiometricPasswordFallback) ...[
                              TextField(
                                controller: _fallbackPasswordCtrl,
                                obscureText: true,
                                onSubmitted: (_) => _unlockWithFallbackPassword(),
                                decoration: const InputDecoration(
                                  labelText: 'Account Password',
                                  prefixIcon: Icon(Icons.key_rounded),
                                ),
                              ),
                              const SizedBox(height: 14),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  onPressed: _isVerifyingFallbackPassword
                                      ? null
                                      : _unlockWithFallbackPassword,
                                  icon: _isVerifyingFallbackPassword
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.lock_open_rounded),
                                  label: Text(
                                    _isVerifyingFallbackPassword
                                        ? 'Verifying...'
                                        : 'Unlock with Password',
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextButton.icon(
                                onPressed: _triggerBiometricUnlock,
                                icon: const Icon(Icons.fingerprint_rounded, size: 18),
                                label: const Text('Try Biometrics Again'),
                              ),
                            ] else
                              FilledButton.icon(
                                onPressed: _triggerBiometricUnlock,
                                icon: const Icon(Icons.lock_open_rounded),
                                label: const Text('Unlock with Biometrics'),
                              ),
                            const SizedBox(height: 10),
                            TextButton(
                              onPressed: () => _store.signOut(),
                              child: const Text('Sign Out'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

              if (!kIsWeb &&
                  !needsBiometricGate &&
                  !needsSecretQuestion &&
                  !_store.offlineTestMode &&
                  currentUserId != null &&
                  _notifPermissionRequestedUserId != currentUserId) {
                _notifPermissionRequestedUserId = currentUserId;
                WidgetsBinding.instance.addPostFrameCallback((_) async {
                  final granted =
                      await DeviceNotificationBridge.requestPermission();
                  if (granted) {
                    await _store.evaluateNotificationsNow();
                  }
                });
              }

              if (!needsBiometricGate &&
                  _pendingNotificationRoute != null &&
                  _pendingNotificationRoute!.isNotEmpty) {
                final pending = _pendingNotificationRoute!;
                _pendingNotificationRoute = null;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  handleNotificationRoute(pending);
                });
              }

          final isAdmin = _store.isAdmin;
          _tryRestoreInitialWebPath();
          if (!_activeSessionCheckedOnBoot) {
            _activeSessionCheckedOnBoot = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              unawaited(_checkOngoingAssessmentOnResume(fromAppResume: false));
            });
          }
          _syncAwayFromAssessTimer();
          _syncCurrentWebPath();
          if (isAdmin && _inAdminPanel) {
            return GlassBackdrop(
              key: const ValueKey('root_glass_backdrop'),
              child: SafeArea(
                key: const ValueKey('route_admin_panel'),
                bottom: false,
                child: AdminPanelScreen(
                  store: _store,
                  initialTabIndex: _adminPanelInitialTab,
                  missedDetailRequest: _adminMissedRequest,
                  onExitAdminPanel: () => setState(() {
                    _inAdminPanel = false;
                    _adminPanelInitialTab = 0;
                    _adminMissedRequest = null;
                  }),
                ),
              ),
            );
          }
          if (isAdmin && _adminAssessOfficer != null) {
            final officer = _adminAssessOfficer!;
            return GlassBackdrop(
              key: const ValueKey('root_glass_backdrop'),
              child: Scaffold(
                key: ValueKey('route_admin_assess_${officer.id}'),
                backgroundColor: Colors.transparent,
                body: SafeArea(
                  bottom: false,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                        child: GlassCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              GlassPill(
                                label: 'Back',
                                icon: Icons.arrow_back_rounded,
                                color: GlassPalette.cyan,
                                selected: true,
                                fontSize: 11.5,
                                onTap: () =>
                                    setState(() => _adminAssessOfficer = null),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Assess • ${officer.fullName}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: GlassPalette.inkPrimary(context),
                                      ),
                                    ),
                                    Text(
                                      'Assessed by Head • Saves to officer history',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: GlassPalette.accentInk(
                                          context,
                                          GlassPalette.violet,
                                        ),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              GlassPill(
                                label: 'Switch Officer',
                                icon: Icons.swap_horiz_rounded,
                                color: GlassPalette.violet,
                                selected: true,
                                fontSize: 11,
                                onTap: () =>
                                    _promptSelectOfficerForAssess(context),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: AssessScreen(
                          key: ValueKey('admin_assess_${officer.id}_$_assessRouteNonce'),
                          store: _store,
                          initialCategory: _activeCategory,
                          boundSlot: _boundSlot,
                          boundTeacherCode: _boundTeacherCode,
                          draftToResume: _draftToResume,
                          targetOfficer: officer,
                          assessedByAdminName: _store.currentUser?.fullName,
                          onSubmitted: () => setState(() {
                            _boundSlot = null;
                            _boundTeacherCode = null;
                            _draftToResume = null;
                            _adminAssessOfficer = null;
                          }),
                          onSavedDraft: () => setState(() {
                            _boundSlot = null;
                            _boundTeacherCode = null;
                            _draftToResume = null;
                            _adminAssessOfficer = null;
                          }),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          final navItems = isAdmin
              ? const [
                  _NavItem(
                    Icons.analytics_rounded,
                    'Analysis',
                    'EXECUTIVE',
                  ),
                  _NavItem(
                    Icons.leaderboard_rounded,
                    'Appraisal',
                    'EXECUTIVE',
                  ),
                  _NavItem(
                    Icons.file_download_rounded,
                    'Exports',
                    'EXECUTIVE',
                  ),
                  _NavItem(
                    Icons.manage_accounts_rounded,
                    'Account',
                    'USER',
                  ),
                ]
              : const [
                  _NavItem(
                    Icons.dashboard_rounded,
                    'Home',
                    'WORKSPACE',
                  ),
                  _NavItem(
                    Icons.edit_note_rounded,
                    'Assess',
                    'WORKSPACE',
                  ),
                  _NavItem(
                    Icons.table_view_rounded,
                    'Sheets',
                    'WORKSPACE',
                  ),
                  _NavItem(
                    Icons.history_rounded,
                    'History',
                    'WORKSPACE',
                  ),
                  _NavItem(
                    Icons.manage_accounts_rounded,
                    'Account',
                    'USER',
                  ),
                ];

          final safeIndex = _tabIndex.clamp(0, navItems.length - 1);

          return GlassBackdrop(
            key: const ValueKey('root_glass_backdrop'),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isDesktop = constraints.maxWidth >= 1024;
                final pages = isAdmin
                    ? [
                        AdminAnalyticsScreen(
                          store: _store,
                          onOpenAppraisal: (cat) {
                            setState(() {
                              _activeCategory = cat;
                              _tabIndex = 1;
                            });
                          },
                        ),
                        AppraisalScreen(
                          store: _store,
                          initialCategory: _activeCategory,
                        ),
                        AdminExportCenterScreen(store: _store),
                        AccountSettingsScreen(
                          store: _store,
                          onOpenAdminPanel: !isDesktop &&
                                  (_store.currentUser?.isSuperAdmin ?? false)
                              ? () => setState(() => _inAdminPanel = true)
                              : null,
                          onOpenAdminAssess: !isDesktop
                              ? () => _promptSelectOfficerForAssess(context)
                              : null,
                        ),
                      ]
                    : [
                        DirectorateHomeScreen(
                          store: _store,
                          onJumpToAllocations: () => setState(() => _tabIndex = 1),
                          onJumpToAssess: () => setState(() => _tabIndex = 1),
                        ),
                        AssessScreen(
                          key: ValueKey('assess_$_assessRouteNonce'),
                          store: _store,
                          initialCategory: _activeCategory,
                          boundSlot: _boundSlot,
                          boundTeacherCode: _boundTeacherCode,
                          draftToResume: _draftToResume,
                          initialWeekFilter: _assessWeekFilter,
                          initialStageTypeFilter: _assessStageTypeFilter,
                          initialStageDayFilter: _assessStageDayFilter,
                          initialOnlyToday: _assessOnlyToday,
                          onSavedDraft: () {
                            setState(() {
                              _boundSlot = null;
                              _boundTeacherCode = null;
                              _draftToResume = null;
                              _tabIndex = 3; // History
                            });
                          },
                          onSubmitted: () {
                            setState(() {
                              _boundSlot = null;
                              _boundTeacherCode = null;
                              _draftToResume = null;
                              _tabIndex = 3; // History
                            });
                          },
                        ),
                        OfficerSheetsScreen(
                          store: _store,
                          onUploaded: () => setState(() => _tabIndex = 3),
                        ),
                        HistoryScreen(
                          store: _store,
                          onContinueDraft: (draft) {
                            setState(() {
                              _draftToResume = draft;
                              _boundSlot = null;
                              _boundTeacherCode = draft.teacherCode;
                              _activeCategory = draft.category;
                              _tabIndex = 1; // Assess
                            });
                          },
                        ),
                        AccountSettingsScreen(store: _store),
                      ];
                return Scaffold(
                  key: ValueKey('route_workspace_$isAdmin'),
                  backgroundColor: Colors.transparent,
                  extendBody: true,
                  body: SafeArea(
                    bottom: false,
                    child: isDesktop
                        ? Row(
                            children: [
                              _DesktopSidebar(
                                items: navItems,
                                currentIndex: safeIndex,
                                isAdmin: isAdmin,
                                user: _store.currentUser,
                                termTitle: _store.config.termTitle,
                                onTap: (idx) => setState(() => _tabIndex = idx),
                                onOpenAdminPanel:
                                    (_store.currentUser?.isSuperAdmin ?? false)
                                        ? () =>
                                            setState(() => _inAdminPanel = true)
                                        : null,
                                onOpenAdminAssess: isAdmin
                                    ? () =>
                                        _promptSelectOfficerForAssess(context)
                                    : null,
                              ),
                              Expanded(
                                child: Column(
                                  children: [
                                    _DesktopTopBar(
                                      title: navItems[safeIndex].label,
                                      store: _store,
                                      onOpenAccount: () => setState(
                                        () => _tabIndex = navItems.length - 1,
                                      ),
                                      onOpenAdminPanel:
                                          (_store.currentUser?.isSuperAdmin ??
                                                  false)
                                              ? () => setState(
                                                    () => _inAdminPanel = true,
                                                  )
                                              : null,
                                      onOpenAdminAssess: isAdmin
                                          ? () => _promptSelectOfficerForAssess(
                                                context,
                                              )
                                          : null,
                                    ),
                                    const AppUpdateBanner(
                                      margin: EdgeInsets.fromLTRB(
                                        16,
                                        10,
                                        16,
                                        0,
                                      ),
                                    ),
                                    const WebFrontendDownloadBanner(
                                      margin: EdgeInsets.fromLTRB(
                                        16,
                                        10,
                                        16,
                                        0,
                                      ),
                                    ),
                                    Expanded(
                                      child: Center(
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 1240,
                                          ),
                                          child: AnimatedSwitcher(
                                            duration: const Duration(
                                              milliseconds: 280,
                                            ),
                                            transitionBuilder:
                                                buildGlassPageTransition,
                                            child: KeyedSubtree(
                                              key: ValueKey(
                                                '${isAdmin}_$safeIndex',
                                              ),
                                              child: pages[safeIndex],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : Column(
                            children: [
                              const AppUpdateBanner(
                                margin: EdgeInsets.fromLTRB(16, 8, 16, 0),
                              ),
                              const WebFrontendDownloadBanner(
                                margin: EdgeInsets.fromLTRB(16, 8, 16, 0),
                              ),
                              Expanded(
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 280),
                                  transitionBuilder: buildGlassPageTransition,
                                  child: KeyedSubtree(
                                    key: ValueKey('${isAdmin}_$safeIndex'),
                                    child: pages[safeIndex],
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                  bottomNavigationBar: isDesktop
                      ? null
                      : _GlassBottomNav(
                          items: navItems,
                          currentIndex: safeIndex,
                          onTap: (idx) => setState(() => _tabIndex = idx),
                        ),
                );
              },
            ),
          );
        },
          ),
        );
      },
    );
  }
}

class _NavItem {
  const _NavItem(this.icon, this.label, this.section);
  final IconData icon;
  final String label;
  final String section;
}

class _DesktopTopBar extends StatelessWidget {
  const _DesktopTopBar({
    required this.title,
    required this.store,
    required this.onOpenAccount,
    this.onOpenAdminPanel,
    this.onOpenAdminAssess,
  });

  final String title;
  final AppraisalStore store;
  final VoidCallback onOpenAccount;
  final VoidCallback? onOpenAdminPanel;
  final VoidCallback? onOpenAdminAssess;

  @override
  Widget build(BuildContext context) {
    final user = store.currentUser;
    final initial = (user?.fullName.isNotEmpty ?? false)
        ? user!.fullName[0].toUpperCase()
        : 'U';

    final isLight = GlassPalette.isLight(context);
    final cyanAccent = GlassPalette.accentInk(context, GlassPalette.cyan);

    return Container(
      height: 66,
      margin: const EdgeInsets.fromLTRB(6, 14, 16, 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: isLight
            ? GlassPalette.lightRaisedShadows(scale: 0.9)
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: isLight ? 16 : 22,
            sigmaY: isLight ? 16 : 22,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isLight
                    ? [
                        GlassPalette.lightCardTop.withValues(alpha: 0.92),
                        GlassPalette.lightCardBottom.withValues(alpha: 0.88),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.10),
                        Colors.white.withValues(alpha: 0.05),
                      ],
              ),
              border: Border.all(
                color: isLight
                    ? Colors.white.withValues(alpha: 0.92)
                    : GlassPalette.subtleTileBorder(context),
                width: isLight ? 1.25 : 1.0,
              ),
            ),
            child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 18.5,
              fontWeight: FontWeight.w800,
              color: GlassPalette.inkPrimary(context),
            ),
          ),
          const SizedBox(width: 12),
          GlassPill(
            label: store.config.termTitle,
            color: GlassPalette.violet,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            fontSize: 11,
          ),
          const SizedBox(width: 8),
          GlassPill(
            label: 'Wk ${store.effectiveCurrentWeek}',
            color: GlassPalette.cyan,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            fontSize: 11,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GlassPill(
                      label: store.isOnline ? 'Live Sync' : 'Offline Mode',
                      icon: store.isOnline
                          ? Icons.cloud_done_rounded
                          : Icons.cloud_off_rounded,
                      color: store.isOnline
                          ? GlassPalette.emerald
                          : GlassPalette.amber,
                      selected: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      fontSize: 11,
                    ),
                    if (store.queuedSubmissions.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      GlassPill(
                        label: 'Sync ${store.queuedSubmissions.length} Queued',
                        icon: Icons.sync_rounded,
                        color: GlassPalette.amber,
                        selected: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        fontSize: 11,
                        onTap: store.isOnline
                            ? () => store.syncPendingDrafts()
                            : null,
                      ),
                    ],
                    if (onOpenAdminAssess != null) ...[
                      const SizedBox(width: 8),
                      GlassPill(
                        label: 'Assessment',
                        icon: Icons.assignment_turned_in_rounded,
                        color: GlassPalette.cyan,
                        selected: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        fontSize: 11,
                        onTap: onOpenAdminAssess,
                      ),
                    ],
                    if (onOpenAdminPanel != null) ...[
                      const SizedBox(width: 8),
                      GlassPill(
                        label: 'Admin Panel',
                        icon: Icons.admin_panel_settings_rounded,
                        color: GlassPalette.violet,
                        selected: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        fontSize: 11,
                        onTap: onOpenAdminPanel,
                      ),
                    ],
                    const SizedBox(width: 10),
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: onOpenAccount,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          color: cyanAccent.withValues(alpha: isLight ? 0.12 : 0.14),
                          border: Border.all(
                            color: cyanAccent.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            UserAvatar(
                              user: user,
                              imageUrl: store.resolvedAvatarUrlFor(user),
                              size: 26,
                              gradientColors: [cyanAccent, GlassPalette.violet],
                            ),
                            const SizedBox(width: 8),
                            Text(
                              user?.fullName ?? '',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: GlassPalette.inkPrimary(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
        ),
      ),
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.items,
    required this.currentIndex,
    required this.isAdmin,
    required this.user,
    required this.termTitle,
    required this.onTap,
    this.onOpenAdminPanel,
    this.onOpenAdminAssess,
  });

  final List<_NavItem> items;
  final int currentIndex;
  final bool isAdmin;
  final UserProfile? user;
  final String termTitle;
  final ValueChanged<int> onTap;
  final VoidCallback? onOpenAdminPanel;
  final VoidCallback? onOpenAdminAssess;

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    final cyanAccent = GlassPalette.accentInk(context, GlassPalette.cyan);
    final violetAccent = GlassPalette.accentInk(context, GlassPalette.violet);
    String? lastSection;

    return Container(
      width: 256,
      padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
      child: GlassCard(
        borderRadius: 24,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.asset(
                    'web/icons/logo.webp',
                    width: 38,
                    height: 38,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => Icon(
                      Icons.verified_user_rounded,
                      color: cyanAccent,
                      size: 28,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'JC-BEST',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.3,
                          color: cyanAccent,
                        ),
                      ),
                      Text(
                        isAdmin ? 'Executive Portal' : 'Directorate Portal',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.inkPrimary(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Divider(height: 26, color: GlassPalette.dividerColor(context)),
            ...List.generate(items.length, (i) {
              final item = items[i];
              final selected = currentIndex == i;
              final showHeader = item.section != lastSection;
              lastSection = item.section;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showHeader) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                      child: Text(
                        item.section,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                          color: GlassPalette.inkMuted(context),
                        ),
                      ),
                    ),
                  ],
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _DesktopNavTile(
                      icon: item.icon,
                      label: item.label,
                      selected: selected,
                      accent: GlassPalette.cyan,
                      onTap: () => onTap(i),
                    ),
                  ),
                ],
              );
            }),
            if (isAdmin && onOpenAdminPanel != null) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                child: Text(
                  'ADMINISTRATION',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1,
                    color: GlassPalette.inkMuted(context),
                  ),
                ),
              ),
              if (onOpenAdminAssess != null) ...[
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: onOpenAdminAssess,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: cyanAccent.withValues(alpha: isLight ? 0.12 : 0.16),
                      border: Border.all(
                        color: cyanAccent.withValues(alpha: 0.42),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.assignment_turned_in_rounded,
                          size: 19,
                          color: cyanAccent,
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            'Assessment',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                        ),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 15,
                          color: cyanAccent,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onOpenAdminPanel,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: violetAccent.withValues(alpha: isLight ? 0.12 : 0.18),
                    border: Border.all(
                      color: violetAccent.withValues(alpha: 0.42),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.admin_panel_settings_rounded,
                        size: 19,
                        color: violetAccent,
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Text(
                          'Admin Panel',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                      ),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 15,
                        color: cyanAccent,
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const Spacer(),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: GlassPalette.subtleTileBg(context),
                border: Border.all(
                  color: GlassPalette.subtleTileBorder(context),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user?.fullName ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: GlassPalette.inkPrimary(context),
                    ),
                  ),
                  Text(
                    user?.role.label ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: GlassPalette.inkMuted(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GlassBottomNav extends StatelessWidget {
  const _GlassBottomNav({
    required this.items,
    required this.currentIndex,
    required this.onTap,
  });

  final List<_NavItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    final cyanAccent = GlassPalette.accentInk(context, GlassPalette.cyan);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: Container(
        height: 66,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(32),
          boxShadow: isLight
              ? GlassPalette.lightRaisedShadows(scale: 1.0)
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.42),
                    blurRadius: 28,
                    offset: const Offset(0, 12),
                  ),
                ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: isLight ? 18 : 28,
              sigmaY: isLight ? 18 : 28,
            ),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(32),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isLight
                      ? [
                          GlassPalette.lightCardTop.withValues(alpha: 0.92),
                          GlassPalette.lightCardBottom.withValues(alpha: 0.88),
                        ]
                      : [
                          Colors.white.withValues(alpha: 0.18),
                          Colors.white.withValues(alpha: 0.07),
                        ],
                ),
                border: Border.all(
                  color: isLight
                      ? Colors.white.withValues(alpha: 0.92)
                      : Colors.white.withValues(alpha: 0.30),
                  width: 1.25,
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: List.generate(items.length, (i) {
                  final selected = currentIndex == i;
                  final item = items[i];
                  return Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onTap(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        margin: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          gradient: selected
                              ? LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: isLight
                                      ? [
                                          Color.alphaBlend(
                                            GlassPalette.cyan
                                                .withValues(alpha: 0.22),
                                            GlassPalette.lightCardTop,
                                          ),
                                          Color.alphaBlend(
                                            GlassPalette.cyan
                                                .withValues(alpha: 0.10),
                                            GlassPalette.lightCardBottom,
                                          ),
                                        ]
                                      : [
                                          cyanAccent.withValues(alpha: 0.34),
                                          cyanAccent.withValues(alpha: 0.14),
                                        ],
                                )
                              : null,
                          border: selected
                              ? Border.all(
                                  color: isLight
                                      ? cyanAccent.withValues(alpha: 0.55)
                                      : Colors.white.withValues(alpha: 0.45),
                                  width: 1.15,
                                )
                              : null,
                          boxShadow: selected
                              ? [
                                  BoxShadow(
                                    color: GlassPalette.cyan.withValues(
                                      alpha: isLight ? 0.22 : 0.25,
                                    ),
                                    blurRadius: 12,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            AnimatedScale(
                              scale: selected ? 1.12 : 1.0,
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOutBack,
                              child: Icon(
                                item.icon,
                                size: 20,
                                color: selected
                                    ? cyanAccent
                                    : GlassPalette.inkMuted(context),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: selected
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: selected
                                    ? (isLight
                                        ? cyanAccent
                                        : GlassPalette.inkPrimary(context))
                                    : GlassPalette.inkMuted(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopNavTile extends StatefulWidget {
  const _DesktopNavTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  State<_DesktopNavTile> createState() => _DesktopNavTileState();
}

class _DesktopNavTileState extends State<_DesktopNavTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    final accentInk = GlassPalette.accentInk(context, widget.accent);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 190),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            gradient: widget.selected
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isLight
                        ? [
                            Color.alphaBlend(
                              widget.accent.withValues(alpha: 0.18),
                              GlassPalette.lightCardTop,
                            ),
                            Color.alphaBlend(
                              widget.accent.withValues(alpha: 0.08),
                              GlassPalette.lightCardBottom,
                            ),
                          ]
                        : [
                            accentInk.withValues(alpha: 0.24),
                            accentInk.withValues(alpha: 0.12),
                          ],
                  )
                : null,
            color: !widget.selected && _hovered
                ? (isLight
                    ? Colors.white.withValues(alpha: 0.65)
                    : Colors.white.withValues(alpha: 0.06))
                : null,
            border: widget.selected
                ? Border.all(
                    color: accentInk.withValues(alpha: isLight ? 0.50 : 0.45),
                    width: 1.2,
                  )
                : Border.all(
                    color: _hovered && isLight
                        ? Colors.white.withValues(alpha: 0.85)
                        : Colors.transparent,
                  ),
            boxShadow: widget.selected && isLight
                ? [
                    const BoxShadow(
                      color: GlassPalette.lightShadowLight,
                      blurRadius: 6,
                      offset: Offset(-2, -2),
                    ),
                    BoxShadow(
                      color: GlassPalette.lightShadowDark.withValues(alpha: 0.55),
                      blurRadius: 8,
                      offset: const Offset(2, 3),
                    ),
                    BoxShadow(
                      color: widget.accent.withValues(alpha: 0.16),
                      blurRadius: 10,
                      spreadRadius: -2,
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: widget.selected ? 3.5 : 0,
                height: widget.selected ? 18 : 0,
                margin: EdgeInsets.only(right: widget.selected ? 8 : 0),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: accentInk,
                  boxShadow: [
                    BoxShadow(
                      color: widget.accent.withValues(alpha: 0.55),
                      blurRadius: 6,
                    ),
                  ],
                ),
              ),
              Icon(
                widget.icon,
                size: 19,
                color: widget.selected || _hovered
                    ? accentInk
                    : GlassPalette.inkMuted(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight:
                        widget.selected ? FontWeight.w800 : FontWeight.w600,
                    color: widget.selected
                        ? (isLight
                            ? accentInk
                            : GlassPalette.inkPrimary(context))
                        : GlassPalette.inkSecondary(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
