import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import '../models/phase2_models.dart';
import '../services/web_biometrics.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

const List<String> _kSuggestedSecretQuestions = [
  'What is your favorite animal?',
  'What city were you born in?',
  "What is your mother's maiden name?",
  'What was the name of your primary school?',
];

/// Shared top header matching the clean full-screen Device Setup layout:
/// Logo + Title on the left, 2-step progress pill indicators on the right.
class _SetupHeader extends StatelessWidget {
  const _SetupHeader({
    required this.title,
    required this.activeStep,
    this.showSteps = true,
    this.onBack,
  });

  final String title;
  final int activeStep; // 0 or 1
  final bool showSteps;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
      child: Row(
        children: [
          if (onBack != null) ...[
            IconButton(
              onPressed: onBack,
              icon: Icon(
                Icons.arrow_back_rounded,
                color: GlassPalette.inkPrimary(context),
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
            const SizedBox(width: 6),
          ],
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.asset(
              'web/icons/logo.webp',
              width: 34,
              height: 34,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: GlassPalette.cyan.withValues(alpha: 0.18),
                ),
                child: const Icon(
                  Icons.shield_rounded,
                  color: GlassPalette.cyan,
                  size: 20,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: GlassPalette.inkPrimary(context),
              ),
            ),
          ),
          if (showSteps)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _stepDot(context, active: activeStep == 0),
                const SizedBox(width: 6),
                _stepDot(context, active: activeStep == 1),
              ],
            ),
        ],
      ),
    );
  }

  Widget _stepDot(BuildContext context, {required bool active}) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: active ? 24 : 8,
      height: 8,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: active
            ? GlassPalette.cyan
            : GlassPalette.inkMuted(context).withValues(alpha: 0.45),
      ),
    );
  }
}

/// Centered circular glowing emblem above the headline.
class _SetupHeroEmblem extends StatelessWidget {
  const _SetupHeroEmblem({
    required this.icon,
    required this.color,
  });

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 78,
      height: 78,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: GlassPalette.subtleTileBg(context),
        border: Border.all(
          color: color.withValues(alpha: 0.45),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.28),
            blurRadius: 28,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Icon(
        icon,
        size: 34,
        color: GlassPalette.accentInk(context, color),
      ),
    );
  }
}

/// Full-screen Secret Question onboarding page (matches the Device Setup layout
/// in JC-BEST's glass UI).
class SecretQuestionSetupScreen extends StatefulWidget {
  const SecretQuestionSetupScreen({
    super.key,
    required this.store,
    this.onCompleted,
  });

  final AppraisalStore store;
  final VoidCallback? onCompleted;

  @override
  State<SecretQuestionSetupScreen> createState() =>
      _SecretQuestionSetupScreenState();
}

class _SecretQuestionSetupScreenState extends State<SecretQuestionSetupScreen> {
  final TextEditingController _qCtrl = TextEditingController();
  final TextEditingController _aCtrl = TextEditingController();
  bool _saving = false;
  String? _errorMsg;

  @override
  void dispose() {
    _qCtrl.dispose();
    _aCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final q = _qCtrl.text.trim();
    final a = _aCtrl.text.trim();
    if (q.length < 5) {
      setState(() => _errorMsg = 'Enter a secret question (at least 5 characters).');
      return;
    }
    if (a.length < 2) {
      setState(() => _errorMsg = 'Enter your secret answer.');
      return;
    }
    setState(() {
      _saving = true;
      _errorMsg = null;
    });
    try {
      await widget.store.saveSecretQuestion(question: q, answer: a);
      if (!mounted) return;
      widget.onCompleted?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            const _SetupHeader(
              title: 'Security Setup',
              activeStep: 0,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      children: [
                        const _SetupHeroEmblem(
                          icon: Icons.verified_user_rounded,
                          color: GlassPalette.cyan,
                        ),
                        const SizedBox(height: 18),
                        Text(
                          'Set Account Recovery',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Choose a secret question and answer to recover your account safely',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: GlassPalette.inkMuted(context),
                          ),
                        ),
                        const SizedBox(height: 22),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'SUGGESTED QUESTIONS',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                              color: GlassPalette.inkMuted(context),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: _kSuggestedSecretQuestions.map((sq) {
                            final selected = _qCtrl.text.trim() == sq;
                            return GlassPill(
                              label: sq,
                              color: GlassPalette.cyan,
                              selected: selected,
                              fontSize: 11.5,
                              onTap: _saving
                                  ? null
                                  : () => setState(() {
                                        _qCtrl.text = sq;
                                        _errorMsg = null;
                                      }),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 18),
                        GlassCard(
                          borderRadius: 20,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Secret Question',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: GlassPalette.inkSecondary(context),
                                ),
                              ),
                              const SizedBox(height: 6),
                              GlassTextField(
                                controller: _qCtrl,
                                hint: 'e.g. What is your favorite pet name?',
                                prefixIcon: Icons.help_outline_rounded,
                              ),
                              const SizedBox(height: 14),
                              Text(
                                'Secret Answer',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: GlassPalette.inkSecondary(context),
                                ),
                              ),
                              const SizedBox(height: 6),
                              GlassTextField(
                                controller: _aCtrl,
                                hint: 'Enter your secret answer',
                                prefixIcon: Icons.key_rounded,
                              ),
                              if (_errorMsg != null) ...[
                                const SizedBox(height: 10),
                                Text(
                                  _errorMsg!,
                                  style: const TextStyle(
                                    color: GlassPalette.rose,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Pinned bottom action bar
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: GlassCard(
                    borderRadius: 24,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: GlassPalette.cyan,
                            foregroundColor: GlassPalette.bgDeep,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: _saving ? null : _save,
                          child: _saving
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: GlassPalette.bgDeep,
                                  ),
                                )
                              : const Text(
                                  'Continue',
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                        ),
                        const SizedBox(height: 4),
                        TextButton(
                          onPressed: _saving ? null : () => widget.store.signOut(),
                          child: Text(
                            'Sign Out',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: GlassPalette.accentInk(
                                context,
                                GlassPalette.cyan,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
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

/// Full-screen Device Security / Biometrics Setup page matching the screenshot
/// layout in JC-BEST's glass UI.
class BiometricSetupScreen extends StatefulWidget {
  const BiometricSetupScreen({
    super.key,
    required this.store,
    this.isFirstLogin = false,
    this.initialMode,
    this.onDone,
  });

  final AppraisalStore store;
  final bool isFirstLogin;
  final BiometricLockMode? initialMode;
  final VoidCallback? onDone;

  static Future<bool?> open(
    BuildContext context,
    AppraisalStore store, {
    bool isFirstLogin = false,
    BiometricLockMode? initialMode,
  }) {
    return Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => GlassBackdrop(
          child: BiometricSetupScreen(
            store: store,
            isFirstLogin: isFirstLogin,
            initialMode: initialMode,
          ),
        ),
      ),
    );
  }

  @override
  State<BiometricSetupScreen> createState() => _BiometricSetupScreenState();
}

class _BiometricSetupScreenState extends State<BiometricSetupScreen> {
  late BiometricLockMode _selectedMode;
  final TextEditingController _passCtrl = TextEditingController();
  bool _obscurePass = true;
  bool _submitting = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _selectedMode = widget.initialMode ??
        (widget.store.deviceBiometrics.enabled
            ? widget.store.deviceBiometrics.lockMode
            : BiometricLockMode.every24Hours);
    if (!widget.isFirstLogin && _selectedMode == BiometricLockMode.alwaysOpen) {
      _selectedMode = BiometricLockMode.every24Hours;
    }
  }

  @override
  void dispose() {
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _skip() async {
    if (widget.isFirstLogin) {
      await widget.store.saveDeviceBiometrics(
        const DeviceBiometricSettings(
          onboarded: true,
          enabled: false,
          lockMode: BiometricLockMode.alwaysOpen,
        ),
      );
    }
    if (!mounted) return;
    if (widget.onDone != null) {
      widget.onDone!();
    } else {
      Navigator.of(context).pop(false);
    }
  }

  Future<void> _continue() async {
    final needsBiometricAuth = _selectedMode != BiometricLockMode.alwaysOpen;
    if (!needsBiometricAuth) {
      setState(() => _submitting = true);
      await widget.store.saveDeviceBiometrics(
        const DeviceBiometricSettings(
          onboarded: true,
          enabled: false,
          lockMode: BiometricLockMode.alwaysOpen,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Device lock policy set to Stay Unlocked.'),
        ),
      );
      if (widget.onDone != null) {
        widget.onDone!();
      } else {
        Navigator.of(context).pop(true);
      }
      return;
    }

    final pwd = _passCtrl.text;
    if (pwd.isEmpty) {
      setState(() => _errorMsg = 'Enter your current password to confirm.');
      return;
    }
    setState(() {
      _submitting = true;
      _errorMsg = null;
    });

    try {
      await widget.store.verifyCurrentPassword(pwd);
      bool supported;
      bool ok;
      if (kIsWeb) {
        supported = await WebBiometrics.isAvailable();
        if (!supported) {
          if (!mounted) return;
          setState(() {
            _submitting = false;
            _errorMsg =
                'Device biometrics unavailable in this browser. Choose Stay Unlocked to continue.';
          });
          return;
        }
        final u = widget.store.currentUser;
        ok = await WebBiometrics.registerAndVerify(
          userId: u?.id ?? 'user',
          userName: u?.email ?? 'officer',
        );
      } else {
        final auth = LocalAuthentication();
        supported =
            await auth.canCheckBiometrics || await auth.isDeviceSupported();
        if (!supported) {
          if (!mounted) return;
          setState(() {
            _submitting = false;
            _errorMsg =
                'Device biometrics unavailable on this device. Choose Stay Unlocked to continue.';
          });
          return;
        }
        ok = await auth.authenticate(
          localizedReason: 'Verify biometrics to enable device lock',
          options: const AuthenticationOptions(
            biometricOnly: false,
            stickyAuth: true,
          ),
        );
      }

      if (!ok) {
        if (!mounted) return;
        setState(() {
          _submitting = false;
          _errorMsg = 'Biometric verification was cancelled.';
        });
        return;
      }

      await widget.store.saveDeviceBiometrics(
        DeviceBiometricSettings(
          onboarded: true,
          enabled: true,
          lockMode: _selectedMode,
          lastUnlockedAt: DateTime.now(),
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Device lock enabled: ${_selectedMode.label}.'),
        ),
      );
      if (widget.onDone != null) {
        widget.onDone!();
      } else {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final needsBiometricAuth = _selectedMode != BiometricLockMode.alwaysOpen;
    final deviceLabel = kIsWeb ? 'Web Browser Session' : 'This Device Terminal';

    final orderedPolicies = const [
      (
        mode: BiometricLockMode.alwaysLock,
        title: 'Always Lock',
        desc: 'Require auth on every access.',
        icon: Icons.lock_rounded,
        color: GlassPalette.emerald,
      ),
      (
        mode: BiometricLockMode.every24Hours,
        title: '24-Hour Lock',
        desc: 'Lock after 24h of inactivity.',
        icon: Icons.schedule_rounded,
        color: GlassPalette.cyan,
      ),
      (
        mode: BiometricLockMode.alwaysOpen,
        title: 'Stay Unlocked',
        desc: 'No biometric prompt on return.',
        icon: Icons.bolt_rounded,
        color: GlassPalette.violet,
      ),
    ];

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            _SetupHeader(
              title: 'Device Setup',
              activeStep: 1,
              showSteps: widget.isFirstLogin,
              onBack: widget.isFirstLogin
                  ? null
                  : () => Navigator.of(context).pop(false),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      children: [
                        const _SetupHeroEmblem(
                          icon: Icons.shield_rounded,
                          color: GlassPalette.cyan,
                        ),
                        const SizedBox(height: 18),
                        Text(
                          'Configure Device Security',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Select how this terminal locks between sessions',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: GlassPalette.inkMuted(context),
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Hardware-bound device card
                        GlassCard(
                          borderRadius: 20,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: GlassPalette.cyan
                                      .withValues(alpha: 0.16),
                                ),
                                child: Icon(
                                  kIsWeb
                                      ? Icons.language_rounded
                                      : Icons.smartphone_rounded,
                                  color: GlassPalette.accentInk(
                                    context,
                                    GlassPalette.cyan,
                                  ),
                                  size: 21,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      deviceLabel,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w800,
                                        color: GlassPalette.inkPrimary(context),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Hardware bound session',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: GlassPalette.inkMuted(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),

                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'SUGGESTED SECURITY POLICIES',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                              color: GlassPalette.inkMuted(context),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),

                        ...orderedPolicies.map((p) {
                          final selected = _selectedMode == p.mode;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: _submitting
                                  ? null
                                  : () => setState(() {
                                        _selectedMode = p.mode;
                                        _errorMsg = null;
                                      }),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 14,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(20),
                                  color: selected
                                      ? p.color.withValues(alpha: 0.14)
                                      : GlassPalette.subtleTileBg(context),
                                  border: Border.all(
                                    color: selected
                                        ? p.color.withValues(alpha: 0.72)
                                        : GlassPalette.subtleTileBorder(
                                            context,
                                          ),
                                    width: selected ? 1.5 : 1,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: p.color.withValues(alpha: 0.18),
                                      ),
                                      child: Icon(
                                        p.icon,
                                        color: GlassPalette.accentInk(
                                          context,
                                          p.color,
                                        ),
                                        size: 21,
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            p.title,
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w800,
                                              color: GlassPalette.inkPrimary(
                                                context,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            p.desc,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: GlassPalette.inkMuted(
                                                context,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      width: 28,
                                      height: 28,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: selected
                                            ? p.color
                                            : Colors.transparent,
                                        border: Border.all(
                                          color: selected
                                              ? p.color
                                              : GlassPalette.inkMuted(context)
                                                  .withValues(alpha: 0.5),
                                          width: 1.6,
                                        ),
                                      ),
                                      child: selected
                                          ? const Icon(
                                              Icons.check_rounded,
                                              size: 17,
                                              color: Colors.white,
                                            )
                                          : null,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),

                        if (needsBiometricAuth) ...[
                          const SizedBox(height: 6),
                          GlassCard(
                            borderRadius: 18,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            child: TextField(
                              controller: _passCtrl,
                              obscureText: _obscurePass,
                              enabled: !_submitting,
                              style: TextStyle(
                                color: GlassPalette.inkPrimary(context),
                                fontSize: 14,
                              ),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                hintText: 'Confirm current password',
                                hintStyle: TextStyle(
                                  color: GlassPalette.inkMuted(context),
                                  fontSize: 13,
                                ),
                                prefixIcon: Icon(
                                  Icons.lock_outline_rounded,
                                  color: GlassPalette.inkMuted(context),
                                  size: 19,
                                ),
                                suffixIcon: IconButton(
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
                              ),
                            ),
                          ),
                        ],
                        if (_errorMsg != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _errorMsg!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: GlassPalette.rose,
                              fontSize: 12.2,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Pinned bottom action bar
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: GlassCard(
                    borderRadius: 24,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: GlassPalette.cyan,
                            foregroundColor: GlassPalette.bgDeep,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: _submitting ? null : _continue,
                          child: _submitting
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: GlassPalette.bgDeep,
                                  ),
                                )
                              : const Text(
                                  'Continue',
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                        ),
                        const SizedBox(height: 4),
                        TextButton(
                          onPressed: _submitting ? null : _skip,
                          child: Text(
                            widget.isFirstLogin ? 'Skip for now' : 'Cancel',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: GlassPalette.accentInk(
                                context,
                                GlassPalette.cyan,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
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
