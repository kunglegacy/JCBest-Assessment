import 'dart:ui';
import 'package:flutter/material.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';
import 'admin_allocations_screen.dart';
import 'admin_officers_screen.dart';
import 'admin_overview_screen.dart';
import 'admin_teachers_screen.dart';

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
  });

  final AppraisalStore store;
  final VoidCallback onExitAdminPanel;

  @override
  State<AdminPanelScreen> createState() => _AdminPanelScreenState();
}

class _AdminPanelScreenState extends State<AdminPanelScreen> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    const tabs = [
      (Icons.dashboard_rounded, 'Overview'),
      (Icons.badge_rounded, 'Teachers'),
      (Icons.groups_rounded, 'Officers'),
      (Icons.calendar_month_rounded, 'Allocations'),
    ];

    final pages = [
      AdminOverviewScreen(store: store),
      AdminTeachersScreen(store: store),
      AdminOfficersScreen(store: store),
      AdminAllocationsScreen(store: store),
    ];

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
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'JC-BEST',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.3,
                                  color: GlassPalette.cyan,
                                ),
                              ),
                              Text(
                                'Admin Panel',
                                style: TextStyle(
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
                    ...List.generate(tabs.length, (i) {
                      final (icon, label) = tabs[i];
                      final selected = _tabIndex == i;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => setState(() => _tabIndex = i),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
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
                                      color: GlassPalette.cyan
                                          .withValues(alpha: 0.45),
                                    )
                                  : null,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  icon,
                                  size: 19,
                                  color: selected
                                      ? GlassPalette.cyan
                                      : GlassPalette.textMuted,
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Text(
                                    label,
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
                          tabs[_tabIndex].$2,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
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
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1240),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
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
                      'Admin • ${tabs[_tabIndex].$2}',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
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
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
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
                children: List.generate(tabs.length, (i) {
                  final (icon, label) = tabs[i];
                  final selected = _tabIndex == i;
                  return Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _tabIndex = i),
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
                                )
                              : null,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              icon,
                              size: 20,
                              color: selected
                                  ? GlassPalette.cyan
                                  : GlassPalette.textMuted,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              label,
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
      ),
    );
  }
}
