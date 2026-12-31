import 'dart:async';
import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/compliance_models.dart';
import '../models/phase2_models.dart';
import '../services/daily_sheet_service.dart';
import '../services/date_guardrail.dart';
import '../services/device_notification_bridge.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../utils/duration_formatter.dart';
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
    this.nowOverride,
    this.targetOfficer,
    this.assessedByAdminName,
    this.initialWeekFilter,
    this.initialStageTypeFilter,
    this.initialStageDayFilter,
    this.initialOnlyToday,
  });

  final AppraisalStore store;
  final AssessmentCategory initialCategory;
  final VoidCallback onSubmitted;
  final VoidCallback? onSavedDraft;
  final AllocationSlot? boundSlot;
  final String? boundTeacherCode;
  final AssessmentSubmission? draftToResume;
  final DateTime? nowOverride;
  final UserProfile? targetOfficer;
  final String? assessedByAdminName;
  final int? initialWeekFilter;
  final String? initialStageTypeFilter;
  final String? initialStageDayFilter;
  final bool? initialOnlyToday;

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
  int _accumulatedSeconds = 0;
  bool _isAbsent = false;
  bool _saving = false;
  int _expandedParam = -1;
  final Set<int> _touchedParams = <int>{};
  final Set<String> _touchedSubParams = <String>{};
  bool _showUntouchedErrors = false;
  bool _noFlexibleGrouping = false;
  final List<GlobalKey> _paramKeys = List.generate(
    kAssessmentRubric.length,
    (_) => GlobalKey(),
  );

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
  String? _stageTypeFilter; // null | 'weekdays' | 'night' | 'saturday'
  String? _stageDayFilter; // null | 'YYYY-MM-DD'

  @override
  void initState() {
    super.initState();
    unawaited(DeviceNotificationBridge.cancelScheduledNotification(9105));
    unawaited(DeviceNotificationBridge.cancelScheduledNotification(9130));
    unawaited(DeviceNotificationBridge.cancelScheduledNotification(9160));
    WidgetsBinding.instance.addObserver(this);
    final today = DateGuardrail.todayLagos(now: widget.nowOverride);
    _onlyToday = widget.initialOnlyToday ??
        widget.store.allocationsForOfficer(_actingOfficer).any(
          (s) => DateGuardrail.dateOnly(s.scheduledDate) == today,
        );
    _stageWeekFilter = widget.initialWeekFilter;
    _stageTypeFilter = widget.initialStageTypeFilter;
    _stageDayFilter = widget.initialStageDayFilter;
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
    final snapOfficerId = (snap['actingOfficerId'] as String?) ?? '';
    final actingId = _actingOfficer?.id ?? '';
    if (snapOfficerId.isNotEmpty && actingId.isNotEmpty && snapOfficerId != actingId) {
      return;
    }
    final snapDate = DateTime.tryParse((snap['date'] as String?) ?? '');
    if (snapDate == null ||
        DateGuardrail.isFutureDate(snapDate, now: widget.nowOverride) ||
        DateGuardrail.isPastSixAmNextDayCutoff(snapDate, now: widget.nowOverride)) {
      await widget.store.saveActiveAssessmentSession(null);
      await DeviceNotificationBridge.cancelScheduledNotification(9105);
      await DeviceNotificationBridge.cancelScheduledNotification(9130);
      await DeviceNotificationBridge.cancelScheduledNotification(9160);
      return;
    }

    setState(() {
      _sessionStarted = true;
      _accumulatedSeconds = (snap['accumulatedSeconds'] as num?)?.toInt() ?? 0;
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
      final rawTouchedSubs = snap['touchedSubParams'] as List<dynamic>?;
      if (rawTouchedSubs != null) {
        for (final k in rawTouchedSubs) {
          _touchedSubParams.add(k.toString());
        }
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
      _accumulatedSeconds = draft.durationSeconds;
      _startedAt = DateTime.now().toUtc();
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
          final v = e.value[j];
          _setSubScore(e.key, j, v, markTouched: (v - 3.0).abs() > 0.01);
        }
      }
      _sessionStarted = true;
      _startTicker();
      return;
    }

    if (slot != null) {
      if (DateGuardrail.isFutureDate(
        slot.scheduledDate,
        now: widget.nowOverride,
      )) {
        _activeSlot = null;
        _resumedDraftId = null;
        _category = slot.category;
        _weekNumber = slot.weekNumber;
        _cycleNumber = slot.weekNumber <= 5 ? 1 : 2;
        _dayOfWeek = slot.dayOfWeek;
        _assessmentDate = DateGuardrail.todayLagos(now: widget.nowOverride);
        _resetScores();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _showBlockedDateSnackBar(
            'This assessment day has not arrived yet. You can begin this assessment on '
            '${DateGuardrail.formatDayAndDate(slot.scheduledDate, dayLabel: slot.dayOfWeek)}.',
          );
        });
        return;
      }
      final hasMercyUnlock = boundCode != null &&
          widget.store.isMercyUnlockedForSlot(
            slot,
            boundCode,
            now: widget.nowOverride,
          );
      if (DateGuardrail.isPastDate(
            slot.scheduledDate,
            now: widget.nowOverride,
          ) &&
          !hasMercyUnlock) {
        _activeSlot = null;
        _resumedDraftId = null;
        _category = slot.category;
        _weekNumber = slot.weekNumber;
        _cycleNumber = slot.weekNumber <= 5 ? 1 : 2;
        _dayOfWeek = slot.dayOfWeek;
        _assessmentDate = DateGuardrail.todayLagos(now: widget.nowOverride);
        _resetScores();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _showBlockedDateSnackBar(
            'This assessment day has passed and is now locked. Please explain to the Admin/Head to reopen this teacher if you need to complete it.',
          );
        });
        return;
      }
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
      _accumulatedSeconds = 0;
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
    final today = DateGuardrail.todayLagos(now: widget.nowOverride);
    _assessmentDate = today;
    _dayOfWeek = _weekdayName(today.weekday);
    _startedAt = null;
    _accumulatedSeconds = 0;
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
    if (widget.initialWeekFilter != oldWidget.initialWeekFilter ||
        widget.initialStageTypeFilter != oldWidget.initialStageTypeFilter ||
        widget.initialStageDayFilter != oldWidget.initialStageDayFilter ||
        widget.initialOnlyToday != oldWidget.initialOnlyToday) {
      setState(() {
        if (widget.initialOnlyToday != null) {
          _onlyToday = widget.initialOnlyToday!;
        }
        _stageWeekFilter = widget.initialWeekFilter;
        _stageTypeFilter = widget.initialStageTypeFilter;
        _stageDayFilter = widget.initialStageDayFilter;
      });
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

  UserProfile? get _actingOfficer =>
      widget.targetOfficer ?? widget.store.currentUser;

  Future<void> _persistActiveSnapshot() async {
    if (!_sessionStarted || _startedAt == null) return;
    final actingOfficer = _actingOfficer;
    final slotLocUpper = (_activeSlot?.positionLabel ?? '').toUpperCase();
    final isCtrlRoom = _activeSlot?.dutyMode == DutyMode.controlRoom ||
        slotLocUpper.contains('CONTROL');
    final teacherName = _selectedStaff?.name.isNotEmpty == true
        ? _selectedStaff!.name
        : (_staffCodeCtrl.text.trim().isNotEmpty
            ? 'Code ${_staffCodeCtrl.text.trim().toUpperCase()}'
            : 'Teacher');
    await widget.store.saveActiveAssessmentSession({
      'draftId': _resumedDraftId,
      'actingOfficerId': actingOfficer?.id,
      'actingOfficerName': actingOfficer?.fullName ?? '',
      'allocationId': _activeSlot?.id,
      'staffCode': _staffCodeCtrl.text.trim(),
      'staffId': _selectedStaff?.id,
      'teacherName': teacherName,
      'isControlRoom': isCtrlRoom,
      'inAssessScreen': true,
      'classId': _selectedClass?.id,
      'subjectId': _selectedSubject?.id,
      'accumulatedSeconds': _accumulatedSeconds,
      'startedAt': _startedAt!.toIso8601String(),
      'date': _assessmentDate.toIso8601String(),
      'isAbsent': _isAbsent,
      'notes': _notesCtrl.text,
      'photoAttachments': _photoAttachments,
      'stagedExceptions':
          _stagedExceptions.map((e) => e.toLocalJson()).toList(),
      'touchedSubParams': _touchedSubParams.toList(),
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
        final v = (list[j] as num).toDouble();
        _setSubScore(pIdx, j, v, markTouched: (v - 3.0).abs() > 0.01);
      }
    }
  }

  int get _elapsedSeconds {
    final activeSecs = _startedAt == null
        ? 0
        : DateTime.now()
            .toUtc()
            .difference(_startedAt!)
            .inSeconds
            .clamp(0, 86400);
    return (_accumulatedSeconds + activeSecs).clamp(0, 86400);
  }

  String _formatElapsed(int seconds) {
    return DurationFormatter.formatSeconds(seconds);
  }

  String _markKey(int pIdx, int sIdx) => '$pIdx:$sIdx';

  bool _hasUntouchedSubParam(int pIdx) {
    final count = kAssessmentRubric[pIdx].subParameters.length;
    for (var sIdx = 0; sIdx < count; sIdx++) {
      if (!_touchedSubParams.contains(_markKey(pIdx, sIdx))) return true;
    }
    return false;
  }

  void _resetScores() {
    _touchedParams.clear();
    _touchedSubParams.clear();
    _showUntouchedErrors = false;
    _noFlexibleGrouping = false;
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

  void _setSubScore(
    int pIdx,
    int sIdx,
    double value, {
    bool syncText = true,
    bool markTouched = true,
  }) {
    _ensureTimerStarted();
    if (markTouched) {
      _touchedParams.add(pIdx);
      _touchedSubParams.add(_markKey(pIdx, sIdx));
    }
    final safe = DateGuardrail.sanitizeSubScore(value);
    if (pIdx == 8 && safe > 0.0 && _noFlexibleGrouping) {
      _noFlexibleGrouping = false;
    }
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
    if (_sessionStarted && _startedAt != null && !_saving) {
      final draft = _buildSubmission(finalizing: false);
      _resumedDraftId = draft.id;
      unawaited(widget.store.saveOfflineDraft(draft));
      unawaited(_persistActiveSnapshot());
      final slotLocUpper = (_activeSlot?.positionLabel ?? '').toUpperCase();
      final isCtrlRoom = _activeSlot?.dutyMode == DutyMode.controlRoom ||
          slotLocUpper.contains('CONTROL');
      if (isCtrlRoom) {
        final tName = _selectedStaff?.name.isNotEmpty == true
            ? _selectedStaff!.name
            : (_staffCodeCtrl.text.trim().isNotEmpty
                ? 'Code ${_staffCodeCtrl.text.trim().toUpperCase()}'
                : 'Teacher');
        final codeStr = _staffCodeCtrl.text.trim().toUpperCase();
        final label = codeStr.isNotEmpty ? '$tName ($codeStr)' : tName;
        final route = widget.targetOfficer != null
            ? 'jc://admin/assess'
            : 'jc://officer/assess';
        final now = DateTime.now();
        unawaited(DeviceNotificationBridge.scheduleNotification(
          id: 9105,
          title: 'Continue Control Room Assessment',
          body: 'You left an ongoing Control Room assessment for $label. Tap to continue.',
          route: route,
          triggerAt: now.add(const Duration(minutes: 5)),
          tag: 'ctrl_rem_5m',
        ));
        unawaited(DeviceNotificationBridge.scheduleNotification(
          id: 9130,
          title: 'Reminder: Ongoing Assessment',
          body: 'Your Control Room assessment for $label is still unfinished.',
          route: route,
          triggerAt: now.add(const Duration(minutes: 30)),
          tag: 'ctrl_rem_30m',
        ));
        unawaited(DeviceNotificationBridge.scheduleNotification(
          id: 9160,
          title: 'Final Reminder: Ongoing Assessment',
          body: 'Please return and complete your Control Room assessment for $label.',
          route: route,
          triggerAt: now.add(const Duration(hours: 1)),
          tag: 'ctrl_rem_60m',
        ));
      }
    } else if (!_sessionStarted || _saving) {
      unawaited(DeviceNotificationBridge.cancelScheduledNotification(9105));
      unawaited(DeviceNotificationBridge.cancelScheduledNotification(9130));
      unawaited(DeviceNotificationBridge.cancelScheduledNotification(9160));
    }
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
    final actingOfficer = _actingOfficer;
    final staff = _selectedStaff;
    final nowUtc = DateTime.now().toUtc();
    final started = _startedAt ?? nowUtc;
    final completed = finalizing ? nowUtc : null;
    final durSecs = _elapsedSeconds;

    final teacherName = (staff?.name ?? '').trim().toUpperCase();
    final staffCode = _staffCodeCtrl.text.trim().isNotEmpty
        ? _staffCodeCtrl.text.trim().toUpperCase()
        : (staff?.staffCode.trim().toUpperCase() ?? '');
    final rawDept = staff != null &&
            staff.staffGroup.trim().isNotEmpty &&
            staff.staffGroup.trim().toLowerCase() != 'general'
        ? staff.staffGroup.trim().toUpperCase()
        : (staff != null && staff.department.trim().isNotEmpty
            ? staff.department.trim().toUpperCase()
            : (_activeSlot?.department.trim().isNotEmpty == true
                ? _activeSlot!.department.trim().toUpperCase()
                : (_selectedSubject?.disciplineGroup.trim().isNotEmpty == true
                    ? _selectedSubject!.disciplineGroup.trim().toUpperCase()
                    : '')));
    final canonDept = ScoringEngine.canonicalAcademicDepartment(
      rawDept,
      category: _category,
    );
    final dept = canonDept.isNotEmpty ? canonDept : rawDept;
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
      officerId: actingOfficer?.id ?? '',
      officerName: actingOfficer?.fullName ?? '',
      allocationId: _activeSlot?.id,
      category: _category,
      weekNumber: _weekNumber,
      cycleNumber: _cycleNumber,
      dayOfWeek: _dayOfWeek,
      date: _assessmentDate,
      isAbsent: _isAbsent,
      subScores: _scores,
      notes: () {
        final rawNotes = _notesCtrl.text.trim();
        if (widget.targetOfficer == null) return rawNotes;
        const headTag = 'Assessed by Head';
        if (rawNotes.toLowerCase().contains('assessed by head')) {
          return rawNotes;
        }
        return rawNotes.isEmpty ? headTag : '$headTag • $rawNotes';
      }(),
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
    final today = DateGuardrail.todayLagos(now: widget.nowOverride);
    final todayStr = DateGuardrail.formatYmd(today);
    final dayName = _weekdayName(today.weekday);
    final allMySlots = store
        .allocationsForOfficer(_actingOfficer)
        .where((s) => store.isWeekVisibleToCurrentUser(s.weekNumber))
        .toList();
    final todaySlots = allMySlots
        .where((s) => DateGuardrail.dateOnly(s.scheduledDate) == today)
        .toList();

    // Only show weeks Admin has enabled for officers (Admin always sees all).
    final availableWeeks = <int>{};
    if (store.isAdmin) {
      availableWeeks.addAll(const [1, 2, 3, 4, 5, 6, 7, 8, 9]);
    } else {
      for (var w = 1; w <= store.config.totalWeeks.clamp(1, 14); w++) {
        if (store.isWeekVisibleToCurrentUser(w)) availableWeeks.add(w);
      }
    }
    for (final s in allMySlots) {
      if (s.weekNumber >= 1 && store.isWeekVisibleToCurrentUser(s.weekNumber)) {
        availableWeeks.add(s.weekNumber);
      }
    }
    final weekOptions = availableWeeks.toList()..sort();

    final weekSlots = _stageWeekFilter != null
        ? allMySlots.where((s) => s.weekNumber == _stageWeekFilter).toList()
        : const <AllocationSlot>[];

    String slotTypeOf(AllocationSlot s) {
      final d = s.dayOfWeek.trim().toLowerCase();
      if (s.category == AssessmentCategory.nightSchool || d == 'night') {
        return 'night';
      }
      if (s.category == AssessmentCategory.saturdaySchool ||
          d.contains('sat') ||
          d.contains('sun')) {
        return 'saturday';
      }
      return 'weekdays';
    }

    final availableTypes = <String>[
      for (final t in const ['weekdays', 'night', 'saturday'])
        if (weekSlots.any((s) => slotTypeOf(s) == t)) t,
    ];
    final typeChoices = availableTypes.isNotEmpty
        ? availableTypes
        : const ['weekdays', 'night', 'saturday'];

    final allocatedDaysForType = <({String ymd, String label, DateTime date})>[];
    if (!_onlyToday &&
        _stageWeekFilter != null &&
        (_stageTypeFilter == 'weekdays' || _stageTypeFilter == 'night')) {
      final seenYmd = <String>{};
      final matchingTypeSlots = weekSlots
          .where((s) => slotTypeOf(s) == _stageTypeFilter)
          .toList()
        ..sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));
      for (final s in matchingTypeSlots) {
        final ymd = DateGuardrail.formatYmd(s.scheduledDate);
        if (seenYmd.add(ymd)) {
          allocatedDaysForType.add((
            ymd: ymd,
            label: _shortDayDateLabel(s.scheduledDate),
            date: s.scheduledDate,
          ));
        }
      }
    }

    final slots = (_onlyToday
            ? todaySlots
            : allMySlots.where((s) {
                if (_stageWeekFilter != null &&
                    s.weekNumber != _stageWeekFilter) {
                  return false;
                }
                if (_stageTypeFilter != null &&
                    slotTypeOf(s) != _stageTypeFilter) {
                  return false;
                }
                if ((_stageTypeFilter == 'weekdays' ||
                        _stageTypeFilter == 'night') &&
                    _stageDayFilter != null &&
                    DateGuardrail.formatYmd(s.scheduledDate) !=
                        _stageDayFilter) {
                  return false;
                }
                return true;
              }))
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
                  Icon(
                    Icons.assignment_ind_rounded,
                    color: GlassPalette.accentInk(context, GlassPalette.cyan),
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$dayName • $todayStr',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        Text(
                          'Active Week ${store.effectiveCurrentWeek} • ${allMySlots.length} Assigned Assessments',
                          style: TextStyle(
                            fontSize: 12,
                            color: GlassPalette.inkSecondary(context),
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
                          _stageTypeFilter = null;
                          _stageDayFilter = null;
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
                          _stageTypeFilter = null;
                          _stageDayFilter = null;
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
                            _stageTypeFilter = null;
                            _stageDayFilter = null;
                          }),
                        ),
                      );
                    }),
                  ],
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: (_onlyToday || _stageWeekFilter == null)
                    ? const SizedBox.shrink()
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: GlassPill(
                                    label: 'All Types',
                                    color: GlassPalette.amber,
                                    selected: _stageTypeFilter == null,
                                    fontSize: 11,
                                    onTap: () => setState(() {
                                      _stageTypeFilter = null;
                                      _stageDayFilter = null;
                                    }),
                                  ),
                                ),
                                ...typeChoices.map((t) {
                                  final label = switch (t) {
                                    'night' => 'Night',
                                    'saturday' => 'Saturday',
                                    _ => 'Weekdays',
                                  };
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: GlassPill(
                                      label: label,
                                      color: GlassPalette.amber,
                                      selected: _stageTypeFilter == t,
                                      fontSize: 11,
                                      onTap: () => setState(() {
                                        _stageTypeFilter = t;
                                        _stageDayFilter = null;
                                      }),
                                    ),
                                  );
                                }),
                              ],
                            ),
                          ),
                          if ((_stageTypeFilter == 'weekdays' ||
                                  _stageTypeFilter == 'night') &&
                              allocatedDaysForType.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: GlassPill(
                                      label: 'All Days',
                                      color: GlassPalette.emerald,
                                      selected: _stageDayFilter == null,
                                      fontSize: 11,
                                      onTap: () => setState(
                                        () => _stageDayFilter = null,
                                      ),
                                    ),
                                  ),
                                  ...allocatedDaysForType.map(
                                    (d) => Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: GlassPill(
                                        label: d.label,
                                        color: GlassPalette.emerald,
                                        selected: _stageDayFilter == d.ymd,
                                        fontSize: 11,
                                        onTap: () => setState(
                                          () => _stageDayFilter = d.ymd,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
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
                Row(
                  children: [
                    Icon(
                      Icons.event_busy_rounded,
                      color: GlassPalette.inkMuted(context),
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'No Allocations For Filter',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  allMySlots.isEmpty
                      ? 'Assessments are strictly enabled only for allocations assigned by Admin.'
                      : 'Switch to "All Weeks" to view your assigned allocations across all weeks.',
                  style: TextStyle(
                    fontSize: 12,
                    color: GlassPalette.inkMuted(context),
                  ),
                ),
              ],
            ),
          )
        else
          ...slots.map((slot) {
            final accent = GlassPalette.accentForCategory(slot.category);
            final accentInk = GlassPalette.accentInk(context, accent);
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
                              color: accentInk,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Wk ${slot.weekNumber} • ${slot.dayOfWeek} ($slotDateStr)',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: GlassPalette.inkPrimary(context),
                                    ),
                                  ),
                                  Text(
                                    '${slot.category.shortLabel} • ${slot.positionLabel} • ${slot.department}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: accentInk,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassPill(
                        label: '${slot.staffCodes.where((c) => c.trim().toUpperCase() != 'CBT' && !slot.positionLabel.trim().toUpperCase().contains('CBT') && !slot.department.trim().toUpperCase().contains('CBT')).length} Assigned',
                        color: accent,
                        fontSize: 10.5,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...(List<String>.from(slot.staffCodes)
                        ..sort(compareStaffCodesNaturally))
                      .map((code) {
                    final staff = _matchStaff(code: code);
                    final status = store.statusForAllocationCode(
                      slot,
                      code,
                      now: widget.nowOverride,
                    );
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
                        stColor = GlassPalette.inkMuted(context);
                        stLabel = 'Future';
                      case CodeAssessmentStatus.missedPast:
                        stColor = GlassPalette.rose;
                        stLabel = 'Missed (Locked)';
                      case CodeAssessmentStatus.unlockedMercy:
                        stColor = GlassPalette.cyan;
                        stLabel = 'Unlocked (2-Day Mercy)';
                      case CodeAssessmentStatus.pending:
                        stColor = accent;
                        stLabel = 'Start Assessment';
                    }

                    final isCbt = code.trim().toUpperCase() == 'CBT' ||
                        slot.positionLabel.trim().toUpperCase().contains('CBT') ||
                        slot.department.trim().toUpperCase().contains('CBT') ||
                        (staff?.department.trim().toUpperCase().contains('CBT') ??
                            false);
                    if (isCbt) {
                      return const SizedBox.shrink();
                    }

                    final stInk = status == CodeAssessmentStatus.lockedFuture
                        ? stColor
                        : GlassPalette.accentInk(context, stColor);

                    final isCompletedOrQueued =
                        status == CodeAssessmentStatus.completed ||
                            (status == CodeAssessmentStatus.draftOffline &&
                                existingManualDraft == null);

                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: GlassPalette.subtleTileBg(context),
                        border: Border.all(
                          color: stColor.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: ListTile(
                          dense: true,
                        onTap: isCompletedOrQueued
                            ? null
                            : () {
                                if (status ==
                                        CodeAssessmentStatus.lockedFuture ||
                                    DateGuardrail.isFutureDate(
                                      slot.scheduledDate,
                                      now: widget.nowOverride,
                                    )) {
                                  _showBlockedDateSnackBar(
                                    'This assessment day has not arrived yet. You can begin this assessment on '
                                    '${DateGuardrail.formatDayAndDate(slot.scheduledDate, dayLabel: slot.dayOfWeek)}.',
                                  );
                                  return;
                                }
                                if (status == CodeAssessmentStatus.missedPast ||
                                    (DateGuardrail.isPastDate(
                                          slot.scheduledDate,
                                          now: widget.nowOverride,
                                        ) &&
                                        status !=
                                            CodeAssessmentStatus
                                                .unlockedMercy)) {
                                  _showBlockedDateSnackBar(
                                    'This assessment day has passed and is now locked. Please explain to the Admin/Head to reopen this teacher if you need to complete it.',
                                  );
                                  return;
                                }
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
                              color: stInk,
                            ),
                          ),
                        ),
                        title: Text(
                          displayName,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: GlassPalette.inkPrimary(context),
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
                                style: TextStyle(
                                  fontSize: 11,
                                  color: GlassPalette.inkMuted(context),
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
          final v = e.value[j];
          _setSubScore(e.key, j, v, markTouched: (v - 3.0).abs() > 0.01);
        }
      }
      _sessionStarted = true;
      _startTicker();
      _persistActiveSnapshot();
    });
  }

  String _shortDayDateLabel(DateTime dt) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${days[dt.weekday - 1]} (${dt.day} ${months[dt.month - 1]})';
  }

  void _showBlockedDateSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _promptStartAllocation(
    AllocationSlot slot,
    String code,
    StaffMember? staff,
  ) async {
    if (DateGuardrail.isFutureDate(
      slot.scheduledDate,
      now: widget.nowOverride,
    )) {
      _showBlockedDateSnackBar(
        'This assessment day has not arrived yet. You can begin this assessment on '
        '${DateGuardrail.formatDayAndDate(slot.scheduledDate, dayLabel: slot.dayOfWeek)}.',
      );
      return;
    }
    if (DateGuardrail.isPastDate(
          slot.scheduledDate,
          now: widget.nowOverride,
        ) &&
        !widget.store.isMercyUnlockedForSlot(
          slot,
          code,
          now: widget.nowOverride,
        )) {
      _showBlockedDateSnackBar(
        'This assessment day has passed and is now locked. Please explain to the Admin/Head to reopen this teacher if you need to complete it.',
      );
      return;
    }
    final teacherLabel = staff != null ? '${staff.name} ($code)' : 'Code $code';
    final isCtrl = slot.dutyMode == DutyMode.controlRoom ||
        slot.positionLabel.toUpperCase().contains('CONTROL');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GlassPalette.surfaceDialog(ctx),
        title: Text(
          'Start Assessment',
          style: TextStyle(
            color: GlassPalette.inkPrimary(ctx),
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          'Teacher: $teacherLabel\n'
          'Mode: ${isCtrl ? 'Control Room (No Time Limit)' : 'Class Assessment (15–40 min)'}\n'
          'Department: ${slot.department}\n\n'
          'Timer starts immediately upon confirmation.',
          style: TextStyle(
            color: GlassPalette.inkSecondary(ctx),
            height: 1.4,
          ),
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
      _accumulatedSeconds = 0;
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
    final totalSubParams = kAssessmentRubric.fold<int>(
      0,
      (sum, p) => sum + p.subParameters.length,
    );
    final filledSubParams = _touchedSubParams.length.clamp(0, totalSubParams);

    final secs = _elapsedSeconds;
    final timerColor = secs >= 15 * 60 && secs <= 40 * 60
        ? GlassPalette.emerald
        : (secs > 40 * 60 ? GlassPalette.amber : GlassPalette.cyan);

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
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                          Text(
                            (_activeSlot?.dutyMode == DutyMode.controlRoom ||
                                    (_activeSlot?.positionLabel
                                            .toUpperCase()
                                            .contains('CONTROL') ??
                                        false))
                                ? 'Control Room: No Time Limit • Stops on Submit'
                                : 'Class Standard: 15m min – 40m max • Stops on Submit',
                            style: TextStyle(
                              fontSize: 11,
                              color: GlassPalette.inkSecondary(context),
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
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        Text(
                          '$_dayOfWeek ($dateStr)',
                          style: TextStyle(
                            fontSize: 12,
                            color: GlassPalette.inkSecondary(context),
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
                        color: GlassPalette.subtleTileBg(context),
                        border: Border.all(
                          color: GlassPalette.subtleTileBorder(context),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.person_outline_rounded,
                            color: GlassPalette.accentInk(context, accent),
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
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: GlassPalette.inkPrimary(context),
                                  ),
                                ),
                                if (_selectedStaff != null) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    _selectedStaff!.effectiveDepartment(),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: GlassPalette.inkSecondary(context),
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
                        Text(
                          'Mark Teacher ABSENT',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: GlassPalette.inkSecondary(context),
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
                      Row(
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            color: GlassPalette.accentInk(
                              context,
                              GlassPalette.rose,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Teacher Marked Absent',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: GlassPalette.inkPrimary(context),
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
                    Text(
                      '10 PARAMETERS (0.0 – 4.0)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: GlassPalette.inkMuted(context),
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
                  final bandColor = GlassPalette.accentInk(
                    context,
                    GlassPalette.colorForBand(band),
                  );
                  final isUntouchedError =
                      _showUntouchedErrors && _hasUntouchedSubParam(pIndex);

                  return KeyedSubtree(
                    key: _paramKeys[pIndex],
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: isUntouchedError
                          ? BoxDecoration(
                              borderRadius: BorderRadius.circular(25),
                              border: Border.all(
                                color: GlassPalette.rose,
                                width: 2.4,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: GlassPalette.rose.withValues(alpha: 0.25),
                                  blurRadius: 12,
                                ),
                              ],
                            )
                          : null,
                      child: GlassCard(
                        tintColor: isUntouchedError
                            ? GlassPalette.rose
                            : (isOpen ? accent : null),
                        tintAlpha: isUntouchedError
                            ? 0.14
                            : (isOpen ? 0.11 : 0.07),
                        borderColor: isUntouchedError
                            ? GlassPalette.rose
                            : (isOpen
                                ? accent.withValues(alpha: 0.40)
                                : GlassPalette.subtleTileBorder(context)),
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          children: [
                            InkWell(
                              onTap: () {
                                setState(() {
                                  _touchedParams.add(pIndex);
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
                                      color: (isUntouchedError
                                              ? GlassPalette.rose
                                              : bandColor)
                                          .withValues(alpha: 0.22),
                                      border: Border.all(
                                        color: isUntouchedError
                                            ? GlassPalette.rose
                                            : bandColor.withValues(alpha: 0.50),
                                        width: isUntouchedError ? 2.2 : 1.0,
                                      ),
                                    ),
                                    child: Center(
                                      child: Text(
                                        '${param.number}',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                          color: isUntouchedError
                                              ? GlassPalette.accentInk(
                                                  context,
                                                  GlassPalette.rose,
                                                )
                                              : bandColor,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          param.title,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color:
                                                GlassPalette.inkPrimary(context),
                                          ),
                                        ),
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                'Weight: ${param.unitWeight} • ${band.label}',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: GlassPalette.inkMuted(
                                                      context),
                                                ),
                                              ),
                                            ),
                                            if (isUntouchedError) ...[
                                              const SizedBox(width: 6),
                                              Text(
                                                '• Grade Parameter',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                  color: GlassPalette.accentInk(
                                                    context,
                                                    GlassPalette.rose,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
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
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: GlassPalette.inkMuted(context),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                isOpen
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                color: GlassPalette.inkMuted(context),
                              ),
                            ],
                          ),
                        ),
                        if (isOpen) ...[
                          Divider(
                            height: 22,
                            color: GlassPalette.dividerColor(context),
                          ),
                          if (pIndex == 8)
                            Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                color: (_noFlexibleGrouping
                                        ? GlassPalette.amber
                                        : GlassPalette.cyan)
                                    .withValues(alpha: 0.12),
                                border: Border.all(
                                  color: (_noFlexibleGrouping
                                          ? GlassPalette.amber
                                          : GlassPalette.cyan)
                                      .withValues(alpha: 0.38),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'No Flexible Grouping',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: GlassPalette.inkPrimary(
                                                context),
                                          ),
                                        ),
                                        Text(
                                          'Turn on to set all Flexible Grouping items to 0',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: GlassPalette.inkSecondary(
                                                context),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Switch.adaptive(
                                    value: _noFlexibleGrouping,
                                    activeTrackColor: GlassPalette.amber,
                                    onChanged: (val) {
                                      setState(() {
                                        _noFlexibleGrouping = val;
                                        if (val) {
                                          final count = kAssessmentRubric[8]
                                              .subParameters
                                              .length;
                                          for (var i = 0; i < count; i++) {
                                            _setSubScore(8, i, 0.0);
                                          }
                                        }
                                      });
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ...List.generate(param.subParameters.length, (sIdx) {
                            final subParam = param.subParameters[sIdx];
                            final val = subList[sIdx];
                            final subBand = RatingBandX.fromSubScore(val);
                            final subColor = GlassPalette.colorForBand(subBand);
                            final key = _markKey(pIndex, sIdx);
                            final ctrl = _markControllers[key]!;
                            final errText = _markErrors[key];
                            final subUntouchedErr = _showUntouchedErrors &&
                                !_touchedSubParams.contains(key);

                            return Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              padding: subUntouchedErr
                                  ? const EdgeInsets.all(8)
                                  : EdgeInsets.zero,
                              decoration: subUntouchedErr
                                  ? BoxDecoration(
                                      borderRadius: BorderRadius.circular(12),
                                      color: GlassPalette.rose
                                          .withValues(alpha: 0.08),
                                      border: Border.all(
                                        color: GlassPalette.rose,
                                        width: 1.4,
                                      ),
                                    )
                                  : null,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (subUntouchedErr)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Text(
                                        'Untouched — slide or tap a score',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: GlassPalette.accentInk(
                                            context,
                                            GlassPalette.rose,
                                          ),
                                        ),
                                      ),
                                    ),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${sIdx + 1}. ${subParam.title}',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: GlassPalette.inkSecondary(
                                              context,
                                            ),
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
                                                ? GlassPalette.accentInk(
                                                    context,
                                                    GlassPalette.rose,
                                                  )
                                                : GlassPalette.accentInk(
                                                    context,
                                                    subColor,
                                                  ),
                                          ),
                                          decoration: InputDecoration(
                                            isDense: true,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 6,
                                            ),
                                            filled: true,
                                            fillColor:
                                                GlassPalette.subtleTileBg(
                                              context,
                                            ),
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
                                onTap: () => setState(() {
                                  _touchedParams.add(pIndex + 1);
                                  _expandedParam = pIndex + 1;
                                }),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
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
                    final stagedList = await ExceptionReportSheet.open(
                      context,
                      store: store,
                      weekNumber: _weekNumber,
                      incidentDate: _assessmentDate,
                      staff: _selectedStaff,
                      staffCode: _staffCodeCtrl.text.trim(),
                      selectedClass: _selectedClass,
                      selectedSubject: _selectedSubject,
                      category: _category,
                      alreadyStagedCount: _stagedExceptions.length,
                    );
                    if (stagedList.isEmpty || !mounted) return;
                    setState(() => _stagedExceptions.addAll(stagedList));
                    _persistActiveSnapshot();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Saved ${stagedList.length} exception${stagedList.length == 1 ? '' : 's'} on device (${_stagedExceptions.length} total). All will send automatically when you submit this assessment.',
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
                        child: Icon(
                          Icons.camera_enhance_rounded,
                          color: GlassPalette.accentInk(
                            context,
                            GlassPalette.rose,
                          ),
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
                                  : 'Compliance Exceptions (${_stagedExceptions.length} Staged)',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.inkPrimary(context),
                              ),
                            ),
                            Text(
                              _stagedExceptions.isEmpty
                                  ? 'Add 1 or multiple exceptions • Auto-Fill + Camera'
                                  : 'Tap to add another exception • All send on Submit',
                              style: TextStyle(
                                fontSize: 11,
                                color: GlassPalette.inkSecondary(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        _stagedExceptions.isEmpty
                            ? Icons.chevron_right_rounded
                            : Icons.add_circle_outline_rounded,
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.rose,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_stagedExceptions.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ...List.generate(_stagedExceptions.length, (idx) {
                    final ex = _stagedExceptions[idx];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: GlassCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        borderRadius: 16,
                        tintColor: GlassPalette.rose,
                        tintAlpha: 0.06,
                        child: Row(
                          children: [
                            Container(
                              width: 24,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color:
                                    GlassPalette.rose.withValues(alpha: 0.16),
                              ),
                              child: Text(
                                '${idx + 1}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                  color: GlassPalette.accentInk(
                                    context,
                                    GlassPalette.rose,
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
                                    ex.category,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.2,
                                      fontWeight: FontWeight.w800,
                                      color: GlassPalette.inkPrimary(context),
                                    ),
                                  ),
                                  Text(
                                    ex.exceptionText.isNotEmpty
                                        ? ex.exceptionText
                                        : ex.exception,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: GlassPalette.inkSecondary(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (ex.pendingMedia.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              GlassPill(
                                label: '${ex.pendingMedia.length} media',
                                color: GlassPalette.cyan,
                                fontSize: 9.8,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                              ),
                            ],
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Remove exception',
                              onPressed: () {
                                setState(() => _stagedExceptions.removeAt(idx));
                                _persistActiveSnapshot();
                              },
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 17,
                                color: GlassPalette.rose,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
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
                          'Filled',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: GlassPalette.inkSecondary(context),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '$filledSubParams / $totalSubParams',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: filledSubParams == totalSubParams
                                ? GlassPalette.accentInk(
                                    context,
                                    GlassPalette.emerald,
                                  )
                                : GlassPalette.inkPrimary(context),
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
                  onTap: (!_saving && !hasMarkErrors) ? _saveManualDraft : null,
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
                  onPressed: _saving ? null : _submit,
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
        backgroundColor: GlassPalette.surfaceDialog(ctx),
        title: Text(
          'Reset All Scores?',
          style: TextStyle(
            color: GlassPalette.inkPrimary(ctx),
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          'Are you sure you want to reset all parameter scores back to 3.0? '
          'Your assessment timer will continue running.',
          style: TextStyle(
            color: GlassPalette.inkSecondary(ctx),
            height: 1.4,
          ),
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
    final classes = List<SchoolClass>.from(widget.store.classes)
      ..sort(DailySheetService.compareClassesChronologically);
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
              tintColor: GlassPalette.surfaceDialog(ctx),
              tintAlpha: 0.96,
              child: Column(
                children: [
                  Text(
                    'Select Class',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(ctx),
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
                            style: TextStyle(
                              color: GlassPalette.inkPrimary(ctx),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            '${cls.level} • ${cls.section}',
                            style: TextStyle(
                              color: GlassPalette.inkMuted(ctx),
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
    final all = List<SchoolSubject>.from(widget.store.subjects)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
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
              tintColor: GlassPalette.surfaceDialog(ctx),
              tintAlpha: 0.96,
              child: Column(
                children: [
                  Text(
                    'Select Subject',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(ctx),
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
                            style: TextStyle(
                              color: GlassPalette.inkPrimary(ctx),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            subj.disciplineGroup,
                            style: TextStyle(
                              color: GlassPalette.inkMuted(ctx),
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

  /// Type 2 Manual Draft: pauses timer at current elapsed seconds, does NOT
  /// auto-submit when online, and does NOT download Excel. Officer resumes via
  /// History -> Continue Session.
  Future<void> _saveManualDraft() async {
    if (_selectedStaff == null && _staffCodeCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a teacher before saving a draft.'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final draft = _buildSubmission(finalizing: false);
      await widget.store.saveOfflineDraft(draft);
      await widget.store.saveActiveAssessmentSession(null);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Successful: Draft saved for ${draft.matchedTeacherName}. Timer paused at ${_formatElapsed(draft.durationSeconds)}.',
            ),
          ),
        );
        _ticker?.cancel();
        setState(() {
          _sessionStarted = false;
          _activeSlot = null;
          _resumedDraftId = null;
          _startedAt = null;
          _accumulatedSeconds = 0;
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
    if (_selectedStaff == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: GlassPalette.rose,
          content: Text('Please select a teacher before submitting.'),
        ),
      );
      return;
    }
    if (!_isAbsent) {
      if (_selectedClass == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: GlassPalette.rose,
            content: Text('Please select a class before submitting.'),
          ),
        );
        return;
      }
      if (_selectedSubject == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: GlassPalette.rose,
            content: Text('Please select a subject before submitting.'),
          ),
        );
        return;
      }
      if (_markErrors.values.any((e) => e != null)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: GlassPalette.rose,
            content: Text('Please fix the invalid score before submitting.'),
          ),
        );
        return;
      }
      final untouchedParams = <int>[
        for (var i = 0; i < kAssessmentRubric.length; i++)
          if (_hasUntouchedSubParam(i)) i,
      ];
      if (untouchedParams.isNotEmpty) {
        final first = untouchedParams.first;
        final missedNames =
            untouchedParams.map((i) => kAssessmentRubric[i].title).join(', ');
        setState(() {
          _showUntouchedErrors = true;
          _expandedParam = first;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final ctx = _paramKeys[first].currentContext;
          if (ctx != null) {
            Scrollable.ensureVisible(
              ctx,
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              alignment: 0.12,
            );
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: GlassPalette.rose,
            content: Text(
              'Please complete: $missedNames',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
        return;
      }
    }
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
            content: Text(
              syncedLive
                  ? 'Successful: Submitted ${sub.matchedTeacherName} (${sub.formattedDuration})'
                  : 'Successful: Queued ${sub.matchedTeacherName} offline (${sub.formattedDuration}). Auto-uploads when online.',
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
          _expandedParam = -1;
          _touchedParams.clear();
          _showUntouchedErrors = false;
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
    final accentInk = GlassPalette.accentInk(context, accent);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: GlassPalette.subtleTileBg(context),
          border: Border.all(
            color: hasValue
                ? accentInk.withValues(alpha: 0.5)
                : GlassPalette.subtleTileBorder(context),
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: hasValue ? accentInk : GlassPalette.inkMuted(context),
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
                      color: hasValue
                          ? GlassPalette.inkPrimary(context)
                          : GlassPalette.inkMuted(context),
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: GlassPalette.inkMuted(context),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              color: hasValue ? accentInk : GlassPalette.inkMuted(context),
            ),
          ],
        ),
      ),
    );
  }
}
