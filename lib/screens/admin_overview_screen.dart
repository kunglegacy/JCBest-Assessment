import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Admin Panel -> Overview:
/// Pure system summary numbers ONLY (zero narrative analysis or filler text).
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
    final manualDrafts = store.manualDrafts.length;

    // Missed allocations (past date slots whose assigned codes have no submission)
    var missedCount = 0;
    for (final slot in store.allocations) {
      if (!DateGuardrail.dateOnly(slot.scheduledDate).isBefore(today)) continue;
      for (final code in slot.staffCodes) {
        final normCode = code.trim().toUpperCase();
        final done = store.submissions.any(
          (s) =>
              s.teacherCode.trim().toUpperCase() == normCode &&
              (s.allocationId == slot.id ||
                  (s.weekNumber == slot.weekNumber &&
                      s.dayOfWeek.toLowerCase() == slot.dayOfWeek.toLowerCase() &&
                      s.category == slot.category)),
        );
        if (!done) missedCount++;
      }
    }

    var underMin = 0;
    var onTarget = 0;
    var overMax = 0;
    var durSum = 0;
    var durCount = 0;
    for (final s in store.submissions) {
      final comp = s.durationCompliance;
      if (comp == DurationCompliance.underMin) underMin++;
      if (comp == DurationCompliance.onTarget) onTarget++;
      if (comp == DurationCompliance.overMax) overMax++;
      final secs = s.effectiveDurationSeconds;
      if (secs > 0) {
        durSum += secs;
        durCount++;
      }
    }
    final avgSecs = durCount == 0 ? 0 : (durSum / durCount).round();
    final avgDurStr = avgSecs == 0
        ? '—'
        : '${avgSecs ~/ 60}m ${(avgSecs % 60).toString().padLeft(2, '0')}s';

    final completionPct = totalAssignedCodes == 0
        ? '0%'
        : '${((totalSubmitted / totalAssignedCodes) * 100).clamp(0, 100).round()}%';

    final metrics = [
      ('Term', store.config.termTitle, Icons.school_rounded, GlassPalette.violet),
      ('Active Week', 'Week ${store.effectiveCurrentWeek}', Icons.today_rounded, GlassPalette.cyan),
      ('Teachers', '$activeTeachers', Icons.badge_rounded, GlassPalette.cyan),
      ('Directorate Officers', '$activeOfficers', Icons.groups_rounded, GlassPalette.emerald),
      ('Admins', '$activeAdmins', Icons.admin_panel_settings_rounded, GlassPalette.violet),
      ('Allocated (Term)', '$totalAssignedCodes', Icons.assignment_rounded, GlassPalette.cyan),
      ('Allocated (Today)', '$todayAssignedCodes', Icons.event_available_rounded, GlassPalette.cyan),
      ('Submitted (Term)', '$totalSubmitted', Icons.check_circle_rounded, GlassPalette.emerald),
      ('Submitted (Today)', '$todaySubmitted', Icons.done_all_rounded, GlassPalette.emerald),
      ('Completion Rate', completionPct, Icons.pie_chart_rounded, GlassPalette.emerald),
      ('Missed', '$missedCount', Icons.event_busy_rounded, GlassPalette.rose),
      ('Queued Offline', '$queuedOffline', Icons.cloud_upload_rounded, GlassPalette.amber),
      ('Manual Drafts', '$manualDrafts', Icons.edit_note_rounded, GlassPalette.amber),
      ('Avg Duration', avgDurStr, Icons.timer_rounded, GlassPalette.cyan),
      ('On Target (15–30m)', '$onTarget', Icons.verified_rounded, GlassPalette.emerald),
      ('Under 15m', '$underMin', Icons.warning_amber_rounded, GlassPalette.rose),
      ('Over 30m', '$overMax', Icons.hourglass_bottom_rounded, GlassPalette.amber),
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
        GridView.builder(
          itemCount: metrics.length,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: isWide ? 4 : 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: isWide ? 2.1 : 1.9,
          ),
          itemBuilder: (_, idx) {
            final (label, value, icon, color) = metrics[idx];
            return GlassCard(
              tintColor: color,
              tintAlpha: 0.10,
              borderColor: color.withValues(alpha: 0.28),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: GlassPalette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
