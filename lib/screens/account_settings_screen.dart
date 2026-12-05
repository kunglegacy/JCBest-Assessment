import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import '../models/phase2_models.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// User Account & Settings Screen.
/// - Profile (Full Name locked for Directorate Officers — Admin-only in Officers tab)
/// - Change Password & Mobile/Tablet Biometrics Lock
/// - Admin Panel launch button on Mobile/Tablet
/// - Sign Out / Exit Admin Panel
class AccountSettingsScreen extends StatefulWidget {
  const AccountSettingsScreen({
    super.key,
    required this.store,
    this.onOpenAdminPanel,
    this.onExitAdminPanel,
  });

  final AppraisalStore store;
  final VoidCallback? onOpenAdminPanel;
  final VoidCallback? onExitAdminPanel;

  @override
  State<AccountSettingsScreen> createState() => _AccountSettingsScreenState();
}

class _AccountSettingsScreenState extends State<AccountSettingsScreen> {
  late TextEditingController _nameCtrl;
  late TextEditingController _phoneCtrl;
  final TextEditingController _newPassCtrl = TextEditingController();
  final TextEditingController _confirmPassCtrl = TextEditingController();
  late bool _biometricsEnabled;
  bool _savingProfile = false;
  bool _savingPass = false;

  @override
  void initState() {
    super.initState();
    final user = widget.store.currentUser;
    _nameCtrl = TextEditingController(text: user?.fullName ?? '');
    _phoneCtrl = TextEditingController(text: user?.phone ?? '');
    _biometricsEnabled = user?.biometricsEnabled ?? false;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _newPassCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final user = store.currentUser;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        // Identity Header
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.11,
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [GlassPalette.cyan, GlassPalette.violet],
                  ),
                ),
                child: Center(
                  child: Text(
                    (user?.fullName.isNotEmpty ?? false)
                        ? user!.fullName[0]
                        : 'U',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user?.fullName ?? '',
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      user?.email ?? '',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: GlassPalette.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        GlassPill(
                          label: user?.role.label ?? 'Directorate Officer',
                          color: GlassPalette.violet,
                          selected: true,
                          fontSize: 10.5,
                        ),
                        if (user != null)
                          GlassPill(
                            label: user.dutyMode.label,
                            color: GlassPalette.cyan,
                            fontSize: 10.5,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Admin Panel Entry Card (Mobile & Tablet access via Account)
        if (store.isAdmin &&
            (widget.onOpenAdminPanel != null ||
                widget.onExitAdminPanel != null)) ...[
          GlassCard(
            tintColor: GlassPalette.violet,
            tintAlpha: 0.14,
            borderColor: GlassPalette.violet.withValues(alpha: 0.4),
            onTap: widget.onExitAdminPanel ?? widget.onOpenAdminPanel,
            child: Row(
              children: [
                Icon(
                  widget.onExitAdminPanel != null
                      ? Icons.exit_to_app_rounded
                      : Icons.admin_panel_settings_rounded,
                  color: GlassPalette.violet,
                  size: 26,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.onExitAdminPanel != null
                        ? 'Exit Admin Panel'
                        : 'Open Admin Panel',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: GlassPalette.textSecondary,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Profile & Security Preferences
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Profile & Security',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 10),
              if (user?.isAdmin ?? false)
                GlassTextField(
                  controller: _nameCtrl,
                  hint: 'Full Name',
                  prefixIcon: Icons.person_outline_rounded,
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: Colors.white.withValues(alpha: 0.05),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.12),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.lock_outline_rounded,
                        size: 18,
                        color: GlassPalette.textMuted,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          user?.fullName ?? '',
                          style: const TextStyle(
                            color: GlassPalette.textSecondary,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const Text(
                        'Admin Managed',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: GlassPalette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              GlassTextField(
                controller: _phoneCtrl,
                hint: 'Phone Number (optional)',
                prefixIcon: Icons.phone_outlined,
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 10),
              if (!kIsWeb) ...[
                const Divider(color: Colors.white10),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Biometrics Lock',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  subtitle: const Text(
                    'Require device biometrics / passkey unlock on mobile & tablet',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: GlassPalette.textMuted,
                    ),
                  ),
                  value: _biometricsEnabled,
                  activeThumbColor: GlassPalette.emerald,
                  onChanged: (v) async {
                    if (v) {
                      final auth = LocalAuthentication();
                      final supported = await auth.canCheckBiometrics ||
                          await auth.isDeviceSupported();
                      if (!supported) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Biometrics not supported or not enrolled on this device.',
                            ),
                          ),
                        );
                        return;
                      }
                      final ok = await auth.authenticate(
                        localizedReason:
                            'Verify biometrics to enable Biometrics Lock',
                        options: const AuthenticationOptions(
                          biometricOnly: false,
                          stickyAuth: true,
                        ),
                      );
                      if (!ok || !mounted) return;
                    }
                    setState(() => _biometricsEnabled = v);
                  },
                ),
              ],
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GlassPalette.cyan,
                    foregroundColor: GlassPalette.bgDeep,
                  ),
                  onPressed: _savingProfile ? null : _saveProfile,
                  icon: const Icon(Icons.save_rounded, size: 18),
                  label: Text(
                    _savingProfile ? 'Saving...' : 'Save Profile Settings',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Change Password
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Change Password',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 10),
              GlassTextField(
                controller: _newPassCtrl,
                hint: 'New Password (min 6 characters)',
                prefixIcon: Icons.lock_outline_rounded,
              ),
              const SizedBox(height: 10),
              GlassTextField(
                controller: _confirmPassCtrl,
                hint: 'Confirm New Password',
                prefixIcon: Icons.lock_reset_rounded,
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GlassPalette.violet,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _savingPass ? null : _changePassword,
                  icon: const Icon(Icons.password_rounded, size: 18),
                  label: Text(
                    _savingPass ? 'Updating...' : 'Update Password',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Sign Out
        GlassCard(
          tintColor: GlassPalette.rose,
          tintAlpha: 0.08,
          borderColor: GlassPalette.rose.withValues(alpha: 0.30),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              GlassPill(
                label: 'Sign Out',
                icon: Icons.logout_rounded,
                color: GlassPalette.rose,
                selected: true,
                onTap: () => store.signOut(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _saveProfile() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    setState(() => _savingProfile = true);
    try {
      await widget.store.updateOwnProfile(
        fullName: name,
        phone: _phoneCtrl.text.trim(),
        biometricsEnabled: _biometricsEnabled,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile & biometrics settings saved.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _changePassword() async {
    final p1 = _newPassCtrl.text;
    final p2 = _confirmPassCtrl.text;
    if (p1.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password must be at least 6 characters.')),
      );
      return;
    }
    if (p1 != p2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Passwords do not match.')),
      );
      return;
    }
    setState(() => _savingPass = true);
    try {
      await widget.store.changePassword(p1);
      _newPassCtrl.clear();
      _confirmPassCtrl.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Password updated successfully.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Password update failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingPass = false);
    }
  }
}
