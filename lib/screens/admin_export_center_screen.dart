import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Official Excel Template Export Center & Term/Divisor Settings.
class AdminExportCenterScreen extends StatefulWidget {
  const AdminExportCenterScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AdminExportCenterScreen> createState() =>
      _AdminExportCenterScreenState();
}

class _AdminExportCenterScreenState extends State<AdminExportCenterScreen> {
  late TextEditingController _termCtrl;
  late TextEditingController _nurDivCtrl;
  late TextEditingController _secDivCtrl;
  bool _exporting = false;
  String _dailyOfficerName = '';
  int _dailyWeek = 1;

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

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final config = store.config;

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

    final dailyMatchCount = store.submissions.where((s) {
      final sameOfficer = _dailyOfficerName.isEmpty ||
          s.officerName.trim().toUpperCase() ==
              _dailyOfficerName.trim().toUpperCase();
      return sameOfficer && s.weekNumber == _dailyWeek;
    }).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        GlassCard(
          tintColor: GlassPalette.emerald,
          tintAlpha: 0.12,
          borderColor: GlassPalette.emerald.withValues(alpha: 0.32),
          child: const Text(
            'Official Excel Exports',
            style: TextStyle(
              fontSize: 17.5,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 12),

        // 1. Teachers' Appraisal Master Template
        _ExportCard(
          title: "Teachers' Appraisal Master",
          filename: 'JCBest_Teachers_Appraisal.xlsx',
          description:
              '10 PARAMETERS, NURSERY-PRIMARY SCHOOL AVERAGE (4/${config.nurPriDivisor.toStringAsFixed(0)}), SECONDARY SCHOOL AVERAGE (4/${config.secDivisor.toStringAsFixed(0)}) & HODs.',
          stats:
              '${store.teachers.length} teachers • ${store.submissions.length} records',
          color: GlassPalette.amber,
          icon: Icons.workspace_premium_rounded,
          busy: _exporting,
          onDownload: () =>
              _runExport(() => store.exportMasterAppraisalWorkbook()),
        ),

        // 2. Daily Assessment Template (with Officer + Week selector)
        GlassCard(
          margin: const EdgeInsets.only(bottom: 12),
          tintColor: GlassPalette.rose,
          tintAlpha: 0.10,
          borderColor: GlassPalette.rose.withValues(alpha: 0.34),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: GlassPalette.rose.withValues(alpha: 0.22),
                    ),
                    child: const Icon(
                      Icons.fact_check_rounded,
                      color: GlassPalette.rose,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Daily Assessment Sheet',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          'JCBest_Daily_Assessment.xlsx',
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: GlassPalette.rose,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'MONDAY–THURSDAY, SATURDAY, NIGHT & auto-calculated COLLATION tabs.',
                style: TextStyle(
                  fontSize: 12,
                  color: GlassPalette.textSecondary,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: DropdownButtonFormField<String>(
                      initialValue: _dailyOfficerName,
                      dropdownColor: GlassPalette.bgMid,
                      isExpanded: true,
                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                      decoration: const InputDecoration(
                        labelText: 'Directorate Officer',
                        labelStyle: TextStyle(
                          color: GlassPalette.textMuted,
                          fontSize: 12,
                        ),
                        isDense: true,
                        border: OutlineInputBorder(),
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
                      onChanged: _exporting
                          ? null
                          : (v) => setState(() => _dailyOfficerName = v ?? ''),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<int>(
                      initialValue: _dailyWeek,
                      dropdownColor: GlassPalette.bgMid,
                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                      decoration: const InputDecoration(
                        labelText: 'Week',
                        labelStyle: TextStyle(
                          color: GlassPalette.textMuted,
                          fontSize: 12,
                        ),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: List.generate(
                        11,
                        (i) => DropdownMenuItem<int>(
                          value: i + 1,
                          child: Text('Week ${i + 1}'),
                        ),
                      ),
                      onChanged: _exporting
                          ? null
                          : (v) {
                              if (v != null) setState(() => _dailyWeek = v);
                            },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '$dailyMatchCount records in Week $_dailyWeek',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: GlassPalette.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GlassPalette.rose,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _exporting
                        ? null
                        : () => _runExport(
                              () => store.exportDailyAssessmentWorkbook(
                                officerName: _dailyOfficerName,
                                weekNumber: _dailyWeek,
                              ),
                            ),
                    icon: const Icon(Icons.download_rounded, size: 17),
                    label: const Text(
                      'Download .xlsx',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // 3. Nursery / Primary Assessment Template
        _ExportCard(
          title: 'Nursery / Primary Assessment',
          filename: 'JCBest_Nursery_Primary_Assessment.xlsx',
          description:
              'Dept. Monthly AVG., WEEKLY AVERAGE & per-teacher tabs (4/${config.nurPriDivisor.toStringAsFixed(0)}).',
          stats:
              '${store.assessedTeacherCountForCategory(AssessmentCategory.nurseryPrimary)}/${store.teachersForCategory(AssessmentCategory.nurseryPrimary).length} assessed',
          color: GlassPalette.cyan,
          icon: Icons.child_care_rounded,
          busy: _exporting,
          onDownload: () => _runExport(
            () => store.exportCategoryWorkbook(
              AssessmentCategory.nurseryPrimary,
            ),
          ),
        ),

        // 4. Secondary Assessment Template
        _ExportCard(
          title: 'Secondary Assessment',
          filename: 'JCBest_Secondary_Assessment.xlsx',
          description:
              'Dept. Monthly AVG.SEC, WEEKLY AVERAGE (with Principals & HODs) & per-teacher tabs (4/${config.secDivisor.toStringAsFixed(0)}).',
          stats:
              '${store.assessedTeacherCountForCategory(AssessmentCategory.secondary)}/${store.teachersForCategory(AssessmentCategory.secondary).length} assessed',
          color: GlassPalette.violet,
          icon: Icons.school_rounded,
          busy: _exporting,
          onDownload: () => _runExport(
            () => store.exportCategoryWorkbook(AssessmentCategory.secondary),
          ),
        ),

        // 5. Night Assessment Template
        _ExportCard(
          title: 'Night Assessment',
          filename: 'JCBest_Night_Assessment.xlsx',
          description:
              'GENERAL AVERAGE, MALE INPUTATIONS & FEMALE INPUTATIONS.',
          stats:
              '${store.assessedTeacherCountForCategory(AssessmentCategory.nightSchool)}/${store.teachersForCategory(AssessmentCategory.nightSchool).length} assessed',
          color: GlassPalette.indigo,
          icon: Icons.nightlight_round,
          busy: _exporting,
          onDownload: () => _runExport(
            () => store.exportCategoryWorkbook(AssessmentCategory.nightSchool),
          ),
        ),

        // 6. Saturday Assessment Template
        _ExportCard(
          title: 'Saturday Assessment',
          filename: 'JCBest_Saturday_Assessment.xlsx',
          description:
              'GENERAL AVERAGE, PRIMARY INPUTATIONS & SECONDARY INPUTATIONS.',
          stats:
              '${store.assessedTeacherCountForCategory(AssessmentCategory.saturdaySchool)}/${store.teachersForCategory(AssessmentCategory.saturdaySchool).length} assessed',
          color: GlassPalette.emerald,
          icon: Icons.wb_sunny_rounded,
          busy: _exporting,
          onDownload: () => _runExport(
            () =>
                store.exportCategoryWorkbook(AssessmentCategory.saturdaySchool),
          ),
        ),

        const SizedBox(height: 10),
        // Term & Divisor Settings
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Term & Divisor Settings',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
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
                  onPressed: _saveConfig,
                  icon: const Icon(Icons.save_rounded, size: 18),
                  label: const Text(
                    'Save Settings',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _runExport(Future<String> Function() action) async {
    setState(() => _exporting = true);
    try {
      final msg = await action();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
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
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Settings updated.')),
      );
    }
  }
}

class _ExportCard extends StatelessWidget {
  const _ExportCard({
    required this.title,
    required this.filename,
    required this.description,
    required this.stats,
    required this.color,
    required this.icon,
    required this.busy,
    required this.onDownload,
  });

  final String title;
  final String filename;
  final String description;
  final String stats;
  final Color color;
  final IconData icon;
  final bool busy;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      margin: const EdgeInsets.only(bottom: 12),
      tintColor: color,
      tintAlpha: 0.10,
      borderColor: color.withValues(alpha: 0.34),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: color.withValues(alpha: 0.22),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      filename,
                      style: TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: color,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: const TextStyle(
              fontSize: 12,
              color: GlassPalette.textSecondary,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                stats,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: GlassPalette.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: color,
                  foregroundColor: GlassPalette.bgDeep,
                ),
                onPressed: busy ? null : onDownload,
                icon: const Icon(Icons.download_rounded, size: 17),
                label: const Text(
                  'Download .xlsx',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
