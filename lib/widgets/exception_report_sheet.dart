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
/// Uploads compressed photo/video evidence to Backblaze B2 and writes directly
/// to the shared `public.compliance_reports` Postgres table (with offline queue).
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

  static const _categories = [
    'CONDUCT',
    'ATTENDANCE',
    'ACADEMIC',
    'SAFETY',
    'DRESS_CODE',
  ];

  static const _severities = [
    ('LOW', 1, GlassPalette.cyan),
    ('MEDIUM', 2, GlassPalette.amber),
    ('HIGH', 3, GlassPalette.rose),
    ('CRITICAL', 4, GlassPalette.rose),
  ];

  static const _quickExceptions = [
    'Late to Class',
    'Unprepared Lesson',
    'Absent Without Notice',
    'Missing Lesson Note',
    'No Instructional Material',
    'Phone Distraction',
    'Poor Class Control',
    'Dress Code Violation',
  ];

  static const _quickEffects = [
    'Learning Time Lost',
    'Students Unattended',
    'Syllabus Delay',
    'Classroom Disorder',
    'Poor Student Engagement',
    'Safety Risk',
  ];

  final TextEditingController _exceptionCtrl = TextEditingController();
  final TextEditingController _effectCtrl = TextEditingController();
  final Set<String> _selectedExceptionTags = {};
  final Set<String> _selectedEffectTags = {};
  final List<MediaEvidenceItem> _evidence = [];

  String _reportCategory = 'CONDUCT';
  String _severity = 'MEDIUM';
  int _violationLevel = 2;
  SchoolClass? _cls;
  SchoolSubject? _subj;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _cls = widget.selectedClass;
    _subj = widget.selectedSubject;
  }

  @override
  void dispose() {
    _exceptionCtrl.dispose();
    _effectCtrl.dispose();
    super.dispose();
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

  Future<void> _submit() async {
    final store = widget.store;
    final user = store.currentUser;
    if (user == null) return;

    final rawEx = _exceptionCtrl.text.trim();
    final excTitle = rawEx.isNotEmpty
        ? rawEx
        : _selectedExceptionTags.join(', ');
    if (excTitle.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select an exception tag or enter the exception note.'),
        ),
      );
      return;
    }

    final rawEff = _effectCtrl.text.trim();
    final effTitle = rawEff.isNotEmpty
        ? rawEff
        : (_selectedEffectTags.isNotEmpty
            ? _selectedEffectTags.join(', ')
            : 'Instructional quality & compliance affected');

    final teacherName = widget.staff?.name ??
        (widget.staffCode.isNotEmpty ? 'Code ${widget.staffCode}' : 'Teacher');

    final confirmed = await showGlassConfirmDialog(
      context,
      title: 'Stage Exception on Device?',
      message:
          'Teacher: $teacherName (${widget.staffCode.isNotEmpty ? widget.staffCode : '—'})\n'
          'Category: $_reportCategory • Severity: $_severity\n'
          'Evidence: ${_evidence.length} compressed file(s)\n\n'
          'This will stay saved on your device and automatically send to Backblaze & Compliance Division when you submit this assessment.',
      confirmLabel: 'Save on Device',
      confirmColor: GlassPalette.rose,
      icon: Icons.save_alt_rounded,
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
      final division = (staff?.department.trim().isNotEmpty ?? false)
          ? staff!.department.trim()
          : 'Academic';
      if (division == 'Academic' && staff == null) {
        if (mounted) {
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
        term: store.config.termTitle,
        exception: excTitle,
        effect: effTitle,
        severity: _severity,
        category: _reportCategory,
        division: division,
        targetType: 'staff',
        violationLevel: _violationLevel,
        reportedBy: user.id,
        reporterId: user.id,
        reportingOfficer: user.fullName,
        staffId: staff?.id,
        staffName: teacherName,
        staffCode: widget.staffCode.isNotEmpty
            ? widget.staffCode
            : (staff?.staffCode ?? ''),
        staffCategory: widget.category?.label ?? '',
        classId: _cls?.id,
        className: _cls?.name ?? '',
        subjectId: _subj?.id,
        subject: _subj?.name ?? '',
        exceptionText: rawEx.isNotEmpty ? rawEx : excTitle,
        exceptionTags: _selectedExceptionTags.toList(),
        effectText: rawEff.isNotEmpty ? rawEff : effTitle,
        effectTags: _selectedEffectTags.toList(),
        complianceCheck: 'APPRAISAL_FIELD_EXCEPTION',
        staffGroup: staff?.staffGroup ?? '',
        role: staff?.role ?? 'Staff',
        department: staff?.effectiveDepartment() ?? division,
        assignedLocation: staff?.assignedLocation ?? '',
        session: _extractSession(store.config.termTitle),
        pendingMedia: List<MediaEvidenceItem>.from(_evidence),
        synced: false,
        createdAt: now.toUtc(),
      );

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
    final classes = widget.store.classes;
    final subjects = widget.store.subjects;

    return DraggableScrollableSheet(
      initialChildSize: 0.90,
      maxChildSize: 0.96,
      minChildSize: 0.55,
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
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<SchoolClass>(
                          initialValue: _cls,
                          isExpanded: true,
                          dropdownColor: GlassPalette.surfaceDialog(context),
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(context),
                            fontSize: 12.5,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Class',
                            labelStyle: TextStyle(
                              color: GlassPalette.inkMuted(context),
                            ),
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: classes
                              .map(
                                (c) => DropdownMenuItem(
                                  value: c,
                                  child: Text(
                                    c.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: _submitting
                              ? null
                              : (v) => setState(() => _cls = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<SchoolSubject>(
                          initialValue: _subj,
                          isExpanded: true,
                          dropdownColor: GlassPalette.surfaceDialog(context),
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(context),
                            fontSize: 12.5,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Subject',
                            labelStyle: TextStyle(
                              color: GlassPalette.inkMuted(context),
                            ),
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: subjects
                              .map(
                                (s) => DropdownMenuItem(
                                  value: s,
                                  child: Text(
                                    s.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: _submitting
                              ? null
                              : (v) => setState(() => _subj = v),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Category & Severity
            Text(
              'Category & Severity',
              style: TextStyle(
                color: GlassPalette.inkPrimary(context),
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _categories.map((cat) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: GlassPill(
                      label: cat.replaceAll('_', ' '),
                      color: GlassPalette.violet,
                      selected: _reportCategory == cat,
                      fontSize: 11,
                      onTap: _submitting
                          ? null
                          : () => setState(() => _reportCategory = cat),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _severities.map((item) {
                final (label, level, col) = item;
                return GlassPill(
                  label: label,
                  color: col,
                  selected: _severity == label,
                  fontSize: 11,
                  onTap: _submitting
                      ? null
                      : () => setState(() {
                            _severity = label;
                            _violationLevel = level;
                          }),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),

            // Exception Quick Tags & Note
            Text(
              'Exception Observed',
              style: TextStyle(
                color: GlassPalette.inkPrimary(context),
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _quickExceptions.map((tag) {
                final active = _selectedExceptionTags.contains(tag);
                return GlassPill(
                  label: tag,
                  color: GlassPalette.rose,
                  selected: active,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  fontSize: 11,
                  onTap: _submitting
                      ? null
                      : () => setState(() {
                            if (active) {
                              _selectedExceptionTags.remove(tag);
                            } else {
                              _selectedExceptionTags.add(tag);
                            }
                          }),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            GlassTextField(
              controller: _exceptionCtrl,
              hint: 'Describe non-compliance / exception note...',
              maxLines: 2,
            ),
            const SizedBox(height: 14),

            // Effect Quick Tags & Note
            Text(
              'Operational / Classroom Effect',
              style: TextStyle(
                color: GlassPalette.inkPrimary(context),
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _quickEffects.map((tag) {
                final active = _selectedEffectTags.contains(tag);
                return GlassPill(
                  label: tag,
                  color: GlassPalette.amber,
                  selected: active,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  fontSize: 11,
                  onTap: _submitting
                      ? null
                      : () => setState(() {
                            if (active) {
                              _selectedEffectTags.remove(tag);
                            } else {
                              _selectedEffectTags.add(tag);
                            }
                          }),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            GlassTextField(
              controller: _effectCtrl,
              hint: 'Describe the impact / effect...',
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

            // Submit Exception Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: GlassPalette.rose,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: _submitting ? null : _submit,
                icon: Icon(
                  _submitting
                      ? Icons.cloud_upload_rounded
                      : Icons.send_rounded,
                ),
                label: Text(
                  _submitting
                      ? 'Saving on Device...'
                      : 'Save Exception (Sends on Submit)',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
