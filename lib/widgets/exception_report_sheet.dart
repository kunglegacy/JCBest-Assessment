import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../models/assessment_models.dart';
import '../models/compliance_models.dart';
import '../models/phase2_models.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import 'glass_widgets.dart';
import 'in_app_camera_dialog.dart';

/// Dynamic bottom-sheet/dialog for reporting a teacher non-compliance exception
/// directly while assessing — WITHOUT leaving the app or mixing with scores.
/// Loads active Academic exception categories live from `public.compliance_checks`
/// (`area_id = 'academic'`) and writes directly to shared `public.compliance_reports`.
/// Severity is assigned automatically by the Compliance app.
class ExceptionReportSheet extends StatefulWidget {
  const ExceptionReportSheet({
    super.key,
    required this.store,
    required this.weekNumber,
    required this.incidentDate,
    this.staff,
    this.staffCode = '',
    this.selectedClass,
    this.selectedSubject,
    this.category,
  });

  final AppraisalStore store;
  final int weekNumber;
  final DateTime incidentDate;
  final StaffMember? staff;
  final String staffCode;
  final SchoolClass? selectedClass;
  final SchoolSubject? selectedSubject;
  final AssessmentCategory? category;

  static Future<ComplianceReport?> open(
    BuildContext context, {
    required AppraisalStore store,
    required int weekNumber,
    required DateTime incidentDate,
    StaffMember? staff,
    String staffCode = '',
    SchoolClass? selectedClass,
    SchoolSubject? selectedSubject,
    AssessmentCategory? category,
  }) {
    return showModalBottomSheet<ComplianceReport>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ExceptionReportSheet(
        store: store,
        weekNumber: weekNumber,
        incidentDate: incidentDate,
        staff: staff,
        staffCode: staffCode,
        selectedClass: selectedClass,
        selectedSubject: selectedSubject,
        category: category,
      ),
    );
  }

  @override
  State<ExceptionReportSheet> createState() => _ExceptionReportSheetState();
}

class _ExceptionReportSheetState extends State<ExceptionReportSheet> {
  static const Uuid _uuid = Uuid();

  final TextEditingController _exceptionCtrl = TextEditingController();
  final TextEditingController _effectCtrl = TextEditingController();
  final List<MediaEvidenceItem> _evidence = [];

  List<ComplianceCheckItem> _checks = const [];
  ComplianceCheckItem? _selectedCheck;
  bool _loadingChecks = true;
  String? _checksError;

  SchoolClass? get _cls => widget.selectedClass;
  SchoolSubject? get _subj => widget.selectedSubject;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _loadAcademicChecks();
  }

  Future<void> _loadAcademicChecks() async {
    setState(() {
      _loadingChecks = true;
      _checksError = null;
    });
    try {
      final rows = await widget.store.fetchAcademicComplianceChecks();
      if (!mounted) return;
      setState(() {
        _checks = rows;
        _selectedCheck = rows.isNotEmpty ? rows.first : null;
        _loadingChecks = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingChecks = false;
        _checksError = 'Could not load Academic exception categories.';
      });
    }
  }

  @override
  void dispose() {
    _exceptionCtrl.dispose();
    _effectCtrl.dispose();
    super.dispose();
  }

  Future<void> _openCheckPicker() async {
    final searchCtrl = TextEditingController();
    var query = '';
    final picked = await showModalBottomSheet<ComplianceCheckItem>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final q = query.trim().toLowerCase();
          final filtered = q.isEmpty
              ? _checks
              : _checks
                  .where(
                    (c) =>
                        c.name.toLowerCase().contains(q) ||
                        c.checkCode.toLowerCase().contains(q) ||
                        c.description.toLowerCase().contains(q),
                  )
                  .toList();
          return DraggableScrollableSheet(
            initialChildSize: 0.72,
            maxChildSize: 0.92,
            minChildSize: 0.45,
            builder: (_, scrollCtrl) => GlassCard(
              borderRadius: 24,
              tintColor: GlassPalette.surfaceDialog(ctx),
              tintAlpha: 0.97,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Exception Category',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(ctx),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: Icon(
                          Icons.close_rounded,
                          color: GlassPalette.inkSecondary(ctx),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  GlassTextField(
                    controller: searchCtrl,
                    hint: 'Search exception category...',
                    prefixIcon: Icons.search_rounded,
                    onChanged: (v) => setModal(() => query = v),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(
                              'No matching categories.',
                              style: TextStyle(
                                color: GlassPalette.inkMuted(ctx),
                              ),
                            ),
                          )
                        : ListView.separated(
                            controller: scrollCtrl,
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => Divider(
                              height: 1,
                              color: GlassPalette.dividerColor(ctx),
                            ),
                            itemBuilder: (_, idx) {
                              final item = filtered[idx];
                              final selected = _selectedCheck?.id == item.id;
                              return ListTile(
                                dense: true,
                                selected: selected,
                                title: Text(
                                  item.name,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: selected
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    color: GlassPalette.inkPrimary(ctx),
                                  ),
                                ),
                                subtitle: item.description.isNotEmpty
                                    ? Text(
                                        item.description,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.2,
                                          color: GlassPalette.inkMuted(ctx),
                                        ),
                                      )
                                    : null,
                                trailing: selected
                                    ? const Icon(
                                        Icons.check_circle_rounded,
                                        color: GlassPalette.emerald,
                                        size: 19,
                                      )
                                    : null,
                                onTap: () => Navigator.of(ctx).pop(item),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    searchCtrl.dispose();
    if (picked != null && mounted) {
      setState(() => _selectedCheck = picked);
    }
  }

  String _extractSession(String termTitle) {
    final m = RegExp(r'\d{4}/\d{4}').firstMatch(termTitle);
    return m?.group(0) ?? '2026/2027';
  }

  Future<void> _launchCamera({required bool video}) async {
    final captured = await InAppCameraDialog.open(
      context,
      initialVideoMode: video,
    );
    if (captured == null || !mounted) return;
    setState(() => _evidence.add(captured));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Successful: ${video ? 'Video' : 'Photo'} compressed (${captured.formattedSizeSummary}).',
        ),
      ),
    );
  }

  Future<void> _submit({bool sendNow = false}) async {
    final store = widget.store;
    final user = store.currentUser;
    if (user == null) return;

    final chosen = _selectedCheck;
    if (chosen == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select an Academic exception category first.'),
        ),
      );
      return;
    }

    final exceptionText = _exceptionCtrl.text.trim();
    final effectText = _effectCtrl.text.trim();
    final teacherName = widget.staff?.name ??
        (widget.staffCode.isNotEmpty ? 'Code ${widget.staffCode}' : 'Teacher');

    final confirmed = await showGlassConfirmDialog(
      context,
      title: sendNow
          ? 'Send Exception to Compliance?'
          : 'Stage Exception on Device?',
      message:
          'Teacher: $teacherName (${widget.staffCode.isNotEmpty ? widget.staffCode : '—'})\n'
          'Category: ${chosen.name}\n'
          'Evidence: ${_evidence.length} compressed file(s)\n\n'
          '${sendNow ? 'This will send immediately to Compliance Division and appear in your Compliance history.' : 'This will stay saved on your device and automatically send to Compliance Division when you submit this assessment.'}',
      confirmLabel: sendNow ? 'Send Now' : 'Save on Device',
      confirmColor: GlassPalette.rose,
      icon: sendNow ? Icons.send_rounded : Icons.save_alt_rounded,
    );
    if (!confirmed || !mounted) return;

    setState(() => _submitting = true);
    try {
      final now = DateTime.now();
      final shortRand =
          (now.microsecondsSinceEpoch % 100000).toString().padLeft(5, '0');
      final reportNumber =
          'CMP-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-$shortRand';

      final staff = widget.staff;
      if (staff == null) {
        if (mounted) {
          setState(() => _submitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Failed: Select a registered teacher from the Staff list first before sending an Academic exception.',
              ),
            ),
          );
        }
        return;
      }

      final report = ComplianceReport(
        id: _uuid.v4(),
        reportNumber: reportNumber,
        reporterName: user.fullName,
        reporterRole: user.role.label,
        incidentDate: widget.incidentDate,
        weekNumber: widget.weekNumber,
        term: store.complianceTerm,
        exception: exceptionText.isNotEmpty ? exceptionText : chosen.name,
        effect: effectText,
        severity: 'MEDIUM',
        category: chosen.name,
        division: 'Academic',
        targetType: 'staff',
        violationLevel: 1,
        reportedBy: user.id,
        reporterId: user.id,
        reportingOfficer: user.fullName,
        staffId: staff.id,
        staffName: teacherName,
        staffCode: widget.staffCode.isNotEmpty
            ? widget.staffCode
            : staff.staffCode,
        staffCategory: 'Academic Staff',
        checkId: chosen.id,
        classId: _cls?.id,
        className: _cls?.name ?? '',
        subjectId: _subj?.id,
        subject: _subj?.name ?? '',
        exceptionText: exceptionText.isNotEmpty ? exceptionText : chosen.name,
        exceptionTags: [chosen.name],
        effectText: effectText,
        effectTags: const [],
        complianceCheck: chosen.name,
        staffGroup: staff.staffGroup.isNotEmpty
            ? staff.staffGroup
            : staff.effectiveDepartment(),
        role: staff.role.isNotEmpty ? staff.role : 'Staff',
        department: 'Academic',
        assignedLocation: staff.assignedLocation,
        session: store.complianceSession,
        pendingMedia: List<MediaEvidenceItem>.from(_evidence),
        synced: false,
        createdAt: now.toUtc(),
      );

      if (sendNow) {
        final queuedOnline = await store.submitComplianceReport(report);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              queuedOnline
                  ? 'Sending exception ${report.reportNumber} to Compliance Division...'
                  : 'Saved offline: ${report.reportNumber}. Will send automatically when online.',
            ),
          ),
        );
        Navigator.of(context).pop(null);
        return;
      }

      if (!mounted) return;
      Navigator.of(context).pop(report);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final staff = widget.staff;
    final teacherName = staff?.name ??
        (widget.staffCode.isNotEmpty ? 'Code ${widget.staffCode}' : 'Teacher');

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      maxChildSize: 0.96,
      minChildSize: 0.50,
      builder: (_, scrollCtrl) => GlassCard(
        borderRadius: 28,
        tintColor: GlassPalette.surfaceDialog(context),
        tintAlpha: 0.96,
        borderColor: GlassPalette.rose.withValues(alpha: 0.35),
        child: ListView(
          controller: scrollCtrl,
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          children: [
            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: GlassPalette.rose.withValues(alpha: 0.16),
                  ),
                  child: Icon(
                    Icons.report_problem_rounded,
                    color: GlassPalette.accentInk(context, GlassPalette.rose),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Compliance Exception Report',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.inkPrimary(context),
                        ),
                      ),
                      Text(
                        'Direct to Compliance Division • Separate from Appraisal',
                        style: TextStyle(
                          fontSize: 11,
                          color: GlassPalette.inkMuted(context),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _submitting ? null : () => Navigator.pop(context),
                  icon: Icon(
                    Icons.close_rounded,
                    color: GlassPalette.inkSecondary(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Pre-filled Target Teacher Info
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: GlassPalette.subtleTileBg(context),
                border: Border.all(
                  color: GlassPalette.subtleTileBorder(context),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          teacherName,
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(context),
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (widget.staffCode.isNotEmpty)
                        GlassPill(
                          label: widget.staffCode,
                          color: GlassPalette.cyan,
                          selected: true,
                          fontSize: 11,
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Week ${widget.weekNumber} • ${staff?.department ?? 'Academic'}${staff != null && staff.staffGroup.isNotEmpty ? ' • ${staff.staffGroup}' : ''}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: GlassPalette.inkSecondary(context),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Academic Exception Category (live from `public.compliance_checks`, area_id = 'academic')
            Text(
              'Exception Category',
              style: TextStyle(
                color: GlassPalette.inkPrimary(context),
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            if (_loadingChecks)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  ),
                ),
              )
            else if (_checksError != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: GlassPalette.rose.withValues(alpha: 0.12),
                  border: Border.all(
                    color: GlassPalette.rose.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _checksError!,
                        style: TextStyle(
                          fontSize: 12.2,
                          color: GlassPalette.inkPrimary(context),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _loadAcademicChecks,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else if (_checks.isEmpty)
              Text(
                'No active Academic compliance checks found in the database.',
                style: TextStyle(
                  fontSize: 12.2,
                  color: GlassPalette.inkMuted(context),
                ),
              )
            else ...[
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: _submitting ? null : _openCheckPicker,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Select Exception Category',
                    border: OutlineInputBorder(),
                    isDense: true,
                    suffixIcon: Icon(Icons.search_rounded, size: 20),
                  ),
                  child: Text(
                    _selectedCheck?.name ?? 'Tap to search & select...',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _selectedCheck != null
                          ? GlassPalette.inkPrimary(context)
                          : GlassPalette.inkMuted(context),
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (_selectedCheck != null &&
                  _selectedCheck!.description.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  _selectedCheck!.description,
                  style: TextStyle(
                    fontSize: 11.4,
                    color: GlassPalette.inkMuted(context),
                  ),
                ),
              ],
            ],
            const SizedBox(height: 14),

            // Exception Input (manual text only — no hardcoded tags)
            Text(
              'Exception',
              style: TextStyle(
                color: GlassPalette.inkPrimary(context),
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            GlassTextField(
              controller: _exceptionCtrl,
              hint: 'Describe the exception observed...',
              maxLines: 2,
            ),
            const SizedBox(height: 14),

            // Effect Input (manual text only — no hardcoded tags)
            Text(
              'Effect',
              style: TextStyle(
                color: GlassPalette.inkPrimary(context),
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            GlassTextField(
              controller: _effectCtrl,
              hint: 'Describe the effect / impact...',
              maxLines: 2,
            ),
            const SizedBox(height: 14),

            // Built-in In-App Camera & Video Evidence Studio
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                color: GlassPalette.cyan.withValues(alpha: 0.08),
                border: Border.all(
                  color: GlassPalette.cyan.withValues(alpha: 0.28),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GlassPalette.cyan,
                        foregroundColor: GlassPalette.bgDeep,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: _submitting
                          ? null
                          : () => _launchCamera(video: false),
                      icon: const Icon(Icons.camera_alt_rounded, size: 19),
                      label: const Text(
                        'Camera',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                  if (_evidence.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 98,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _evidence.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 10),
                        itemBuilder: (ctx, idx) {
                          final item = _evidence[idx];
                          final previewBytes = item.mediaType == 'image'
                              ? item.decodePreviewBytes()
                              : null;
                          return Container(
                            width: 112,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: Colors.black.withValues(alpha: 0.35),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.22),
                              ),
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (previewBytes != null)
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: Image.memory(
                                      previewBytes,
                                      fit: BoxFit.cover,
                                    ),
                                  )
                                else
                                  const Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.play_circle_fill_rounded,
                                        color: GlassPalette.rose,
                                        size: 32,
                                      ),
                                      SizedBox(height: 4),
                                      Text(
                                        'Video Ready',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                Positioned(
                                  left: 4,
                                  right: 4,
                                  bottom: 4,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(8),
                                      color: Colors.black.withValues(alpha: 0.72),
                                    ),
                                    child: Text(
                                      item.formattedSizeSummary,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: GlassPalette.emerald,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: 3,
                                  right: 3,
                                  child: GestureDetector(
                                    onTap: _submitting
                                        ? null
                                        : () => setState(
                                              () => _evidence.removeAt(idx),
                                            ),
                                    child: Container(
                                      padding: const EdgeInsets.all(3),
                                      decoration: const BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: Colors.black87,
                                      ),
                                      child: const Icon(
                                        Icons.close_rounded,
                                        size: 13,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Submit Exception Actions: Send Now to Compliance or Stage with Assessment
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: GlassPalette.inkPrimary(context),
                      side: BorderSide(
                        color: GlassPalette.rose.withValues(alpha: 0.55),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: _submitting || _selectedCheck == null
                        ? null
                        : () => _submit(sendNow: false),
                    icon: const Icon(Icons.save_alt_rounded, size: 18),
                    label: const Text(
                      'Stage',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GlassPalette.rose,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: _submitting || _selectedCheck == null
                        ? null
                        : () => _submit(sendNow: true),
                    icon: Icon(
                      _submitting
                          ? Icons.cloud_upload_rounded
                          : Icons.send_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _submitting ? 'Sending...' : 'Send Now',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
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
