import 'package:flutter/material.dart';
import '../utils/duration_formatter.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../services/date_guardrail.dart';
import '../services/scoring_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/user_avatar.dart';

enum _OfficerTimeFilter {
  allTerm,
  today,
  thisWeek,
  twoWeeks,
  thisMonth,
  custom,
}

extension _OfficerTimeFilterX on _OfficerTimeFilter {
  String get label {
    switch (this) {
      case _OfficerTimeFilter.allTerm:
        return 'All Term';
      case _OfficerTimeFilter.today:
        return 'Today';
      case _OfficerTimeFilter.thisWeek:
        return 'This Week';
      case _OfficerTimeFilter.twoWeeks:
        return '2 Weeks';
      case _OfficerTimeFilter.thisMonth:
        return 'This Month';
      case _OfficerTimeFilter.custom:
        return 'Custom';
    }
  }
}

/// Admin Panel -> Officers:
/// - Manage Auth Users / Directorate Officers (Add, Edit Name/Role/Status, Delete from Auth & DB).
/// - Time Filters (`Today`, `This Week`, `2 Weeks`, `This Month`, `All Term`, `Custom`)
///   for both the general officers list AND when tapping a specific officer.
/// - No Duty Mode or Phone fields.
class AdminOfficersScreen extends StatefulWidget {
  const AdminOfficersScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AdminOfficersScreen> createState() => _AdminOfficersScreenState();
}

class _AdminOfficersScreenState extends State<AdminOfficersScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  _OfficerTimeFilter _timeFilter = _OfficerTimeFilter.today;
  DateTime _customStart = DateGuardrail.dateOnly(
    DateTime.now().subtract(const Duration(days: 7)),
  );
  DateTime _customEnd = DateGuardrail.dateOnly(DateTime.now());
  bool _busy = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  ({DateTime? specificDay, DateTime? startDate, DateTime? endDate})
      _rangeForFilter(
    _OfficerTimeFilter filter,
    DateTime customStart,
    DateTime customEnd,
  ) {
    final today = DateGuardrail.dateOnly(DateTime.now());
    switch (filter) {
      case _OfficerTimeFilter.allTerm:
        return (specificDay: null, startDate: null, endDate: null);
      case _OfficerTimeFilter.today:
        return (specificDay: today, startDate: null, endDate: null);
      case _OfficerTimeFilter.thisWeek:
        final weekStart =
            today.subtract(Duration(days: today.weekday - DateTime.monday));
        return (specificDay: null, startDate: weekStart, endDate: today);
      case _OfficerTimeFilter.twoWeeks:
        return (
          specificDay: null,
          startDate: today.subtract(const Duration(days: 13)),
          endDate: today,
        );
      case _OfficerTimeFilter.thisMonth:
        return (
          specificDay: null,
          startDate: DateTime(today.year, today.month, 1),
          endDate: today,
        );
      case _OfficerTimeFilter.custom:
        return (
          specificDay: null,
          startDate: customStart,
          endDate: customEnd,
        );
    }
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

    final range = _rangeForFilter(_timeFilter, _customStart, _customEnd);
    final activities = store.computeOfficerActivity(
      specificDay: range.specificDay,
      startDate: range.startDate,
      endDate: range.endDate,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        GlassCard(
          tintColor: GlassPalette.violet,
          tintAlpha: 0.11,
          borderColor: GlassPalette.violet.withValues(alpha: 0.30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Officers & Users (${users.length})',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: GlassPalette.inkPrimary(context),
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
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _OfficerTimeFilter.values.map((f) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: GlassPill(
                        label: f.label,
                        color: GlassPalette.cyan,
                        selected: _timeFilter == f,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        fontSize: 11,
                        onTap: () => setState(() => _timeFilter = f),
                      ),
                    );
                  }).toList(),
                ),
              ),
              if (_timeFilter == _OfficerTimeFilter.custom) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    GlassPill(
                      label:
                          'From: ${_customStart.toIso8601String().split('T').first}',
                      icon: Icons.date_range_rounded,
                      color: GlassPalette.cyan,
                      selected: true,
                      fontSize: 11,
                      onTap: () async {
                        final p = await showDatePicker(
                          context: context,
                          initialDate: _customStart,
                          firstDate: DateTime(2024),
                          lastDate: DateTime(2032),
                        );
                        if (p != null) {
                          setState(
                            () => _customStart = DateGuardrail.dateOnly(p),
                          );
                        }
                      },
                    ),
                    GlassPill(
                      label:
                          'To: ${_customEnd.toIso8601String().split('T').first}',
                      icon: Icons.date_range_rounded,
                      color: GlassPalette.violet,
                      selected: true,
                      fontSize: 11,
                      onTap: () async {
                        final p = await showDatePicker(
                          context: context,
                          initialDate: _customEnd,
                          firstDate: DateTime(2024),
                          lastDate: DateTime(2032),
                        );
                        if (p != null) {
                          setState(
                            () => _customEnd = DateGuardrail.dateOnly(p),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (users.isEmpty)
          GlassCard(
            child: Text(
              'No users found.',
              style: TextStyle(color: GlassPalette.inkSecondary(context)),
            ),
          )
        else
          ...users.map((user) {
            final isProtected = user.id == store.currentUser?.id || user.isOwner;
            final statusColor =
                user.isSuspended ? GlassPalette.rose : GlassPalette.emerald;
            final act = activities.cast<OfficerActivitySummary?>().firstWhere(
                  (a) => a?.officer.id == user.id,
                  orElse: () => null,
                );

            final ratioStr = act == null
                ? '0/0'
                : '${act.completedAssessments}/${act.allocatedCodes}';
            final classAvgSecs = act?.classAvgDurationSeconds ?? 0;
            final classAvgStr = (act?.classAssessments ?? 0) == 0 || classAvgSecs == 0
                ? '—'
                : DurationFormatter.formatSeconds(classAvgSecs);
            final ctrlAvgSecs = act?.controlRoomAvgDurationSeconds ?? 0;
            final ctrlAvgStr = ctrlAvgSecs == 0
                ? '—'
                : DurationFormatter.formatSeconds(ctrlAvgSecs);

            return GlassCard(
              margin: const EdgeInsets.only(bottom: 10),
              tintColor: user.isSuspended ? GlassPalette.rose : null,
              tintAlpha: user.isSuspended ? 0.10 : 0.08,
              borderColor: user.isSuspended
                  ? GlassPalette.rose.withValues(alpha: 0.35)
                  : GlassPalette.subtleTileBorder(context),
              onTap: () => _openOfficerMonitorSheet(context, user),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      UserAvatar(
                        user: user,
                        imageUrl: store.resolvedAvatarUrlFor(user),
                        size: 40,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              user.fullName,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.inkPrimary(context),
                              ),
                            ),
                            Text(
                              user.email,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: GlassPalette.inkMuted(context),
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
                        label: user.displayRoleLabelFor(store.currentUser),
                        color: (user.isAdmin &&
                                !(user.isOwner &&
                                    store.currentUser?.isOwner != true))
                            ? GlassPalette.amber
                            : GlassPalette.cyan,
                        fontSize: 10.5,
                      ),
                      if (user.isLeadership)
                        const GlassPill(
                          label: 'Leadership',
                          icon: Icons.workspace_premium_rounded,
                          color: GlassPalette.amber,
                          selected: true,
                          fontSize: 10.5,
                        ),
                      GlassPill(
                        label: user.residencyLabel,
                        icon: user.isResident
                            ? Icons.home_work_rounded
                            : Icons.directions_walk_rounded,
                        color: user.isResident
                            ? GlassPalette.indigo
                            : GlassPalette.inkSecondary(context),
                        selected: user.isResident,
                        fontSize: 10.5,
                      ),
                      GlassPill(
                        label: store.hasSecretKeyConfigured(user)
                            ? 'Secret Key Set'
                            : 'No Secret Key',
                        icon: Icons.key_rounded,
                        color: store.hasSecretKeyConfigured(user)
                            ? GlassPalette.emerald
                            : GlassPalette.amber,
                        fontSize: 10.5,
                      ),
                      if (user.isDirectorateOfficer) ...[
                        GlassPill(
                          label: '${_timeFilter.label}: $ratioStr',
                          icon: Icons.fact_check_rounded,
                          color: GlassPalette.emerald,
                          selected: true,
                          fontSize: 10.5,
                        ),
                        GlassPill(
                          label: 'Class Avg: $classAvgStr',
                          icon: Icons.class_rounded,
                          color: GlassPalette.cyan,
                          fontSize: 10.5,
                        ),
                        if ((act?.controlRoomAssessments ?? 0) > 0)
                          GlassPill(
                            label: 'Ctrl Room Avg: $ctrlAvgStr',
                            icon: Icons.videocam_rounded,
                            color: GlassPalette.violet,
                            fontSize: 10.5,
                          ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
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
                          GlassPill(
                            label: 'Reset Secret',
                            icon: Icons.lock_reset_rounded,
                            color: GlassPalette.cyan,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            fontSize: 11,
                            onTap: _busy
                                ? null
                                : () => _confirmResetSecret(context, user),
                          ),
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
                          IconButton(
                            tooltip: 'Remove User',
                            onPressed:
                                _busy ? null : () => _confirmDelete(user),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              color: GlassPalette.rose,
                              size: 18,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  /// Opens the Officer Assessment Sheet with its own time-period filters
  /// (`Today`, `This Week`, `2 Weeks`, `This Month`, `All Term`, `Custom`).
  Future<void> _confirmResetSecret(
    BuildContext context,
    UserProfile user,
  ) async {
    final ok = await showGlassConfirmDialog(
      context,
      title: 'Reset Secret Key?',
      message:
          'Clear ${user.fullName}\'s secret question and answer across Appraisal & Compliance? They will be asked to set a new one.',
      confirmLabel: 'Reset Secret',
      confirmColor: GlassPalette.cyan,
      icon: Icons.lock_reset_rounded,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.store.resetUserSecretQuestion(user);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Secret key reset for ${user.fullName}.'),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openOfficerMonitorSheet(
    BuildContext context,
    UserProfile officer,
  ) async {
    final store = widget.store;
    final officerUpper = officer.fullName.trim().toUpperCase();
    var sheetFilter = _timeFilter;
    var sheetStart = _customStart;
    var sheetEnd = _customEnd;
    var showNotAssessed = false;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          bool matchesOfficer(String oid, String oname) =>
              oid == officer.id || oname.trim().toUpperCase() == officerUpper;

          final range = _rangeForFilter(sheetFilter, sheetStart, sheetEnd);
          bool matchesDate(DateTime dt) {
            final d = DateGuardrail.dateOnly(dt);
            if (range.specificDay != null && d != range.specificDay) {
              return false;
            }
            if (range.startDate != null && d.isBefore(range.startDate!)) {
              return false;
            }
            if (range.endDate != null && d.isAfter(range.endDate!)) {
              return false;
            }
            return true;
          }

          final officerSubs = store.submissions
              .where((s) => matchesOfficer(s.officerId, s.officerName))
              .where((s) => matchesDate(s.date))
              .toList()
            ..sort((a, b) => b.date.compareTo(a.date));

          final officerAllocs = store.allocations
              .where((a) => matchesOfficer(a.officerId ?? '', a.officerName))
              .where((a) => matchesDate(a.scheduledDate))
              .toList();

          final allocatedCount = officerAllocs.fold<int>(
            0,
            (sum, s) => sum + s.staffCodes.length,
          );
          final submittedCount = officerSubs.length;

          final notAssessedItems =
              <({AllocationSlot slot, String code, StaffMember? staff})>[];
          for (final slot in officerAllocs) {
            for (final rawCode in slot.staffCodes) {
              final codeUpper = rawCode.trim().toUpperCase();
              final done = officerSubs.any((s) {
                final subCode = s.teacherCode.trim().toUpperCase();
                if (subCode != codeUpper) return false;
                if (s.allocationId != null && s.allocationId == slot.id) {
                  return true;
                }
                return s.weekNumber == slot.weekNumber &&
                    s.dayOfWeek.trim().toLowerCase() ==
                        slot.dayOfWeek.trim().toLowerCase();
              });
              if (!done) {
                final matched = store.staffRegistry
                    .where((st) => st.staffCode.trim().toUpperCase() == codeUpper)
                    .firstOrNull;
                notAssessedItems.add(
                  (slot: slot, code: codeUpper, staff: matched),
                );
              }
            }
          }

          return DraggableScrollableSheet(
            initialChildSize: 0.85,
            maxChildSize: 0.95,
            minChildSize: 0.5,
            builder: (_, scrollCtrl) => GlassCard(
              borderRadius: 28,
              tintColor: GlassPalette.surfaceDialog(ctx),
              tintAlpha: 0.96,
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
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.inkPrimary(ctx),
                              ),
                            ),
                            Text(
                              'Completed $submittedCount/$allocatedCount (${sheetFilter.label})',
                              style: TextStyle(
                                fontSize: 12,
                                color: GlassPalette.accentInk(
                                  ctx,
                                  GlassPalette.cyan,
                                ),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: _OfficerTimeFilter.values.map((f) {
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: GlassPill(
                            label: f.label,
                            color: GlassPalette.cyan,
                            selected: sheetFilter == f,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            fontSize: 11,
                            onTap: () => setModalState(() => sheetFilter = f),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  if (sheetFilter == _OfficerTimeFilter.custom) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        GlassPill(
                          label:
                              'From: ${sheetStart.toIso8601String().split('T').first}',
                          icon: Icons.date_range_rounded,
                          color: GlassPalette.cyan,
                          selected: true,
                          fontSize: 11,
                          onTap: () async {
                            final p = await showDatePicker(
                              context: ctx,
                              initialDate: sheetStart,
                              firstDate: DateTime(2024),
                              lastDate: DateTime(2032),
                            );
                            if (p != null) {
                              setModalState(
                                () => sheetStart = DateGuardrail.dateOnly(p),
                              );
                            }
                          },
                        ),
                        GlassPill(
                          label:
                              'To: ${sheetEnd.toIso8601String().split('T').first}',
                          icon: Icons.date_range_rounded,
                          color: GlassPalette.violet,
                          selected: true,
                          fontSize: 11,
                          onTap: () async {
                            final p = await showDatePicker(
                              context: ctx,
                              initialDate: sheetEnd,
                              firstDate: DateTime(2024),
                              lastDate: DateTime(2032),
                            );
                            if (p != null) {
                              setModalState(
                                () => sheetEnd = DateGuardrail.dateOnly(p),
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      GlassPill(
                        label: 'Assessed (${officerSubs.length})',
                        icon: Icons.check_circle_outline_rounded,
                        color: GlassPalette.emerald,
                        selected: !showNotAssessed,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        fontSize: 11.5,
                        onTap: () => setModalState(() => showNotAssessed = false),
                      ),
                      const SizedBox(width: 8),
                      GlassPill(
                        label: 'Not Assessed (${notAssessedItems.length})',
                        icon: Icons.pending_actions_rounded,
                        color: GlassPalette.rose,
                        selected: showNotAssessed,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        fontSize: 11.5,
                        onTap: () => setModalState(() => showNotAssessed = true),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  Expanded(
                    child: showNotAssessed
                        ? (notAssessedItems.isEmpty
                            ? Center(
                                child: Text(
                                  'All allocated codes assessed for ${sheetFilter.label}.',
                                  style: const TextStyle(
                                    color: GlassPalette.emerald,
                                  ),
                                ),
                              )
                            : ListView.builder(
                                controller: scrollCtrl,
                                itemCount: notAssessedItems.length,
                                itemBuilder: (_, idx) {
                                  final item = notAssessedItems[idx];
                                  return GlassCard(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    tintColor: GlassPalette.rose,
                                    tintAlpha: 0.08,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            color: GlassPalette.rose
                                                .withValues(alpha: 0.18),
                                          ),
                                          child: Text(
                                            item.code,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                              color: GlassPalette.rose,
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
                                          item.staff?.name ??
                                              'Code ${item.code}',
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: GlassPalette.inkPrimary(ctx),
                                          ),
                                        ),
                                        Text(
                                          '${item.staff?.effectiveDepartment() ?? item.slot.category.label} • Wk ${item.slot.weekNumber} ${item.slot.dayOfWeek}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: GlassPalette.inkMuted(ctx),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const GlassPill(
                                    label: 'Pending',
                                    color: GlassPalette.rose,
                                    selected: true,
                                    fontSize: 10.5,
                                  ),
                                ],
                              ),
                            );
                          },
                        ))
                  : (officerSubs.isEmpty
                  ? Center(
                      child: Text(
                        'No submitted assessments for ${sheetFilter.label}.',
                        style: TextStyle(color: GlassPalette.inkMuted(ctx)),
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
                            ? GlassPalette.accentInk(
                                ctx,
                                GlassPalette.emerald,
                              )
                            : (comp == DurationCompliance.unrecorded
                                ? GlassPalette.inkMuted(ctx)
                                : GlassPalette.accentInk(
                                    ctx,
                                    GlassPalette.rose,
                                  ));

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
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: GlassPalette.accentInk(
                                      ctx,
                                      GlassPalette.cyan,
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
                                      sub.matchedTeacherName,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: GlassPalette.inkPrimary(ctx),
                                      ),
                                    ),
                                    Text(
                                      '${sub.classRoom} • ${sub.subject} • Wk ${sub.weekNumber} ${sub.dayOfWeek}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: GlassPalette.inkMuted(ctx),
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
                                                sub.formattedDuration,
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
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          )),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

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
          tintColor: GlassPalette.surfaceDialog(ctx),
          tintAlpha: 0.96,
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
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(ctx),
                          ),
                        ),
                        Text(
                          '${sub.classRoom} • ${sub.subject} • ${sub.formattedDuration}',
                          style: TextStyle(
                            fontSize: 12,
                            color: GlassPalette.inkSecondary(ctx),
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
              Text(
                '10 Parameter Scores',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: GlassPalette.inkPrimary(ctx),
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
                final color = GlassPalette.accentInk(
                  ctx,
                  GlassPalette.colorForBand(band),
                );
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        child: Text(
                          '${param.number}.',
                          style: TextStyle(
                            color: GlassPalette.inkMuted(ctx),
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          param.title,
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(ctx),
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
                Text(
                  'Notes',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: GlassPalette.inkPrimary(ctx),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  sub.notes,
                  style: TextStyle(
                    fontSize: 12,
                    color: GlassPalette.inkSecondary(ctx),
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
    var isResident = false;
    var isLeadership = false;
    var dialogBusy = false;
    String? errorMsg;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          title: Text(
            'Add Officer / User',
            style: TextStyle(
              color: GlassPalette.inkPrimary(ctx),
              fontWeight: FontWeight.w800,
            ),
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
                    dropdownColor: GlassPalette.surfaceDialog(ctx),
                    style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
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
                  DropdownButtonFormField<bool>(
                    initialValue: isResident,
                    dropdownColor: GlassPalette.surfaceDialog(ctx),
                    style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                    decoration: const InputDecoration(
                      labelText: 'Residency',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: false,
                        child: Text('Off School'),
                      ),
                      DropdownMenuItem(
                        value: true,
                        child: Text('On School'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlgState(() => isResident = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<bool>(
                    initialValue: isLeadership,
                    dropdownColor: GlassPalette.surfaceDialog(ctx),
                    style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                    decoration: const InputDecoration(
                      labelText: 'Leadership',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: false,
                        child: Text('No'),
                      ),
                      DropdownMenuItem(
                        value: true,
                        child: Text('Yes'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlgState(() => isLeadership = v);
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
              onPressed: dialogBusy ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.cyan,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: (_busy || dialogBusy)
                  ? null
                  : () async {
                      final name = nameCtrl.text.trim();
                      final email = emailCtrl.text.trim();
                      final pass = passCtrl.text;
                      if (name.isEmpty ||
                          !email.contains('@') ||
                          pass.length < 6) {
                        setDlgState(() {
                          errorMsg =
                              'Enter valid name, email, and 6+ char password.';
                        });
                        return;
                      }
                      final confirmed = await showGlassConfirmDialog(
                        ctx,
                        title: 'Confirm Create User',
                        message:
                            'Create ${role.label} account for $name ($email)?',
                        confirmLabel: 'Create User',
                        confirmColor: GlassPalette.cyan,
                        icon: Icons.person_add_alt_1_rounded,
                      );
                      if (!confirmed || !ctx.mounted) return;
                      setDlgState(() {
                        dialogBusy = true;
                        errorMsg = null;
                      });
                      setState(() => _busy = true);
                      try {
                        await widget.store.createUser(
                          fullName: name,
                          email: email,
                          password: pass,
                          role: role,
                          dutyMode: DutyMode.classAssessment,
                          isResident: isResident,
                          isLeadership: isLeadership,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Successful: Created $name.'),
                            ),
                          );
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          setDlgState(() {
                            dialogBusy = false;
                            errorMsg = 'Failed: $e';
                          });
                        }
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              child: Text((_busy || dialogBusy) ? 'Creating...' : 'Create User'),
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
    var role = user.role;
    var isResident = user.isResident;
    var isLeadership = user.isLeadership;
    var status = user.status;
    var saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          title: Text(
            'Edit User',
            style: TextStyle(
              color: GlassPalette.inkPrimary(ctx),
              fontWeight: FontWeight.w800,
            ),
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
                  if (!user.isOwner) ...[
                    DropdownButtonFormField<UserRole>(
                      initialValue: role == UserRole.superAdmin
                          ? UserRole.admin
                          : role,
                      dropdownColor: GlassPalette.surfaceDialog(ctx),
                      style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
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
                    const SizedBox(height: 6),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Active Status',
                        style: TextStyle(
                          color: GlassPalette.inkPrimary(ctx),
                          fontSize: 13.5,
                        ),
                      ),
                      value: status == AccountStatus.active,
                      onChanged: (v) => setDlgState(() {
                        status =
                            v ? AccountStatus.active : AccountStatus.suspended;
                      }),
                    ),
                  ],
                  const SizedBox(height: 10),
                  DropdownButtonFormField<bool>(
                    initialValue: isResident,
                    dropdownColor: GlassPalette.surfaceDialog(ctx),
                    style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                    decoration: const InputDecoration(
                      labelText: 'Residency',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: false,
                        child: Text('Off School'),
                      ),
                      DropdownMenuItem(
                        value: true,
                        child: Text('On School'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlgState(() => isResident = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<bool>(
                    initialValue: isLeadership,
                    dropdownColor: GlassPalette.surfaceDialog(ctx),
                    style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                    decoration: const InputDecoration(
                      labelText: 'Leadership',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: false,
                        child: Text('No'),
                      ),
                      DropdownMenuItem(
                        value: true,
                        child: Text('Yes'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlgState(() => isLeadership = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: GlassPalette.amber,
                        side: BorderSide(
                          color: GlassPalette.amber.withValues(alpha: 0.55),
                        ),
                      ),
                      onPressed: saving
                          ? null
                          : () async {
                              final ok = await showGlassConfirmDialog(
                                ctx,
                                title: 'Reset Password to 12345678?',
                                message:
                                    'Reset ${user.fullName}\'s login password to default "12345678"? They will need to sign in with 12345678 afterwards.',
                                confirmLabel: 'Reset Password',
                                confirmColor: GlassPalette.amber,
                                icon: Icons.lock_reset_rounded,
                              );
                              if (!ok || !ctx.mounted) return;
                              setDlgState(() => saving = true);
                              try {
                                await widget.store
                                    .resetUserPasswordToDefault(user);
                                if (ctx.mounted) {
                                  setDlgState(() => saving = false);
                                }
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Successful: Password for ${user.fullName} reset to 12345678.',
                                      ),
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (ctx.mounted) {
                                  setDlgState(() => saving = false);
                                }
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Failed: $e')),
                                  );
                                }
                              }
                            },
                      icon: const Icon(Icons.lock_reset_rounded, size: 18),
                      label: const Text(
                        'Reset Password (12345678)',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: GlassPalette.cyan,
                        side: BorderSide(
                          color: GlassPalette.cyan.withValues(alpha: 0.55),
                        ),
                      ),
                      onPressed: saving
                          ? null
                          : () async {
                              final ok = await showGlassConfirmDialog(
                                ctx,
                                title: 'Reset Secret Question?',
                                message:
                                    'Clear ${user.fullName}\'s secret question? They will be asked to set a new one on next login.',
                                confirmLabel: 'Reset Question',
                                confirmColor: GlassPalette.cyan,
                                icon: Icons.help_outline_rounded,
                              );
                              if (!ok || !ctx.mounted) return;
                              setDlgState(() => saving = true);
                              try {
                                await widget.store
                                    .resetUserSecretQuestion(user);
                                if (ctx.mounted) {
                                  setDlgState(() => saving = false);
                                }
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Successful: Secret question reset for ${user.fullName}.',
                                      ),
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (ctx.mounted) {
                                  setDlgState(() => saving = false);
                                }
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Failed: $e')),
                                  );
                                }
                              }
                            },
                      icon: const Icon(Icons.help_outline_rounded, size: 18),
                      label: const Text(
                        'Reset Secret Question',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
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
                      final confirmed = await showGlassConfirmDialog(
                        ctx,
                        title: 'Confirm Update User',
                        message:
                            'Save profile updates for ${nameCtrl.text.trim()} (${role.label})?',
                        confirmLabel: 'Save Changes',
                        confirmColor: GlassPalette.cyan,
                        icon: Icons.manage_accounts_rounded,
                      );
                      if (!confirmed || !ctx.mounted) return;
                      setDlgState(() => saving = true);
                      try {
                        await widget.store.updateUserByAdmin(
                          userId: user.id,
                          fullName: nameCtrl.text.trim(),
                          role: role,
                          dutyMode: user.dutyMode,
                          status: status,
                          phone: '',
                          isResident: isResident,
                          isLeadership: isLeadership,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Successful: Updated ${nameCtrl.text.trim()}.',
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        setDlgState(() => saving = false);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Failed: $e')),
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
    final actionVerb = user.isActive ? 'Suspend' : 'Activate';
    final confirmed = await showGlassConfirmDialog(
      context,
      title: '$actionVerb User?',
      message:
          'Are you sure you want to ${actionVerb.toLowerCase()} ${user.fullName}?',
      confirmLabel: actionVerb,
      confirmColor: user.isActive ? GlassPalette.amber : GlassPalette.emerald,
      icon: user.isActive ? Icons.pause_circle_rounded : Icons.play_circle_rounded,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.store.toggleUserStatus(user);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Successful: ${user.fullName} ${user.isActive ? 'suspended' : 'activated'}.',
            ),
          ),
        );
      }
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
        backgroundColor: GlassPalette.surfaceDialog(ctx),
        title: Text(
          'Delete Directorate Member?',
          style: TextStyle(
            color: GlassPalette.inkPrimary(ctx),
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          'Are you sure you want to permanently remove ${user.fullName} from Auth and all school access?',
          style: TextStyle(color: GlassPalette.inkSecondary(ctx)),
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
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      setState(() => _busy = true);
      try {
        await widget.store.deleteUser(user);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Successful: Deleted ${user.fullName}.')),
          );
        }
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
  }
}
