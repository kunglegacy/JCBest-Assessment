import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Admin Excel Exports hub: download the Teachers' Appraisal master and every
/// assessment stage workbook (Nursery/Primary, Secondary, Saturday, Night),
/// plus per-officer Daily Assessment sheets, all from one screen.
class AdminExportCenterScreen extends StatefulWidget {
  const AdminExportCenterScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AdminExportCenterScreen> createState() =>
      _AdminExportCenterScreenState();
}

class _StageSpec {
  const _StageSpec({
    required this.key,
    required this.category,
    required this.title,
    required this.filename,
    required this.description,
    required this.color,
    required this.icon,
  });

  final String key;
  final AssessmentCategory category;
  final String title;
  final String filename;
  final String description;
  final Color color;
  final IconData icon;
}

class _AdminExportCenterScreenState extends State<AdminExportCenterScreen> {
  static const _keyMaster = 'master';
  static const _keyDaily = 'daily';
  static const _keyAll = 'all';

  late TextEditingController _termCtrl;
  late TextEditingController _nurDivCtrl;
  late TextEditingController _secDivCtrl;

  /// Key of the export currently running (null when idle). Only one export
  /// runs at a time because each one opens the platform share/save flow.
  String? _busyKey;
  String _dailyOfficerName = '';
  int _dailyWeek = 1;

  bool get _busy => _busyKey != null;

  @override
  void initState() {
    super.initState();
    _termCtrl = TextEditingController(text: widget.store.config.termTitle);
    _nurDivCtrl = TextEditingController(
      text: widget.store.config.nurPriDivisor.toStringAsFixed(0),
    );
    _secDivCtrl = TextEditingController(
      text: widget.store.config.secDivisor.toStringAsFixed(0),
    );
    _dailyWeek = widget.store.effectiveCurrentWeek.clamp(1, 11);
  }

  @override
  void dispose() {
    _termCtrl.dispose();
    _nurDivCtrl.dispose();
    _secDivCtrl.dispose();
    super.dispose();
  }

  List<_StageSpec> _stages(AppraisalConfig config) => [
        _StageSpec(
          key: 'nurpri',
          category: AssessmentCategory.nurseryPrimary,
          title: 'Primary Assessment',
          filename: 'JCBest_Nursery_Primary_Assessment.xlsx',
          description:
              'Nursery / Primary dept. monthly average, weekly average & per-teacher tabs (4/${config.nurPriDivisor.toStringAsFixed(0)}).',
          color: GlassPalette.cyan,
          icon: Icons.child_care_rounded,
        ),
        _StageSpec(
          key: 'secondary',
          category: AssessmentCategory.secondary,
          title: 'Secondary Assessment',
          filename: 'JCBest_Secondary_Assessment.xlsx',
          description:
              'Dept. monthly average, weekly average (with Principals & HODs) & per-teacher tabs (4/${config.secDivisor.toStringAsFixed(0)}).',
          color: GlassPalette.violet,
          icon: Icons.school_rounded,
        ),
        const _StageSpec(
          key: 'saturday',
          category: AssessmentCategory.saturdaySchool,
          title: 'Saturday Assessment',
          filename: 'JCBest_Saturday_Assessment.xlsx',
          description:
              'General average, primary imputations & secondary imputations.',
          color: GlassPalette.emerald,
          icon: Icons.wb_sunny_rounded,
        ),
        const _StageSpec(
          key: 'night',
          category: AssessmentCategory.nightSchool,
          title: 'Night Assessment',
          filename: 'JCBest_Night_Assessment.xlsx',
          description:
              'General average, male imputations & female imputations.',
          color: GlassPalette.indigo,
          icon: Icons.nightlight_round,
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final config = store.config;
    final stages = _stages(config);

    final officerNames = <String>{
      for (final p in store.allProfiles)
        if (p.role == UserRole.directorate && p.fullName.trim().isNotEmpty)
          p.fullName.trim(),
      for (final s in store.submissions)
        if (s.officerName.trim().isNotEmpty) s.officerName.trim(),
    }.toList()
      ..sort();

    if (_dailyOfficerName.isNotEmpty &&
        !officerNames.contains(_dailyOfficerName)) {
      _dailyOfficerName = '';
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
          children: [
            _buildHeader(context, store, officerNames.length, stages),
            const SizedBox(height: 18),

            _SectionLabel(
              label: 'Appraisal',
              icon: Icons.workspace_premium_rounded,
              color: GlassPalette.amber,
            ),
            const SizedBox(height: 10),
            StaggeredEntrance(
              index: 0,
              child: _ExportTile(
                title: "Teachers' Appraisal",
                filename: 'JCBest_Teachers_Appraisal.xlsx',
                description:
                    'Master appraisal across all 10 parameters with Nursery-Primary (4/${config.nurPriDivisor.toStringAsFixed(0)}) and Secondary (4/${config.secDivisor.toStringAsFixed(0)}) averages & HODs.',
                statLabel:
                    '${store.teachers.length} teachers • ${store.submissions.length} records',
                color: GlassPalette.amber,
                icon: Icons.workspace_premium_rounded,
                featured: true,
                busy: _busyKey == _keyMaster,
                disabled: _busy,
                onDownload: () => _runExport(
                  _keyMaster,
                  "Teachers' Appraisal",
                  store.exportMasterAppraisalWorkbook,
                ),
              ),
            ),
            const SizedBox(height: 18),

            _SectionLabel(
              label: 'Assessment Stages',
              icon: Icons.layers_rounded,
              color: GlassPalette.cyan,
            ),
            const SizedBox(height: 10),
            _buildStageGrid(store, stages, wide),
            const SizedBox(height: 18),

            _SectionLabel(
              label: 'Daily Sheets',
              icon: Icons.fact_check_rounded,
              color: GlassPalette.rose,
            ),
            const SizedBox(height: 10),
            StaggeredEntrance(
              index: 5,
              child: _buildDailyCard(context, store, officerNames),
            ),
            const SizedBox(height: 18),

            _SectionLabel(
              label: 'Export Settings',
              icon: Icons.tune_rounded,
              color: GlassPalette.inkMuted(context),
            ),
            const SizedBox(height: 10),
            _buildSettingsCard(context),
          ],
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    AppraisalStore store,
    int officerCount,
    List<_StageSpec> stages,
  ) {
    return GlassCard(
      tintColor: GlassPalette.emerald,
      tintAlpha: 0.12,
      borderColor: GlassPalette.emerald.withValues(alpha: 0.32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SculptedIconBadge(
                icon: Icons.file_download_rounded,
                color: GlassPalette.emerald,
                size: 46,
                iconSize: 23,
                borderRadius: 14,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Excel Exports',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${store.config.termTitle} • Week ${store.effectiveCurrentWeek}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: GlassPalette.inkMuted(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _HeaderStat(
                label: 'Teachers',
                value: '${store.teachers.length}',
                color: GlassPalette.cyan,
              ),
              const SizedBox(width: 8),
              _HeaderStat(
                label: 'Records',
                value: '${store.submissions.length}',
                color: GlassPalette.violet,
              ),
              const SizedBox(width: 8),
              _HeaderStat(
                label: 'Officers',
                value: '$officerCount',
                color: GlassPalette.amber,
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.emerald,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              onPressed: _busy ? null : () => _downloadAll(store, stages),
              icon: _busyKey == _keyAll
                  ? const SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.download_for_offline_rounded, size: 19),
              label: Text(
                _busyKey == _keyAll
                    ? 'Preparing all workbooks...'
                    : 'Download All (Appraisal + 4 Stages)',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStageGrid(
    AppraisalStore store,
    List<_StageSpec> stages,
    bool wide,
  ) {
    Widget tileFor(int i) {
      final s = stages[i];
      final total = store.teachersForCategory(s.category).length;
      final assessed = store.assessedTeacherCountForCategory(s.category);
      return StaggeredEntrance(
        index: i + 1,
        child: _ExportTile(
          title: s.title,
          filename: s.filename,
          description: s.description,
          statLabel: '$assessed / $total assessed',
          progress: total == 0 ? 0 : (assessed / total).clamp(0.0, 1.0),
          color: s.color,
          icon: s.icon,
          busy: _busyKey == s.key,
          disabled: _busy,
          onDownload: () => _runExport(
            s.key,
            s.title,
            () => store.exportCategoryWorkbook(s.category),
          ),
        ),
      );
    }

    if (!wide) {
      return Column(
        children: [
          for (var i = 0; i < stages.length; i++) ...[
            tileFor(i),
            if (i < stages.length - 1) const SizedBox(height: 12),
          ],
        ],
      );
    }

    return Column(
      children: [
        for (var r = 0; r < stages.length; r += 2) ...[
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: tileFor(r)),
                const SizedBox(width: 12),
                Expanded(
                  child: r + 1 < stages.length
                      ? tileFor(r + 1)
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
          if (r + 2 < stages.length) const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildDailyCard(
    BuildContext context,
    AppraisalStore store,
    List<String> officerNames,
  ) {
    final dailyMatchCount = store.submissions.where((s) {
      final sameOfficer = _dailyOfficerName.isEmpty ||
          s.officerName.trim().toUpperCase() ==
              _dailyOfficerName.trim().toUpperCase();
      return sameOfficer && s.weekNumber == _dailyWeek;
    }).length;
    final busy = _busyKey == _keyDaily;

    return GlassCard(
      tintColor: GlassPalette.rose,
      tintAlpha: 0.10,
      borderColor: GlassPalette.rose.withValues(alpha: 0.34),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _TileHeader(
            title: 'Daily Assessment Sheet',
            filename: 'JCBest_Daily_Assessment.xlsx',
            color: GlassPalette.rose,
            icon: Icons.fact_check_rounded,
          ),
          const SizedBox(height: 8),
          Text(
            'Monday–Thursday, Saturday, Night & auto-calculated collation tabs for one officer (or all) in a selected week.',
            style: TextStyle(
              fontSize: 12,
              color: GlassPalette.inkSecondary(context),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: DropdownButtonFormField<String>(
                  initialValue: _dailyOfficerName,
                  dropdownColor: GlassPalette.surfaceDialog(context),
                  isExpanded: true,
                  style: TextStyle(
                    color: GlassPalette.inkPrimary(context),
                    fontSize: 12.5,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Directorate Officer',
                    labelStyle: TextStyle(
                      color: GlassPalette.inkMuted(context),
                      fontSize: 12,
                    ),
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<String>(
                      value: '',
                      child: Text('All Officers'),
                    ),
                    ...officerNames.map(
                      (name) => DropdownMenuItem<String>(
                        value: name,
                        child: Text(name, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _dailyOfficerName = v ?? ''),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<int>(
                  initialValue: _dailyWeek,
                  dropdownColor: GlassPalette.surfaceDialog(context),
                  style: TextStyle(
                    color: GlassPalette.inkPrimary(context),
                    fontSize: 12.5,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Week',
                    labelStyle: TextStyle(
                      color: GlassPalette.inkMuted(context),
                      fontSize: 12,
                    ),
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                  items: List.generate(
                    11,
                    (i) => DropdownMenuItem<int>(
                      value: i + 1,
                      child: Text('Week ${i + 1}'),
                    ),
                  ),
                  onChanged: _busy
                      ? null
                      : (v) {
                          if (v != null) setState(() => _dailyWeek = v);
                        },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _DownloadRow(
            statLabel: '$dailyMatchCount records in Week $_dailyWeek',
            color: GlassPalette.rose,
            busy: busy,
            disabled: _busy,
            onDownload: () => _runExport(
              _keyDaily,
              'Daily Assessment Sheet',
              () => store.exportDailyAssessmentWorkbook(
                officerName: _dailyOfficerName,
                weekNumber: _dailyWeek,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsCard(BuildContext context) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Term title and divisors used in the exported workbooks.',
            style: TextStyle(
              fontSize: 12,
              color: GlassPalette.inkSecondary(context),
            ),
          ),
          const SizedBox(height: 10),
          GlassTextField(
            controller: _termCtrl,
            hint: 'Term Title',
            prefixIcon: Icons.school_outlined,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: GlassTextField(
                  controller: _nurDivCtrl,
                  hint: 'Nur/Pri Divisor (113)',
                  keyboardType: TextInputType.number,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassTextField(
                  controller: _secDivCtrl,
                  hint: 'Secondary Divisor (115)',
                  keyboardType: TextInputType.number,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.cyan,
                foregroundColor: GlassPalette.bgDeep,
              ),
              onPressed: _busy ? null : _saveConfig,
              icon: const Icon(Icons.save_rounded, size: 18),
              label: const Text(
                'Save Settings',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? GlassPalette.rose : null,
        content: Text(message),
      ),
    );
  }

  Future<void> _runExport(
    String key,
    String label,
    Future<String> Function() action,
  ) async {
    if (_busy) return;
    setState(() => _busyKey = key);
    try {
      final msg = await action();
      _showSnack(msg.trim().isEmpty ? '$label downloaded.' : msg);
    } catch (e) {
      _showSnack(
        '$label export failed: ${e.toString().replaceFirst('Exception: ', '')}',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _downloadAll(
    AppraisalStore store,
    List<_StageSpec> stages,
  ) async {
    if (_busy) return;
    setState(() => _busyKey = _keyAll);
    final jobs = <(String, Future<String> Function())>[
      ("Teachers' Appraisal", store.exportMasterAppraisalWorkbook),
      for (final s in stages)
        (s.title, () => store.exportCategoryWorkbook(s.category)),
    ];
    final failed = <String>[];
    for (final (label, job) in jobs) {
      try {
        await job();
      } catch (_) {
        failed.add(label);
      }
    }
    if (!mounted) return;
    setState(() => _busyKey = null);
    if (failed.isEmpty) {
      _showSnack('Downloaded all ${jobs.length} workbooks.');
    } else {
      _showSnack(
        'Downloaded ${jobs.length - failed.length}/${jobs.length}. Failed: ${failed.join(', ')}',
        isError: true,
      );
    }
  }

  Future<void> _saveConfig() async {
    final nur = double.tryParse(_nurDivCtrl.text.trim()) ?? 113.0;
    final sec = double.tryParse(_secDivCtrl.text.trim()) ?? 115.0;
    await widget.store.updateConfig(
      widget.store.config.copyWith(
        termTitle: _termCtrl.text.trim().isEmpty
            ? widget.store.config.termTitle
            : _termCtrl.text.trim(),
        nurPriDivisor: nur > 0 ? nur : 113.0,
        secDivisor: sec > 0 ? sec : 115.0,
      ),
    );
    _showSnack('Export settings updated.');
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({
    required this.label,
    required this.icon,
    required this.color,
  });

  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: GlassPalette.accentInk(context, color)),
          const SizedBox(width: 8),
          Text(
            label.toUpperCase(),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: GlassPalette.inkMuted(context),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Divider(height: 1, color: GlassPalette.dividerColor(context)),
          ),
        ],
      ),
    );
  }
}

class _HeaderStat extends StatelessWidget {
  const _HeaderStat({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: color.withValues(alpha: 0.12),
          border: Border.all(color: color.withValues(alpha: 0.30)),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: GlassPalette.accentInk(context, color),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: GlassPalette.inkSecondary(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TileHeader extends StatelessWidget {
  const _TileHeader({
    required this.title,
    required this.filename,
    required this.color,
    required this.icon,
    this.badgeSize = 42,
  });

  final String title;
  final String filename;
  final Color color;
  final IconData icon;
  final double badgeSize;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SculptedIconBadge(
          icon: icon,
          color: color,
          size: badgeSize,
          iconSize: badgeSize * 0.5,
          borderRadius: 13,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: GlassPalette.inkPrimary(context),
                ),
              ),
              const SizedBox(height: 1),
              Text(
                filename,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: GlassPalette.accentInk(context, color),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DownloadRow extends StatelessWidget {
  const _DownloadRow({
    required this.statLabel,
    required this.color,
    required this.busy,
    required this.disabled,
    required this.onDownload,
  });

  final String statLabel;
  final Color color;
  final bool busy;
  final bool disabled;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final fg = ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : GlassPalette.bgDeep;
    return Row(
      children: [
        Expanded(
          child: Text(
            statLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              color: GlassPalette.inkMuted(context),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 8),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: color,
            foregroundColor: fg,
          ),
          onPressed: disabled ? null : onDownload,
          icon: busy
              ? SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                )
              : const Icon(Icons.download_rounded, size: 17),
          label: Text(
            busy ? 'Preparing...' : 'Download .xlsx',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
          ),
        ),
      ],
    );
  }
}

class _ExportTile extends StatelessWidget {
  const _ExportTile({
    required this.title,
    required this.filename,
    required this.description,
    required this.statLabel,
    required this.color,
    required this.icon,
    required this.busy,
    required this.disabled,
    required this.onDownload,
    this.progress,
    this.featured = false,
  });

  final String title;
  final String filename;
  final String description;
  final String statLabel;
  final Color color;
  final IconData icon;
  final bool busy;
  final bool disabled;
  final VoidCallback onDownload;
  final double? progress;
  final bool featured;

  @override
  Widget build(BuildContext context) {
    final accent = GlassPalette.accentInk(context, color);
    return GlassCard(
      tintColor: color,
      tintAlpha: featured ? 0.13 : 0.10,
      borderColor: color.withValues(alpha: featured ? 0.42 : 0.34),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _TileHeader(
            title: title,
            filename: filename,
            color: color,
            icon: icon,
            badgeSize: featured ? 48 : 42,
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: TextStyle(
              fontSize: 12,
              color: GlassPalette.inkSecondary(context),
              height: 1.35,
            ),
          ),
          if (progress != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: color.withValues(alpha: 0.14),
                valueColor: AlwaysStoppedAnimation<Color>(accent),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _DownloadRow(
            statLabel: statLabel,
            color: color,
            busy: busy,
            disabled: disabled,
            onDownload: onDownload,
          ),
        ],
      ),
    );
  }
}
