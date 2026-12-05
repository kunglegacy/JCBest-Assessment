import 'dart:ui';
import 'package:flutter/material.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';
import 'account_settings_screen.dart';
import 'admin_allocations_screen.dart';
import 'admin_analytics_screen.dart';
import 'admin_officers_screen.dart';
import 'admin_overview_screen.dart';
import 'admin_teachers_screen.dart';

/// Dedicated Admin Panel with its own isolated workspace and 6 screens:
/// 1. Overview (pure summary numbers)
/// 2. Teachers (`public.staff` management + avg + 15/26 allocation schedule)
/// 3. Officers (user management + daily 3/5 sheets + duration + 10-param drill-down)
/// 4. Analysis (Top 10 high, Lowest teachers, Top 5 by dept, parameter strengths, timing)
/// 5. Allocations (9-week schedule + term rollover)
/// 6. Account (Admin settings + Exit Admin Panel)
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
      (Icons.analytics_rounded, 'Analysis'),
      (Icons.calendar_month_rounded, 'Allocations'),
      (Icons.manage_accounts_rounded, 'Account'),
    ];

    final pages = [
      AdminOverviewScreen(store: store),
      AdminTeachersScreen(store: store),
      AdminOfficersScreen(store: store),
      AdminAnalyticsScreen(
        store: store,
        onOpenAppraisal: (_) => setState(() => _tabIndex = 0),
      ),
      AdminAllocationsScreen(store: store),
      AccountSettingsScreen(
        store: store,
        onExitAdminPanel: widget.onExitAdminPanel,
      ),
    ];

    final isDesktop = MediaQuery.sizeOf(context).width >= 1024;

    if (isDesktop) {
      return Row(
        children: [
          Container(
            width: 248,
            padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
            child: GlassCard(
              borderRadius: 24,
              tintColor: GlassPalette.violet,
              tintAlpha: 0.10,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(11),
                          gradient: const LinearGradient(
                            colors: [GlassPalette.violet, GlassPalette.cyan],
                          ),
                        ),
                        child: const Icon(
                          Icons.admin_panel_settings_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Admin Panel',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 24, color: Colors.white12),
                  ...List.generate(tabs.length, (i) {
                    final (icon, label) = tabs[i];
                    final selected = _tabIndex == i;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => setState(() => _tabIndex = i),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: selected
                                ? GlassPalette.violet.withValues(alpha: 0.24)
                                : Colors.transparent,
                            border: selected
                                ? Border.all(
                                    color:
                                        GlassPalette.violet.withValues(alpha: 0.5),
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
                    label: 'Exit Admin Panel',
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
                  height: 58,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.04),
                    border: Border(
                      bottom: BorderSide(
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(
                        'Admin Panel • ${tabs[_tabIndex].$2}',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const Spacer(),
                      GlassPill(
                        label: store.config.termTitle,
                        color: GlassPalette.violet,
                        fontSize: 11,
                      ),
                      const SizedBox(width: 10),
                      GlassPill(
                        label: 'Back to Portal',
                        icon: Icons.exit_to_app_rounded,
                        color: GlassPalette.cyan,
                        selected: true,
                        fontSize: 11,
                        onTap: widget.onExitAdminPanel,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1240),
                      child: IndexedStack(
                        index: _tabIndex,
                        children: pages,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    // Mobile & Tablet Admin Panel Layout
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: GlassCard(
              tintColor: GlassPalette.violet,
              tintAlpha: 0.12,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(
                    Icons.admin_panel_settings_rounded,
                    color: GlassPalette.violet,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Admin • ${tabs[_tabIndex].$2}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  GlassPill(
                    label: 'Exit',
                    icon: Icons.close_rounded,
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
            child: IndexedStack(
              index: _tabIndex,
              children: pages,
            ),
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              height: 60,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                color: Colors.white.withValues(alpha: 0.10),
                border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
              ),
              child: Row(
                children: List.generate(tabs.length, (i) {
                  final (icon, label) = tabs[i];
                  final selected = _tabIndex == i;
                  return Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _tabIndex = i),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            icon,
                            size: 19,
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
                              fontSize: 9.5,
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
