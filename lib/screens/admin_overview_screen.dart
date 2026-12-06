import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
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
      ('Missed', '$missedCount', Icons.event_busy_rounded, GlassPalette.rose, null),
      ('Missed (Today)', '$todayMissedCount', Icons.pending_actions_rounded, GlassPalette.rose, null),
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
            const Text(
              'System Overview',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: Colors.white,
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
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: isWide ? 2.1 : 1.85,
      ),
      itemBuilder: (_, idx) {
        final (label, value, icon, color, onTap) = items[idx];
        return GlassCard(
          tintColor: color,
          tintAlpha: 0.10,
          borderColor: color.withValues(alpha: onTap != null ? 0.45 : 0.28),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          onTap: onTap,
          child: Row(
            children: [
              Icon(icon, color: color, size: 22),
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
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: GlassPalette.textSecondary,
                            ),
                          ),
                        ),
                        if (onTap != null)
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 14,
                            color: color,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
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
          tintColor: GlassPalette.bgMid,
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
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: officers.isEmpty
                    ? const Center(
                        child: Text(
                          'No officers currently have saved drafts.',
                          style: TextStyle(color: GlassPalette.textMuted),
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
                                        style: const TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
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
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: GlassPalette.textSecondary,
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
