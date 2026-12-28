import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../services/backend_excel_service.dart';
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
      final mine = (user != null && s.officerId == user.id) ||
          s.officerName.trim().toUpperCase() == officerUpper;
      return mine && store.isWeekVisibleToCurrentUser(s.weekNumber);
    }).toList();

    final hasExplicitVisibility = store.config.visibleWeeks != null;
    final maxVisibleWeek = store.effectiveCurrentWeek + 2;
    final availableWeeks = myAllSlots
        .map((s) => s.weekNumber)
        .where(
          (wk) =>
              store.isWeekVisibleToCurrentUser(wk) &&
              (store.isAdmin || hasExplicitVisibility || wk <= maxVisibleWeek),
        )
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
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.cloud_upload_rounded, size: 19),
                  label: Text(
                    _busy
                        ? 'Validating & Importing on Server...'
                        : ((!store.isOnline && !store.offlineTestMode)
                            ? 'Online Required to Upload'
                            : 'Select Filled .xlsx File'),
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
    final pickedFile = picked.files.first;
    final bytes = pickedFile.bytes;
    if (bytes == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not read file bytes.')),
        );
      }
      return;
    }

    if (widget.store.offlineTestMode) {
      // ignore: deprecated_member_use_from_same_package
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
              SnackBar(content: Text('Uploaded $count assessment(s).')),
            );
            widget.onUploaded?.call();
          },
        ),
      );
      return;
    }

    setState(() => _busy = true);
    try {
      final summary = await widget.store.uploadOfficerDailySheetViaBackend(
        bytes: bytes,
        fileName: pickedFile.name,
      );
      if (!context.mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (ctx) => BackendExcelImportSummarySheet(summary: summary),
      );
      if (summary.hasSavedAny) {
        widget.onUploaded?.call();
      }
    } catch (e) {
      if (context.mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Import failed: $msg')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
        (res.submissions.isNotEmpty ||
            res.manualReviewSubmissions.isNotEmpty ||
            missed.isNotEmpty ||
            res.duplicateCount > 0);

    // Group missed entries cleanly by Day for a concise, reassuring summary
    final missedByDay = <String, List<DailySheetMissedEntry>>{};
    for (final m in missed) {
      missedByDay.putIfAbsent(m.dayOfWeek, () => []).add(m);
    }

    final alreadyByDay = <String, List<DailySheetAlreadyRecordedEntry>>{};
    for (final a in res.alreadyRecordedEntries) {
      alreadyByDay.putIfAbsent(a.dayOfWeek, () => []).add(a);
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
                if (res.manualReviewSubmissions.isNotEmpty)
                  GlassPill(
                    label: '${res.manualReviewSubmissions.length} For Admin Review',
                    color: GlassPalette.violet,
                    selected: true,
                  ),
                GlassPill(
                  label: '${missed.length} Marked as Absent',
                  color: GlassPalette.amber,
                  selected: true,
                ),
                if (res.alreadyRecordedEntries.isNotEmpty)
                  GlassPill(
                    label: '${res.alreadyRecordedEntries.length} Already Saved',
                    color: GlassPalette.cyan,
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
                  if (alreadyByDay.isNotEmpty) ...[
                    Text(
                      'ALREADY RECORDED IN DATABASE (${res.alreadyRecordedEntries.length}):',
                      style: TextStyle(
                        color: GlassPalette.accentInk(context, GlassPalette.cyan),
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...alreadyByDay.entries.map((e) {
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
                        tintColor: GlassPalette.cyan,
                        tintAlpha: 0.10,
                        borderColor: GlassPalette.cyan.withValues(alpha: 0.35),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${e.key} • ${e.value.length} teacher(s) already recorded (cannot be replaced)',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.accentInk(
                                  context,
                                  GlassPalette.cyan,
                                ),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '$names — Only unrecorded teachers/days will be imported.',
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
                  if (res.manualReviewSubmissions.isNotEmpty) ...[
                    Text(
                      'OTHER TEACHERS — ADMIN REVIEW (${res.manualReviewSubmissions.length}):',
                      style: TextStyle(
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.violet,
                        ),
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    GlassCard(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(11),
                      tintColor: GlassPalette.violet,
                      tintAlpha: 0.11,
                      borderColor: GlassPalette.violet.withValues(alpha: 0.35),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Your normal allocated teachers save immediately. Manually typed teachers go to Admin Review and show as "Assessment on Review" in your History until confirmed:',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: GlassPalette.inkSecondary(context),
                            ),
                          ),
                          const SizedBox(height: 6),
                          ...res.manualReviewSubmissions.map((m) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                '• ${m.enteredTeacherName} — ${m.dayOfWeek} (${m.classRoom} • ${m.subject}) • Raw ${m.totalRawScore.toStringAsFixed(1)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: GlassPalette.inkPrimary(context),
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                  ],
                  if (missedByDay.isNotEmpty) ...[
                    Text(
                      'MARKED AS ABSENT (${missed.length}):',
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
                              '${e.key} • ${e.value.length} teacher(s) marked as Absent',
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
                            final count = await widget.store.commitDailySheetUpload(
                              res.submissions,
                              manualReviews: res.manualReviewSubmissions,
                            );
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
                        : (res.manualReviewSubmissions.isEmpty
                            ? 'Submit ${res.submissions.length} Assessment(s)'
                            : (res.submissions.isEmpty
                                ? 'Send ${res.manualReviewSubmissions.length} for Admin Review'
                                : 'Submit ${res.submissions.length} + ${res.manualReviewSubmissions.length} Review')),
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

/// Clean bottom sheet summarizing server-validated Excel import results:
/// Saved, Sent for Admin Review, Skipped (Already Submitted), and
/// Blocked (Locked / Missing Parameters).
class BackendExcelImportSummarySheet extends StatelessWidget {
  const BackendExcelImportSummarySheet({
    super.key,
    required this.summary,
  });

  final BackendExcelImportSummary summary;

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.86;
    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      decoration: BoxDecoration(
        color: GlassPalette.surfaceDialog(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border.all(color: GlassPalette.subtleTileBorder(context)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: GlassPalette.inkMuted(context).withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(
                summary.hasBlocked && !summary.hasSavedAny
                    ? Icons.error_outline_rounded
                    : Icons.verified_rounded,
                color: summary.hasBlocked && !summary.hasSavedAny
                    ? GlassPalette.rose
                    : GlassPalette.emerald,
                size: 24,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Server Import Summary · Week ${summary.detectedWeek}',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                    if (summary.termTitle.isNotEmpty)
                      Text(
                        summary.termTitle,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: GlassPalette.inkSecondary(context),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _summaryBadge(
                context,
                label: 'Saved: ${summary.savedCount}',
                color: GlassPalette.emerald,
              ),
              if (summary.manualReviewCount > 0)
                _summaryBadge(
                  context,
                  label: 'Admin Review: ${summary.manualReviewCount}',
                  color: GlassPalette.violet,
                ),
              _summaryBadge(
                context,
                label: 'Skipped: ${summary.skippedCount}',
                color: GlassPalette.cyan,
              ),
              _summaryBadge(
                context,
                label: 'Blocked: ${summary.blockedCount}',
                color: GlassPalette.rose,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                if (summary.savedColumns.isEmpty &&
                    summary.manualReviewColumns.isEmpty &&
                    summary.skippedColumns.isEmpty &&
                    summary.blockedColumns.isEmpty)
                  GlassCard(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'No new assessment columns were detected in this workbook.',
                      style: TextStyle(
                        color: GlassPalette.inkSecondary(context),
                        fontSize: 13,
                      ),
                    ),
                  ),
                if (summary.savedColumns.isNotEmpty) ...[
                  _sectionHeader(
                    context,
                    'SAVED (${summary.savedColumns.length})',
                    GlassPalette.emerald,
                  ),
                  ...summary.savedColumns.map(
                    (c) => GlassCard(
                      margin: const EdgeInsets.only(bottom: 7),
                      padding: const EdgeInsets.all(10),
                      tintColor: GlassPalette.emerald,
                      tintAlpha: 0.09,
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.column,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: GlassPalette.inkPrimary(context),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  c.isAbsentNil
                                      ? 'Recorded as Absent (NIL)'
                                      : (c.isUnlockedSaved
                                          ? 'Saved via Admin Unlock (single-use consumed)'
                                          : 'Saved to database'),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: GlassPalette.inkSecondary(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!c.isMissedNil)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                color: GlassPalette.emerald
                                    .withValues(alpha: 0.18),
                              ),
                              child: Text(
                                c.totalRawScore.toStringAsFixed(1),
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12.5,
                                  color: GlassPalette.accentInk(
                                    context,
                                    GlassPalette.emerald,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (summary.manualReviewColumns.isNotEmpty) ...[
                  _sectionHeader(
                    context,
                    'SENT TO ADMIN REVIEW (${summary.manualReviewColumns.length})',
                    GlassPalette.violet,
                  ),
                  ...summary.manualReviewColumns.map(
                    (m) => GlassCard(
                      margin: const EdgeInsets.only(bottom: 7),
                      padding: const EdgeInsets.all(10),
                      tintColor: GlassPalette.violet,
                      tintAlpha: 0.10,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.column,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Manual teacher queued for Admin verification & linking.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: GlassPalette.inkSecondary(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (summary.skippedColumns.isNotEmpty) ...[
                  _sectionHeader(
                    context,
                    'SKIPPED — ALREADY SUBMITTED (${summary.skippedColumns.length})',
                    GlassPalette.cyan,
                  ),
                  ...summary.skippedColumns.map(
                    (s) => GlassCard(
                      margin: const EdgeInsets.only(bottom: 7),
                      padding: const EdgeInsets.all(10),
                      tintColor: GlassPalette.cyan,
                      tintAlpha: 0.08,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.column,
                            style: TextStyle(
                              fontSize: 12.8,
                              fontWeight: FontWeight.w800,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s.reason,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: GlassPalette.inkSecondary(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (summary.blockedColumns.isNotEmpty) ...[
                  _sectionHeader(
                    context,
                    'NEEDS ATTENTION (${summary.blockedColumns.length})',
                    GlassPalette.rose,
                  ),
                  ...() {
                    final byDay = <String, List<BackendBlockedColumn>>{};
                    for (final b in summary.blockedColumns) {
                      final dayKey = b.sheet.trim().isNotEmpty
                          ? b.sheet.trim()
                          : 'Assessment Day';
                      byDay.putIfAbsent(dayKey, () => []).add(b);
                    }
                    return byDay.entries.map((entry) {
                      final dayTitle = entry.key.length <= 1
                          ? entry.key
                          : '${entry.key[0].toUpperCase()}${entry.key.substring(1).toLowerCase()}';
                      final items = entry.value;
                      return GlassCard(
                        margin: const EdgeInsets.only(bottom: 9),
                        padding: const EdgeInsets.all(12),
                        tintColor: GlassPalette.rose,
                        tintAlpha: 0.12,
                        borderColor: GlassPalette.rose.withValues(alpha: 0.42),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.warning_amber_rounded,
                                  size: 17,
                                  color: GlassPalette.accentInk(
                                    context,
                                    GlassPalette.rose,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '$dayTitle (${items.length} ${items.length == 1 ? 'issue' : 'issues'})',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: GlassPalette.accentInk(
                                        context,
                                        GlassPalette.rose,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            for (var i = 0; i < items.length; i++) ...[
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '• ',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w900,
                                      color: GlassPalette.accentInk(
                                        context,
                                        GlassPalette.rose,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      items[i].reason,
                                      style: TextStyle(
                                        fontSize: 12.2,
                                        height: 1.35,
                                        color: GlassPalette.inkPrimary(context),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (i < items.length - 1)
                                const SizedBox(height: 6),
                            ],
                          ],
                        ),
                      );
                    });
                  }(),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.cyan,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text(
                'Done',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryBadge(
    BuildContext context, {
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: color.withValues(alpha: 0.16),
        border: Border.all(color: color.withValues(alpha: 0.38)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.8,
          fontWeight: FontWeight.w800,
          color: GlassPalette.accentInk(context, color),
        ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, top: 2),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11.2,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
          color: GlassPalette.accentInk(context, color),
        ),
      ),
    );
  }
}
