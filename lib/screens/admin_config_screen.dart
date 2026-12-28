import 'package:flutter/material.dart';
import '../models/phase2_models.dart';
import '../services/allocation_engine.dart';
import '../state/appraisal_store.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Centralized Admin Panel Configuration Screen:
/// - Term, Academic Session, Week 1 Start Date & Term Rollover
/// - Total Active Weeks (exact engine & Excel week count; zero trailing blanks)
/// - Active Weekday Assessment Days & CBT Day(s) selector
/// - Saturday/Night week ranges & Blanket "ALL" Saturday supervision weeks
/// - Location Capacity & SDU Effort Weighting (`LocationProfile`)
/// - Active Officer Eligibility quick controls (Residency & Directorate Leadership)
class AdminConfigScreen extends StatefulWidget {
  const AdminConfigScreen({super.key, required this.store});

  final AppraisalStore store;

  @override
  State<AdminConfigScreen> createState() => _AdminConfigScreenState();
}

class _AdminConfigScreenState extends State<AdminConfigScreen> {
  static const List<String> _termOptions = [
    'FIRST TERM',
    'SECOND TERM',
    'THIRD TERM',
  ];

  static const List<String> _weekdayChoices = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
  ];

  static const List<({String day, String label})> _cbtDayChoices = [
    (day: 'Monday', label: 'MON'),
    (day: 'Tuesday', label: 'TUES'),
    (day: 'Wednesday', label: 'WED'),
    (day: 'Thursday', label: 'THURS'),
    (day: 'Friday', label: 'FRI'),
    (day: 'Saturday', label: 'SAT/SUN'),
  ];

  static Set<String> _normalizeCbtDays(List<String> raw) {
    if (raw.isEmpty) return <String>{};
    const valid = {
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
    };
    final out = <String>{};
    for (final item in raw) {
      final norm = item.trim().toLowerCase();
      if (norm.isEmpty || norm == 'none') continue;
      if (norm.startsWith('mon')) {
        out.add('Monday');
      } else if (norm.startsWith('tue')) {
        out.add('Tuesday');
      } else if (norm.startsWith('wed')) {
        out.add('Wednesday');
      } else if (norm.startsWith('thu')) {
        out.add('Thursday');
      } else if (norm.startsWith('fri')) {
        out.add('Friday');
      } else if (norm.contains('sat') || norm.contains('sun')) {
        out.add('Saturday');
      }
    }
    return out.where(valid.contains).toSet();
  }

  late String _termPart;
  late TextEditingController _sessionCtrl;
  late DateTime _termStartDate;
  late int _totalWeeks;
  late Set<String> _activeWeekdays;
  late Set<String> _cbtDays;
  late int _satStartWeek;
  late int _satEndWeek;
  late Set<int> _satAllWeeks;
  late int _nightStartWeek;
  late int _nightEndWeek;
  late int _deleteRecordsWeekThreshold;
  late Map<LocationCategory, int> _capacities;
  bool _saving = false;
  String? _updatingOfficerId;

  @override
  void initState() {
    super.initState();
    _loadFromStore();
  }

  void _loadFromStore() {
    final cfg = widget.store.config;
    _termPart = _extractTermPart(cfg.termTitle);
    _sessionCtrl = TextEditingController(text: _extractSession(cfg.termTitle));
    _termStartDate = cfg.termStartDate;
    _totalWeeks = cfg.totalWeeks.clamp(1, 11);
    _activeWeekdays = cfg.activeWeekdayNames.toSet();
    _cbtDays = _normalizeCbtDays(cfg.cbtDays);
    _satStartWeek = cfg.saturdayStartWeek.clamp(1, _totalWeeks);
    _satEndWeek = cfg.saturdayEndWeek.clamp(_satStartWeek, _totalWeeks);
    _satAllWeeks =
        cfg.saturdayAllWeeks.where((w) => w >= 1 && w <= _totalWeeks).toSet();
    _nightStartWeek = cfg.nightStartWeek.clamp(1, _totalWeeks);
    _nightEndWeek = cfg.nightEndWeek.clamp(_nightStartWeek, _totalWeeks);
    _deleteRecordsWeekThreshold =
        cfg.defaultDeleteRecordsWeekThreshold.clamp(1, 14);

    final engineCfg = widget.store.engineConfig;
    _capacities = {
      for (final cat in LocationCategory.values)
        cat: engineCfg.profileFor(cat).baseCapacity,
    };
  }

  @override
  void dispose() {
    _sessionCtrl.dispose();
    super.dispose();
  }

  String _extractTermPart(String fullTitle) {
    final upper = fullTitle.toUpperCase();
    for (final t in _termOptions) {
      if (upper.startsWith(t)) return t;
    }
    return 'FIRST TERM';
  }

  String _extractSession(String fullTitle) {
    final match = RegExp(r'(\d{4}/\d{4})').firstMatch(fullTitle);
    return match?.group(1) ?? '2026/2027';
  }

  Future<void> _saveConfig() async {
    if (_activeWeekdays.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one active weekday.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final session = _sessionCtrl.text.trim().isEmpty
          ? '2026/2027'
          : _sessionCtrl.text.trim();
      final orderedWeekdays = _weekdayChoices
          .where((d) => _activeWeekdays.contains(d))
          .toList();
      final orderedCbt = _cbtDayChoices
          .map((e) => e.day)
          .where((d) => _cbtDays.contains(d))
          .toList();

      final nextCfg = widget.store.config.copyWith(
        termTitle: '$_termPart $session',
        termStartDate: _termStartDate,
        totalWeeks: _totalWeeks,
        activeWeekdayNames: orderedWeekdays,
        cbtDays: orderedCbt,
        saturdayStartWeek: _satStartWeek.clamp(1, _totalWeeks),
        saturdayEndWeek: _satEndWeek.clamp(_satStartWeek, _totalWeeks),
        saturdayAllWeeks: _satAllWeeks
            .where((w) => w >= 1 && w <= _totalWeeks)
            .toSet(),
        nightStartWeek: _nightStartWeek.clamp(1, _totalWeeks),
        nightEndWeek: _nightEndWeek.clamp(_nightStartWeek, _totalWeeks),
        defaultDeleteRecordsWeekThreshold:
            _deleteRecordsWeekThreshold.clamp(1, 14),
        locationCapacities: {
          for (final e in _capacities.entries) e.key.name: e.value,
        },
      );
      await widget.store.updateConfig(nextCfg);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Configuration saved.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmNewTerm(BuildContext context) async {
    final store = widget.store;
    if (store.isTermLocked) return;

    var nextTerm = _termPart == 'FIRST TERM'
        ? 'SECOND TERM'
        : (_termPart == 'SECOND TERM' ? 'THIRD TERM' : 'FIRST TERM');
    final sessionCtrl = TextEditingController(text: _sessionCtrl.text.trim());
    var startDate = DateTime.now();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: GlassPalette.surfaceDialog(ctx),
          title: Text(
            'Start New Term',
            style: TextStyle(
              color: GlassPalette.inkPrimary(ctx),
              fontWeight: FontWeight.w800,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: nextTerm,
                dropdownColor: GlassPalette.surfaceDialog(ctx),
                style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                decoration: const InputDecoration(labelText: 'New Term'),
                items: _termOptions
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setDlg(() => nextTerm = v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: sessionCtrl,
                style: TextStyle(color: GlassPalette.inkPrimary(ctx)),
                decoration: const InputDecoration(
                  labelText: 'Academic Session',
                  hintText: '2026/2027',
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Week 1 Start Date',
                  style: TextStyle(
                    color: GlassPalette.inkPrimary(ctx),
                    fontSize: 13,
                  ),
                ),
                subtitle: Text(
                  startDate.toIso8601String().split('T').first,
                  style: TextStyle(
                    color: GlassPalette.accentInk(ctx, GlassPalette.cyan),
                  ),
                ),
                trailing: Icon(
                  Icons.date_range_rounded,
                  color: GlassPalette.accentInk(ctx, GlassPalette.cyan),
                ),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: startDate,
                    firstDate: DateTime(2024),
                    lastDate: DateTime(2035),
                  );
                  if (picked != null) setDlg(() => startDate = picked);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: GlassPalette.rose,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Start New Term'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !context.mounted) return;

    setState(() => _saving = true);
    try {
      final session = sessionCtrl.text.trim().isEmpty
          ? '2026/2027'
          : sessionCtrl.text.trim();
      await store.concludeTermAndStartNewTerm(
        newTermTitle: '$nextTerm $session',
        newTermStart: startDate,
      );
      setState(() {
        _termPart = nextTerm;
        _sessionCtrl.text = session;
        _termStartDate = startDate;
      });
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Started $nextTerm $session.')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final dateStr = _termStartDate.toIso8601String().split('T').first;
    final allActiveUsers = store.allProfiles
        .where((p) => p.isActive)
        .toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    final eligibleCount =
        allActiveUsers.where((p) => p.isEligibleForAllocation).length;
    final leadershipCount = allActiveUsers.where((p) => p.isLeadership).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        // 1. Term, Active Weeks & Schedule Window
        GlassCard(
          tintColor: GlassPalette.cyan,
          tintAlpha: 0.10,
          borderColor: GlassPalette.cyan.withValues(alpha: 0.32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.tune_rounded,
                    color: GlassPalette.accentInk(context, GlassPalette.cyan),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Term & Schedule Configuration',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                  ),
                  if (!store.isTermLocked)
                    GlassPill(
                      label: 'Start New Term',
                      icon: Icons.restart_alt_rounded,
                      color: GlassPalette.rose,
                      selected: true,
                      onTap: _saving ? null : () => _confirmNewTerm(context),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: 210,
                    child: DropdownButtonFormField<String>(
                      initialValue: _termPart,
                      dropdownColor: GlassPalette.surfaceDialog(context),
                      style: TextStyle(
                        color: store.isTermLocked
                            ? GlassPalette.inkSecondary(context)
                            : GlassPalette.inkPrimary(context),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: const InputDecoration(labelText: 'Term'),
                      items: _termOptions
                          .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                          .toList(),
                      onChanged: store.isTermLocked
                          ? null
                          : (v) {
                              if (v != null) setState(() => _termPart = v);
                            },
                    ),
                  ),
                  SizedBox(
                    width: 170,
                    child: TextField(
                      controller: _sessionCtrl,
                      enabled: !store.isTermLocked,
                      style: TextStyle(
                        color: store.isTermLocked
                            ? GlassPalette.inkSecondary(context)
                            : GlassPalette.inkPrimary(context),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Academic Session',
                        hintText: '2026/2027',
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 200,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: store.isTermLocked
                          ? null
                          : () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: _termStartDate,
                                firstDate: DateTime(2024),
                                lastDate: DateTime(2035),
                              );
                              if (picked != null) {
                                setState(() => _termStartDate = picked);
                              }
                            },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: store.isTermLocked
                              ? 'Start Date (Locked)'
                              : 'Week 1 Start Date',
                          suffixIcon: Icon(
                            store.isTermLocked
                                ? Icons.lock_outline_rounded
                                : Icons.date_range_rounded,
                            size: 18,
                            color: GlassPalette.accentInk(
                              context,
                              GlassPalette.cyan,
                            ),
                          ),
                        ),
                        child: Text(
                          dateStr,
                          style: TextStyle(
                            color: store.isTermLocked
                                ? GlassPalette.inkSecondary(context)
                                : GlassPalette.inkPrimary(context),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 170,
                    child: DropdownButtonFormField<int>(
                      initialValue: _totalWeeks,
                      dropdownColor: GlassPalette.surfaceDialog(context),
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(context),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Total Active Weeks',
                      ),
                      items: List.generate(
                        11,
                        (i) => DropdownMenuItem(
                          value: i + 1,
                          child: Text('${i + 1} Weeks'),
                        ),
                      ),
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() {
                          _totalWeeks = v;
                          _satStartWeek = _satStartWeek.clamp(1, v);
                          _satEndWeek = v;
                          _nightStartWeek = _nightStartWeek.clamp(1, v);
                          _nightEndWeek = v;
                          _satAllWeeks =
                              _satAllWeeks.where((w) => w <= v).toSet();
                        });
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Active Weekday Assessment Days',
                style: TextStyle(
                  color: GlassPalette.inkSecondary(context),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _weekdayChoices.map((day) {
                  final active = _activeWeekdays.contains(day);
                  return GlassPill(
                    label: day,
                    color: GlassPalette.cyan,
                    selected: active,
                    onTap: () => setState(() {
                      if (active && _activeWeekdays.length > 1) {
                        _activeWeekdays.remove(day);
                      } else {
                        _activeWeekdays.add(day);
                      }
                    }),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              Text(
                'CBT Day(s)',
                style: TextStyle(
                  color: GlassPalette.inkSecondary(context),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _cbtDayChoices.map((c) {
                  final active = _cbtDays.contains(c.day);
                  return GlassPill(
                    label: c.label,
                    icon: Icons.computer_rounded,
                    color: GlassPalette.violet,
                    selected: active,
                    onTap: () => setState(() {
                      if (active) {
                        _cbtDays.remove(c.day);
                      } else {
                        _cbtDays.add(c.day);
                      }
                    }),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              Text(
                'Blanket "ALL" Saturday Supervision Weeks',
                style: TextStyle(
                  color: GlassPalette.inkSecondary(context),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: List.generate(_totalWeeks, (i) {
                  final wk = i + 1;
                  final selected = _satAllWeeks.contains(wk);
                  return GlassPill(
                    label: 'Wk $wk',
                    color: GlassPalette.amber,
                    selected: selected,
                    onTap: () => setState(() {
                      if (selected) {
                        _satAllWeeks.remove(wk);
                      } else {
                        _satAllWeeks.add(wk);
                      }
                    }),
                  );
                }),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: 165,
                    child: DropdownButtonFormField<int>(
                      initialValue: _satStartWeek,
                      dropdownColor: GlassPalette.surfaceDialog(context),
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(context),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Saturday Start',
                      ),
                      items: List.generate(
                        _totalWeeks,
                        (i) => DropdownMenuItem(
                          value: i + 1,
                          child: Text('Week ${i + 1}'),
                        ),
                      ),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _satStartWeek = v;
                            if (_satEndWeek < v) _satEndWeek = v;
                          });
                        }
                      },
                    ),
                  ),
                  SizedBox(
                    width: 165,
                    child: DropdownButtonFormField<int>(
                      initialValue: _satEndWeek,
                      dropdownColor: GlassPalette.surfaceDialog(context),
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(context),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Saturday End',
                      ),
                      items: List.generate(
                        _totalWeeks,
                        (i) => DropdownMenuItem(
                          value: i + 1,
                          child: Text('Week ${i + 1}'),
                        ),
                      ),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _satEndWeek = v.clamp(_satStartWeek, _totalWeeks);
                          });
                        }
                      },
                    ),
                  ),
                  SizedBox(
                    width: 165,
                    child: DropdownButtonFormField<int>(
                      initialValue: _nightStartWeek,
                      dropdownColor: GlassPalette.surfaceDialog(context),
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(context),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Night Start',
                      ),
                      items: List.generate(
                        _totalWeeks,
                        (i) => DropdownMenuItem(
                          value: i + 1,
                          child: Text('Week ${i + 1}'),
                        ),
                      ),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _nightStartWeek = v;
                            if (_nightEndWeek < v) _nightEndWeek = v;
                          });
                        }
                      },
                    ),
                  ),
                  SizedBox(
                    width: 165,
                    child: DropdownButtonFormField<int>(
                      initialValue: _nightEndWeek,
                      dropdownColor: GlassPalette.surfaceDialog(context),
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(context),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Night End',
                      ),
                      items: List.generate(
                        _totalWeeks,
                        (i) => DropdownMenuItem(
                          value: i + 1,
                          child: Text('Week ${i + 1}'),
                        ),
                      ),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _nightEndWeek = v.clamp(_nightStartWeek, _totalWeeks);
                          });
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: GlassPalette.subtleTileBg(context),
                  border: Border.all(
                    color: GlassPalette.subtleTileBorder(context),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Default Bulk Delete Record Threshold',
                            style: TextStyle(
                              color: GlassPalette.inkPrimary(context),
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Pre-select appraisal record removal in bulk teacher delete for teachers with fewer weeks than this number.',
                            style: TextStyle(
                              color: GlassPalette.inkMuted(context),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton(
                      tooltip: 'Decrease threshold',
                      onPressed: _deleteRecordsWeekThreshold <= 1
                          ? null
                          : () => setState(() => _deleteRecordsWeekThreshold--),
                      icon: Icon(
                        Icons.remove_circle_outline_rounded,
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.cyan,
                        ),
                        size: 20,
                      ),
                    ),
                    Text(
                      '$_deleteRecordsWeekThreshold wk(s)',
                      style: TextStyle(
                        color: GlassPalette.inkPrimary(context),
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Increase threshold',
                      onPressed: _deleteRecordsWeekThreshold >= 14
                          ? null
                          : () => setState(() => _deleteRecordsWeekThreshold++),
                      icon: Icon(
                        Icons.add_circle_outline_rounded,
                        color: GlassPalette.accentInk(
                          context,
                          GlassPalette.cyan,
                        ),
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. Location Capacity & SDU Effort Weighting
        GlassCard(
          tintColor: GlassPalette.emerald,
          tintAlpha: 0.09,
          borderColor: GlassPalette.emerald.withValues(alpha: 0.30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.balance_rounded,
                    color: GlassPalette.accentInk(
                      context,
                      GlassPalette.emerald,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Location Capacity & SDU Weighting',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ...LocationCategory.values.map((cat) {
                final def = AllocationEngineConfig.defaultLocationProfiles[cat]!;
                final cap = _capacities[cat] ?? def.baseCapacity;
                final sdu = (1.0 / cap).toStringAsFixed(3);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          def.positionLabel,
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(context),
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        '$sdu SDU/code',
                        style: TextStyle(
                          color: GlassPalette.accentInk(
                            context,
                            GlassPalette.emerald,
                          ),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 112,
                        child: DropdownButtonFormField<int>(
                          initialValue: cap.clamp(2, 12),
                          dropdownColor: GlassPalette.surfaceDialog(context),
                          isExpanded: true,
                          isDense: true,
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(context),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                          items: List.generate(
                            11,
                            (i) => DropdownMenuItem(
                              value: i + 2,
                              child: Text('${i + 2} codes'),
                            ),
                          ),
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _capacities[cat] = v);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GlassPalette.cyan,
                    foregroundColor: GlassPalette.bgDeep,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  onPressed: _saving ? null : _saveConfig,
                  icon: const Icon(Icons.save_rounded, size: 19),
                  label: Text(
                    _saving ? 'Saving...' : 'Save Configuration',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 3. Officer Eligibility Quick Controls (Residency & Leadership, including Admin)
        GlassCard(
          tintColor: GlassPalette.violet,
          tintAlpha: 0.09,
          borderColor: GlassPalette.violet.withValues(alpha: 0.30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    color: GlassPalette.accentInk(context, GlassPalette.violet),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Officer Eligibility (Residency & Leadership)',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                  ),
                  GlassPill(
                    label: '$eligibleCount Assessing',
                    color: GlassPalette.emerald,
                    selected: true,
                    fontSize: 10.5,
                  ),
                  const SizedBox(width: 6),
                  GlassPill(
                    label: '$leadershipCount Leadership',
                    color: GlassPalette.amber,
                    selected: true,
                    fontSize: 10.5,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (allActiveUsers.isEmpty)
                Text(
                  'No active users found.',
                  style: TextStyle(
                    color: GlassPalette.inkMuted(context),
                    fontSize: 13,
                  ),
                )
              else
                ...allActiveUsers.map((officer) {
                  final busyThis = _updatingOfficerId == officer.id;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: GlassPalette.subtleTileBg(context),
                      border: Border.all(
                        color: officer.isLeadership
                            ? GlassPalette.amber.withValues(alpha: 0.38)
                            : GlassPalette.subtleTileBorder(context),
                      ),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 210,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                officer.fullName,
                                style: TextStyle(
                                  color: GlassPalette.inkPrimary(context),
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                officer.role.label,
                                style: TextStyle(
                                  color: officer.isAdmin
                                      ? GlassPalette.accentInk(
                                          context,
                                          GlassPalette.amber,
                                        )
                                      : GlassPalette.inkMuted(context),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 140,
                          child: DropdownButtonFormField<bool>(
                            initialValue: officer.isResident,
                            dropdownColor: GlassPalette.surfaceDialog(context),
                            isDense: true,
                            style: TextStyle(
                              color: GlassPalette.inkPrimary(context),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Residency',
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: false,
                                child: Text('Off School'),
                              ),
                              DropdownMenuItem(
                                value: true,
                                child: Text('On School'),
                              ),
                            ],
                            onChanged: busyThis
                                ? null
                                : (v) async {
                                    if (v == null || v == officer.isResident) {
                                      return;
                                    }
                                    setState(
                                      () => _updatingOfficerId = officer.id,
                                    );
                                    try {
                                      await store.quickUpdateOfficerFlags(
                                        officer,
                                        isResident: v,
                                      );
                                    } finally {
                                      if (mounted) {
                                        setState(
                                          () => _updatingOfficerId = null,
                                        );
                                      }
                                    }
                                  },
                          ),
                        ),
                        SizedBox(
                          width: 130,
                          child: DropdownButtonFormField<bool>(
                            initialValue: officer.isLeadership,
                            dropdownColor: GlassPalette.surfaceDialog(context),
                            isDense: true,
                            style: TextStyle(
                              color: GlassPalette.inkPrimary(context),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Leadership',
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: false,
                                child: Text('No'),
                              ),
                              DropdownMenuItem(
                                value: true,
                                child: Text('Yes'),
                              ),
                            ],
                            onChanged: busyThis
                                ? null
                                : (v) async {
                                    if (v == null ||
                                        v == officer.isLeadership) {
                                      return;
                                    }
                                    setState(
                                      () => _updatingOfficerId = officer.id,
                                    );
                                    try {
                                      await store.quickUpdateOfficerFlags(
                                        officer,
                                        isLeadership: v,
                                      );
                                    } finally {
                                      if (mounted) {
                                        setState(
                                          () => _updatingOfficerId = null,
                                        );
                                      }
                                    }
                                  },
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }
}
