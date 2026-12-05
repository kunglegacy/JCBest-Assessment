import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Dedicated Admin Excel Download Center + Term/Divisor Formula Settings + Sign Out.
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

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        GlassCard(
          tintColor: GlassPalette.emerald,
          tintAlpha: 0.12,
          borderColor: GlassPalette.emerald.withValues(alpha: 0.32),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Live Multi-Sheet Excel Download Center',
                style: TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'Download real, formula-enabled .xlsx workbooks recalculated in real time from all Directorate officer submissions.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: GlassPalette.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 1. Final Master Appraisal Workbook (Highlighted)
        _ExportCard(
          title: "Final Teacher's Appraisal Master Sheet",
          filename: "FIRST TERM TEACHER'S APPRAISAL MASTER.xlsx",
          description:
              'Matches FIRST TERM 2627 TEACHER\'S APPRAISAL layout with 10 PARAMETERS, NURSERY-PRIMARY (4/${config.nurPriDivisor.toStringAsFixed(0)}), SECONDARY (4/${config.secDivisor.toStringAsFixed(0)}), NIGHT, and SATURDAY tabs.',
          stats: '${store.teachers.length} teachers • ${store.submissions.length} records',
          color: GlassPalette.amber,
          icon: Icons.workspace_premium_rounded,
          busy: _exporting,
          onDownload: () => _runExport(() => store.exportMasterAppraisalWorkbook()),
        ),

        // 2. Nursery / Primary
        _ExportCard(
          title: 'Nursery / Primary Assessment Sheet',
          filename: 'NUR-PRI ASSESSMENT.xlsx',
          description:
              'Dept. Monthly AVG., Cycle 1/2 WEEKLY AVERAGE (4/${config.nurPriDivisor.toStringAsFixed(0)}), and RAW SUBMISSIONS.',
          stats:
              '${store.assessedTeacherCountForCategory(AssessmentCategory.nurseryPrimary)}/${store.teachersForCategory(AssessmentCategory.nurseryPrimary).length} assessed',
          color: GlassPalette.cyan,
          icon: Icons.child_care_rounded,
          busy: _exporting,
          onDownload: () => _runExport(
            () => store.exportCategoryWorkbook(AssessmentCategory.nurseryPrimary),
          ),
        ),

        // 3. Secondary
        _ExportCard(
          title: 'Secondary Assessment Sheet',
          filename: 'SEC ASSESSMENT.xlsx',
          description:
              'Dept. Monthly AVG.SEC, Cycle 1/2 WEEKLY AVERAGE (4/${config.secDivisor.toStringAsFixed(0)}), and RAW SUBMISSIONS.',
          stats:
              '${store.assessedTeacherCountForCategory(AssessmentCategory.secondary)}/${store.teachersForCategory(AssessmentCategory.secondary).length} assessed',
          color: GlassPalette.violet,
          icon: Icons.school_rounded,
          busy: _exporting,
          onDownload: () => _runExport(
            () => store.exportCategoryWorkbook(AssessmentCategory.secondary),
          ),
        ),

        // 4. Night School
        _ExportCard(
          title: 'Night School Assessment Sheet',
          filename: 'NIGHT SCHOOL ASSESSMENT.xlsx',
          description:
              'GENERAL AVERAGE (Direct Mean), MALE INPUTATIONS, and FEMALE INPUTATIONS.',
          stats:
              '${store.assessedTeacherCountForCategory(AssessmentCategory.nightSchool)}/${store.teachersForCategory(AssessmentCategory.nightSchool).length} assessed',
          color: GlassPalette.indigo,
          icon: Icons.nightlight_round,
          busy: _exporting,
          onDownload: () => _runExport(
            () => store.exportCategoryWorkbook(AssessmentCategory.nightSchool),
          ),
        ),

        // 5. Saturday School
        _ExportCard(
          title: 'Saturday School Assessment Sheet',
          filename: 'SATURDAY SCHOOL ASSESSMENT.xlsx',
          description:
              'GENERAL AVERAGE (Direct Mean), PRIMARY INPUTATIONS, and SECONDARY INPUTATIONS.',
          stats:
              '${store.assessedTeacherCountForCategory(AssessmentCategory.saturdaySchool)}/${store.teachersForCategory(AssessmentCategory.saturdaySchool).length} assessed',
          color: GlassPalette.emerald,
          icon: Icons.wb_sunny_rounded,
          busy: _exporting,
          onDownload: () => _runExport(
            () => store.exportCategoryWorkbook(AssessmentCategory.saturdaySchool),
          ),
        ),

        const SizedBox(height: 10),
        // Term & Divisor Settings
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Term & Scoring Formula Settings',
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
                    'Save Term & Divisors',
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
        const SnackBar(content: Text('Updated term & formula settings.')),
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
