import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Admin Allocation Control Hub:
/// - Auto-generate 9-week balanced allocations across active Directorate users
/// - Download formatted `.xlsx` workbook
/// - Upload edited `.xlsx` workbook, preview detected changes, and live-sync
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

    final filtered = store.allocations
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
                          '9-Week Allocations',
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

              // Term Start Date Row
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _pickTermStartDate(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: Colors.white.withValues(alpha: 0.08),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.date_range_rounded,
                        color: GlassPalette.cyan,
                        size: 19,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Week 1 Start Date: $termDateStr',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const Text(
                        'Change',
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
                    onPressed: _busy ? null : () => _autoGenerate(context),
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: Text(
                      _busy
                          ? 'Working...'
                          : 'Auto-Generate 9-Week Plan',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  GlassPill(
                    label: 'Download Excel (.xlsx)',
                    icon: Icons.download_rounded,
                    color: GlassPalette.emerald,
                    selected: true,
                    onTap: store.allocations.isEmpty || _busy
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
                    label: 'Start New Term',
                    icon: Icons.restart_alt_rounded,
                    color: GlassPalette.rose,
                    selected: true,
                    onTap: _busy ? null : () => _confirmNewTerm(context),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Week 1..9 Selector
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: List.generate(9, (i) {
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
              'No allocation slots for this filter yet. Click "Auto-Generate 9-Week Plan" above.',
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
                      GlassPill(
                        label: slot.dutyMode.label,
                        color: slot.dutyMode == DutyMode.controlRoom
                            ? GlassPalette.amber
                            : GlassPalette.cyan,
                        selected: true,
                        fontSize: 10,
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

  Future<void> _pickTermStartDate(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: widget.store.config.termStartDate,
      firstDate: DateTime(2024),
      lastDate: DateTime(2032),
    );
    if (picked != null) {
      await widget.store.updateConfig(
        widget.store.config.copyWith(termStartDate: picked),
      );
    }
  }

  Future<void> _confirmNewTerm(BuildContext context) async {
    final titleCtrl = TextEditingController(
      text: widget.store.config.termTitle,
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
              GlassTextField(
                controller: titleCtrl,
                hint: 'New Term Title (e.g. SECOND TERM 2026/2027)',
                prefixIcon: Icons.school_outlined,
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
                final title = titleCtrl.text.trim();
                if (title.isEmpty) return;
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
                        content: Text('Started $title (Week 1). History cleared.'),
                      ),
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
    setState(() => _busy = true);
    try {
      final slots = await widget.store.generateNineWeekAllocations();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Generated & synced ${slots.length} balanced allocation slots across Weeks 1–9!',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
                    if (diff.errors.isNotEmpty) ...[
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
                    if (diff.warnings.isNotEmpty) ...[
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
                            Navigator.of(ctx).pop();
                            await widget.store
                                .applyImportedAllocations(diff.parsedSlots);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Synced ${diff.parsedSlots.length} updated allocation slots live to Supabase!',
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
}
