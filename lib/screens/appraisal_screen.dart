import 'package:flutter/material.dart';
import '../models/assessment_models.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

class AppraisalScreen extends StatefulWidget {
  const AppraisalScreen({
    super.key,
    required this.store,
    required this.initialCategory,
  });

  final AppraisalStore store;
  final AssessmentCategory initialCategory;

  @override
  State<AppraisalScreen> createState() => _AppraisalScreenState();
}

class _AppraisalScreenState extends State<AppraisalScreen> {
  late AssessmentCategory _category;
  String? _selectedDepartment;
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _category = widget.initialCategory;
  }

  @override
  void didUpdateWidget(covariant AppraisalScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCategory != widget.initialCategory &&
        _category != widget.initialCategory) {
      setState(() {
        _category = widget.initialCategory;
        _selectedDepartment = null;
      });
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reports = widget.store.reportsForCategory(_category);
    final accent = GlassPalette.accentForCategory(_category);
    final query = _searchCtrl.text.trim().toLowerCase();

    final visibleReports = _selectedDepartment == null
        ? reports
        : reports
            .where((r) => r.departmentName == _selectedDepartment)
            .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        // Header & Formula badge
        GlassCard(
          tintColor: accent,
          tintAlpha: 0.11,
          borderColor: accent.withValues(alpha: 0.30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Automated Teacher Appraisal',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: GlassPalette.inkPrimary(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Live department rankings & term averages',
                          style: TextStyle(
                            fontSize: 12,
                            color: GlassPalette.inkSecondary(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  GlassPill(
                    label: _category.isWeighted
                        ? '4/${widget.store.config.divisorFor(_category).toStringAsFixed(0)} Wt'
                        : 'Direct Avg',
                    icon: Icons.functions_rounded,
                    color: accent,
                    selected: true,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: AssessmentCategory.values.map((cat) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GlassPill(
                        label: cat.shortLabel,
                        icon: GlassPalette.iconForCategory(cat),
                        color: GlassPalette.accentForCategory(cat),
                        selected: _category == cat,
                        onTap: () {
                          setState(() {
                            _category = cat;
                            _selectedDepartment = null;
                          });
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 10),
              GlassTextField(
                controller: _searchCtrl,
                hint: 'Filter teachers by name...',
                prefixIcon: Icons.search_rounded,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: GlassPill(
                        label: 'All Departments (${reports.length})',
                        color: accent,
                        selected: _selectedDepartment == null,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        fontSize: 11,
                        onTap: () => setState(() => _selectedDepartment = null),
                      ),
                    ),
                    ...reports.map((rep) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: GlassPill(
                          label: _shortDept(rep.departmentName),
                          color: accent,
                          selected: _selectedDepartment == rep.departmentName,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          fontSize: 11,
                          onTap: () => setState(
                            () => _selectedDepartment = rep.departmentName,
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (visibleReports.isEmpty)
          GlassCard(
            child: Text(
              'No live assessments recorded for this program yet. Rankings and department averages will populate automatically as Directorate officers submit assessments.',
              style: TextStyle(
                fontSize: 13,
                color: GlassPalette.inkSecondary(context),
              ),
            ),
          ),

        // Department Sections
        ...visibleReports.map((report) {
          final filteredTeachers = query.isEmpty
              ? report.rankedTeachers
              : report.rankedTeachers
                  .where((r) => r.teacher.name.toLowerCase().contains(query))
                  .toList();

          if (filteredTeachers.isEmpty) {
            return const SizedBox.shrink();
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        report.departmentName,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: GlassPalette.accentInk(context, accent),
                        ),
                      ),
                    ),
                    GlassPill(
                      label: 'Export .xlsx',
                      icon: Icons.download_rounded,
                      color: GlassPalette.emerald,
                      selected: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      fontSize: 11,
                      onTap: () => _exportDeptExcel(context, report),
                    ),
                  ],
                ),
              ),

              ...List.generate(filteredTeachers.length, (idx) {
                final item = filteredTeachers[idx];
                final rank = report.rankedTeachers.indexOf(item) + 1;
                final bandColor = item.hasScores
                    ? GlassPalette.accentInk(
                        context,
                        GlassPalette.colorForBand(item.ratingBand),
                      )
                    : GlassPalette.inkMuted(context);

                return StaggeredEntrance(
                  index: idx,
                  offsetY: 8,
                  child: GlassCard(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    tintColor: item.hasScores
                        ? GlassPalette.colorForBand(item.ratingBand)
                        : null,
                    tintAlpha: item.hasScores ? 0.09 : 0.04,
                    borderColor: item.hasScores
                        ? GlassPalette.colorForBand(item.ratingBand)
                            .withValues(alpha: 0.34)
                        : GlassPalette.subtleTileBorder(context),
                    onTap: () => _showTeacherDetail(context, item),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: GlassPalette.isLight(context)
                                ? LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: rank <= 3 && item.hasScores
                                        ? [
                                            Color.alphaBlend(
                                              GlassPalette.amber
                                                  .withValues(alpha: 0.16),
                                              GlassPalette.lightCardTop,
                                            ),
                                            Color.alphaBlend(
                                              GlassPalette.amber
                                                  .withValues(alpha: 0.24),
                                              GlassPalette.lightCardBottom,
                                            ),
                                          ]
                                        : const [
                                            GlassPalette.lightCardTop,
                                            GlassPalette.lightCardBottom,
                                          ],
                                  )
                                : null,
                            color: GlassPalette.isLight(context)
                                ? null
                                : (rank <= 3 && item.hasScores
                                    ? GlassPalette.amber.withValues(alpha: 0.16)
                                    : GlassPalette.subtleTileBg(context)),
                            border: Border.all(
                              color: rank <= 3 && item.hasScores
                                  ? GlassPalette.accentInk(
                                      context,
                                      GlassPalette.amber,
                                    ).withValues(alpha: 0.55)
                                  : (GlassPalette.isLight(context)
                                      ? Colors.white.withValues(alpha: 0.92)
                                      : GlassPalette.subtleTileBorder(context)),
                              width: GlassPalette.isLight(context) ? 1.3 : 1.0,
                            ),
                            boxShadow: GlassPalette.isLight(context)
                                ? [
                                    const BoxShadow(
                                      color: GlassPalette.lightShadowLight,
                                      blurRadius: 6,
                                      offset: Offset(-2.5, -2.5),
                                    ),
                                    BoxShadow(
                                      color: GlassPalette.lightShadowDark
                                          .withValues(alpha: 0.68),
                                      blurRadius: 7,
                                      offset: const Offset(2.5, 3.5),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Center(
                            child: Text(
                              '$rank',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: rank <= 3 && item.hasScores
                                    ? GlassPalette.accentInk(
                                        context,
                                        GlassPalette.amber,
                                      )
                                    : GlassPalette.inkPrimary(context),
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
                              '${item.teacher.code.isNotEmpty ? '${item.teacher.code} • ' : ''}${item.teacher.name}',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: GlassPalette.inkPrimary(context),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              item.hasScores
                                  ? '${item.totalEvaluations} eval(s) • ${item.cycles.length} cycle(s) • ${item.ratingBand.label}'
                                  : item.totalAbsences > 0
                                      ? '${item.totalAbsences} absence(s) logged'
                                      : 'Pending assessment',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: item.hasScores
                                    ? bandColor
                                    : GlassPalette.inkMuted(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (item.hasScores) ...[
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              item.finalTotal.toStringAsFixed(2),
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.inkPrimary(context),
                              ),
                            ),
                            Text(
                              'Avg ${item.finalAverage.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontSize: 11,
                                color: GlassPalette.inkSecondary(context),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 10),
                        ScoreRing(
                          progress: item.normalizedProgress,
                          centerText: item.finalAverage.toStringAsFixed(2),
                          subText: 'AVG',
                          color: bandColor,
                          size: 46,
                          strokeWidth: 4.5,
                        ),
                      ] else
                        Icon(
                          Icons.hourglass_empty_rounded,
                          color: GlassPalette.inkMuted(context),
                          size: 20,
                        ),
                    ],
                  ),
                ),
                );
              }),

              // Department Average Card
              if (report.assessedTeacherCount > 0)
                GlassCard(
                  margin: const EdgeInsets.only(bottom: 18),
                  tintColor: GlassPalette.emerald,
                  tintAlpha: 0.12,
                  borderColor: GlassPalette.emerald.withValues(alpha: 0.35),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'DEPARTMENT AVERAGE',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                              color: GlassPalette.accentInk(
                                context,
                                GlassPalette.emerald,
                              ),
                            ),
                          ),
                          Text(
                            '${report.assessedTeacherCount} assessed teacher(s)',
                            style: TextStyle(
                              fontSize: 12,
                              color: GlassPalette.inkSecondary(context),
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            'Total ${report.departmentTotalAverage.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: GlassPalette.inkPrimary(context),
                            ),
                          ),
                          Text(
                            'Avg ${report.departmentOverallAverage.toStringAsFixed(3)}',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: GlassPalette.accentInk(
                                context,
                                GlassPalette.emerald,
                              ),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          );
        }),
      ],
    );
  }

  String _shortDept(String full) {
    return full
        .replaceAll('; UK PRIMARY', '')
        .replaceAll('; UK COLLEGE', '')
        .replaceAll(' DEPARTMENT', '');
  }

  void _showTeacherDetail(
    BuildContext context,
    TeacherAppraisalResult result,
  ) {
    final submissions = widget.store.submissionsForTeacher(
      result.teacher.id,
      result.teacher.category,
    );
    final bandColor = result.hasScores
        ? GlassPalette.accentInk(
            context,
            GlassPalette.colorForBand(result.ratingBand),
          )
        : GlassPalette.inkMuted(context);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.78,
          maxChildSize: 0.94,
          minChildSize: 0.45,
          builder: (_, scrollCtrl) {
            return GlassCard(
              borderRadius: 28,
              tintColor: GlassPalette.surfaceDialog(ctx),
              tintAlpha: 0.96,
              child: ListView(
                controller: scrollCtrl,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${result.teacher.code.isNotEmpty ? '${result.teacher.code} • ' : ''}${result.teacher.name}',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: GlassPalette.inkPrimary(ctx),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${result.teacher.department} • ${result.teacher.category.label}',
                              style: TextStyle(
                                fontSize: 12,
                                color: GlassPalette.inkSecondary(ctx),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (result.hasScores)
                        ScoreRing(
                          progress: result.normalizedProgress,
                          centerText: result.finalAverage.toStringAsFixed(2),
                          subText: result.ratingBand.label,
                          color: bandColor,
                          size: 64,
                          strokeWidth: 5.5,
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  GlassCard(
                    tintColor: result.hasScores
                        ? GlassPalette.colorForBand(result.ratingBand)
                        : null,
                    tintAlpha: 0.12,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _DetailStat(
                          label: 'Final Total',
                          value: result.finalTotal.toStringAsFixed(3),
                        ),
                        _DetailStat(
                          label: 'Final Avg',
                          value: result.finalAverage.toStringAsFixed(3),
                        ),
                        _DetailStat(
                          label: 'Evaluations',
                          value: '${result.totalEvaluations}',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '10-PARAMETER BREAKDOWN',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: GlassPalette.inkMuted(ctx),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...List.generate(kAssessmentRubric.length, (i) {
                    final p = kAssessmentRubric[i];
                    final val = result.finalByParameter[i];
                    final maxEst = result.teacher.category.isWeighted
                        ? p.maxRawScore *
                            p.unitWeight *
                            (4.0 /
                                widget.store.config
                                    .divisorFor(result.teacher.category))
                        : p.maxRawScore;
                    final frac = maxEst > 0 ? (val / maxEst).clamp(0.0, 1.0) : 0.0;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  '${p.number}. ${p.title} (${p.shortHeader})',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: GlassPalette.inkSecondary(ctx),
                                  ),
                                ),
                              ),
                              Text(
                                val.toStringAsFixed(3),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: GlassPalette.inkPrimary(ctx),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: frac,
                              minHeight: 5,
                              backgroundColor: GlassPalette.dividerColor(ctx),
                              valueColor:
                                  AlwaysStoppedAnimation<Color>(bandColor),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  if (result.cycles.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'CYCLE SUMMARY',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: GlassPalette.inkMuted(ctx),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...result.cycles.map(
                      (c) => GlassCard(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Cycle ${c.cycleNumber} (${c.evaluatorCount} evals${c.absentCount > 0 ? ', ${c.absentCount} absent' : ''})',
                              style: TextStyle(
                                color: GlassPalette.inkPrimary(ctx),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              'Total ${c.total.toStringAsFixed(2)} • Avg ${c.average.toStringAsFixed(2)}',
                              style: TextStyle(
                                color: GlassPalette.accentInk(
                                  ctx,
                                  GlassPalette.cyan,
                                ),
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (submissions.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'ASSESSED BY',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: GlassPalette.inkMuted(ctx),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...submissions.map(
                      (s) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          s.isAbsent
                              ? Icons.person_off_rounded
                              : Icons.check_circle_outline_rounded,
                          color: GlassPalette.accentInk(
                            ctx,
                            s.isAbsent
                                ? GlassPalette.rose
                                : GlassPalette.emerald,
                          ),
                          size: 18,
                        ),
                        title: Text(
                          '${s.officerName} • Wk ${s.weekNumber} (${s.dayOfWeek})',
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(ctx),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        trailing: Text(
                          s.isAbsent
                              ? 'ABSENT'
                              : 'Raw ${s.totalRawScore.toStringAsFixed(1)}',
                          style: TextStyle(
                            color: s.isAbsent
                                ? GlassPalette.accentInk(ctx, GlassPalette.rose)
                                : GlassPalette.inkSecondary(ctx),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _exportDeptExcel(
    BuildContext context,
    DepartmentAppraisalReport report,
  ) async {
    final msg = await widget.store.exportDepartmentExcel(report);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg)),
      );
    }
  }
}

class _DetailStat extends StatelessWidget {
  const _DetailStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: GlassPalette.inkPrimary(context),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: GlassPalette.inkMuted(context),
          ),
        ),
      ],
    );
  }
}
