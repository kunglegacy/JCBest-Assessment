import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../models/assessment_models.dart';
import '../models/compliance_models.dart';
import '../models/phase2_models.dart';
import '../services/compliance_auto_fill.dart';
import '../services/media_compression_service.dart';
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
    this.alreadyStagedCount = 0,
  });

  final AppraisalStore store;
  final int weekNumber;
  final DateTime incidentDate;
  final StaffMember? staff;
  final String staffCode;
  final SchoolClass? selectedClass;
  final SchoolSubject? selectedSubject;
  final AssessmentCategory? category;
  final int alreadyStagedCount;

  static Future<List<ComplianceReport>> open(
    BuildContext context, {
    required AppraisalStore store,
    required int weekNumber,
    required DateTime incidentDate,
    StaffMember? staff,
    String staffCode = '',
    SchoolClass? selectedClass,
    SchoolSubject? selectedSubject,
    AssessmentCategory? category,
    int alreadyStagedCount = 0,
  }) async {
    final res = await showModalBottomSheet<List<ComplianceReport>>(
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
        alreadyStagedCount: alreadyStagedCount,
      ),
    );
    return res ?? const [];
  }

  @override
  State<ExceptionReportSheet> createState() => _ExceptionReportSheetState();
}

class _ExceptionReportSheetState extends State<ExceptionReportSheet> {
  static const Uuid _uuid = Uuid();

  final TextEditingController _exceptionCtrl = TextEditingController();
  final TextEditingController _effectCtrl = TextEditingController();
  final List<MediaEvidenceItem> _evidence = [];
  final List<ComplianceReport> _queuedInSession = [];

  List<ComplianceCheckItem> _checks = const [];
  ComplianceCheckItem? _selectedCheck;
  bool _loadingChecks = true;
  String? _checksError;

  SchoolClass? get _cls => widget.selectedClass;
  SchoolSubject? get _subj => widget.selectedSubject;
  bool _submitting = false;

  void _runAutoFill() {
    final chosen = _selectedCheck;
    if (chosen == null) return;
    final teacherName = widget.staff?.name ??
        (widget.staffCode.isNotEmpty ? 'Code ${widget.staffCode}' : '');
    final draft = ComplianceAutoFill.generateAcademic(
      checkId: chosen.checkCode.isNotEmpty ? chosen.checkCode : chosen.id,
      checkName: chosen.name,
      teacherName: teacherName,
      className: _cls?.name ?? '',
      subjectName: _subj?.name ?? '',
    );
    setState(() {
      _exceptionCtrl.text = draft.exceptionText;
      _effectCtrl.text = draft.effectText;
    });
  }

  ComplianceReport? _buildCurrentReportOrWarn() {
    final store = widget.store;
    final user = store.currentUser;
    if (user == null) return null;

    final chosen = _selectedCheck;
    if (chosen == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select an Academic exception category first.'),
        ),
      );
      return null;
    }

    final staff = widget.staff;
    if (staff == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Failed: Select a registered teacher from the Staff list first before logging an Academic exception.',
          ),
        ),
      );
      return null;
    }

    final exceptionText = _exceptionCtrl.text.trim();
    final effectText = _effectCtrl.text.trim();
    final teacherName = staff.name;
    final now = DateTime.now();
    final shortRand =
        ((now.microsecondsSinceEpoch + _queuedInSession.length * 137) % 100000)
            .toString()
            .padLeft(5, '0');
    final reportNumber =
        'CMP-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-$shortRand';

    return ComplianceReport(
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
      staffCode:
          widget.staffCode.isNotEmpty ? widget.staffCode : staff.staffCode,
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
  }

  void _stageAndAddAnother() {
    final report = _buildCurrentReportOrWarn();
    if (report == null) return;
    setState(() {
      _queuedInSession.add(report);
      _exceptionCtrl.clear();
      _effectCtrl.clear();
      _evidence.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Added exception #${widget.alreadyStagedCount + _queuedInSession.length} (${report.category}). Ready for the next one.',
        ),
      ),
    );
  }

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

  Future<void> _pickVideoFromGallery() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(seconds: 90),
      );
      if (picked == null || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Compressing selected video...')),
      );
      final compressed = await MediaCompressionService.compressVideoXFile(picked);
      if (!mounted) return;
      setState(() => _evidence.add(compressed));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Successful: Video attached (${compressed.formattedSizeSummary}).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not pick video from gallery: $e')),
      );
    }
  }

  Future<void> _pickPhotoFromGallery() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 1600,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      final compressed = await MediaCompressionService.compressImageBytes(
        bytes,
        fileName: picked.name,
      );
      if (!mounted) return;
      setState(() => _evidence.add(compressed));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Successful: Photo attached (${compressed.formattedSizeSummary}).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not pick photo from gallery: $e')),
      );
    }
  }

  Future<void> _submit({bool sendNow = false}) async {
    final store = widget.store;
    final hasCurrentDraft = _exceptionCtrl.text.trim().isNotEmpty ||
        _effectCtrl.text.trim().isNotEmpty ||
        _evidence.isNotEmpty ||
        _queuedInSession.isEmpty;

    final allReports = List<ComplianceReport>.from(_queuedInSession);
    if (hasCurrentDraft) {
      final current = _buildCurrentReportOrWarn();
      if (current == null) return;
      allReports.add(current);
    }
    if (allReports.isEmpty) return;

    final teacherName = widget.staff?.name ??
        (widget.staffCode.isNotEmpty ? 'Code ${widget.staffCode}' : 'Teacher');
    final totalMedia = allReports.fold<int>(
      0,
      (acc, r) => acc + r.pendingMedia.length,
    );
    final categorySummary = allReports.length == 1
        ? allReports.first.category
        : '${allReports.length} exceptions (${allReports.map((r) => r.category).take(2).join(', ')}${allReports.length > 2 ? '…' : ''})';

    final confirmed = await showGlassConfirmDialog(
      context,
      title: sendNow
          ? 'Send ${allReports.length == 1 ? 'Exception' : '${allReports.length} Exceptions'} to Compliance?'
          : 'Stage ${allReports.length == 1 ? 'Exception' : '${allReports.length} Exceptions'} on Device?',
      message:
          'Teacher: $teacherName (${widget.staffCode.isNotEmpty ? widget.staffCode : '—'})\n'
          'Category: $categorySummary\n'
          'Evidence: $totalMedia compressed file(s)\n\n'
          '${sendNow ? 'This will send immediately to Compliance Division and appear in your Compliance history.' : 'These will stay saved on your device and automatically send to Compliance Division when you submit this assessment.'}',
      confirmLabel: sendNow
          ? (allReports.length > 1 ? 'Send All (${allReports.length})' : 'Send Now')
          : (allReports.length > 1 ? 'Stage All (${allReports.length})' : 'Save on Device'),
      confirmColor: GlassPalette.rose,
      icon: sendNow ? Icons.send_rounded : Icons.save_alt_rounded,
    );
    if (!confirmed || !mounted) return;

    setState(() => _submitting = true);
    try {
      if (sendNow) {
        var allOnline = true;
        for (final report in allReports) {
          final queuedOnline = await store.submitComplianceReport(report);
          if (!queuedOnline) allOnline = false;
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              allOnline
                  ? 'Sending ${allReports.length} exception${allReports.length == 1 ? '' : 's'} to Compliance Division...'
                  : 'Saved ${allReports.length} exception${allReports.length == 1 ? '' : 's'} offline. Will send automatically when online.',
            ),
          ),
        );
        Navigator.of(context).pop(<ComplianceReport>[]);
        return;
      }

      if (!mounted) return;
      Navigator.of(context).pop(allReports);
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
                  onPressed: _submitting
                      ? null
                      : () => Navigator.pop(
                            context,
                            List<ComplianceReport>.from(_queuedInSession),
                          ),
                  icon: Icon(
                    Icons.close_rounded,
                    color: GlassPalette.inkSecondary(context),
                  ),
                ),
              ],
            ),
            if (_queuedInSession.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: GlassPalette.emerald.withValues(alpha: 0.12),
                  border: Border.all(
                    color: GlassPalette.emerald.withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_queuedInSession.length} Exception${_queuedInSession.length == 1 ? '' : 's'} Ready in This Batch',
                      style: TextStyle(
                        fontSize: 11.8,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.emerald,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...List.generate(_queuedInSession.length, (i) {
                      final ex = _queuedInSession[i];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${i + 1}. ${ex.category}${ex.pendingMedia.isNotEmpty ? ' (${ex.pendingMedia.length} media)' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: GlassPalette.inkPrimary(context),
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: _submitting
                                  ? null
                                  : () => setState(
                                        () => _queuedInSession.removeAt(i),
                                      ),
                              child: const Padding(
                                padding: EdgeInsets.all(3),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 15,
                                  color: GlassPalette.rose,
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
            ],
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

            // Exception Input + Dynamic AI-Style Auto-Fill Button
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Exception',
                    style: TextStyle(
                      color: GlassPalette.inkPrimary(context),
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (_selectedCheck != null)
                  GlassPill(
                    label: 'Auto-Fill Text',
                    icon: Icons.auto_awesome_rounded,
                    color: GlassPalette.violet,
                    selected: true,
                    fontSize: 11,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    onTap: _submitting ? null : _runAutoFill,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            GlassTextField(
              controller: _exceptionCtrl,
              hint: 'Describe the exception observed...',
              maxLines: 3,
            ),
            const SizedBox(height: 14),

            // Effect Input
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
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: GlassPalette.cyan,
                            foregroundColor: GlassPalette.bgDeep,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: _submitting
                              ? null
                              : () => _launchCamera(video: false),
                          icon: const Icon(Icons.camera_alt_rounded, size: 18),
                          label: const Text(
                            'Camera',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: GlassPalette.inkPrimary(context),
                            side: BorderSide(
                              color: GlassPalette.cyan.withValues(alpha: 0.45),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: _submitting ? null : _pickPhotoFromGallery,
                          icon: const Icon(Icons.photo_library_rounded, size: 17),
                          label: const Text(
                            'Photo',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: GlassPalette.rose,
                            side: BorderSide(
                              color: GlassPalette.rose.withValues(alpha: 0.45),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: _submitting ? null : _pickVideoFromGallery,
                          icon: const Icon(Icons.video_library_rounded, size: 17),
                          label: const Text(
                            'Video',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ],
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

            // Add Another Exception (multi-exception support during assessment)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor:
                      GlassPalette.accentInk(context, GlassPalette.cyan),
                  side: BorderSide(
                    color: GlassPalette.cyan.withValues(alpha: 0.50),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _submitting || _selectedCheck == null
                    ? null
                    : _stageAndAddAnother,
                icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                label: const Text(
                  'Add Another Exception for This Teacher',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),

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
                    onPressed: _submitting ||
                            (_selectedCheck == null && _queuedInSession.isEmpty)
                        ? null
                        : () => _submit(sendNow: false),
                    icon: const Icon(Icons.save_alt_rounded, size: 18),
                    label: Text(
                      _queuedInSession.isNotEmpty
                          ? 'Stage (${_queuedInSession.length + (_exceptionCtrl.text.trim().isNotEmpty ? 1 : 0)})'
                          : 'Stage',
                      style: const TextStyle(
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
                    onPressed: _submitting ||
                            (_selectedCheck == null && _queuedInSession.isEmpty)
                        ? null
                        : () => _submit(sendNow: true),
                    icon: Icon(
                      _submitting
                          ? Icons.cloud_upload_rounded
                          : Icons.send_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _submitting
                          ? 'Sending...'
                          : (_queuedInSession.isNotEmpty
                              ? 'Send All Now'
                              : 'Send Now'),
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
