import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/allocation_engine.dart';
import '../services/allocation_whatsapp_service.dart';
import '../services/date_guardrail.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/excel_share_dialog.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/whatsapp_share_sheet.dart';

/// Admin Allocation Control Hub:
/// - Auto-generate 11-week balanced allocations across active Directorate users
/// - Download formatted `.xlsx` official template workbook
/// - Upload edited `.xlsx` workbook, preview cell-level validation & diffs, and live-sync
class AdminAllocationsScreen extends StatefulWidget {
  const AdminAllocationsScreen({
    super.key,
    required this.store,
    this.onOpenConfig,
    this.nowOverride,
  });

  final AppraisalStore store;
  final VoidCallback? onOpenConfig;
  final DateTime? nowOverride;

  @override
  State<AdminAllocationsScreen> createState() => _AdminAllocationsScreenState();
}

class _AdminAllocationsScreenState extends State<AdminAllocationsScreen> {
  int _selectedWeek = 1;
  String? _selectedDay;
  bool _busy = false;
  final TextEditingController _officerSearchCtrl = TextEditingController();
  String _officerQuery = '';

  @override
  void dispose() {
    _officerSearchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final totalWeeks = store.config.totalWeeks.clamp(1, 11);
    final selectedWeek = _selectedWeek.clamp(1, totalWeeks);

    final activePlanSlots = store.draftAllocations.isNotEmpty
        ? store.draftAllocations
        : store.allocations;

    final officerEmailById = <String, String>{
      for (final p in store.allProfiles) p.id.trim(): p.email.trim(),
    };
    final officerEmailByName = <String, String>{
      for (final p in store.allProfiles)
        p.fullName.trim().toUpperCase(): p.email.trim(),
    };

    final assessableTeachers = store.teachers
        .where((t) => !TeacherCode.isNonTeachingOperational(t))
        .where((t) => t.code.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => compareStaffCodesNaturally(a.code, b.code));
    final teacherNameByCode = <String, String>{
      for (final t in assessableTeachers) t.code.trim().toUpperCase(): t.name,
      for (final s in store.staffRegistry)
        if (s.staffCode.trim().isNotEmpty)
          s.staffCode.trim().toUpperCase(): s.name,
      for (final s in store.staffRegistry)
        if (s.nightCode.trim().isNotEmpty)
          s.nightCode.trim().toUpperCase(): s.name,
    };

    final queryLower = _officerQuery.trim().toLowerCase();
    final filtered = activePlanSlots
        .where((s) => s.weekNumber == selectedWeek)
        .where(
          (s) =>
              _selectedDay == null ||
              s.dayOfWeek.toLowerCase() == _selectedDay!.toLowerCase(),
        )
        .where((s) {
          if (queryLower.isEmpty) return true;
          if (s.officerName.toLowerCase().contains(queryLower)) return true;
          final oid = (s.officerId ?? '').trim();
          final email = (oid.isNotEmpty ? officerEmailById[oid] : null) ??
              officerEmailByName[s.officerName.trim().toUpperCase()] ??
              '';
          if (email.toLowerCase().contains(queryLower)) return true;
          if (s.department.toLowerCase().contains(queryLower)) return true;
          for (final rawCode in s.staffCodes) {
            final c = rawCode.trim();
            if (c.toLowerCase().contains(queryLower)) return true;
            final tName = teacherNameByCode[c.toUpperCase()] ?? '';
            if (tName.toLowerCase().contains(queryLower)) return true;
          }
          return false;
        })
        .toList()
      ..sort((a, b) {
        final d = a.scheduledDate.compareTo(b.scheduledDate);
        if (d != 0) return d;
        return a.officerName.compareTo(b.officerName);
      });

    final activeDirCount = store.allProfiles
        .where((p) => p.isEligibleForAllocation)
        .length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.11,
          borderColor: GlassPalette.cyan.withValues(alpha: 0.30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$totalWeeks-Week Allocations',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        Text(
                          'Active: Week ${store.effectiveCurrentWeek}',
                          style: TextStyle(
                            fontSize: 12,
                            color: GlassPalette.accentInk(
                              context,
                              GlassPalette.cyan,
                            ),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GlassPill(
                    label: '$activeDirCount Assessing Officers',
                    color: GlassPalette.emerald,
                    selected: true,
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Compact Read-Only Config Badge + Shortcut to Admin Config Screen
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: GlassPalette.subtleTileBg(context),
                  border: Border.all(
                    color: GlassPalette.subtleTileBorder(context),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.settings_suggest_rounded,
                      color: GlassPalette.accentInk(context, GlassPalette.cyan),
                      size: 18,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        '${store.config.termTitle} • $totalWeeks Weeks • CBT: ${store.config.cbtDaysSummary}',
                        style: TextStyle(
                          color: GlassPalette.inkPrimary(context),
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                    if (widget.onOpenConfig != null)
                      GlassPill(
                        label: 'Config',
                        icon: Icons.tune_rounded,
                        color: GlassPalette.cyan,
                        selected: true,
                        fontSize: 11,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        onTap: widget.onOpenConfig,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              LayoutBuilder(
                builder: (ctx, constraints) {
                  final isCompact = constraints.maxWidth < 460;
                  final autoBtn = ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GlassPalette.cyan,
                      foregroundColor: GlassPalette.bgDeep,
                    ),
                    onPressed: (_busy || store.draftAllocations.isNotEmpty)
                        ? null
                        : () => _autoGenerate(context),
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: Text(
                      _busy
                          ? 'Working...'
                          : (store.draftAllocations.isNotEmpty
                              ? 'Draft Active (Push or Discard)'
                              : 'Auto-Generate Plan'),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  );
                  final isPushedAllocation =
                      store.draftAllocations.isEmpty &&
                      store.allocations.isNotEmpty;
                  final secondaryActions = [
                    GlassPill(
                      label:
                          isPushedAllocation ? 'Share Excel' : 'Download Excel',
                      icon: isPushedAllocation
                          ? Icons.share_rounded
                          : Icons.download_rounded,
                      color: GlassPalette.emerald,
                      selected: true,
                      onTap: (store.allocations.isEmpty &&
                                  store.draftAllocations.isEmpty) ||
                              _busy
                          ? null
                          : () => _downloadExcel(context),
                    ),
                    GlassPill(
                      label: 'Upload .xlsx',
                      icon: Icons.upload_file_rounded,
                      color: GlassPalette.violet,
                      selected: true,
                      onTap: _busy ? null : () => _uploadEditedExcel(context),
                    ),
                    GlassPill(
                      label: 'Move Code',
                      icon: Icons.swap_horiz_rounded,
                      color: GlassPalette.amber,
                      selected: true,
                      onTap: _busy ? null : () => _openAssignCodeDialog(context),
                    ),
                    GlassPill(
                      label: 'Rebalance Weeks',
                      icon: Icons.tune_rounded,
                      color: GlassPalette.cyan,
                      selected: true,
                      onTap: (store.allocations.isEmpty &&
                                  store.draftAllocations.isEmpty) ||
                              _busy
                          ? null
                          : () => _openRebalanceDialog(context),
                    ),
                    GlassPill(
                      label: 'Effort & Coverage',
                      icon: Icons.analytics_outlined,
                      color: GlassPalette.emerald,
                      selected: true,
                      onTap: (store.allocations.isEmpty &&
                                  store.draftAllocations.isEmpty) ||
                              _busy
                          ? null
                          : () => _openAuditSheet(context),
                    ),
                  ];

                  if (!isCompact) {
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [autoBtn, ...secondaryActions],
                    );
                  }
                  final halfWidth = (constraints.maxWidth - 8) / 2;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      autoBtn,
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: secondaryActions
                            .map((w) => SizedBox(width: halfWidth, child: w))
                            .toList(),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        if (store.draftAllocations.isNotEmpty) ...[
          const SizedBox(height: 12),
          GlassCard(
            tintColor: GlassPalette.amber,
            tintAlpha: 0.14,
            borderColor: GlassPalette.amber.withValues(alpha: 0.45),
            child: Row(
              children: [
                const Icon(
                  Icons.pending_actions_rounded,
                  color: GlassPalette.amber,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Generated Draft Ready (${store.draftAllocations.length} slots) — not yet pushed to database.',
                    style: TextStyle(
                      color: GlassPalette.inkPrimary(context),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed:
                      _busy ? null : () => store.discardDraftAllocations(),
                  child: const Text('Discard'),
                ),
                const SizedBox(width: 6),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GlassPalette.emerald,
                    foregroundColor: Colors.white,
                  ),
                  onPressed:
                      _busy ? null : () => _confirmPushAllocations(context),
                  icon: const Icon(Icons.cloud_upload_rounded, size: 17),
                  label: const Text(
                    'Push Allocation',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),

        // Officer Week Visibility Control (Admin only)
        Builder(
          builder: (ctx) {
            final effectiveVisible = store.config.effectiveVisibleWeeks;
            final visibleCount = effectiveVisible
                .where((w) => w >= 1 && w <= totalWeeks)
                .length;
            return GlassCard(
              tintColor: visibleCount == 0
                  ? GlassPalette.rose
                  : GlassPalette.emerald,
              tintAlpha: 0.08,
              borderColor: (visibleCount == 0
                      ? GlassPalette.rose
                      : GlassPalette.emerald)
                  .withValues(alpha: 0.30),
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        visibleCount == 0
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                        size: 18,
                        color: GlassPalette.accentInk(
                          ctx,
                          visibleCount == 0
                              ? GlassPalette.rose
                              : GlassPalette.emerald,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Officer Week Visibility ($visibleCount/$totalWeeks visible)',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(ctx),
                          ),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 28),
                        ),
                        onPressed: _busy
                            ? null
                            : () async {
                                final all = Set<int>.from(
                                  List.generate(totalWeeks, (i) => i + 1),
                                );
                                await store.setVisibleWeeksForOfficers(all);
                              },
                        child: const Text(
                          'Show All',
                          style: TextStyle(fontSize: 11.5),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 28),
                        ),
                        onPressed: _busy
                            ? null
                            : () => store.setVisibleWeeksForOfficers(const {}),
                        child: Text(
                          'Hide All',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: GlassPalette.accentInk(
                              ctx,
                              GlassPalette.rose,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Only selected weeks are visible & downloadable by officers. Current and upcoming weeks (from Friday) auto-open automatically. Admins always see all weeks.',
                    style: TextStyle(
                      fontSize: 11,
                      color: GlassPalette.inkSecondary(ctx),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: List.generate(totalWeeks, (i) {
                      final wk = i + 1;
                      final isVisible = effectiveVisible.contains(wk);
                      return GlassPill(
                        label: 'Wk $wk',
                        icon: isVisible
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                        color: isVisible
                            ? GlassPalette.emerald
                            : GlassPalette.rose,
                        selected: isVisible,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        fontSize: 11,
                        onTap: _busy
                            ? null
                            : () async {
                                final next = Set<int>.from(effectiveVisible);
                                if (isVisible) {
                                  next.remove(wk);
                                } else {
                                  next.add(wk);
                                }
                                await store.setVisibleWeeksForOfficers(next);
                              },
                      );
                    }),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 12),

        // Configured Active Weeks Selector (strictly 1..totalWeeks)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: List.generate(totalWeeks, (i) {
              final wk = i + 1;
              return Padding(
                padding: const EdgeInsets.only(right: 7),
                child: GlassPill(
                  label: 'Week $wk',
                  color: GlassPalette.cyan,
                  selected: selectedWeek == wk,
                  onTap: () => setState(() => _selectedWeek = wk),
                ),
              );
            }),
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
                    horizontal: 10,
                    vertical: 5,
                  ),
                  fontSize: 11,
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
                      horizontal: 10,
                      vertical: 5,
                    ),
                    fontSize: 11,
                    onTap: () => setState(() => _selectedDay = day),
                  ),
                ),
              ),
            ],
          ),
        ),
        // Officer Search Bar
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: GlassTextField(
                controller: _officerSearchCtrl,
                hint: 'Search officer name, email, or teacher code...',
                prefixIcon: Icons.search_rounded,
                onChanged: (val) => setState(() => _officerQuery = val),
              ),
            ),
            if (_officerQuery.trim().isNotEmpty) ...[
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Clear search',
                onPressed: () {
                  _officerSearchCtrl.clear();
                  setState(() => _officerQuery = '');
                },
                icon: Icon(
                  Icons.close_rounded,
                  color: GlassPalette.inkSecondary(context),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),

        if (filtered.isEmpty)
          GlassCard(
            child: Text(
              _officerQuery.trim().isNotEmpty
                  ? 'No officer allocations match "${_officerQuery.trim()}" for Week $selectedWeek.'
                  : (_selectedDay == 'Night' &&
                          activePlanSlots
                              .where(
                                (s) =>
                                    s.category ==
                                    AssessmentCategory.nightSchool,
                              )
                              .isEmpty
                      ? 'No Night assessment codes found in database.'
                      : 'No allocation slots for this filter yet. Click "Auto-Generate Plan" above.'),
              style: TextStyle(color: GlassPalette.inkSecondary(context)),
            ),
          )
        else if (_selectedDay == null)
          ..._buildGroupedOfficerCards(
            context: context,
            store: store,
            slots: filtered,
            activePlanSlots: activePlanSlots,
            assessableTeachers: assessableTeachers,
            teacherNameByCode: teacherNameByCode,
            officerEmailById: officerEmailById,
            officerEmailByName: officerEmailByName,
          )
        else
          ...List.generate(filtered.length, (slotIndex) {
            final slot = filtered[slotIndex];
            final rowNumber = slotIndex + 1;
            final accent = GlassPalette.accentForCategory(slot.category);
            final dateStr =
                slot.scheduledDate.toIso8601String().split('T').first;
            final isAllSupervision =
                slot.officerName.trim().toUpperCase() == 'ALL';
            final sortedSlotCodes = List<String>.from(slot.staffCodes)
              ..sort(compareStaffCodesNaturally);
            return GlassCard(
              margin: const EdgeInsets.only(bottom: 10),
              tintColor: accent,
              tintAlpha: 0.08,
              borderColor: accent.withValues(alpha: 0.30),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    builder: (ctx, constraints) {
                      final isCompact = constraints.maxWidth < 460;
                      final titleWidget = Text(
                        'Row $rowNumber • ${slot.officerName} • ${slot.dayOfWeek} ($dateStr)',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.inkPrimary(ctx),
                        ),
                      );
                      final pillsWidget = Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (isAllSupervision)
                            const GlassPill(
                              label: 'ALL',
                              color: GlassPalette.violet,
                              selected: true,
                              fontSize: 10,
                            ),
                          if (slot.isManuallyPinned)
                            const GlassPill(
                              label: 'Pinned',
                              icon: Icons.push_pin_rounded,
                              color: GlassPalette.emerald,
                              selected: true,
                              fontSize: 10,
                            ),
                          GlassPill(
                            label: '${slot.staffCodes.length} codes',
                            color: GlassPalette.cyan,
                            selected: true,
                            fontSize: 10,
                          ),
                          if (!isAllSupervision)
                            GlassPill(
                              label: 'Split',
                              icon: Icons.call_split_rounded,
                              color: GlassPalette.amber,
                              selected: true,
                              fontSize: 10,
                              onTap: slot.staffCodes.isEmpty || _busy
                                  ? null
                                  : () => _openSplitSlotDialog(context, slot),
                            ),
                          if ((store.currentUser?.isAdmin ?? false) &&
                              DateGuardrail.isPastDate(
                                slot.scheduledDate,
                                now: widget.nowOverride,
                              ) &&
                              slot.staffCodes.isNotEmpty)
                            Builder(
                              builder: (_) {
                                final schedType =
                                    AssessmentMercyUnlock.scheduleTypeForSlot(
                                  slot,
                                );
                                final officerId = (slot.officerId ?? '').trim();
                                final activeCount = slot.staffCodes.where((raw) {
                                  final code = raw.trim().toUpperCase();
                                  return store.mercyUnlocks.any(
                                    (u) =>
                                        u.isActive(now: widget.nowOverride) &&
                                        u.matchesTarget(
                                          officerId: officerId,
                                          teacherCode: code,
                                          assessmentDate: slot.scheduledDate,
                                          scheduleType: schedType,
                                        ),
                                  );
                                }).length;
                                return GlassPill(
                                  label: activeCount > 0
                                      ? 'Unlock ($activeCount)'
                                      : 'Unlock',
                                  icon: activeCount > 0
                                      ? Icons.lock_open_rounded
                                      : Icons.lock_clock_rounded,
                                  color: activeCount > 0
                                      ? GlassPalette.emerald
                                      : GlassPalette.rose,
                                  selected: true,
                                  fontSize: 10,
                                  onTap: _busy
                                      ? null
                                      : () => _openUnlockSlotDialog(
                                            context,
                                            slot,
                                            teacherNameByCode,
                                          ),
                                );
                              },
                            ),
                        ],
                      );
                      if (isCompact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            titleWidget,
                            const SizedBox(height: 8),
                            pillsWidget,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: titleWidget),
                          const SizedBox(width: 8),
                          pillsWidget,
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${slot.category.label} • ${slot.positionLabel} • ${slot.department}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ...sortedSlotCodes.map(
                        (c) => Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            color: accent.withValues(alpha: 0.18),
                            border: Border.all(
                              color: accent.withValues(alpha: 0.42),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                c,
                                style: TextStyle(
                                  color: GlassPalette.inkPrimary(context),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (!isAllSupervision && !_busy) ...[
                                const SizedBox(width: 4),
                                InkWell(
                                  onTap: () => store.removeCodeFromSlot(
                                    targetSlot: slot,
                                    code: c,
                                  ),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 13,
                                    color: GlassPalette.accentInk(
                                      context,
                                      accent,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (!isAllSupervision && assessableTeachers.isNotEmpty)
                        SizedBox(
                          width: 195,
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('add_${slot.id}_${slot.staffCodes.length}'),
                            initialValue: null,
                            isExpanded: true,
                            isDense: true,
                            dropdownColor: GlassPalette.surfaceDialog(context),
                            hint: Text(
                              '+ Add Code (Append)',
                              style: TextStyle(
                                color: GlassPalette.accentInk(
                                  context,
                                  GlassPalette.cyan,
                                ),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: TextStyle(
                              color: GlassPalette.inkPrimary(context),
                              fontSize: 11.5,
                            ),
                            decoration: const InputDecoration(
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                            items: assessableTeachers
                                .map(
                                  (t) => DropdownMenuItem<String>(
                                    value: t.code.trim().toUpperCase(),
                                    child: Text(
                                      '${t.code.trim().toUpperCase()} - ${t.name}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: _busy
                                ? null
                                : (selectedCode) {
                                    if (selectedCode == null) return;
                                    _handleAppendCodeOnSlot(
                                      context: context,
                                      slot: slot,
                                      targetRowNumber: rowNumber,
                                      selectedCode: selectedCode,
                                      teacherName:
                                          teacherNameByCode[selectedCode] ??
                                              selectedCode,
                                      activePlanSlots: activePlanSlots,
                                    );
                                  },
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  static int _daySortWeight(AllocationSlot slot) {
    final d = slot.dayOfWeek.trim().toLowerCase();
    if (d == 'monday') return 1;
    if (d == 'tuesday') return 2;
    if (d == 'wednesday') return 3;
    if (d == 'thursday') return 4;
    if (d == 'friday') return 5;
    if (d == 'saturday') return 6;
    if (d == 'night' || slot.category == AssessmentCategory.nightSchool) {
      return 7;
    }
    return 8;
  }

  List<Widget> _buildGroupedOfficerCards({
    required BuildContext context,
    required AppraisalStore store,
    required List<AllocationSlot> slots,
    required List<AllocationSlot> activePlanSlots,
    required List<TeacherProfile> assessableTeachers,
    required Map<String, String> teacherNameByCode,
    required Map<String, String> officerEmailById,
    required Map<String, String> officerEmailByName,
  }) {
    final grouped = <String, List<AllocationSlot>>{};
    for (final slot in slots) {
      final oid = (slot.officerId ?? '').trim();
      final key = oid.isNotEmpty
          ? 'id:$oid'
          : 'name:${slot.officerName.trim().toUpperCase()}';
      grouped.putIfAbsent(key, () => <AllocationSlot>[]).add(slot);
    }

    final entries = grouped.entries.toList()
      ..sort((a, b) {
        final nameA = a.value.first.officerName.trim().toUpperCase();
        final nameB = b.value.first.officerName.trim().toUpperCase();
        final isAllA = nameA == 'ALL';
        final isAllB = nameB == 'ALL';
        if (isAllA != isAllB) return isAllA ? 1 : -1;
        return nameA.compareTo(nameB);
      });

    return List.generate(entries.length, (officerIdx) {
      final officerSlots = List<AllocationSlot>.from(entries[officerIdx].value)
        ..sort((a, b) {
          final w = _daySortWeight(a).compareTo(_daySortWeight(b));
          if (w != 0) return w;
          return a.scheduledDate.compareTo(b.scheduledDate);
        });
      final first = officerSlots.first;
      final officerName = first.officerName.trim();
      final isAllSupervision = officerName.toUpperCase() == 'ALL';
      final oid = (first.officerId ?? '').trim();
      final email = (oid.isNotEmpty ? officerEmailById[oid] : null) ??
          officerEmailByName[officerName.toUpperCase()] ??
          '';
      final totalCodes =
          officerSlots.fold<int>(0, (sum, s) => sum + s.staffCodes.length);
      final initial =
          officerName.isNotEmpty ? officerName.substring(0, 1).toUpperCase() : '?';

      return GlassCard(
        margin: const EdgeInsets.only(bottom: 12),
        tintColor: isAllSupervision ? GlassPalette.violet : GlassPalette.cyan,
        tintAlpha: 0.08,
        borderColor: (isAllSupervision ? GlassPalette.violet : GlassPalette.cyan)
            .withValues(alpha: 0.30),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: (isAllSupervision
                            ? GlassPalette.violet
                            : GlassPalette.cyan)
                        .withValues(alpha: 0.22),
                    border: Border.all(
                      color: (isAllSupervision
                              ? GlassPalette.violet
                              : GlassPalette.cyan)
                          .withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    initial,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: GlassPalette.accentInk(
                        context,
                        isAllSupervision
                            ? GlassPalette.violet
                            : GlassPalette.cyan,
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
                        '${officerIdx + 1}. $officerName',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.inkPrimary(context),
                        ),
                      ),
                      if (email.isNotEmpty)
                        Text(
                          email,
                          style: TextStyle(
                            fontSize: 11.2,
                            color: GlassPalette.inkSecondary(context),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    GlassPill(
                      label:
                          '${officerSlots.length} ${officerSlots.length == 1 ? 'Day' : 'Days'}',
                      color: GlassPalette.violet,
                      selected: true,
                      fontSize: 10,
                    ),
                    GlassPill(
                      label: '$totalCodes codes',
                      color: GlassPalette.cyan,
                      selected: true,
                      fontSize: 10,
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            ...List.generate(officerSlots.length, (dayIdx) {
              final slot = officerSlots[dayIdx];
              final accent = GlassPalette.accentForCategory(slot.category);
              final dateStr =
                  slot.scheduledDate.toIso8601String().split('T').first;
              final sortedSlotCodes = List<String>.from(slot.staffCodes)
                ..sort(compareStaffCodesNaturally);

              return Container(
                margin: EdgeInsets.only(
                  bottom: dayIdx == officerSlots.length - 1 ? 0 : 8,
                ),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: accent.withValues(
                    alpha: GlassPalette.isLight(context) ? 0.06 : 0.10,
                  ),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.28),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(
                      builder: (ctx, constraints) {
                        final isCompact = constraints.maxWidth < 430;
                        final dayHeader = Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: accent,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '${slot.dayOfWeek} ($dateStr)',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: GlassPalette.inkPrimary(ctx),
                                ),
                              ),
                            ),
                          ],
                        );
                        final pills = Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (slot.isManuallyPinned)
                              const GlassPill(
                                label: 'Pinned',
                                icon: Icons.push_pin_rounded,
                                color: GlassPalette.emerald,
                                selected: true,
                                fontSize: 10,
                              ),
                            GlassPill(
                              label: '${slot.staffCodes.length} codes',
                              color: GlassPalette.cyan,
                              selected: true,
                              fontSize: 10,
                            ),
                            if (!isAllSupervision)
                              GlassPill(
                                label: 'Split',
                                icon: Icons.call_split_rounded,
                                color: GlassPalette.amber,
                                selected: true,
                                fontSize: 10,
                                onTap: slot.staffCodes.isEmpty || _busy
                                    ? null
                                    : () => _openSplitSlotDialog(context, slot),
                              ),
                            if ((store.currentUser?.isAdmin ?? false) &&
                                DateGuardrail.isPastDate(
                                  slot.scheduledDate,
                                  now: widget.nowOverride,
                                ) &&
                                slot.staffCodes.isNotEmpty)
                              Builder(
                                builder: (_) {
                                  final schedType =
                                      AssessmentMercyUnlock.scheduleTypeForSlot(
                                    slot,
                                  );
                                  final slotOfficerId =
                                      (slot.officerId ?? '').trim();
                                  final activeCount =
                                      slot.staffCodes.where((raw) {
                                    final code = raw.trim().toUpperCase();
                                    return store.mercyUnlocks.any(
                                      (u) =>
                                          u.isActive(now: widget.nowOverride) &&
                                          u.matchesTarget(
                                            officerId: slotOfficerId,
                                            teacherCode: code,
                                            assessmentDate: slot.scheduledDate,
                                            scheduleType: schedType,
                                          ),
                                    );
                                  }).length;
                                  return GlassPill(
                                    label: activeCount > 0
                                        ? 'Unlock ($activeCount)'
                                        : 'Unlock',
                                    icon: activeCount > 0
                                        ? Icons.lock_open_rounded
                                        : Icons.lock_clock_rounded,
                                    color: activeCount > 0
                                        ? GlassPalette.emerald
                                        : GlassPalette.rose,
                                    selected: true,
                                    fontSize: 10,
                                    onTap: _busy
                                        ? null
                                        : () => _openUnlockSlotDialog(
                                              context,
                                              slot,
                                              teacherNameByCode,
                                            ),
                                  );
                                },
                              ),
                          ],
                        );
                        if (isCompact) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              dayHeader,
                              const SizedBox(height: 6),
                              pills,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: dayHeader),
                            const SizedBox(width: 8),
                            pills,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${slot.category.label} • ${slot.positionLabel} • ${slot.department}',
                      style: TextStyle(
                        fontSize: 11,
                        color: GlassPalette.accentInk(context, accent),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ...sortedSlotCodes.map(
                          (c) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              color: accent.withValues(alpha: 0.18),
                              border: Border.all(
                                color: accent.withValues(alpha: 0.42),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  c,
                                  style: TextStyle(
                                    color: GlassPalette.inkPrimary(context),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (!isAllSupervision && !_busy) ...[
                                  const SizedBox(width: 4),
                                  InkWell(
                                    onTap: () => store.removeCodeFromSlot(
                                      targetSlot: slot,
                                      code: c,
                                    ),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 13,
                                      color: GlassPalette.accentInk(
                                        context,
                                        accent,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        if (!isAllSupervision && assessableTeachers.isNotEmpty)
                          SizedBox(
                            width: 195,
                            child: DropdownButtonFormField<String>(
                              key: ValueKey(
                                'grp_add_${slot.id}_${slot.staffCodes.length}',
                              ),
                              initialValue: null,
                              isExpanded: true,
                              isDense: true,
                              dropdownColor: GlassPalette.surfaceDialog(context),
                              hint: Text(
                                '+ Add Code (Append)',
                                style: TextStyle(
                                  color: GlassPalette.accentInk(
                                    context,
                                    GlassPalette.cyan,
                                  ),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              style: TextStyle(
                                color: GlassPalette.inkPrimary(context),
                                fontSize: 11.5,
                              ),
                              decoration: const InputDecoration(
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                              ),
                              items: assessableTeachers
                                  .map(
                                    (t) => DropdownMenuItem<String>(
                                      value: t.code.trim().toUpperCase(),
                                      child: Text(
                                        '${t.code.trim().toUpperCase()} - ${t.name}',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: _busy
                                  ? null
                                  : (selectedCode) {
                                      if (selectedCode == null) return;
                                      _handleAppendCodeOnSlot(
                                        context: context,
                                        slot: slot,
                                        targetRowNumber: officerIdx + 1,
                                        selectedCode: selectedCode,
                                        teacherName:
                                            teacherNameByCode[selectedCode] ??
                                                selectedCode,
                                        activePlanSlots: activePlanSlots,
                                      );
                                    },
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      );
    });
  }

  Future<void> _handleAppendCodeOnSlot({
    required BuildContext context,
    required AllocationSlot slot,
    required int targetRowNumber,
    required String selectedCode,
    required String teacherName,
    required List<AllocationSlot> activePlanSlots,
  }) async {
    final store = widget.store;
    final inspection = AllocationEngine.inspectCodePlacementInDay(
      slots: activePlanSlots,
      targetSlot: slot,
      code: selectedCode,
    );

    if (inspection.alreadyInTarget) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Code $selectedCode is already in this row')),
      );
      return;
    }

    if (inspection.existingSlot != null) {
      final oldSlot = inspection.existingSlot!;
      final oldRowNum = inspection.rowNumber;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: GlassPalette.amber.withValues(alpha: 0.45)),
          ),
          title: Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: GlassPalette.accentInk(ctx, GlassPalette.amber),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Duplicate Code Detected',
                  style: TextStyle(
                    color: GlassPalette.inkPrimary(ctx),
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            'Code $selectedCode ($teacherName) is already assigned to Row $oldRowNum (${oldSlot.positionLabel}).\n\n'
            'Do you want to add it to Row $targetRowNumber (${slot.positionLabel}) and remove it from Row $oldRowNum?',
            style: TextStyle(
              color: GlassPalette.inkSecondary(ctx),
              fontSize: 13,
              height: 1.4,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.amber,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text(
                'Move Here',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      await store.appendOrMoveCodeInSlot(
        targetSlot: slot,
        code: selectedCode,
        moveFromConflict: true,
      );
      if (context.mounted) {
        final msg = AllocationWhatsAppService.buildMoveMessage(
          recipientOfficerName: slot.officerName,
          code: selectedCode,
          teacherName: teacherName,
          weekNumber: slot.weekNumber,
          dayOfWeek: slot.dayOfWeek,
          scheduledDate: slot.scheduledDate,
          positionLabel: slot.positionLabel,
          previousOfficerName: oldSlot.officerName,
          now: widget.nowOverride,
        );
        final early = AllocationWhatsAppService.isEarlyNotice(
          scheduledDate: slot.scheduledDate,
          now: widget.nowOverride,
        );
        await showWhatsAppShareSheet(
          context,
          title: 'Move Code Notice',
          message: msg,
          isEarlyNotice: early,
          subject: 'Additional Assessment Code: $selectedCode',
        );
      }
      return;
    }

    await store.appendOrMoveCodeInSlot(
      targetSlot: slot,
      code: selectedCode,
    );
  }

  Future<void> _autoGenerate(BuildContext context) async {
    if (widget.store.draftAllocations.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Push or discard your current allocation draft before regenerating.',
          ),
        ),
      );
      return;
    }
    try {
      final slots = widget.store.generateDraftAllocations();
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          title: Text(
            'Generated ${slots.length} Slots (Draft)',
            style: TextStyle(
              color: GlassPalette.inkPrimary(ctx),
              fontWeight: FontWeight.w800,
            ),
          ),
          content: Text(
            'Download the official Excel template to preview the 11-week plan. Saved as a draft until you click Push Allocation.',
            style: TextStyle(
              color: GlassPalette.inkSecondary(ctx),
              height: 1.4,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                widget.store.discardDraftAllocations();
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Successful: Generation cancelled.'),
                  ),
                );
              },
              child: const Text('Cancel Generation'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.emerald,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                Navigator.of(ctx).pop();
                setState(() => _busy = true);
                try {
                  final res =
                      await widget.store.downloadDraftAllocationsWorkbook();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Successful: Excel downloaded ($res). Draft ready to Push.',
                        ),
                      ),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Failed: $e')),
                    );
                  }
                } finally {
                  if (mounted) setState(() => _busy = false);
                }
              },
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Download Excel'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed: ${e.toString().replaceFirst('Exception: ', '')}'),
          ),
        );
      }
    }
  }

  Future<void> _confirmPushAllocations(BuildContext context) async {
    final confirmCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final isExact = confirmCtrl.text.trim() == 'COMMIT CHANGES';
          return AlertDialog(
            backgroundColor: GlassPalette.surfaceDialog(ctx),
            title: Text(
              'Confirm Push Allocation',
              style: TextStyle(
                color: GlassPalette.inkPrimary(ctx),
                fontWeight: FontWeight.w800,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Push ${widget.store.draftAllocations.length} allocation slots to the live database? Type COMMIT CHANGES in capital letters to confirm.',
                  style: TextStyle(
                    color: GlassPalette.inkSecondary(ctx),
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                GlassTextField(
                  controller: confirmCtrl,
                  hint: 'Type COMMIT CHANGES',
                  onChanged: (_) => setDlgState(() {}),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: GlassPalette.emerald,
                  foregroundColor: Colors.white,
                ),
                onPressed: !isExact
                    ? null
                    : () async {
                        Navigator.of(ctx).pop();
                        setState(() => _busy = true);
                        try {
                          final count =
                              await widget.store.pushDraftAllocations();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Successful: Pushed $count allocation slots to database.',
                                ),
                              ),
                            );
                          }
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Failed: $e')),
                            );
                          }
                        } finally {
                          if (mounted) setState(() => _busy = false);
                        }
                      },
                child: const Text('Push Allocation'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _downloadExcel(BuildContext context) async {
    final store = widget.store;
    final isPushedAllocation =
        store.draftAllocations.isEmpty && store.allocations.isNotEmpty;
    final source =
        store.allocations.isNotEmpty ? store.allocations : store.draftAllocations;
    final availableWeeks = source.map((s) => s.weekNumber).toSet().toList()
      ..sort();
    if (availableWeeks.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No allocations available to download.')),
        );
      }
      return;
    }

    var shouldShare = false;
    if (isPushedAllocation) {
      final action = await showExcelShareDialog(
        context,
        title: 'Share Allocations Excel',
        subtitle: 'JCBest_General_Allocations.xlsx',
      );
      if (action == null || !context.mounted) return;
      shouldShare = action == ExcelExportAction.shareWhatsApp;
    }

    final selectedWeeks = Set<int>.from(availableWeeks);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final allSelected = selectedWeeks.length == availableWeeks.length;
          return AlertDialog(
            backgroundColor: GlassPalette.surfaceDialog(ctx),
            title: Text(
              shouldShare
                  ? 'Select Weeks to Share'
                  : 'Select Weeks to Download',
              style: TextStyle(
                color: GlassPalette.inkPrimary(ctx),
                fontWeight: FontWeight.w800,
              ),
            ),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Only the weeks you select will be included in the exported allocations file; unselected weeks will be excluded.',
                    style: TextStyle(
                      color: GlassPalette.inkSecondary(ctx),
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      GlassPill(
                        label: allSelected ? 'Clear All' : 'Select All',
                        icon: allSelected
                            ? Icons.deselect_rounded
                            : Icons.select_all_rounded,
                        color: GlassPalette.cyan,
                        selected: true,
                        fontSize: 11,
                        onTap: () => setDlgState(() {
                          if (allSelected) {
                            selectedWeeks.clear();
                          } else {
                            selectedWeeks.addAll(availableWeeks);
                          }
                        }),
                      ),
                      const Spacer(),
                      Text(
                        '${selectedWeeks.length} / ${availableWeeks.length} selected',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: GlassPalette.inkMuted(ctx),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: availableWeeks.map((wk) {
                      final active = selectedWeeks.contains(wk);
                      return GlassPill(
                        label: 'Week $wk',
                        icon: active
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        color: GlassPalette.emerald,
                        selected: active,
                        fontSize: 12,
                        onTap: () => setDlgState(() {
                          if (active) {
                            selectedWeeks.remove(wk);
                          } else {
                            selectedWeeks.add(wk);
                          }
                        }),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: GlassPalette.emerald,
                  foregroundColor: Colors.white,
                ),
                onPressed: selectedWeeks.isEmpty
                    ? null
                    : () => Navigator.of(ctx).pop(true),
                icon: Icon(
                  shouldShare ? Icons.share_rounded : Icons.download_rounded,
                  size: 18,
                ),
                label: Text(
                  shouldShare
                      ? 'Share (${selectedWeeks.length})'
                      : 'Download (${selectedWeeks.length})',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true || selectedWeeks.isEmpty) return;

    setState(() => _busy = true);
    try {
      final result = await widget.store.downloadAllocationsWorkbook(
        weekNumbers: selectedWeeks,
        share: shouldShare,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result)),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _uploadEditedExcel(BuildContext context) async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['xlsx'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) return;
    final bytes = picked.files.first.bytes;
    if (bytes == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not read file bytes.')),
        );
      }
      return;
    }

    final diff = widget.store.previewExcelImport(bytes);
    if (!context.mounted) return;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.75,
        maxChildSize: 0.92,
        minChildSize: 0.45,
        builder: (_, scrollCtrl) => GlassCard(
          borderRadius: 28,
          tintColor: GlassPalette.surfaceDialog(ctx),
          tintAlpha: 0.96,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Excel Allocation Import Preview',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: GlassPalette.inkPrimary(ctx),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  GlassPill(
                    label: '${diff.parsedSlots.length} Parsed Slots',
                    color: GlassPalette.cyan,
                    selected: true,
                  ),
                  GlassPill(
                    label: '${diff.modifiedCount} Modified',
                    color: GlassPalette.amber,
                    selected: true,
                  ),
                  GlassPill(
                    label: '${diff.addedCount} Added',
                    color: GlassPalette.emerald,
                  ),
                  GlassPill(
                    label: '${diff.removedCount} Removed',
                    color: GlassPalette.rose,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  children: [
                    if (diff.errorIssues.isNotEmpty) ...[
                      Text(
                        'ERRORS (${diff.errorIssues.length}) — Fix in Excel before applying:',
                        style: const TextStyle(
                          color: GlassPalette.rose,
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ...diff.errorIssues.map(
                        (issue) => _ImportIssueCard(issue: issue),
                      ),
                      const SizedBox(height: 10),
                    ] else if (diff.errors.isNotEmpty) ...[
                      const Text(
                        'ERRORS (Fix in Excel before applying):',
                        style: TextStyle(
                          color: GlassPalette.rose,
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 4),
                      ...diff.errors.map(
                        (e) => Text(
                          '• $e',
                          style: const TextStyle(
                            color: GlassPalette.rose,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (diff.warningIssues.isNotEmpty) ...[
                      Text(
                        'WARNINGS (${diff.warningIssues.length}):',
                        style: const TextStyle(
                          color: GlassPalette.amber,
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ...diff.warningIssues.take(25).map(
                            (issue) => _ImportIssueCard(issue: issue),
                          ),
                      const SizedBox(height: 10),
                    ] else if (diff.warnings.isNotEmpty) ...[
                      const Text(
                        'WARNINGS:',
                        style: TextStyle(
                          color: GlassPalette.amber,
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 4),
                      ...diff.warnings.take(20).map(
                            (w) => Text(
                              '• $w',
                              style: const TextStyle(
                                color: GlassPalette.amber,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      const SizedBox(height: 10),
                    ],
                    if (diff.diffs.isEmpty && !diff.hasErrors)
                      Text(
                        'No changes detected compared to current live allocations.',
                        style: TextStyle(color: GlassPalette.inkSecondary(ctx)),
                      )
                    else
                      ...diff.diffs.take(50).map((d) {
                        final color = switch (d.type) {
                          AllocationDiffType.added => GlassPalette.emerald,
                          AllocationDiffType.modified => GlassPalette.amber,
                          AllocationDiffType.removed => GlassPalette.rose,
                        };
                        return GlassCard(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          tintColor: color,
                          tintAlpha: 0.10,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${d.type.name.toUpperCase()} • Wk ${d.slot.weekNumber} ${d.slot.dayOfWeek} • ${d.slot.officerName}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: GlassPalette.accentInk(ctx, color),
                                ),
                              ),
                              if (d.previousSlot != null)
                                Text(
                                  'Was: ${d.previousSlot!.officerName} -> [${d.previousSlot!.staffCodes.join(', ')}]',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: GlassPalette.inkMuted(ctx),
                                  ),
                                ),
                              Text(
                                'Now: ${d.slot.officerName} -> [${d.slot.staffCodes.join(', ')}]',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: GlassPalette.inkPrimary(ctx),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GlassPalette.emerald,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: diff.hasErrors || diff.parsedSlots.isEmpty
                        ? null
                        : () async {
                            final confirmed = await showGlassConfirmDialog(
                              ctx,
                              title: 'Apply Edited Allocations?',
                              message:
                                  'This will live-sync ${diff.parsedSlots.length} allocation slot(s) across the school.',
                              confirmLabel: 'Apply & Sync',
                              confirmColor: GlassPalette.emerald,
                              icon: Icons.cloud_done_rounded,
                            );
                            if (!confirmed || !ctx.mounted) return;
                            Navigator.of(ctx).pop();
                            await widget.store
                                .applyImportedAllocations(diff.parsedSlots);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Successful: Synced ${diff.parsedSlots.length} updated allocation slots live!',
                                  ),
                                ),
                              );
                            }
                          },
                    icon: const Icon(Icons.cloud_done_rounded, size: 18),
                    label: const Text(
                      'Apply & Live-Sync',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openAssignCodeDialog(BuildContext context) async {
    final store = widget.store;
    final officers = store.allProfiles
        .where((p) => p.isEligibleForAllocation)
        .toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    final staffList = store.staffRegistry
        .where((s) => s.active)
        .toList()
      ..sort((a, b) => compareStaffCodesNaturally(a.staffCode, b.staffCode));

    if (officers.isEmpty || staffList.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Failed: Need at least one active Directorate officer and active teacher.',
          ),
        ),
      );
      return;
    }

    const days = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Night',
      'Saturday',
    ];

    int week = _selectedWeek.clamp(1, 11);
    String day = days.contains(_selectedDay) ? _selectedDay! : 'Monday';
    UserProfile targetOfficer = officers.first;
    StaffMember selectedStaff = staffList.first;
    bool working = false;

    final planSlots = store.draftAllocations.isNotEmpty
        ? store.draftAllocations
        : store.allocations;

    String? findCurrentHolder(int w, String d, String code) {
      final normCode = code.trim().toUpperCase();
      for (final s in planSlots) {
        if (s.weekNumber == w &&
            s.dayOfWeek.toLowerCase() == d.toLowerCase() &&
            s.staffCodes.any((c) => c.trim().toUpperCase() == normCode)) {
          return s.officerName;
        }
      }
      return null;
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final currentHolder =
              findCurrentHolder(week, day, selectedStaff.staffCode);
          final deptDisplay = selectedStaff.effectiveDepartment();

          return Dialog(
            backgroundColor: GlassPalette.surfaceDialog(ctx),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: BorderSide(color: GlassPalette.amber.withValues(alpha: 0.4)),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.person_add_alt_1_rounded,
                          color: GlassPalette.accentInk(ctx, GlassPalette.amber),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Move Teacher Code',
                            style: TextStyle(
                              color: GlassPalette.inkPrimary(ctx),
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Assigns a teacher code to an officer on a specific week & day. If held by another officer that day, it moves automatically and recalculates counts.',
                      style: TextStyle(
                        color: GlassPalette.inkMuted(ctx),
                        fontSize: 11.5,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: week,
                            dropdownColor: GlassPalette.surfaceDialog(ctx),
                            style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                            decoration: InputDecoration(
                              labelText: 'Week',
                              labelStyle: TextStyle(
                                color: GlassPalette.inkMuted(ctx),
                              ),
                              border: const OutlineInputBorder(),
                            ),
                            items: List.generate(
                              11,
                              (i) => DropdownMenuItem(
                                value: i + 1,
                                child: Text('Week ${i + 1}'),
                              ),
                            ),
                            onChanged: working
                                ? null
                                : (v) => setDlgState(() {
                                      if (v != null) week = v;
                                    }),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: day,
                            dropdownColor: GlassPalette.surfaceDialog(ctx),
                            style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                            decoration: InputDecoration(
                              labelText: 'Day',
                              labelStyle: TextStyle(
                                color: GlassPalette.inkMuted(ctx),
                              ),
                              border: const OutlineInputBorder(),
                            ),
                            items: days
                                .map(
                                  (d) => DropdownMenuItem(
                                    value: d,
                                    child: Text(d),
                                  ),
                                )
                                .toList(),
                            onChanged: working
                                ? null
                                : (v) => setDlgState(() {
                                      if (v != null) day = v;
                                    }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<UserProfile>(
                      initialValue: targetOfficer,
                      isExpanded: true,
                      dropdownColor: GlassPalette.surfaceDialog(ctx),
                      style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                      decoration: InputDecoration(
                        labelText: 'Target Directorate Officer',
                        labelStyle: TextStyle(color: GlassPalette.inkMuted(ctx)),
                        border: const OutlineInputBorder(),
                      ),
                      items: officers
                          .map(
                            (o) => DropdownMenuItem(
                              value: o,
                              child: Text(
                                o.fullName,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: working
                          ? null
                          : (v) => setDlgState(() {
                                if (v != null) targetOfficer = v;
                              }),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<StaffMember>(
                      initialValue: selectedStaff,
                      isExpanded: true,
                      dropdownColor: GlassPalette.surfaceDialog(ctx),
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(ctx),
                        fontSize: 13,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Teacher Code & Name',
                        labelStyle: TextStyle(color: GlassPalette.inkMuted(ctx)),
                        border: const OutlineInputBorder(),
                      ),
                      items: staffList
                          .map(
                            (s) => DropdownMenuItem(
                              value: s,
                              child: Text(
                                '${s.staffCode} • ${s.name}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: working
                          ? null
                          : (v) => setDlgState(() {
                                if (v != null) selectedStaff = v;
                              }),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: GlassPalette.cyan.withValues(alpha: 0.10),
                        border: Border.all(
                          color: GlassPalette.cyan.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Department: ${deptDisplay.isEmpty ? 'General' : deptDisplay} • ${selectedStaff.inferCategory().label}',
                            style: const TextStyle(
                              color: GlassPalette.cyan,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (currentHolder != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Currently held on Wk $week $day by: $currentHolder (will move & recalculate)',
                              style: const TextStyle(
                                color: GlassPalette.amber,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed:
                              working ? null : () => Navigator.of(ctx).pop(),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: GlassPalette.amber,
                            foregroundColor: GlassPalette.bgDeep,
                          ),
                          onPressed: working
                              ? null
                              : () async {
                                  final confirmMsg = currentHolder != null
                                      ? 'Move code ${selectedStaff.staffCode} (${selectedStaff.name}) from $currentHolder to ${targetOfficer.fullName} on Week $week ($day) and recalculate allocations?'
                                      : 'Assign code ${selectedStaff.staffCode} (${selectedStaff.name}) to ${targetOfficer.fullName} on Week $week ($day)?';
                                  final confirmed =
                                      await showGlassConfirmDialog(
                                    ctx,
                                    title: 'Confirm Code Assignment',
                                    message: confirmMsg,
                                    confirmLabel: 'Yes, Assign',
                                    confirmColor: GlassPalette.amber,
                                    icon: Icons.person_add_alt_1_rounded,
                                  );
                                  if (!confirmed || !ctx.mounted) return;
                                  setDlgState(() => working = true);
                                  try {
                                    await store.assignCodeToOfficerInPlan(
                                      weekNumber: week,
                                      dayOfWeek: day,
                                      code: selectedStaff.staffCode,
                                      targetOfficer: targetOfficer,
                                      staff: selectedStaff,
                                    );
                                    if (mounted) {
                                      setState(() {
                                        _selectedWeek = week;
                                      });
                                    }
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                    if (context.mounted) {
                                      final schedDate =
                                          DateGuardrail.scheduledDateFor(
                                        termStartDate:
                                            store.config.termStartDate,
                                        weekNumber: week,
                                        dayOfWeek: day,
                                      );
                                      final msg = AllocationWhatsAppService
                                          .buildMoveMessage(
                                        recipientOfficerName:
                                            targetOfficer.fullName,
                                        code: selectedStaff.staffCode,
                                        teacherName: selectedStaff.name,
                                        weekNumber: week,
                                        dayOfWeek: day,
                                        scheduledDate: schedDate,
                                        previousOfficerName: currentHolder,
                                        now: widget.nowOverride,
                                      );
                                      final early = AllocationWhatsAppService
                                          .isEarlyNotice(
                                        scheduledDate: schedDate,
                                        now: widget.nowOverride,
                                      );
                                      await showWhatsAppShareSheet(
                                        context,
                                        title: 'Move Code Notice',
                                        message: msg,
                                        isEarlyNotice: early,
                                        subject:
                                            'Additional Assessment Code: ${selectedStaff.staffCode}',
                                      );
                                    }
                                  } catch (e) {
                                    setDlgState(() => working = false);
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(content: Text('Failed: $e')),
                                      );
                                    }
                                  }
                                },
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: Text(
                            working ? 'Saving...' : 'Assign / Move',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openUnlockSlotDialog(
    BuildContext context,
    AllocationSlot slot,
    Map<String, String> teacherNameByCode,
  ) async {
    final store = widget.store;
    if (!(store.currentUser?.isAdmin ?? false)) return;
    final now = widget.nowOverride;
    final officerId = (slot.officerId ?? '').trim();
    final officerUpper = slot.officerName.trim().toUpperCase();
    final schedType = AssessmentMercyUnlock.scheduleTypeForSlot(slot);
    final dateLabel = DateGuardrail.formatDayAndDate(
      slot.scheduledDate,
      dayLabel: slot.dayOfWeek,
    );

    final selectedCodes = <String>{};
    var saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          bool isSubmitted(String code) {
            return store.submissions.any((s) {
              final sameOff =
                  (officerId.isNotEmpty && s.officerId == officerId) ||
                      s.officerName.trim().toUpperCase() == officerUpper;
              final sameCode = s.teacherCode.trim().toUpperCase() == code;
              final sameSlot = s.allocationId == slot.id ||
                  (s.weekNumber == slot.weekNumber &&
                      s.dayOfWeek.toLowerCase() ==
                          slot.dayOfWeek.toLowerCase() &&
                      s.category == slot.category);
              return sameOff && sameCode && sameSlot;
            });
          }

          AssessmentMercyUnlock? activeUnlockFor(String code) {
            for (final u in store.mercyUnlocks) {
              if (!u.isActive(now: now)) continue;
              if (u.matchesTarget(
                officerId: officerId,
                teacherCode: code,
                assessmentDate: slot.scheduledDate,
                scheduleType: schedType,
              )) {
                return u;
              }
            }
            return null;
          }

          final normalizedCodes = slot.staffCodes
              .map((c) => c.trim().toUpperCase())
              .where((c) => c.isNotEmpty)
              .toList()
            ..sort(compareStaffCodesNaturally);
          final lockableCodes = normalizedCodes
              .where((c) => !isSubmitted(c) && activeUnlockFor(c) == null)
              .toList();
          final allSelected = lockableCodes.isNotEmpty &&
              lockableCodes.every(selectedCodes.contains);

          return AlertDialog(
            backgroundColor: GlassPalette.surfaceDialog(ctx),
            title: Text(
              'Unlock Missed Codes • ${slot.officerName}',
              style: TextStyle(
                color: GlassPalette.inkPrimary(ctx),
                fontWeight: FontWeight.w800,
              ),
            ),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Week ${slot.weekNumber} • $dateLabel (${slot.category.label})',
                    style: TextStyle(
                      color: GlassPalette.accentInk(ctx, GlassPalette.cyan),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Select the missed teacher code(s) to reopen for 48 hours on this original date.',
                    style: TextStyle(
                      color: GlassPalette.inkSecondary(ctx),
                      fontSize: 12,
                    ),
                  ),
                  if (lockableCodes.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      activeColor: GlassPalette.amber,
                      value: allSelected,
                      title: Text(
                        'Select All Locked Codes (${lockableCodes.length})',
                        style: TextStyle(
                          color: GlassPalette.inkPrimary(ctx),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onChanged: saving
                          ? null
                          : (v) {
                              setDlgState(() {
                                if (v ?? false) {
                                  selectedCodes.addAll(lockableCodes);
                                } else {
                                  selectedCodes.removeAll(lockableCodes);
                                }
                              });
                            },
                    ),
                  ],
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: SingleChildScrollView(
                      child: Column(
                        children: normalizedCodes.map((code) {
                          final submitted = isSubmitted(code);
                          final unlock = activeUnlockFor(code);
                          final tName =
                              teacherNameByCode[code] ?? 'Teacher $code';
                          final checked = selectedCodes.contains(code);

                          return InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: (submitted || unlock != null || saving)
                                ? null
                                : () {
                                    setDlgState(() {
                                      if (checked) {
                                        selectedCodes.remove(code);
                                      } else {
                                        selectedCodes.add(code);
                                      }
                                    });
                                  },
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                color: GlassPalette.subtleTileBg(ctx),
                                border: Border.all(
                                  color: (submitted || unlock != null
                                          ? GlassPalette.emerald
                                          : GlassPalette.rose)
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                              children: [
                                if (!submitted && unlock == null)
                                  Checkbox(
                                    value: checked,
                                    activeColor: GlassPalette.amber,
                                    onChanged: saving
                                        ? null
                                        : (v) {
                                            setDlgState(() {
                                              if (v ?? false) {
                                                selectedCodes.add(code);
                                              } else {
                                                selectedCodes.remove(code);
                                              }
                                            });
                                          },
                                  )
                                else
                                  Padding(
                                    padding:
                                        const EdgeInsets.symmetric(horizontal: 10),
                                    child: Icon(
                                      Icons.check_circle_rounded,
                                      color: GlassPalette.accentInk(
                                        ctx,
                                        GlassPalette.emerald,
                                      ),
                                      size: 18,
                                    ),
                                  ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '$tName ($code)',
                                        style: TextStyle(
                                          color: GlassPalette.inkPrimary(ctx),
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        submitted
                                            ? 'Already Submitted'
                                            : (unlock != null
                                                ? 'Unlocked • Expires in ${unlock.remainingLabel(now: now)}'
                                                : 'Missed (Locked)'),
                                        style: TextStyle(
                                          color: submitted || unlock != null
                                              ? GlassPalette.emerald
                                              : GlassPalette.rose,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (unlock != null)
                                  TextButton(
                                    onPressed: saving
                                        ? null
                                        : () async {
                                            setDlgState(() => saving = true);
                                            try {
                                              await store
                                                  .relockMissedAssessment(
                                                unlock.id,
                                              );
                                              if (mounted) setState(() {});
                                            } finally {
                                              if (ctx.mounted) {
                                                setDlgState(
                                                  () => saving = false,
                                                );
                                              }
                                            }
                                          },
                                    child: const Text('Relock'),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                child: const Text('Close'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: GlassPalette.emerald,
                  foregroundColor: Colors.white,
                ),
                onPressed: saving || selectedCodes.isEmpty
                    ? null
                    : () async {
                        setDlgState(() => saving = true);
                        try {
                          await store.unlockMissedAssessments(
                            targets: [
                              for (final code in selectedCodes)
                                (slot: slot, teacherCode: code),
                            ],
                            now: now,
                          );
                          if (mounted) setState(() {});
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        } finally {
                          if (ctx.mounted) setDlgState(() => saving = false);
                        }
                      },
                icon: const Icon(Icons.lock_open_rounded, size: 16),
                label: Text('Unlock Selected (${selectedCodes.length})'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openSplitSlotDialog(
    BuildContext context,
    AllocationSlot slot,
  ) async {
    final store = widget.store;
    final candidates = store.allProfiles
        .where(
          (p) =>
              p.isDirectorateOfficer &&
              p.isEligibleForAllocation &&
              p.id != slot.officerId &&
              p.fullName.trim().toUpperCase() !=
                  slot.officerName.trim().toUpperCase(),
        )
        .toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));

    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Failed: No other active Directorate officers available to split among.',
          ),
        ),
      );
      return;
    }

    final selectedIds = candidates.map((c) => c.id).toSet();
    bool splitting = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => Dialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: GlassPalette.amber.withValues(alpha: 0.45)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.call_split_rounded,
                        color: GlassPalette.accentInk(ctx, GlassPalette.amber),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Split ${slot.officerName}\'s Day Allocation',
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(ctx),
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Week ${slot.weekNumber} • ${slot.dayOfWeek} • ${slot.staffCodes.length} codes will be unassigned from ${slot.officerName} and distributed 1-per-round across the selected officers.',
                    style: TextStyle(
                      color: GlassPalette.inkSecondary(ctx),
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: GlassPalette.cyan.withValues(alpha: 0.08),
                      border: Border.all(
                        color: GlassPalette.cyan.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      'Department-Aware Affinity: Same department officers first; otherwise closest group (Languages ↔ Social Sciences, Life Sciences ↔ Physical Sciences) randomized fairly.',
                      style: TextStyle(
                        color: GlassPalette.accentInk(ctx, GlassPalette.cyan),
                        fontSize: 11,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Eligible Officers (${selectedIds.length}/${candidates.length})',
                        style: TextStyle(
                          color: GlassPalette.inkPrimary(ctx),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Row(
                        children: [
                          TextButton(
                            onPressed: splitting
                                ? null
                                : () => setDlgState(() {
                                      selectedIds.addAll(
                                        candidates.map((c) => c.id),
                                      );
                                    }),
                            child: const Text('All'),
                          ),
                          TextButton(
                            onPressed: splitting
                                ? null
                                : () => setDlgState(() => selectedIds.clear()),
                            child: const Text('Clear'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 210),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: GlassPalette.subtleTileBg(ctx),
                      border: Border.all(
                        color: GlassPalette.subtleTileBorder(ctx),
                      ),
                    ),
                    child: ListView(
                      shrinkWrap: true,
                      children: candidates.map((o) {
                        final checked = selectedIds.contains(o.id);
                        return CheckboxListTile(
                          dense: true,
                          value: checked,
                          activeColor: GlassPalette.amber,
                          title: Text(
                            o.fullName,
                            style: TextStyle(
                              color: GlassPalette.inkPrimary(ctx),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onChanged: splitting
                              ? null
                              : (v) => setDlgState(() {
                                    if (v == true) {
                                      selectedIds.add(o.id);
                                    } else {
                                      selectedIds.remove(o.id);
                                    }
                                  }),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed:
                            splitting ? null : () => Navigator.of(ctx).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GlassPalette.amber,
                          foregroundColor: GlassPalette.bgDeep,
                        ),
                        onPressed: splitting || selectedIds.isEmpty
                            ? null
                            : () async {
                                final chosen = candidates
                                    .where((c) => selectedIds.contains(c.id))
                                    .toList();
                                final confirmed = await showGlassConfirmDialog(
                                  ctx,
                                  title: 'Confirm Allocation Split',
                                  message:
                                      'Unassign ${slot.officerName} (${slot.staffCodes.length} code(s)) on Week ${slot.weekNumber} (${slot.dayOfWeek}) and split across ${chosen.length} officer(s)?',
                                  confirmLabel: 'Yes, Split Now',
                                  confirmColor: GlassPalette.amber,
                                  icon: Icons.call_split_rounded,
                                );
                                if (!confirmed || !ctx.mounted) return;
                                setDlgState(() => splitting = true);
                                try {
                                  final dist =
                                      await store.splitOfficerAllocationSlot(
                                    sourceSlot: slot,
                                    eligibleOfficers: chosen,
                                  );
                                  if (ctx.mounted) Navigator.of(ctx).pop();
                                  if (context.mounted) {
                                    final teacherNameByCode = <String, String>{
                                      for (final st in store.staffRegistry)
                                        if (st.staffCode.trim().isNotEmpty)
                                          st.staffCode.trim().toUpperCase():
                                              st.name.trim(),
                                    };
                                    final msg = AllocationWhatsAppService
                                        .buildSplitMessage(
                                      sourceSlot: slot,
                                      assignmentsByOfficer: dist,
                                      teacherNameByCode: teacherNameByCode,
                                      now: widget.nowOverride,
                                    );
                                    final early = AllocationWhatsAppService
                                        .isEarlyNotice(
                                      scheduledDate: slot.scheduledDate,
                                      now: widget.nowOverride,
                                    );
                                    await showWhatsAppShareSheet(
                                      context,
                                      title: 'Split Allocation Notice',
                                      message: msg,
                                      isEarlyNotice: early,
                                      subject:
                                          'Allocation Split Update — Week ${slot.weekNumber} ${slot.dayOfWeek}',
                                    );
                                  }
                                } catch (e) {
                                  setDlgState(() => splitting = false);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Failed: $e')),
                                    );
                                  }
                                }
                              },
                        icon: const Icon(Icons.call_split_rounded, size: 18),
                        label: Text(
                          splitting ? 'Splitting...' : 'Confirm Split',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openRebalanceDialog(BuildContext context) async {
    final store = widget.store;
    final totalWeeks = store.config.totalWeeks.clamp(1, 11);
    var fromWeek = _selectedWeek.clamp(1, totalWeeks);

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: GlassPalette.cyan.withValues(alpha: 0.35)),
          ),
          title: Row(
            children: [
              Icon(
                Icons.tune_rounded,
                color: GlassPalette.accentInk(ctx, GlassPalette.cyan),
              ),
              const SizedBox(width: 8),
              Text(
                'Rebalance Future Weeks',
                style: TextStyle(
                  color: GlassPalette.inkPrimary(ctx),
                  fontSize: 16,
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Locks earlier weeks & pinned slots, then rebalances from:',
                style: TextStyle(
                  color: GlassPalette.inkMuted(ctx),
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: fromWeek,
                dropdownColor: GlassPalette.surfaceDialog(ctx),
                style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                decoration: const InputDecoration(labelText: 'Start Week'),
                items: List.generate(
                  totalWeeks,
                  (i) => DropdownMenuItem(
                    value: i + 1,
                    child: Text('Week ${i + 1}'),
                  ),
                ),
                onChanged: (v) {
                  if (v != null) setDlg(() => fromWeek = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.cyan,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: () {
                try {
                  final res =
                      store.rebalanceFutureAllocations(fromWeek: fromWeek);
                  Navigator.of(ctx).pop();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Rebalanced from Week $fromWeek into Draft (${res.allSlots.length} slots, ${res.warnings.length} warnings).',
                        ),
                      ),
                    );
                  }
                } catch (e) {
                  Navigator.of(ctx).pop();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Failed: $e')),
                    );
                  }
                }
              },
              icon: const Icon(Icons.tune_rounded, size: 17),
              label: const Text(
                'Rebalance',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openAuditSheet(BuildContext context) async {
    final audit = widget.store.computeAllocationAudit();
    final ledgers = audit.effortSummaryByOfficer.values.toList()
      ..sort((a, b) => a.officerName.compareTo(b.officerName));

    double maxSdu = 0;
    double minSdu = double.infinity;
    for (final l in ledgers) {
      if (l.totalSDU > maxSdu) maxSdu = l.totalSDU;
      if (l.totalSDU < minSdu) minSdu = l.totalSDU;
    }
    final spread = ledgers.isEmpty ? 0.0 : (maxSdu - minSdu);
    final uncovered = audit.coverageReport.uncoveredTeacherCodes;
    final duplicates = audit.coverageReport.duplicateCodesPerDay;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.78,
        maxChildSize: 0.94,
        minChildSize: 0.45,
        builder: (ctx, scrollCtrl) => Container(
          decoration: BoxDecoration(
            color: GlassPalette.surfaceDialog(ctx),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(
              color: GlassPalette.emerald.withValues(alpha: 0.35),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.analytics_outlined,
                    color: GlassPalette.accentInk(ctx, GlassPalette.emerald),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Effort & Coverage Audit',
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(ctx),
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      color: GlassPalette.inkMuted(ctx),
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
                    label: '${audit.allSlots.length} Slots',
                    color: GlassPalette.cyan,
                    selected: true,
                  ),
                  GlassPill(
                    label: '${uncovered.length} Uncovered',
                    color: uncovered.isEmpty
                        ? GlassPalette.emerald
                        : GlassPalette.rose,
                    selected: true,
                  ),
                  GlassPill(
                    label: '${duplicates.length} Daily Duplicates',
                    color: duplicates.isEmpty
                        ? GlassPalette.emerald
                        : GlassPalette.rose,
                    selected: true,
                  ),
                  GlassPill(
                    label: 'SDU Spread: ${spread.toStringAsFixed(2)}',
                    color: GlassPalette.amber,
                    selected: true,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  children: [
                    if (audit.warnings.isNotEmpty) ...[
                      GlassCard(
                        margin: const EdgeInsets.only(bottom: 12),
                        tintColor: GlassPalette.amber,
                        tintAlpha: 0.12,
                        borderColor:
                            GlassPalette.amber.withValues(alpha: 0.45),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Warnings',
                              style: TextStyle(
                                color: GlassPalette.amber,
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 6),
                            ...audit.warnings.map(
                              (w) => Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  '• $w',
                                  style: TextStyle(
                                    color: GlassPalette.inkPrimary(ctx),
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (uncovered.isNotEmpty) ...[
                      GlassCard(
                        margin: const EdgeInsets.only(bottom: 12),
                        tintColor: GlassPalette.rose,
                        tintAlpha: 0.12,
                        borderColor: GlassPalette.rose.withValues(alpha: 0.45),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Uncovered Teacher Codes',
                              style: TextStyle(
                                color: GlassPalette.rose,
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: uncovered
                                  .map(
                                    (c) => GlassPill(
                                      label: c,
                                      color: GlassPalette.rose,
                                      fontSize: 10.5,
                                    ),
                                  )
                                  .toList(),
                            ),
                          ],
                        ),
                      ),
                    ],
                    ...ledgers.map((l) {
                      final covPct = audit.coverageReport
                              .coveragePercentByOfficer[l.officerId] ??
                          0.0;
                      return GlassCard(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        tintColor: l.isResident
                            ? GlassPalette.emerald
                            : GlassPalette.cyan,
                        tintAlpha: 0.08,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    l.officerName,
                                    style: TextStyle(
                                      color: GlassPalette.inkPrimary(ctx),
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                                GlassPill(
                                  label:
                                      l.isResident ? 'On School' : 'Off School',
                                  color: l.isResident
                                      ? GlassPalette.emerald
                                      : GlassPalette.amber,
                                  selected: true,
                                  fontSize: 10,
                                ),
                                const SizedBox(width: 6),
                                GlassPill(
                                  label:
                                      'Total: ${l.totalSDU.toStringAsFixed(2)} SDU',
                                  color: GlassPalette.cyan,
                                  selected: true,
                                  fontSize: 10,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Weekday: ${l.weekdaySDU.toStringAsFixed(2)} (${l.weekdayShifts}d) • '
                              'Sat: ${l.saturdaySDU.toStringAsFixed(2)} (${l.saturdayShifts}) • '
                              'Night: ${l.nightSDU.toStringAsFixed(2)} (${l.nightShifts}) • '
                              'Coverage: ${covPct.toStringAsFixed(1)}%',
                              style: TextStyle(
                                color: GlassPalette.inkMuted(ctx),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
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
          ),
        ),
      ),
    );
  }
}

class _ImportIssueCard extends StatelessWidget {
  const _ImportIssueCard({required this.issue});

  final AllocationImportIssue issue;

  @override
  Widget build(BuildContext context) {
    final isError = issue.severity == AllocationIssueSeverity.error;
    final color = isError ? GlassPalette.rose : GlassPalette.amber;

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      tintColor: color,
      tintAlpha: 0.12,
      borderColor: color.withValues(alpha: 0.42),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isError ? Icons.error_outline_rounded : Icons.warning_amber_rounded,
                color: color,
                size: 16,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  issue.locationLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          if (issue.foundValue.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Found: "${issue.foundValue}"',
              style: TextStyle(
                fontSize: 11.5,
                color: GlassPalette.inkMuted(context),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            issue.problem,
            style: TextStyle(
              fontSize: 12,
              color: GlassPalette.inkPrimary(context),
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Fix: ${issue.recommendation}',
            style: TextStyle(
              fontSize: 11.5,
              color: GlassPalette.accentInk(context, GlassPalette.cyan),
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}
