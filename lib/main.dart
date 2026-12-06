import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'config/supabase_config.dart';
import 'models/assessment_models.dart';
import 'models/phase2_models.dart';
import 'screens/account_settings_screen.dart';
import 'screens/admin_analytics_screen.dart';
import 'screens/admin_panel_screen.dart';
import 'screens/appraisal_screen.dart';
import 'screens/assess_screen.dart';
import 'screens/directorate_home_screen.dart';
import 'screens/history_screen.dart';
import 'screens/officer_sheets_screen.dart';
import 'screens/sign_in_screen.dart';
import 'services/web_biometrics.dart';
import 'state/appraisal_store.dart';
import 'theme/glass_theme.dart';
import 'widgets/auth_security_widgets.dart';
import 'widgets/glass_widgets.dart';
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
  const JcAppraisalApp({super.key, this.store});

  /// Optional injected store for deterministic automated tests.
  final AppraisalStore? store;

  @override
  State<JcAppraisalApp> createState() => _JcAppraisalAppState();
}

class _JcAppraisalAppState extends State<JcAppraisalApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  late final AppraisalStore _store;
  late final bool _ownsStore;
  int _tabIndex = 0;
  AssessmentCategory _activeCategory = AssessmentCategory.nurseryPrimary;
  AllocationSlot? _boundSlot;
  String? _boundTeacherCode;
  AssessmentSubmission? _draftToResume;
  bool _inAdminPanel = false;
  bool _biometricUnlocked = false;
  bool _biometricPrompted = false;
  bool _isAuthenticatingBiometrics = false;
  bool _wentToBackground = false;
  String? _onboardPromptedUserId;
  String? _secretQuestionPromptedUserId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsStore = widget.store == null;
    _store = widget.store ?? AppraisalStore();
    if (!_store.offlineTestMode) {
      _store.initialize();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
        if (mounted) setState(() => _biometricUnlocked = true);
      }
    } catch (_) {
      // Allow retry via button
    } finally {
      _isAuthenticatingBiometrics = false;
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

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navKey,
      title: 'JC-BEST Appraisal',
      debugShowCheckedModeBanner: false,
      theme: buildGlassTheme(),
      home: AnimatedBuilder(
        animation: _store,
        builder: (context, _) {
          if (!_store.isAuthenticated) {
            _biometricUnlocked = false;
            _biometricPrompted = false;
            _onboardPromptedUserId = null;
            _secretQuestionPromptedUserId = null;
            _inAdminPanel = false;
            _draftToResume = null;
            return GlassBackdrop(
              child: Scaffold(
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

          if (!needsBiometricGate &&
              needsSecretQuestion &&
              _secretQuestionPromptedUserId != currentUserId) {
            _secretQuestionPromptedUserId = currentUserId;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final navCtx = _navKey.currentContext;
              if (mounted &&
                  navCtx != null &&
                  navCtx.mounted &&
                  _store.isAuthenticated &&
                  !(_store.currentUser?.hasSecretQuestion ?? true)) {
                showSecretQuestionSetupDialog(navCtx, _store);
              }
            });
          }

          if (!needsBiometricGate &&
              !needsSecretQuestion &&
              !_store.offlineTestMode &&
              !_store.isLoading &&
              currentUserId != null &&
              !_store.deviceBiometrics.onboarded &&
              _onboardPromptedUserId != currentUserId) {
            _onboardPromptedUserId = currentUserId;
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (kIsWeb && !(await WebBiometrics.isAvailable())) return;
              if (mounted &&
                  _store.isAuthenticated &&
                  !_store.deviceBiometrics.onboarded) {
                _triggerFirstDeviceBiometricOnboarding(currentUserId);
              }
            });
          }

          if (needsBiometricGate) {
            if (!_biometricPrompted) {
              _biometricPrompted = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _triggerBiometricUnlock();
              });
            }
            return GlassBackdrop(
              child: Scaffold(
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
                            const Icon(
                              Icons.fingerprint_rounded,
                              size: 56,
                              color: GlassPalette.cyan,
                            ),
                            const SizedBox(height: 14),
                            const Text(
                              'Biometric Unlock Required',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Verify your identity to access JC-BEST Appraisal.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: GlassPalette.textMuted,
                              ),
                            ),
                            const SizedBox(height: 20),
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

          final isAdmin = _store.isAdmin;
          if (isAdmin && _inAdminPanel) {
            return GlassBackdrop(
              child: SafeArea(
                bottom: false,
                child: AdminPanelScreen(
                  store: _store,
                  onExitAdminPanel: () => setState(() => _inAdminPanel = false),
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

          return LayoutBuilder(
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
                      AccountSettingsScreen(
                        store: _store,
                        onOpenAdminPanel: !isDesktop
                            ? () => setState(() => _inAdminPanel = true)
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
                        store: _store,
                        initialCategory: _activeCategory,
                        boundSlot: _boundSlot,
                        boundTeacherCode: _boundTeacherCode,
                        draftToResume: _draftToResume,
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
              return GlassBackdrop(
                child: Scaffold(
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
                                onOpenAdminPanel: isAdmin
                                    ? () => setState(() => _inAdminPanel = true)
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
                                      onOpenAdminPanel: isAdmin
                                          ? () =>
                                              setState(() => _inAdminPanel = true)
                                          : null,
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
                                              milliseconds: 220,
                                            ),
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
                              const WebFrontendDownloadBanner(
                                margin: EdgeInsets.fromLTRB(16, 8, 16, 0),
                              ),
                              Expanded(
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 220),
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
                ),
              );
            },
          );
        },
      ),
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
  });

  final String title;
  final AppraisalStore store;
  final VoidCallback onOpenAccount;
  final VoidCallback? onOpenAdminPanel;

  @override
  Widget build(BuildContext context) {
    final user = store.currentUser;
    final initial = (user?.fullName.isNotEmpty ?? false)
        ? user!.fullName[0].toUpperCase()
        : 'U';

    return Container(
      height: 66,
      margin: const EdgeInsets.fromLTRB(6, 14, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          colors: [
            Colors.white.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.05),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.15),
        ),
      ),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 18.5,
              fontWeight: FontWeight.w800,
              color: Colors.white,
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
                          color: GlassPalette.cyan.withValues(alpha: 0.14),
                          border: Border.all(
                            color: GlassPalette.cyan.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircleAvatar(
                              radius: 13,
                              backgroundColor: GlassPalette.cyan,
                              child: Text(
                                initial,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: GlassPalette.bgDeep,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              user?.fullName ?? '',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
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
  });

  final List<_NavItem> items;
  final int currentIndex;
  final bool isAdmin;
  final UserProfile? user;
  final String termTitle;
  final ValueChanged<int> onTap;
  final VoidCallback? onOpenAdminPanel;

  @override
  Widget build(BuildContext context) {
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
                    errorBuilder: (_, __, ___) => const Icon(
                      Icons.verified_user_rounded,
                      color: GlassPalette.cyan,
                      size: 28,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'JC-BEST',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.3,
                          color: GlassPalette.cyan,
                        ),
                      ),
                      Text(
                        isAdmin ? 'Executive Portal' : 'Directorate Portal',
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 26, color: Colors.white12),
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
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                          color: GlassPalette.textMuted,
                        ),
                      ),
                    ),
                  ],
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => onTap(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          color: selected
                              ? GlassPalette.cyan.withValues(alpha: 0.20)
                              : Colors.transparent,
                          border: selected
                              ? Border.all(
                                  color: GlassPalette.cyan.withValues(alpha: 0.45),
                                )
                              : null,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              item.icon,
                              size: 19,
                              color: selected
                                  ? GlassPalette.cyan
                                  : GlassPalette.textMuted,
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Text(
                                item.label,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: selected
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                  color: selected
                                      ? Colors.white
                                      : GlassPalette.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }),
            if (isAdmin && onOpenAdminPanel != null) ...[
              const SizedBox(height: 8),
              const Padding(
                padding: EdgeInsets.fromLTRB(8, 4, 8, 6),
                child: Text(
                  'ADMINISTRATION',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1,
                    color: GlassPalette.textMuted,
                  ),
                ),
              ),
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
                    color: GlassPalette.violet.withValues(alpha: 0.18),
                    border: Border.all(
                      color: GlassPalette.violet.withValues(alpha: 0.45),
                    ),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.admin_panel_settings_rounded,
                        size: 19,
                        color: GlassPalette.violet,
                      ),
                      SizedBox(width: 11),
                      Expanded(
                        child: Text(
                          'Admin Panel',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 15,
                        color: GlassPalette.cyan,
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
                color: Colors.white.withValues(alpha: 0.05),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.12),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user?.fullName ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    user?.role.label ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: GlassPalette.textMuted,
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(30),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            height: 64,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(30),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: 0.18),
                  Colors.white.withValues(alpha: 0.07),
                ],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.30),
                width: 1.15,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.40),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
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
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutBack,
                      margin: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        gradient: selected
                            ? LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  GlassPalette.cyan.withValues(alpha: 0.34),
                                  GlassPalette.cyan.withValues(alpha: 0.14),
                                ],
                              )
                            : null,
                        border: selected
                            ? Border.all(
                                color: Colors.white.withValues(alpha: 0.45),
                                width: 1.0,
                              )
                            : null,
                        boxShadow: selected
                            ? [
                                BoxShadow(
                                  color: GlassPalette.cyan.withValues(alpha: 0.25),
                                  blurRadius: 12,
                                ),
                              ]
                            : null,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            item.icon,
                            size: 20,
                            color: selected
                                ? GlassPalette.cyan
                                : GlassPalette.textMuted,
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
                                  : FontWeight.w500,
                              color: selected
                                  ? Colors.white
                                  : GlassPalette.textMuted,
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
    );
  }
}
