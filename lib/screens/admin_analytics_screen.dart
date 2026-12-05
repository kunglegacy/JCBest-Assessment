import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

enum _AnalyticsPeriodMode { allTerm, today, specificDay, week, setPeriod }

/// Admin Front-Facing Executive Analytics Dashboard.
/// Strictly focused on appraisal insights (Top 10 Overall, Top 5 by Department,
/// Directorate Assessments Done, 10-Parameter Strengths/Gaps, Recent Assessments).
/// User/Allocation/Export administration lives in the dedicated Admin Panel.
class AdminAnalyticsScreen extends StatefulWidget {
  const AdminAnalyticsScreen({
    super.key,
    required this.store,
    required this.onOpenAppraisal,
  });

  final AppraisalStore store;
  final void Function(AssessmentCategory category) onOpenAppraisal;

  @override
  State<AdminAnalyticsScreen> createState() => _AdminAnalyticsScreenState();
}

class _AdminAnalyticsScreenState extends State<AdminAnalyticsScreen> {
  _AnalyticsPeriodMode _mode = _AnalyticsPeriodMode.allTerm;
  int _selectedWeek = 1;
  DateTime _specificDay = DateGuardrail.dateOnly(DateTime.now());
  DateTime _startDate =
      DateGuardrail.dateOnly(DateTime.now().subtract(const Duration(days: 7)));
  DateTime _endDate = DateGuardrail.dateOnly(DateTime.now());
  String? _selectedDept;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final analytics = _computeForMode(store);
    final isWide = MediaQuery.sizeOf(context).width >= 960;

    final deptNames = analytics.top5ByDepartment.keys.toList();
    final activeDept =
        (_selectedDept != null && deptNames.contains(_selectedDept))
            ? _selectedDept
            : (deptNames.isNotEmpty ? deptNames.first : null);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        // Period Filter Bar
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.09,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Appraisal Analysis',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  GlassPill(
                    label: 'Refresh',
                    icon: Icons.refresh_rounded,
                    color: GlassPalette.cyan,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    fontSize: 11,
                    onTap: () => store.refreshFromCloud(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _modePill('All Term', _AnalyticsPeriodMode.allTerm),
                    _modePill('Today', _AnalyticsPeriodMode.today),
                    _modePill('Specific Day', _AnalyticsPeriodMode.specificDay),
                    _modePill('By Week', _AnalyticsPeriodMode.week),
                    _modePill('Set Period', _AnalyticsPeriodMode.setPeriod),
                  ],
                ),
              ),
              if (_mode == _AnalyticsPeriodMode.week) ...[
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: List.generate(9, (i) {
                      final wk = i + 1;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: GlassPill(
                          label: 'Wk $wk',
                          color: GlassPalette.violet,
                          selected: _selectedWeek == wk,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          fontSize: 11,
                          onTap: () => setState(() => _selectedWeek = wk),
                        ),
                      );
                    }),
                  ),
                ),
              ] else if (_mode == _AnalyticsPeriodMode.specificDay) ...[
                const SizedBox(height: 10),
                GlassPill(
                  label:
                      'Day: ${_specificDay.toIso8601String().split('T').first} (Tap to change)',
                  icon: Icons.calendar_today_rounded,
                  color: GlassPalette.violet,
                  selected: true,
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _specificDay,
                      firstDate: DateTime(2024),
                      lastDate: DateTime(2032),
                    );
                    if (picked != null) {
                      setState(() => _specificDay = DateGuardrail.dateOnly(picked));
                    }
                  },
                ),
              ] else if (_mode == _AnalyticsPeriodMode.setPeriod) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    GlassPill(
                      label:
                          'From: ${_startDate.toIso8601String().split('T').first}',
                      icon: Icons.date_range_rounded,
                      color: GlassPalette.cyan,
                      selected: true,
                      onTap: () async {
                        final p = await showDatePicker(
                          context: context,
                          initialDate: _startDate,
                          firstDate: DateTime(2024),
                          lastDate: DateTime(2032),
                        );
                        if (p != null) {
                          setState(() => _startDate = DateGuardrail.dateOnly(p));
                        }
                      },
                    ),
                    GlassPill(
                      label:
                          'To: ${_endDate.toIso8601String().split('T').first}',
                      icon: Icons.date_range_rounded,
                      color: GlassPalette.violet,
                      selected: true,
                      onTap: () async {
                        final p = await showDatePicker(
                          context: context,
                          initialDate: _endDate,
                          firstDate: DateTime(2024),
                          lastDate: DateTime(2032),
                        );
                        if (p != null) {
                          setState(() => _endDate = DateGuardrail.dateOnly(p));
                        }
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Compact KPI Row (4 across on desktop, 2x2 compact on mobile/tablet)
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: isWide ? 2.2 : 2.1,
          children: [
            _CompactStatCard(
              label: 'Assessments Done',
              value: '${analytics.totalAssessments}',
              sub: '${analytics.absentCount} absent',
              icon: Icons.fact_check_rounded,
              color: GlassPalette.cyan,
            ),
            _CompactStatCard(
              label: 'School Average',
              value: analytics.schoolAverage > 0
                  ? '${analytics.schoolAverage.toStringAsFixed(2)} / 4.0'
                  : '--',
              sub: 'Normalized index',
              icon: Icons.insights_rounded,
              color: GlassPalette.emerald,
            ),
            _CompactStatCard(
              label: 'Directorate Active',
              value:
                  '${store.allProfiles.where((p) => !p.isAdmin && p.isActive).length}',
              sub: 'Assessing officers',
              icon: Icons.groups_rounded,
              color: GlassPalette.violet,
            ),
            _CompactStatCard(
              label: 'Registry Linked',
              value: '${store.teachers.length}',
              sub: '${store.subjects.length} subjects • ${store.classes.length} classes',
              icon: Icons.hub_rounded,
              color: GlassPalette.amber,
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Desktop 2-column split: Top 10 Highest | Lowest Scoring Teachers
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _buildTop10Card(analytics)),
              const SizedBox(width: 14),
              Expanded(child: _buildLowest10Card(analytics)),
            ],
          )
        else ...[
          _buildTop10Card(analytics),
          const SizedBox(height: 12),
          _buildLowest10Card(analytics),
        ],
        const SizedBox(height: 14),

        // Top 5 by Department + Timing Compliance
        _buildTop5ByDepartmentCard(analytics, deptNames, activeDept),
        const SizedBox(height: 14),

        _buildTimingComplianceCard(analytics),
        const SizedBox(height: 14),

        // Desktop 2-column split: Directorate Assessments Done | 10-Parameter Strengths
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _buildOfficerActivityCard(analytics)),
              const SizedBox(width: 14),
              Expanded(child: _buildParameterBreakdownCard(analytics)),
            ],
          )
        else ...[
          _buildOfficerActivityCard(analytics),
          const SizedBox(height: 12),
          _buildParameterBreakdownCard(analytics),
        ],
        const SizedBox(height: 14),

        // Program Summary Strip
        _buildProgramSummaryCard(store),
        const SizedBox(height: 14),

        // Recent Assessments (Renamed from Recent Submissions)
        _buildRecentAssessmentsCard(store, analytics.recentAssessments),
      ],
    );
  }

  Widget _modePill(String label, _AnalyticsPeriodMode mode) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GlassPill(
        label: label,
        color: GlassPalette.cyan,
        selected: _mode == mode,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        fontSize: 11.5,
        onTap: () => setState(() => _mode = mode),
      ),
    );
  }

  PeriodAnalyticsReport _computeForMode(AppraisalStore store) {
    switch (_mode) {
      case _AnalyticsPeriodMode.allTerm:
        return store.computeAdminAnalytics();
      case _AnalyticsPeriodMode.today:
        return store.computeAdminAnalytics(
          specificDay: DateGuardrail.dateOnly(DateTime.now()),
        );
      case _AnalyticsPeriodMode.specificDay:
        return store.computeAdminAnalytics(specificDay: _specificDay);
      case _AnalyticsPeriodMode.week:
        return store.computeAdminAnalytics(weekNumber: _selectedWeek);
      case _AnalyticsPeriodMode.setPeriod:
        return store.computeAdminAnalytics(
          startDate: _startDate,
          endDate: _endDate,
        );
    }
  }

  Widget _buildTop10Card(PeriodAnalyticsReport analytics) {
    return GlassCard(
      tintColor: GlassPalette.amber,
      tintAlpha: 0.08,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.emoji_events_rounded, color: GlassPalette.amber, size: 20),
              SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Top 10 Teachers Overall',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (analytics.top10Overall.isEmpty)
            const Text(
              'No live assessments recorded for this period yet.',
              style: TextStyle(fontSize: 12.5, color: GlassPalette.textMuted),
            )
          else
            ...List.generate(analytics.top10Overall.length, (i) {
              final r = analytics.top10Overall[i];
              final color = i < 3
                  ? GlassPalette.amber
                  : GlassPalette.colorForBand(r.ratingBand);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: color.withValues(alpha: 0.18),
                        border: Border.all(color: color.withValues(alpha: 0.45)),
                      ),
                      child: Center(
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: color,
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
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            '${r.teacher.department} • ${r.totalEvaluations} eval(s)',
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
                    Text(
                      r.finalAverage.toStringAsFixed(2),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: color,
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

  Widget _buildLowest10Card(PeriodAnalyticsReport analytics) {
    return GlassCard(
      tintColor: GlassPalette.rose,
      tintAlpha: 0.08,
      borderColor: GlassPalette.rose.withValues(alpha: 0.25),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.trending_down_rounded, color: GlassPalette.rose, size: 20),
              SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Lowest Scoring Teachers Overall',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (analytics.lowestOverall.isEmpty)
            const Text(
              'No assessments for this period.',
              style: TextStyle(fontSize: 12.5, color: GlassPalette.textMuted),
            )
          else
            ...List.generate(analytics.lowestOverall.length, (i) {
              final r = analytics.lowestOverall[i];
              const color = GlassPalette.rose;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: color.withValues(alpha: 0.18),
                        border: Border.all(color: color.withValues(alpha: 0.45)),
                      ),
                      child: Center(
                        child: Text(
                          '${i + 1}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: color,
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
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            '${r.teacher.department} • ${r.totalEvaluations} eval(s)',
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
                    Text(
                      r.finalAverage.toStringAsFixed(2),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: color,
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

  Widget _buildTimingComplianceCard(PeriodAnalyticsReport analytics) {
    final avg = analytics.averageDurationSeconds;
    final avgLabel =
        avg == 0 ? '—' : '${avg ~/ 60}m ${(avg % 60).toString().padLeft(2, '0')}s';
    return GlassCard(
      tintColor: GlassPalette.cyan,
      tintAlpha: 0.08,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.timer_rounded, color: GlassPalette.cyan, size: 20),
              SizedBox(width: 8),
              Text(
                'Assessment Timing Compliance (15–30m)',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              GlassPill(
                label: 'On Target: ${analytics.onTargetCount}',
                color: GlassPalette.emerald,
                selected: true,
              ),
              GlassPill(
                label: 'Under 15m: ${analytics.underMinCount}',
                color: GlassPalette.rose,
                selected: true,
              ),
              GlassPill(
                label: 'Over 30m: ${analytics.overMaxCount}',
                color: GlassPalette.amber,
                selected: true,
              ),
              GlassPill(
                label: 'Avg Time: $avgLabel',
                color: GlassPalette.cyan,
                selected: true,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTop5ByDepartmentCard(
    PeriodAnalyticsReport analytics,
    List<String> deptNames,
    String? activeDept,
  ) {
    final list = activeDept != null
        ? (analytics.top5ByDepartment[activeDept] ?? const <TeacherAppraisalResult>[])
        : const <TeacherAppraisalResult>[];

    return GlassCard(
      tintColor: GlassPalette.violet,
      tintAlpha: 0.08,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.leaderboard_rounded, color: GlassPalette.violet, size: 20),
              SizedBox(width: 8),
              Text(
                'Top 5 by Department',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (deptNames.isEmpty)
            const Text(
              'Department rankings appear automatically as assessments are submitted.',
              style: TextStyle(fontSize: 12.5, color: GlassPalette.textMuted),
            )
          else ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: deptNames
                    .map(
                      (d) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: GlassPill(
                          label: d,
                          color: GlassPalette.violet,
                          selected: activeDept == d,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          fontSize: 11,
                          onTap: () => setState(() => _selectedDept = d),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
            const SizedBox(height: 10),
            ...List.generate(list.length, (i) {
              final r = list[i];
              final color = GlassPalette.colorForBand(r.ratingBand);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Text(
                      '#${i + 1}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: color,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        r.teacher.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    Text(
                      '${r.finalTotal.toStringAsFixed(2)} (Avg ${r.finalAverage.toStringAsFixed(2)})',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildOfficerActivityCard(PeriodAnalyticsReport analytics) {
    return GlassCard(
      tintColor: GlassPalette.cyan,
      tintAlpha: 0.08,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.assignment_turned_in_rounded,
                  color: GlassPalette.cyan, size: 20),
              SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Directorate Assessments Done',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (analytics.officerActivities.isEmpty)
            const Text(
              'No Directorate officers active yet.',
              style: TextStyle(fontSize: 12.5, color: GlassPalette.textMuted),
            )
          else
            ...analytics.officerActivities.map((item) {
              final color = item.officer.isSuspended
                  ? GlassPalette.rose
                  : (item.completionRate >= 0.8
                      ? GlassPalette.emerald
                      : GlassPalette.cyan);
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            item.officer.fullName,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        Text(
                          '${item.completedAssessments} / ${item.allocatedCodes}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: color,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: item.completionRate,
                        minHeight: 5,
                        backgroundColor: Colors.white.withValues(alpha: 0.10),
                        valueColor: AlwaysStoppedAnimation<Color>(color),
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

  Widget _buildParameterBreakdownCard(PeriodAnalyticsReport analytics) {
    return GlassCard(
      tintColor: GlassPalette.emerald,
      tintAlpha: 0.08,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.analytics_rounded,
                  color: GlassPalette.emerald, size: 20),
              SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '10-Parameter School Strengths',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (analytics.totalAssessments == 0)
            const Text(
              'Parameter strengths & improvement gaps compute live once assessments arrive.',
              style: TextStyle(fontSize: 12.5, color: GlassPalette.textMuted),
            )
          else
            ...List.generate(kAssessmentRubric.length, (i) {
              final param = kAssessmentRubric[i];
              final val = analytics.parameterAverages[i];
              final band = RatingBandX.fromSubScore(val);
              final color = GlassPalette.colorForBand(band);
              return Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '${param.number}. ${param.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: GlassPalette.textSecondary,
                            ),
                          ),
                        ),
                        Text(
                          '${val.toStringAsFixed(2)} / 4.0',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: color,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: (val / 4.0).clamp(0.0, 1.0),
                        minHeight: 4.5,
                        backgroundColor: Colors.white.withValues(alpha: 0.10),
                        valueColor: AlwaysStoppedAnimation<Color>(color),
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

  Widget _buildProgramSummaryCard(AppraisalStore store) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Program Appraisal Overview',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: AssessmentCategory.values.map((cat) {
              final accent = GlassPalette.accentForCategory(cat);
              final assessed = store.assessedTeacherCountForCategory(cat);
              final avg = store.averageScoreForCategory(cat);
              return InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => widget.onOpenAppraisal(cat),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: accent.withValues(alpha: 0.12),
                    border: Border.all(color: accent.withValues(alpha: 0.32)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(GlassPalette.iconForCategory(cat),
                          color: accent, size: 18),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cat.label,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            '$assessed teachers • Avg ${avg > 0 ? avg.toStringAsFixed(2) : '--'}',
                            style: TextStyle(
                              fontSize: 11,
                              color: accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentAssessmentsCard(
    AppraisalStore store,
    List<AssessmentSubmission> recent,
  ) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Recent Assessments',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 10),
          if (recent.isEmpty)
            const Text(
              'No assessments submitted in this period yet.',
              style: TextStyle(fontSize: 12.5, color: GlassPalette.textMuted),
            )
          else
            ...recent.map((sub) {
              final teacherName = sub.matchedTeacherName.isNotEmpty
                  ? sub.matchedTeacherName
                  : (sub.enteredTeacherName.isNotEmpty
                      ? sub.enteredTeacherName
                      : sub.teacherId);
              final projected = ScoringEngine.projectSingleSubmission(
                submission: sub,
                config: store.config,
              );
              final total = projected.fold<double>(0.0, (a, b) => a + b);
              final color = sub.isAbsent
                  ? GlassPalette.rose
                  : GlassPalette.accentForCategory(sub.category);

              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(
                      sub.isAbsent
                          ? Icons.person_off_rounded
                          : GlassPalette.iconForCategory(sub.category),
                      color: color,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$teacherName${sub.classRoom.isNotEmpty ? ' (${sub.classRoom})' : ''}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            '${sub.teacherCode.isNotEmpty ? '${sub.teacherCode} • ' : ''}Wk ${sub.weekNumber} ${sub.dayOfWeek} • By ${sub.officerName}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: GlassPalette.textMuted,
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
                        color: sub.isAbsent
                            ? GlassPalette.rose
                            : GlassPalette.emerald,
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

class _CompactStatCard extends StatelessWidget {
  const _CompactStatCard({
    required this.label,
    required this.value,
    required this.sub,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final String sub;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      tintColor: color,
      tintAlpha: 0.10,
      borderColor: color.withValues(alpha: 0.28),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: color.withValues(alpha: 0.20),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: GlassPalette.textSecondary,
                  ),
                ),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: color,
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
