import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Admin Panel -> Officers:
/// - Manage Auth Users / Directorate Officers (Add, Edit Name/Role/Duty/Status, Delete).
/// - Regular users cannot edit their own name; ONLY Admin edits names here.
/// - Tap any Officer -> view daily/term assessment completion (e.g. `3/5`) and exact
///   time duration per teacher (`MM:SS` + 15-30m compliance).
/// - Tap any assessment row -> inspect all 10 parameter scores for that teacher.
class AdminOfficersScreen extends StatefulWidget {
  const AdminOfficersScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AdminOfficersScreen> createState() => _AdminOfficersScreenState();
}

class _AdminOfficersScreenState extends State<AdminOfficersScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final query = _searchCtrl.text.trim().toLowerCase();
    final users = store.allProfiles.where((p) {
      if (query.isEmpty) return true;
      return p.fullName.toLowerCase().contains(query) ||
          p.email.toLowerCase().contains(query);
    }).toList();

    final today = DateGuardrail.dateOnly(DateTime.now());
    final todayActivities = store.computeOfficerActivity(specificDay: today);
    final termActivities = store.computeOfficerActivity();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        GlassCard(
          tintColor: GlassPalette.violet,
          tintAlpha: 0.11,
          borderColor: GlassPalette.violet.withValues(alpha: 0.30),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Officers & Users (${users.length})',
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GlassPalette.cyan,
                      foregroundColor: GlassPalette.bgDeep,
                    ),
                    onPressed: _busy ? null : () => _showAddUserDialog(context),
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                    label: const Text(
                      'Add Officer',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              GlassTextField(
                controller: _searchCtrl,
                hint: 'Search officer name or email...',
                prefixIcon: Icons.search_rounded,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (users.isEmpty)
          const GlassCard(
            child: Text(
              'No users found.',
              style: TextStyle(color: GlassPalette.textSecondary),
            ),
          )
        else
          ...users.map((user) {
            final isProtected = user.id == store.currentUser?.id || user.isOwner;
            final statusColor =
                user.isSuspended ? GlassPalette.rose : GlassPalette.emerald;
            final todayAct = todayActivities.cast<OfficerActivitySummary?>().firstWhere(
                  (a) => a?.officer.id == user.id,
                  orElse: () => null,
                );
            final termAct = termActivities.cast<OfficerActivitySummary?>().firstWhere(
                  (a) => a?.officer.id == user.id,
                  orElse: () => null,
                );

            final todayRatio = todayAct == null
                ? '0/0'
                : '${todayAct.completedAssessments}/${todayAct.allocatedCodes}';
            final termAvgSecs = termAct?.averageDurationSeconds ?? 0;
            final termAvgStr = termAvgSecs == 0
                ? '—'
                : '${termAvgSecs ~/ 60}m ${(termAvgSecs % 60).toString().padLeft(2, '0')}s';

            return GlassCard(
              margin: const EdgeInsets.only(bottom: 10),
              tintColor: user.isSuspended ? GlassPalette.rose : Colors.white,
              tintAlpha: user.isSuspended ? 0.10 : 0.08,
              borderColor: user.isSuspended
                  ? GlassPalette.rose.withValues(alpha: 0.35)
                  : Colors.white.withValues(alpha: 0.18),
              onTap: () => _openOfficerMonitorSheet(context, user),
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
                              user.fullName,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              user.email,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: GlassPalette.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassPill(
                        label: user.status.label,
                        color: statusColor,
                        selected: true,
                        fontSize: 10.5,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      GlassPill(
                        label: user.role.label,
                        color: user.isAdmin
                            ? GlassPalette.amber
                            : GlassPalette.cyan,
                        fontSize: 10.5,
                      ),
                      GlassPill(
                        label: user.dutyMode.label,
                        color: GlassPalette.violet,
                        fontSize: 10.5,
                      ),
                      if (!user.isAdmin) ...[
                        GlassPill(
                          label: 'Today: $todayRatio',
                          icon: Icons.today_rounded,
                          color: GlassPalette.emerald,
                          selected: true,
                          fontSize: 10.5,
                        ),
                        GlassPill(
                          label: 'Avg Time: $termAvgStr',
                          icon: Icons.timer_outlined,
                          color: GlassPalette.cyan,
                          fontSize: 10.5,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      GlassPill(
                        label: 'View Assessments',
                        icon: Icons.visibility_rounded,
                        color: GlassPalette.cyan,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        fontSize: 11,
                        onTap: () => _openOfficerMonitorSheet(context, user),
                      ),
                      const SizedBox(width: 8),
                      GlassPill(
                        label: 'Edit',
                        icon: Icons.edit_outlined,
                        color: GlassPalette.violet,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        fontSize: 11,
                        onTap: () => _showEditUserDialog(context, user),
                      ),
                      if (!isProtected) ...[
                        const SizedBox(width: 8),
                        GlassPill(
                          label: user.isSuspended ? 'Activate' : 'Suspend',
                          color: user.isSuspended
                              ? GlassPalette.emerald
                              : GlassPalette.amber,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          fontSize: 11,
                          onTap: _busy ? null : () => _toggleStatus(user),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: 'Remove User',
                          onPressed: _busy ? null : () => _confirmDelete(user),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: GlassPalette.rose,
                            size: 18,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  /// Opens the Officer Compliance & Daily Assessment Sheet:
  /// - Shows completion ratio e.g. `3/5` for selected day / all days
  /// - Shows exact time taken for each assessed teacher (`MM:SS` + 15-30m flag)
  /// - Clicking any assessment opens the 10-Parameter Scores Breakdown!
  Future<void> _openOfficerMonitorSheet(
    BuildContext context,
    UserProfile officer,
  ) async {
    final store = widget.store;
    final officerUpper = officer.fullName.trim().toUpperCase();
    var selectedDate = DateGuardrail.dateOnly(DateTime.now());
    var allTermMode = false;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          bool matchesOfficer(String oid, String oname) =>
              oid == officer.id || oname.trim().toUpperCase() == officerUpper;

          final officerSubs = store.submissions
              .where((s) => matchesOfficer(s.officerId, s.officerName))
              .where(
                (s) =>
                    allTermMode ||
                    DateGuardrail.dateOnly(s.date) == selectedDate,
              )
              .toList()
            ..sort((a, b) => b.date.compareTo(a.date));

          final officerAllocs = store.allocations
              .where((a) => matchesOfficer(a.officerId ?? '', a.officerName))
              .where(
                (a) =>
                    allTermMode ||
                    DateGuardrail.dateOnly(a.scheduledDate) == selectedDate,
              )
              .toList();

          final allocatedCount = officerAllocs.fold<int>(
            0,
            (sum, s) => sum + s.staffCodes.length,
          );
          final submittedCount = officerSubs.length;
          final dateLabel = selectedDate.toIso8601String().split('T').first;

          return DraggableScrollableSheet(
            initialChildSize: 0.85,
            maxChildSize: 0.95,
            minChildSize: 0.5,
            builder: (_, scrollCtrl) => GlassCard(
              borderRadius: 28,
              tintColor: GlassPalette.bgMid,
              tintAlpha: 0.95,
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
                              officer.fullName,
                              style: const TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              '${officer.dutyMode.label} • Completed $submittedCount/$allocatedCount',
                              style: const TextStyle(
                                fontSize: 12,
                                color: GlassPalette.cyan,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassPill(
                        label: allTermMode ? 'All Term' : dateLabel,
                        icon: Icons.calendar_today_rounded,
                        color: GlassPalette.violet,
                        selected: true,
                        fontSize: 11,
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: selectedDate,
                            firstDate: DateTime(2024),
                            lastDate: DateTime(2032),
                          );
                          if (picked != null) {
                            setModalState(() {
                              allTermMode = false;
                              selectedDate = DateGuardrail.dateOnly(picked);
                            });
                          }
                        },
                      ),
                      const SizedBox(width: 6),
                      GlassPill(
                        label: allTermMode ? 'Today' : 'All',
                        color: GlassPalette.cyan,
                        selected: allTermMode,
                        fontSize: 11,
                        onTap: () => setModalState(() {
                          allTermMode = !allTermMode;
                          if (!allTermMode) {
                            selectedDate = DateGuardrail.dateOnly(DateTime.now());
                          }
                        }),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  Expanded(
                    child: officerSubs.isEmpty
                        ? Center(
                            child: Text(
                              'No submitted assessments for ${allTermMode ? 'this term' : dateLabel}.',
                              style: const TextStyle(color: GlassPalette.textMuted),
                            ),
                          )
                        : ListView.builder(
                            controller: scrollCtrl,
                            itemCount: officerSubs.length,
                            itemBuilder: (_, idx) {
                              final sub = officerSubs[idx];
                              final total = ScoringEngine.projectSingleSubmission(
                                submission: sub,
                                config: store.config,
                              ).fold<double>(0.0, (a, b) => a + b);

                              final comp = sub.durationCompliance;
                              final durColor = comp == DurationCompliance.onTarget
                                  ? GlassPalette.emerald
                                  : (comp == DurationCompliance.unrecorded
                                      ? GlassPalette.textMuted
                                      : GlassPalette.rose);

                              return GlassCard(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                onTap: () => _openTenParameterSheet(ctx, sub),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        color: GlassPalette.cyan
                                            .withValues(alpha: 0.16),
                                      ),
                                      child: Text(
                                        sub.teacherCode.isNotEmpty
                                            ? sub.teacherCode
                                            : '—',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: GlassPalette.cyan,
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
                                            sub.matchedTeacherName,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
                                            ),
                                          ),
                                          Text(
                                            '${sub.classRoom} • ${sub.subject} • Wk ${sub.weekNumber} ${sub.dayOfWeek}',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: GlassPalette.textMuted,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Row(
                                            children: [
                                              Icon(
                                                Icons.timer_rounded,
                                                size: 13,
                                                color: durColor,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                '${sub.formattedDuration} (${comp.label})',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: durColor,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          sub.isAbsent
                                              ? 'ABS'
                                              : total.toStringAsFixed(2),
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                            color: sub.isAbsent
                                                ? GlassPalette.rose
                                                : GlassPalette.emerald,
                                          ),
                                        ),
                                        const Text(
                                          '10 Params ↗',
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: GlassPalette.cyan,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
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

  /// Opens the full 10-Parameter Score Breakdown for an officer's assessment.
  Future<void> _openTenParameterSheet(
    BuildContext context,
    AssessmentSubmission sub,
  ) async {
    final weighted = ScoringEngine.projectSingleSubmission(
      submission: sub,
      config: widget.store.config,
    );
    final totalWeighted = weighted.fold<double>(0.0, (a, b) => a + b);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.78,
        maxChildSize: 0.92,
        minChildSize: 0.45,
        builder: (_, scrollCtrl) => GlassCard(
          borderRadius: 28,
          tintColor: GlassPalette.bgMid,
          tintAlpha: 0.95,
          child: ListView(
            controller: scrollCtrl,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${sub.matchedTeacherName} (${sub.teacherCode})',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          '${sub.classRoom} • ${sub.subject} • ${sub.formattedDuration}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: GlassPalette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GlassPill(
                    label: sub.isAbsent
                        ? 'ABSENT'
                        : totalWeighted.toStringAsFixed(2),
                    color: sub.isAbsent
                        ? GlassPalette.rose
                        : GlassPalette.emerald,
                    selected: true,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text(
                '10 Parameter Scores',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              ...List.generate(kAssessmentRubric.length, (i) {
                final param = kAssessmentRubric[i];
                final raw = sub.rawParameterTotal(i);
                final w = weighted[i];
                final band = RatingBandX.fromParameterAverage(
                  raw,
                  param.subParameters.length,
                );
                final color = GlassPalette.colorForBand(band);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        child: Text(
                          '${param.number}.',
                          style: const TextStyle(
                            color: GlassPalette.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          param.title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        sub.isAbsent
                            ? '0.0'
                            : 'Raw ${raw.toStringAsFixed(1)} • ${w.toStringAsFixed(2)}',
                        style: TextStyle(
                          color: color,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                );
              }),
              if (sub.notes.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text(
                  'Notes',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  sub.notes,
                  style: const TextStyle(
                    fontSize: 12,
                    color: GlassPalette.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAddUserDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    var role = UserRole.directorate;
    var duty = DutyMode.classAssessment;
    String? errorMsg;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: GlassPalette.bgMid,
          title: const Text(
            'Add Officer / User',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GlassTextField(
                    controller: nameCtrl,
                    hint: 'Full Name',
                    prefixIcon: Icons.person_outline_rounded,
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: emailCtrl,
                    hint: 'Email Address',
                    prefixIcon: Icons.alternate_email_rounded,
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: passCtrl,
                    hint: 'Initial Password (min 6 chars)',
                    prefixIcon: Icons.lock_outline_rounded,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<UserRole>(
                    initialValue: role,
                    dropdownColor: GlassPalette.bgMid,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(labelText: 'Role'),
                    items: const [
                      DropdownMenuItem(
                        value: UserRole.directorate,
                        child: Text('Directorate Officer'),
                      ),
                      DropdownMenuItem(
                        value: UserRole.admin,
                        child: Text('Admin (Head of Assessment)'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlgState(() => role = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<DutyMode>(
                    initialValue: duty,
                    dropdownColor: GlassPalette.bgMid,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(labelText: 'Duty Mode'),
                    items: const [
                      DropdownMenuItem(
                        value: DutyMode.controlRoom,
                        child: Text('Control Room (7–8/day)'),
                      ),
                      DropdownMenuItem(
                        value: DutyMode.classAssessment,
                        child: Text('Class Assessment (5–6/day)'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlgState(() => duty = v);
                    },
                  ),
                  if (errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      errorMsg!,
                      style: const TextStyle(
                        color: GlassPalette.rose,
                        fontSize: 12,
                      ),
                    ),
                  ],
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
                backgroundColor: GlassPalette.cyan,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: _busy
                  ? null
                  : () async {
                      final name = nameCtrl.text.trim();
                      final email = emailCtrl.text.trim();
                      final pass = passCtrl.text;
                      if (name.isEmpty || !email.contains('@') || pass.length < 6) {
                        setDlgState(() {
                          errorMsg =
                              'Enter valid name, email, and 6+ char password.';
                        });
                        return;
                      }
                      setState(() => _busy = true);
                      try {
                        await widget.store.createUser(
                          fullName: name,
                          email: email,
                          password: pass,
                          role: role,
                          dutyMode: duty,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      } catch (e) {
                        setDlgState(() => errorMsg = e.toString());
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              child: Text(_busy ? 'Creating...' : 'Create User'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showEditUserDialog(
    BuildContext context,
    UserProfile user,
  ) async {
    final nameCtrl = TextEditingController(text: user.fullName);
    final phoneCtrl = TextEditingController(text: user.phone);
    var role = user.role;
    var duty = user.dutyMode;
    var status = user.status;
    var saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: GlassPalette.bgMid,
          title: const Text(
            'Edit User',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlassTextField(
                    controller: nameCtrl,
                    hint: 'Full Name (Admin Only)',
                    prefixIcon: Icons.person_outline_rounded,
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: phoneCtrl,
                    hint: 'Phone',
                    prefixIcon: Icons.phone_outlined,
                    keyboardType: TextInputType.phone,
                  ),
                  const SizedBox(height: 10),
                  if (!user.isOwner) ...[
                    DropdownButtonFormField<UserRole>(
                      initialValue: role == UserRole.superAdmin
                          ? UserRole.admin
                          : role,
                      dropdownColor: GlassPalette.bgMid,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(labelText: 'Role'),
                      items: const [
                        DropdownMenuItem(
                          value: UserRole.directorate,
                          child: Text('Directorate Officer'),
                        ),
                        DropdownMenuItem(
                          value: UserRole.admin,
                          child: Text('Admin (Head of Assessment)'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setDlgState(() => role = v);
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                  DropdownButtonFormField<DutyMode>(
                    initialValue: duty,
                    dropdownColor: GlassPalette.bgMid,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(labelText: 'Duty Mode'),
                    items: const [
                      DropdownMenuItem(
                        value: DutyMode.controlRoom,
                        child: Text('Control Room'),
                      ),
                      DropdownMenuItem(
                        value: DutyMode.classAssessment,
                        child: Text('Class Assessment'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlgState(() => duty = v);
                    },
                  ),
                  if (!user.isOwner) ...[
                    const SizedBox(height: 6),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Active Status',
                        style: TextStyle(color: Colors.white, fontSize: 13.5),
                      ),
                      value: status == AccountStatus.active,
                      onChanged: (v) => setDlgState(() {
                        status =
                            v ? AccountStatus.active : AccountStatus.suspended;
                      }),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.cyan,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: saving
                  ? null
                  : () async {
                      if (nameCtrl.text.trim().isEmpty) return;
                      setDlgState(() => saving = true);
                      try {
                        await widget.store.updateUserByAdmin(
                          userId: user.id,
                          fullName: nameCtrl.text.trim(),
                          role: role,
                          dutyMode: duty,
                          status: status,
                          phone: phoneCtrl.text.trim(),
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      } catch (e) {
                        setDlgState(() => saving = false);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Update failed: $e')),
                          );
                        }
                      }
                    },
              child: Text(saving ? 'Saving...' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleStatus(UserProfile user) async {
    setState(() => _busy = true);
    try {
      await widget.store.toggleUserStatus(user);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDelete(UserProfile user) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GlassPalette.bgMid,
        title: const Text(
          'Remove User?',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Remove ${user.fullName} from the Appraisal portal?',
          style: const TextStyle(color: GlassPalette.textSecondary),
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
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) {
      setState(() => _busy = true);
      try {
        await widget.store.deleteUser(user);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }
}
