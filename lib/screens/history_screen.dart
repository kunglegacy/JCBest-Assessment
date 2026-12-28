import 'dart:async';
import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/compliance_models.dart';
import '../services/date_guardrail.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../utils/duration_formatter.dart';
import '../widgets/glass_widgets.dart';

enum _HistoryFilter { all, submitted, queued, drafts, review, exceptions }

/// Directorate Officer History Screen:
/// - Submitted assessments (compact: Teacher Name, Code, Weighted Score, Duration)
/// - Type 1 Queued Offline Submissions (locked, auto-uploads online, shows duration)
/// - Type 2 Manual Drafts (timer keeps running, "Continue Session" resumes)
/// - Term-scoped (automatically clears when term concludes & new term begins)
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.store,
    required this.onContinueDraft,
  });

  final AppraisalStore store;
  final void Function(AssessmentSubmission draft) onContinueDraft;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  _HistoryFilter _filter = _HistoryFilter.all;
  int? _weekFilter;
  String? _dayFilter;
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _liveTicker;
  static const int _pageSize = 30;
  int _visibleLimit = _pageSize;
  bool _loadingRemotePage = false;
  ({int submittedCount, int queuedCount, int draftsCount, int avgDurationSeconds})?
      _remoteCounts;

  Future<void> _refreshRemoteScope({DateTime? dayDate}) async {
    final store = widget.store;
    if (store.offlineTestMode || !store.isOnline) return;
    if (mounted) setState(() => _loadingRemotePage = true);
    try {
      final results = await Future.wait<dynamic>([
        store.loadHistoryPage(
          weekNumber: _weekFilter,
          assessmentDate: dayDate,
          offset: 0,
          limit: _visibleLimit,
        ),
        store.fetchHistorySummaryCounts(
          weekNumber: _weekFilter,
          assessmentDate: dayDate,
        ),
      ]);
      if (!mounted) return;
      final counts = results[1]
          as ({int submittedCount, int queuedCount, int draftsCount, int avgDurationSeconds})?;
      setState(() {
        _remoteCounts = counts;
      });
    } finally {
      if (mounted) setState(() => _loadingRemotePage = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _liveTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.store.manualDrafts.isNotEmpty) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _liveTicker?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final submitted = store.mySubmissions;
    final queued = store.queuedSubmissions;
    final drafts = store.manualDrafts;
    final reviews = store.myPendingReviewSubmissions;
    final exceptions = store.myComplianceReports;
    final queuedExceptions = store.queuedComplianceReports;

    final allItems = <_HistoryEntry>[
      for (final rv in reviews)
        _HistoryEntry(sub: rv, kind: _HistoryFilter.review),
      for (final d in drafts)
        _HistoryEntry(sub: d, kind: _HistoryFilter.drafts),
      for (final q in queued)
        _HistoryEntry(sub: q, kind: _HistoryFilter.queued),
      for (final s in submitted)
        _HistoryEntry(sub: s, kind: _HistoryFilter.submitted),
      for (final ex in exceptions)
        _HistoryEntry(report: ex, kind: _HistoryFilter.exceptions),
    ];

    final query = _searchCtrl.text.trim().toLowerCase();
    final dayOptions = _weekFilter != null
        ? _buildWeekDayOptions(
            weekNumber: _weekFilter!,
            store: store,
            allItems: allItems,
          )
        : const <_WeekDayOption>[];
    final selectedDayOption = _dayFilter == null
        ? null
        : dayOptions.cast<_WeekDayOption?>().firstWhere(
              (d) => d?.dayKey == _dayFilter,
              orElse: () => null,
            );

    bool matchesWeekAndDay(_HistoryEntry item) {
      final itemWeek = item.sub?.weekNumber ?? item.report?.weekNumber ?? 1;
      if (_weekFilter != null && itemWeek != _weekFilter) {
        return false;
      }
      if (selectedDayOption != null) {
        if (item.sub != null) {
          final sub = item.sub!;
          final subDate = DateGuardrail.dateOnly(sub.date);
          final targetDate = DateGuardrail.dateOnly(selectedDayOption.date);
          final sameDate = subDate == targetDate ||
              (selectedDayOption.dayKey == 'Saturday' &&
                  subDate == targetDate.add(const Duration(days: 1)));
          final subDay = sub.dayOfWeek.trim().toLowerCase();
          final targetDay = selectedDayOption.dayKey.toLowerCase();
          final sameDayName = subDay == targetDay ||
              (targetDay == 'saturday' &&
                  (subDay == 'sat/sun' || subDay == 'sunday'));
          if (!sameDate && !sameDayName) return false;
        } else if (item.report != null) {
          final rep = item.report!;
          final repDateRaw = rep.createdAt;
          if (repDateRaw == null) return false;
          final repDate = DateGuardrail.dateOnly(repDateRaw);
          final targetDate = DateGuardrail.dateOnly(selectedDayOption.date);
          if (repDate != targetDate &&
              repDate.weekday != targetDate.weekday) {
            return false;
          }
        }
      }
      return true;
    }

    final scopedItems = allItems.where(matchesWeekAndDay).toList();
    final scopedSubmitted = scopedItems
        .where((e) => e.kind == _HistoryFilter.submitted && e.sub != null)
        .map((e) => e.sub!)
        .toList();
    final scopedQueued = scopedItems
        .where((e) => e.kind == _HistoryFilter.queued && e.sub != null)
        .map((e) => e.sub!)
        .toList();
    final scopedDrafts = scopedItems
        .where((e) => e.kind == _HistoryFilter.drafts && e.sub != null)
        .map((e) => e.sub!)
        .toList();
    final scopedReviews = scopedItems
        .where((e) => e.kind == _HistoryFilter.review && e.sub != null)
        .map((e) => e.sub!)
        .toList();
    final scopedExceptions = scopedItems
        .where((e) => e.kind == _HistoryFilter.exceptions)
        .toList();

    final filtered = scopedItems.where((item) {
      if (_filter != _HistoryFilter.all && item.kind != _filter) return false;
      if (query.isNotEmpty) {
        final subName = item.sub == null
            ? ''
            : (item.sub!.matchedTeacherName.isNotEmpty
                ? item.sub!.matchedTeacherName
                : item.sub!.enteredTeacherName);
        final name = (subName.isNotEmpty
                ? subName
                : (item.report?.staffName ?? ''))
            .toLowerCase();
        final code =
            (item.sub?.teacherCode ?? item.report?.staffCode ?? '').toLowerCase();
        final exc = (item.report?.exception ?? '').toLowerCase();
        if (!name.contains(query) &&
            !code.contains(query) &&
            !exc.contains(query)) {
          return false;
        }
      }
      return true;
    }).toList();

    final timed =
        scopedSubmitted.where((s) => s.effectiveDurationSeconds > 0).toList();
    final localAvgSecs = timed.isEmpty
        ? 0
        : (timed.fold<int>(0, (sum, s) => sum + s.effectiveDurationSeconds) /
                timed.length)
            .round();
    final displaySubmittedCount =
        _remoteCounts?.submittedCount ?? scopedSubmitted.length;
    final displayQueuedCount =
        _remoteCounts?.queuedCount ?? scopedQueued.length;
    final displayDraftsCount =
        _remoteCounts?.draftsCount ?? scopedDrafts.length;
    final avgSecs = _remoteCounts != null && _remoteCounts!.avgDurationSeconds > 0
        ? _remoteCounts!.avgDurationSeconds
        : localAvgSecs;
    final avgDurLabel =
        avgSecs == 0 ? '—' : DurationFormatter.formatSeconds(avgSecs);

    final orderedFiltered = List<_HistoryEntry>.from(filtered);
    if (_dayFilter == null) {
      orderedFiltered.sort((a, b) {
        final da = _entryDate(a, store);
        final db = _entryDate(b, store);
        final dateCmp = db.compareTo(da);
        if (dateCmp != 0) return dateCmp;
        return _entryWeek(b).compareTo(_entryWeek(a));
      });
    }

    final visibleItems = orderedFiltered.length > _visibleLimit
        ? orderedFiltered.sublist(0, _visibleLimit)
        : orderedFiltered;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        // Compact Summary Row
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.10,
          borderColor: GlassPalette.cyan.withValues(alpha: 0.28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'History • ${store.config.termTitle}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(context),
                    ),
                  ),
                  if (queued.isNotEmpty || queuedExceptions.isNotEmpty)
                    GlassPill(
                      label: store.isSyncing
                          ? 'Uploading...'
                          : 'Sync ${queued.length + queuedExceptions.length}',
                      icon: Icons.cloud_upload_rounded,
                      color: GlassPalette.emerald,
                      selected: true,
                      fontSize: 11,
                      onTap: store.isOnline && !store.isSyncing
                          ? () async {
                              await store.syncPendingDrafts();
                              await store.syncPendingComplianceReports();
                            }
                          : null,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  _MiniCounter('Submitted', '$displaySubmittedCount', GlassPalette.emerald),
                  const SizedBox(width: 8),
                  _MiniCounter('Queued', '$displayQueuedCount', GlassPalette.amber),
                  const SizedBox(width: 8),
                  _MiniCounter('Drafts', '$displayDraftsCount', GlassPalette.cyan),
                  const SizedBox(width: 8),
                  _MiniCounter('Avg Time', avgDurLabel, GlassPalette.violet),
                ],
              ),
              const SizedBox(height: 12),
              GlassTextField(
                controller: _searchCtrl,
                hint: 'Search teacher name or code...',
                prefixIcon: Icons.search_rounded,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _filterPill('All (${scopedItems.length})', _HistoryFilter.all),
                    _filterPill('Submitted (${scopedSubmitted.length})', _HistoryFilter.submitted),
                    _filterPill('Queued (${scopedQueued.length})', _HistoryFilter.queued),
                    _filterPill('Drafts (${scopedDrafts.length})', _HistoryFilter.drafts),
                    _filterPill('Review (${scopedReviews.length})', _HistoryFilter.review),
                    _filterPill('Exceptions (${scopedExceptions.length})', _HistoryFilter.exceptions),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: GlassPill(
                        label: 'All Wks',
                        color: GlassPalette.violet,
                        selected: _weekFilter == null,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        fontSize: 11,
                        onTap: () {
                          setState(() {
                            _weekFilter = null;
                            _dayFilter = null;
                            _visibleLimit = _pageSize;
                            _remoteCounts = null;
                          });
                          _refreshRemoteScope();
                        },
                      ),
                    ),
                    ...List.generate(11, (i) {
                      final wk = i + 1;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: GlassPill(
                          label: 'Wk $wk',
                          color: GlassPalette.violet,
                          selected: _weekFilter == wk,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          fontSize: 11,
                          onTap: () {
                            setState(() {
                              _weekFilter = wk;
                              _dayFilter = null;
                              _visibleLimit = _pageSize;
                              _remoteCounts = null;
                            });
                            _refreshRemoteScope();
                          },
                        ),
                      );
                    }),
                  ],
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: _weekFilter == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: GlassPill(
                                  label: 'All Days',
                                  color: GlassPalette.emerald,
                                  selected: _dayFilter == null,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  fontSize: 11,
                                  onTap: () {
                                    setState(() {
                                      _dayFilter = null;
                                      _visibleLimit = _pageSize;
                                      _remoteCounts = null;
                                    });
                                    _refreshRemoteScope();
                                  },
                                ),
                              ),
                              ...dayOptions.map(
                                (opt) => Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: GlassPill(
                                    label: opt.label,
                                    color: GlassPalette.emerald,
                                    selected: _dayFilter == opt.dayKey,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    fontSize: 11,
                                    onTap: () {
                                      setState(() {
                                        _dayFilter = opt.dayKey;
                                        _visibleLimit = _pageSize;
                                        _remoteCounts = null;
                                      });
                                      _refreshRemoteScope(dayDate: opt.date);
                                    },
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
        const SizedBox(height: 12),

        if (_loadingRemotePage)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: LinearProgressIndicator(minHeight: 2),
          ),

        if (orderedFiltered.isEmpty)
          GlassCard(
            child: Text(
              'No assessment records found for this filter.',
              style: TextStyle(color: GlassPalette.inkSecondary(context)),
            ),
          )
        else ...[
          if (_dayFilter == null)
            ..._buildGroupedDayEntries(context, visibleItems, store)
          else
            ...visibleItems.map((entry) => _buildEntryCard(context, entry, store)),
          if (orderedFiltered.length > visibleItems.length)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: OutlinedButton(
                onPressed: () {
                  setState(() => _visibleLimit += _pageSize);
                  _refreshRemoteScope(dayDate: selectedDayOption?.date);
                },
                child: Text(
                  'Load More (${orderedFiltered.length - visibleItems.length} remaining)',
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _filterPill(String label, _HistoryFilter mode) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GlassPill(
        label: label,
        color: GlassPalette.cyan,
        selected: _filter == mode,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        fontSize: 11.5,
        onTap: () => setState(() => _filter = mode),
      ),
    );
  }

  int _entryWeek(_HistoryEntry entry) =>
      entry.sub?.weekNumber ?? entry.report?.weekNumber ?? 1;

  DateTime _entryDate(_HistoryEntry entry, AppraisalStore store) {
    if (entry.sub != null) {
      return DateGuardrail.dateOnly(entry.sub!.date);
    }
    final rep = entry.report;
    if (rep?.createdAt != null) {
      return DateGuardrail.dateOnly(rep!.createdAt!);
    }
    return DateGuardrail.scheduledDateFor(
      termStartDate: store.config.termStartDate,
      weekNumber: rep?.weekNumber ?? 1,
      dayOfWeek: 'Monday',
    );
  }

  String _formatShortDate(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]}';
  }

  String _formatWeekDateBadge(_HistoryEntry entry, AppraisalStore store) {
    final wk = _entryWeek(entry);
    final dt = _entryDate(entry, store);
    return 'Wk $wk, ${_formatShortDate(dt)}';
  }

  String _formatDayGroupTitle(int week, DateTime dt, String? dayHint) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final hint = (dayHint ?? '').trim();
    final dayLabel = hint.isNotEmpty
        ? hint
        : weekdays[(dt.weekday - 1).clamp(0, 6)];
    return 'Wk $week • $dayLabel, ${_formatShortDate(dt)}';
  }

  List<Widget> _buildGroupedDayEntries(
    BuildContext context,
    List<_HistoryEntry> items,
    AppraisalStore store,
  ) {
    final groups = <String, List<_HistoryEntry>>{};
    final groupMeta = <String, ({int week, DateTime date, String? dayHint})>{};

    for (final item in items) {
      final wk = _entryWeek(item);
      final dt = _entryDate(item, store);
      final key = '$wk|${dt.year}-${dt.month}-${dt.day}';
      groups.putIfAbsent(key, () => []).add(item);
      groupMeta.putIfAbsent(
        key,
        () => (week: wk, date: dt, dayHint: item.sub?.dayOfWeek),
      );
    }

    final widgets = <Widget>[];
    for (final entry in groups.entries) {
      final meta = groupMeta[entry.key]!;
      final header = _formatDayGroupTitle(meta.week, meta.date, meta.dayHint);
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 8),
          child: Row(
            children: [
              GlassPill(
                label: header,
                icon: Icons.calendar_today_rounded,
                color: GlassPalette.violet,
                selected: true,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                fontSize: 11,
              ),
              const SizedBox(width: 8),
              Text(
                '${entry.value.length} ${entry.value.length == 1 ? 'record' : 'records'}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: GlassPalette.inkMuted(context),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Divider(
                  height: 1,
                  color: GlassPalette.dividerColor(context),
                ),
              ),
            ],
          ),
        ),
      );
      for (final item in entry.value) {
        widgets.add(_buildEntryCard(context, item, store));
      }
    }
    return widgets;
  }

  Widget _buildEntryCard(
    BuildContext context,
    _HistoryEntry entry,
    AppraisalStore store,
  ) {
    if (entry.kind == _HistoryFilter.exceptions && entry.report != null) {
      final r = entry.report!;
      final sevColor = r.severity == 'CRITICAL' || r.severity == 'HIGH'
          ? GlassPalette.rose
          : (r.severity == 'MEDIUM' ? GlassPalette.amber : GlassPalette.cyan);
      final mediaCount =
          r.evidenceUrls.isNotEmpty ? r.evidenceUrls.length : r.pendingMedia.length;

      return GlassCard(
        margin: const EdgeInsets.only(bottom: 10),
        tintColor: GlassPalette.rose,
        tintAlpha: 0.09,
        borderColor: sevColor.withValues(alpha: 0.38),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.report_problem_rounded,
                  color: sevColor,
                  size: 19,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${r.staffName}${r.staffCode.isNotEmpty ? ' (${r.staffCode})' : ''}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(context),
                    ),
                  ),
                ),
                GlassPill(
                  label: r.synced ? r.status : 'QUEUED OFFLINE',
                  color: r.synced ? GlassPalette.emerald : GlassPalette.amber,
                  selected: true,
                  fontSize: 10,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Exception: ${r.exception}',
              style: TextStyle(
                fontSize: 12.5,
                color: GlassPalette.inkPrimary(context),
                fontWeight: FontWeight.w600,
              ),
            ),
            if (r.effect.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                'Effect: ${r.effect}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: GlassPalette.inkSecondary(context),
                ),
              ),
            ],
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                GlassPill(
                  label: _formatWeekDateBadge(entry, store),
                  color: GlassPalette.emerald,
                  fontSize: 10,
                ),
                if (r.reportNumber.isNotEmpty)
                  GlassPill(
                    label: r.reportNumber,
                    color: GlassPalette.cyan,
                    fontSize: 10,
                  ),
                GlassPill(
                  label: '${r.category} • ${r.severity}',
                  color: sevColor,
                  selected: true,
                  fontSize: 10,
                ),
                GlassPill(
                  label: r.reviewStatus,
                  color: GlassPalette.violet,
                  fontSize: 10,
                ),
                if (mediaCount > 0)
                  GlassPill(
                    label: '$mediaCount Evidence',
                    icon: Icons.camera_alt_rounded,
                    color: GlassPalette.cyan,
                    fontSize: 10,
                  ),
              ],
            ),
          ],
        ),
      );
    }

    final s = entry.sub!;
    final projected = ScoringEngine.projectSingleSubmission(
      submission: s,
      config: store.config,
    ).fold<double>(0.0, (a, b) => a + b);

    final comp = s.durationCompliance;
    final durColor = comp == DurationCompliance.onTarget
        ? GlassPalette.accentInk(context, GlassPalette.emerald)
        : (comp == DurationCompliance.unrecorded
            ? GlassPalette.inkMuted(context)
            : GlassPalette.accentInk(context, GlassPalette.amber));

    if (entry.kind == _HistoryFilter.submitted) {
      // Compact Submitted Card: Teacher Name, Code, Weighted Score, Recorded Time
      return GlassCard(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: GlassPalette.emerald.withValues(alpha: 0.16),
              ),
              child: Text(
                s.teacherCode.isNotEmpty ? s.teacherCode : '—',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: GlassPalette.accentInk(context, GlassPalette.emerald),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.matchedTeacherName.isNotEmpty
                        ? s.matchedTeacherName
                        : s.teacherId,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: GlassPalette.inkPrimary(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        _formatWeekDateBadge(entry, store),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: GlassPalette.inkMuted(context),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          color: (s.isExcelUpload
                                  ? GlassPalette.violet
                                  : GlassPalette.cyan)
                              .withValues(alpha: 0.18),
                        ),
                        child: Text(
                          s.methodBadgeLabel,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.accentInk(
                              context,
                              s.isExcelUpload
                                  ? GlassPalette.violet
                                  : GlassPalette.cyan,
                            ),
                          ),
                        ),
                      ),
                      if (s.notes.toLowerCase().contains('assessed by head')) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            color: GlassPalette.violet.withValues(alpha: 0.18),
                          ),
                          child: Text(
                            'Assessed by Head',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: GlassPalette.accentInk(
                                context,
                                GlassPalette.violet,
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (!s.isExcelUpload) ...[
                        const SizedBox(width: 8),
                        Icon(Icons.timer_outlined, size: 13, color: durColor),
                        const SizedBox(width: 3),
                        Text(
                          s.formattedDuration,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: durColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: (s.isAbsent ? GlassPalette.rose : GlassPalette.emerald)
                    .withValues(alpha: 0.18),
              ),
              child: Text(
                s.isAbsent ? 'ABSENT' : projected.toStringAsFixed(2),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: s.isAbsent ? GlassPalette.rose : GlassPalette.emerald,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (entry.kind == _HistoryFilter.review) {
      final manualName = s.enteredTeacherName.isNotEmpty
          ? s.enteredTeacherName
          : (s.matchedTeacherName.isNotEmpty
              ? s.matchedTeacherName
              : s.teacherNameSnapshot);
      return GlassCard(
        margin: const EdgeInsets.only(bottom: 10),
        tintColor: GlassPalette.violet,
        tintAlpha: 0.11,
        borderColor: GlassPalette.violet.withValues(alpha: 0.42),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              Icons.fact_check_rounded,
              color: GlassPalette.accentInk(context, GlassPalette.violet),
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    manualName,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          color: GlassPalette.violet.withValues(alpha: 0.22),
                          border: Border.all(
                            color: GlassPalette.violet.withValues(alpha: 0.50),
                          ),
                        ),
                        child: Text(
                          'Assessment on Review',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.accentInk(
                              context,
                              GlassPalette.violet,
                            ),
                          ),
                        ),
                      ),
                      if (s.isSavedForLaterReview)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            color: GlassPalette.amber.withValues(alpha: 0.18),
                          ),
                          child: Text(
                            'Saved for Later',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: GlassPalette.accentInk(
                                context,
                                GlassPalette.amber,
                              ),
                            ),
                          ),
                        ),
                      Text(
                        '${_formatWeekDateBadge(entry, store)} • ${s.classRoom} • ${s.subject}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: GlassPalette.inkSecondary(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            GlassPill(
              label: s.isAbsent ? 'ABS' : projected.toStringAsFixed(2),
              color: GlassPalette.violet,
              selected: true,
              fontSize: 12,
            ),
          ],
        ),
      );
    }

    if (entry.kind == _HistoryFilter.queued) {
      // Type 1 Queued Offline Submission: Locked, Auto-Uploads Online
      return GlassCard(
        margin: const EdgeInsets.only(bottom: 10),
        tintColor: GlassPalette.amber,
        tintAlpha: 0.10,
        borderColor: GlassPalette.amber.withValues(alpha: 0.38),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            const Icon(Icons.lock_clock_rounded, color: GlassPalette.amber, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${s.matchedTeacherName} (${s.teacherCode})',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_formatWeekDateBadge(entry, store)} • Queued • Auto-uploads when online • ${s.formattedDuration}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: GlassPalette.accentInk(
                        context,
                        GlassPalette.amber,
                      ),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            GlassPill(
              label: s.isAbsent ? 'ABS' : projected.toStringAsFixed(2),
              color: GlassPalette.amber,
              selected: true,
              fontSize: 12,
            ),
          ],
        ),
      );
    }

    // Type 2 Manual Draft: Timer Pauses + Continue Session Button
    return GlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      tintColor: GlassPalette.cyan,
      tintAlpha: 0.10,
      borderColor: GlassPalette.cyan.withValues(alpha: 0.38),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Icon(
            Icons.play_circle_fill_rounded,
            color: GlassPalette.accentInk(context, GlassPalette.cyan),
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${s.matchedTeacherName} (${s.teacherCode})',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: GlassPalette.inkPrimary(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${_formatWeekDateBadge(entry, store)} • Draft • Timer Running (${s.formattedDuration})',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: GlassPalette.accentInk(context, GlassPalette.cyan),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: GlassPalette.cyan,
              foregroundColor: GlassPalette.bgDeep,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            onPressed: () => widget.onContinueDraft(s),
            icon: const Icon(Icons.play_arrow_rounded, size: 17),
            label: const Text(
              'Continue Session',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryEntry {
  const _HistoryEntry({this.sub, this.report, required this.kind});
  final AssessmentSubmission? sub;
  final ComplianceReport? report;
  final _HistoryFilter kind;
}

class _MiniCounter extends StatelessWidget {
  const _MiniCounter(this.label, this.value, this.color);
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: color.withValues(alpha: 0.12),
          border: Border.all(color: color.withValues(alpha: 0.30)),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: GlassPalette.accentInk(context, color),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                color: GlassPalette.inkSecondary(context),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WeekDayOption {
  const _WeekDayOption({
    required this.dayKey,
    required this.label,
    required this.date,
  });

  final String dayKey;
  final String label;
  final DateTime date;
}

List<_WeekDayOption> _buildWeekDayOptions({
  required int weekNumber,
  required AppraisalStore store,
  required List<_HistoryEntry> allItems,
}) {
  const orderedWeekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
  ];
  const shortNames = {
    'Monday': 'Mon',
    'Tuesday': 'Tue',
    'Wednesday': 'Wed',
    'Thursday': 'Thu',
    'Friday': 'Fri',
    'Saturday': 'Sat',
  };
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  final activeDays = store.config.activeWeekdayNames
      .map((d) => d.trim().toLowerCase())
      .toSet();
  final hasSatInConfig = weekNumber >= store.config.saturdayStartWeek &&
      weekNumber <= store.config.saturdayEndWeek;
  final hasSatAlloc = store.myAllocations.any(
    (s) =>
        s.weekNumber == weekNumber &&
        (s.category == AssessmentCategory.saturdaySchool ||
            s.dayOfWeek.toLowerCase().contains('sat') ||
            s.dayOfWeek.toLowerCase().contains('sun')),
  );
  final hasSatRecord = allItems.any((e) {
    final s = e.sub;
    if (s == null || s.weekNumber != weekNumber) return false;
    final d = s.dayOfWeek.toLowerCase();
    return s.category == AssessmentCategory.saturdaySchool ||
        d.contains('sat') ||
        d.contains('sun');
  });
  final hasFriRecordOrAlloc = store.myAllocations.any(
        (s) => s.weekNumber == weekNumber && s.dayOfWeek.toLowerCase() == 'friday',
      ) ||
      allItems.any(
        (e) =>
            e.sub?.weekNumber == weekNumber &&
            e.sub!.dayOfWeek.toLowerCase() == 'friday',
      );

  final options = <_WeekDayOption>[];
  for (final day in orderedWeekdays) {
    final lower = day.toLowerCase();
    final include = switch (day) {
      'Saturday' => hasSatInConfig || hasSatAlloc || hasSatRecord,
      'Friday' => activeDays.contains('friday') || hasFriRecordOrAlloc,
      _ => activeDays.isEmpty || activeDays.contains(lower),
    };
    if (!include) continue;
    final date = DateGuardrail.scheduledDateFor(
      termStartDate: store.config.termStartDate,
      weekNumber: weekNumber,
      dayOfWeek: day,
    );
    final short = shortNames[day] ?? day;
    final dateText = '${date.day} ${months[date.month - 1]}';
    options.add(
      _WeekDayOption(
        dayKey: day,
        label: '$short ($dateText)',
        date: date,
      ),
    );
  }
  return options;
}
