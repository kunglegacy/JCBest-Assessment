import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
import '../services/scoring_engine.dart';
import '../services/teacher_identity_matcher.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';
import 'admin_teachers_screen.dart';

enum _ReviewFilter { all, pending, savedLater }

/// Admin Panel -> Review:
/// Resolves assessments entered manually under "Other Teacher" columns in
/// uploaded officer Excel sheets without blocking uploads.
class AdminReviewScreen extends StatefulWidget {
  const AdminReviewScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AdminReviewScreen> createState() => _AdminReviewScreenState();
}

class _AdminReviewScreenState extends State<AdminReviewScreen> {
  final _searchCtrl = TextEditingController();
  _ReviewFilter _filter = _ReviewFilter.all;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final allReviews = store.pendingReviewSubmissions;
    final pendingCount =
        allReviews.where((r) => !r.isSavedForLaterReview).length;
    final savedLaterCount =
        allReviews.where((r) => r.isSavedForLaterReview).length;

    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = allReviews.where((r) {
      if (_filter == _ReviewFilter.pending && r.isSavedForLaterReview) {
        return false;
      }
      if (_filter == _ReviewFilter.savedLater && !r.isSavedForLaterReview) {
        return false;
      }
      if (q.isEmpty) return true;
      return r.enteredTeacherName.toLowerCase().contains(q) ||
          r.officerName.toLowerCase().contains(q) ||
          r.classRoom.toLowerCase().contains(q) ||
          r.subject.toLowerCase().contains(q) ||
          r.dayOfWeek.toLowerCase().contains(q) ||
          'week ${r.weekNumber}'.contains(q);
    }).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        GlassCard(
          tintColor: GlassPalette.violet,
          tintAlpha: 0.11,
          borderColor: GlassPalette.violet.withValues(alpha: 0.34),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Manual Teacher Review',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Verify manually typed teachers from uploaded Excel sheets: link to a matched staff record, add a new teacher, replace a name in a code, save for later, or delete.',
                          style: TextStyle(
                            fontSize: 12,
                            color: GlassPalette.inkSecondary(context),
                            height: 1.35,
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
                  GlassPill(
                    label: 'All (${allReviews.length})',
                    color: GlassPalette.cyan,
                    selected: _filter == _ReviewFilter.all,
                    onTap: () => setState(() => _filter = _ReviewFilter.all),
                  ),
                  GlassPill(
                    label: 'Pending ($pendingCount)',
                    color: GlassPalette.violet,
                    selected: _filter == _ReviewFilter.pending,
                    onTap: () => setState(() => _filter = _ReviewFilter.pending),
                  ),
                  GlassPill(
                    label: 'Saved for Later ($savedLaterCount)',
                    color: GlassPalette.amber,
                    selected: _filter == _ReviewFilter.savedLater,
                    onTap: () =>
                        setState(() => _filter = _ReviewFilter.savedLater),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GlassTextField(
                controller: _searchCtrl,
                hint: 'Search manual teacher, officer, subject, or day...',
                prefixIcon: Icons.search_rounded,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (filtered.isEmpty)
          GlassCard(
            child: Row(
              children: [
                Icon(
                  Icons.verified_rounded,
                  color: GlassPalette.accentInk(context, GlassPalette.emerald),
                  size: 24,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    allReviews.isEmpty
                        ? 'All caught up — no manual teacher assessments await review.'
                        : 'No review items match the active filter or search.',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: GlassPalette.inkSecondary(context),
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          ...filtered.map(
            (review) => _ReviewItemCard(
              key: ValueKey(review.id),
              review: review,
              store: store,
            ),
          ),
      ],
    );
  }
}

class _ReviewItemCard extends StatefulWidget {
  const _ReviewItemCard({
    super.key,
    required this.review,
    required this.store,
  });

  final AssessmentSubmission review;
  final AppraisalStore store;

  @override
  State<_ReviewItemCard> createState() => _ReviewItemCardState();
}

class _ReviewItemCardState extends State<_ReviewItemCard> {
  String? _selectedStaffId;
  bool _showScoreBreakdown = false;
  bool _busy = false;

  StaffMember? _findStaffById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final s in widget.store.staffRegistry) {
      if (s.id == id) return s;
    }
    return null;
  }

  Future<void> _linkToStaff(StaffMember staff) async {
    final r = widget.review;
    final confirmed = await showGlassConfirmDialog(
      context,
      title: 'Link Assessment to Teacher?',
      message:
          'Link "${r.enteredTeacherName}" (Week ${r.weekNumber} • ${r.dayOfWeek}, assessed by ${r.officerName}) to:\n\n'
          '${staff.name} (Code ${staff.staffCode} • ${staff.effectiveDepartment()})\n\n'
          'This saves the assessment permanently under ${staff.name} for ${r.officerName}.',
      confirmLabel: 'Confirm & Link',
      confirmColor: GlassPalette.emerald,
      icon: Icons.link_rounded,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.store.resolveManualReviewWithStaff(review: r, staff: staff);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Linked "${r.enteredTeacherName}" to ${staff.name} (${staff.staffCode}).',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to link teacher: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addTeacherAndLink() async {
    final r = widget.review;
    final confirmed = await showGlassConfirmDialog(
      context,
      title: 'Add New Teacher to Staff?',
      message:
          'Open the Add Teacher form pre-filled with "${r.enteredTeacherName}" (you can edit spelling, code, and department before saving) and automatically link this Week ${r.weekNumber} (${r.dayOfWeek}) assessment?',
      confirmLabel: 'Open Staff Form',
      confirmColor: GlassPalette.cyan,
      icon: Icons.person_add_alt_1_rounded,
    );
    if (!confirmed || !mounted) return;

    final savedStaff = await AdminTeachersScreen.openStaffEditor(
      context,
      store: widget.store,
      initialName: r.enteredTeacherName,
    );
    if (savedStaff == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.store.resolveManualReviewWithStaff(
        review: r,
        staff: savedStaff,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Added ${savedStaff.name} (${savedStaff.staffCode}) and saved assessment.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to link new teacher: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _replaceTeacherInCode() async {
    final r = widget.review;
    final allStaff = List<StaffMember>.from(widget.store.staffRegistry)
      ..sort(
        (a, b) => compareStaffCodesNaturally(a.staffCode, b.staffCode),
      );
    if (allStaff.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No existing staff codes available to replace.')),
      );
      return;
    }

    var selectedTarget = _findStaffById(_selectedStaffId) ?? allStaff.first;
    final searchCtrl = TextEditingController();
    final replacementNameCtrl = TextEditingController(
      text: r.enteredTeacherName,
    );

    final confirmedPair = await showDialog<({StaffMember target, String newName})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final q = searchCtrl.text.trim().toLowerCase();
          final matches = allStaff.where((s) {
            if (q.isEmpty) return true;
            return s.staffCode.toLowerCase().contains(q) ||
                s.name.toLowerCase().contains(q) ||
                s.staffGroup.toLowerCase().contains(q);
          }).toList();
          return AlertDialog(
            backgroundColor: GlassPalette.surfaceDialog(ctx),
            title: Text(
              'Replace Teacher in a Code',
              style: TextStyle(
                color: GlassPalette.inkPrimary(ctx),
                fontWeight: FontWeight.w800,
              ),
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Select the existing staff code to update, confirm or edit the new teacher name, then confirm replacement:',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: GlassPalette.inkSecondary(ctx),
                      ),
                    ),
                    const SizedBox(height: 10),
                    GlassTextField(
                      controller: replacementNameCtrl,
                      hint: 'New Teacher Name',
                      prefixIcon: Icons.edit_rounded,
                    ),
                    const SizedBox(height: 10),
                    GlassTextField(
                      controller: searchCtrl,
                      hint: 'Filter codes or names...',
                      prefixIcon: Icons.search_rounded,
                      onChanged: (_) => setDlgState(() {}),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 210,
                      child: ListView.builder(
                        itemCount: matches.length,
                        itemBuilder: (_, i) {
                          final s = matches[i];
                          final isSelected = selectedTarget.id == s.id;
                          return ListTile(
                            dense: true,
                            selected: isSelected,
                            selectedTileColor:
                                GlassPalette.cyan.withValues(alpha: 0.16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            leading: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6),
                                color: GlassPalette.cyan.withValues(alpha: 0.18),
                              ),
                              child: Text(
                                s.staffCode,
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 11.5,
                                  color: GlassPalette.accentInk(
                                    ctx,
                                    GlassPalette.cyan,
                                  ),
                                ),
                              ),
                            ),
                            title: Text(
                              s.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: GlassPalette.inkPrimary(ctx),
                              ),
                            ),
                            subtitle: Text(
                              s.effectiveDepartment(),
                              style: TextStyle(
                                fontSize: 11,
                                color: GlassPalette.inkSecondary(ctx),
                              ),
                            ),
                            trailing: isSelected
                                ? const Icon(
                                    Icons.check_circle_rounded,
                                    color: GlassPalette.cyan,
                                  )
                                : null,
                            onTap: () => setDlgState(() => selectedTarget = s),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: GlassPalette.amber,
                  foregroundColor: GlassPalette.bgDeep,
                ),
                onPressed: () {
                  final nextName = replacementNameCtrl.text.trim();
                  if (nextName.isEmpty) return;
                  Navigator.of(ctx).pop(
                    (target: selectedTarget, newName: nextName),
                  );
                },
                child: const Text(
                  'Continue',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          );
        },
      ),
    );
    searchCtrl.dispose();
    replacementNameCtrl.dispose();
    if (confirmedPair == null || !mounted) return;

    final confirmReplace = await showGlassConfirmDialog(
      context,
      title: 'Confirm Replace Teacher Name?',
      message:
          'Replace "${confirmedPair.target.name}" under Code ${confirmedPair.target.staffCode} with "${confirmedPair.newName}", and save this Week ${r.weekNumber} (${r.dayOfWeek}) assessment under ${confirmedPair.newName}?',
      confirmLabel: 'Replace & Save',
      confirmColor: GlassPalette.amber,
      icon: Icons.swap_horiz_rounded,
    );
    if (!confirmReplace || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.store.replaceStaffNameInCodeAndLinkReview(
        review: r,
        targetStaff: confirmedPair.target,
        newName: confirmedPair.newName,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Code ${confirmedPair.target.staffCode} updated to ${confirmedPair.newName} and assessment saved.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to replace teacher in code: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAnyStaffDialog() async {
    final activeStaff = widget.store.staffRegistry
        .where((s) => s.active)
        .toList()
      ..sort(
        (a, b) {
          final cmp = compareStaffCodesNaturally(a.staffCode, b.staffCode);
          if (cmp != 0) return cmp;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        },
      );
    if (activeStaff.isEmpty) return;

    final searchCtrl = TextEditingController();
    final picked = await showDialog<StaffMember>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final q = searchCtrl.text.trim().toLowerCase();
          final list = activeStaff.where((s) {
            if (q.isEmpty) return true;
            return s.name.toLowerCase().contains(q) ||
                s.staffCode.toLowerCase().contains(q) ||
                s.effectiveDepartment().toLowerCase().contains(q);
          }).toList();
          return AlertDialog(
            backgroundColor: GlassPalette.surfaceDialog(ctx),
            title: Text(
              'Select Teacher to Link',
              style: TextStyle(
                color: GlassPalette.inkPrimary(ctx),
                fontWeight: FontWeight.w800,
              ),
            ),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlassTextField(
                    controller: searchCtrl,
                    hint: 'Search staff name or code...',
                    prefixIcon: Icons.search_rounded,
                    onChanged: (_) => setDlgState(() {}),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 260,
                    child: ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final s = list[i];
                        return ListTile(
                          dense: true,
                          leading: GlassPill(
                            label: s.staffCode,
                            color: GlassPalette.cyan,
                            fontSize: 10.5,
                          ),
                          title: Text(
                            s.name,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: GlassPalette.inkPrimary(ctx),
                            ),
                          ),
                          subtitle: Text(
                            s.effectiveDepartment(),
                            style: TextStyle(
                              fontSize: 11,
                              color: GlassPalette.inkSecondary(ctx),
                            ),
                          ),
                          onTap: () => Navigator.of(ctx).pop(s),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
            ],
          );
        },
      ),
    );
    searchCtrl.dispose();
    if (picked != null && mounted) {
      setState(() => _selectedStaffId = picked.id);
      await _linkToStaff(picked);
    }
  }

  Future<void> _saveForLater() async {
    final r = widget.review;
    final confirmed = await showGlassConfirmDialog(
      context,
      title: 'Save Review for Later?',
      message:
          'Mark "${r.enteredTeacherName}" (Week ${r.weekNumber} • ${r.dayOfWeek} by ${r.officerName}) as Saved for Later so you can revisit it before linking or adding?',
      confirmLabel: 'Save for Later',
      confirmColor: GlassPalette.amber,
      icon: Icons.bookmark_added_rounded,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.store.saveManualReviewForLater(r);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved "${r.enteredTeacherName}" for later review.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteReview() async {
    final r = widget.review;
    final confirmed = await showGlassConfirmDialog(
      context,
      title: 'Delete Manual Review Assessment?',
      message:
          'Permanently delete "${r.enteredTeacherName}" (${r.dayOfWeek}, Week ${r.weekNumber}, assessed by ${r.officerName})? This will remove it from both Admin Review and the officer\'s History.',
      confirmLabel: 'Delete',
      confirmColor: GlassPalette.rose,
      icon: Icons.delete_forever_rounded,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.store.deleteManualReview(r);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Deleted review entry "${r.enteredTeacherName}".'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.review;
    final store = widget.store;
    final candidates = TeacherIdentityMatcher.suggestMatches(
      enteredName: r.enteredTeacherName,
      subjectGroup: r.subject,
      staffRegistry: store.staffRegistry,
      existingSubmissions: store.submissions,
      limit: 5,
    );
    final selectedStaff = _findStaffById(_selectedStaffId) ??
        (candidates.isNotEmpty ? _findStaffById(candidates.first.staffId) : null);

    final weighted = ScoringEngine.projectSingleSubmission(
      submission: r,
      config: store.config,
    ).fold<double>(0.0, (a, b) => a + b);

    final isLater = r.isSavedForLaterReview;
    final statusColor = isLater ? GlassPalette.amber : GlassPalette.violet;

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 12),
      tintColor: statusColor,
      tintAlpha: 0.09,
      borderColor: statusColor.withValues(alpha: 0.36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.enteredTeacherName.isNotEmpty
                          ? r.enteredTeacherName
                          : 'Unnamed Teacher',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        GlassPill(
                          label: isLater ? 'Saved for Later' : 'Pending Review',
                          color: statusColor,
                          selected: true,
                          fontSize: 10.5,
                        ),
                        GlassPill(
                          label: 'Officer: ${r.officerName}',
                          icon: Icons.person_outline_rounded,
                          color: GlassPalette.cyan,
                          fontSize: 10.5,
                        ),
                        GlassPill(
                          label:
                              'Wk ${r.weekNumber} • ${r.dayOfWeek} (${DateGuardrail.formatReadableDate(r.date)})',
                          icon: Icons.calendar_today_rounded,
                          color: GlassPalette.violet,
                          fontSize: 10.5,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: GlassPalette.emerald.withValues(alpha: 0.16),
                  border: Border.all(
                    color: GlassPalette.emerald.withValues(alpha: 0.38),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      r.isAbsent ? 'ABSENT' : weighted.toStringAsFixed(2),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.emerald,
                        ),
                      ),
                    ),
                    Text(
                      'Raw ${r.totalRawScore.toStringAsFixed(1)}',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: GlassPalette.inkSecondary(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Class: ${r.classRoom.isEmpty ? '—' : r.classRoom}  •  Subject: ${r.subject.isEmpty ? '—' : r.subject}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: GlassPalette.inkSecondary(context),
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () =>
                    setState(() => _showScoreBreakdown = !_showScoreBreakdown),
                icon: Icon(
                  _showScoreBreakdown
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                ),
                label: Text(
                  _showScoreBreakdown ? 'Hide Scores' : 'View Scores',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
          if (_showScoreBreakdown) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: Colors.black.withValues(
                  alpha: GlassPalette.isLight(context) ? 0.04 : 0.20,
                ),
              ),
              child: Wrap(
                spacing: 10,
                runSpacing: 6,
                children: List.generate(kAssessmentRubric.length, (i) {
                  final raw = r.rawParameterTotal(i);
                  final title = kAssessmentRubric[i].title;
                  return Text(
                    'P${i + 1} ($title): ${raw.toStringAsFixed(1)}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: GlassPalette.inkSecondary(context),
                    ),
                  );
                }),
              ),
            ),
          ],
          const Divider(height: 18),
          Text(
            candidates.isEmpty
                ? 'Matched Names: No close database matches found'
                : 'Matched Names (${candidates.length} ${candidates.length == 1 ? 'candidate' : 'candidates'} found):',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: GlassPalette.inkPrimary(context),
            ),
          ),
          const SizedBox(height: 8),
          if (candidates.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: candidates.map((cand) {
                final candStaffId = cand.staffId ?? cand.canonicalKey;
                final isSelected = selectedStaff?.id == candStaffId;
                final pct = (cand.confidence * 100).round();
                final matchColor = cand.hasCodeNameMismatch
                    ? GlassPalette.amber
                    : (pct >= 85
                        ? GlassPalette.emerald
                        : (pct >= 55 ? GlassPalette.cyan : GlassPalette.amber));
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _busy
                      ? null
                      : () => setState(() => _selectedStaffId = candStaffId),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: matchColor.withValues(
                        alpha: isSelected ? 0.22 : 0.10,
                      ),
                      border: Border.all(
                        color: matchColor.withValues(
                          alpha: isSelected ? 0.85 : 0.35,
                        ),
                        width: isSelected ? 1.6 : 1.0,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isSelected) ...[
                              Icon(
                                Icons.check_circle_rounded,
                                size: 15,
                                color: GlassPalette.accentInk(
                                  context,
                                  matchColor,
                                ),
                              ),
                              const SizedBox(width: 4),
                            ],
                            Text(
                              cand.staffCode.isNotEmpty
                                  ? '${cand.canonicalName} (${cand.staffCode})'
                                  : cand.canonicalName,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.inkPrimary(context),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6),
                                color: matchColor.withValues(alpha: 0.22),
                              ),
                              child: Text(
                                '$pct%',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: GlassPalette.accentInk(
                                    context,
                                    matchColor,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${cand.department.isNotEmpty ? '${cand.department} • ' : ''}${cand.matchReason}',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: GlassPalette.inkSecondary(context),
                          ),
                        ),
                        if (cand.hasCodeNameMismatch &&
                            (cand.codeMismatchWarning ?? '').isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                size: 13.5,
                                color: GlassPalette.accentInk(
                                  context,
                                  GlassPalette.amber,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  cand.codeMismatchWarning!,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: GlassPalette.accentInk(
                                      context,
                                      GlassPalette.amber,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }).toList(),
            )
          else
            Text(
              'You can pick any staff member manually, add this teacher to staff, or replace a teacher in an existing code.',
              style: TextStyle(
                fontSize: 11.5,
                color: GlassPalette.inkSecondary(context),
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (selectedStaff != null)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GlassPalette.emerald,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _busy ? null : () => _linkToStaff(selectedStaff),
                  icon: const Icon(Icons.link_rounded, size: 17),
                  label: Text(
                    'Link to ${selectedStaff.name}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _pickAnyStaffDialog,
                icon: const Icon(Icons.list_alt_rounded, size: 17),
                label: const Text('Pick Staff'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _addTeacherAndLink,
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                label: const Text('Add Teacher to Staff'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _replaceTeacherInCode,
                icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                label: const Text('Replace Teacher in Code'),
              ),
              if (!isLater)
                OutlinedButton.icon(
                  onPressed: _busy ? null : _saveForLater,
                  icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                  label: const Text('Save for Later'),
                ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor:
                      GlassPalette.accentInk(context, GlassPalette.rose),
                ),
                onPressed: _busy ? null : _deleteReview,
                icon: const Icon(Icons.delete_outline_rounded, size: 17),
                label: const Text('Delete'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
