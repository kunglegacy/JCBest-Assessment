import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/supabase_service.dart';
import '../services/url_open_helper.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Simple user-facing Android APK download & step-by-step install guide.
/// Zero pictures — clear directions only. Reads from shared `public.app_releases`.
class AndroidAppDownloadScreen extends StatefulWidget {
  const AndroidAppDownloadScreen({super.key, required this.store});

  final AppraisalStore store;

  static Future<void> open(BuildContext context, AppraisalStore store) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GlassBackdrop(
          child: AndroidAppDownloadScreen(store: store),
        ),
      ),
    );
  }

  @override
  State<AndroidAppDownloadScreen> createState() =>
      _AndroidAppDownloadScreenState();
}

class _AndroidAppDownloadScreenState extends State<AndroidAppDownloadScreen> {
  final SupabaseService _supabase = SupabaseService();
  late String _url;
  late String _version;
  late String _notes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _url = widget.store.config.androidAppUrl.trim();
    _version = widget.store.config.androidAppVersion.trim();
    _notes = widget.store.config.androidAppNotes.trim();
    _loadFromAppReleases();
  }

  Future<void> _loadFromAppReleases() async {
    final row = await _supabase.fetchAndroidAppRelease();
    if (!mounted) return;
    setState(() {
      if (row.isNotEmpty) {
        _url = row['download_url'] ?? _url;
        _version = row['version'] ?? _version;
        _notes = row['release_notes'] ?? _notes;
      }
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = _url.trim();
    final version = _version.trim();
    final notes = _notes.trim();
    final hasLink = url.startsWith('http://') || url.startsWith('https://');

    const steps = [
      (
        '1',
        'Download the APK',
        'Tap the Download APK button above to save the installer to your phone.',
      ),
      (
        '2',
        'Open the file',
        'Pull down your notification bar or open your Downloads folder and tap the .apk file.',
      ),
      (
        '3',
        'Allow installation',
        'If prompted, open Settings and enable "Allow from this source" for your browser.',
      ),
      (
        '4',
        'Install & sign in',
        'Tap Install, wait a moment, open JC-BEST Appraisal, and sign in with your account.',
      ),
    ];

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          'Android App',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: GlassPalette.inkPrimary(context),
          ),
        ),
        iconTheme: IconThemeData(color: GlassPalette.inkPrimary(context)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassCard(
                  tintColor: GlassPalette.emerald,
                  tintAlpha: 0.10,
                  borderColor: GlassPalette.emerald.withValues(alpha: 0.34),
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: GlassPalette.emerald.withValues(alpha: 0.18),
                            ),
                            child: Icon(
                              Icons.android_rounded,
                              size: 28,
                              color: GlassPalette.accentInk(
                                context,
                                GlassPalette.emerald,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'JC-BEST Appraisal',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: GlassPalette.inkPrimary(context),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  version.isNotEmpty
                                      ? 'Android APK • $version'
                                      : 'Android APK',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: GlassPalette.accentInk(
                                      context,
                                      GlassPalette.emerald,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (notes.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          notes,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: GlassPalette.inkSecondary(context),
                            height: 1.4,
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: GlassPalette.emerald,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: _loading || !hasLink
                              ? null
                              : () async {
                                  final ok = await openExternalUrl(url);
                                  if (!ok && context.mounted) {
                                    await Clipboard.setData(
                                      ClipboardData(text: url),
                                    );
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Download link copied to clipboard.',
                                        ),
                                      ),
                                    );
                                  }
                                },
                          icon: _loading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.download_rounded, size: 20),
                          label: Text(
                            _loading
                                ? 'Loading...'
                                : (hasLink
                                    ? 'Download APK'
                                    : 'No APK Link Set Yet'),
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                      if (hasLink) ...[
                        const SizedBox(height: 8),
                        Center(
                          child: TextButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(ClipboardData(text: url));
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('APK link copied.'),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded, size: 15),
                            label: const Text('Copy link'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                GlassCard(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'How to Install',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: GlassPalette.inkPrimary(context),
                        ),
                      ),
                      const SizedBox(height: 14),
                      ...steps.map(
                        (s) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 26,
                                height: 26,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: GlassPalette.cyan.withValues(alpha: 0.16),
                                ),
                                child: Text(
                                  s.$1,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: GlassPalette.accentInk(
                                      context,
                                      GlassPalette.cyan,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      s.$2,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: GlassPalette.inkPrimary(context),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      s.$3,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: GlassPalette.inkSecondary(context),
                                        height: 1.35,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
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

/// Owner-only Admin Panel screen for updating the Android APK download link,
/// version, and short release note. Hidden from non-owner Admins.
class AdminAndroidAppConfigScreen extends StatefulWidget {
  const AdminAndroidAppConfigScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AdminAndroidAppConfigScreen> createState() =>
      _AdminAndroidAppConfigScreenState();
}

class _AdminAndroidAppConfigScreenState
    extends State<AdminAndroidAppConfigScreen> {
  final SupabaseService _supabase = SupabaseService();
  late TextEditingController _urlCtrl;
  late TextEditingController _versionCtrl;
  late TextEditingController _versionCodeCtrl;
  late TextEditingController _notesCtrl;
  bool _allowDownload = false;
  bool _forceUpdate = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final cfg = widget.store.config;
    _urlCtrl = TextEditingController(text: cfg.androidAppUrl);
    _versionCtrl = TextEditingController(
      text: cfg.androidAppVersion.isNotEmpty ? cfg.androidAppVersion : '2.0.1',
    );
    _versionCodeCtrl = TextEditingController(text: '5');
    _notesCtrl = TextEditingController(text: cfg.androidAppNotes);
    _loadExisting();
  }

  Future<void> _loadExisting() async {
    final results = await Future.wait([
      _supabase.fetchAndroidAppRelease(),
      _supabase.fetchAppUpdaterConfig(),
    ]);
    if (!mounted) return;
    final rel = results[0] as Map<String, String>;
    final upd = results[1] as Map<String, dynamic>;
    setState(() {
      final updUrl = (upd['apk_url'] ?? '').toString().trim();
      final relUrl = (rel['download_url'] ?? '').trim();
      if (updUrl.isNotEmpty) {
        _urlCtrl.text = updUrl;
      } else if (relUrl.isNotEmpty) {
        _urlCtrl.text = relUrl;
      }

      final updVer = (upd['latest_version'] ?? '').toString().trim();
      final relVer = (rel['version'] ?? '').trim();
      if (updVer.isNotEmpty) {
        _versionCtrl.text = updVer;
      } else if (relVer.isNotEmpty) {
        _versionCtrl.text = relVer;
      }

      final rawCode = upd['version_code'];
      if (rawCode != null) {
        _versionCodeCtrl.text = rawCode.toString();
      }

      final updNotes = (upd['release_notes'] ?? '').toString().trim();
      final relNotes = (rel['release_notes'] ?? '').trim();
      if (updNotes.isNotEmpty) {
        _notesCtrl.text = updNotes;
      } else if (relNotes.isNotEmpty) {
        _notesCtrl.text = relNotes;
      }

      if (upd.isNotEmpty) {
        _allowDownload = upd['allow_download'] == true;
        _forceUpdate = upd['force_update'] == true;
      }
    });
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _versionCtrl.dispose();
    _versionCodeCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final url = _urlCtrl.text.trim();
    final version = _versionCtrl.text.trim().isEmpty
        ? '2.0.1'
        : _versionCtrl.text.trim();
    final versionCode = int.tryParse(_versionCodeCtrl.text.trim()) ?? 0;
    final notes = _notesCtrl.text.trim();

    if (url.isNotEmpty &&
        !url.startsWith('http://') &&
        !url.startsWith('https://')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: GlassPalette.rose,
          content: Text('Enter a valid https:// or http:// APK URL.'),
        ),
      );
      return;
    }
    if (versionCode < 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: GlassPalette.rose,
          content: Text('Version Code must be a whole number of 1 or greater.'),
        ),
      );
      return;
    }
    if (_allowDownload && url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: GlassPalette.rose,
          content: Text(
            'Add a valid APK Download URL before enabling update prompts.',
          ),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await Future.wait([
        _supabase.saveAndroidAppRelease(
          downloadUrl: url,
          version: version,
          releaseNotes: notes,
        ),
        _supabase.saveAppUpdaterConfig(
          latestVersion: version,
          versionCode: versionCode,
          allowDownload: _allowDownload,
          forceUpdate: _forceUpdate,
          apkUrl: url,
          releaseNotes: notes,
        ),
      ]);
      await widget.store.updateConfig(
        widget.store.config.copyWith(
          androidAppUrl: url,
          androidAppVersion: version,
          androidAppNotes: notes,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _allowDownload
                ? 'Saved! Devices below build $versionCode will be prompted to update to v$version.'
                : 'Saved! Download link updated and in-app update prompt is OFF.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: GlassPalette.rose,
          content: Text('Failed to save: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        GlassCard(
          tintColor: GlassPalette.emerald,
          tintAlpha: 0.10,
          borderColor: GlassPalette.emerald.withValues(alpha: 0.34),
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.android_rounded,
                    color: GlassPalette.accentInk(context, GlassPalette.emerald),
                    size: 24,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Android App & Auto-Updater (Owner Only)',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Controls both the web download page and the in-app Android update popup. Only you (the Appraisal Owner) can see this screen.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: GlassPalette.inkSecondary(context),
                ),
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _allowDownload,
                onChanged: (v) => setState(() => _allowDownload = v),
                title: Text(
                  'Allow Update Prompt',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: GlassPalette.inkPrimary(context),
                  ),
                ),
                subtitle: Text(
                  'Show in-app update card when device build is older',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: GlassPalette.inkSecondary(context),
                  ),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _forceUpdate,
                onChanged: (v) => setState(() => _forceUpdate = v),
                title: Text(
                  'Force Update',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: GlassPalette.inkPrimary(context),
                  ),
                ),
                subtitle: Text(
                  'Hide the "Later" button until updated',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: GlassPalette.inkSecondary(context),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Latest Version',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: GlassPalette.inkSecondary(context),
                          ),
                        ),
                        const SizedBox(height: 6),
                        GlassTextField(
                          controller: _versionCtrl,
                          hint: 'e.g. 2.0.1',
                          prefixIcon: Icons.tag_rounded,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Version Code (Build #)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: GlassPalette.inkSecondary(context),
                          ),
                        ),
                        const SizedBox(height: 6),
                        GlassTextField(
                          controller: _versionCodeCtrl,
                          hint: 'e.g. 5',
                          prefixIcon: Icons.numbers_rounded,
                          keyboardType: TextInputType.number,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'APK Download URL (GitHub Release)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: GlassPalette.inkSecondary(context),
                ),
              ),
              const SizedBox(height: 6),
              GlassTextField(
                controller: _urlCtrl,
                hint:
                    'https://github.com/kunglegacy/JCBest-Assessment/releases/download/v2.0.1/app-release.apk',
                prefixIcon: Icons.link_rounded,
              ),
              const SizedBox(height: 12),
              Text(
                'Release Notes (one bullet per line)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: GlassPalette.inkSecondary(context),
                ),
              ),
              const SizedBox(height: 6),
              GlassTextField(
                controller: _notesCtrl,
                hint: '- Faster offline sync\n- Bug fixes and improvements',
                prefixIcon: Icons.notes_rounded,
                maxLines: 4,
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GlassPalette.emerald,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                    ),
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.save_rounded, size: 18),
                    label: Text(
                      _saving ? 'Saving...' : 'Save Settings',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        AndroidAppDownloadScreen.open(context, widget.store),
                    icon: const Icon(Icons.visibility_rounded, size: 17),
                    label: const Text('Preview Download Page'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
