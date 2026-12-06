import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../models/phase2_models.dart';
import '../services/daily_sheet_service.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Dedicated Directorate screen for downloading personalized password-protected
/// weekly Daily Assessment `.xlsx` templates (with dynamic Class & Subject
/// dropdowns) and uploading filled sheets by content.
class OfficerSheetsScreen extends StatefulWidget {
  const OfficerSheetsScreen({
    super.key,
    required this.store,
    this.onUploaded,
  });

  final AppraisalStore store;
  final VoidCallback? onUploaded;

  @override
  State<OfficerSheetsScreen> createState() => _OfficerSheetsScreenState();
}

class _OfficerSheetsScreenState extends State<OfficerSheetsScreen> {
  late int _selectedWeek;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _selectedWeek = widget.store.effectiveCurrentWeek.clamp(1, 11);
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final user = store.currentUser;
    final officerUpper = (user?.fullName ?? '').trim().toUpperCase();

    final weekSlots = store.allocations.where((s) {
      if (s.weekNumber != _selectedWeek) return false;
      return (user != null && s.officerId == user.id) ||
          s.officerName.trim().toUpperCase() == officerUpper;
    }).toList();

    final totalCodes = weekSlots.fold<int>(
      0,
      (sum, s) => sum + s.staffCodes.length,
    );

    final uploadedCount = store.submissions.where((s) {
      final mine = (user != null && s.officerId == user.id) ||
          s.officerName.trim().toUpperCase() == officerUpper;
      return mine && s.isExcelUpload;
    }).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        // 1. Download Card
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.11,
          borderColor: GlassPalette.cyan.withValues(alpha: 0.34),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: GlassPalette.cyan.withValues(alpha: 0.22),
                    ),
                    child: const Icon(
                      Icons.download_rounded,
                      color: GlassPalette.cyan,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Download Assessment Sheet',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _selectedWeek,
                      dropdownColor: GlassPalette.bgMid,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Week',
                        labelStyle: TextStyle(color: GlassPalette.textMuted),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: List.generate(
                        11,
                        (i) => DropdownMenuItem<int>(
                          value: i + 1,
                          child: Text('Week ${i + 1}'),
                        ),
                      ),
                      onChanged: _busy
                          ? null
                          : (v) {
                              if (v != null) setState(() => _selectedWeek = v);
                            },
                    ),
                  ),
                  const SizedBox(width: 12),
                  GlassPill(
                    label: '$totalCodes Assigned',
                    color: GlassPalette.emerald,
                    selected: true,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GlassPalette.cyan,
                    foregroundColor: GlassPalette.bgDeep,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  onPressed: _busy ? null : () => _downloadSheet(context),
                  icon: const Icon(Icons.table_view_rounded, size: 19),
                  label: Text(
                    _busy
                        ? 'Preparing Sheet...'
                        : 'Download Week $_selectedWeek (.xlsx)',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. Upload Card
        GlassCard(
          tintColor: GlassPalette.violet,
          tintAlpha: 0.11,
          borderColor: GlassPalette.violet.withValues(alpha: 0.34),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: GlassPalette.violet.withValues(alpha: 0.22),
                    ),
                    child: const Icon(
                      Icons.upload_file_rounded,
                      color: GlassPalette.violet,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Upload Completed Sheet',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        if (uploadedCount > 0)
                          Text(
                            '$uploadedCount uploaded this term',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: GlassPalette.violet,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GlassPalette.violet,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  onPressed: _busy ? null : () => _uploadSheet(context),
                  icon: const Icon(Icons.cloud_upload_rounded, size: 19),
                  label: const Text(
                    'Select Filled .xlsx File',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _downloadSheet(BuildContext context) async {
    setState(() => _busy = true);
    try {
      final msg = await widget.store.downloadMyWeeklyDailySheet(
        weekNumber: _selectedWeek,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _uploadSheet(BuildContext context) async {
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

    final result = widget.store.previewDailySheetUpload(bytes);
    if (!context.mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _UploadPreviewSheet(
        result: result,
        store: widget.store,
        onCommitted: (count) {
          Navigator.of(ctx).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Uploaded $count assessment(s) to database.'),
            ),
          );
          widget.onUploaded?.call();
        },
      ),
    );
  }
}

class _UploadPreviewSheet extends StatefulWidget {
  const _UploadPreviewSheet({
    required this.result,
    required this.store,
    required this.onCommitted,
  });

  final DailySheetImportResult result;
  final AppraisalStore store;
  final void Function(int count) onCommitted;

  @override
  State<_UploadPreviewSheet> createState() => _UploadPreviewSheetState();
}

class _UploadPreviewSheetState extends State<_UploadPreviewSheet> {
  bool _submitting = false;

  @override
  Widget build(BuildContext context) {
    final res = widget.result;

    return DraggableScrollableSheet(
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
            const Text(
              'Daily Assessment Upload Preview',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (res.detectedWeek != null)
                  GlassPill(
                    label: 'Week ${res.detectedWeek}',
                    color: GlassPalette.cyan,
                    selected: true,
                  ),
                if (res.detectedOfficerName.isNotEmpty)
                  GlassPill(
                    label: res.detectedOfficerName,
                    color: GlassPalette.violet,
                    selected: true,
                  ),
                GlassPill(
                  label: '${res.submissions.length} Ready',
                  color: GlassPalette.emerald,
                  selected: true,
                ),
                if (res.errorIssues.isNotEmpty)
                  GlassPill(
                    label: '${res.errorIssues.length} Errors',
                    color: GlassPalette.rose,
                    selected: true,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                children: [
                  if (res.errorIssues.isNotEmpty) ...[
                    Text(
                      'ERRORS (${res.errorIssues.length}):',
                      style: const TextStyle(
                        color: GlassPalette.rose,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...res.errorIssues.map((i) => _SheetIssueCard(issue: i)),
                    const SizedBox(height: 10),
                  ],
                  if (res.warningIssues.isNotEmpty) ...[
                    Text(
                      'WARNINGS (${res.warningIssues.length}):',
                      style: const TextStyle(
                        color: GlassPalette.amber,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...res.warningIssues.map((i) => _SheetIssueCard(issue: i)),
                    const SizedBox(height: 10),
                  ],
                  ...res.submissions.map((sub) {
                    final projected = ScoringEngine.projectSingleSubmission(
                      submission: sub,
                      config: widget.store.config,
                    ).fold<double>(0.0, (a, b) => a + b);
                    return GlassCard(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(11),
                      tintColor: GlassPalette.emerald,
                      tintAlpha: 0.09,
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${sub.matchedTeacherName} (${sub.teacherCode})',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${sub.dayOfWeek} • ${sub.classRoom} • ${sub.subject}',
                                  style: const TextStyle(
                                    color: GlassPalette.textSecondary,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              color:
                                  GlassPalette.emerald.withValues(alpha: 0.2),
                            ),
                            child: Text(
                              projected.toStringAsFixed(2),
                              style: const TextStyle(
                                color: GlassPalette.emerald,
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                              ),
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
                  onPressed: _submitting ? null : () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GlassPalette.emerald,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _submitting ||
                          res.hasErrors ||
                          res.submissions.isEmpty
                      ? null
                      : () async {
                          setState(() => _submitting = true);
                          try {
                            final count = await widget.store
                                .commitDailySheetUpload(res.submissions);
                            widget.onCommitted(count);
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Upload failed: $e')),
                              );
                            }
                          } finally {
                            if (mounted) setState(() => _submitting = false);
                          }
                        },
                  icon: const Icon(Icons.check_circle_rounded, size: 18),
                  label: Text(
                    _submitting
                        ? 'Submitting...'
                        : 'Submit ${res.submissions.length} Assessment(s)',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetIssueCard extends StatelessWidget {
  const _SheetIssueCard({required this.issue});

  final AllocationImportIssue issue;

  @override
  Widget build(BuildContext context) {
    final isErr = issue.severity == AllocationIssueSeverity.error;
    final color = isErr ? GlassPalette.rose : GlassPalette.amber;

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      tintColor: color,
      tintAlpha: 0.12,
      borderColor: color.withValues(alpha: 0.42),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            issue.locationLabel,
            style: TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          if (issue.foundValue.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              'Found: "${issue.foundValue}"',
              style: const TextStyle(
                fontSize: 11.5,
                color: GlassPalette.textMuted,
              ),
            ),
          ],
          const SizedBox(height: 3),
          Text(
            issue.problem,
            style: const TextStyle(
              fontSize: 12,
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            'Fix: ${issue.recommendation}',
            style: const TextStyle(
              fontSize: 11.5,
              color: GlassPalette.cyan,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
