import 'package:flutter/material.dart';
import '../models/phase2_models.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/user_avatar.dart';

/// Admin User & Directorate Management screen backed by the `admin-manage-user`
/// Supabase Edge Function (Add User, Suspend/Reactivate, Delete).
class AdminUsersScreen extends StatefulWidget {
  const AdminUsersScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends State<AdminUsersScreen> {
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
    final filtered = store.allProfiles.where((p) {
      if (query.isEmpty) return true;
      return p.fullName.toLowerCase().contains(query) ||
          p.email.toLowerCase().contains(query);
    }).toList();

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
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Add Directorate Auth User',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Creates a Supabase Auth user (or links an existing JC-BEST auth email) to the Appraisal app with Control Room or Class Assessment duty.',
                          style: TextStyle(
                            fontSize: 12,
                            color: GlassPalette.inkSecondary(context),
                          ),
                        ),
                      ],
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
                      'Add Auth User',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GlassTextField(
                controller: _searchCtrl,
                hint: 'Search officer by name or email...',
                prefixIcon: Icons.search_rounded,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (filtered.isEmpty)
          GlassCard(
            child: Text(
              'No user profiles found. Tap "Add User" to create your Directorate officers.',
              style: TextStyle(color: GlassPalette.inkSecondary(context)),
            ),
          )
        else
          ...filtered.map((user) {
            final isProtected = user.id == store.currentUser?.id || user.isOwner;
            final showAsAdmin =
                user.isAdmin && !(user.isOwner && store.currentUser?.isOwner != true);
            final statusColor =
                user.isSuspended ? GlassPalette.rose : GlassPalette.emerald;
            final roleColor =
                showAsAdmin ? GlassPalette.amber : GlassPalette.cyan;

            return GlassCard(
              margin: const EdgeInsets.only(bottom: 10),
              tintColor: user.isSuspended ? GlassPalette.rose : null,
              tintAlpha: user.isSuspended ? 0.10 : 0.08,
              borderColor: user.isSuspended
                  ? GlassPalette.rose.withValues(alpha: 0.35)
                  : GlassPalette.subtleTileBorder(context),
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
                                fontSize: 12,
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
                    runSpacing: 8,
                    children: [
                      GlassPill(
                        label: user.displayRoleLabelFor(store.currentUser),
                        icon: showAsAdmin
                            ? Icons.verified_user_rounded
                            : Icons.badge_rounded,
                        color: roleColor,
                        fontSize: 11,
                      ),
                      GlassPill(
                        label:
                            '${user.dutyMode.label} (${user.dutyMode.minQuota}-${user.dutyMode.maxQuota}/day)',
                        icon: user.dutyMode == DutyMode.controlRoom
                            ? Icons.videocam_rounded
                            : Icons.class_rounded,
                        color: GlassPalette.violet,
                        fontSize: 11,
                      ),
                      GlassPill(
                        label: store.hasSecretKeyConfigured(user)
                            ? 'Secret Key Set'
                            : 'No Secret Key',
                        icon: Icons.key_rounded,
                        color: store.hasSecretKeyConfigured(user)
                            ? GlassPalette.emerald
                            : GlassPalette.amber,
                        fontSize: 11,
                      ),
                    ],
                  ),
                  if (!isProtected) ...[
                    Divider(
                      height: 20,
                      color: GlassPalette.dividerColor(context),
                    ),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        GlassPill(
                          label: 'Reset Secret',
                          icon: Icons.lock_reset_rounded,
                          color: GlassPalette.cyan,
                          onTap: _busy
                              ? null
                              : () => _confirmResetSecret(context, user),
                        ),
                        GlassPill(
                          label: user.isActive ? 'Suspend' : 'Reactivate',
                          icon: user.isActive
                              ? Icons.pause_circle_outline_rounded
                              : Icons.play_circle_outline_rounded,
                          color: user.isActive
                              ? GlassPalette.amber
                              : GlassPalette.emerald,
                          selected: true,
                          onTap: _busy
                              ? null
                              : () => _toggleStatus(context, user),
                        ),
                        GlassPill(
                          label: 'Delete',
                          icon: Icons.delete_outline_rounded,
                          color: GlassPalette.rose,
                          onTap: _busy
                              ? null
                              : () => _confirmDelete(context, user),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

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
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleStatus(BuildContext context, UserProfile user) async {
    setState(() => _busy = true);
    try {
      await widget.store.toggleUserStatus(user);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${user.fullName} is now ${user.isActive ? 'Suspended' : 'Active'}.',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _confirmDelete(BuildContext context, UserProfile user) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: GlassPalette.surfaceDialog(ctx),
        title: Text(
          'Delete User Account?',
          style: TextStyle(
            color: GlassPalette.inkPrimary(ctx),
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          'Permanently delete ${user.fullName} (${user.email})? Historical assessments will remain preserved for appraisal calculations.',
          style: TextStyle(color: GlassPalette.inkSecondary(ctx)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: GlassPalette.rose,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              setState(() => _busy = true);
              try {
                await widget.store.deleteUser(user);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Deleted ${user.fullName}.')),
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Error: $e')),
                  );
                }
              } finally {
                if (mounted) setState(() => _busy = false);
              }
            },
            child: const Text('Delete Permanently'),
          ),
        ],
      ),
    );
  }

  void _showAddUserDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    var role = UserRole.directorate;
    var dutyMode = DutyMode.classAssessment;
    String? dialogErr;
    var submitting = false;

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          title: Text(
            'Add Directorate Auth User',
            style: TextStyle(
              color: GlassPalette.inkPrimary(ctx),
              fontWeight: FontWeight.w800,
            ),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (dialogErr != null) ...[
                  Text(
                    dialogErr!,
                    style: const TextStyle(
                      color: GlassPalette.rose,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                GlassTextField(
                  controller: nameCtrl,
                  hint: 'Full Name (e.g. IFEANYI OKEKE)',
                  prefixIcon: Icons.person_outline_rounded,
                ),
                const SizedBox(height: 8),
                GlassTextField(
                  controller: emailCtrl,
                  hint: 'Email (e.g. ifeanyi@jcbest.edu.ng)',
                  prefixIcon: Icons.email_outlined,
                  keyboardType: TextInputType.emailAddress,
                ),
                const SizedBox(height: 8),
                GlassTextField(
                  controller: passCtrl,
                  hint: 'Temporary Password (min 6 chars)',
                  prefixIcon: Icons.lock_outline_rounded,
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<UserRole>(
                  initialValue: role,
                  dropdownColor: GlassPalette.surfaceDialog(ctx),
                  style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                  decoration: InputDecoration(
                    labelText: 'Appraisal App Role',
                    labelStyle: TextStyle(color: GlassPalette.inkMuted(ctx)),
                  ),
                  items: const [UserRole.directorate, UserRole.admin]
                      .map(
                        (r) => DropdownMenuItem(value: r, child: Text(r.label)),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => role = v);
                  },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<DutyMode>(
                  initialValue: dutyMode,
                  dropdownColor: GlassPalette.surfaceDialog(ctx),
                  style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                  decoration: InputDecoration(
                    labelText: 'Assessment Duty Tag',
                    labelStyle: TextStyle(color: GlassPalette.inkMuted(ctx)),
                  ),
                  items: DutyMode.values
                      .map(
                        (d) => DropdownMenuItem(
                          value: d,
                          child: Text('${d.label} (${d.minQuota}-${d.maxQuota}/day)'),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => dutyMode = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.cyan,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: submitting
                  ? null
                  : () async {
                      final fullName = nameCtrl.text.trim();
                      final email = emailCtrl.text.trim();
                      final password = passCtrl.text;
                      if (fullName.isEmpty ||
                          !email.contains('@') ||
                          password.length < 6) {
                        setDialogState(() {
                          dialogErr =
                              'Provide full name, valid email, and password (6+ chars).';
                        });
                        return;
                      }
                      setDialogState(() {
                        submitting = true;
                        dialogErr = null;
                      });
                      try {
                        await widget.store.createUser(
                          fullName: fullName,
                          email: email,
                          password: password,
                          role: role,
                          dutyMode: dutyMode,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Created user ${fullName.toUpperCase()}.',
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() {
                          submitting = false;
                          dialogErr = e.toString().replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: Text(submitting ? 'Creating...' : 'Create User'),
            ),
          ],
        ),
      ),
    );
  }
}
