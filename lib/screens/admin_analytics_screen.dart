import 'package:flutter/material.dart';
import '../utils/duration_formatter.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

enum _AnalyticsPeriodMode { allTerm, today, specificDay, week, setPeriod }

enum _DirectorateTimingFilter { allTerm, today, thisWeek, twoWeeks, thisMonth, custom }

enum _DirectorateCompletionFilter { all, completed, notCompleted }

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

  // Built-in timing & completion filters for Directorate Assessments Done
  _DirectorateTimingFilter _dirTiming = _DirectorateTimingFilter.allTerm;
  _DirectorateCompletionFilter _dirCompletion =
      _DirectorateCompletionFilter.all;
  DateTime _dirCustomStart =
      DateGuardrail.dateOnly(DateTime.now().subtract(const Duration(days: 7)));
  DateTime _dirCustomEnd = DateGuardrail.dateOnly(DateTime.now());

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
                  Text(
                    'Appraisal Analysis',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(context),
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
                    children: List.generate(11, (i) {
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
                  '${store.allProfiles.where((p) => p.isDirectorateOfficer && p.isActive).length}',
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

        // 1. Class & Control Room Timing Assessment FIRST (before Highest & Lowest)
        _buildTimingComplianceCard(context, store, analytics),
        const SizedBox(height: 14),

        // 2. Directorate Assessments Done (with timing & Completed/Not Completed filters)
        _buildOfficerActivityCard(store),
        const SizedBox(height: 14),

        // 3. Appraisal Overview (formerly Program Appraisal Overview)
        _buildProgramSummaryCard(store),
        const SizedBox(height: 14),

        // 4. Highest & Lowest Rankings (strictly zero overlap)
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

        // 5. Top 5 by Department & 10-Parameter School Strengths
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _buildTop5ByDepartmentCard(
                  analytics,
                  deptNames,
                  activeDept,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(child: _buildParameterBreakdownCard(analytics)),
            ],
          )
        else ...[
          _buildTop5ByDepartmentCard(analytics, deptNames, activeDept),
          const SizedBox(height: 12),
          _buildParameterBreakdownCard(analytics),
        ],
        const SizedBox(height: 14),

        // 6. Recent Assessments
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
          Row(
            children: [
              Icon(
                Icons.emoji_events_rounded,
                color: GlassPalette.accentInk(context, GlassPalette.amber),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Top 10 Teachers Overall',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: GlassPalette.inkPrimary(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (analytics.top10Overall.isEmpty)
            Text(
              'No live assessments recorded for this period yet.',
              style: TextStyle(
                fontSize: 12.5,
                color: GlassPalette.inkMuted(context),
              ),
            )
          else
            ...List.generate(analytics.top10Overall.length, (i) {
              final r = analytics.top10Overall[i];
              final rawColor = i < 3
                  ? GlassPalette.amber
                  : GlassPalette.colorForBand(r.ratingBand);
              final color = GlassPalette.accentInk(context, rawColor);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: rawColor.withValues(alpha: 0.18),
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
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                          Text(
                            '${r.teacher.department} • ${r.totalEvaluations} eval(s)',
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
          Row(
            children: [
              Icon(
                Icons.trending_down_rounded,
                color: GlassPalette.accentInk(context, GlassPalette.rose),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Lowest Scoring Teachers Overall',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: GlassPalette.inkPrimary(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (analytics.lowestOverall.isEmpty)
            Text(
              'No assessments for this period.',
              style: TextStyle(
                fontSize: 12.5,
                color: GlassPalette.inkMuted(context),
              ),
            )
          else
            ...List.generate(analytics.lowestOverall.length, (i) {
              final r = analytics.lowestOverall[i];
              final color = GlassPalette.accentInk(context, GlassPalette.rose);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: GlassPalette.rose.withValues(alpha: 0.18),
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
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                          Text(
                            '${r.teacher.department} • ${r.totalEvaluations} eval(s)',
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

  Widget _buildTimingComplianceCard(
    BuildContext context,
    AppraisalStore store,
    PeriodAnalyticsReport analytics,
  ) {
    String fmtAvg(int secs) =>
        secs == 0 ? '—' : DurationFormatter.formatSeconds(secs);

    final classAvgLabel = fmtAvg(analytics.classAverageDurationSeconds);
    final ctrlAvgLabel = fmtAvg(analytics.controlRoomAverageDurationSeconds);

    return Column(
      children: [
        // 1. Class Assessment Timing Compliance (15-30m target)
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.08,
          onTap: () => _openTimingComplianceSheet(context, store, initialTab: 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.class_rounded,
                    color: GlassPalette.accentInk(context, GlassPalette.cyan),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Class Assessment Timing (15–40m Target)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: GlassPalette.inkSecondary(context),
                    size: 20,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  GlassPill(
                    label: 'Count: ${analytics.classAssessmentsCount}',
                    color: GlassPalette.cyan,
                    selected: true,
                  ),
                  GlassPill(
                    label: 'Class Avg: $classAvgLabel',
                    color: GlassPalette.cyan,
                    selected: true,
                  ),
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
                    label: 'Over 40m: ${analytics.overMaxCount}',
                    color: GlassPalette.amber,
                    selected: true,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Control Room Assessment Timing (No Limit)
        GlassCard(
          tintColor: GlassPalette.violet,
          tintAlpha: 0.08,
          onTap: () => _openTimingComplianceSheet(context, store, initialTab: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.videocam_rounded,
                    color: GlassPalette.accentInk(context, GlassPalette.violet),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Control Room Timing (No Limit)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: GlassPalette.inkSecondary(context),
                    size: 20,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  GlassPill(
                    label: 'Count: ${analytics.controlRoomAssessmentsCount}',
                    color: GlassPalette.violet,
                    selected: true,
                  ),
                  GlassPill(
                    label: 'Control Room Avg: $ctrlAvgLabel',
                    color: GlassPalette.violet,
                    selected: true,
                  ),
                  const GlassPill(
                    label: 'Policy: No Min/Max Limit',
                    color: GlassPalette.emerald,
                    selected: true,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _openTimingComplianceSheet(
    BuildContext context,
    AppraisalStore store, {
    int initialTab = 0,
  }) async {
    final today = DateGuardrail.dateOnly(DateTime.now());
    final filtered = store.submissions.where((s) {
      final d = DateGuardrail.dateOnly(s.date);
      switch (_mode) {
        case _AnalyticsPeriodMode.allTerm:
          return true;
        case _AnalyticsPeriodMode.today:
          return d == today;
        case _AnalyticsPeriodMode.specificDay:
          return d == DateGuardrail.dateOnly(_specificDay);
        case _AnalyticsPeriodMode.week:
          return s.weekNumber == _selectedWeek;
        case _AnalyticsPeriodMode.setPeriod:
          return !d.isBefore(DateGuardrail.dateOnly(_startDate)) &&
              !d.isAfter(DateGuardrail.dateOnly(_endDate));
      }
    }).toList();

    final classSubs =
        filtered.where((s) => !store.isControlRoomSubmission(s)).toList();
    final ctrlSubs =
        filtered.where((s) => store.isControlRoomSubmission(s)).toList();

    final nonCompliant = classSubs
        .where(
          (s) =>
              s.durationCompliance == DurationCompliance.underMin ||
              s.durationCompliance == DurationCompliance.overMax,
        )
        .toList();
    final compliant = classSubs
        .where((s) => s.durationCompliance == DurationCompliance.onTarget)
        .toList();

    var tabIndex = initialTab; // 0 = Class Non-Compliant, 1 = Class Compliant, 2 = Control Room

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final list = tabIndex == 0
              ? nonCompliant
              : (tabIndex == 1 ? compliant : ctrlSubs);
          return DraggableScrollableSheet(
            initialChildSize: 0.78,
            maxChildSize: 0.94,
            minChildSize: 0.45,
            builder: (_, scrollCtrl) => GlassCard(
              borderRadius: 28,
              tintColor: GlassPalette.surfaceDialog(ctx),
              tintAlpha: 0.96,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Assessment Timing Breakdown',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(ctx),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        GlassPill(
                          label: 'Class Non-Compliant (${nonCompliant.length})',
                          color: GlassPalette.rose,
                          selected: tabIndex == 0,
                          onTap: () => setModalState(() => tabIndex = 0),
                        ),
                        const SizedBox(width: 8),
                        GlassPill(
                          label: 'Class Compliant (${compliant.length})',
                          color: GlassPalette.emerald,
                          selected: tabIndex == 1,
                          onTap: () => setModalState(() => tabIndex = 1),
                        ),
                        const SizedBox(width: 8),
                        GlassPill(
                          label: 'Control Room (${ctrlSubs.length})',
                          color: GlassPalette.violet,
                          selected: tabIndex == 2,
                          onTap: () => setModalState(() => tabIndex = 2),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: list.isEmpty
                        ? Center(
                            child: Text(
                              tabIndex == 0
                                  ? 'No non-compliant class assessments.'
                                  : (tabIndex == 1
                                      ? 'No compliant class assessments yet.'
                                      : 'No control room assessments yet.'),
                              style: TextStyle(
                                color: GlassPalette.inkMuted(ctx),
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: scrollCtrl,
                            itemCount: list.length,
                            itemBuilder: (_, idx) {
                              final s = list[idx];
                              final isCtrl = tabIndex == 2;
                              final comp = s.durationCompliance;
                              final color = isCtrl
                                  ? GlassPalette.violet
                                  : (comp == DurationCompliance.onTarget
                                      ? GlassPalette.emerald
                                      : GlassPalette.rose);
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  s.officerName,
                                  style: TextStyle(
                                    color: GlassPalette.inkPrimary(ctx),
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                subtitle: Text(
                                  '${s.matchedTeacherName} (${s.teacherCode}) • Wk ${s.weekNumber} ${s.dayOfWeek}',
                                  style: TextStyle(
                                    color: GlassPalette.inkMuted(ctx),
                                    fontSize: 11.5,
                                  ),
                                ),
                                trailing: GlassPill(
                                  label: isCtrl
                                      ? '${s.formattedDuration} • Control Room'
                                      : s.formattedDuration,
                                  color: color,
                                  selected: true,
                                  fontSize: 10.5,
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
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
          Row(
            children: [
              Icon(
                Icons.leaderboard_rounded,
                color: GlassPalette.accentInk(context, GlassPalette.violet),
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'Top 5 by Department',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: GlassPalette.inkPrimary(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (deptNames.isEmpty)
            Text(
              'Department rankings appear automatically as assessments are submitted.',
              style: TextStyle(
                fontSize: 12.5,
                color: GlassPalette.inkMuted(context),
              ),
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
              final color = GlassPalette.accentInk(
                context,
                GlassPalette.colorForBand(r.ratingBand),
              );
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
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: GlassPalette.inkPrimary(context),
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

  List<OfficerActivitySummary> _computeDirectorateActivityForCard(
    AppraisalStore store,
  ) {
    final today = DateGuardrail.dateOnly(DateTime.now());
    switch (_dirTiming) {
      case _DirectorateTimingFilter.allTerm:
        return store.computeOfficerActivity();
      case _DirectorateTimingFilter.today:
        return store.computeOfficerActivity(specificDay: today);
      case _DirectorateTimingFilter.thisWeek:
        return store.computeOfficerActivity(
          weekNumber: store.effectiveCurrentWeek,
        );
      case _DirectorateTimingFilter.twoWeeks:
        return store.computeOfficerActivity(
          startDate: today.subtract(const Duration(days: 13)),
          endDate: today,
        );
      case _DirectorateTimingFilter.thisMonth:
        return store.computeOfficerActivity(
          startDate: DateTime(today.year, today.month, 1),
          endDate: today,
        );
      case _DirectorateTimingFilter.custom:
        return store.computeOfficerActivity(
          startDate: _dirCustomStart,
          endDate: _dirCustomEnd,
        );
    }
  }

  Widget _buildOfficerActivityCard(AppraisalStore store) {
    final rawList = _computeDirectorateActivityForCard(store);
    final completedOfficers = rawList
        .where(
          (i) => i.allocatedCodes > 0 && i.completedAssessments >= i.allocatedCodes,
        )
        .length;
    final notCompletedOfficers = rawList
        .where(
          (i) => i.allocatedCodes > 0 && i.completedAssessments < i.allocatedCodes,
        )
        .length;

    final filtered = rawList.where((item) {
      final isDone =
          item.allocatedCodes > 0 && item.completedAssessments >= item.allocatedCodes;
      switch (_dirCompletion) {
        case _DirectorateCompletionFilter.all:
          return true;
        case _DirectorateCompletionFilter.completed:
          return isDone;
        case _DirectorateCompletionFilter.notCompleted:
          return item.allocatedCodes == 0 ||
              item.completedAssessments < item.allocatedCodes;
      }
    }).toList();

    Widget timingPill(String label, _DirectorateTimingFilter mode) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: GlassPill(
          label: label,
          color: GlassPalette.cyan,
          selected: _dirTiming == mode,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          fontSize: 11,
          onTap: () => setState(() => _dirTiming = mode),
        ),
      );
    }

    Widget compPill(
      String label,
      _DirectorateCompletionFilter mode,
      Color color,
    ) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: GlassPill(
          label: label,
          color: color,
          selected: _dirCompletion == mode,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          fontSize: 11,
          onTap: () => setState(() => _dirCompletion = mode),
        ),
      );
    }

    return GlassCard(
      tintColor: GlassPalette.cyan,
      tintAlpha: 0.08,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.assignment_turned_in_rounded,
                color: GlassPalette.accentInk(context, GlassPalette.cyan),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Directorate Assessments Done',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: GlassPalette.inkPrimary(context),
                  ),
                ),
              ),
              Text(
                '$completedOfficers Done • $notCompletedOfficers Pending',
                style: TextStyle(
                  fontSize: 11,
                  color: GlassPalette.inkSecondary(context),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                timingPill('All Term', _DirectorateTimingFilter.allTerm),
                timingPill('Today', _DirectorateTimingFilter.today),
                timingPill('This Week', _DirectorateTimingFilter.thisWeek),
                timingPill('2 Weeks', _DirectorateTimingFilter.twoWeeks),
                timingPill('This Month', _DirectorateTimingFilter.thisMonth),
                timingPill('Custom', _DirectorateTimingFilter.custom),
              ],
            ),
          ),
          if (_dirTiming == _DirectorateTimingFilter.custom) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                GlassPill(
                  label:
                      'From: ${_dirCustomStart.toIso8601String().split('T').first}',
                  icon: Icons.date_range_rounded,
                  color: GlassPalette.cyan,
                  selected: true,
                  fontSize: 11,
                  onTap: () async {
                    final p = await showDatePicker(
                      context: context,
                      initialDate: _dirCustomStart,
                      firstDate: DateTime(2024),
                      lastDate: DateTime(2032),
                    );
                    if (p != null) {
                      setState(
                        () => _dirCustomStart = DateGuardrail.dateOnly(p),
                      );
                    }
                  },
                ),
                GlassPill(
                  label:
                      'To: ${_dirCustomEnd.toIso8601String().split('T').first}',
                  icon: Icons.date_range_rounded,
                  color: GlassPalette.violet,
                  selected: true,
                  fontSize: 11,
                  onTap: () async {
                    final p = await showDatePicker(
                      context: context,
                      initialDate: _dirCustomEnd,
                      firstDate: DateTime(2024),
                      lastDate: DateTime(2032),
                    );
                    if (p != null) {
                      setState(() => _dirCustomEnd = DateGuardrail.dateOnly(p));
                    }
                  },
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                compPill(
                  'All (${rawList.length})',
                  _DirectorateCompletionFilter.all,
                  GlassPalette.indigo,
                ),
                compPill(
                  'Completed ($completedOfficers)',
                  _DirectorateCompletionFilter.completed,
                  GlassPalette.emerald,
                ),
                compPill(
                  'Not Completed ($notCompletedOfficers)',
                  _DirectorateCompletionFilter.notCompleted,
                  GlassPalette.amber,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Text(
              'No Directorate officers match this filter.',
              style: TextStyle(
                fontSize: 12.5,
                color: GlassPalette.inkMuted(context),
              ),
            )
          else
            ...filtered.map((item) {
              final isDone = item.allocatedCodes > 0 &&
                  item.completedAssessments >= item.allocatedCodes;
              final rawColor = item.officer.isSuspended
                  ? GlassPalette.rose
                  : (isDone ? GlassPalette.emerald : GlassPalette.cyan);
              final color = GlassPalette.accentInk(context, rawColor);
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
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: GlassPalette.inkPrimary(context),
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
                        backgroundColor: GlassPalette.dividerColor(context),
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
          Row(
            children: [
              Icon(
                Icons.analytics_rounded,
                color: GlassPalette.accentInk(context, GlassPalette.emerald),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '10-Parameter School Strengths',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: GlassPalette.inkPrimary(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (analytics.totalAssessments == 0)
            Text(
              'Parameter strengths & improvement gaps compute live once assessments arrive.',
              style: TextStyle(
                fontSize: 12.5,
                color: GlassPalette.inkMuted(context),
              ),
            )
          else
            ...List.generate(kAssessmentRubric.length, (i) {
              final param = kAssessmentRubric[i];
              final val = analytics.parameterAverages[i];
              final band = RatingBandX.fromSubScore(val);
              final color = GlassPalette.accentInk(
                context,
                GlassPalette.colorForBand(band),
              );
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
                            style: TextStyle(
                              fontSize: 11.5,
                              color: GlassPalette.inkSecondary(context),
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
                        backgroundColor: GlassPalette.dividerColor(context),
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
          Text(
            'Appraisal Overview',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: GlassPalette.inkPrimary(context),
            ),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (ctx, constraints) {
              final cols = constraints.maxWidth >= 680 ? 4 : 2;
              const spacing = 10.0;
              final tileWidth =
                  (constraints.maxWidth - (spacing * (cols - 1))) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: AssessmentCategory.values.map((cat) {
                  final accent = GlassPalette.accentForCategory(cat);
                  final avg = store.averageScoreForCategory(cat);
                  return SizedBox(
                    width: tileWidth,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => widget.onOpenAppraisal(cat),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          color: accent.withValues(alpha: 0.12),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.32),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              GlassPalette.iconForCategory(cat),
                              color: GlassPalette.accentInk(ctx, accent),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    cat.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: GlassPalette.inkPrimary(ctx),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Avg ${avg > 0 ? avg.toStringAsFixed(2) : '--'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: GlassPalette.accentInk(ctx, accent),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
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
          Text(
            'Recent Assessments',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: GlassPalette.inkPrimary(context),
            ),
          ),
          const SizedBox(height: 10),
          if (recent.isEmpty)
            Text(
              'No assessments submitted in this period yet.',
              style: TextStyle(
                fontSize: 12.5,
                color: GlassPalette.inkMuted(context),
              ),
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
              final color = GlassPalette.accentInk(
                context,
                sub.isAbsent
                    ? GlassPalette.rose
                    : GlassPalette.accentForCategory(sub.category),
              );

              final ts = sub.completedAt?.toLocal();
              final timeStr = ts == null
                  ? ''
                  : () {
                      final h = ts.hour % 12 == 0 ? 12 : ts.hour % 12;
                      final m = ts.minute.toString().padLeft(2, '0');
                      final ampm = ts.hour >= 12 ? 'PM' : 'AM';
                      return '$h:$m $ampm';
                    }();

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
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                          Text(
                            [
                              if (sub.teacherCode.isNotEmpty) sub.teacherCode,
                              'Wk ${sub.weekNumber} ${sub.dayOfWeek}',
                              'By ${sub.officerName}',
                              if (timeStr.isNotEmpty) timeStr,
                              if (sub.formattedDuration != '—')
                                sub.formattedDuration,
                            ].join(' • '),
                            style: TextStyle(
                              fontSize: 11,
                              color: GlassPalette.inkMuted(context),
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
                        color: GlassPalette.accentInk(
                          context,
                          sub.isAbsent
                              ? GlassPalette.rose
                              : GlassPalette.emerald,
                        ),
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
    final accentInk = GlassPalette.accentInk(context, color);
    return GlassCard(
      tintColor: color,
      tintAlpha: 0.10,
      borderColor: color.withValues(alpha: 0.28),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          SculptedIconBadge(
            icon: icon,
            color: color,
            size: 40,
            iconSize: 19,
            borderRadius: 13,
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
                  style: TextStyle(
                    fontSize: 16,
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
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: accentInk,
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
