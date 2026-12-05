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

  @override
  State<AdminTeachersScreen> createState() => _AdminTeachersScreenState();
}

class _AdminTeachersScreenState extends State<AdminTeachersScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _showInactive = false;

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
      ..sort((a, b) => a.name.compareTo(b.name));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.10,
          borderColor: GlassPalette.cyan.withValues(alpha: 0.28),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Teachers (${staffList.length})',
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  Row(
                    children: [
                      GlassPill(
                        label: _showInactive ? 'All Status' : 'Active Only',
                        color: GlassPalette.violet,
                        selected: _showInactive,
                        fontSize: 11,
                        onTap: () => setState(() => _showInactive = !_showInactive),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GlassPalette.cyan,
                          foregroundColor: GlassPalette.bgDeep,
                        ),
                        onPressed: () => _openStaffEditor(context, null),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text(
                          'Add Teacher',
                          style: TextStyle(fontWeight: FontWeight.w800),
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
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (staffList.isEmpty)
          const GlassCard(
            child: Text(
              'No teachers found.',
              style: TextStyle(color: GlassPalette.textSecondary),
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
                ? GlassPalette.colorForBand(result.ratingBand)
                : GlassPalette.textMuted;

            return GlassCard(
              margin: const EdgeInsets.only(bottom: 10),
              tintColor: staff.active ? Colors.white : GlassPalette.rose,
              tintAlpha: staff.active ? 0.08 : 0.10,
              onTap: () => _openTeacherSummary(
                context,
                staff: staff,
                result: result,
                submissions: subs,
                allocHistory: allocHistory,
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: GlassPalette.cyan.withValues(alpha: 0.15),
                    ),
                    child: Text(
                      staff.staffCode,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.cyan,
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
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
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
                            if (staff.assignedLocation.isNotEmpty)
                              staff.assignedLocation,
                          ].join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: GlassPalette.textMuted,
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
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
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
                      color: bandColor.withValues(alpha: 0.18),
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
                    icon: const Icon(
                      Icons.edit_outlined,
                      size: 18,
                      color: GlassPalette.textSecondary,
                    ),
                    onPressed: () => _openStaffEditor(context, staff),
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
          tintColor: GlassPalette.bgMid,
          tintAlpha: 0.95,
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
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          '${staff.effectiveDepartment()}${staff.subjects.isNotEmpty ? ' • ${staff.subjects}' : ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: GlassPalette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_rounded, color: GlassPalette.cyan),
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
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const Text(
                              'Schedule ↗',
                              style: TextStyle(
                                fontSize: 10,
                                color: GlassPalette.cyan,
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

              const Text(
                '10-Parameter Summary',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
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
                          style: const TextStyle(
                            color: GlassPalette.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          p.title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        result.hasScores ? val.toStringAsFixed(2) : '—',
                        style: const TextStyle(
                          color: GlassPalette.cyan,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 14),

              const Text(
                'Assessments Recorded',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              if (submissions.isEmpty)
                const Text(
                  'No assessments submitted yet.',
                  style: TextStyle(color: GlassPalette.textMuted, fontSize: 12),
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
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      '${sub.classRoom} • ${sub.subject} • ${sub.formattedDuration}',
                      style: const TextStyle(
                        color: GlassPalette.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                    trailing: Text(
                      sub.isAbsent ? 'ABSENT' : total.toStringAsFixed(2),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: sub.isAbsent
                            ? GlassPalette.rose
                            : GlassPalette.emerald,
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
          tintColor: GlassPalette.bgMid,
          tintAlpha: 0.95,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${staff.name} (${staff.staffCode}) — Schedule',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: allocHistory.isEmpty
                    ? const Center(
                        child: Text(
                          'No allocations found for this teacher.',
                          style: TextStyle(color: GlassPalette.textMuted),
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
                                  color: stColor,
                                ),
                              ),
                            ),
                            title: Text(
                              '${slot.dayOfWeek} ($dateStr)',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              'Officer: ${slot.officerName}',
                              style: const TextStyle(
                                color: GlassPalette.textSecondary,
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

  Future<void> _openStaffEditor(
    BuildContext context,
    StaffMember? existing,
  ) async {
    final isNew = existing == null;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final codeCtrl = TextEditingController(text: existing?.staffCode ?? '');
    final deptCtrl = TextEditingController(
      text: existing?.department ?? 'Academic',
    );
    final groupCtrl = TextEditingController(
      text: existing?.staffGroup ?? 'Physical Sciences',
    );
    final locCtrl = TextEditingController(
      text: existing?.assignedLocation ?? '',
    );
    final subjCtrl = TextEditingController(text: existing?.subjects ?? '');
    var active = existing?.active ?? true;
    var saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: GlassPalette.bgMid,
          title: Text(
            isNew ? 'Add Teacher' : 'Edit Teacher',
            style: const TextStyle(
              color: Colors.white,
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
                  const SizedBox(height: 8),
                  GlassTextField(
                    controller: codeCtrl,
                    hint: 'Staff Code (e.g. 12 or JCB-T-190)',
                    prefixIcon: Icons.badge_outlined,
                  ),
                  const SizedBox(height: 8),
                  GlassTextField(
                    controller: groupCtrl,
                    hint: 'Subject Group (e.g. Physical Sciences)',
                    prefixIcon: Icons.category_outlined,
                  ),
                  const SizedBox(height: 8),
                  GlassTextField(
                    controller: deptCtrl,
                    hint: 'Department (Academic / Operations)',
                    prefixIcon: Icons.account_tree_outlined,
                  ),
                  const SizedBox(height: 8),
                  GlassTextField(
                    controller: locCtrl,
                    hint: 'Classes Taught (e.g. SS1A; B9B)',
                    prefixIcon: Icons.meeting_room_outlined,
                  ),
                  const SizedBox(height: 8),
                  GlassTextField(
                    controller: subjCtrl,
                    hint: 'Subjects (e.g. Mathematics)',
                    prefixIcon: Icons.menu_book_outlined,
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Active',
                      style: TextStyle(color: Colors.white, fontSize: 13.5),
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
                      if (nameCtrl.text.trim().isEmpty ||
                          codeCtrl.text.trim().isEmpty) {
                        return;
                      }
                      setDlgState(() => saving = true);
                      try {
                        final item = (existing ??
                                const StaffMember(
                                  id: '',
                                  staffCode: '',
                                  name: '',
                                  department: 'Academic',
                                ))
                            .copyWith(
                          name: nameCtrl.text.trim(),
                          staffCode: codeCtrl.text.trim(),
                          department: deptCtrl.text.trim(),
                          staffGroup: groupCtrl.text.trim(),
                          assignedLocation: locCtrl.text.trim(),
                          subjects: subjCtrl.text.trim(),
                          active: active,
                        );
                        await widget.store.saveStaffMember(item, isNew: isNew);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      } catch (e) {
                        setDlgState(() => saving = false);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Save failed: $e')),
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
  }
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
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                fontSize: 10,
                color: GlassPalette.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
