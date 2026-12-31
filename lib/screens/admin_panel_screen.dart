import 'dart:ui';
import 'package:flutter/material.dart';
import '../services/web_url_router.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/web_frontend_download_banner.dart';
import 'admin_allocations_screen.dart';
import 'admin_config_screen.dart';
import 'admin_excel_unlocks_screen.dart';
import 'admin_officers_screen.dart';
import 'admin_overview_screen.dart';
import 'admin_review_screen.dart';
import 'admin_teachers_screen.dart';
import 'android_app_download_screen.dart';

/// Dedicated Admin Panel with 4 focused screens:
/// 1. Overview (system numbers)
/// 2. Teachers (`public.staff` management + ratios & schedules)
/// 3. Officers (auth users, time filters, duration & 10-param inspection)
/// 4. Allocations (9-week schedule & term rollover)
///
/// Wrapped in a transparent [Scaffold] with unified glass styling and animations
/// matching the main portal (zero yellow underlines).
class AdminPanelScreen extends StatefulWidget {
  const AdminPanelScreen({
    super.key,
    required this.store,
    required this.onExitAdminPanel,
    this.initialTabIndex = 0,
    this.missedDetailRequest,
  });

  final AppraisalStore store;
  final VoidCallback onExitAdminPanel;
  final int initialTabIndex;
  final ({String? type, DateTime? date, int nonce})? missedDetailRequest;

  @override
  State<AdminPanelScreen> createState() => _AdminPanelScreenState();
}

class _AdminPanelScreenState extends State<AdminPanelScreen> {
  late int _tabIndex;
  int? _handledMissedNonce;

  static const List<String> _adminTabPaths = [
    '/admin/dashboard',
    '/admin/teachers',
    '/admin/officers',
    '/admin/allocations',
    '/admin/unlocks',
    '/admin/review',
    '/admin/config',
    '/admin/android-app',
  ];

  void _syncAdminUrl(int idx) {
    if (idx >= 0 && idx < _adminTabPaths.length) {
      syncWebPath(_adminTabPaths[idx]);
    }
  }

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTabIndex.clamp(0, 7);
    _syncAdminUrl(_tabIndex);
    _scheduleMissedDetailIfRequested();
  }

  @override
  void didUpdateWidget(covariant AdminPanelScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTabIndex != oldWidget.initialTabIndex) {
      _tabIndex = widget.initialTabIndex.clamp(0, 7);
      _syncAdminUrl(_tabIndex);
    }
    if (widget.missedDetailRequest?.nonce !=
        oldWidget.missedDetailRequest?.nonce) {
      _scheduleMissedDetailIfRequested();
    }
  }

  void _scheduleMissedDetailIfRequested() {
    final req = widget.missedDetailRequest;
    if (req == null || _handledMissedNonce == req.nonce) return;
    _handledMissedNonce = req.nonce;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _tabIndex = 0);
      showAdminMissedAssessmentsSheet(
        context,
        store: widget.store,
        initialTypeFilter: req.type,
        initialDate: req.date,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final isOwner = store.currentUser?.isOwner == true;
    final tabs = <(IconData, String)>[
      const (Icons.dashboard_rounded, 'Overview'),
      const (Icons.badge_rounded, 'Teachers'),
      const (Icons.groups_rounded, 'Officers'),
      const (Icons.calendar_month_rounded, 'Allocations'),
      const (Icons.lock_open_rounded, 'Unlocks'),
      const (Icons.fact_check_rounded, 'Review'),
      const (Icons.tune_rounded, 'Config'),
      if (isOwner) const (Icons.android_rounded, 'Android App'),
    ];
    final reviewCount = store.pendingReviewCount;

    final pages = <Widget>[
      AdminOverviewScreen(store: store),
      AdminTeachersScreen(store: store),
      AdminOfficersScreen(store: store),
      AdminAllocationsScreen(
        store: store,
        onOpenConfig: () => setState(() => _tabIndex = 6),
      ),
      AdminExcelUnlocksScreen(store: store),
      AdminReviewScreen(store: store),
      AdminConfigScreen(store: store),
      if (isOwner) AdminAndroidAppConfigScreen(store: store),
    ];
    if (_tabIndex >= pages.length) {
      _tabIndex = 0;
    }
    _syncAdminUrl(_tabIndex);

    final isDesktop = MediaQuery.sizeOf(context).width >= 1024;
    final user = store.currentUser;

    if (isDesktop) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Row(
          children: [
            Container(
              width: 256,
              padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
              child: GlassCard(
                borderRadius: 24,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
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
                              Icons.admin_panel_settings_rounded,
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
                              Text(
                                'JC-BEST',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.3,
                                  color: GlassPalette.accentInk(
                                    context,
                                    GlassPalette.cyan,
                                  ),
                                ),
                              ),
                              Text(
                                'Admin Panel',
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
                    ...List.generate(tabs.length, (i) {
                      final (icon, label) = tabs[i];
                      final selected = _tabIndex == i;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: _AdminSidebarTile(
                          icon: icon,
                          label: label,
                          selected: selected,
                          badgeCount: label == 'Review' ? reviewCount : 0,
                          onTap: () => setState(() => _tabIndex = i),
                        ),
                      );
                    }),
                    const Spacer(),
                    GlassPill(
                      label: 'Back to Portal',
                      icon: Icons.arrow_back_rounded,
                      color: GlassPalette.cyan,
                      selected: true,
                      onTap: widget.onExitAdminPanel,
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  Container(
                    height: 66,
                    margin: const EdgeInsets.fromLTRB(6, 14, 16, 0),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: GlassPalette.isLight(context)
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
                          sigmaX: GlassPalette.isLight(context) ? 16 : 22,
                          sigmaY: GlassPalette.isLight(context) ? 16 : 22,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: GlassPalette.isLight(context)
                                  ? [
                                      GlassPalette.lightCardTop
                                          .withValues(alpha: 0.92),
                                      GlassPalette.lightCardBottom
                                          .withValues(alpha: 0.88),
                                    ]
                                  : [
                                      Colors.white.withValues(alpha: 0.10),
                                      Colors.white.withValues(alpha: 0.05),
                                    ],
                            ),
                            border: Border.all(
                              color: GlassPalette.isLight(context)
                                  ? Colors.white.withValues(alpha: 0.92)
                                  : GlassPalette.subtleTileBorder(context),
                              width: GlassPalette.isLight(context) ? 1.25 : 1.0,
                            ),
                          ),
                          child: Row(
                      children: [
                        Text(
                          tabs[_tabIndex].$2,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        const SizedBox(width: 12),
                        GlassPill(
                          label: store.config.termTitle,
                          color: GlassPalette.violet,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          fontSize: 11,
                        ),
                        const SizedBox(width: 8),
                        GlassPill(
                          label: 'Wk ${store.effectiveCurrentWeek}',
                          color: GlassPalette.cyan,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          fontSize: 11,
                        ),
                        const Spacer(),
                        GlassPill(
                          label: store.isOnline ? 'Live Sync' : 'Offline',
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
                        const SizedBox(width: 10),
                        GlassPill(
                          label: user?.fullName ?? 'Admin',
                          icon: Icons.verified_user_rounded,
                          color: GlassPalette.cyan,
                        ),
                      ],
                    ),
                        ),
                      ),
                    ),
                  ),
                  const AppUpdateBanner(
                    margin: EdgeInsets.fromLTRB(16, 10, 16, 0),
                  ),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1240),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 280),
                          transitionBuilder: buildGlassPageTransition,
                          child: KeyedSubtree(
                            key: ValueKey(_tabIndex),
                            child: pages[_tabIndex],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // Mobile & Tablet Unified Glass Layout
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: GlassCard(
              tintColor: GlassPalette.cyan,
              tintAlpha: 0.10,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(
                      'web/icons/logo.webp',
                      width: 28,
                      height: 28,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.admin_panel_settings_rounded,
                        color: GlassPalette.cyan,
                        size: 20,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Admin â€¢ ${tabs[_tabIndex].$2}',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                  ),
                  GlassPill(
                    label: 'Exit',
                    icon: Icons.arrow_back_rounded,
                    color: GlassPalette.cyan,
                    selected: true,
                    fontSize: 11,
                    onTap: widget.onExitAdminPanel,
                  ),
                ],
              ),
            ),
          ),
          const AppUpdateBanner(
            margin: EdgeInsets.fromLTRB(16, 6, 16, 0),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              transitionBuilder: buildGlassPageTransition,
              child: KeyedSubtree(
                key: ValueKey(_tabIndex),
                child: pages[_tabIndex],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        child: Container(
          height: 66,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(32),
            boxShadow: GlassPalette.isLight(context)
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
                sigmaX: GlassPalette.isLight(context) ? 18 : 28,
                sigmaY: GlassPalette.isLight(context) ? 18 : 28,
              ),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(32),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: GlassPalette.isLight(context)
                        ? [
                            GlassPalette.lightCardTop.withValues(alpha: 0.92),
                            GlassPalette.lightCardBottom
                                .withValues(alpha: 0.88),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.18),
                            Colors.white.withValues(alpha: 0.07),
                          ],
                  ),
                  border: Border.all(
                    color: GlassPalette.isLight(context)
                        ? Colors.white.withValues(alpha: 0.92)
                        : Colors.white.withValues(alpha: 0.30),
                    width: 1.25,
                  ),
                ),
                child: Row(
                  children: [
                    for (final idx in const [0, 2, 3])
                      _buildMobileNavItem(
                        context: context,
                        icon: tabs[idx].$1,
                        label: tabs[idx].$2,
                        selected: _tabIndex == idx,
                        badgeCount: 0,
                        onTap: () => setState(() => _tabIndex = idx),
                      ),
                    _buildMobileNavItem(
                      context: context,
                      icon: Icons.more_horiz_rounded,
                      label: 'More',
                      selected: const {1, 4, 5, 6}.contains(_tabIndex),
                      badgeCount: reviewCount,
                      onTap: () => _showMobileMoreSheet(
                        context: context,
                        tabs: tabs,
                        reviewCount: reviewCount,
                      ),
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

  Widget _buildMobileNavItem({
    required BuildContext context,
    required IconData icon,
    required String label,
    required bool selected,
    required int badgeCount,
    required VoidCallback onTap,
  }) {
    final isLight = GlassPalette.isLight(context);
    final cyanAccent = GlassPalette.accentInk(context, GlassPalette.cyan);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: selected
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isLight
                        ? [
                            Color.alphaBlend(
                              GlassPalette.cyan.withValues(alpha: 0.22),
                              GlassPalette.lightCardTop,
                            ),
                            Color.alphaBlend(
                              GlassPalette.cyan.withValues(alpha: 0.10),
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
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(
                      icon,
                      size: 21,
                      color: selected
                          ? cyanAccent
                          : GlassPalette.inkMuted(context),
                    ),
                    if (badgeCount > 0)
                      Positioned(
                        right: -7,
                        top: -4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: GlassPalette.violet,
                          ),
                          child: Text(
                            badgeCount > 99 ? '99+' : '$badgeCount',
                            style: const TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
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
  }

  Future<void> _showMobileMoreSheet({
    required BuildContext context,
    required List<(IconData, String)> tabs,
    required int reviewCount,
  }) async {
    const moreIndices = [1, 4, 5, 6]; // Teachers, Unlocks, Review, Config
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        decoration: BoxDecoration(
          color: GlassPalette.surfaceDialog(ctx),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: GlassPalette.subtleTileBorder(ctx)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: GlassPalette.inkMuted(ctx).withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'More Admin Tools',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: GlassPalette.inkPrimary(ctx),
              ),
            ),
            const SizedBox(height: 10),
            ...moreIndices.map((idx) {
              final (icon, label) = tabs[idx];
              final selected = _tabIndex == idx;
              final badge = label == 'Review' ? reviewCount : 0;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _AdminSidebarTile(
                  icon: icon,
                  label: label,
                  selected: selected,
                  badgeCount: badge,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    setState(() => _tabIndex = idx);
                  },
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class _AdminSidebarTile extends StatefulWidget {
  const _AdminSidebarTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  State<_AdminSidebarTile> createState() => _AdminSidebarTileState();
}

class _AdminSidebarTileState extends State<_AdminSidebarTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    final cyanAccent = GlassPalette.accentInk(context, GlassPalette.cyan);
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
                              GlassPalette.cyan.withValues(alpha: 0.18),
                              GlassPalette.lightCardTop,
                            ),
                            Color.alphaBlend(
                              GlassPalette.cyan.withValues(alpha: 0.08),
                              GlassPalette.lightCardBottom,
                            ),
                          ]
                        : [
                            cyanAccent.withValues(alpha: 0.24),
                            cyanAccent.withValues(alpha: 0.12),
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
                    color: cyanAccent.withValues(alpha: isLight ? 0.50 : 0.45),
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
                      color: GlassPalette.cyan.withValues(alpha: 0.16),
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
                  color: cyanAccent,
                  boxShadow: [
                    BoxShadow(
                      color: GlassPalette.cyan.withValues(alpha: 0.55),
                      blurRadius: 6,
                    ),
                  ],
                ),
              ),
              Icon(
                widget.icon,
                size: 19,
                color: widget.selected || _hovered
                    ? cyanAccent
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
                            ? cyanAccent
                            : GlassPalette.inkPrimary(context))
                        : GlassPalette.inkSecondary(context),
                  ),
                ),
              ),
              if (widget.badgeCount > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: GlassPalette.violet.withValues(alpha: 0.25),
                    border: Border.all(
                      color: GlassPalette.violet.withValues(alpha: 0.6),
                    ),
                  ),
                  child: Text(
                    '${widget.badgeCount}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.accentInk(
                        context,
                        GlassPalette.violet,
                      ),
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
