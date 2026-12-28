import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Dynamic Directorate Officer screen showing ONLY the staff codes assigned to
/// the authenticated officer across Weeks 1-9 and Mon-Fri / Night / Saturday.
class MyAllocationsScreen extends StatefulWidget {
  const MyAllocationsScreen({
    super.key,
    required this.store,
    required this.onSelectCodeToAssess,
  });

  final AppraisalStore store;
  final void Function(AllocationSlot slot, String staffCode)
      onSelectCodeToAssess;

  @override
  State<MyAllocationsScreen> createState() => _MyAllocationsScreenState();
}

class _MyAllocationsScreenState extends State<MyAllocationsScreen> {
  int? _selectedWeek; // null = All Weeks
  String? _selectedDay; // null = All Days in week

  @override
  void initState() {
    super.initState();
    final mySlots = widget.store.myAllocations;
    final today = DateGuardrail.todayLagos();
    final todaySlot = mySlots.where(
      (s) => DateGuardrail.dateOnly(s.scheduledDate) == today,
    );
    if (todaySlot.isNotEmpty) {
      _selectedWeek = todaySlot.first.weekNumber;
    } else {
      // Default to All Weeks so allocations remain visible regardless of active week (e.g. Week 12)
      _selectedWeek = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final user = store.currentUser;
    final mySlots = store.myAllocations;

    var maxWeek = store.config.totalWeeks.clamp(1, 14);
    for (final s in mySlots) {
      if (s.weekNumber > maxWeek) maxWeek = s.weekNumber;
    }
    if (store.effectiveCurrentWeek > maxWeek) {
      maxWeek = store.effectiveCurrentWeek.clamp(1, 14);
    }
    final visibleWeekOptions = List.generate(maxWeek, (i) => i + 1)
        .where((wk) => store.isWeekVisibleToCurrentUser(wk))
        .toList();
    final activeSelectedWeek = (_selectedWeek != null &&
            visibleWeekOptions.contains(_selectedWeek))
        ? _selectedWeek
        : null;

    final weekSlots = mySlots
        .where(
          (s) => activeSelectedWeek == null || s.weekNumber == activeSelectedWeek,
        )
        .where(
          (s) =>
              _selectedDay == null ||
              s.dayOfWeek.toLowerCase() == _selectedDay!.toLowerCase(),
        )
        .toList()
      ..sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));

    var completedCount = 0;
    var draftCount = 0;
    var pendingCount = 0;
    var missedCount = 0;
    var lockedCount = 0;
    for (final slot in weekSlots) {
      for (final code in slot.staffCodes) {
        switch (store.statusForAllocationCode(slot, code)) {
          case CodeAssessmentStatus.completed:
            completedCount++;
          case CodeAssessmentStatus.draftOffline:
            draftCount++;
          case CodeAssessmentStatus.pending:
          case CodeAssessmentStatus.unlockedMercy:
            pendingCount++;
          case CodeAssessmentStatus.missedPast:
            missedCount++;
          case CodeAssessmentStatus.lockedFuture:
            lockedCount++;
        }
      }
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        // Officer Identity + Connectivity Header
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.11,
          borderColor: GlassPalette.cyan.withValues(alpha: 0.30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [GlassPalette.cyan, GlassPalette.violet],
                      ),
                    ),
                    child: Center(
                      child: Text(
                        (user?.fullName.isNotEmpty ?? false)
                            ? user!.fullName[0]
                            : 'D',
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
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
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: GlassPalette.accentInk(
                              context,
                              GlassPalette.cyan,
                            ),
                          ),
                        ),
                        Text(
                          user?.fullName ?? '',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  GlassPill(
                    label: store.isOnline ? 'Online' : 'Offline Mode',
                    icon: store.isOnline
                        ? Icons.cloud_done_rounded
                        : Icons.cloud_off_rounded,
                    color: store.isOnline
                        ? GlassPalette.emerald
                        : GlassPalette.amber,
                    selected: true,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  GlassPill(
                    label: '$completedCount Completed',
                    color: GlassPalette.emerald,
                  ),
                  if (draftCount > 0)
                    GlassPill(
                      label: '$draftCount Draft (Offline)',
                      color: GlassPalette.amber,
                      selected: true,
                    ),
                  GlassPill(
                    label: '$pendingCount Pending',
                    color: GlassPalette.cyan,
                  ),
                  if (missedCount > 0)
                    GlassPill(
                      label: '$missedCount Missed',
                      color: GlassPalette.rose,
                    ),
                  if (lockedCount > 0)
                    GlassPill(
                      label: '$lockedCount Future Locked',
                      color: GlassPalette.inkMuted(context),
                    ),
                ],
              ),
              if (store.offlineDrafts.isNotEmpty) ...[
                const SizedBox(height: 12),
                GlassCard(
                  tintColor: GlassPalette.amber,
                  tintAlpha: 0.15,
                  borderColor: GlassPalette.amber.withValues(alpha: 0.45),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.sync_problem_rounded,
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.amber,
                        ),
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${store.offlineDrafts.length} offline draft(s) queued with Excel backup.',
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
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        onPressed: store.isOnline && !store.isSyncing
                            ? () async {
                                final count = await store.syncPendingDrafts();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Synced $count draft(s) to Supabase!',
                                      ),
                                    ),
                                  );
                                }
                              }
                            : null,
                        child: Text(
                          store.isSyncing ? 'Syncing...' : 'Sync Now',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // All Weeks + Week Selector
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'FILTER BY WEEK',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
                color: GlassPalette.inkMuted(context),
              ),
            ),
            GlassPill(
              label: 'Refresh',
              icon: Icons.refresh_rounded,
              color: GlassPalette.cyan,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              fontSize: 11,
              onTap: () => store.refreshFromCloud(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 7),
                child: GlassPill(
                  label: 'All Weeks',
                  color: GlassPalette.cyan,
                  selected: _selectedWeek == null,
                  onTap: () => setState(() => _selectedWeek = null),
                ),
              ),
              ...visibleWeekOptions.map((wk) {
                return Padding(
                  padding: const EdgeInsets.only(right: 7),
                  child: GlassPill(
                    label: 'Wk $wk',
                    color: GlassPalette.cyan,
                    selected: activeSelectedWeek == wk,
                    onTap: () => setState(() => _selectedWeek = wk),
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Day Filter
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: GlassPill(
                  label: 'All Days',
                  color: GlassPalette.violet,
                  selected: _selectedDay == null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 5,
                  ),
                  fontSize: 11.5,
                  onTap: () => setState(() => _selectedDay = null),
                ),
              ),
              ...const [
                'Monday',
                'Tuesday',
                'Wednesday',
                'Thursday',
                'Friday',
                'Night',
                'Saturday',
              ].map(
                (day) => Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: GlassPill(
                    label: day,
                    color: GlassPalette.violet,
                    selected: _selectedDay == day,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    fontSize: 11.5,
                    onTap: () => setState(() => _selectedDay = day),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (weekSlots.isEmpty)
          GlassCard(
            child: Column(
              children: [
                Icon(
                  Icons.event_busy_rounded,
                  color: GlassPalette.inkMuted(context),
                  size: 36,
                ),
                const SizedBox(height: 8),
                Text(
                  mySlots.isEmpty
                      ? 'No allocations have been published yet. Ask the Head of Assessment to generate or upload the allocation sheet.'
                      : 'No slots assigned to you for ${_selectedWeek != null ? 'Week $_selectedWeek' : 'this filter'}${_selectedDay != null ? ' ($_selectedDay)' : ''}.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: GlassPalette.inkSecondary(context),
                  ),
                ),
              ],
            ),
          )
        else
          ...weekSlots.map((slot) {
            final accent = GlassPalette.accentForCategory(slot.category);
            final accentInk = GlassPalette.accentInk(context, accent);
            final isFuture = DateGuardrail.isFutureDate(slot.scheduledDate);
            final dateLabel =
                slot.scheduledDate.toIso8601String().split('T').first;

            return GlassCard(
              margin: const EdgeInsets.only(bottom: 12),
              tintColor: isFuture ? null : accent,
              tintAlpha: isFuture ? 0.05 : 0.10,
              borderColor: isFuture
                  ? GlassPalette.subtleTileBorder(context)
                  : accent.withValues(alpha: 0.35),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: accent.withValues(alpha: 0.20),
                        ),
                        child: Icon(
                          GlassPalette.iconForCategory(slot.category),
                          color: accentInk,
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${slot.dayOfWeek} • $dateLabel',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.inkPrimary(context),
                              ),
                            ),
                            Text(
                              '${slot.category.label} • ${slot.positionLabel}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: accentInk,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isFuture)
                        const GlassPill(
                          label: 'Future Locked',
                          icon: Icons.lock_clock_rounded,
                          color: GlassPalette.rose,
                          selected: true,
                          fontSize: 10.5,
                        )
                      else
                        GlassPill(
                          label: '${slot.staffCodes.length} Codes',
                          color: accent,
                          fontSize: 10.5,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    slot.department,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: GlassPalette.inkSecondary(context),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: (List<String>.from(slot.staffCodes)
                          ..sort(compareStaffCodesNaturally))
                        .map((code) {
                      final status = store.statusForAllocationCode(slot, code);
                      final (badgeColor, badgeIcon, statusLabel) =
                          switch (status) {
                        CodeAssessmentStatus.completed => (
                            GlassPalette.emerald,
                            Icons.check_circle_rounded,
                            'Completed',
                          ),
                        CodeAssessmentStatus.draftOffline => (
                            GlassPalette.amber,
                            Icons.save_as_rounded,
                            'Draft (Offline)',
                          ),
                        CodeAssessmentStatus.pending => (
                            accent,
                            Icons.edit_note_rounded,
                            'Pending',
                          ),
                        CodeAssessmentStatus.missedPast => (
                            GlassPalette.rose,
                            Icons.lock_clock_rounded,
                            'Missed (Locked)',
                          ),
                        CodeAssessmentStatus.unlockedMercy => (
                            GlassPalette.cyan,
                            Icons.lock_open_rounded,
                            'Unlocked (2-Day Mercy)',
                          ),
                        CodeAssessmentStatus.lockedFuture => (
                            GlassPalette.inkMuted(context),
                            Icons.lock_outline_rounded,
                            'Locked',
                          ),
                      };
                      final badgeInk = status == CodeAssessmentStatus.lockedFuture
                          ? badgeColor
                          : GlassPalette.accentInk(context, badgeColor);

                      return InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          if (status == CodeAssessmentStatus.lockedFuture) {
                            ScaffoldMessenger.of(context)
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'This assessment day has not arrived yet. You can begin this assessment on '
                                    '${DateGuardrail.formatDayAndDate(slot.scheduledDate, dayLabel: slot.dayOfWeek)}.',
                                  ),
                                ),
                              );
                            return;
                          }
                          if (status == CodeAssessmentStatus.missedPast) {
                            ScaffoldMessenger.of(context)
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'This assessment day has passed and is now locked. Please explain to the Admin/Head to reopen this teacher if you need to complete it.',
                                  ),
                                ),
                              );
                            return;
                          }
                          widget.onSelectCodeToAssess(slot, code);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: badgeColor.withValues(alpha: 0.14),
                            border: Border.all(
                              color: badgeColor.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(badgeIcon, size: 15, color: badgeInk),
                              const SizedBox(width: 6),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    code,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: GlassPalette.inkPrimary(context),
                                    ),
                                  ),
                                  Text(
                                    statusLabel,
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: badgeInk,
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
          }),
      ],
    );
  }
}
