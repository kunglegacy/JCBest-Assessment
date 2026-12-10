import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Directorate Officer Front-Facing Personal Analytics Dashboard.
/// Strictly shows this officer's own Top 5 Highest-Scoring Teachers,
/// Top 4 Lowest-Scoring Teachers, personal counts, and Recent Assessments.
class DirectorateHomeScreen extends StatelessWidget {
  const DirectorateHomeScreen({
    super.key,
    required this.store,
    required this.onJumpToAllocations,
    required this.onJumpToAssess,
  });

  final AppraisalStore store;
  final VoidCallback onJumpToAllocations;
  final VoidCallback onJumpToAssess;

  @override
  Widget build(BuildContext context) {
    final personal = store.computeDirectoratePersonalAnalytics();
    final user = store.currentUser;
    final isWide = MediaQuery.sizeOf(context).width >= 900;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 110),
      children: [
        // Compact Officer Welcome Bar (clean, no My Codes / Assess buttons)
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.10,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'web/icons/logo.webp',
                  width: 40,
                  height: 40,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.verified_user_rounded,
                    color: GlassPalette.cyan,
                    size: 28,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      store.config.termTitle,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.cyan,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Welcome, ${user?.fullName ?? 'Directorate Officer'}',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Sync Banner if Type 1 offline submissions are queued
        if (store.queuedSubmissions.isNotEmpty) ...[
          GlassCard(
            tintColor: GlassPalette.amber,
            tintAlpha: 0.14,
            borderColor: GlassPalette.amber.withValues(alpha: 0.45),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(
                  Icons.sync_problem_rounded,
                  color: GlassPalette.accentInk(context, GlassPalette.amber),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${store.queuedSubmissions.length} queued offline (auto-uploads when online).',
                    style: TextStyle(
                      fontSize: 12,
                      color: GlassPalette.inkPrimary(context),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GlassPalette.emerald,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: store.isOnline && !store.isSyncing
                      ? () => store.syncPendingDrafts()
                      : null,
                  child: Text(store.isSyncing ? 'Syncing...' : 'Sync'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Compact 4-Metric Strip (2x2 on mobile, 4x1 on desktop)
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: isWide ? 2.3 : 2.15,
          children: [
            _MiniStat(
              label: 'Done Today',
              value: '${personal.completedToday}',
              icon: Icons.today_rounded,
              color: GlassPalette.cyan,
            ),
            _MiniStat(
              label: 'This Week',
              value: '${personal.completedThisWeek}',
              icon: Icons.date_range_rounded,
              color: GlassPalette.violet,
            ),
            _MiniStat(
              label: 'Total Assessed',
              value: '${personal.completedTotal}',
              icon: Icons.fact_check_rounded,
              color: GlassPalette.emerald,
            ),
            _MiniStat(
              label: 'Offline Drafts',
              value: '${personal.offlineDraftsCount}',
              icon: Icons.save_as_rounded,
              color: GlassPalette.amber,
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Personal Rankings: Top 5 Highest & Top 4 Lowest
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _buildRankedCard(
                  context: context,
                  title: 'My Top 5 Highest-Scoring Teachers',
                  icon: Icons.trending_up_rounded,
                  accent: GlassPalette.emerald,
                  items: personal.top5Highest,
                  emptyText:
                      'Your top 5 highest-scoring teachers will appear here as you submit assessments.',
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _buildRankedCard(
                  context: context,
                  title: 'My Top 4 Lowest-Scoring Teachers',
                  icon: Icons.trending_down_rounded,
                  accent: GlassPalette.rose,
                  items: personal.top4Lowest,
                  emptyText:
                      'Teachers needing support (your 4 lowest scores) will appear here.',
                ),
              ),
            ],
          )
        else ...[
          _buildRankedCard(
            context: context,
            title: 'My Top 5 Highest-Scoring Teachers',
            icon: Icons.trending_up_rounded,
            accent: GlassPalette.emerald,
            items: personal.top5Highest,
            emptyText:
                'Your top 5 highest-scoring teachers will appear here as you submit assessments.',
          ),
          const SizedBox(height: 12),
          _buildRankedCard(
            context: context,
            title: 'My Top 4 Lowest-Scoring Teachers',
            icon: Icons.trending_down_rounded,
            accent: GlassPalette.rose,
            items: personal.top4Lowest,
            emptyText:
                'Teachers needing support (your 4 lowest scores) will appear here.',
          ),
        ],
        const SizedBox(height: 14),

        // Recent Assessments (Renamed cleanly)
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Recent Assessments',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: GlassPalette.inkPrimary(context),
                ),
              ),
              const SizedBox(height: 10),
              if (personal.recentAssessments.isEmpty)
                Text(
                  'No assessments recorded yet.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: GlassPalette.inkMuted(context),
                  ),
                )
              else
                ...personal.recentAssessments.map((sub) {
                  final name = sub.matchedTeacherName.isNotEmpty
                      ? sub.matchedTeacherName
                      : sub.enteredTeacherName;
                  final projected = ScoringEngine.projectSingleSubmission(
                    submission: sub,
                    config: store.config,
                  );
                  final total = projected.fold<double>(0.0, (a, b) => a + b);
                  final subtitleParts = <String>[
                    if (sub.teacherCode.trim().isNotEmpty) sub.teacherCode.trim(),
                    'Wk ${sub.weekNumber}',
                    if (sub.formattedDuration != '—') sub.formattedDuration,
                  ];
                  final statusColor = GlassPalette.accentInk(
                    context,
                    sub.isAbsent ? GlassPalette.rose : GlassPalette.emerald,
                  );
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(
                          sub.isAbsent
                              ? Icons.person_off_rounded
                              : Icons.check_circle_outline_rounded,
                          color: statusColor,
                          size: 18,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                name,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: GlassPalette.inkPrimary(context),
                                  height: 1.3,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitleParts.join(' • '),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: GlassPalette.inkMuted(context),
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          sub.isAbsent ? 'ABSENT' : total.toStringAsFixed(2),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: statusColor,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRankedCard({
    required BuildContext context,
    required String title,
    required IconData icon,
    required Color accent,
    required List<TeacherAppraisalResult> items,
    required String emptyText,
  }) {
    final accentInk = GlassPalette.accentInk(context, accent);
    return GlassCard(
      tintColor: accent,
      tintAlpha: 0.08,
      borderColor: accent.withValues(alpha: 0.28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: accentInk, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: GlassPalette.inkPrimary(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (items.isEmpty)
            Text(
              emptyText,
              style: TextStyle(
                fontSize: 12.5,
                color: GlassPalette.inkMuted(context),
              ),
            )
          else
            ...List.generate(items.length, (i) {
              final r = items[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: 0.18),
                      ),
                      child: Center(
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: accentInk,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            r.teacher.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                          Text(
                            '${r.teacher.category.shortLabel} • ${r.totalEvaluations} eval(s)',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: GlassPalette.inkMuted(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      r.finalAverage.toStringAsFixed(2),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: accentInk,
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      tintColor: color,
      tintAlpha: 0.10,
      borderRadius: 20,
      borderColor: color.withValues(alpha: 0.32),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          SculptedIconBadge(
            icon: icon,
            color: color,
            size: 38,
            iconSize: 19,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: GlassPalette.inkPrimary(context),
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: GlassPalette.inkSecondary(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
