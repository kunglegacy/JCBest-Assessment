import 'dart:async';
import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Admin Panel -> Teachers:
/// - Manage `public.staff` (Add Teacher / Edit Teacher name, code, group, status)
///   WITHOUT creating any teacher app logins.
/// - Shows each teacher's Average Score and `Submitted / Allocated` ratio (e.g. `15/26`).
/// - Tap teacher card -> Summary Statistical Analysis (10 parameters, cycles, history).
/// - Tap `15/26` ratio -> Allocation Schedule Breakdown (assigned week/day & officer).
class AdminTeachersScreen extends StatefulWidget {
  const AdminTeachersScreen({super.key, required this.store});

  final AppraisalStore store;

  /// Reusable staff Add/Edit dialog shared by Teachers management and Admin Review.
  /// Returns the saved [StaffMember] when saved, or `null` if cancelled.
  static Future<StaffMember?> openStaffEditor(
    BuildContext context, {
    required AppraisalStore store,
    StaffMember? existing,
    String? initialName,
  }) async {
    return _openStaffEditorDialog(
      context,
      store: store,
      existing: existing,
      initialName: initialName,
    );
  }

  /// Strictly valid Night School assessment days matching `NIGHT ASSESSMENT`
  /// workbook columns (`MON`, `TUES`, `THURS`, `SAT/SUN`).
  static const List<({String value, String label})> validNightClassDays = [
    (value: '', label: 'None'),
    (value: 'Monday', label: 'Monday (MON)'),
    (value: 'Tuesday', label: 'Tuesday (TUES)'),
    (value: 'Thursday', label: 'Thursday (THURS)'),
    (value: 'Sat/Sun', label: 'Sat/Sun (SAT/SUN)'),
  ];

  /// Safely normalizes legacy DB values (e.g. `Saturday`/`Sunday` -> `Sat/Sun`,
  /// legacy invalid `Friday`/`Wednesday` -> `''`) so the dropdown never crashes.
  static String normalizeNightClassDayValue(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    if (norm.startsWith('mon')) return 'Monday';
    if (norm.startsWith('tue')) return 'Tuesday';
    if (norm.startsWith('thu')) return 'Thursday';
    if (norm.startsWith('sat') || norm.startsWith('sun')) return 'Sat/Sun';
    return '';
  }

  @override
  State<AdminTeachersScreen> createState() => _AdminTeachersScreenState();
}

class _AdminTeachersScreenState extends State<AdminTeachersScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _showInactive = false;
  bool _selectionMode = false;
  final Set<String> _selectedIds = {};
  bool _bulkBusy = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final query = _searchCtrl.text.trim().toLowerCase();
    final staffList = store.staffRegistry.where((s) {
      if (!_showInactive && !s.active) return false;
      if (query.isEmpty) return true;
      return s.name.toLowerCase().contains(query) ||
          s.staffCode.toLowerCase().contains(query) ||
          s.staffGroup.toLowerCase().contains(query) ||
          s.department.toLowerCase().contains(query);
    }).toList()
      ..sort((a, b) => compareStaffCodesNaturally(a.staffCode, b.staffCode));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.10,
          borderColor: GlassPalette.cyan.withValues(alpha: 0.28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Teachers (${staffList.length})',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(context),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      GlassPill(
                        label: _selectionMode ? 'Cancel Select' : 'Select',
                        icon: _selectionMode
                            ? Icons.close_rounded
                            : Icons.checklist_rounded,
                        color: GlassPalette.amber,
                        selected: _selectionMode,
                        fontSize: 11,
                        onTap: _bulkBusy
                            ? null
                            : () => setState(() {
                                  _selectionMode = !_selectionMode;
                                  if (!_selectionMode) _selectedIds.clear();
                                }),
                      ),
                      GlassPill(
                        label: _showInactive ? 'All Status' : 'Active Only',
                        color: GlassPalette.violet,
                        selected: _showInactive,
                        fontSize: 11,
                        onTap: () => setState(() => _showInactive = !_showInactive),
                      ),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GlassPalette.cyan,
                          foregroundColor: GlassPalette.bgDeep,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        onPressed: () => _openStaffEditor(context, null),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text(
                          'Add Teacher',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              GlassTextField(
                controller: _searchCtrl,
                hint: 'Search name, code, or department...',
                prefixIcon: Icons.search_rounded,
                onChanged: (_) => setState(() {}),
              ),
              if (_selectionMode) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    GlassPill(
                      label: 'Select All (${staffList.length})',
                      icon: Icons.select_all_rounded,
                      color: GlassPalette.cyan,
                      selected: staffList.isNotEmpty &&
                          staffList.every((s) => _selectedIds.contains(s.id)),
                      fontSize: 11,
                      onTap: _bulkBusy || staffList.isEmpty
                          ? null
                          : () => setState(() {
                                final allSelected = staffList
                                    .every((s) => _selectedIds.contains(s.id));
                                if (allSelected) {
                                  _selectedIds.clear();
                                } else {
                                  _selectedIds
                                      .addAll(staffList.map((s) => s.id));
                                }
                              }),
                    ),
                    const SizedBox(width: 8),
                    if (_selectedIds.isNotEmpty)
                      GlassPill(
                        label: 'Clear',
                        color: GlassPalette.inkMuted(context),
                        fontSize: 11,
                        onTap: _bulkBusy
                            ? null
                            : () => setState(() => _selectedIds.clear()),
                      ),
                    const Spacer(),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: GlassPalette.amber,
                            foregroundColor: Colors.black,
                          ),
                          onPressed: _bulkBusy || _selectedIds.isEmpty
                              ? null
                              : () {
                                  final chosen = staffList
                                      .where((s) => _selectedIds.contains(s.id))
                                      .toList();
                                  _confirmBulkSaturdayClass(context, chosen);
                                },
                          icon: const Icon(Icons.wb_sunny_rounded, size: 17),
                          label: Text(
                            _bulkBusy
                                ? 'Updating...'
                                : 'Saturday Class (${_selectedIds.length})',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: GlassPalette.rose,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: _bulkBusy || _selectedIds.isEmpty
                              ? null
                              : () {
                                  final chosen = staffList
                                      .where((s) => _selectedIds.contains(s.id))
                                      .toList();
                                  _confirmBulkDelete(context, chosen);
                                },
                          icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                          label: Text(
                            _bulkBusy
                                ? 'Deleting...'
                                : 'Delete Selected (${_selectedIds.length})',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (staffList.isEmpty)
          GlassCard(
            child: Text(
              'No teachers found.',
              style: TextStyle(color: GlassPalette.inkSecondary(context)),
            ),
          )
        else
          ...staffList.map((staff) {
            final allocHistory = store.allocationHistoryForStaff(staff);
            final subs = store.submissionsForStaffMember(staff);
            final allocatedCount = allocHistory.length;
            final submittedCount = subs.length;
            final result = _computeTeacherResult(staff, subs, store.config);
            final avgStr =
                result.hasScores ? result.finalAverage.toStringAsFixed(2) : '—';
            final bandColor = result.hasScores
                ? GlassPalette.accentInk(
                    context,
                    GlassPalette.colorForBand(result.ratingBand),
                  )
                : GlassPalette.inkMuted(context);

            final isSelected = _selectedIds.contains(staff.id);
            return GlassCard(
              margin: const EdgeInsets.only(bottom: 12),
              tintColor: isSelected
                  ? GlassPalette.amber
                  : (staff.active ? null : GlassPalette.rose),
              tintAlpha: isSelected ? 0.14 : (staff.active ? 0.08 : 0.10),
              borderColor: isSelected
                  ? GlassPalette.amber.withValues(alpha: 0.45)
                  : null,
              onTap: _selectionMode
                  ? () => setState(() {
                        if (isSelected) {
                          _selectedIds.remove(staff.id);
                        } else {
                          _selectedIds.add(staff.id);
                        }
                      })
                  : () => _openTeacherSummary(
                        context,
                        staff: staff,
                        result: result,
                        submissions: subs,
                        allocHistory: allocHistory,
                      ),
              child: Row(
                children: [
                  if (_selectionMode) ...[
                    Checkbox(
                      value: isSelected,
                      activeColor: GlassPalette.amber,
                      checkColor: GlassPalette.bgDeep,
                      onChanged: _bulkBusy
                          ? null
                          : (checked) => setState(() {
                                if (checked == true) {
                                  _selectedIds.add(staff.id);
                                } else {
                                  _selectedIds.remove(staff.id);
                                }
                              }),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Container(
                    constraints: const BoxConstraints(minWidth: 34),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      gradient: GlassPalette.isLight(context)
                          ? LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color.alphaBlend(
                                  GlassPalette.cyan.withValues(alpha: 0.10),
                                  GlassPalette.lightCardTop,
                                ),
                                Color.alphaBlend(
                                  GlassPalette.cyan.withValues(alpha: 0.18),
                                  GlassPalette.lightCardBottom,
                                ),
                              ],
                            )
                          : null,
                      color: GlassPalette.isLight(context)
                          ? null
                          : GlassPalette.cyan.withValues(alpha: 0.15),
                      border: Border.all(
                        color: GlassPalette.isLight(context)
                            ? Colors.white.withValues(alpha: 0.90)
                            : GlassPalette.cyan.withValues(alpha: 0.30),
                        width: 1.15,
                      ),
                      boxShadow: GlassPalette.isLight(context)
                          ? [
                              const BoxShadow(
                                color: GlassPalette.lightShadowLight,
                                blurRadius: 5,
                                offset: Offset(-2, -2),
                              ),
                              BoxShadow(
                                color: GlassPalette.lightShadowDark
                                    .withValues(alpha: 0.65),
                                blurRadius: 6,
                                offset: const Offset(2, 3),
                              ),
                            ]
                          : null,
                    ),
                    child: Center(
                      child: Text(
                        staff.staffCode,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.accentInk(
                            context,
                            GlassPalette.cyan,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                staff.name,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: GlassPalette.inkPrimary(context),
                                ),
                              ),
                            ),
                            if (!staff.active)
                              const GlassPill(
                                label: 'Inactive',
                                color: GlassPalette.rose,
                                fontSize: 10,
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            staff.effectiveDepartment(),
                            staff.schoolLevelEnum.label,
                            if (staff.allocationLevel.trim().isNotEmpty &&
                                staff.allocationLevelEnum.dbValue !=
                                    staff.schoolLevelEnum.dbValue)
                              'Alloc: ${staff.allocationLevelEnum.label}',
                            if (staff.isSaturdayTeacher) 'Saturday Class',
                            if (staff.hasNightDuty)
                              'Night ${staff.nightCode}${staff.nightClassDay.isNotEmpty ? ' (${staff.nightClassDay})' : ''}',
                            if (staff.leadershipRole !=
                                TeacherLeadershipRole.none)
                              staff.isHod
                                  ? 'HOD (${staff.effectiveDepartment()}) • Head Staff'
                                  : '${staff.leadershipRole.shortLabel} • Head Staff',
                          ].join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: staff.isHeadStaff
                                ? GlassPalette.accentInk(
                                    context,
                                    GlassPalette.amber,
                                  )
                                : GlassPalette.inkMuted(context),
                            fontWeight: staff.isHeadStaff
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Interactive Ratio Badge (e.g. 15/26 -> Tap to see schedule & officers)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _openAllocationBreakdown(
                      context,
                      staff: staff,
                      allocHistory: allocHistory,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: GlassPalette.violet.withValues(alpha: 0.18),
                        border: Border.all(
                          color: GlassPalette.violet.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        '$submittedCount/$allocatedCount',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.inkPrimary(context),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: (result.hasScores
                              ? GlassPalette.colorForBand(result.ratingBand)
                              : GlassPalette.inkMuted(context))
                          .withValues(alpha: 0.18),
                    ),
                    child: Text(
                      avgStr,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: bandColor,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Edit Teacher',
                    icon: Icon(
                      Icons.edit_outlined,
                      size: 18,
                      color: GlassPalette.inkSecondary(context),
                    ),
                    onPressed: () => _openStaffEditor(context, staff),
                  ),
                  IconButton(
                    tooltip: 'Delete Teacher',
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: GlassPalette.rose,
                    ),
                    onPressed: _bulkBusy
                        ? null
                        : () => _confirmDeleteStaff(context, staff),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  TeacherAppraisalResult _computeTeacherResult(
    StaffMember staff,
    List<AssessmentSubmission> subs,
    AppraisalConfig config,
  ) {
    final category =
        subs.isNotEmpty ? subs.first.category : staff.inferCategory();
    final profile = TeacherProfile(
      id: staff.id,
      code: staff.staffCode,
      name: staff.name.trim().toUpperCase(),
      category: category,
      department: staff.effectiveDepartment(),
      subjectHint: staff.subjects,
      leadershipRole: staff.leadershipRole.dbValue,
      isHod: staff.isHod,
      isHeadStaff: staff.isHeadStaff,
    );
    final normalizedSubs = subs
        .map(
          (s) => AssessmentSubmission(
            id: s.id,
            teacherId: staff.id,
            officerName: s.officerName,
            category: category,
            weekNumber: s.weekNumber,
            cycleNumber: s.cycleNumber,
            dayOfWeek: s.dayOfWeek,
            date: s.date,
            classRoom: s.classRoom,
            subject: s.subject,
            isAbsent: s.isAbsent,
            subScores: s.subScores,
            notes: s.notes,
            startedAt: s.startedAt,
            completedAt: s.completedAt,
            durationSeconds: s.durationSeconds,
          ),
        )
        .toList();
    return ScoringEngine.computeTeacherAppraisal(
      teacher: profile,
      allSubmissions: normalizedSubs,
      config: config,
    );
  }

  Future<void> _openTeacherSummary(
    BuildContext context, {
    required StaffMember staff,
    required TeacherAppraisalResult result,
    required List<AssessmentSubmission> submissions,
    required List<({AllocationSlot slot, AssessmentSubmission? submission, bool isMissed})>
        allocHistory,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.82,
        maxChildSize: 0.94,
        minChildSize: 0.5,
        builder: (_, scrollCtrl) => GlassCard(
          borderRadius: 28,
          tintColor: GlassPalette.surfaceDialog(ctx),
          tintAlpha: 0.96,
          child: ListView(
            controller: scrollCtrl,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${staff.name} (${staff.staffCode})',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(ctx),
                          ),
                        ),
                        Text(
                          '${staff.effectiveDepartment()}${staff.subjects.isNotEmpty ? ' • ${staff.subjects}' : ''}',
                          style: TextStyle(
                            fontSize: 12,
                            color: GlassPalette.inkSecondary(ctx),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.edit_rounded,
                      color: GlassPalette.accentInk(ctx, GlassPalette.cyan),
                    ),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _openStaffEditor(context, staff);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // KPI Strip (Avg, Total, Ratio 15/26, Absences)
              Row(
                children: [
                  _StatBox(
                    'Average',
                    result.hasScores ? result.finalAverage.toStringAsFixed(2) : '—',
                    GlassPalette.emerald,
                  ),
                  const SizedBox(width: 8),
                  _StatBox(
                    'Total',
                    result.hasScores ? result.finalTotal.toStringAsFixed(2) : '—',
                    GlassPalette.cyan,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _openAllocationBreakdown(
                        ctx,
                        staff: staff,
                        allocHistory: allocHistory,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: GlassPalette.violet.withValues(alpha: 0.18),
                          border: Border.all(
                            color: GlassPalette.violet.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '${submissions.length}/${allocHistory.length}',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.inkPrimary(ctx),
                              ),
                            ),
                            Text(
                              'Schedule ↗',
                              style: TextStyle(
                                fontSize: 10,
                                color: GlassPalette.accentInk(
                                  ctx,
                                  GlassPalette.cyan,
                                ),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatBox('Absences', '${result.totalAbsences}', GlassPalette.rose),
                ],
              ),
              const SizedBox(height: 16),

              Text(
                '10-Parameter Summary',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: GlassPalette.inkPrimary(ctx),
                ),
              ),
              const SizedBox(height: 8),
              ...List.generate(kAssessmentRubric.length, (i) {
                final p = kAssessmentRubric[i];
                final val = result.finalByParameter[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        child: Text(
                          '${p.number}.',
                          style: TextStyle(
                            color: GlassPalette.inkMuted(ctx),
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          p.title,
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(ctx),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        result.hasScores ? val.toStringAsFixed(2) : '—',
                        style: TextStyle(
                          color: GlassPalette.accentInk(ctx, GlassPalette.cyan),
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 14),

              Text(
                'Assessments Recorded',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: GlassPalette.inkPrimary(ctx),
                ),
              ),
              const SizedBox(height: 8),
              if (submissions.isEmpty)
                Text(
                  'No assessments submitted yet.',
                  style: TextStyle(
                    color: GlassPalette.inkMuted(ctx),
                    fontSize: 12,
                  ),
                )
              else
                ...submissions.map((sub) {
                  final total = ScoringEngine.projectSingleSubmission(
                    submission: sub,
                    config: widget.store.config,
                  ).fold<double>(0.0, (a, b) => a + b);
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${sub.officerName} • Wk ${sub.weekNumber} ${sub.dayOfWeek}',
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(ctx),
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      '${sub.classRoom} • ${sub.subject} • ${sub.formattedDuration}',
                      style: TextStyle(
                        color: GlassPalette.inkMuted(ctx),
                        fontSize: 11.5,
                      ),
                    ),
                    trailing: Text(
                      sub.isAbsent ? 'ABSENT' : total.toStringAsFixed(2),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.accentInk(
                          ctx,
                          sub.isAbsent
                              ? GlassPalette.rose
                              : GlassPalette.emerald,
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openAllocationBreakdown(
    BuildContext context, {
    required StaffMember staff,
    required List<({AllocationSlot slot, AssessmentSubmission? submission, bool isMissed})>
        allocHistory,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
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
                '${staff.name} (${staff.staffCode}) — Schedule',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: GlassPalette.inkPrimary(ctx),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: allocHistory.isEmpty
                    ? Center(
                        child: Text(
                          'No allocations found for this teacher.',
                          style: TextStyle(color: GlassPalette.inkMuted(ctx)),
                        ),
                      )
                    : ListView.builder(
                        controller: scrollCtrl,
                        itemCount: allocHistory.length,
                        itemBuilder: (_, idx) {
                          final item = allocHistory[idx];
                          final slot = item.slot;
                          final sub = item.submission;
                          final dateStr = slot.scheduledDate
                              .toIso8601String()
                              .split('T')
                              .first;

                          Color stColor;
                          String stLabel;
                          if (sub != null) {
                            final tot = ScoringEngine.projectSingleSubmission(
                              submission: sub,
                              config: widget.store.config,
                            ).fold<double>(0.0, (a, b) => a + b);
                            stColor = GlassPalette.emerald;
                            stLabel = sub.isAbsent
                                ? 'ABS'
                                : '${tot.toStringAsFixed(2)} • ${sub.formattedDuration}';
                          } else if (item.isMissed) {
                            stColor = GlassPalette.rose;
                            stLabel = 'Missed';
                          } else {
                            stColor = GlassPalette.amber;
                            stLabel = 'Pending';
                          }

                          final stInk = GlassPalette.accentInk(ctx, stColor);
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: stColor.withValues(alpha: 0.16),
                              ),
                              child: Text(
                                'Wk ${slot.weekNumber}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: stInk,
                                ),
                              ),
                            ),
                            title: Text(
                              '${slot.dayOfWeek} ($dateStr)',
                              style: TextStyle(
                                color: GlassPalette.inkPrimary(ctx),
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              'Officer: ${slot.officerName}',
                              style: TextStyle(
                                color: GlassPalette.inkSecondary(ctx),
                                fontSize: 11.5,
                              ),
                            ),
                            trailing: GlassPill(
                              label: stLabel,
                              color: stColor,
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
      ),
    );
  }

  Future<void> _confirmDeleteStaff(
    BuildContext context,
    StaffMember staff,
  ) async {
    if (_bulkBusy) return;
    setState(() => _bulkBusy = true);
    final Map<String, TeacherRecordSummary> summaries;
    try {
      summaries = await widget.store.inspectTeacherAppraisalHistory([staff]);
    } catch (e) {
      if (mounted) setState(() => _bulkBusy = false);
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Failed to check appraisal records: $e')),
        );
      }
      return;
    }
    if (mounted) setState(() => _bulkBusy = false);
    if (!context.mounted) return;

    final summary = summaries[staff.id];
    var shouldDelete = false;
    var deleteRecordsToo = false;

    if (summary == null || !summary.hasRecords) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          title: Text(
            'Delete Teacher?',
            style: TextStyle(
              color: GlassPalette.inkPrimary(ctx),
              fontWeight: FontWeight.w800,
            ),
          ),
          content: Text(
            'Are you sure you want to delete ${staff.name} (${staff.staffCode})?',
            style: TextStyle(color: GlassPalette.inkSecondary(ctx)),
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
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      shouldDelete = confirmed == true;
    } else {
      final decision = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          title: Text(
            'Delete Teacher — Appraisal Records Detected',
            style: TextStyle(
              color: GlassPalette.inkPrimary(ctx),
              fontWeight: FontWeight.w800,
            ),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${staff.name} (Code ${staff.staffCode}) has ${summary.recordCount} appraisal record(s) across ${summary.weeksRecorded} week(s).\n\n'
                  'Do you want to delete their appraisal records as well, or keep the records for reporting?',
                  style: TextStyle(
                    color: GlassPalette.inkSecondary(ctx),
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: GlassPalette.rose.withValues(alpha: 0.12),
                    border: Border.all(
                      color: GlassPalette.rose.withValues(alpha: 0.38),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: GlassPalette.accentInk(ctx, GlassPalette.rose),
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Choosing "Delete Teacher & Appraisal Records" permanently removes their scores from reports.',
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(ctx),
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.cyan,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: () => Navigator.of(ctx).pop('keep'),
              child: const Text(
                'Delete Teacher Only (Keep Records)',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                backgroundColor: GlassPalette.rose.withValues(alpha: 0.16),
                foregroundColor: GlassPalette.accentInk(ctx, GlassPalette.rose),
                side: const BorderSide(color: GlassPalette.rose, width: 1.4),
              ),
              onPressed: () => Navigator.of(ctx).pop('delete_all'),
              child: Text(
                'Delete Teacher & Appraisal Records',
                style: TextStyle(
                  color: GlassPalette.accentInk(ctx, GlassPalette.rose),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      );
      if (decision == null) return;
      shouldDelete = true;
      deleteRecordsToo = decision == 'delete_all';
    }

    if (!shouldDelete || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    widget.store
        .deleteStaffWithConsent(
          staffToDelete: [staff],
          summariesByStaffId: summaries,
          deleteRecordsForStaffIds: deleteRecordsToo ? {staff.id} : const {},
        )
        .then((_) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            deleteRecordsToo
                ? 'Successful: Deleted ${staff.name} and their appraisal records.'
                : 'Successful: Deleted ${staff.name} (appraisal records kept).',
          ),
        ),
      );
    }).catchError((Object e) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
    });
  }

  Future<void> _confirmBulkSaturdayClass(
    BuildContext context,
    List<StaffMember> chosen,
  ) async {
    var enableSaturday = true;
    var secondsLeft = 5;
    Timer? countdown;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          countdown ??= Timer.periodic(const Duration(seconds: 1), (t) {
            if (!ctx.mounted) {
              t.cancel();
              return;
            }
            if (secondsLeft <= 1) {
              t.cancel();
              setDlgState(() => secondsLeft = 0);
            } else {
              setDlgState(() => secondsLeft -= 1);
            }
          });
          final locked = secondsLeft > 0;
          return AlertDialog(
            backgroundColor: GlassPalette.surfaceDialog(ctx),
            title: Text(
              'Update Saturday Class',
              style: TextStyle(
                color: GlassPalette.inkPrimary(ctx),
                fontWeight: FontWeight.w800,
              ),
            ),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Apply Saturday Class setting to ${chosen.length} selected teacher(s).',
                    style: TextStyle(
                      color: GlassPalette.inkSecondary(ctx),
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: enableSaturday,
                    title: Text(
                      enableSaturday
                          ? 'Include in Saturday Class'
                          : 'Remove from Saturday Class',
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(ctx),
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: Text(
                      enableSaturday
                          ? 'Selected teachers will be eligible for Saturday Class allocations.'
                          : 'Selected teachers will be excluded from Saturday Class allocations.',
                      style: TextStyle(
                        color: GlassPalette.inkMuted(ctx),
                        fontSize: 11.5,
                      ),
                    ),
                    onChanged: (v) => setDlgState(() => enableSaturday = v),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    locked
                        ? 'Please wait ${secondsLeft}s before confirming...'
                        : 'Ready to confirm.',
                    style: TextStyle(
                      color: locked
                          ? GlassPalette.accentInk(ctx, GlassPalette.amber)
                          : GlassPalette.accentInk(ctx, GlassPalette.emerald),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  countdown?.cancel();
                  Navigator.of(ctx).pop(false);
                },
                child: const Text('Cancel'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: GlassPalette.amber,
                  foregroundColor: Colors.black,
                ),
                onPressed: locked
                    ? null
                    : () {
                        countdown?.cancel();
                        Navigator.of(ctx).pop(true);
                      },
                icon: const Icon(Icons.check_rounded, size: 17),
                label: Text(
                  locked ? 'Confirm (${secondsLeft}s)' : 'Confirm',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          );
        },
      ),
    );
    countdown?.cancel();
    if (confirmed != true || !context.mounted) return;

    setState(() => _bulkBusy = true);
    var updatedCount = 0;
    try {
      for (final staff in chosen) {
        final updated = staff.copyWith(isSaturdayTeacher: enableSaturday);
        await widget.store.saveStaffMember(updated, isNew: false);
        updatedCount++;
      }
      if (mounted) {
        setState(() {
          _selectedIds.clear();
          _selectionMode = false;
        });
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              enableSaturday
                  ? 'Updated $updatedCount teacher(s): included in Saturday Class.'
                  : 'Updated $updatedCount teacher(s): removed from Saturday Class.',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: GlassPalette.rose,
            content: Text('Saturday Class update failed: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  Future<void> _confirmBulkDelete(
    BuildContext context,
    List<StaffMember> selectedStaff,
  ) async {
    if (selectedStaff.isEmpty || _bulkBusy) return;
    setState(() => _bulkBusy = true);
    final Map<String, TeacherRecordSummary> summaries;
    try {
      summaries = await widget.store.inspectTeacherAppraisalHistory(selectedStaff);
    } catch (e) {
      if (mounted) setState(() => _bulkBusy = false);
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Failed to check appraisal records: $e')),
        );
      }
      return;
    }
    if (mounted) setState(() => _bulkBusy = false);
    if (!context.mounted) return;

    final withRecords = [
      for (final s in selectedStaff)
        if ((summaries[s.id]?.hasRecords ?? false)) s,
    ];
    final zeroRecordCount = selectedStaff.length - withRecords.length;

    Set<String>? consentedDeleteRecordIds;
    if (withRecords.isEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          title: Text(
            'Delete ${selectedStaff.length} Teacher(s)?',
            style: TextStyle(
              color: GlassPalette.inkPrimary(ctx),
              fontWeight: FontWeight.w800,
            ),
          ),
          content: Text(
            'None of the selected ${selectedStaff.length} teacher(s) have appraisal records. Permanently delete them?',
            style: TextStyle(color: GlassPalette.inkSecondary(ctx)),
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
              child: const Text('Delete Selected'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      consentedDeleteRecordIds = <String>{};
    } else {
      consentedDeleteRecordIds = await showDialog<Set<String>>(
        context: context,
        builder: (ctx) => _BulkDeleteConsentDialog(
          selectedCount: selectedStaff.length,
          withRecords: withRecords,
          zeroRecordCount: zeroRecordCount,
          summaries: summaries,
          initialThreshold: widget.store.config.defaultDeleteRecordsWeekThreshold,
        ),
      );
    }

    if (consentedDeleteRecordIds == null || !context.mounted) return;

    final messenger = ScaffoldMessenger.maybeOf(context);
    final count = selectedStaff.length;
    setState(() {
      _selectedIds.clear();
      _selectionMode = false;
    });

    widget.store
        .deleteStaffWithConsent(
          staffToDelete: selectedStaff,
          summariesByStaffId: summaries,
          deleteRecordsForStaffIds: consentedDeleteRecordIds,
        )
        .then((_) {
      final delHist = withRecords
          .where((s) => consentedDeleteRecordIds!.contains(s.id))
          .length;
      final keptHist = withRecords.length - delHist;
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            'Successful: Removed $count teacher(s) ($delHist histories deleted, $keptHist kept).',
          ),
        ),
      );
    }).catchError((Object e) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
    });
  }

  Future<void> _openStaffEditor(
    BuildContext context,
    StaffMember? existing,
  ) async {
    await AdminTeachersScreen.openStaffEditor(
      context,
      store: widget.store,
      existing: existing,
    );
  }
}

Future<StaffMember?> _openStaffEditorDialog(
  BuildContext context, {
  required AppraisalStore store,
  StaffMember? existing,
  String? initialName,
}) async {
  StaffMember? savedResult;
  final isNew = existing == null;
  final nameCtrl = TextEditingController(
    text: existing?.name ?? (initialName ?? ''),
  );
  final codeCtrl = TextEditingController(text: existing?.staffCode ?? '');
  final nightCodeCtrl = TextEditingController(text: existing?.nightCode ?? '');
  var selectedSchoolLevel = existing != null
      ? existing.schoolLevelEnum
      : TeacherSchoolLevel.seniorSecondary;
  var selectedAllocationLevel = existing != null
      ? existing.allocationLevelEnum
      : TeacherAllocationLevel.seniorSecondary;
  var selectedNightDay = AdminTeachersScreen.normalizeNightClassDayValue(
    existing?.nightClassDay,
  );

  final divisionOptions = <String>[
    ...store.divisions,
    if (existing != null &&
        existing.department.trim().isNotEmpty &&
        !store.divisions.contains(existing.department.trim()))
      existing.department.trim(),
  ];
  var selectedDivision = (existing != null &&
          existing.department.trim().isNotEmpty)
      ? existing.department.trim()
      : (divisionOptions.isNotEmpty ? divisionOptions.first : 'Academic');

  final deptOptions = <String>[
    ...store.disciplineGroups,
    if (existing != null &&
        existing.staffGroup.trim().isNotEmpty &&
        !store.disciplineGroups.contains(existing.staffGroup.trim()))
      existing.staffGroup.trim(),
  ];
  var selectedDept = (existing != null &&
          existing.staffGroup.trim().isNotEmpty)
      ? existing.staffGroup.trim()
      : (deptOptions.isNotEmpty ? deptOptions.first : 'Life Sciences');

  var selectedLeadership =
      existing?.leadershipRole ?? TeacherLeadershipRole.none;
  var isSaturdayTeacher = existing?.isSaturdayTeacher ?? false;
  var active = existing?.active ?? true;
  var saving = false;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          title: Text(
            isNew ? 'Add Teacher' : 'Edit Teacher',
            style: TextStyle(
              color: GlassPalette.inkPrimary(ctx),
              fontWeight: FontWeight.w800,
            ),
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlassTextField(
                    controller: nameCtrl,
                    hint: 'Teacher Name',
                    prefixIcon: Icons.person_outline_rounded,
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: codeCtrl,
                    hint: 'Day Code (e.g. 12 or PRI-01)',
                    prefixIcon: Icons.badge_outlined,
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<TeacherSchoolLevel>(
                    initialValue: selectedSchoolLevel,
                    isExpanded: true,
                    dropdownColor: GlassPalette.surfaceDialog(ctx),
                    style: TextStyle(
                      color: GlassPalette.inkPrimary(ctx),
                      fontSize: 13.5,
                    ),
                    decoration: InputDecoration(
                      labelText: 'School Level',
                      prefixIcon: Icon(
                        Icons.stairs_rounded,
                        color: GlassPalette.accentInk(
                          ctx,
                          GlassPalette.emerald,
                        ),
                      ),
                    ),
                    items: TeacherSchoolLevel.values
                        .map(
                          (lvl) => DropdownMenuItem<TeacherSchoolLevel>(
                            value: lvl,
                            child: Text(lvl.label),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setDlgState(() => selectedSchoolLevel = v);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<TeacherAllocationLevel>(
                    initialValue: selectedAllocationLevel,
                    isExpanded: true,
                    dropdownColor: GlassPalette.surfaceDialog(ctx),
                    style: TextStyle(
                      color: GlassPalette.inkPrimary(ctx),
                      fontSize: 13.5,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Allocation Level',
                      helperText:
                          'Used for allocations only (does not affect Compliance or Excel analysis).',
                      helperMaxLines: 2,
                      prefixIcon: Icon(
                        Icons.grid_view_rounded,
                        color: GlassPalette.accentInk(
                          ctx,
                          GlassPalette.cyan,
                        ),
                      ),
                    ),
                    items: TeacherAllocationLevel.values
                        .map(
                          (lvl) => DropdownMenuItem<TeacherAllocationLevel>(
                            value: lvl,
                            child: Text(lvl.label),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setDlgState(() => selectedAllocationLevel = v);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  LayoutBuilder(
                    builder: (lbCtx, constraints) {
                      final isCompact = constraints.maxWidth < 380;
                      final nightCodeField = GlassTextField(
                        controller: nightCodeCtrl,
                        hint: 'Night Code (e.g. 1B / 1G)',
                        prefixIcon: Icons.nights_stay_outlined,
                      );
                      final nightDayDropdown = DropdownButtonFormField<String>(
                        initialValue: selectedNightDay,
                        dropdownColor: GlassPalette.surfaceDialog(lbCtx),
                        isExpanded: true,
                        style: TextStyle(
                          color: GlassPalette.inkPrimary(lbCtx),
                          fontSize: 13,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Day of Night Class',
                        ),
                        items: AdminTeachersScreen.validNightClassDays
                            .map(
                              (d) => DropdownMenuItem<String>(
                                value: d.value,
                                child: Text(
                                  d.label,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          setDlgState(() => selectedNightDay = v ?? '');
                        },
                      );
                      if (isCompact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            nightCodeField,
                            const SizedBox(height: 10),
                            nightDayDropdown,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: nightCodeField),
                          const SizedBox(width: 8),
                          Expanded(child: nightDayDropdown),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: selectedDivision,
                    isExpanded: true,
                    dropdownColor: GlassPalette.surfaceDialog(ctx),
                    style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                    decoration: InputDecoration(
                      labelText: 'Division',
                      prefixIcon: Icon(
                        Icons.apartment_rounded,
                        color: GlassPalette.inkMuted(ctx),
                      ),
                    ),
                    items: divisionOptions
                        .map(
                          (d) => DropdownMenuItem<String>(
                            value: d,
                            child: Text(d),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlgState(() => selectedDivision = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: selectedDept,
                    isExpanded: true,
                    dropdownColor: GlassPalette.surfaceDialog(ctx),
                    style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                    decoration: InputDecoration(
                      labelText: 'Department',
                      prefixIcon: Icon(
                        Icons.account_tree_outlined,
                        color: GlassPalette.inkMuted(ctx),
                      ),
                    ),
                    items: deptOptions
                        .map(
                          (d) => DropdownMenuItem<String>(
                            value: d,
                            child: Text(d),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlgState(() => selectedDept = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<TeacherLeadershipRole>(
                    initialValue: selectedLeadership,
                    isExpanded: true,
                    dropdownColor: GlassPalette.surfaceDialog(ctx),
                    style: TextStyle(
                      color: GlassPalette.inkPrimary(ctx),
                      fontSize: 13.5,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Leadership Role',
                      prefixIcon: Icon(
                        Icons.workspace_premium_outlined,
                        color: GlassPalette.accentInk(ctx, GlassPalette.amber),
                      ),
                    ),
                    items: TeacherLeadershipRole.values
                        .map(
                          (r) => DropdownMenuItem<TeacherLeadershipRole>(
                            value: r,
                            child: Text(
                              r == TeacherLeadershipRole.hod
                                  ? 'HOD ($selectedDept)'
                                  : r.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setDlgState(() {
                          selectedLeadership = v;
                          switch (v) {
                            case TeacherLeadershipRole.headTeacherJuniorPrimary:
                              selectedSchoolLevel =
                                  TeacherSchoolLevel.juniorPrimary;
                            case TeacherLeadershipRole.headTeacherSeniorPrimary:
                              selectedSchoolLevel =
                                  TeacherSchoolLevel.seniorPrimary;
                            case TeacherLeadershipRole
                                  .vicePrincipalJuniorSecondary:
                              selectedSchoolLevel =
                                  TeacherSchoolLevel.juniorSecondary;
                            case TeacherLeadershipRole
                                  .vicePrincipalSeniorSecondary:
                              selectedSchoolLevel =
                                  TeacherSchoolLevel.seniorSecondary;
                            default:
                              break;
                          }
                        });
                      }
                    },
                  ),
                  if (selectedLeadership.isHeadStaff) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: GlassPill(
                        label: selectedLeadership.isHod
                            ? 'Head Staff • HOD of $selectedDept'
                            : 'Head Staff • ${selectedLeadership.label}',
                        icon: Icons.verified_user_rounded,
                        color: GlassPalette.amber,
                        selected: true,
                        fontSize: 11,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Is teacher for Saturday class',
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(ctx),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      'Include this teacher in Saturday assessment allocations',
                      style: TextStyle(
                        color: GlassPalette.inkMuted(ctx),
                        fontSize: 11.5,
                      ),
                    ),
                    value: isSaturdayTeacher,
                    onChanged: (v) =>
                        setDlgState(() => isSaturdayTeacher = v),
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Active',
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(ctx),
                        fontSize: 13.5,
                      ),
                    ),
                    value: active,
                    onChanged: (v) => setDlgState(() => active = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.cyan,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: saving
                  ? null
                  : () async {
                      final newName = nameCtrl.text.trim();
                      final newCode = codeCtrl.text.trim();
                      if (newName.isEmpty || newCode.isEmpty) {
                        return;
                      }

                      final isNameChanged = !isNew &&
                          existing.name.trim().toLowerCase() !=
                              newName.toLowerCase();

                      var removeOldRecords = false;
                      TeacherRecordSummary? oldSummary;
                      var confirmed = false;

                      if (isNameChanged) {
                        setDlgState(() => saving = true);
                        try {
                          final map = await store
                              .inspectTeacherAppraisalHistory([existing]);
                          oldSummary = map[existing.id];
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDlgState(() => saving = false);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Failed to check appraisal records: $e',
                                ),
                              ),
                            );
                          }
                          return;
                        }
                        if (!ctx.mounted) return;
                        setDlgState(() => saving = false);
                      }

                      if (oldSummary != null && oldSummary.hasRecords) {
                        final action = await showDialog<String>(
                          context: ctx,
                          builder: (cCtx) => AlertDialog(
                            backgroundColor: GlassPalette.surfaceDialog(cCtx),
                            title: Text(
                              'Teacher Name Changed — Appraisal Records Found',
                              style: TextStyle(
                                color: GlassPalette.inkPrimary(cCtx),
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            content: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 460),
                              child: Text(
                                'You changed ${existing!.name} (Code ${existing.staffCode}) to $newName.\n\n'
                                '${existing.name} currently has ${oldSummary!.recordCount} appraisal record(s) '
                                'spanning ${oldSummary.weeksRecorded} week(s) (since ${oldSummary.firstRecordDateLabel}).\n\n'
                                'If this is a new teacher replacing ${existing.name}, would you like to remove ${existing.name}\'s old appraisal records or keep them?',
                                style: TextStyle(
                                  color: GlassPalette.inkSecondary(cCtx),
                                  height: 1.4,
                                ),
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(cCtx).pop(),
                                child: const Text('Cancel'),
                              ),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: GlassPalette.cyan,
                                  foregroundColor: GlassPalette.bgDeep,
                                ),
                                onPressed: () =>
                                    Navigator.of(cCtx).pop('keep'),
                                child: const Text(
                                  'Keep Appraisal Records',
                                  style: TextStyle(fontWeight: FontWeight.w800),
                                ),
                              ),
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  backgroundColor:
                                      GlassPalette.rose.withValues(alpha: 0.16),
                                  foregroundColor: GlassPalette.accentInk(
                                    cCtx,
                                    GlassPalette.rose,
                                  ),
                                  side: const BorderSide(
                                    color: GlassPalette.rose,
                                    width: 1.4,
                                  ),
                                ),
                                onPressed: () =>
                                    Navigator.of(cCtx).pop('remove'),
                                child: Text(
                                  'Remove Old Records & Save',
                                  style: TextStyle(
                                    color: GlassPalette.accentInk(
                                      cCtx,
                                      GlassPalette.rose,
                                    ),
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                        if (action == null) return;
                        confirmed = true;
                        removeOldRecords = action == 'remove';
                      } else {
                        confirmed = await showGlassConfirmDialog(
                          ctx,
                          title: isNew
                              ? 'Confirm Add Teacher'
                              : 'Confirm Save Teacher',
                          message:
                              'Save $newName (Code $newCode) in $selectedDept ($selectedDivision)?',
                          confirmLabel: isNew ? 'Add Teacher' : 'Save Changes',
                          confirmColor: GlassPalette.cyan,
                          icon: Icons.badge_rounded,
                        );
                      }

                      if (!confirmed || !ctx.mounted) return;
                      setDlgState(() => saving = true);
                      try {
                        final nextSection = selectedSchoolLevel.dbValue;
                        final item = (existing ??
                                const StaffMember(
                                  id: '',
                                  staffCode: '',
                                  name: '',
                                  department: 'Academic',
                                ))
                            .copyWith(
                          name: newName,
                          staffCode: newCode,
                          nightCode: nightCodeCtrl.text.trim().toUpperCase(),
                          nightClassDay: selectedNightDay,
                          isSaturdayTeacher: isSaturdayTeacher,
                          department: selectedDivision,
                          staffGroup: selectedDept,
                          schoolSection: nextSection,
                          allocationLevel: selectedAllocationLevel.dbValue,
                          leadershipRole: selectedLeadership,
                          isHeadStaff: selectedLeadership.isHeadStaff,
                          role: selectedLeadership == TeacherLeadershipRole.none
                              ? 'Staff'
                              : selectedLeadership.label,
                          active: active,
                        );
                        savedResult = await store.saveStaffMemberWithConsent(
                          item,
                          isNew: isNew,
                          removeOldRecords: removeOldRecords,
                          oldRecordSummary: oldSummary,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                isNew
                                    ? 'Successful: Added ${item.name}.'
                                    : (removeOldRecords
                                        ? 'Successful: Replaced with ${item.name} and removed old records.'
                                        : 'Successful: Updated ${item.name}.'),
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        setDlgState(() => saving = false);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Failed: $e')),
                          );
                        }
                      }
                    },
              child: Text(saving ? 'Saving...' : 'Save'),
            ),
          ],
        ),
      ),
    );
  return savedResult;
}

class _StatBox extends StatelessWidget {
  const _StatBox(this.label, this.value, this.color);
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
          color: color.withValues(alpha: 0.14),
          border: Border.all(color: color.withValues(alpha: 0.35)),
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
              style: TextStyle(
                fontSize: 10,
                color: GlassPalette.inkSecondary(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BulkDeleteConsentDialog extends StatefulWidget {
  const _BulkDeleteConsentDialog({
    required this.selectedCount,
    required this.withRecords,
    required this.zeroRecordCount,
    required this.summaries,
    required this.initialThreshold,
  });

  final int selectedCount;
  final List<StaffMember> withRecords;
  final int zeroRecordCount;
  final Map<String, TeacherRecordSummary> summaries;
  final int initialThreshold;

  @override
  State<_BulkDeleteConsentDialog> createState() =>
      _BulkDeleteConsentDialogState();
}

class _BulkDeleteConsentDialogState extends State<_BulkDeleteConsentDialog> {
  late int _threshold;
  late TextEditingController _thresholdCtrl;
  late Map<String, bool> _deleteRecordMap;

  @override
  void initState() {
    super.initState();
    _threshold = widget.initialThreshold.clamp(1, 14);
    _thresholdCtrl = TextEditingController(text: '$_threshold');
    _deleteRecordMap = {
      for (final s in widget.withRecords)
        s.id: (widget.summaries[s.id]?.weeksRecorded ?? 0) < _threshold,
    };
  }

  @override
  void dispose() {
    _thresholdCtrl.dispose();
    super.dispose();
  }

  void _setThresholdAndRefresh(int val, {bool syncText = true}) {
    setState(() {
      _threshold = val.clamp(1, 14);
      for (final s in widget.withRecords) {
        _deleteRecordMap[s.id] =
            (widget.summaries[s.id]?.weeksRecorded ?? 0) < _threshold;
      }
      if (syncText && _thresholdCtrl.text != '$_threshold') {
        _thresholdCtrl.text = '$_threshold';
        _thresholdCtrl.selection = TextSelection.collapsed(
          offset: _thresholdCtrl.text.length,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final deleteHistCount = _deleteRecordMap.values.where((v) => v).length;
    final keepHistCount = widget.withRecords.length - deleteHistCount;

    return AlertDialog(
      backgroundColor: GlassPalette.surfaceDialog(context),
      title: Text(
        'Bulk Delete & Appraisal Consent',
        style: TextStyle(
          color: GlassPalette.inkPrimary(context),
          fontWeight: FontWeight.w800,
        ),
      ),
      content: SizedBox(
        width: 580,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: GlassPalette.amber.withValues(alpha: 0.12),
                border: Border.all(
                  color: GlassPalette.amber.withValues(alpha: 0.42),
                ),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Delete appraisal records for teachers with fewer than',
                    style: TextStyle(
                      color: GlassPalette.inkPrimary(context),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Decrease weeks',
                        visualDensity: VisualDensity.compact,
                        onPressed: _threshold <= 1
                            ? null
                            : () => _setThresholdAndRefresh(_threshold - 1),
                        icon: Icon(
                          Icons.remove_circle_outline_rounded,
                          color: GlassPalette.accentInk(
                            context,
                            GlassPalette.amber,
                          ),
                          size: 20,
                        ),
                      ),
                      SizedBox(
                        width: 52,
                        child: TextField(
                          controller: _thresholdCtrl,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(context),
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 7,
                            ),
                          ),
                          onChanged: (raw) {
                            final parsed = int.tryParse(raw.trim());
                            if (parsed != null &&
                                parsed >= 1 &&
                                parsed <= 14) {
                              _setThresholdAndRefresh(
                                parsed,
                                syncText: false,
                              );
                            }
                          },
                        ),
                      ),
                      IconButton(
                        tooltip: 'Increase weeks',
                        visualDensity: VisualDensity.compact,
                        onPressed: _threshold >= 14
                            ? null
                            : () => _setThresholdAndRefresh(_threshold + 1),
                        icon: Icon(
                          Icons.add_circle_outline_rounded,
                          color: GlassPalette.accentInk(
                            context,
                            GlassPalette.amber,
                          ),
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    'week(s) of records',
                    style: TextStyle(
                      color: GlassPalette.inkPrimary(context),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: GlassPalette.accentInk(
                        context,
                        GlassPalette.amber,
                      ),
                      side: BorderSide(
                        color: GlassPalette.amber.withValues(alpha: 0.65),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                    ),
                    onPressed: () {
                      final parsed =
                          int.tryParse(_thresholdCtrl.text.trim()) ??
                              _threshold;
                      _setThresholdAndRefresh(parsed);
                    },
                    child: const Text(
                      'Apply Threshold',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 240,
              child: SingleChildScrollView(
                child: Column(
                  children: widget.withRecords.map((staff) {
                    final summary = widget.summaries[staff.id]!;
                    final willDelete = _deleteRecordMap[staff.id] ?? false;
                    final below = summary.weeksRecorded < _threshold;
                    final statusText = below
                        ? (willDelete
                            ? '< $_threshold week(s) (Will delete records)'
                            : '< $_threshold week(s) (Will keep records)')
                        : (willDelete
                            ? '≥ $_threshold week(s) (Will delete records)'
                            : '≥ $_threshold week(s) (Will keep records)');
                    final pillColor =
                        willDelete ? GlassPalette.rose : GlassPalette.emerald;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: GlassPalette.subtleTileBg(context),
                        border: Border.all(
                          color: pillColor.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${staff.name} (${staff.staffCode})',
                                  style: TextStyle(
                                    color: GlassPalette.inkPrimary(context),
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    GlassPill(
                                      label:
                                          '${summary.weeksRecorded} wk(s) • ${summary.recordCount} record(s)',
                                      color: GlassPalette.cyan,
                                      fontSize: 10.5,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                    ),
                                    GlassPill(
                                      label: statusText,
                                      color: pillColor,
                                      selected: true,
                                      fontSize: 10.5,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Checkbox(
                                value: willDelete,
                                activeColor: GlassPalette.rose,
                                onChanged: (v) {
                                  setState(() {
                                    _deleteRecordMap[staff.id] = v ?? false;
                                  });
                                },
                              ),
                              Text(
                                'Delete records?',
                                style: TextStyle(
                                  color: GlassPalette.inkMuted(context),
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            if (widget.zeroRecordCount > 0) ...[
              const SizedBox(height: 6),
              Text(
                '+ ${widget.zeroRecordCount} selected teacher(s) with no appraisal records',
                style: TextStyle(
                  color: GlassPalette.inkSecondary(context),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: GlassPalette.rose,
            foregroundColor: Colors.white,
          ),
          onPressed: () {
            final ids = <String>{
              for (final e in _deleteRecordMap.entries)
                if (e.value) e.key,
            };
            Navigator.of(context).pop(ids);
          },
          child: Text(
            'Confirm Delete (${widget.selectedCount} teachers removed • $deleteHistCount appraisal histories deleted • $keepHistCount histories kept)',
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}
