import 'dart:async';
import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/compliance_models.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

enum _HistoryFilter { all, submitted, queued, drafts, exceptions }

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
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _liveTicker;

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
    final exceptions = store.myComplianceReports;
    final queuedExceptions = store.queuedComplianceReports;

    final allItems = <_HistoryEntry>[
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
    final filtered = allItems.where((item) {
      if (_filter != _HistoryFilter.all && item.kind != _filter) return false;
      final itemWeek = item.sub?.weekNumber ?? item.report?.weekNumber ?? 1;
      if (_weekFilter != null && itemWeek != _weekFilter) {
        return false;
      }
      if (query.isNotEmpty) {
        final name = (item.sub?.matchedTeacherName ??
                item.report?.staffName ??
                '')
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

    final timed = submitted.where((s) => s.effectiveDurationSeconds > 0).toList();
    final avgSecs = timed.isEmpty
        ? 0
        : (timed.fold<int>(0, (sum, s) => sum + s.effectiveDurationSeconds) /
                timed.length)
            .round();
    final avgDurLabel = avgSecs == 0
        ? '—'
        : '${avgSecs ~/ 60}m ${(avgSecs % 60).toString().padLeft(2, '0')}s';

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
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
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
                  _MiniCounter('Submitted', '${submitted.length}', GlassPalette.emerald),
                  const SizedBox(width: 8),
                  _MiniCounter('Queued', '${queued.length}', GlassPalette.amber),
                  const SizedBox(width: 8),
                  _MiniCounter('Drafts', '${drafts.length}', GlassPalette.cyan),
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
                    _filterPill('All (${allItems.length})', _HistoryFilter.all),
                    _filterPill('Submitted (${submitted.length})', _HistoryFilter.submitted),
                    _filterPill('Queued (${queued.length})', _HistoryFilter.queued),
                    _filterPill('Drafts (${drafts.length})', _HistoryFilter.drafts),
                    _filterPill('Exceptions (${exceptions.length})', _HistoryFilter.exceptions),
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
                        onTap: () => setState(() => _weekFilter = null),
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
                          onTap: () => setState(() => _weekFilter = wk),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (filtered.isEmpty)
          const GlassCard(
            child: Text(
              'No assessment records found for this filter.',
              style: TextStyle(color: GlassPalette.textSecondary),
            ),
          )
        else
          ...filtered.map((entry) => _buildEntryCard(context, entry, store)),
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
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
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
              style: const TextStyle(
                fontSize: 12.5,
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (r.effect.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                'Effect: ${r.effect}',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: GlassPalette.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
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
        ? GlassPalette.emerald
        : (comp == DurationCompliance.unrecorded
            ? GlassPalette.textMuted
            : GlassPalette.amber);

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
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: GlassPalette.emerald,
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
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        'Wk ${s.weekNumber}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: GlassPalette.textMuted,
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
                            color: s.isExcelUpload
                                ? GlassPalette.violet
                                : GlassPalette.cyan,
                          ),
                        ),
                      ),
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
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Queued • Auto-uploads when online • ${s.formattedDuration}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: GlassPalette.amber,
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

    // Type 2 Manual Draft: Timer Keeps Running + Continue Session Button
    return GlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      tintColor: GlassPalette.cyan,
      tintAlpha: 0.10,
      borderColor: GlassPalette.cyan.withValues(alpha: 0.38),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          const Icon(Icons.play_circle_fill_rounded, color: GlassPalette.cyan, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${s.matchedTeacherName} (${s.teacherCode})',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Draft • Timer Running (${s.formattedDuration})',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: GlassPalette.cyan,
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
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10,
                color: GlassPalette.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
