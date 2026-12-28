import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
import '../services/notification_schedule_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Admin Panel -> Overview:
/// Pure system summary numbers with clickable `Draft` officer breakdown and
/// separate `Class Timing` (15-30m target) vs `Control Room Timing` (no limit).
class AdminOverviewScreen extends StatelessWidget {
  const AdminOverviewScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 900;
    final today = DateGuardrail.dateOnly(DateTime.now());

    final activeTeachers = store.staffRegistry.where((s) => s.active).length;
    final activeOfficers = store.allProfiles
        .where((p) => p.role == UserRole.directorate && p.isActive)
        .length;
    final activeAdmins = store.allProfiles
        .where((p) => p.isAdmin && p.isActive)
        .length;

    final totalAssignedCodes = store.allocations.fold<int>(
      0,
      (sum, slot) => sum + slot.staffCodes.length,
    );
    final todayAssignedCodes = store.allocations
        .where((s) => DateGuardrail.dateOnly(s.scheduledDate) == today)
        .fold<int>(0, (sum, slot) => sum + slot.staffCodes.length);

    final totalSubmitted = store.submissions.length;
    final todaySubmitted = store.submissions
        .where((s) => DateGuardrail.dateOnly(s.date) == today)
        .length;
    final queuedOffline = store.queuedSubmissions.length;
    final manualDrafts = store.manualDrafts;

    // Missed assessments: sum per active Directorate Officer per past day
    // of max(0, officerAllocatedCodesOnThatDay - officerSubmittedOnThatDay).
    var missedCount = 0;
    final pastDaysByOfficer = <String, Map<DateTime, int>>{};
    for (final slot in store.allocations) {
      final d = DateGuardrail.dateOnly(slot.scheduledDate);
      if (!d.isBefore(today)) continue;
      final officerKey = (slot.officerId != null && slot.officerId!.isNotEmpty)
          ? slot.officerId!
          : slot.officerName.trim().toUpperCase();
      pastDaysByOfficer.putIfAbsent(officerKey, () => {});
      pastDaysByOfficer[officerKey]![d] =
          (pastDaysByOfficer[officerKey]![d] ?? 0) + slot.staffCodes.length;
    }

    for (final entry in pastDaysByOfficer.entries) {
      final officerKey = entry.key;
      for (final dayEntry in entry.value.entries) {
        final d = dayEntry.key;
        final allocated = dayEntry.value;
        final submittedOnDay = store.submissions.where((s) {
          final sameOfficer = s.officerId == officerKey ||
              s.officerName.trim().toUpperCase() == officerKey;
          return sameOfficer && DateGuardrail.dateOnly(s.date) == d;
        }).length;
        if (allocated > submittedOnDay) {
          missedCount += allocated - submittedOnDay;
        }
      }
    }

    // Missed (Today): allocated today per officer minus submitted today by that officer
    var todayMissedCount = 0;
    final todayByOfficer = <String, int>{};
    for (final slot in store.allocations) {
      final d = DateGuardrail.dateOnly(slot.scheduledDate);
      if (d != today) continue;
      final officerKey = (slot.officerId != null && slot.officerId!.isNotEmpty)
          ? slot.officerId!
          : slot.officerName.trim().toUpperCase();
      todayByOfficer[officerKey] =
          (todayByOfficer[officerKey] ?? 0) + slot.staffCodes.length;
    }
    for (final entry in todayByOfficer.entries) {
      final officerKey = entry.key;
      final allocated = entry.value;
      final submittedTodayByOfficer = store.submissions.where((s) {
        final sameOfficer = s.officerId == officerKey ||
            s.officerName.trim().toUpperCase() == officerKey;
        return sameOfficer && DateGuardrail.dateOnly(s.date) == today;
      }).length;
      if (allocated > submittedTodayByOfficer) {
        todayMissedCount += allocated - submittedTodayByOfficer;
      }
    }

    final completionPct = totalAssignedCodes == 0
        ? '0%'
        : '${((totalSubmitted / totalAssignedCodes) * 100).clamp(0, 100).round()}%';

    final metrics = [
      ('Term', store.config.termTitle, Icons.school_rounded, GlassPalette.violet, null),
      ('Active Week', 'Week ${store.effectiveCurrentWeek}', Icons.today_rounded, GlassPalette.cyan, null),
      ('Teachers', '$activeTeachers', Icons.badge_rounded, GlassPalette.cyan, null),
      ('Directorate Officers', '$activeOfficers', Icons.groups_rounded, GlassPalette.emerald, null),
      ('Admins', '$activeAdmins', Icons.admin_panel_settings_rounded, GlassPalette.violet, null),
      ('Allocated (Term)', '$totalAssignedCodes', Icons.assignment_rounded, GlassPalette.cyan, null),
      ('Allocated (Today)', '$todayAssignedCodes', Icons.event_available_rounded, GlassPalette.cyan, null),
      ('Submitted (Term)', '$totalSubmitted', Icons.check_circle_rounded, GlassPalette.emerald, null),
      ('Submitted (Today)', '$todaySubmitted', Icons.done_all_rounded, GlassPalette.emerald, null),
      ('Completion Rate', completionPct, Icons.pie_chart_rounded, GlassPalette.emerald, null),
      ('Missed', '$missedCount', Icons.event_busy_rounded, GlassPalette.rose, () => showAdminMissedAssessmentsSheet(context, store: store)),
      ('Missed (Today)', '$todayMissedCount', Icons.pending_actions_rounded, GlassPalette.rose, () => showAdminMissedAssessmentsSheet(context, store: store, initialDate: today)),
      ('Queued Offline', '$queuedOffline', Icons.cloud_upload_rounded, GlassPalette.amber, null),
      (
        'Draft',
        '${manualDrafts.length}',
        Icons.edit_note_rounded,
        GlassPalette.amber,
        () => _openManualDraftsSheet(context, manualDrafts),
      ),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'System Overview',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: GlassPalette.inkPrimary(context),
              ),
            ),
            GlassPill(
              label: 'Refresh',
              icon: Icons.refresh_rounded,
              color: GlassPalette.cyan,
              selected: true,
              onTap: () => store.refreshFromCloud(),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _buildMetricGrid(isWide: isWide, items: metrics),
      ],
    );
  }

  Widget _buildMetricGrid({
    required bool isWide,
    required List<(String, String, IconData, Color, VoidCallback?)> items,
  }) {
    return GridView.builder(
      itemCount: items.length,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: isWide ? 4 : 2,
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        childAspectRatio: isWide ? 2.05 : 1.78,
      ),
      itemBuilder: (ctx, idx) {
        final (label, value, icon, color, onTap) = items[idx];
        final accent = GlassPalette.accentInk(ctx, color);
        return StaggeredEntrance(
          index: idx,
          child: GlassCard(
            tintColor: color,
            tintAlpha: 0.11,
            borderRadius: 22,
            borderColor: color.withValues(alpha: onTap != null ? 0.50 : 0.34),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            onTap: onTap,
            child: Row(
              children: [
                SculptedIconBadge(
                  icon: icon,
                  color: color,
                  size: 42,
                  iconSize: 20,
                ),
                const SizedBox(width: 12),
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
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.25,
                          color: GlassPalette.inkPrimary(ctx),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: GlassPalette.inkSecondary(ctx),
                              ),
                            ),
                          ),
                          if (onTap != null)
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: accent,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openManualDraftsSheet(
    BuildContext context,
    List<AssessmentSubmission> manualDrafts,
  ) async {
    final grouped = <String, List<AssessmentSubmission>>{};
    for (final d in manualDrafts) {
      final officer =
          d.officerName.trim().isNotEmpty ? d.officerName.trim() : 'Officer';
      grouped.putIfAbsent(officer, () => []).add(d);
    }
    final officers = grouped.keys.toList()..sort();

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        minChildSize: 0.4,
        builder: (_, scrollCtrl) => GlassCard(
          borderRadius: 28,
          tintColor: GlassPalette.surfaceDialog(ctx),
          tintAlpha: 0.96,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.edit_note_rounded,
                    color: GlassPalette.amber,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Officers With Saved Drafts (${manualDrafts.length})',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(ctx),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      color: GlassPalette.inkSecondary(ctx),
                    ),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: officers.isEmpty
                    ? Center(
                        child: Text(
                          'No officers currently have saved drafts.',
                          style: TextStyle(color: GlassPalette.inkMuted(ctx)),
                        ),
                      )
                    : ListView.builder(
                        controller: scrollCtrl,
                        itemCount: officers.length,
                        itemBuilder: (_, idx) {
                          final officer = officers[idx];
                          final items = grouped[officer]!;
                          return GlassCard(
                            margin: const EdgeInsets.only(bottom: 10),
                            tintColor: GlassPalette.amber,
                            tintAlpha: 0.08,
                            borderColor:
                                GlassPalette.amber.withValues(alpha: 0.30),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        officer,
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w800,
                                          color: GlassPalette.inkPrimary(ctx),
                                        ),
                                      ),
                                    ),
                                    GlassPill(
                                      label: '${items.length} Draft(s)',
                                      color: GlassPalette.amber,
                                      selected: true,
                                      fontSize: 10.5,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                ...items.map((d) {
                                  final teacher = d.matchedTeacherName.isNotEmpty
                                      ? d.matchedTeacherName
                                      : d.enteredTeacherName;
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      '• ${d.teacherCode.isNotEmpty ? '${d.teacherCode} ' : ''}$teacher • Wk ${d.weekNumber} ${d.dayOfWeek}${d.formattedDuration != '—' ? ' • ${d.formattedDuration}' : ''}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: GlassPalette.inkSecondary(ctx),
                                      ),
                                    ),
                                  );
                                }),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Interactive Missed Assessments detail bottom sheet for Admin inspection
/// (opened directly from Missed metrics or from device missed notifications).
Future<void> showAdminMissedAssessmentsSheet(
  BuildContext context, {
  required AppraisalStore store,
  String? initialTypeFilter,
  DateTime? initialDate,
}) async {
  var typeFilter = initialTypeFilter?.trim().toLowerCase();
  if (typeFilter != 'weekday' &&
      typeFilter != 'night' &&
      typeFilter != 'saturday') {
    typeFilter = null;
  }
  DateTime? dateFilter =
      initialDate == null ? null : DateGuardrail.dateOnly(initialDate);
  var searchText = '';

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final allMissed = NotificationScheduleEngine.computeMissedDetails(
          allocations: store.allocations,
          submissions: store.submissions,
          staffRegistry: store.staffRegistry,
          mercyUnlocks: store.mercyUnlocks,
          includeTodayBeforeCutoff: false,
        );

        final filtered = allMissed.where((m) {
          if (typeFilter != null && m.scheduleType != typeFilter) return false;
          if (dateFilter != null && m.scheduledDate != dateFilter) return false;
          if (searchText.isNotEmpty) {
            final q = searchText.toLowerCase();
            final hit = m.officerName.toLowerCase().contains(q) ||
                m.teacherName.toLowerCase().contains(q) ||
                m.teacherCode.toLowerCase().contains(q) ||
                m.dayOfWeek.toLowerCase().contains(q);
            if (!hit) return false;
          }
          return true;
        }).toList();

        final grouped = <String, List<MissedAssessmentDetail>>{};
        for (final m in filtered) {
          grouped
              .putIfAbsent(m.officerName.trim().toUpperCase(), () => [])
              .add(m);
        }
        final officers = grouped.keys.toList()..sort();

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
                Row(
                  children: [
                    const Icon(
                      Icons.event_busy_rounded,
                      color: GlassPalette.rose,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Missed Assessments Detail (${filtered.length})',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.inkPrimary(ctx),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        color: GlassPalette.inkSecondary(ctx),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    GlassPill(
                      label: 'All Types',
                      color: GlassPalette.cyan,
                      selected: typeFilter == null,
                      fontSize: 11,
                      onTap: () => setSheetState(() => typeFilter = null),
                    ),
                    GlassPill(
                      label: 'Weekday',
                      color: GlassPalette.cyan,
                      selected: typeFilter == 'weekday',
                      fontSize: 11,
                      onTap: () => setSheetState(() => typeFilter = 'weekday'),
                    ),
                    GlassPill(
                      label: 'Saturday',
                      color: GlassPalette.emerald,
                      selected: typeFilter == 'saturday',
                      fontSize: 11,
                      onTap: () => setSheetState(() => typeFilter = 'saturday'),
                    ),
                    GlassPill(
                      label: 'Night',
                      color: GlassPalette.violet,
                      selected: typeFilter == 'night',
                      fontSize: 11,
                      onTap: () => setSheetState(() => typeFilter = 'night'),
                    ),
                    if (dateFilter != null)
                      GlassPill(
                        label:
                            '${DateGuardrail.formatReadableDate(dateFilter!)} ✕',
                        color: GlassPalette.rose,
                        selected: true,
                        fontSize: 11,
                        onTap: () => setSheetState(() => dateFilter = null),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                  decoration: InputDecoration(
                    hintText: 'Filter by officer, teacher name, or code...',
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 19,
                      color: GlassPalette.inkMuted(ctx),
                    ),
                    isDense: true,
                  ),
                  onChanged: (v) => setSheetState(() => searchText = v.trim()),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: officers.isEmpty
                      ? Center(
                          child: Text(
                            'No missed assessments found for this filter.',
                            style: TextStyle(color: GlassPalette.inkMuted(ctx)),
                          ),
                        )
                      : ListView.builder(
                          controller: scrollCtrl,
                          itemCount: officers.length,
                          itemBuilder: (_, idx) {
                            final officer = officers[idx];
                            final items = grouped[officer]!;
                            return GlassCard(
                              margin: const EdgeInsets.only(bottom: 10),
                              tintColor: GlassPalette.rose,
                              tintAlpha: 0.08,
                              borderColor:
                                  GlassPalette.rose.withValues(alpha: 0.30),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          officer,
                                          style: TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w800,
                                            color:
                                                GlassPalette.inkPrimary(ctx),
                                          ),
                                        ),
                                      ),
                                      GlassPill(
                                        label: '${items.length} Missed',
                                        color: GlassPalette.rose,
                                        selected: true,
                                        fontSize: 10.5,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ...items.map((m) {
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  '${m.teacherDisplay} (${m.teacherCode})',
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: GlassPalette
                                                        .inkPrimary(ctx),
                                                  ),
                                                ),
                                                Text(
                                                  'Wk ${m.weekNumber} • ${m.scheduleLabel} • ${DateGuardrail.formatReadableDate(m.scheduledDate)}',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: GlassPalette
                                                        .inkSecondary(ctx),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          GlassPill(
                                            label: m.isUnlockedMercy
                                                ? 'Unlocked 48h'
                                                : 'Missed',
                                            color: m.isUnlockedMercy
                                                ? GlassPalette.amber
                                                : GlassPalette.rose,
                                            selected: m.isUnlockedMercy,
                                            fontSize: 10,
                                          ),
                                        ],
                                      ),
                                    );
                                  }),
                                ],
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
