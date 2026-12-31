import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../services/pwa_display_helper.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/auth_security_widgets.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/web_frontend_download_banner.dart';
import 'android_app_download_screen.dart';

/// Sign-In Only screen (zero public sign-up or registration routes).
/// Only the Head of Assessment (Admin) can provision new accounts.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();
  bool _obscurePassword = true;
  String? _localError;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _localError = 'Enter your official school email address.');
      return;
    }
    if (password.isEmpty) {
      setState(() => _localError = 'Enter your password.');
      return;
    }
    setState(() => _localError = null);
    FocusScope.of(context).unfocus();
    await widget.store.signIn(email: email, password: password);
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final errorMsg = _localError ?? store.authError;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: GlassCard(
            tintColor: GlassPalette.cyan,
            tintAlpha: 0.11,
            borderRadius: 28,
            borderColor: GlassPalette.cyan.withValues(alpha: 0.30),
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: GlassPill(
                    label: store.themeMode == ThemeMode.light ? 'Dark' : 'Light',
                    icon: store.themeMode == ThemeMode.light
                        ? Icons.dark_mode_rounded
                        : Icons.light_mode_rounded,
                    color: GlassPalette.cyan,
                    selected: false,
                    fontSize: 11.5,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    onTap: () {
                      final isDark =
                          Theme.of(context).brightness == Brightness.dark;
                      store.setThemeMode(
                        isDark ? ThemeMode.light : ThemeMode.dark,
                      );
                    },
                  ),
                ),
                const SizedBox(height: 6),
                const AppUpdateBanner(),
                const WebFrontendDownloadBanner(),
                if (kIsWeb && !isStandalonePwa() && !isIosBrowser()) ...[
                  Align(
                    alignment: Alignment.center,
                    child: TextButton.icon(
                      onPressed: () =>
                          AndroidAppDownloadScreen.open(context, store),
                      icon: Icon(
                        Icons.android_rounded,
                        size: 18,
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.emerald,
                        ),
                      ),
                      label: Text(
                        'Download Android App',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: GlassPalette.accentInk(
                            context,
                            GlassPalette.emerald,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset(
                      'web/icons/logo.webp',
                      width: 72,
                      height: 72,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Container(
                        width: 64,
                        height: 64,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: [GlassPalette.cyan, GlassPalette.violet],
                          ),
                        ),
                        child: const Icon(
                          Icons.verified_user_rounded,
                          color: Colors.white,
                          size: 30,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'JC-BEST APPRAISAL',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.3,
                    color: GlassPalette.accentInk(context, GlassPalette.cyan),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Sign In',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: GlassPalette.inkPrimary(context),
                  ),
                ),
                const SizedBox(height: 22),

                if (store.isSuspendedBlocked) ...[
                  GlassCard(
                    tintColor: GlassPalette.rose,
                    tintAlpha: 0.22,
                    borderColor: GlassPalette.rose.withValues(alpha: 0.55),
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Icon(
                          Icons.block_rounded,
                          color: GlassPalette.accentInk(
                            context,
                            GlassPalette.rose,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Account Suspended. Access to allocations and assessments has been revoked by the Head of Assessment.',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ] else if (errorMsg != null && errorMsg.isNotEmpty) ...[
                  GlassCard(
                    tintColor: GlassPalette.rose,
                    tintAlpha: 0.16,
                    borderColor: GlassPalette.rose.withValues(alpha: 0.45),
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: GlassPalette.accentInk(
                            context,
                            GlassPalette.rose,
                          ),
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            errorMsg,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                Text(
                  'Official Email',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: GlassPalette.inkSecondary(context),
                  ),
                ),
                const SizedBox(height: 6),
                GlassTextField(
                  controller: _emailCtrl,
                  hint: 'officer@jcbest.edu.ng',
                  prefixIcon: Icons.alternate_email_rounded,
                  keyboardType: TextInputType.emailAddress,
                ),
                const SizedBox(height: 14),

                Text(
                  'Password',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: GlassPalette.inkSecondary(context),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: GlassPalette.subtleTileBg(context),
                    border: Border.all(
                      color: GlassPalette.subtleTileBorder(context),
                    ),
                  ),
                  child: TextField(
                    controller: _passwordCtrl,
                    obscureText: _obscurePassword,
                    onSubmitted: (_) => _submit(),
                    style: TextStyle(
                      color: GlassPalette.inkPrimary(context),
                      fontSize: 14,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Enter your password',
                      hintStyle: TextStyle(
                        color: GlassPalette.inkMuted(context),
                        fontSize: 13.5,
                      ),
                      prefixIcon: Icon(
                        Icons.lock_outline_rounded,
                        color: GlassPalette.inkMuted(context),
                        size: 19,
                      ),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          color: GlassPalette.inkMuted(context),
                          size: 19,
                        ),
                        onPressed: () {
                          setState(() => _obscurePassword = !_obscurePassword);
                        },
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GlassPalette.cyan,
                    foregroundColor: GlassPalette.bgDeep,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: store.isLoading ? null : _submit,
                  icon: store.isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: GlassPalette.bgDeep,
                          ),
                        )
                      : const Icon(Icons.login_rounded, size: 20),
                  label: Text(
                    store.isLoading ? 'Signing In...' : 'Sign In',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: TextButton.icon(
                    onPressed: store.isLoading
                        ? null
                        : () => showForgotPasswordSecretDialog(
                              context,
                              store,
                              initialEmail: _emailCtrl.text,
                            ),
                    icon: Icon(
                      Icons.lock_reset_rounded,
                      size: 17,
                      color: GlassPalette.accentInk(context, GlassPalette.cyan),
                    ),
                    label: Text(
                      'Forgot Password?',
                      style: TextStyle(
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.cyan,
                        ),
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
