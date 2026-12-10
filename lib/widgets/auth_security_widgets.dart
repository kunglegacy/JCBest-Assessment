import 'package:flutter/material.dart';

import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import 'glass_widgets.dart';

const List<String> _kSuggestedSecretQuestions = [
  'What is your favorite animal?',
  'What city were you born in?',
  'What is your mother\'s maiden name?',
  'What was the name of your primary school?',
];

/// Non-dismissible first-login DB onboarding dialog requiring every user
/// (Officer or Admin) to set a Secret Question & Answer stored in Supabase.
Future<void> showSecretQuestionSetupDialog(
  BuildContext context,
  AppraisalStore store,
) async {
  final qCtrl = TextEditingController();
  final aCtrl = TextEditingController();
  var saving = false;
  String? errorMsg;

  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: StatefulBuilder(
        builder: (ctx, setDlgState) => Dialog(
          backgroundColor: Colors.transparent,
          child: GlassCard(
            tintColor: GlassPalette.cyan,
            tintAlpha: 0.10,
            borderRadius: 24,
            padding: const EdgeInsets.all(22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.verified_user_rounded,
                          color: GlassPalette.accentInk(ctx, GlassPalette.cyan),
                          size: 24,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Set Secret Question',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: GlassPalette.inkPrimary(ctx),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _kSuggestedSecretQuestions.map((sq) {
                        return GlassPill(
                          label: sq,
                          color: GlassPalette.indigo,
                          fontSize: 10.5,
                          onTap: saving
                              ? null
                              : () {
                                  qCtrl.text = sq;
                                  setDlgState(() {});
                                },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Secret Question',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: GlassPalette.inkSecondary(ctx),
                      ),
                    ),
                    const SizedBox(height: 6),
                    GlassTextField(
                      controller: qCtrl,
                      hint: 'e.g. What is your favorite pet name?',
                      prefixIcon: Icons.help_outline_rounded,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Secret Answer',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: GlassPalette.inkSecondary(ctx),
                      ),
                    ),
                    const SizedBox(height: 6),
                    GlassTextField(
                      controller: aCtrl,
                      hint: 'Secret answer',
                      prefixIcon: Icons.key_rounded,
                    ),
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
                    const SizedBox(height: 18),
                    Align(
                      alignment: Alignment.centerRight,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GlassPalette.cyan,
                          foregroundColor: GlassPalette.bgDeep,
                        ),
                        onPressed: saving
                            ? null
                            : () async {
                                final q = qCtrl.text.trim();
                                final a = aCtrl.text.trim();
                                if (q.isEmpty || a.isEmpty) {
                                  setDlgState(() => errorMsg =
                                      'Enter both a secret question and answer.');
                                  return;
                                }
                                setDlgState(() {
                                  saving = true;
                                  errorMsg = null;
                                });
                                try {
                                  await store.saveSecretQuestion(
                                    question: q,
                                    answer: a,
                                  );
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Successful: Security question saved to your account.',
                                        ),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setDlgState(() {
                                      saving = false;
                                      errorMsg = e.toString();
                                    });
                                  }
                                }
                              },
                        icon: saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: GlassPalette.bgDeep,
                                ),
                              )
                            : const Icon(Icons.check_circle_rounded, size: 18),
                        label: Text(
                          saving ? 'Saving...' : 'Save Security Question',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  qCtrl.dispose();
  aCtrl.dispose();
}

/// Settings dialog allowing authenticated Officers or Admins to update their
/// DB Secret Question & Answer after confirming their current password.
Future<void> showChangeSecretQuestionDialog(
  BuildContext context,
  AppraisalStore store,
) async {
  final current = store.currentUser;
  final passCtrl = TextEditingController();
  final qCtrl = TextEditingController(text: current?.secretQuestion ?? '');
  final aCtrl = TextEditingController();
  var obscure = true;
  var saving = false;
  String? errorMsg;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlgState) => Dialog(
        backgroundColor: Colors.transparent,
        child: GlassCard(
          tintColor: GlassPalette.indigo,
          tintAlpha: 0.12,
          borderRadius: 24,
          padding: const EdgeInsets.all(22),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.security_rounded,
                        color: GlassPalette.accentInk(ctx, GlassPalette.cyan),
                        size: 22,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Secret Question',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(ctx),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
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
                      obscureText: obscure,
                      enabled: !saving,
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(ctx),
                        fontSize: 14,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Current Password',
                        labelStyle: TextStyle(
                          color: GlassPalette.inkSecondary(ctx),
                          fontSize: 12.5,
                        ),
                        hintText: 'Enter current password',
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
                            obscure
                                ? Icons.visibility_rounded
                                : Icons.visibility_off_rounded,
                            color: GlassPalette.inkMuted(ctx),
                            size: 19,
                          ),
                          onPressed: () =>
                              setDlgState(() => obscure = !obscure),
                        ),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Secret Question',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: GlassPalette.inkSecondary(ctx),
                    ),
                  ),
                  const SizedBox(height: 6),
                  GlassTextField(
                    controller: qCtrl,
                    hint: 'Enter your recovery question',
                    prefixIcon: Icons.help_outline_rounded,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Secret Answer',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: GlassPalette.inkSecondary(ctx),
                    ),
                  ),
                  const SizedBox(height: 6),
                  GlassTextField(
                    controller: aCtrl,
                    hint: 'Secret answer',
                    prefixIcon: Icons.key_rounded,
                  ),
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
                        onPressed: saving ? null : () => Navigator.pop(ctx),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GlassPalette.cyan,
                          foregroundColor: GlassPalette.bgDeep,
                        ),
                        onPressed: saving
                            ? null
                            : () async {
                                final p = passCtrl.text;
                                final q = qCtrl.text.trim();
                                final a = aCtrl.text.trim();
                                if (p.isEmpty) {
                                  setDlgState(() => errorMsg =
                                      'Enter your current password to confirm.');
                                  return;
                                }
                                if (q.isEmpty || a.isEmpty) {
                                  setDlgState(() => errorMsg =
                                      'Both question and answer are required.');
                                  return;
                                }
                                setDlgState(() {
                                  saving = true;
                                  errorMsg = null;
                                });
                                try {
                                  await store.verifyCurrentPassword(p);
                                  await store.saveSecretQuestion(
                                    question: q,
                                    answer: a,
                                  );
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Successful: Security question updated.',
                                        ),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setDlgState(() {
                                      saving = false;
                                      errorMsg = e.toString().replaceFirst(
                                            'Exception: ',
                                            '',
                                          );
                                    });
                                  }
                                }
                              },
                        icon: saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: GlassPalette.bgDeep,
                                ),
                              )
                            : const Icon(Icons.save_rounded, size: 18),
                        label: Text(
                          saving ? 'Verifying...' : 'Update Security Question',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  passCtrl.dispose();
  qCtrl.dispose();
  aCtrl.dispose();
}

/// Separate Sign-In "Forgot Password?" recovery component powered by the
/// user's database Secret Question & case-insensitive Secret Answer.
Future<void> showForgotPasswordSecretDialog(
  BuildContext context,
  AppraisalStore store, {
  String initialEmail = '',
}) async {
  final emailCtrl = TextEditingController(text: initialEmail.trim());
  final answerCtrl = TextEditingController();
  final newPassCtrl = TextEditingController();
  final confirmPassCtrl = TextEditingController();
  String? fetchedQuestion;
  var loading = false;
  var obscure = true;
  String? errorMsg;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlgState) => Dialog(
        backgroundColor: Colors.transparent,
        child: GlassCard(
          tintColor: GlassPalette.violet,
          tintAlpha: 0.12,
          borderRadius: 24,
          padding: const EdgeInsets.all(22),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.lock_reset_rounded,
                        color: GlassPalette.accentInk(ctx, GlassPalette.cyan),
                        size: 23,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Reset Password via Secret Question',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(ctx),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: loading ? null : () => Navigator.pop(ctx),
                        icon: Icon(
                          Icons.close_rounded,
                          color: GlassPalette.inkMuted(ctx),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (fetchedQuestion == null) ...[
                    Text(
                      'Enter your official email address to retrieve your security question.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: GlassPalette.inkSecondary(ctx),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Official Email',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: GlassPalette.inkSecondary(ctx),
                      ),
                    ),
                    const SizedBox(height: 6),
                    GlassTextField(
                      controller: emailCtrl,
                      hint: 'officer@jcbest.edu.ng',
                      prefixIcon: Icons.alternate_email_rounded,
                      keyboardType: TextInputType.emailAddress,
                    ),
                  ] else ...[
                    GlassCard(
                      tintColor: GlassPalette.cyan,
                      tintAlpha: 0.08,
                      padding: const EdgeInsets.all(12),
                      borderRadius: 14,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            emailCtrl.text.trim().toLowerCase(),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: GlassPalette.accentInk(
                                ctx,
                                GlassPalette.cyan,
                              ),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            fetchedQuestion!,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: GlassPalette.inkPrimary(ctx),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Secret Answer',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: GlassPalette.inkSecondary(ctx),
                      ),
                    ),
                    const SizedBox(height: 6),
                    GlassTextField(
                      controller: answerCtrl,
                      hint: 'Answer',
                      prefixIcon: Icons.key_rounded,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'New Password (min 6 characters)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: GlassPalette.inkSecondary(ctx),
                      ),
                    ),
                    const SizedBox(height: 6),
                    _SecretPasswordField(
                      controller: newPassCtrl,
                      hint: 'Enter new password',
                      obscure: obscure,
                      enabled: !loading,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Confirm New Password',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: GlassPalette.inkSecondary(ctx),
                      ),
                    ),
                    const SizedBox(height: 6),
                    _SecretPasswordField(
                      controller: confirmPassCtrl,
                      hint: 'Re-enter new password',
                      obscure: obscure,
                      enabled: !loading,
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => setDlgState(() => obscure = !obscure),
                        icon: Icon(
                          obscure
                              ? Icons.visibility_rounded
                              : Icons.visibility_off_rounded,
                          size: 16,
                        ),
                        label: Text(obscure ? 'Show Password' : 'Hide Password'),
                      ),
                    ),
                  ],
                  if (errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: GlassPalette.rose.withValues(alpha: 0.16),
                        border: Border.all(
                          color: GlassPalette.rose.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        errorMsg!,
                        style: TextStyle(
                          color: GlassPalette.inkPrimary(ctx),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (fetchedQuestion != null)
                        TextButton(
                          onPressed: loading
                              ? null
                              : () => setDlgState(() {
                                    fetchedQuestion = null;
                                    errorMsg = null;
                                    answerCtrl.clear();
                                    newPassCtrl.clear();
                                    confirmPassCtrl.clear();
                                  }),
                          child: const Text('Change Email'),
                        ),
                      const Spacer(),
                      TextButton(
                        onPressed: loading ? null : () => Navigator.pop(ctx),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GlassPalette.cyan,
                          foregroundColor: GlassPalette.bgDeep,
                        ),
                        onPressed: loading
                            ? null
                            : () async {
                                if (fetchedQuestion == null) {
                                  final email = emailCtrl.text.trim().toLowerCase();
                                  if (!email.contains('@')) {
                                    setDlgState(() =>
                                        errorMsg = 'Enter a valid email.');
                                    return;
                                  }
                                  setDlgState(() {
                                    loading = true;
                                    errorMsg = null;
                                  });
                                  try {
                                    final res = await store
                                        .getSecretQuestionByEmail(email);
                                    final found = res['found'] == true;
                                    final hasQ = res['has_question'] == true;
                                    final status =
                                        (res['status'] as String?) ?? 'active';
                                    if (!found) {
                                      setDlgState(() {
                                        loading = false;
                                        errorMsg =
                                            'No account found for this email.';
                                      });
                                      return;
                                    }
                                    if (status == 'suspended') {
                                      setDlgState(() {
                                        loading = false;
                                        errorMsg =
                                            'This account is suspended. Contact the Head of Assessment.';
                                      });
                                      return;
                                    }
                                    if (!hasQ) {
                                      setDlgState(() {
                                        loading = false;
                                        errorMsg =
                                            'No secret question set yet on this account. Ask an Admin to reset your password to default (12345678).';
                                      });
                                      return;
                                    }
                                    setDlgState(() {
                                      loading = false;
                                      fetchedQuestion =
                                          res['secret_question'] as String;
                                    });
                                  } catch (e) {
                                    setDlgState(() {
                                      loading = false;
                                      errorMsg = e.toString().replaceFirst(
                                            'Exception: ',
                                            '',
                                          );
                                    });
                                  }
                                  return;
                                }

                                final ans = answerCtrl.text.trim();
                                final np = newPassCtrl.text;
                                final cp = confirmPassCtrl.text;
                                if (ans.isEmpty) {
                                  setDlgState(() =>
                                      errorMsg = 'Enter your secret answer.');
                                  return;
                                }
                                if (np.length < 6) {
                                  setDlgState(() => errorMsg =
                                      'New password must be at least 6 characters.');
                                  return;
                                }
                                if (np != cp) {
                                  setDlgState(() =>
                                      errorMsg = 'Passwords do not match.');
                                  return;
                                }

                                setDlgState(() {
                                  loading = true;
                                  errorMsg = null;
                                });
                                try {
                                  await store.resetPasswordWithSecret(
                                    email: emailCtrl.text.trim(),
                                    secretAnswer: ans,
                                    newPassword: np,
                                  );
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Successful: Password reset! You can now sign in with your new password.',
                                        ),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  setDlgState(() {
                                    loading = false;
                                    errorMsg = e.toString().replaceFirst(
                                          'Exception: ',
                                          '',
                                        );
                                  });
                                }
                              },
                        icon: loading
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: GlassPalette.bgDeep,
                                ),
                              )
                            : Icon(
                                fetchedQuestion == null
                                    ? Icons.arrow_forward_rounded
                                    : Icons.check_circle_rounded,
                                size: 18,
                              ),
                        label: Text(
                          loading
                              ? 'Checking...'
                              : (fetchedQuestion == null
                                  ? 'Continue'
                                  : 'Reset Password'),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  emailCtrl.dispose();
  answerCtrl.dispose();
  newPassCtrl.dispose();
  confirmPassCtrl.dispose();
}

class _SecretPasswordField extends StatelessWidget {
  const _SecretPasswordField({
    required this.controller,
    required this.hint,
    required this.obscure,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: GlassPalette.subtleTileBg(context),
        border: Border.all(
          color: GlassPalette.subtleTileBorder(context),
        ),
      ),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        enabled: enabled,
        style: TextStyle(
          color: GlassPalette.inkPrimary(context),
          fontSize: 14,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            color: GlassPalette.inkMuted(context),
            fontSize: 13.5,
          ),
          prefixIcon: Icon(
            Icons.lock_outline_rounded,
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
}
