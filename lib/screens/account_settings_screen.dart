import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import '../models/phase2_models.dart';
import '../services/web_biometrics.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/auth_security_widgets.dart';
import '../widgets/glass_widgets.dart';

/// Prompts the user to configure per-device biometrics & lock policy
/// (`Always Open`, `Every 24 Hours`, `Always Lock`) stored strictly on this device.
///
/// Requires the user's account password + device biometric verification whenever
/// enabling `Every 24 Hours` or `Always Lock`.
Future<bool?> showBiometricSetupSheet(
  BuildContext context,
  AppraisalStore store, {
  bool isFirstLogin = false,
  BiometricLockMode? initialMode,
}) {
  BiometricLockMode selectedMode = initialMode ??
      (store.deviceBiometrics.enabled
          ? store.deviceBiometrics.lockMode
          : BiometricLockMode.every24Hours);
  if (!isFirstLogin && selectedMode == BiometricLockMode.alwaysOpen) {
    selectedMode = BiometricLockMode.every24Hours;
  }

  final passCtrl = TextEditingController();
  bool obscurePass = true;
  bool submitting = false;
  String? errorMsg;

  return showDialog<bool>(
    context: context,
    barrierDismissible: !isFirstLogin,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlgState) {
        final needsBiometricAuth =
            selectedMode != BiometricLockMode.alwaysOpen;

        return Dialog(
          backgroundColor: GlassPalette.bgMid,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
              color: GlassPalette.cyan.withValues(alpha: 0.35),
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: GlassPalette.cyan.withValues(alpha: 0.16),
                        ),
                        child: const Icon(
                          Icons.fingerprint_rounded,
                          color: GlassPalette.cyan,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isFirstLogin
                                  ? 'Set Up Device Biometrics'
                                  : 'Configure Biometrics Lock',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Applies only to this unique device (not synced to server).',
                              style: TextStyle(
                                color: GlassPalette.textMuted,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Choose Lock Policy',
                    style: TextStyle(
                      color: GlassPalette.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...BiometricLockMode.values.map((mode) {
                    final active = selectedMode == mode;
                    final IconData icon;
                    final String desc;
                    final Color accent;
                    switch (mode) {
                      case BiometricLockMode.alwaysOpen:
                        icon = Icons.lock_open_rounded;
                        desc = 'Stay signed in cleanly without biometric prompts.';
                        accent = GlassPalette.emerald;
                        break;
                      case BiometricLockMode.every24Hours:
                        icon = Icons.schedule_rounded;
                        desc = 'Verify biometrics once every 24 hours on open.';
                        accent = GlassPalette.cyan;
                        break;
                      case BiometricLockMode.alwaysLock:
                        icon = Icons.lock_rounded;
                        desc = 'Require biometrics every time the app opens.';
                        accent = GlassPalette.violet;
                        break;
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: submitting
                            ? null
                            : () => setDlgState(() {
                                  selectedMode = mode;
                                  errorMsg = null;
                                }),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: active
                                ? accent.withValues(alpha: 0.16)
                                : Colors.white.withValues(alpha: 0.05),
                            border: Border.all(
                              color: active
                                  ? accent.withValues(alpha: 0.75)
                                  : Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                icon,
                                color: active ? accent : GlassPalette.textMuted,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      mode.label,
                                      style: TextStyle(
                                        color: active
                                            ? Colors.white
                                            : GlassPalette.textSecondary,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      desc,
                                      style: const TextStyle(
                                        color: GlassPalette.textMuted,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                active
                                    ? Icons.radio_button_checked_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                color: active ? accent : GlassPalette.textMuted,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                  if (needsBiometricAuth) ...[
                    const SizedBox(height: 6),
                    const Text(
                      'Confirm Account Password',
                      style: TextStyle(
                        color: GlassPalette.textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: Colors.white.withValues(alpha: 0.08),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.18),
                        ),
                      ),
                      child: TextField(
                        controller: passCtrl,
                        obscureText: obscurePass,
                        enabled: !submitting,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: InputDecoration(
                          hintText: 'Enter your current password',
                          hintStyle: const TextStyle(
                            color: GlassPalette.textMuted,
                            fontSize: 13,
                          ),
                          prefixIcon: const Icon(
                            Icons.lock_outline_rounded,
                            color: GlassPalette.textMuted,
                            size: 19,
                          ),
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscurePass
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded,
                              color: GlassPalette.textMuted,
                              size: 19,
                            ),
                            onPressed: () =>
                                setDlgState(() => obscurePass = !obscurePass),
                          ),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      errorMsg!,
                      style: const TextStyle(
                        color: GlassPalette.rose,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: submitting
                            ? null
                            : () async {
                                if (isFirstLogin) {
                                  await store.saveDeviceBiometrics(
                                    const DeviceBiometricSettings(
                                      onboarded: true,
                                      enabled: false,
                                      lockMode: BiometricLockMode.alwaysOpen,
                                    ),
                                  );
                                }
                                if (ctx.mounted) Navigator.pop(ctx, false);
                              },
                        child: Text(isFirstLogin ? 'Skip (Always Open)' : 'Cancel'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GlassPalette.cyan,
                          foregroundColor: GlassPalette.bgDeep,
                        ),
                        onPressed: submitting
                            ? null
                            : () async {
                                if (!needsBiometricAuth) {
                                  setDlgState(() => submitting = true);
                                  await store.saveDeviceBiometrics(
                                    const DeviceBiometricSettings(
                                      onboarded: true,
                                      enabled: false,
                                      lockMode: BiometricLockMode.alwaysOpen,
                                    ),
                                  );
                                  if (ctx.mounted) Navigator.pop(ctx, true);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Successful: Device lock policy set to Always Open.',
                                        ),
                                      ),
                                    );
                                  }
                                  return;
                                }

                                final pwd = passCtrl.text;
                                if (pwd.isEmpty) {
                                  setDlgState(() =>
                                      errorMsg = 'Enter your password first.');
                                  return;
                                }
                                setDlgState(() {
                                  submitting = true;
                                  errorMsg = null;
                                });

                                try {
                                  await store.verifyCurrentPassword(pwd);
                                  bool supported;
                                  bool ok;
                                  if (kIsWeb) {
                                    supported =
                                        await WebBiometrics.isAvailable();
                                    if (!supported) {
                                      setDlgState(() {
                                        submitting = false;
                                        errorMsg =
                                            'Device biometrics (Face ID / Touch ID / Fingerprint) unavailable in this browser.';
                                      });
                                      return;
                                    }
                                    final u = store.currentUser;
                                    ok = await WebBiometrics.registerAndVerify(
                                      userId: u?.id ?? 'user',
                                      userName: u?.email ?? 'officer',
                                    );
                                  } else {
                                    final auth = LocalAuthentication();
                                    supported =
                                        await auth.canCheckBiometrics ||
                                            await auth.isDeviceSupported();
                                    if (!supported) {
                                      setDlgState(() {
                                        submitting = false;
                                        errorMsg =
                                            'Biometrics or device lock is not set up on this device.';
                                      });
                                      return;
                                    }
                                    ok = await auth.authenticate(
                                      localizedReason:
                                          'Verify biometrics to activate ${selectedMode.label}',
                                      options: const AuthenticationOptions(
                                        biometricOnly: false,
                                        stickyAuth: true,
                                      ),
                                    );
                                  }
                                  if (!ok) {
                                    setDlgState(() {
                                      submitting = false;
                                      errorMsg =
                                          'Biometric verification was cancelled.';
                                    });
                                    return;
                                  }
                                  await store.saveDeviceBiometrics(
                                    DeviceBiometricSettings(
                                      onboarded: true,
                                      enabled: true,
                                      lockMode: selectedMode,
                                      lastUnlockedAt: DateTime.now(),
                                    ),
                                  );
                                  if (ctx.mounted) Navigator.pop(ctx, true);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Successful: Biometrics enabled (${selectedMode.label}).',
                                        ),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  setDlgState(() {
                                    submitting = false;
                                    errorMsg = e
                                        .toString()
                                        .replaceFirst('Exception: ', '');
                                  });
                                }
                              },
                        icon: Icon(
                          needsBiometricAuth
                              ? Icons.verified_user_rounded
                              : Icons.check_rounded,
                          size: 18,
                        ),
                        label: Text(
                          submitting
                              ? 'Verifying...'
                              : (needsBiometricAuth
                                  ? 'Verify & Enable'
                                  : 'Save Policy'),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  ).whenComplete(() => passCtrl.dispose());
}

/// User Account screen.
/// Keeps account identity, Admin Panel quick entry, a Settings navigation
/// button (opening [AccountSettingsSubpage]), and centered Sign Out.
class AccountSettingsScreen extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final user = store.currentUser;
        final bio = store.deviceBiometrics;
        final settingsSummary = kIsWeb
            ? 'Password & account security'
            : 'Biometrics (${bio.enabled ? bio.lockMode.label : 'Always Open'}) • Password';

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
                    width: 54,
                    height: 54,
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
                        GlassPill(
                          label: user?.role.label ?? 'Directorate Officer',
                          color: GlassPalette.violet,
                          selected: true,
                          fontSize: 10.5,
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
                (onOpenAdminPanel != null || onExitAdminPanel != null)) ...[
              GlassCard(
                tintColor: GlassPalette.violet,
                tintAlpha: 0.14,
                borderColor: GlassPalette.violet.withValues(alpha: 0.4),
                onTap: onExitAdminPanel ?? onOpenAdminPanel,
                child: Row(
                  children: [
                    Icon(
                      onExitAdminPanel != null
                          ? Icons.exit_to_app_rounded
                          : Icons.admin_panel_settings_rounded,
                      color: GlassPalette.violet,
                      size: 26,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        onExitAdminPanel != null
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

            // Settings Button -> Dedicated Settings Subpage
            GlassCard(
              tintColor: GlassPalette.cyan,
              tintAlpha: 0.08,
              borderColor: GlassPalette.cyan.withValues(alpha: 0.28),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => AccountSettingsSubpage(store: store),
                  ),
                );
              },
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: GlassPalette.cyan.withValues(alpha: 0.15),
                    ),
                    child: const Icon(
                      Icons.settings_rounded,
                      color: GlassPalette.cyan,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Settings',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          settingsSummary,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: GlassPalette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: GlassPalette.textSecondary,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Sign Out (centered)
            GlassCard(
              tintColor: GlassPalette.rose,
              tintAlpha: 0.08,
              borderColor: GlassPalette.rose.withValues(alpha: 0.30),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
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
      },
    );
  }
}

/// Dedicated mobile-style Settings page opened from the Account tab.
/// Manages Password updates and per-device Biometrics & Lock Timing Policy.
class AccountSettingsSubpage extends StatefulWidget {
  const AccountSettingsSubpage({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AccountSettingsSubpage> createState() => _AccountSettingsSubpageState();
}

class _AccountSettingsSubpageState extends State<AccountSettingsSubpage> {
  final TextEditingController _secretAnswerCtrl = TextEditingController();
  final TextEditingController _newPassCtrl = TextEditingController();
  final TextEditingController _confirmPassCtrl = TextEditingController();
  bool _obscurePass = true;
  bool _savingPass = false;

  @override
  void dispose() {
    _secretAnswerCtrl.dispose();
    _newPassCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return Scaffold(
      backgroundColor: GlassPalette.bgDeep,
      body: GlassBackdrop(
        child: SafeArea(
          child: Column(
            children: [
              // Clean glass top bar
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 16, 4),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Expanded(
                      child: Text(
                        'Settings',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: AnimatedBuilder(
                  animation: store,
                  builder: (context, _) {
                    final user = store.currentUser;
                    final bio = store.deviceBiometrics;
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                      children: [
                        // Read-only Account Profile Info
                        GlassCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Account Identity',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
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
                                      'Locked',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: GlassPalette.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Per-Device Biometrics & Lock Policy (Native Mobile + Installed Web App)
                        GlassCard(
                          tintColor: GlassPalette.emerald,
                          tintAlpha: 0.07,
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.fingerprint_rounded,
                                      color: GlassPalette.cyan,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    const Expanded(
                                      child: Text(
                                        'Device Biometrics & Lock',
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                    GlassPill(
                                      label: bio.enabled
                                          ? bio.lockMode.label
                                          : 'Always Open',
                                      color: bio.enabled
                                          ? GlassPalette.emerald
                                          : GlassPalette.amber,
                                      selected: true,
                                      fontSize: 10.5,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Saved locally on this unique device only.',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: GlassPalette.textMuted,
                                  ),
                                ),
                                const SizedBox(height: 6),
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
                                  subtitle: Text(
                                    bio.enabled
                                        ? 'Enabled (${bio.lockMode.label})'
                                        : 'Tap to verify password & set up biometrics',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: GlassPalette.textMuted,
                                    ),
                                  ),
                                  value: bio.enabled,
                                  activeThumbColor: GlassPalette.emerald,
                                  onChanged: (v) async {
                                    if (v) {
                                      await showBiometricSetupSheet(
                                        context,
                                        store,
                                        isFirstLogin: false,
                                      );
                                    } else {
                                      await store.saveDeviceBiometrics(
                                        bio.copyWith(
                                          onboarded: true,
                                          enabled: false,
                                          lockMode: BiometricLockMode.alwaysOpen,
                                        ),
                                      );
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Successful: Biometrics disabled (Always Open).',
                                          ),
                                        ),
                                      );
                                    }
                                  },
                                ),
                                const Divider(color: Colors.white10),
                                const Text(
                                  'Lock Timing Policy',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: GlassPalette.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: BiometricLockMode.values.map((mode) {
                                    final currentMode = bio.enabled
                                        ? bio.lockMode
                                        : BiometricLockMode.alwaysOpen;
                                    final isSelected = currentMode == mode;
                                    return GlassPill(
                                      label: mode.label,
                                      icon: mode == BiometricLockMode.alwaysOpen
                                          ? Icons.lock_open_rounded
                                          : (mode ==
                                                  BiometricLockMode.every24Hours
                                              ? Icons.schedule_rounded
                                              : Icons.lock_rounded),
                                      color: mode == BiometricLockMode.alwaysOpen
                                          ? GlassPalette.emerald
                                          : (mode ==
                                                  BiometricLockMode.every24Hours
                                              ? GlassPalette.cyan
                                              : GlassPalette.violet),
                                      selected: isSelected,
                                      onTap: () => _handlePolicyTap(mode, bio),
                                    );
                                  }).toList(),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 14),

                        // DB-Backed Secret Question & Recovery (All Roles & Platforms)
                        GlassCard(
                          tintColor: GlassPalette.indigo,
                          tintAlpha: 0.08,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.security_rounded,
                                    color: GlassPalette.cyan,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  const Expanded(
                                    child: Text(
                                      'Secret Question & Recovery',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                  GlassPill(
                                    label: (user?.hasSecretQuestion ?? false)
                                        ? 'Configured'
                                        : 'Not Set',
                                    color: (user?.hasSecretQuestion ?? false)
                                        ? GlassPalette.emerald
                                        : GlassPalette.amber,
                                    selected: true,
                                    fontSize: 10.5,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                (user?.hasSecretQuestion ?? false)
                                    ? 'Question: ${user!.secretQuestion}'
                                    : 'No recovery question configured yet.',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: GlassPalette.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Align(
                                alignment: Alignment.centerRight,
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: GlassPalette.cyan,
                                    foregroundColor: GlassPalette.bgDeep,
                                  ),
                                  onPressed: () =>
                                      showChangeSecretQuestionDialog(
                                    context,
                                    store,
                                  ),
                                  icon: const Icon(
                                    Icons.edit_note_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    (user?.hasSecretQuestion ?? false)
                                        ? 'Change Secret Question'
                                        : 'Set Secret Question',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                    ),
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
                              Row(
                                children: [
                                  const Expanded(
                                    child: Text(
                                      'Change Password',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      _obscurePass
                                          ? Icons.visibility_rounded
                                          : Icons.visibility_off_rounded,
                                      color: GlassPalette.textMuted,
                                      size: 19,
                                    ),
                                    onPressed: () => setState(
                                      () => _obscurePass = !_obscurePass,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              if (user?.hasSecretQuestion ?? false) ...[
                                Text(
                                  user!.secretQuestion,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: GlassPalette.cyan,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                GlassTextField(
                                  controller: _secretAnswerCtrl,
                                  hint: 'Secret Answer',
                                  prefixIcon: Icons.key_rounded,
                                ),
                                const SizedBox(height: 10),
                              ],
                              _buildPasswordBox(
                                controller: _newPassCtrl,
                                hint: 'New Password (min 6 characters)',
                                icon: Icons.lock_outline_rounded,
                              ),
                              const SizedBox(height: 10),
                              _buildPasswordBox(
                                controller: _confirmPassCtrl,
                                hint: 'Confirm New Password',
                                icon: Icons.lock_reset_rounded,
                              ),
                              const SizedBox(height: 12),
                              Align(
                                alignment: Alignment.centerRight,
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: GlassPalette.violet,
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed:
                                      _savingPass ? null : _changePassword,
                                  icon: const Icon(
                                    Icons.password_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    _savingPass
                                        ? 'Updating...'
                                        : 'Update Password',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPasswordBox({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
  }) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: Colors.white.withValues(alpha: 0.08),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: TextField(
        controller: controller,
        obscureText: _obscurePass,
        style: const TextStyle(color: Colors.white, fontSize: 14),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(
            color: GlassPalette.textMuted,
            fontSize: 13.5,
          ),
          prefixIcon: Icon(icon, color: GlassPalette.textMuted, size: 19),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 12,
          ),
        ),
      ),
    );
  }

  Future<void> _handlePolicyTap(
    BiometricLockMode mode,
    DeviceBiometricSettings current,
  ) async {
    final store = widget.store;
    if (mode == BiometricLockMode.alwaysOpen) {
      await store.saveDeviceBiometrics(
        current.copyWith(
          onboarded: true,
          enabled: false,
          lockMode: BiometricLockMode.alwaysOpen,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Successful: Lock policy updated to Always Open.'),
        ),
      );
      return;
    }

    if (!current.enabled) {
      // Turning on biometrics for 24 Hours / Always Lock requires password + biometric check.
      await showBiometricSetupSheet(
        context,
        store,
        isFirstLogin: false,
        initialMode: mode,
      );
      return;
    }

    await store.saveDeviceBiometrics(
      current.copyWith(
        onboarded: true,
        enabled: true,
        lockMode: mode,
        lastUnlockedAt: mode == BiometricLockMode.every24Hours &&
                current.lastUnlockedAt == null
            ? DateTime.now()
            : current.lastUnlockedAt,
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Successful: Lock policy updated to ${mode.label}.'),
      ),
    );
  }

  Future<void> _changePassword() async {
    final user = widget.store.currentUser;
    if (user == null || !user.hasSecretQuestion) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Set your Secret Question first before changing password.'),
        ),
      );
      return;
    }
    final ans = _secretAnswerCtrl.text.trim().toLowerCase();
    if (ans.isEmpty || ans != user.secretAnswer.trim().toLowerCase()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed: Incorrect secret answer.')),
      );
      return;
    }
    final p1 = _newPassCtrl.text;
    final p2 = _confirmPassCtrl.text;
    if (p1.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed: Password must be at least 6 characters.'),
        ),
      );
      return;
    }
    if (p1 != p2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed: Passwords do not match.')),
      );
      return;
    }
    setState(() => _savingPass = true);
    try {
      await widget.store.changePassword(p1);
      _secretAnswerCtrl.clear();
      _newPassCtrl.clear();
      _confirmPassCtrl.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Successful: Password updated.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingPass = false);
    }
  }
}
