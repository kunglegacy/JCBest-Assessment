import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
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
  int? _selectedWeek;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final user = store.currentUser;
    final officerUpper = (user?.fullName ?? '').trim().toUpperCase();

    final myAllSlots = store.allocations.where((s) {
      return (user != null && s.officerId == user.id) ||
          s.officerName.trim().toUpperCase() == officerUpper;
    }).toList();

    final maxVisibleWeek = store.effectiveCurrentWeek + 2;
    final availableWeeks = myAllSlots
        .map((s) => s.weekNumber)
        .where((wk) => wk <= maxVisibleWeek)
        .toSet()
        .toList()
      ..sort();

    final activeWeek = availableWeeks.isEmpty
        ? null
        : (availableWeeks.contains(_selectedWeek)
            ? _selectedWeek!
            : (availableWeeks.contains(store.effectiveCurrentWeek)
                ? store.effectiveCurrentWeek
                : availableWeeks.first));

    final totalCodes = activeWeek == null
        ? 0
        : myAllSlots
            .where((s) => s.weekNumber == activeWeek)
            .fold<int>(0, (sum, s) => sum + s.staffCodes.length);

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
                    child: Icon(
                      Icons.download_rounded,
                      color: GlassPalette.accentInk(context, GlassPalette.cyan),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Download Assessment Sheet',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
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
                      initialValue: activeWeek,
                      dropdownColor: GlassPalette.surfaceDialog(context),
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(context),
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: InputDecoration(
                        labelText: availableWeeks.isEmpty
                            ? 'No Allocated Weeks'
                            : 'Allocated Week',
                        labelStyle: TextStyle(
                          color: GlassPalette.inkMuted(context),
                        ),
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      items: availableWeeks
                          .map(
                            (wk) => DropdownMenuItem<int>(
                              value: wk,
                              child: Text('Week $wk'),
                            ),
                          )
                          .toList(),
                      onChanged: _busy || availableWeeks.isEmpty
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
                  onPressed: _busy || activeWeek == null
                      ? null
                      : () => _downloadSheet(context, activeWeek),
                  icon: const Icon(Icons.table_view_rounded, size: 19),
                  label: Text(
                    _busy
                        ? 'Preparing Sheet...'
                        : (activeWeek == null
                            ? 'No Allocated Weeks Available'
                            : 'Download Week $activeWeek (.xlsx)'),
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
                    child: Icon(
                      Icons.upload_file_rounded,
                      color: GlassPalette.accentInk(
                        context,
                        GlassPalette.violet,
                      ),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Upload Completed Sheet',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        if (uploadedCount > 0)
                          Text(
                            '$uploadedCount uploaded this term',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: GlassPalette.accentInk(
                                context,
                                GlassPalette.violet,
                              ),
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
                  onPressed: _busy || (!store.isOnline && !store.offlineTestMode)
                      ? null
                      : () => _uploadSheet(context),
                  icon: const Icon(Icons.cloud_upload_rounded, size: 19),
                  label: Text(
                    (!store.isOnline && !store.offlineTestMode)
                        ? 'Online Required to Upload'
                        : 'Select Filled .xlsx File',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _downloadSheet(BuildContext context, int weekNumber) async {
    setState(() => _busy = true);
    try {
      final msg = await widget.store.downloadMyWeeklyDailySheet(
        weekNumber: weekNumber,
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
      builder: (ctx) => DailyUploadPreviewSheet(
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

/// Public preview modal for Daily / Saturday / Night sheet uploads, showing
/// plain-English grouped error cards (no Excel cell coordinates) and clear
/// Ready / Marked as Missed / Need Attention summary badges.
class DailyUploadPreviewSheet extends StatefulWidget {
  const DailyUploadPreviewSheet({
    super.key,
    required this.result,
    required this.store,
    required this.onCommitted,
  });

  final DailySheetImportResult result;
  final AppraisalStore store;
  final void Function(int count) onCommitted;

  @override
  State<DailyUploadPreviewSheet> createState() =>
      _DailyUploadPreviewSheetState();
}

class _DailyUploadPreviewSheetState extends State<DailyUploadPreviewSheet> {
  bool _submitting = false;

  @override
  Widget build(BuildContext context) {
    final res = widget.result;
    final errorCards = res.groupedErrorCards;
    final missed = res.missedEntries;
    final canSubmit = !res.hasErrors &&
        (res.submissions.isNotEmpty || missed.isNotEmpty || res.duplicateCount > 0);

    // Group missed entries cleanly by Day for a concise, reassuring summary
    final missedByDay = <String, List<DailySheetMissedEntry>>{};
    for (final m in missed) {
      missedByDay.putIfAbsent(m.dayOfWeek, () => []).add(m);
    }

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      maxChildSize: 0.94,
      minChildSize: 0.45,
      builder: (_, scrollCtrl) => GlassCard(
        borderRadius: 28,
        tintColor: GlassPalette.surfaceDialog(context),
        tintAlpha: 0.96,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Assessment Upload Preview',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: GlassPalette.inkPrimary(context),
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
                  label: '${res.submissions.length} Ready to Upload',
                  color: GlassPalette.emerald,
                  selected: true,
                ),
                GlassPill(
                  label: '${missed.length} Marked as Missed',
                  color: GlassPalette.amber,
                  selected: true,
                ),
                if (errorCards.isNotEmpty)
                  GlassPill(
                    label: '${errorCards.length} Need Attention',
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
                  if (errorCards.isNotEmpty) ...[
                    Text(
                      'NEED ATTENTION (${errorCards.length}):',
                      style: const TextStyle(
                        color: GlassPalette.rose,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...errorCards.map(
                      (card) => _GroupedErrorCard(card: card),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (missedByDay.isNotEmpty) ...[
                    Text(
                      'MARKED AS MISSED (${missed.length}):',
                      style: const TextStyle(
                        color: GlassPalette.amber,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...missedByDay.entries.map((e) {
                      final names = e.value
                          .map(
                            (m) => m.teacherCode.isNotEmpty
                                ? '${m.teacherName} (${m.teacherCode})'
                                : m.teacherName,
                          )
                          .join(', ');
                      return GlassCard(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        tintColor: GlassPalette.amber,
                        tintAlpha: 0.10,
                        borderColor: GlassPalette.amber.withValues(alpha: 0.35),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${e.key} • ${e.value.length} teacher(s) marked as Missed',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.accentInk(
                                  context,
                                  GlassPalette.amber,
                                ),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              names,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: GlassPalette.inkSecondary(context),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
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
                                  style: TextStyle(
                                    color: GlassPalette.inkPrimary(context),
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${sub.dayOfWeek} • ${sub.classRoom} • ${sub.subject}',
                                  style: TextStyle(
                                    color: GlassPalette.inkSecondary(context),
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
                              style: TextStyle(
                                color: GlassPalette.accentInk(
                                  context,
                                  GlassPalette.emerald,
                                ),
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
            if (errorCards.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text(
                'Please fix the errors above and reupload',
                style: TextStyle(
                  color: GlassPalette.rose,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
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
                  onPressed: _submitting || !canSubmit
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

class _GroupedErrorCard extends StatelessWidget {
  const _GroupedErrorCard({required this.card});

  final DailySheetGroupedError card;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      tintColor: GlassPalette.rose,
      tintAlpha: 0.12,
      borderColor: GlassPalette.rose.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            card.headerTitle,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: GlassPalette.accentInk(context, GlassPalette.rose),
            ),
          ),
          const SizedBox(height: 4),
          ...card.reasons.map(
            (r) => Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                r,
                style: TextStyle(
                  fontSize: 12,
                  color: GlassPalette.inkPrimary(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: 3),
          ...card.fixes.map(
            (f) => Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                'How to fix: $f',
                style: TextStyle(
                  fontSize: 11.5,
                  color: GlassPalette.accentInk(context, GlassPalette.cyan),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
