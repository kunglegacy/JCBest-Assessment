import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../utils/staff_code_sorter.dart';
import '../widgets/glass_widgets.dart';

enum _ColumnStatus {
  submitted,
  absent,
  active,
  missedLocked,
  unlockedUnused,
  unlockedUsed,
}

class _OfficerColumnItem {
  const _OfficerColumnItem({
    required this.slot,
    required this.teacherCode,
    required this.teacherName,
    required this.scheduleType,
    required this.status,
    this.unlock,
    this.submission,
  });

  final AllocationSlot slot;
  final String teacherCode;
  final String teacherName;
  final String scheduleType;
  final _ColumnStatus status;
  final AssessmentMercyUnlock? unlock;
  final AssessmentSubmission? submission;
}

/// Dedicated Admin "Excel / Assessment Unlock" management screen.
/// Lets Admins choose an Officer + Assessment Week, view every assigned
/// column/date with live status badges (`Submitted`, `Active`, `Missed / Locked`,
/// `Unlocked`, `Used`), grant single-use 48-hour unlocks with physical reason
/// notes, and revoke unused unlocks.
class AdminExcelUnlocksScreen extends StatefulWidget {
  const AdminExcelUnlocksScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AdminExcelUnlocksScreen> createState() =>
      _AdminExcelUnlocksScreenState();
}

class _AdminExcelUnlocksScreenState extends State<AdminExcelUnlocksScreen> {
  String? _selectedOfficerId;
  int? _selectedWeek;
  String _statusFilter = 'all'; // all | missed | unlocked | active | submitted
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final officers = store.allProfiles
        .where((p) => p.isDirectorateOfficer && !p.isSuspended)
        .toList()
      ..sort((a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()));

    final selectedOfficer = officers.isEmpty
        ? null
        : officers.cast<UserProfile?>().firstWhere(
              (o) => o!.id == _selectedOfficerId,
              orElse: () => officers.first,
            );

    final officerSlots = selectedOfficer == null
        ? const <AllocationSlot>[]
        : store.allocations.where((s) {
            final oid = (s.officerId ?? '').trim();
            if (oid.isNotEmpty && oid == selectedOfficer.id) return true;
            return s.officerName.trim().toUpperCase() ==
                selectedOfficer.fullName.trim().toUpperCase();
          }).toList();

    final availableWeeks = officerSlots
        .map((s) => s.weekNumber)
        .toSet()
        .toList()
      ..sort();

    final activeWeek = availableWeeks.isEmpty
        ? store.effectiveCurrentWeek
        : (availableWeeks.contains(_selectedWeek)
            ? _selectedWeek!
            : (availableWeeks.contains(store.effectiveCurrentWeek)
                ? store.effectiveCurrentWeek
                : availableWeeks.first));

    // Lookup maps for staff names
    final staffByCode = <String, String>{};
    for (final s in store.staffRegistry) {
      final c = s.staffCode.trim().toUpperCase();
      if (c.isNotEmpty) staffByCode[c] = s.name.trim();
      final nc = s.nightCode.trim().toUpperCase();
      if (nc.isNotEmpty) staffByCode[nc] = s.name.trim();
    }
    for (final t in store.teachers) {
      final c = t.code.trim().toUpperCase();
      if (c.isNotEmpty && !staffByCode.containsKey(c)) {
        staffByCode[c] = t.name.trim();
      }
    }

    // Build flattened column items for selected officer + week
    final weekSlots =
        officerSlots.where((s) => s.weekNumber == activeWeek).toList();
    final items = <_OfficerColumnItem>[];
    final seenKeys = <String>{};
    final now = DateTime.now();

    for (final slot in weekSlots) {
      final scheduleType = AssessmentMercyUnlock.scheduleTypeForSlot(slot);
      final slotDate = DateGuardrail.dateOnly(slot.scheduledDate);
      final sortedCodes = StaffCodeSorter.sortedCodes(slot.staffCodes);

      for (final rawCode in sortedCodes) {
        final code = rawCode.trim().toUpperCase();
        if (code.isEmpty) continue;
        final dedupeKey =
            '${DateGuardrail.formatYmd(slotDate)}|$scheduleType|$code';
        if (!seenKeys.add(dedupeKey)) continue;

        final sub = store.submissions.cast<AssessmentSubmission?>().firstWhere(
              (s) {
                if (s == null || s.weekNumber != activeWeek) return false;
                final officerMatch = (selectedOfficer != null &&
                        s.officerId == selectedOfficer.id) ||
                    s.officerName.trim().toUpperCase() ==
                        (selectedOfficer?.fullName ?? '').trim().toUpperCase();
                if (!officerMatch) return false;
                if (s.teacherCode.trim().toUpperCase() != code) return false;
                if (scheduleType == 'night') {
                  return s.category == AssessmentCategory.nightSchool ||
                      s.dayOfWeek.trim().toLowerCase() == 'night';
                }
                if (scheduleType == 'saturday') {
                  return s.category == AssessmentCategory.saturdaySchool ||
                      s.dayOfWeek.trim().toLowerCase().contains('sat');
                }
                return s.dayOfWeek.trim().toLowerCase() ==
                        slot.dayOfWeek.trim().toLowerCase() &&
                    s.category != AssessmentCategory.nightSchool &&
                    s.category != AssessmentCategory.saturdaySchool;
              },
              orElse: () => null,
            );

        final matchingUnlock = selectedOfficer == null
            ? null
            : store.mercyUnlocks.cast<AssessmentMercyUnlock?>().firstWhere(
                  (u) =>
                      u != null &&
                      u.matchesTarget(
                        officerId: selectedOfficer.id,
                        teacherCode: code,
                        assessmentDate: slotDate,
                        scheduleType: scheduleType,
                      ),
                  orElse: () => null,
                );

        final isPast = DateGuardrail.isPastDate(slotDate, now: now);

        _ColumnStatus status;
        if (sub != null && sub.isAbsent) {
          if (matchingUnlock != null &&
              !matchingUnlock.isUsed &&
              matchingUnlock.isActive(now: now)) {
            status = _ColumnStatus.unlockedUnused;
          } else {
            status = _ColumnStatus.absent;
          }
        } else if (sub != null) {
          status = _ColumnStatus.submitted;
        } else if (matchingUnlock != null && matchingUnlock.isUsed) {
          status = _ColumnStatus.unlockedUsed;
        } else if (matchingUnlock != null && matchingUnlock.isActive(now: now)) {
          status = _ColumnStatus.unlockedUnused;
        } else if (isPast) {
          status = _ColumnStatus.missedLocked;
        } else {
          status = _ColumnStatus.active;
        }

        items.add(
          _OfficerColumnItem(
            slot: slot,
            teacherCode: code,
            teacherName: staffByCode[code] ?? 'Staff $code',
            scheduleType: scheduleType,
            status: status,
            unlock: matchingUnlock,
            submission: sub,
          ),
        );
      }
    }

    // Sort by date ascending, then schedule order, then natural ascending staff code
    items.sort((a, b) {
      final dCmp = a.slot.scheduledDate.compareTo(b.slot.scheduledDate);
      if (dCmp != 0) return dCmp;
      final sCmp = a.scheduleType.compareTo(b.scheduleType);
      if (sCmp != 0) return sCmp;
      return StaffCodeSorter.compareCodes(a.teacherCode, b.teacherCode);
    });

    final filteredItems = items.where((item) {
      return switch (_statusFilter) {
        'missed' => item.status == _ColumnStatus.missedLocked,
        'absent' => item.status == _ColumnStatus.absent,
        'unlocked' => item.status == _ColumnStatus.unlockedUnused ||
            item.status == _ColumnStatus.unlockedUsed,
        'active' => item.status == _ColumnStatus.active,
        'submitted' => item.status == _ColumnStatus.submitted,
        _ => true,
      };
    }).toList();

    final missedCount =
        items.where((i) => i.status == _ColumnStatus.missedLocked).length;
    final absentCount =
        items.where((i) => i.status == _ColumnStatus.absent).length;
    final unlockedCount =
        items.where((i) => i.status == _ColumnStatus.unlockedUnused).length;
    final submittedCount =
        items.where((i) => i.status == _ColumnStatus.submitted).length;
    final activeCount =
        items.where((i) => i.status == _ColumnStatus.active).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        GlassCard(
          tintColor: GlassPalette.amber,
          tintAlpha: 0.10,
          borderColor: GlassPalette.amber.withValues(alpha: 0.34),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: GlassPalette.amber.withValues(alpha: 0.2),
                    ),
                    child: Icon(
                      Icons.lock_open_rounded,
                      color: GlassPalette.accentInk(context, GlassPalette.amber),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Excel & Assessment Unlocks',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Reopen missed server-locked Excel columns for 48h (single-use) or revoke unused unlocks.',
                          style: TextStyle(
                            fontSize: 12,
                            color: GlassPalette.inkSecondary(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (ctx, constraints) {
                  final stacked = constraints.maxWidth < 560;
                  final officerDropdown = DropdownButtonFormField<String>(
                    initialValue: selectedOfficer?.id,
                    isExpanded: true,
                    dropdownColor: GlassPalette.surfaceDialog(context),
                    style: TextStyle(
                      color: GlassPalette.inkPrimary(context),
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Select Officer',
                      prefixIcon: Icon(Icons.person_outline_rounded, size: 19),
                    ),
                    items: officers
                        .map(
                          (o) => DropdownMenuItem<String>(
                            value: o.id,
                            child: Text(
                              o.fullName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: officers.isEmpty
                        ? null
                        : (val) => setState(() {
                              _selectedOfficerId = val;
                              _selectedWeek = null;
                            }),
                  );

                  final weekDropdown = DropdownButtonFormField<int>(
                    initialValue:
                        availableWeeks.contains(activeWeek) ? activeWeek : null,
                    isExpanded: true,
                    dropdownColor: GlassPalette.surfaceDialog(context),
                    style: TextStyle(
                      color: GlassPalette.inkPrimary(context),
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                    decoration: InputDecoration(
                      labelText: availableWeeks.isEmpty
                          ? 'No Weeks Allocated'
                          : 'Assessment Period',
                      prefixIcon:
                          const Icon(Icons.calendar_today_rounded, size: 18),
                    ),
                    items: availableWeeks
                        .map(
                          (wk) => DropdownMenuItem<int>(
                            value: wk,
                            child: Text(
                              'Week $wk · ${store.config.termTitle}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: availableWeeks.isEmpty
                        ? null
                        : (val) => setState(() => _selectedWeek = val),
                  );

                  if (stacked) {
                    return Column(
                      children: [
                        officerDropdown,
                        const SizedBox(height: 10),
                        weekDropdown,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(flex: 3, child: officerDropdown),
                      const SizedBox(width: 12),
                      Expanded(flex: 2, child: weekDropdown),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _filterChip(
                    context,
                    key: 'all',
                    label: 'All (${items.length})',
                    color: GlassPalette.cyan,
                  ),
                  _filterChip(
                    context,
                    key: 'missed',
                    label: 'Missed / Locked ($missedCount)',
                    color: GlassPalette.rose,
                  ),
                  _filterChip(
                    context,
                    key: 'absent',
                    label: 'Absent ($absentCount)',
                    color: GlassPalette.violet,
                  ),
                  _filterChip(
                    context,
                    key: 'unlocked',
                    label: 'Unlocked ($unlockedCount)',
                    color: GlassPalette.amber,
                  ),
                  _filterChip(
                    context,
                    key: 'active',
                    label: 'Active ($activeCount)',
                    color: GlassPalette.cyan,
                  ),
                  _filterChip(
                    context,
                    key: 'submitted',
                    label: 'Submitted ($submittedCount)',
                    color: GlassPalette.emerald,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (selectedOfficer == null)
          GlassCard(
            child: Text(
              'No Directorate Officers found.',
              style: TextStyle(color: GlassPalette.inkSecondary(context)),
            ),
          )
        else if (filteredItems.isEmpty)
          GlassCard(
            child: Text(
              'No assessment columns match the selected filter for Week $activeWeek.',
              style: TextStyle(color: GlassPalette.inkSecondary(context)),
            ),
          )
        else
          ..._buildGroupedDaySections(context, filteredItems),
      ],
    );
  }

  static int _dayOrderWeight(_OfficerColumnItem item) {
    if (item.scheduleType == 'night') return 7;
    if (item.scheduleType == 'saturday') return 6;
    switch (item.slot.dayOfWeek.trim().toLowerCase()) {
      case 'monday':
        return 1;
      case 'tuesday':
        return 2;
      case 'wednesday':
        return 3;
      case 'thursday':
        return 4;
      case 'friday':
        return 5;
      case 'saturday':
        return 6;
      case 'night':
        return 7;
      default:
        return 8;
    }
  }

  List<Widget> _buildGroupedDaySections(
    BuildContext context,
    List<_OfficerColumnItem> items,
  ) {
    final grouped = <String, List<_OfficerColumnItem>>{};
    for (final item in items) {
      final dateKey = DateGuardrail.formatYmd(item.slot.scheduledDate);
      final key = '${_dayOrderWeight(item)}|${item.scheduleType}|$dateKey';
      grouped.putIfAbsent(key, () => []).add(item);
    }

    final sortedKeys = grouped.keys.toList()..sort();
    final widgets = <Widget>[];

    for (final key in sortedKeys) {
      final dayItems = grouped[key]!;
      final first = dayItems.first;
      final dayLabel = switch (first.scheduleType) {
        'night' => 'Night Assessment',
        'saturday' => 'Saturday Assessment',
        _ => first.slot.dayOfWeek,
      };
      final dateLabel = DateGuardrail.formatReadableDate(first.slot.scheduledDate);
      final missedInDay =
          dayItems.where((i) => i.status == _ColumnStatus.missedLocked).length;
      final absentInDay =
          dayItems.where((i) => i.status == _ColumnStatus.absent).length;
      final unlockedInDay =
          dayItems.where((i) => i.status == _ColumnStatus.unlockedUnused).length;
      final submittedInDay =
          dayItems.where((i) => i.status == _ColumnStatus.submitted).length;
      final accent = switch (first.scheduleType) {
        'night' => GlassPalette.violet,
        'saturday' => GlassPalette.amber,
        _ => GlassPalette.cyan,
      };

      widgets.add(
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 8),
          child: GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            tintColor: accent,
            tintAlpha: 0.11,
            borderColor: accent.withValues(alpha: 0.32),
            child: Row(
              children: [
                Icon(
                  first.scheduleType == 'night'
                      ? Icons.nights_stay_rounded
                      : (first.scheduleType == 'saturday'
                          ? Icons.weekend_rounded
                          : Icons.today_rounded),
                  size: 18,
                  color: GlassPalette.accentInk(context, accent),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$dayLabel · $dateLabel',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(context),
                    ),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    if (missedInDay > 0)
                      _miniCountPill(context, '$missedInDay Locked', GlassPalette.rose),
                    if (absentInDay > 0)
                      _miniCountPill(context, '$absentInDay Absent', GlassPalette.violet),
                    if (unlockedInDay > 0)
                      _miniCountPill(context, '$unlockedInDay Open', GlassPalette.amber),
                    if (submittedInDay > 0)
                      _miniCountPill(context, '$submittedInDay Done', GlassPalette.emerald),
                    _miniCountPill(context, '${dayItems.length} total', accent),
                  ],
                ),
              ],
            ),
          ),
        ),
      );

      for (final item in dayItems) {
        widgets.add(_buildColumnCard(context, item));
      }
      widgets.add(const SizedBox(height: 6));
    }

    return widgets;
  }

  Widget _miniCountPill(BuildContext context, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: color.withValues(alpha: 0.16),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: GlassPalette.accentInk(context, color),
        ),
      ),
    );
  }

  Widget _filterChip(
    BuildContext context, {
    required String key,
    required String label,
    required Color color,
  }) {
    final selected = _statusFilter == key;
    return GlassPill(
      label: label,
      color: color,
      selected: selected,
      fontSize: 11.5,
      onTap: () => setState(() => _statusFilter = key),
    );
  }

  Widget _buildColumnCard(BuildContext context, _OfficerColumnItem item) {
    final (badgeLabel, badgeColor) = switch (item.status) {
      _ColumnStatus.submitted => ('Submitted', GlassPalette.emerald),
      _ColumnStatus.absent => ('Absent (NIL)', GlassPalette.violet),
      _ColumnStatus.active => ('Active', GlassPalette.cyan),
      _ColumnStatus.missedLocked => ('Missed / Locked', GlassPalette.rose),
      _ColumnStatus.unlockedUnused => (
          item.submission?.isAbsent == true
              ? 'Absent · Unlocked (${item.unlock?.remainingLabel() ?? '48h'})'
              : 'Unlocked · ${item.unlock?.remainingLabel() ?? '48h'}',
          GlassPalette.amber,
        ),
      _ColumnStatus.unlockedUsed => ('Unlocked (Used)', GlassPalette.violet),
    };

    final schedLabel = switch (item.scheduleType) {
      'night' => 'Night',
      'saturday' => 'Saturday',
      _ => item.slot.dayOfWeek,
    };
    final dateText = DateGuardrail.formatReadableDate(item.slot.scheduledDate);

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(13),
      tintColor: badgeColor,
      tintAlpha: 0.08,
      borderColor: badgeColor.withValues(alpha: 0.32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: GlassPalette.cyan.withValues(alpha: 0.16),
                ),
                child: Text(
                  item.teacherCode,
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 12.5,
                    color: GlassPalette.accentInk(context, GlassPalette.cyan),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.teacherName,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$schedLabel • $dateText • Week ${item.slot.weekNumber}',
                      style: TextStyle(
                        fontSize: 11.8,
                        color: GlassPalette.inkSecondary(context),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: badgeColor.withValues(alpha: 0.18),
                  border: Border.all(color: badgeColor.withValues(alpha: 0.4)),
                ),
                child: Text(
                  badgeLabel,
                  style: TextStyle(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w800,
                    color: GlassPalette.accentInk(context, badgeColor),
                  ),
                ),
              ),
            ],
          ),
          if (item.unlock?.reason != null &&
              item.unlock!.reason!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Reason: ${item.unlock!.reason!.trim()}',
              style: TextStyle(
                fontSize: 11.8,
                fontStyle: FontStyle.italic,
                color: GlassPalette.inkSecondary(context),
              ),
            ),
          ],
          if (item.status == _ColumnStatus.missedLocked ||
              item.status == _ColumnStatus.absent ||
              (item.status == _ColumnStatus.unlockedUnused &&
                  item.unlock != null &&
                  !item.unlock!.isUsed)) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (item.status == _ColumnStatus.missedLocked ||
                    item.status == _ColumnStatus.absent)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GlassPalette.amber,
                      foregroundColor: Colors.black87,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                    ),
                    onPressed:
                        _busy ? null : () => _promptUnlockColumn(context, item),
                    icon: const Icon(Icons.lock_open_rounded, size: 16),
                    label: Text(
                      item.status == _ColumnStatus.absent
                          ? 'Unlock Absent Teacher'
                          : 'Unlock Column',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.2,
                      ),
                    ),
                  ),
                if (item.status == _ColumnStatus.unlockedUnused &&
                    item.unlock != null &&
                    !item.unlock!.isUsed)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: GlassPalette.rose,
                      side: BorderSide(
                        color: GlassPalette.rose.withValues(alpha: 0.55),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                    ),
                    onPressed: _busy
                        ? null
                        : () => _confirmRevokeUnlock(context, item.unlock!),
                    icon: const Icon(Icons.lock_rounded, size: 16),
                    label: const Text(
                      'Revoke Unlock',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.2,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _promptUnlockColumn(
    BuildContext context,
    _OfficerColumnItem item,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GlassPalette.surfaceDialog(ctx),
        title: Text(
          'Unlock ${item.teacherName} (${item.teacherCode})',
          style: TextStyle(
            color: GlassPalette.inkPrimary(ctx),
            fontWeight: FontWeight.w800,
            fontSize: 16,
          ),
        ),
        content: Text(
          '${item.slot.dayOfWeek} · ${DateGuardrail.formatReadableDate(item.slot.scheduledDate)}\n'
          'This unlocks the column for 48 hours (single-use). The officer should download a fresh sheet to enter scores.',
          style: TextStyle(
            fontSize: 12.5,
            color: GlassPalette.inkSecondary(ctx),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: GlassPalette.amber,
              foregroundColor: Colors.black87,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.lock_open_rounded, size: 17),
            label: const Text(
              'Unlock for 48h',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    setState(() => _busy = true);
    try {
      await widget.store.unlockMissedAssessments(
        targets: [(slot: item.slot, teacherCode: item.teacherCode)],
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Unlocked ${item.teacherName} (${item.teacherCode}) for 48 hours.',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unlock failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmRevokeUnlock(
    BuildContext context,
    AssessmentMercyUnlock unlock,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GlassPalette.surfaceDialog(ctx),
        title: Text(
          'Revoke Unlock?',
          style: TextStyle(
            color: GlassPalette.inkPrimary(ctx),
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          'Relock code ${unlock.teacherCode} (${DateGuardrail.formatReadableDate(unlock.assessmentDate)}) immediately? The officer will no longer be able to submit this column.',
          style: TextStyle(color: GlassPalette.inkSecondary(ctx), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GlassPalette.rose,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Revoke Unlock'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    setState(() => _busy = true);
    try {
      await widget.store.relockMissedAssessment(unlock.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Revoked unlock for code ${unlock.teacherCode}.')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Revoke failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
