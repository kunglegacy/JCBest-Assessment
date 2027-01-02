import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../services/pwa_display_helper.dart';
import 'android_app_download_screen.dart';
import 'package:image_picker/image_picker.dart';
import 'package:local_auth/local_auth.dart';
import '../models/phase2_models.dart';
import '../services/device_notification_bridge.dart';
import '../services/web_biometrics.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/auth_security_widgets.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/user_avatar.dart';
import 'password_reset_screen.dart';
import 'device_security_setup_screen.dart';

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
  return BiometricSetupScreen.open(
    context,
    store,
    isFirstLogin: isFirstLogin,
    initialMode: initialMode,
  );
}

Future<bool?> _legacyShowBiometricSetupDialog(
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
    builder: (ctx) => PopScope(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop && isFirstLogin && !store.deviceBiometrics.onboarded) {
          store.saveDeviceBiometrics(
            const DeviceBiometricSettings(
              onboarded: true,
              enabled: false,
              lockMode: BiometricLockMode.alwaysOpen,
            ),
          );
        }
      },
      child: StatefulBuilder(
      builder: (ctx, setDlgState) {
        final needsBiometricAuth =
            selectedMode != BiometricLockMode.alwaysOpen;

        return Dialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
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
                        child: Icon(
                          Icons.fingerprint_rounded,
                          color: GlassPalette.accentInk(
                            context,
                            GlassPalette.cyan,
                          ),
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
                              style: TextStyle(
                                color: GlassPalette.inkPrimary(ctx),
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Applies only to this unique device (not synced to server).',
                              style: TextStyle(
                                color: GlassPalette.inkMuted(ctx),
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Choose Lock Policy',
                    style: TextStyle(
                      color: GlassPalette.inkSecondary(ctx),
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
                                : GlassPalette.subtleTileBg(ctx),
                            border: Border.all(
                              color: active
                                  ? GlassPalette.accentInk(ctx, accent)
                                      .withValues(alpha: 0.75)
                                  : GlassPalette.subtleTileBorder(ctx),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                icon,
                                color: active
                                    ? GlassPalette.accentInk(ctx, accent)
                                    : GlassPalette.inkMuted(ctx),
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
                                            ? GlassPalette.inkPrimary(ctx)
                                            : GlassPalette.inkSecondary(ctx),
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      desc,
                                      style: TextStyle(
                                        color: GlassPalette.inkMuted(ctx),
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
                                color: active
                                    ? GlassPalette.accentInk(ctx, accent)
                                    : GlassPalette.inkMuted(ctx),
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
                    Text(
                      'Confirm Account Password',
                      style: TextStyle(
                        color: GlassPalette.inkSecondary(ctx),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: GlassPalette.subtleTileBg(ctx),
                        border: Border.all(
                          color: GlassPalette.subtleTileBorder(ctx),
                        ),
                      ),
                      child: TextField(
                        controller: passCtrl,
                        obscureText: obscurePass,
                        enabled: !submitting,
                        style: TextStyle(
                          color: GlassPalette.inkPrimary(ctx),
                          fontSize: 14,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Enter your current password',
                          hintStyle: TextStyle(
                            color: GlassPalette.inkMuted(ctx),
                            fontSize: 13,
                          ),
                          prefixIcon: Icon(
                            Icons.lock_outline_rounded,
                            color: GlassPalette.inkMuted(ctx),
                            size: 19,
                          ),
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscurePass
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded,
                              color: GlassPalette.inkMuted(ctx),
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
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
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
                          child: Text(
                            isFirstLogin ? 'Skip (Always Open)' : 'Cancel',
                          ),
                        ),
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
                ),
              ],
            ),
          ),
        ),
      );
      },
      ),
    ),
  ).whenComplete(() => passCtrl.dispose());
}

/// User Account screen.
/// Keeps account identity (with synced Compliance profile picture), Admin Panel
/// quick entry, a Settings navigation button, and centered Sign Out.
class AccountSettingsScreen extends StatefulWidget {
  const AccountSettingsScreen({
    super.key,
    required this.store,
    this.onOpenAdminPanel,
    this.onExitAdminPanel,
    this.onOpenAdminAssess,
  });

  final AppraisalStore store;
  final VoidCallback? onOpenAdminPanel;
  final VoidCallback? onExitAdminPanel;
  final VoidCallback? onOpenAdminAssess;

  @override
  State<AccountSettingsScreen> createState() => _AccountSettingsScreenState();
}

class _AccountSettingsScreenState extends State<AccountSettingsScreen> {
  bool _uploadingAvatar = false;

  Future<void> _pickAndUploadAvatar() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 640,
        maxHeight: 640,
        imageQuality: 85,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() => _uploadingAvatar = true);
      await widget.store.uploadOwnAvatar(bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Profile photo synced across Appraisal & Compliance.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not update photo: ${e.toString().replaceFirst('Exception: ', '')}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final onOpenAdminPanel = widget.onOpenAdminPanel;
    final onExitAdminPanel = widget.onExitAdminPanel;
    final onOpenAdminAssess = widget.onOpenAdminAssess;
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
            // Identity Header with synced Compliance profile picture
            GlassCard(
              tintColor: GlassPalette.cyan,
              tintAlpha: 0.11,
              child: Row(
                children: [
                  UserAvatar(
                    user: user,
                    imageUrl: store.resolvedAvatarUrlFor(user),
                    size: 56,
                    showCameraBadge: true,
                    isUploading: _uploadingAvatar,
                    onTap: _pickAndUploadAvatar,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user?.fullName ?? '',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        Text(
                          user?.email ?? '',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: GlassPalette.inkSecondary(context),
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

            // Admin Officer Assessment Entry Card (Mobile & Tablet access)
            if (store.isAdmin && onOpenAdminAssess != null) ...[
              GlassCard(
                tintColor: GlassPalette.cyan,
                tintAlpha: 0.14,
                borderColor: GlassPalette.cyan.withValues(alpha: 0.4),
                onTap: onOpenAdminAssess,
                child: Row(
                  children: [
                    Icon(
                      Icons.assignment_turned_in_rounded,
                      color: GlassPalette.accentInk(
                        context,
                        GlassPalette.cyan,
                      ),
                      size: 26,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Assess for Officer',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.inkPrimary(context),
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: GlassPalette.inkSecondary(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Admin Panel Entry Card (Super Admin / Owner only)
            if ((store.currentUser?.isSuperAdmin ?? false) &&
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
                      color: GlassPalette.accentInk(
                        context,
                        GlassPalette.violet,
                      ),
                      size: 26,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        onExitAdminPanel != null
                            ? 'Exit Admin Panel'
                            : 'Open Admin Panel',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.inkPrimary(context),
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: GlassPalette.inkSecondary(context),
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
                    child: Icon(
                      Icons.settings_rounded,
                      color: GlassPalette.accentInk(context, GlassPalette.cyan),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Settings',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          settingsSummary,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: GlassPalette.inkMuted(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: GlassPalette.inkSecondary(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            if (kIsWeb && !isStandalonePwa() && !isIosBrowser()) ...[
              GlassCard(
                key: const ValueKey('android_app_download_card'),
                tintColor: GlassPalette.emerald,
                tintAlpha: 0.08,
                borderColor: GlassPalette.emerald.withValues(alpha: 0.30),
                onTap: () => AndroidAppDownloadScreen.open(context, store),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: GlassPalette.emerald.withValues(alpha: 0.16),
                      ),
                      child: Icon(
                        Icons.android_rounded,
                        size: 22,
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.emerald,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Android App',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Download APK & install instructions',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: GlassPalette.inkMuted(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: GlassPalette.inkSecondary(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Sign Out (centered)
            GlassCard(
              key: const ValueKey('account_sign_out_card'),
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
  bool _notifGranted = false;

  @override
  void initState() {
    super.initState();
    _refreshNotifState();
  }

  Future<void> _refreshNotifState() async {
    final granted = await DeviceNotificationBridge.isPermissionGranted();
    if (mounted) {
      setState(() => _notifGranted = granted);
    }
  }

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
      backgroundColor: GlassPalette.isLight(context)
          ? GlassPalette.lightBgTop
          : GlassPalette.bgDeep,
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
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'Settings',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.inkPrimary(context),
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
                              Text(
                                'Account Identity',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: GlassPalette.inkPrimary(context),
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
                                  color: GlassPalette.subtleTileBg(context),
                                  border: Border.all(
                                    color:
                                        GlassPalette.subtleTileBorder(context),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.lock_outline_rounded,
                                      size: 18,
                                      color: GlassPalette.inkMuted(context),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        user?.fullName ?? '',
                                        style: TextStyle(
                                          color:
                                              GlassPalette.inkSecondary(context),
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      'Locked',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: GlassPalette.inkMuted(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Appearance: Light / System / Dark selector
                        GlassCard(
                          tintColor: GlassPalette.violet,
                          tintAlpha: 0.08,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.palette_rounded,
                                        color: GlassPalette.accentInk(
                                          context,
                                          GlassPalette.violet,
                                        ),
                                        size: 20,
                                      ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Appearance',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: GlassPalette.inkPrimary(context),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Choose soft Light Mode, match your device (System), or Dark Mode.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: GlassPalette.inkMuted(context),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  GlassPill(
                                    label: 'Light',
                                    icon: Icons.light_mode_rounded,
                                    color: GlassPalette.amber,
                                    selected: store.themeMode == ThemeMode.light,
                                    onTap: () =>
                                        store.setThemeMode(ThemeMode.light),
                                  ),
                                  GlassPill(
                                    label: 'System',
                                    icon: Icons.brightness_auto_rounded,
                                    color: GlassPalette.cyan,
                                    selected:
                                        store.themeMode == ThemeMode.system,
                                    onTap: () =>
                                        store.setThemeMode(ThemeMode.system),
                                  ),
                                  GlassPill(
                                    label: 'Dark',
                                    icon: Icons.dark_mode_rounded,
                                    color: GlassPalette.violet,
                                    selected: store.themeMode == ThemeMode.dark,
                                    onTap: () =>
                                        store.setThemeMode(ThemeMode.dark),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Per-Device OS Notifications (Android + Browser / PWA)
                        GlassCard(
                          tintColor: _notifGranted
                              ? GlassPalette.emerald
                              : GlassPalette.cyan,
                          tintAlpha: 0.08,
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Device OS Notifications',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: GlassPalette.inkPrimary(context),
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _notifGranted
                                          ? 'Active on this device for assessment reminders, missed reports, unlocks, and reviews.'
                                          : 'Enable system notifications on this device for timely reminders and alerts.',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: GlassPalette.inkSecondary(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              GlassPill(
                                label: _notifGranted ? 'Active' : 'Enable',
                                icon: _notifGranted
                                    ? Icons.check_circle_rounded
                                    : Icons.notifications_active_outlined,
                                color: _notifGranted
                                    ? GlassPalette.emerald
                                    : GlassPalette.cyan,
                                selected: true,
                                onTap: () async {
                                  final granted = await DeviceNotificationBridge
                                      .requestPermission();
                                  await _refreshNotifState();
                                  if (granted) {
                                    await store.evaluateNotificationsNow();
                                  }
                                },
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
                                    Icon(
                                      Icons.fingerprint_rounded,
                                      color: GlassPalette.accentInk(
                                        context,
                                        GlassPalette.cyan,
                                      ),
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Device Biometrics & Lock',
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          color:
                                              GlassPalette.inkPrimary(context),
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
                                Text(
                                  'Saved locally on this unique device only.',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: GlassPalette.inkMuted(context),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                SwitchListTile.adaptive(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    'Biometrics Lock',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: GlassPalette.inkPrimary(context),
                                    ),
                                  ),
                                  subtitle: Text(
                                    bio.enabled
                                        ? 'Enabled (${bio.lockMode.label})'
                                        : 'Tap to verify password & set up biometrics',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: GlassPalette.inkMuted(context),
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
                                Divider(
                                  color: GlassPalette.dividerColor(context),
                                ),
                                Text(
                                  'Lock Timing Policy',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: GlassPalette.inkSecondary(context),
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
                                  Icon(
                                    Icons.security_rounded,
                                    color: GlassPalette.accentInk(
                                      context,
                                      GlassPalette.cyan,
                                    ),
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Secret Question & Recovery',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: GlassPalette.inkPrimary(context),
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
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: GlassPalette.inkSecondary(context),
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
                                  Expanded(
                                    child: Text(
                                      'Change Password',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: GlassPalette.inkPrimary(context),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      _obscurePass
                                          ? Icons.visibility_rounded
                                          : Icons.visibility_off_rounded,
                                      color: GlassPalette.inkMuted(context),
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
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: GlassPalette.accentInk(
                                      context,
                                      GlassPalette.cyan,
                                    ),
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
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.end,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: () => PasswordResetScreen.open(
                                      context,
                                      store,
                                      prefillEmail: user?.email ?? '',
                                    ),
                                    icon: const Icon(
                                      Icons.mark_email_read_rounded,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Reset via Secret / Email Code',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  ElevatedButton.icon(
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
                                ],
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
        color: GlassPalette.subtleTileBg(context),
        border: Border.all(color: GlassPalette.subtleTileBorder(context)),
      ),
      child: TextField(
        controller: controller,
        obscureText: _obscurePass,
        style: TextStyle(color: GlassPalette.inkPrimary(context), fontSize: 14),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            color: GlassPalette.inkMuted(context),
            fontSize: 13.5,
          ),
          prefixIcon: Icon(
            icon,
            color: GlassPalette.inkMuted(context),
            size: 19,
          ),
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
    final ans = _secretAnswerCtrl.text.trim();
    if (ans.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed: Enter your secret answer.')),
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
      if (widget.store.offlineTestMode) {
        if (ans.toLowerCase() != user.secretAnswer.trim().toLowerCase()) {
          throw Exception('Incorrect secret answer.');
        }
        await widget.store.changePassword(p1);
      } else {
        await widget.store.changePasswordWithSecret(
          secretAnswer: ans,
          newPassword: p1,
        );
      }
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
          SnackBar(
            content: Text('Failed: ${e.toString().replaceFirst('Exception: ', '')}'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _savingPass = false);
    }
  }
}
