import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/eight_digit_otp_input.dart';
import '../widgets/glass_widgets.dart';

/// Unified Password Reset & Change Screen matching Note Checking design:
/// - Segmented switcher: `Secret Code` | `Email Code`
/// - 8-digit segmented OTP box `[4] · [4]`
/// - 2:00 (`M:SS`) resend countdown timer
/// - Max 3 OTP sends per 24h (email + browser/device) with retry hours
/// - Locked email field when signed in
class PasswordResetScreen extends StatefulWidget {
  const PasswordResetScreen({
    super.key,
    required this.store,
    this.prefillEmail = '',
  });

  final AppraisalStore store;
  final String prefillEmail;

  static Future<void> open(
    BuildContext context,
    AppraisalStore store, {
    String prefillEmail = '',
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PasswordResetScreen(
          store: store,
          prefillEmail: prefillEmail,
        ),
      ),
    );
  }

  @override
  State<PasswordResetScreen> createState() => _PasswordResetScreenState();
}

class _PasswordResetScreenState extends State<PasswordResetScreen> {
  // 0 = Secret Code | 1 = Email Code
  int _method = 0;
  late final TextEditingController _emailCtrl;
  final TextEditingController _answerCtrl = TextEditingController();
  final TextEditingController _otpCtrl = TextEditingController();
  final TextEditingController _newPassCtrl = TextEditingController();
  final TextEditingController _confirmPassCtrl = TextEditingController();

  static const int _resendCooldownSeconds = 120;
  bool _busy = false;
  bool _obscureAnswer = true;
  bool _obscurePass = true;
  String? _loadedQuestion;
  bool _lookedUp = false;
  bool _otpSent = false;
  int _resendSecondsLeft = 0;
  Timer? _resendTimer;
  int _failedAttempts = 0;
  String? _error;
  String? _success;

  bool get _isSignedIn => widget.store.currentUser != null;

  String get _effectiveEmail => _isSignedIn
      ? widget.store.currentUser!.email.trim().toLowerCase()
      : _emailCtrl.text.trim().toLowerCase();

  String _formatCountdown(int seconds) {
    final m = seconds ~/ 60;
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _startResendCooldown() {
    _resendTimer?.cancel();
    setState(() => _resendSecondsLeft = _resendCooldownSeconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendSecondsLeft <= 1) {
        timer.cancel();
        setState(() => _resendSecondsLeft = 0);
      } else {
        setState(() => _resendSecondsLeft--);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    final me = widget.store.currentUser;
    _emailCtrl = TextEditingController(
      text: me != null ? me.email : widget.prefillEmail.trim(),
    );
    if (me != null && me.hasSecretQuestion) {
      _loadedQuestion = me.secretQuestion;
      _lookedUp = true;
    }
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _emailCtrl.dispose();
    _answerCtrl.dispose();
    _otpCtrl.dispose();
    _newPassCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _lookupQuestion() async {
    final email = _effectiveEmail;
    if (!email.contains('@')) {
      setState(() => _error = 'Enter your official school email address.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    try {
      final res = await widget.store.getSecretQuestionByEmail(email);
      final found = res['found'] == true;
      final hasQ = res['has_question'] == true;
      final status = (res['status'] ?? 'active').toString().toLowerCase();
      if (!found) {
        setState(() {
          _error = 'No account found for $email.';
          _lookedUp = false;
          _loadedQuestion = null;
        });
      } else if (status == 'suspended') {
        setState(() {
          _error = 'This account is suspended. Contact an Administrator.';
          _lookedUp = false;
          _loadedQuestion = null;
        });
      } else if (!hasQ) {
        setState(() {
          _error =
              'No Secret Question set yet. Switch to Email Code to reset.';
          _lookedUp = false;
          _loadedQuestion = null;
        });
      } else {
        setState(() {
          _loadedQuestion = (res['secret_question'] ?? '').toString().trim();
          _lookedUp = true;
        });
      }
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitSecretReset() async {
    final email = _effectiveEmail;
    final answer = _answerCtrl.text.trim();
    final pass = _newPassCtrl.text;
    final confirm = _confirmPassCtrl.text;

    if (answer.isEmpty) {
      setState(() => _error = 'Enter your Secret Code answer.');
      return;
    }
    if (pass.length < 6) {
      setState(() => _error = 'Password must be at least 6 characters.');
      return;
    }
    if (pass != confirm) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    try {
      final me = widget.store.currentUser;
      if (me != null && me.email.toLowerCase() == email) {
        await widget.store.changePasswordWithSecret(
          secretAnswer: answer,
          newPassword: pass,
        );
      } else {
        await widget.store.resetPasswordWithSecret(
          email: email,
          secretAnswer: answer,
          newPassword: pass,
        );
      }
      setState(() {
        _success = 'Password updated successfully! You can now sign in.';
        _failedAttempts = 0;
        _answerCtrl.clear();
        _newPassCtrl.clear();
        _confirmPassCtrl.clear();
      });
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      if (msg.toLowerCase().contains('incorrect')) {
        _failedAttempts++;
        setState(() {
          _error = _failedAttempts >= 2
              ? 'Incorrect Secret Code. Switch to Email Code instead.'
              : 'Incorrect Secret Code answer. Please try again.';
        });
      } else {
        setState(() => _error = msg);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendEmailOtpCode() async {
    if (_resendSecondsLeft > 0) return;
    final email = _effectiveEmail;
    if (!email.contains('@')) {
      setState(() => _error = 'Enter your official school email address.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    try {
      await widget.store.sendPasswordResetOtp(
        email,
        redirectTo: kIsWeb ? Uri.base.origin : null,
      );
      if (mounted) {
        setState(() {
          _otpSent = true;
          _success = '8-digit reset code sent to $email.';
        });
        _startResendCooldown();
      }
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyOtpAndUpdatePassword() async {
    final email = _effectiveEmail;
    final code = _otpCtrl.text.replaceAll(RegExp(r'\D'), '');
    final pass = _newPassCtrl.text;
    final confirm = _confirmPassCtrl.text;

    if (code.length < 6) {
      setState(() =>
          _error = 'Enter the 8-digit verification code from your email.');
      return;
    }
    if (pass.length < 6) {
      setState(() => _error = 'Password must be at least 6 characters.');
      return;
    }
    if (pass != confirm) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    try {
      await widget.store.verifyRecoveryCodeAndResetPassword(
        email: email,
        code: code,
        newPassword: pass,
      );
      setState(() {
        _success = 'Password updated successfully! You can now sign in.';
        _otpCtrl.clear();
        _newPassCtrl.clear();
        _confirmPassCtrl.clear();
      });
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 390;

    return GlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: GlassPalette.inkPrimary(context),
          title: const Text(
            'Reset Password',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(compact ? 14 : 20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 452),
              child: GlassCard(
                borderRadius: 28,
                padding: EdgeInsets.all(compact ? 18 : 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            colors: [GlassPalette.cyan, GlassPalette.violet],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: GlassPalette.cyan.withValues(alpha: 0.30),
                              blurRadius: 16,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.lock_reset_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Recover Password',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.3,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Verify with your Secret Code or an 8-digit Email Code.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.2,
                        color: GlassPalette.inkSecondary(context),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Segmented Switcher
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: GlassPalette.subtleTileBg(context),
                        border: Border.all(
                          color: GlassPalette.subtleTileBorder(context),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: GlassPill(
                              label: 'Secret Code',
                              icon: Icons.key_rounded,
                              color: GlassPalette.cyan,
                              selected: _method == 0,
                              onTap: () => setState(() {
                                _method = 0;
                                _error = null;
                                _success = null;
                              }),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: GlassPill(
                              label: 'Email Code',
                              icon: Icons.mark_email_read_rounded,
                              color: GlassPalette.violet,
                              selected: _method == 1,
                              onTap: () => setState(() {
                                _method = 1;
                                _error = null;
                                _success = null;
                              }),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    GlassTextField(
                      controller: _emailCtrl,
                      hint: 'Official School Email',
                      prefixIcon: Icons.alternate_email_rounded,
                      keyboardType: TextInputType.emailAddress,
                      readOnly: _isSignedIn,
                      suffixIcon: _isSignedIn
                          ? Tooltip(
                              message: 'Locked to your signed-in account',
                              child: Icon(
                                Icons.lock_rounded,
                                size: 17,
                                color: GlassPalette.inkMuted(context),
                              ),
                            )
                          : null,
                    ),
                    if (_isSignedIn) ...[
                      const SizedBox(height: 5),
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          'Email is locked to your signed-in account.',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: GlassPalette.inkMuted(context),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),

                    if (_method == 0) ...[
                      if (!_lookedUp)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            gradient: const LinearGradient(
                              colors: [GlassPalette.cyan, GlassPalette.indigo],
                            ),
                          ),
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                            ),
                            onPressed: _busy ? null : _lookupQuestion,
                            icon: const Icon(Icons.search_rounded, size: 18),
                            label: Text(
                              _busy ? 'Checking...' : 'Find Secret Question',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        )
                      else ...[
                        Container(
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: GlassPalette.cyan.withValues(alpha: 0.11),
                            border: Border.all(
                              color: GlassPalette.cyan.withValues(alpha: 0.34),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'SECRET QUESTION',
                                style: TextStyle(
                                  fontSize: 9.8,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.9,
                                  color: GlassPalette.accentInk(
                                      context, GlassPalette.cyan),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _loadedQuestion ?? '',
                                style: TextStyle(
                                  fontSize: 13.6,
                                  fontWeight: FontWeight.w800,
                                  color: GlassPalette.inkPrimary(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        GlassTextField(
                          controller: _answerCtrl,
                          hint: 'Secret Code Answer',
                          prefixIcon: Icons.pin_outlined,
                          obscureText: _obscureAnswer,
                          suffixIcon: IconButton(
                            onPressed: () => setState(
                                () => _obscureAnswer = !_obscureAnswer),
                            icon: Icon(
                              _obscureAnswer
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                              color: GlassPalette.inkMuted(context),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        GlassTextField(
                          controller: _newPassCtrl,
                          hint: 'New Password (min 6 chars)',
                          prefixIcon: Icons.lock_outline_rounded,
                          obscureText: _obscurePass,
                          suffixIcon: IconButton(
                            onPressed: () =>
                                setState(() => _obscurePass = !_obscurePass),
                            icon: Icon(
                              _obscurePass
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                              color: GlassPalette.inkMuted(context),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        GlassTextField(
                          controller: _confirmPassCtrl,
                          hint: 'Confirm New Password',
                          prefixIcon: Icons.lock_rounded,
                          obscureText: _obscurePass,
                        ),
                        const SizedBox(height: 16),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            gradient: const LinearGradient(
                              colors: [GlassPalette.cyan, GlassPalette.indigo],
                            ),
                          ),
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                            onPressed: _busy ? null : _submitSecretReset,
                            icon: const Icon(Icons.check_circle_rounded,
                                size: 18),
                            label: Text(
                              _busy ? 'Updating...' : 'Update Password',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      ],
                    ] else ...[
                      if (!_otpSent) ...[
                        Text(
                          'We will send an 8-digit verification code to your email.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.2,
                            color: GlassPalette.inkSecondary(context),
                          ),
                        ),
                        const SizedBox(height: 14),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            gradient: const LinearGradient(
                              colors: [GlassPalette.violet, GlassPalette.indigo],
                            ),
                          ),
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                            onPressed: _busy ? null : _sendEmailOtpCode,
                            icon: const Icon(Icons.send_rounded, size: 17),
                            label: Text(
                              _busy ? 'Sending Code...' : 'Send 8-Digit Code',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      ] else ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'ENTER 8-DIGIT EMAIL CODE',
                              style: TextStyle(
                                fontSize: 10.2,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.9,
                                color: GlassPalette.inkMuted(context),
                              ),
                            ),
                            Text(
                              '${_otpCtrl.text.replaceAll(RegExp(r'\D'), '').length}/8',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.accentInk(
                                    context, GlassPalette.violet),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        EightDigitOtpInput(
                          controller: _otpCtrl,
                          accentColor: GlassPalette.violet,
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 14),
                        GlassTextField(
                          controller: _newPassCtrl,
                          hint: 'New Password (min 6 chars)',
                          prefixIcon: Icons.lock_outline_rounded,
                          obscureText: _obscurePass,
                          suffixIcon: IconButton(
                            onPressed: () =>
                                setState(() => _obscurePass = !_obscurePass),
                            icon: Icon(
                              _obscurePass
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                              color: GlassPalette.inkMuted(context),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        GlassTextField(
                          controller: _confirmPassCtrl,
                          hint: 'Confirm New Password',
                          prefixIcon: Icons.lock_rounded,
                          obscureText: _obscurePass,
                        ),
                        const SizedBox(height: 16),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            gradient: const LinearGradient(
                              colors: [GlassPalette.violet, GlassPalette.indigo],
                            ),
                          ),
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                            onPressed:
                                _busy ? null : _verifyOtpAndUpdatePassword,
                            icon: const Icon(Icons.verified_rounded, size: 18),
                            label: Text(
                              _busy
                                  ? 'Verifying...'
                                  : 'Verify & Update Password',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextButton.icon(
                          onPressed: (_busy || _resendSecondsLeft > 0)
                              ? null
                              : _sendEmailOtpCode,
                          icon: Icon(
                            _resendSecondsLeft > 0
                                ? Icons.timer_outlined
                                : Icons.refresh_rounded,
                            size: 16,
                          ),
                          label: Text(
                            _resendSecondsLeft > 0
                                ? 'Resend Code in ${_formatCountdown(_resendSecondsLeft)}'
                                : 'Resend 8-Digit Code',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ],

                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(13),
                          color: GlassPalette.rose.withValues(alpha: 0.13),
                          border: Border.all(
                            color: GlassPalette.rose.withValues(alpha: 0.36),
                          ),
                        ),
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: GlassPalette.accentInk(
                                context, GlassPalette.rose),
                          ),
                        ),
                      ),
                    ],
                    if (_success != null && _error == null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(13),
                          color: GlassPalette.emerald.withValues(alpha: 0.13),
                          border: Border.all(
                            color: GlassPalette.emerald.withValues(alpha: 0.36),
                          ),
                        ),
                        child: Text(
                          _success!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: GlassPalette.accentInk(
                                context, GlassPalette.emerald),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
