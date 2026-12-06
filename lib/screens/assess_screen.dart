import 'dart:async';
import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/compliance_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/exception_report_sheet.dart';
import '../widgets/glass_widgets.dart';

/// Today-First Assessment Screen:
/// 1. Shows ONLY today's allocated teachers/codes for the Directorate Officer
///    (no choosing past/future days; missed days remain missed).
/// 2. Tapping an allocated teacher prompts to "Start Assessment", immediately
///    recording `startedAt` offline & online until "Submit" is clicked.
/// 3. Strictly pulls Teacher (`public.staff`), Class (`public.classes`), and
///    Subject (`public.subjects`) from the school tables.
/// 4. Supports Type 2 Manual Draft (keeps timer running, resumes in History)
///    and Type 1 Offline Queue on Submit (stops timer, auto-uploads online).
class AssessScreen extends StatefulWidget {
  const AssessScreen({
    super.key,
    required this.store,
    required this.initialCategory,
    required this.onSubmitted,
    this.boundSlot,
    this.boundTeacherCode,
    this.draftToResume,
    this.onSavedDraft,
  });

  final AppraisalStore store;
  final AssessmentCategory initialCategory;
  final VoidCallback onSubmitted;
  final VoidCallback? onSavedDraft;
  final AllocationSlot? boundSlot;
  final String? boundTeacherCode;
  final AssessmentSubmission? draftToResume;

  @override
  State<AssessScreen> createState() => _AssessScreenState();
}

class _AssessScreenState extends State<AssessScreen>
    with WidgetsBindingObserver {
  bool _sessionStarted = false;
  AllocationSlot? _activeSlot;
  String? _resumedDraftId;

  late AssessmentCategory _category;
  late int _weekNumber;
  late int _cycleNumber;
  String _dayOfWeek = 'Monday';
  late DateTime _assessmentDate;
  DateTime? _startedAt;
  bool _isAbsent = false;
  bool _saving = false;
  int _expandedParam = 0;

  final TextEditingController _staffCodeCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();

  StaffMember? _selectedStaff;
  SchoolClass? _selectedClass;
  SchoolSubject? _selectedSubject;

  late Map<int, List<double>> _scores;
  final Map<String, TextEditingController> _markControllers = {};
  final Map<String, String?> _markErrors = {};
  Timer? _ticker;
  List<String> _photoAttachments = [];
  List<ComplianceReport> _stagedExceptions = [];
  bool _onlyToday = false;
  int? _stageWeekFilter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _onlyToday = widget.store.myTodayAllocations.isNotEmpty;
    _stageWeekFilter = null;
    _initFromProps();
    if (!_sessionStarted) {
      _restoreActiveSessionIfAny();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (_sessionStarted && _startedAt != null && !_saving) {
        _persistActiveSnapshot();
        final draft = _buildSubmission(finalizing: false);
        _resumedDraftId = draft.id;
        unawaited(widget.store.saveOfflineDraft(draft));
      }
    }
  }

  Future<void> _restoreActiveSessionIfAny() async {
    final snap = await widget.store.loadActiveAssessmentSession();
    if (snap == null || !mounted || _sessionStarted) return;
    final startedStr = snap['startedAt'] as String?;
    final started = startedStr != null ? DateTime.tryParse(startedStr) : null;
    if (started == null) return;
    final snapDate = DateTime.tryParse((snap['date'] as String?) ?? '');
    if (snapDate == null || DateGuardrail.isFutureDate(snapDate)) {
      await widget.store.saveActiveAssessmentSession(null);
      return;
    }

    setState(() {
      _sessionStarted = true;
      _startedAt = started;
      _resumedDraftId = snap['draftId'] as String?;
      _staffCodeCtrl.text = (snap['staffCode'] as String?) ?? '';
      _notesCtrl.text = (snap['notes'] as String?) ?? '';
      _isAbsent = (snap['isAbsent'] as bool?) ?? false;
      _photoAttachments = ((snap['photoAttachments'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList();
      _stagedExceptions = ((snap['stagedExceptions'] as List<dynamic>?) ?? const [])
          .whereType<Map>()
          .map((m) => ComplianceReport.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final slotId = snap['allocationId'] as String?;
      if (slotId != null) {
        _activeSlot = widget.store.allocations.cast<AllocationSlot?>().firstWhere(
              (a) => a?.id == slotId,
              orElse: () => null,
            );
      }
      final staffId = snap['staffId'] as String?;
      if (staffId != null) {
        _selectedStaff = widget.store.staffRegistry.cast<StaffMember?>().firstWhere(
              (s) => s?.id == staffId,
              orElse: () => null,
            );
      }
      final classId = snap['classId'] as String?;
      if (classId != null) {
        _selectedClass = widget.store.classes.cast<SchoolClass?>().firstWhere(
              (c) => c?.id == classId,
              orElse: () => null,
            );
      }
      final subjectId = snap['subjectId'] as String?;
      if (subjectId != null) {
        _selectedSubject = widget.store.subjects.cast<SchoolSubject?>().firstWhere(
              (s) => s?.id == subjectId,
              orElse: () => null,
            );
      }
      final rawScores = snap['subScores'] as Map<String, dynamic>?;
      if (rawScores != null) {
        _applyRawScoreMap(rawScores);
      }
      _startTicker();
    });
  }

  void _initFromProps() {
    final draft = widget.draftToResume;
    final slot = widget.boundSlot;
    final boundCode = widget.boundTeacherCode;

    if (draft != null) {
      _resumedDraftId = draft.id;
      _category = draft.category;
      _weekNumber = draft.weekNumber;
      _cycleNumber = draft.cycleNumber;
      _dayOfWeek = draft.dayOfWeek;
      _assessmentDate = draft.date;
      _startedAt = draft.startedAt ?? DateTime.now().toUtc();
      _isAbsent = draft.isAbsent;
      _photoAttachments = List<String>.from(draft.photoAttachments);
      _staffCodeCtrl.text = draft.teacherCode.trim().toUpperCase();
      _notesCtrl.text = draft.notes;
      _selectedStaff = _matchStaff(
        staffId: draft.staffId,
        code: draft.teacherCode,
        name: draft.matchedTeacherName,
      );
      _selectedClass = widget.store.classes.cast<SchoolClass?>().firstWhere(
            (c) => c?.id == draft.classId || c?.name == draft.classRoom,
            orElse: () => null,
          );
      _selectedSubject = widget.store.subjects.cast<SchoolSubject?>().firstWhere(
            (s) => s?.id == draft.subjectId || s?.name == draft.subject,
            orElse: () => null,
          );
      _activeSlot = draft.allocationId != null
          ? widget.store.allocations.cast<AllocationSlot?>().firstWhere(
                (a) => a?.id == draft.allocationId,
                orElse: () => null,
              )
          : null;
      _resetScores();
      for (final e in draft.subScores.entries) {
        for (var j = 0; j < e.value.length; j++) {
          _setSubScore(e.key, j, e.value[j]);
        }
      }
      _sessionStarted = true;
      _startTicker();
      return;
    }

    if (slot != null) {
      _activeSlot = slot;
      _resumedDraftId = null;
      _category = slot.category;
      _weekNumber = slot.weekNumber;
      _cycleNumber = slot.weekNumber <= 5 ? 1 : 2;
      _dayOfWeek = slot.dayOfWeek;
      _assessmentDate = slot.scheduledDate;
      _staffCodeCtrl.text = (boundCode ?? '').trim().toUpperCase();
      _selectedStaff = _matchStaff(code: _staffCodeCtrl.text);
      _selectedClass = null;
      _selectedSubject = null;
      _isAbsent = false;
      _notesCtrl.clear();
      _photoAttachments = [];
      _resetScores();
      _startedAt = DateTime.now().toUtc();
      _sessionStarted = true;
      _startTicker();
      _persistActiveSnapshot();
      return;
    }

    _activeSlot = null;
    _resumedDraftId = null;
    _category = widget.initialCategory;
    _weekNumber = widget.store.effectiveCurrentWeek;
    _cycleNumber = _weekNumber <= 5 ? 1 : 2;
    final today = DateGuardrail.dateOnly(DateTime.now());
    _assessmentDate = today;
    _dayOfWeek = _weekdayName(today.weekday);
    _startedAt = null;
    _sessionStarted = false;
    _selectedStaff = null;
    _selectedClass = null;
    _selectedSubject = null;
    _staffCodeCtrl.clear();
    _notesCtrl.clear();
    _isAbsent = false;
    _ticker?.cancel();
    _resetScores();
  }

  @override
  void didUpdateWidget(covariant AssessScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draftToResume?.id != widget.draftToResume?.id ||
        oldWidget.boundSlot?.id != widget.boundSlot?.id ||
        oldWidget.boundTeacherCode != widget.boundTeacherCode) {
      setState(_initFromProps);
    }
  }

  StaffMember? _matchStaff({String? staffId, String? code, String? name}) {
    final codeNorm = (code ?? '').trim().toUpperCase();
    final nameNorm = (name ?? '').trim().toUpperCase();
    for (final s in widget.store.staffRegistry) {
      if (staffId != null && staffId.isNotEmpty && s.id == staffId) return s;
      if (codeNorm.isNotEmpty && s.staffCode.trim().toUpperCase() == codeNorm) {
        return s;
      }
      if (nameNorm.isNotEmpty && s.name.trim().toUpperCase() == nameNorm) {
        return s;
      }
    }
    return null;
  }

  String _weekdayName(int weekday) {
    switch (weekday) {
      case DateTime.monday:
        return 'Monday';
      case DateTime.tuesday:
        return 'Tuesday';
      case DateTime.wednesday:
        return 'Wednesday';
      case DateTime.thursday:
        return 'Thursday';
      case DateTime.friday:
        return 'Friday';
      case DateTime.saturday:
        return 'Saturday';
      default:
        return 'Sunday';
    }
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _sessionStarted) {
        setState(() {});
      }
    });
  }

  void _ensureTimerStarted() {
    if (_startedAt == null) {
      _startedAt = DateTime.now().toUtc();
      _startTicker();
      _persistActiveSnapshot();
    }
  }

  Future<void> _persistActiveSnapshot() async {
    if (!_sessionStarted || _startedAt == null) return;
    await widget.store.saveActiveAssessmentSession({
      'draftId': _resumedDraftId,
      'allocationId': _activeSlot?.id,
      'staffCode': _staffCodeCtrl.text.trim(),
      'staffId': _selectedStaff?.id,
      'classId': _selectedClass?.id,
      'subjectId': _selectedSubject?.id,
      'startedAt': _startedAt!.toIso8601String(),
      'date': _assessmentDate.toIso8601String(),
      'isAbsent': _isAbsent,
      'notes': _notesCtrl.text,
      'photoAttachments': _photoAttachments,
      'stagedExceptions':
          _stagedExceptions.map((e) => e.toLocalJson()).toList(),
      'subScores': {
        for (final e in _scores.entries) e.key.toString(): e.value,
      },
    });
  }

  void _applyRawScoreMap(Map<String, dynamic> rawMap) {
    for (final e in rawMap.entries) {
      final pIdx = int.tryParse(e.key);
      if (pIdx == null || e.value is! List) continue;
      final list = e.value as List<dynamic>;
      for (var j = 0; j < list.length; j++) {
        _setSubScore(pIdx, j, (list[j] as num).toDouble());
      }
    }
  }

  int get _elapsedSeconds {
    if (_startedAt == null) return 0;
    return DateTime.now()
        .toUtc()
        .difference(_startedAt!)
        .inSeconds
        .clamp(0, 86400);
  }

  String _formatElapsed(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String _markKey(int pIdx, int sIdx) => '$pIdx:$sIdx';

  void _resetScores() {
    _scores = {
      for (var i = 0; i < kAssessmentRubric.length; i++)
        i: List<double>.filled(kAssessmentRubric[i].subParameters.length, 3.0),
    };
    _markErrors.clear();
    for (var i = 0; i < kAssessmentRubric.length; i++) {
      for (var j = 0; j < kAssessmentRubric[i].subParameters.length; j++) {
        final key = _markKey(i, j);
        final ctrl = _markControllers.putIfAbsent(
          key,
          () => TextEditingController(text: '3.0'),
        );
        ctrl.text = '3.0';
      }
    }
  }

  void _setSubScore(int pIdx, int sIdx, double value, {bool syncText = true}) {
    _ensureTimerStarted();
    final safe = DateGuardrail.sanitizeSubScore(value);
    _scores[pIdx]![sIdx] = safe;
    _markErrors.remove(_markKey(pIdx, sIdx));
    if (syncText) {
      final ctrl = _markControllers[_markKey(pIdx, sIdx)];
      if (ctrl != null) {
        ctrl.text = safe.toStringAsFixed(1);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _staffCodeCtrl.dispose();
    _notesCtrl.dispose();
    for (final c in _markControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  AssessmentSubmission _buildSubmission({required bool finalizing}) {
    final user = widget.store.currentUser;
    final staff = _selectedStaff;
    final nowUtc = DateTime.now().toUtc();
    final started = _startedAt ?? nowUtc;
    final completed = finalizing ? nowUtc : null;
    final durSecs = finalizing
        ? completed!.difference(started).inSeconds.clamp(0, 86400)
        : 0;

    final teacherName = (staff?.name ?? '').trim().toUpperCase();
    final staffCode = _staffCodeCtrl.text.trim().isNotEmpty
        ? _staffCodeCtrl.text.trim().toUpperCase()
        : (staff?.staffCode.trim().toUpperCase() ?? '');
    final dept = staff != null && staff.staffGroup.isNotEmpty
        ? staff.staffGroup
        : (staff != null && staff.department.isNotEmpty
            ? staff.department
            : (_activeSlot?.department.isNotEmpty == true
                ? _activeSlot!.department
                : (_selectedSubject?.disciplineGroup.isNotEmpty == true
                    ? '${_selectedSubject!.disciplineGroup.toUpperCase()} DEPARTMENT'
                    : 'GENERAL DEPARTMENT')));
    final canonicalKey = staff != null
        ? 'staff_${staff.id}'
        : (teacherName.isNotEmpty ? teacherName : 'unassigned');

    final isCtrlRoom = _activeSlot?.dutyMode == DutyMode.controlRoom ||
        (_activeSlot?.positionLabel.toUpperCase().contains('CONTROL') ?? false);

    return AssessmentSubmission(
      id: _resumedDraftId ?? 'sub_${DateTime.now().microsecondsSinceEpoch}',
      teacherId: canonicalKey,
      canonicalTeacherKey: canonicalKey,
      staffId: staff?.id,
      teacherCode: staffCode,
      enteredTeacherName: teacherName,
      matchedTeacherName: teacherName,
      matchConfidence: 1.0,
      department: dept,
      classId: _selectedClass?.id,
      classRoom: _selectedClass?.name ?? '',
      subjectId: _selectedSubject?.id,
      subject: _selectedSubject?.name ?? '',
      officerId: user?.id ?? '',
      officerName: user?.fullName ?? '',
      allocationId: _activeSlot?.id,
      category: _category,
      weekNumber: _weekNumber,
      cycleNumber: _cycleNumber,
      dayOfWeek: _dayOfWeek,
      date: _assessmentDate,
      isAbsent: _isAbsent,
      subScores: _scores,
      notes: _notesCtrl.text.trim(),
      termTitle: widget.store.config.termTitle,
      startedAt: started,
      completedAt: completed,
      durationSeconds: durSecs,
      assessmentContext: isCtrlRoom ? 'control_room' : 'class_assessment',
      photoAttachments: List<String>.from(_photoAttachments),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_sessionStarted) {
      return _buildTodayAllocationsStage(context);
    }
    return _buildAssessmentFormStage(context);
  }

  // ---------------------------------------------------------------------------
  // STAGE 1: ADMIN-ASSIGNED ALLOCATIONS ONLY (All Weeks + Today filter)
  // ---------------------------------------------------------------------------
  Widget _buildTodayAllocationsStage(BuildContext context) {
    final store = widget.store;
    final today = DateGuardrail.dateOnly(DateTime.now());
    final todayStr = today.toIso8601String().split('T').first;
    final dayName = _weekdayName(today.weekday);
    final allMySlots = store.myAllocations;
    final todaySlots = store.myTodayAllocations;

    // Standard weeks 1..9 plus any extra week (e.g. 10 or 11) assigned to this officer
    final availableWeeks = <int>{1, 2, 3, 4, 5, 6, 7, 8, 9};
    for (final s in allMySlots) {
      if (s.weekNumber >= 1) availableWeeks.add(s.weekNumber);
    }
    final weekOptions = availableWeeks.toList()..sort();

    final slots = (_onlyToday
            ? todaySlots
            : allMySlots.where(
                (s) => _stageWeekFilter == null || s.weekNumber == _stageWeekFilter,
              ))
        .toList()
      ..sort((a, b) {
        final wk = a.weekNumber.compareTo(b.weekNumber);
        if (wk != 0) return wk;
        return a.scheduledDate.compareTo(b.scheduledDate);
      });

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.11,
          borderColor: GlassPalette.cyan.withValues(alpha: 0.30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.assignment_ind_rounded,
                      color: GlassPalette.cyan, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$dayName • $todayStr',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          'Active Week ${store.effectiveCurrentWeek} • ${allMySlots.length} Assigned Assessments',
                          style: const TextStyle(
                            fontSize: 12,
                            color: GlassPalette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GlassPill(
                    label: store.isOnline ? 'Online' : 'Offline',
                    icon: store.isOnline
                        ? Icons.cloud_done_rounded
                        : Icons.cloud_off_rounded,
                    color:
                        store.isOnline ? GlassPalette.emerald : GlassPalette.amber,
                    selected: true,
                    fontSize: 11,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: GlassPill(
                        label: 'Today (${todaySlots.length})',
                        color: GlassPalette.emerald,
                        selected: _onlyToday,
                        fontSize: 11,
                        onTap: () => setState(() {
                          _onlyToday = true;
                          _stageWeekFilter = null;
                        }),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: GlassPill(
                        label: 'All Weeks (${allMySlots.length})',
                        color: GlassPalette.cyan,
                        selected: !_onlyToday && _stageWeekFilter == null,
                        fontSize: 11,
                        onTap: () => setState(() {
                          _onlyToday = false;
                          _stageWeekFilter = null;
                        }),
                      ),
                    ),
                    ...weekOptions.map((wk) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: GlassPill(
                          label: 'Wk $wk',
                          color: GlassPalette.violet,
                          selected: !_onlyToday && _stageWeekFilter == wk,
                          fontSize: 11,
                          onTap: () => setState(() {
                            _onlyToday = false;
                            _stageWeekFilter = wk;
                          }),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (slots.isEmpty)
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.event_busy_rounded,
                      color: GlassPalette.textMuted,
                      size: 20,
                    ),
                    SizedBox(width: 10),
                    Text(
                      'No Allocations For Filter',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  allMySlots.isEmpty
                      ? 'Assessments are strictly enabled only for allocations assigned by Admin.'
                      : 'Switch to "All Weeks" to view your assigned allocations across all weeks.',
                  style: const TextStyle(
                    fontSize: 12,
                    color: GlassPalette.textMuted,
                  ),
                ),
              ],
            ),
          )
        else
          ...slots.map((slot) {
            final accent = GlassPalette.accentForCategory(slot.category);
            final slotDateStr =
                slot.scheduledDate.toIso8601String().split('T').first;
            return GlassCard(
              margin: const EdgeInsets.only(bottom: 12),
              tintColor: accent,
              tintAlpha: 0.09,
              borderColor: accent.withValues(alpha: 0.28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Icon(
                              GlassPalette.iconForCategory(slot.category),
                              size: 18,
                              color: accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Wk ${slot.weekNumber} • ${slot.dayOfWeek} ($slotDateStr)',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    '${slot.category.shortLabel} • ${slot.positionLabel} • ${slot.department}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: accent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassPill(
                        label: '${slot.staffCodes.length} Assigned',
                        color: accent,
                        fontSize: 10.5,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...slot.staffCodes.map((code) {
                    final staff = _matchStaff(code: code);
                    final status = store.statusForAllocationCode(slot, code);
                    final existingManualDraft = _findManualDraftFor(slot, code);
                    final displayName =
                        staff != null ? '${staff.name} ($code)' : 'Code $code';

                    Color stColor;
                    String stLabel;
                    switch (status) {
                      case CodeAssessmentStatus.completed:
                        stColor = GlassPalette.emerald;
                        stLabel = 'Submitted';
                      case CodeAssessmentStatus.draftOffline:
                        stColor = GlassPalette.amber;
                        stLabel = existingManualDraft != null
                            ? 'Continue Draft'
                            : 'Queued';
                      case CodeAssessmentStatus.lockedFuture:
                        stColor = GlassPalette.textMuted;
                        stLabel = 'Future';
                      case CodeAssessmentStatus.pending:
                        stColor = accent;
                        stLabel = 'Start';
                    }

                    final disabled =
                        status == CodeAssessmentStatus.completed ||
                            status == CodeAssessmentStatus.lockedFuture ||
                            (status == CodeAssessmentStatus.draftOffline &&
                                existingManualDraft == null);

                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: Colors.white.withValues(alpha: 0.06),
                        border: Border.all(
                          color: stColor.withValues(alpha: 0.35),
                        ),
                      ),
                      child: ListTile(
                        dense: true,
                        onTap: disabled
                            ? null
                            : () {
                                if (existingManualDraft != null) {
                                  _resumeDraftDirectly(existingManualDraft);
                                } else {
                                  _promptStartAllocation(slot, code, staff);
                                }
                              },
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
                            code,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: stColor,
                            ),
                          ),
                        ),
                        title: Text(
                          displayName,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        subtitle: staff != null &&
                                (staff.effectiveDepartment().isNotEmpty ||
                                    staff.subjects.isNotEmpty)
                            ? Text(
                                [
                                  if (staff.effectiveDepartment().isNotEmpty)
                                    staff.effectiveDepartment(),
                                  if (staff.subjects.isNotEmpty) staff.subjects,
                                ].join(' • '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: GlassPalette.textMuted,
                                ),
                              )
                            : null,
                        trailing: GlassPill(
                          label: stLabel,
                          color: stColor,
                          selected: true,
                          fontSize: 11,
                        ),
                      ),
                    );
                  }),
                ],
              ),
            );
          }),
      ],
    );
  }

  AssessmentSubmission? _findManualDraftFor(AllocationSlot slot, String code) {
    final normCode = code.trim().toUpperCase();
    for (final d in widget.store.manualDrafts) {
      final sameSlot = d.allocationId == slot.id ||
          (d.weekNumber == slot.weekNumber &&
              d.dayOfWeek.toLowerCase() == slot.dayOfWeek.toLowerCase() &&
              d.category == slot.category);
      if (sameSlot && d.teacherCode.trim().toUpperCase() == normCode) {
        return d;
      }
    }
    return null;
  }

  void _resumeDraftDirectly(AssessmentSubmission draft) {
    setState(() {
      _resumedDraftId = draft.id;
      _category = draft.category;
      _weekNumber = draft.weekNumber;
      _cycleNumber = draft.cycleNumber;
      _dayOfWeek = draft.dayOfWeek;
      _assessmentDate = draft.date;
      _startedAt = draft.startedAt ?? DateTime.now().toUtc();
      _isAbsent = draft.isAbsent;
      _photoAttachments = List<String>.from(draft.photoAttachments);
      _staffCodeCtrl.text = draft.teacherCode.trim().toUpperCase();
      _notesCtrl.text = draft.notes;
      _selectedStaff = _matchStaff(
        staffId: draft.staffId,
        code: draft.teacherCode,
        name: draft.matchedTeacherName,
      );
      _selectedClass = widget.store.classes.cast<SchoolClass?>().firstWhere(
            (c) => c?.id == draft.classId || c?.name == draft.classRoom,
            orElse: () => null,
          );
      _selectedSubject = widget.store.subjects.cast<SchoolSubject?>().firstWhere(
            (s) => s?.id == draft.subjectId || s?.name == draft.subject,
            orElse: () => null,
          );
      _activeSlot = draft.allocationId != null
          ? widget.store.allocations.cast<AllocationSlot?>().firstWhere(
                (a) => a?.id == draft.allocationId,
                orElse: () => null,
              )
          : null;
      _resetScores();
      for (final e in draft.subScores.entries) {
        for (var j = 0; j < e.value.length; j++) {
          _setSubScore(e.key, j, e.value[j]);
        }
      }
      _sessionStarted = true;
      _startTicker();
      _persistActiveSnapshot();
    });
  }

  Future<void> _promptStartAllocation(
    AllocationSlot slot,
    String code,
    StaffMember? staff,
  ) async {
    final teacherLabel = staff != null ? '${staff.name} ($code)' : 'Code $code';
    final isCtrl = slot.dutyMode == DutyMode.controlRoom ||
        slot.positionLabel.toUpperCase().contains('CONTROL');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GlassPalette.bgMid,
        title: const Text(
          'Start Assessment',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Teacher: $teacherLabel\n'
          'Mode: ${isCtrl ? 'Control Room (No Time Limit)' : 'Class Assessment (15–30 min)'}\n'
          'Department: ${slot.department}\n\n'
          'Timer starts immediately upon confirmation.',
          style: const TextStyle(color: GlassPalette.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: GlassPalette.emerald,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text('Start Assessment'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() {
      _activeSlot = slot;
      _resumedDraftId = null;
      _category = slot.category;
      _weekNumber = slot.weekNumber;
      _cycleNumber = slot.weekNumber <= 5 ? 1 : 2;
      _dayOfWeek = slot.dayOfWeek;
      _assessmentDate = slot.scheduledDate;
      _staffCodeCtrl.text = code.trim().toUpperCase();
      _selectedStaff = staff;
      _selectedClass = null;
      _selectedSubject = null;
      _notesCtrl.clear();
      _photoAttachments = [];
      _isAbsent = false;
      _resetScores();
      _startedAt = DateTime.now().toUtc();
      _sessionStarted = true;
      _startTicker();
      _persistActiveSnapshot();
    });
  }

  // ---------------------------------------------------------------------------
  // STAGE 2: ACTIVE ASSESSMENT SCORING FORM
  // ---------------------------------------------------------------------------
  Widget _buildAssessmentFormStage(BuildContext context) {
    final store = widget.store;
    final draft = _buildSubmission(finalizing: false);
    final projected = ScoringEngine.projectSingleSubmission(
      submission: draft,
      config: store.config,
    );
    final projectedTotal =
        projected.fold<double>(0.0, (prev, element) => prev + element);
    final rawTotal = draft.totalRawScore;
    final accent = GlassPalette.accentForCategory(_category);
    final hasMarkErrors = _markErrors.values.any((e) => e != null);
    final dateStr = _assessmentDate.toIso8601String().split('T').first;
    final canSubmit = _selectedStaff != null &&
        _selectedClass != null &&
        _selectedSubject != null &&
        !hasMarkErrors &&
        !_saving;

    final secs = _elapsedSeconds;
    final timerColor = secs >= 15 * 60 && secs <= 30 * 60
        ? GlassPalette.emerald
        : (secs > 30 * 60 ? GlassPalette.amber : GlassPalette.cyan);

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            children: [
              // Live Session Recording Banner
              GlassCard(
                tintColor: timerColor,
                tintAlpha: 0.14,
                borderColor: timerColor.withValues(alpha: 0.45),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Icon(Icons.timer_rounded, color: timerColor, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Recording: ${_formatElapsed(secs)}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            (_activeSlot?.dutyMode == DutyMode.controlRoom ||
                                    (_activeSlot?.positionLabel
                                            .toUpperCase()
                                            .contains('CONTROL') ??
                                        false))
                                ? 'Control Room: No Time Limit • Stops on Submit'
                                : 'Class Standard: 15m min – 30m max • Stops on Submit',
                            style: const TextStyle(
                              fontSize: 11,
                              color: GlassPalette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    GlassPill(
                      label: store.isOnline ? 'Online' : 'Offline',
                      icon: store.isOnline
                          ? Icons.cloud_done_rounded
                          : Icons.cloud_off_rounded,
                      color: store.isOnline
                          ? GlassPalette.emerald
                          : GlassPalette.amber,
                      selected: true,
                      fontSize: 10.5,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Step 1: Database-driven Teacher, Class & Subject Pickers (Date/Day Locked)
              GlassCard(
                tintColor: accent,
                tintAlpha: 0.09,
                borderColor: accent.withValues(alpha: 0.28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${_category.label} • Week $_weekNumber',
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          '$_dayOfWeek ($dateStr)',
                          style: const TextStyle(
                            fontSize: 12,
                            color: GlassPalette.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: Colors.white.withValues(alpha: 0.06),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.person_outline_rounded,
                            color: accent,
                            size: 19,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _selectedStaff != null
                                      ? '${_selectedStaff!.name} (${_selectedStaff!.staffCode})'
                                      : (_staffCodeCtrl.text.trim().isNotEmpty
                                          ? 'Teacher Code ${_staffCodeCtrl.text.trim()}'
                                          : 'Allocated Teacher'),
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                                if (_selectedStaff != null) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    _selectedStaff!.effectiveDepartment(),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: GlassPalette.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    _DbPickerTile(
                      icon: Icons.meeting_room_outlined,
                      accent: accent,
                      label: 'Class (Classes Table)',
                      value: _selectedClass?.name,
                      subtitle: _selectedClass == null
                          ? (store.classes.isEmpty
                              ? 'Sync online once to load school classes'
                              : 'Tap to select from ${store.classes.length} school classes')
                          : '${_selectedClass!.level} • ${_selectedClass!.section}',
                      onTap: () => _pickClass(context),
                    ),
                    const SizedBox(height: 8),
                    _DbPickerTile(
                      icon: Icons.menu_book_rounded,
                      accent: accent,
                      label: 'Subject (Subjects Table)',
                      value: _selectedSubject?.name,
                      subtitle: _selectedSubject == null
                          ? (_subjectsForSelectedTeacher().isEmpty
                              ? 'Sync online once to load school subjects'
                              : 'Tap to select from ${_subjectsForSelectedTeacher().length} subjects')
                          : _selectedSubject!.disciplineGroup,
                      onTap: () => _pickSubject(context),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Mark Teacher ABSENT',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: GlassPalette.textSecondary,
                          ),
                        ),
                        Switch.adaptive(
                          value: _isAbsent,
                          activeThumbColor: GlassPalette.rose,
                          onChanged: (v) {
                            _ensureTimerStarted();
                            setState(() => _isAbsent = v);
                            _persistActiveSnapshot();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              if (_isAbsent)
                GlassCard(
                  tintColor: GlassPalette.rose,
                  tintAlpha: 0.14,
                  borderColor: GlassPalette.rose.withValues(alpha: 0.4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            color: GlassPalette.rose,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Teacher Marked Absent',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      GlassTextField(
                        controller: _notesCtrl,
                        hint: 'Absence Remark',
                        maxLines: 2,
                      ),
                    ],
                  ),
                )
              else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      '10 PARAMETERS (0.0 – 4.0)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: GlassPalette.textMuted,
                      ),
                    ),
                    GlassPill(
                      label: 'Reset All',
                      icon: Icons.refresh_rounded,
                      color: GlassPalette.rose,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      fontSize: 11,
                      onTap: _confirmResetAll,
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                ...List.generate(kAssessmentRubric.length, (pIndex) {
                  final param = kAssessmentRubric[pIndex];
                  final subList = _scores[pIndex]!;
                  final raw = subList.fold<double>(0.0, (a, b) => a + b);
                  final isOpen = _expandedParam == pIndex;
                  final band = RatingBandX.fromParameterAverage(
                    raw,
                    param.subParameters.length,
                  );
                  final bandColor = GlassPalette.colorForBand(band);

                  return GlassCard(
                    margin: const EdgeInsets.only(bottom: 10),
                    tintColor: isOpen ? accent : Colors.white,
                    tintAlpha: isOpen ? 0.11 : 0.07,
                    borderColor: isOpen
                        ? accent.withValues(alpha: 0.40)
                        : Colors.white.withValues(alpha: 0.16),
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        InkWell(
                          onTap: () {
                            setState(() {
                              _expandedParam = isOpen ? -1 : pIndex;
                            });
                          },
                          child: Row(
                            children: [
                              Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: bandColor.withValues(alpha: 0.20),
                                  border: Border.all(
                                    color: bandColor.withValues(alpha: 0.50),
                                  ),
                                ),
                                child: Center(
                                  child: Text(
                                    '${param.number}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13,
                                      color: bandColor,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      param.title,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                    Text(
                                      'Weight: ${param.unitWeight} • ${band.label}',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: GlassPalette.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    raw.toStringAsFixed(1),
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w800,
                                      color: bandColor,
                                    ),
                                  ),
                                  Text(
                                    '/ ${param.maxRawScore.toInt()}',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: GlassPalette.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                isOpen
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                color: GlassPalette.textMuted,
                              ),
                            ],
                          ),
                        ),
                        if (isOpen) ...[
                          const Divider(height: 22, color: Colors.white12),
                          ...List.generate(param.subParameters.length, (sIdx) {
                            final subParam = param.subParameters[sIdx];
                            final val = subList[sIdx];
                            final subBand = RatingBandX.fromSubScore(val);
                            final subColor = GlassPalette.colorForBand(subBand);
                            final key = _markKey(pIndex, sIdx);
                            final ctrl = _markControllers[key]!;
                            final errText = _markErrors[key];

                            return Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${sIdx + 1}. ${subParam.title}',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            color: GlassPalette.textSecondary,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 66,
                                        child: TextField(
                                          controller: ctrl,
                                          keyboardType: const TextInputType
                                              .numberWithOptions(decimal: true),
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w800,
                                            color: errText != null
                                                ? GlassPalette.rose
                                                : subColor,
                                          ),
                                          decoration: InputDecoration(
                                            isDense: true,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 6,
                                            ),
                                            filled: true,
                                            fillColor: Colors.white
                                                .withValues(alpha: 0.08),
                                            enabledBorder: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              borderSide: BorderSide(
                                                color: (errText != null
                                                        ? GlassPalette.rose
                                                        : subColor)
                                                    .withValues(alpha: 0.55),
                                              ),
                                            ),
                                            focusedBorder: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              borderSide: BorderSide(
                                                color: errText != null
                                                    ? GlassPalette.rose
                                                    : subColor,
                                              ),
                                            ),
                                          ),
                                          onChanged: (rawTxt) {
                                            final err = DateGuardrail
                                                .validateSubScoreInput(rawTxt);
                                            setState(() {
                                              if (err != null) {
                                                _markErrors[key] = err;
                                              } else {
                                                _markErrors.remove(key);
                                                _setSubScore(
                                                  pIndex,
                                                  sIdx,
                                                  double.parse(rawTxt.trim()),
                                                  syncText: false,
                                                );
                                                _persistActiveSnapshot();
                                              }
                                            });
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (errText != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        errText,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: GlassPalette.rose,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  Slider(
                                    value: val,
                                    min: 0.0,
                                    max: 4.0,
                                    divisions: 40,
                                    activeColor: subColor,
                                    onChanged: (next) {
                                      setState(() {
                                        _setSubScore(pIndex, sIdx, next);
                                      });
                                      _persistActiveSnapshot();
                                    },
                                  ),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: const [
                                      _PresetVal('0', 0.0),
                                      _PresetVal('1.0', 1.0),
                                      _PresetVal('2.0', 2.0),
                                      _PresetVal('2.5', 2.5),
                                      _PresetVal('3.0', 3.0),
                                      _PresetVal('3.5', 3.5),
                                      _PresetVal('4.0', 4.0),
                                    ].map((p) {
                                      final active =
                                          (val - p.score).abs() < 0.05;
                                      return GlassPill(
                                        label: p.label,
                                        color: subColor,
                                        selected: active,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                          vertical: 4,
                                        ),
                                        fontSize: 10.5,
                                        onTap: () {
                                          setState(() {
                                            _setSubScore(
                                                pIndex, sIdx, p.score);
                                          });
                                          _persistActiveSnapshot();
                                        },
                                      );
                                    }).toList(),
                                  ),
                                ],
                              ),
                            );
                          }),
                          if (pIndex < kAssessmentRubric.length - 1)
                            Align(
                              alignment: Alignment.centerRight,
                              child: GlassPill(
                                label: 'Next →',
                                color: accent,
                                selected: true,
                                onTap: () =>
                                    setState(() => _expandedParam = pIndex + 1),
                              ),
                            ),
                        ],
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 12),
                GlassCard(
                  tintColor: GlassPalette.rose,
                  tintAlpha: 0.10,
                  borderColor: GlassPalette.rose.withValues(alpha: 0.38),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  onTap: () async {
                    final staged = await ExceptionReportSheet.open(
                      context,
                      store: store,
                      weekNumber: _weekNumber,
                      incidentDate: _assessmentDate,
                      staff: _selectedStaff,
                      staffCode: _staffCodeCtrl.text.trim(),
                      selectedClass: _selectedClass,
                      selectedSubject: _selectedSubject,
                      category: _category,
                    );
                    if (staged == null || !mounted) return;
                    setState(() => _stagedExceptions.add(staged));
                    _persistActiveSnapshot();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: GlassPalette.bgIndigo,
                        content: Text(
                          'Saved on device: ${staged.reportNumber}. It will send automatically when you submit this assessment.',
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    );
                  },
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: GlassPalette.rose.withValues(alpha: 0.18),
                        ),
                        child: const Icon(
                          Icons.camera_enhance_rounded,
                          color: GlassPalette.rose,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _stagedExceptions.isEmpty
                                  ? 'Report Compliance Exception & Evidence'
                                  : 'Compliance Exceptions (${_stagedExceptions.length} Staged on Device)',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              _stagedExceptions.isEmpty
                                  ? 'Built-in photo/video camera • Sends when assessment is submitted'
                                  : 'Tap to add another • Will upload to Backblaze & Compliance on Submit',
                              style: const TextStyle(
                                fontSize: 11,
                                color: GlassPalette.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: GlassPalette.rose,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),

        // Bottom Summary + Save Draft / Submit Bar
        Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            4,
            16,
            MediaQuery.sizeOf(context).width >= 900 ? 12 : 94,
          ),
          child: GlassCard(
            tintColor: accent,
            tintAlpha: 0.16,
            borderColor: accent.withValues(alpha: 0.45),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!_isAbsent) ...[
                        Text(
                          'Raw ${rawTotal.toStringAsFixed(1)} / 196',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: GlassPalette.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${_category.isWeighted ? 'Weighted' : 'Direct'}: ${projectedTotal.toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ] else
                        const Text(
                          'ABSENT RECORD',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.rose,
                          ),
                        ),
                    ],
                  ),
                ),
                GlassPill(
                  label: 'Save Draft',
                  icon: Icons.save_as_rounded,
                  color: GlassPalette.amber,
                  selected: true,
                  onTap: canSubmit ? _saveManualDraft : null,
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor:
                        _isAbsent ? GlassPalette.rose : GlassPalette.emerald,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: canSubmit ? _submit : null,
                  icon: const Icon(Icons.check_circle_rounded, size: 18),
                  label: Text(
                    _saving
                        ? 'Saving...'
                        : (store.isOnline ? 'Submit' : 'Submit (Queue)'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmResetAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GlassPalette.bgMid,
        title: const Text(
          'Reset All Scores?',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: const Text(
          'Are you sure you want to reset all parameter scores back to 3.0? '
          'Your assessment timer will continue running.',
          style: TextStyle(color: GlassPalette.textSecondary, height: 1.4),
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
            child: const Text('Yes, Reset'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(_resetScores);
      _persistActiveSnapshot();
    }
  }

  Future<void> _pickClass(BuildContext context) async {
    final classes = widget.store.classes;
    if (classes.isEmpty) return;
    final searchCtrl = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final q = searchCtrl.text.trim().toLowerCase();
          final filtered = q.isEmpty
              ? classes
              : classes
                  .where((c) => c.name.toLowerCase().contains(q))
                  .toList();

          return DraggableScrollableSheet(
            initialChildSize: 0.65,
            maxChildSize: 0.9,
            minChildSize: 0.4,
            builder: (_, scrollCtrl) => GlassCard(
              borderRadius: 28,
              tintColor: GlassPalette.bgMid,
              tintAlpha: 0.92,
              child: Column(
                children: [
                  const Text(
                    'Select Class',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: searchCtrl,
                    hint: 'Filter class...',
                    prefixIcon: Icons.search_rounded,
                    onChanged: (_) => setModalState(() {}),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView.builder(
                      controller: scrollCtrl,
                      itemCount: filtered.length,
                      itemBuilder: (_, idx) {
                        final cls = filtered[idx];
                        return ListTile(
                          title: Text(
                            cls.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            '${cls.level} • ${cls.section}',
                            style: const TextStyle(
                              color: GlassPalette.textMuted,
                              fontSize: 11.5,
                            ),
                          ),
                          onTap: () {
                            setState(() => _selectedClass = cls);
                            _persistActiveSnapshot();
                            Navigator.of(ctx).pop();
                          },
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
  }

  List<SchoolSubject> _subjectsForSelectedTeacher() {
    final all = widget.store.subjects;
    final staff = _selectedStaff;
    if (staff == null) return all;
    final dept = staff.effectiveDepartment().trim().toLowerCase();
    final grp = staff.staffGroup.trim().toLowerCase();
    final filtered = all.where((s) {
      final sg = s.disciplineGroup.trim().toLowerCase();
      final sd = s.department.trim().toLowerCase();
      return (grp.isNotEmpty &&
              (sg == grp || sg.contains(grp) || grp.contains(sg))) ||
          (dept.isNotEmpty &&
              (sg == dept ||
                  sd == dept ||
                  sg.contains(dept) ||
                  dept.contains(sg)));
    }).toList();
    return filtered.isNotEmpty ? filtered : all;
  }

  Future<void> _pickSubject(BuildContext context) async {
    final subjects = _subjectsForSelectedTeacher();
    if (subjects.isEmpty) return;
    final searchCtrl = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final q = searchCtrl.text.trim().toLowerCase();
          final filtered = q.isEmpty
              ? subjects
              : subjects
                  .where(
                    (s) =>
                        s.name.toLowerCase().contains(q) ||
                        s.disciplineGroup.toLowerCase().contains(q),
                  )
                  .toList();

          return DraggableScrollableSheet(
            initialChildSize: 0.72,
            maxChildSize: 0.92,
            minChildSize: 0.4,
            builder: (_, scrollCtrl) => GlassCard(
              borderRadius: 28,
              tintColor: GlassPalette.bgMid,
              tintAlpha: 0.92,
              child: Column(
                children: [
                  const Text(
                    'Select Subject',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: searchCtrl,
                    hint: 'Search subject...',
                    prefixIcon: Icons.search_rounded,
                    onChanged: (_) => setModalState(() {}),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView.builder(
                      controller: scrollCtrl,
                      itemCount: filtered.length,
                      itemBuilder: (_, idx) {
                        final subj = filtered[idx];
                        return ListTile(
                          title: Text(
                            subj.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            subj.disciplineGroup,
                            style: const TextStyle(
                              color: GlassPalette.textMuted,
                              fontSize: 11.5,
                            ),
                          ),
                          onTap: () {
                            setState(() => _selectedSubject = subj);
                            _persistActiveSnapshot();
                            Navigator.of(ctx).pop();
                          },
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
  }

  /// Type 2 Manual Draft: keeps timer running, does NOT auto-submit when online,
  /// does NOT download Excel. Officer resumes via History -> Continue Session.
  Future<void> _saveManualDraft() async {
    setState(() => _saving = true);
    try {
      final draft = _buildSubmission(finalizing: false);
      await widget.store.saveOfflineDraft(draft);
      await widget.store.saveActiveAssessmentSession(null);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: GlassPalette.bgIndigo,
            content: Text(
              'Successful: Draft saved for ${draft.matchedTeacherName}. Timer continues.',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        );
        _ticker?.cancel();
        setState(() {
          _sessionStarted = false;
          _activeSlot = null;
          _resumedDraftId = null;
          _startedAt = null;
          _selectedStaff = null;
          _selectedClass = null;
          _selectedSubject = null;
        });
        widget.onSavedDraft?.call();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed: ${e.toString().replaceFirst('Exception: ', '')}')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Final Submit: stops timer immediately, submits online or queues Type 1
  /// Offline Submission (locked from editing, auto-uploads online, NO Excel).
  Future<void> _submit() async {
    setState(() => _saving = true);
    try {
      final sub = _buildSubmission(finalizing: true);
      final staged = List<ComplianceReport>.from(_stagedExceptions);
      final syncedLive = await widget.store.submitAssessment(
        sub,
        stagedExceptions: staged,
      );
      if (mounted) {
        _ticker?.cancel();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: GlassPalette.bgIndigo,
            content: Text(
              syncedLive
                  ? 'Successful: Submitted ${sub.matchedTeacherName} (${sub.formattedDuration})'
                  : 'Successful: Queued ${sub.matchedTeacherName} offline (${sub.formattedDuration}). Auto-uploads when online.',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        );
        setState(() {
          _sessionStarted = false;
          _activeSlot = null;
          _resumedDraftId = null;
          _startedAt = null;
          _selectedStaff = null;
          _selectedClass = null;
          _selectedSubject = null;
          _staffCodeCtrl.clear();
          _notesCtrl.clear();
          _photoAttachments = [];
          _stagedExceptions = [];
          _isAbsent = false;
          _expandedParam = 0;
        });
        widget.onSubmitted();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed: ${e.toString().replaceFirst('Exception: ', '')}')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _PresetVal {
  const _PresetVal(this.label, this.score);
  final String label;
  final double score;
}

class _DbPickerTile extends StatelessWidget {
  const _DbPickerTile({
    required this.icon,
    required this.accent,
    required this.label,
    required this.value,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color accent;
  final String label;
  final String? value;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hasValue = value != null && value!.trim().isNotEmpty;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: Colors.white.withValues(alpha: hasValue ? 0.11 : 0.06),
          border: Border.all(
            color: hasValue
                ? accent.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.16),
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: hasValue ? accent : GlassPalette.textMuted,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hasValue ? value! : label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: hasValue ? FontWeight.w800 : FontWeight.w600,
                      color: hasValue ? Colors.white : GlassPalette.textMuted,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: GlassPalette.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              color: hasValue ? accent : GlassPalette.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}
