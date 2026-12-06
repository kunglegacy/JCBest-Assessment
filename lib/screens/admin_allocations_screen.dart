import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Admin Allocation Control Hub:
/// - Auto-generate 11-week balanced allocations across active Directorate users
/// - Download formatted `.xlsx` official template workbook
/// - Upload edited `.xlsx` workbook, preview cell-level validation & diffs, and live-sync
class AdminAllocationsScreen extends StatefulWidget {
  const AdminAllocationsScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AdminAllocationsScreen> createState() => _AdminAllocationsScreenState();
}

class _AdminAllocationsScreenState extends State<AdminAllocationsScreen> {
  int _selectedWeek = 1;
  String? _selectedDay;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final termDateStr =
        store.config.termStartDate.toIso8601String().split('T').first;

    final activePlanSlots = store.draftAllocations.isNotEmpty
        ? store.draftAllocations
        : store.allocations;

    final filtered = activePlanSlots
        .where((s) => s.weekNumber == _selectedWeek)
        .where(
          (s) =>
              _selectedDay == null ||
              s.dayOfWeek.toLowerCase() == _selectedDay!.toLowerCase(),
        )
        .toList()
      ..sort((a, b) {
        final d = a.scheduledDate.compareTo(b.scheduledDate);
        if (d != 0) return d;
        return a.officerName.compareTo(b.officerName);
      });

    final activeDirCount = store.allProfiles
        .where((p) => p.role == UserRole.directorate && p.isActive)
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
                        const Text(
                          '11-Week Allocations',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          '${store.config.termTitle} • Active: Week ${store.effectiveCurrentWeek}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: GlassPalette.cyan,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GlassPill(
                    label: '$activeDirCount Active Officers',
                    color: GlassPalette.emerald,
                    selected: true,
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Term Start Date Row (Disabled while term is active Weeks 1..13)
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: store.isTermLocked
                    ? null
                    : () => _openTermSettingsDialog(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: Colors.white.withValues(
                      alpha: store.isTermLocked ? 0.04 : 0.08,
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        store.isTermLocked
                            ? Icons.lock_outline_rounded
                            : Icons.date_range_rounded,
                        color: store.isTermLocked
                            ? GlassPalette.textMuted
                            : GlassPalette.cyan,
                        size: 19,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          store.isTermLocked
                              ? 'Week 1 Start: $termDateStr (Locked until after Week 13)'
                              : 'Term & Week 1 Start: $termDateStr',
                          style: TextStyle(
                            color: store.isTermLocked
                                ? GlassPalette.textMuted
                                : Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      if (!store.isTermLocked)
                        const Text(
                          'Edit',
                          style: TextStyle(
                            color: GlassPalette.cyan,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  ElevatedButton.icon(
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
                              : 'Auto-Generate 11-Week Plan'),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  GlassPill(
                    label: 'Download Excel (.xlsx)',
                    icon: Icons.download_rounded,
                    color: GlassPalette.emerald,
                    selected: true,
                    onTap: (store.allocations.isEmpty &&
                                store.draftAllocations.isEmpty) ||
                            _busy
                        ? null
                        : () => _downloadExcel(context),
                  ),
                  GlassPill(
                    label: 'Upload Edited .xlsx',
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
                    label: store.isTermLocked
                        ? 'New Term (After Wk 13)'
                        : 'Start New Term',
                    icon: store.isTermLocked
                        ? Icons.lock_rounded
                        : Icons.restart_alt_rounded,
                    color: store.isTermLocked
                        ? GlassPalette.textMuted
                        : GlassPalette.rose,
                    selected: !store.isTermLocked,
                    onTap: (_busy || store.isTermLocked)
                        ? null
                        : () => _confirmNewTerm(context),
                  ),
                ],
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
                    style: const TextStyle(
                      color: Colors.white,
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

        // Week 1..11 Selector
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: List.generate(11, (i) {
              final wk = i + 1;
              return Padding(
                padding: const EdgeInsets.only(right: 7),
                child: GlassPill(
                  label: 'Week $wk',
                  color: GlassPalette.cyan,
                  selected: _selectedWeek == wk,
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
        const SizedBox(height: 12),

        if (filtered.isEmpty)
          const GlassCard(
            child: Text(
              'No allocation slots for this filter yet. Click "Auto-Generate 11-Week Plan" above.',
              style: TextStyle(color: GlassPalette.textSecondary),
            ),
          )
        else
          ...filtered.map((slot) {
            final accent = GlassPalette.accentForCategory(slot.category);
            final dateStr =
                slot.scheduledDate.toIso8601String().split('T').first;
            return GlassCard(
              margin: const EdgeInsets.only(bottom: 10),
              tintColor: accent,
              tintAlpha: 0.08,
              borderColor: accent.withValues(alpha: 0.30),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${slot.officerName} • ${slot.dayOfWeek} ($dateStr)',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GlassPill(
                            label: '${slot.staffCodes.length} codes',
                            color: GlassPalette.cyan,
                            selected: true,
                            fontSize: 10,
                          ),
                          const SizedBox(width: 6),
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
                        ],
                      ),
                    ],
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
                    children: slot.staffCodes
                        .map(
                          (c) => GlassPill(
                            label: c,
                            color: accent,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            fontSize: 11,
                          ),
                        )
                        .toList(),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  static const List<String> _termOptions = [
    'FIRST TERM',
    'SECOND TERM',
    'THIRD TERM',
  ];

  String _extractTermPart(String fullTitle) {
    final upper = fullTitle.toUpperCase();
    for (final t in _termOptions) {
      if (upper.startsWith(t)) return t;
    }
    return 'FIRST TERM';
  }

  String _extractSessionPart(String fullTitle) {
    final match = RegExp(r'\d{4}/\d{4}').firstMatch(fullTitle);
    return match?.group(0) ?? '2026/2027';
  }

  Future<void> _openTermSettingsDialog(BuildContext context) async {
    var selectedTerm = _extractTermPart(widget.store.config.termTitle);
    final sessionCtrl = TextEditingController(
      text: _extractSessionPart(widget.store.config.termTitle),
    );
    var startDate = widget.store.config.termStartDate;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: GlassPalette.bgMid,
          title: const Text(
            'Term & Week 1 Settings',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedTerm,
                dropdownColor: GlassPalette.bgMid,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'Term'),
                items: _termOptions
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setDlgState(() => selectedTerm = v);
                },
              ),
              const SizedBox(height: 10),
              GlassTextField(
                controller: sessionCtrl,
                hint: 'Session (Format: 2026/2027)',
                prefixIcon: Icons.calendar_view_week_rounded,
              ),
              const SizedBox(height: 4),
              const Text(
                'Format: YYYY/YYYY (e.g. 2026/2027)',
                style: TextStyle(fontSize: 11, color: GlassPalette.textMuted),
              ),
              const SizedBox(height: 10),
              GlassPill(
                label:
                    'Week 1 Start: ${startDate.toIso8601String().split('T').first}',
                icon: Icons.calendar_today_rounded,
                color: GlassPalette.cyan,
                selected: true,
                onTap: () async {
                  final p = await showDatePicker(
                    context: ctx,
                    initialDate: startDate,
                    firstDate: DateTime(2024),
                    lastDate: DateTime(2032),
                  );
                  if (p != null) setDlgState(() => startDate = p);
                },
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
                backgroundColor: GlassPalette.cyan,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: () async {
                final sess = sessionCtrl.text.trim();
                if (!RegExp(r'^\d{4}/\d{4}$').hasMatch(sess)) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Failed: Session must follow YYYY/YYYY format (e.g. 2026/2027).',
                      ),
                    ),
                  );
                  return;
                }
                final confirm = await showDialog<bool>(
                  context: ctx,
                  builder: (c2) => AlertDialog(
                    backgroundColor: GlassPalette.bgMid,
                    title: const Text(
                      'Confirm Term Settings?',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    content: Text(
                      'Save $selectedTerm $sess with Week 1 starting ${startDate.toIso8601String().split('T').first}?',
                      style: const TextStyle(color: GlassPalette.textSecondary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(c2).pop(false),
                        child: const Text('Cancel'),
                      ),
                      ElevatedButton(
                        onPressed: () => Navigator.of(c2).pop(true),
                        child: const Text('Confirm Save'),
                      ),
                    ],
                  ),
                );
                if (confirm != true) return;
                if (ctx.mounted) Navigator.of(ctx).pop();
                try {
                  await widget.store.updateConfig(
                    widget.store.config.copyWith(
                      termTitle: '$selectedTerm $sess',
                      termStartDate: startDate,
                    ),
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Successful: Saved $selectedTerm $sess.',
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
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmNewTerm(BuildContext context) async {
    var selectedTerm = 'FIRST TERM';
    final sessionCtrl = TextEditingController(
      text: _extractSessionPart(widget.store.config.termTitle),
    );
    var startDate = DateTime.now();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: GlassPalette.bgMid,
          title: const Text(
            'Conclude Term & Start New Term',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Concluding the term deletes all current term history, drafts, and allocations, and anchors Week 1 to the new start date.',
                style: TextStyle(color: GlassPalette.rose, fontSize: 12),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: selectedTerm,
                dropdownColor: GlassPalette.bgMid,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'Term'),
                items: _termOptions
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setDlgState(() => selectedTerm = v);
                },
              ),
              const SizedBox(height: 10),
              GlassTextField(
                controller: sessionCtrl,
                hint: 'Session (Format: 2026/2027)',
                prefixIcon: Icons.school_outlined,
              ),
              const SizedBox(height: 4),
              const Text(
                'Format: YYYY/YYYY (e.g. 2026/2027)',
                style: TextStyle(fontSize: 11, color: GlassPalette.textMuted),
              ),
              const SizedBox(height: 10),
              GlassPill(
                label:
                    'Week 1 Start: ${startDate.toIso8601String().split('T').first}',
                icon: Icons.calendar_today_rounded,
                color: GlassPalette.cyan,
                selected: true,
                onTap: () async {
                  final p = await showDatePicker(
                    context: ctx,
                    initialDate: startDate,
                    firstDate: DateTime(2024),
                    lastDate: DateTime(2032),
                  );
                  if (p != null) setDlgState(() => startDate = p);
                },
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
                backgroundColor: GlassPalette.rose,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final sess = sessionCtrl.text.trim();
                if (!RegExp(r'^\d{4}/\d{4}$').hasMatch(sess)) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Failed: Session must follow YYYY/YYYY format (e.g. 2026/2027).',
                      ),
                    ),
                  );
                  return;
                }
                final title = '$selectedTerm $sess';
                Navigator.of(ctx).pop();
                setState(() => _busy = true);
                try {
                  await widget.store.concludeTermAndStartNewTerm(
                    newTermTitle: title,
                    newTermStart: startDate,
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Successful: Started $title (Week 1).',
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
              child: const Text('Conclude & Reset'),
            ),
          ],
        ),
      ),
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
          backgroundColor: GlassPalette.bgMid,
          title: Text(
            'Generated ${slots.length} Slots (Draft)',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
            ),
          ),
          content: const Text(
            'Download the official Excel template to preview the 11-week plan. Saved as a draft until you click Push Allocation.',
            style: TextStyle(color: GlassPalette.textSecondary, height: 1.4),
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
            backgroundColor: GlassPalette.bgMid,
            title: const Text(
              'Confirm Push Allocation',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Push ${widget.store.draftAllocations.length} allocation slots to the live database? Type COMMIT CHANGES in capital letters to confirm.',
                  style: const TextStyle(
                    color: GlassPalette.textSecondary,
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
    setState(() => _busy = true);
    try {
      final result = await widget.store.downloadAllocationsWorkbook();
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
          tintColor: GlassPalette.bgMid,
          tintAlpha: 0.94,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Excel Allocation Import Preview',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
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
                      const Text(
                        'No changes detected compared to current live allocations.',
                        style: TextStyle(color: GlassPalette.textSecondary),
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
                                  color: color,
                                ),
                              ),
                              if (d.previousSlot != null)
                                Text(
                                  'Was: ${d.previousSlot!.officerName} -> [${d.previousSlot!.staffCodes.join(', ')}]',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: GlassPalette.textMuted,
                                  ),
                                ),
                              Text(
                                'Now: ${d.slot.officerName} -> [${d.slot.staffCodes.join(', ')}]',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.white,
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
        .where((p) => !p.isAdmin && p.isActive)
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
            backgroundColor: GlassPalette.bgMid,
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
                    const Row(
                      children: [
                        Icon(
                          Icons.person_add_alt_1_rounded,
                          color: GlassPalette.amber,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Move Teacher Code',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Assigns a teacher code to an officer on a specific week & day. If held by another officer that day, it moves automatically and recalculates counts.',
                      style: TextStyle(
                        color: GlassPalette.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: week,
                            dropdownColor: GlassPalette.bgMid,
                            style: const TextStyle(color: Colors.white),
                            decoration: const InputDecoration(
                              labelText: 'Week',
                              labelStyle: TextStyle(color: GlassPalette.textMuted),
                              border: OutlineInputBorder(),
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
                            dropdownColor: GlassPalette.bgMid,
                            style: const TextStyle(color: Colors.white),
                            decoration: const InputDecoration(
                              labelText: 'Day',
                              labelStyle: TextStyle(color: GlassPalette.textMuted),
                              border: OutlineInputBorder(),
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
                      dropdownColor: GlassPalette.bgMid,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Target Directorate Officer',
                        labelStyle: TextStyle(color: GlassPalette.textMuted),
                        border: OutlineInputBorder(),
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
                      dropdownColor: GlassPalette.bgMid,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: 'Teacher Code & Name',
                        labelStyle: TextStyle(color: GlassPalette.textMuted),
                        border: OutlineInputBorder(),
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
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Successful: Assigned ${selectedStaff.staffCode} to ${targetOfficer.fullName} (Wk $week $day).',
                                          ),
                                        ),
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

  Future<void> _openSplitSlotDialog(
    BuildContext context,
    AllocationSlot slot,
  ) async {
    final store = widget.store;
    final candidates = store.allProfiles
        .where(
          (p) =>
              !p.isAdmin &&
              p.isActive &&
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
          backgroundColor: GlassPalette.bgMid,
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
                      const Icon(
                        Icons.call_split_rounded,
                        color: GlassPalette.amber,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Split ${slot.officerName}\'s Day Allocation',
                          style: const TextStyle(
                            color: Colors.white,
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
                    style: const TextStyle(
                      color: GlassPalette.textSecondary,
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
                    child: const Text(
                      'Department-Aware Affinity: Same department officers first; otherwise closest group (Languages ↔ Social Sciences, Life Sciences ↔ Physical Sciences) randomized fairly.',
                      style: TextStyle(
                        color: GlassPalette.cyan,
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
                        style: const TextStyle(
                          color: Colors.white,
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
                      color: Colors.white.withValues(alpha: 0.04),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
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
                            style: const TextStyle(
                              color: Colors.white,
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
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Successful: Split ${slot.staffCodes.length} codes across ${dist.length} officers.',
                                        ),
                                      ),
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
              style: const TextStyle(
                fontSize: 11.5,
                color: GlassPalette.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            issue.problem,
            style: const TextStyle(
              fontSize: 12,
              color: Colors.white,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Fix: ${issue.recommendation}',
            style: const TextStyle(
              fontSize: 11.5,
              color: GlassPalette.cyan,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}
