import 'dart:math';
import 'package:uuid/uuid.dart';
import '../../models/assessment_models.dart';
import '../../models/phase2_models.dart';
import '../date_guardrail.dart';
import 'allocation_models.dart';

/// Core **Dynamic, Effort-Weighted, Circular 9-Week Allocation Engine**.
///
/// Guarantees:
/// 1. Officer-count-driven dynamic `N`-bucket partitioning (no hardcoded 19-row cap).
/// 2. Location-aware SDU effort equivalency (`7 Control Room = 1.0 SDU = 5 SEC Classroom`).
/// 3. Department-aware overflow distribution (`+1` max within matching `departmentId`).
/// 4. Clean top-to-bottom circular rotation `(r + d) % N` covering 100% of teachers daily.
/// 5. "Freeze Past, Re-balance Future" mid-term roster changes (`joinedWeek` / `leftWeek` or pinned slots).
/// 6. Strict `On School` (Resident-only) Night allocation (`MON/TUES/THURS/SAT-SUN` + custom `nightClassDay`), paired 1 Boys + 1 Girls per active night with fatigue guardrails.
/// 7. `Off School` (Non-Resident) Saturday priority with lowest-`totalSDU` Resident fallback & configurable `"ALL"` supervision weeks.
class CircularAllocationScheduler {
  const CircularAllocationScheduler._();

  static const Uuid _uuid = Uuid();

  /// Generates a complete synchronized 9-week (or configured) term allocation.
  static AllocationResult generateSchedule({
    required List<Officer> officers,
    required List<TeacherCode> weekdayTeachers,
    required List<TeacherCode> saturdayTeachers,
    required List<TeacherCode> nightTeachers,
    required AppraisalConfig appConfig,
    AllocationEngineConfig engineConfig = const AllocationEngineConfig(),
    List<AllocationSlot> frozenOrPinnedSlots = const [],
    int? freezeBeforeWeek,
    bool strictSaturdaySelection = false,
  }) {
    final warnings = <String>[];

    // Strict Leadership exclusion: only active non-leadership officers participate
    final assessingOfficers = officers
        .where((o) => o.isActive && !o.isLeadership)
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    // Normalize pinned/frozen slots we must keep intact
    final keptSlots = <AllocationSlot>[];
    for (final s in frozenOrPinnedSlots) {
      final isFrozenByWeek =
          freezeBeforeWeek != null && s.weekNumber < freezeBeforeWeek;
      if (isFrozenByWeek || s.isManuallyPinned) {
        keptSlots.add(s);
      }
    }

    // Track cumulative SDU & teacher matrix per active non-leadership officer
    final ledger = <String, _MutableLedger>{
      for (final o in assessingOfficers)
        o.id: _MutableLedger(
          officerId: o.id,
          officerName: o.name,
          isResident: o.isResident,
        ),
    };
    final coverageMatrix = <String, Map<String, int>>{
      for (final o in assessingOfficers) o.id: {},
    };

    void recordSlotStats(AllocationSlot s, {double? explicitSdu}) {
      final offId = _resolveOfficerKey(s, assessingOfficers, ledger);
      if (offId == null) return;
      final leg = ledger[offId]!;
      final sdu = explicitSdu ?? _slotSdu(s, engineConfig);
      if (s.category == AssessmentCategory.saturdaySchool) {
        leg.saturdaySDU += sdu;
        leg.saturdayShifts++;
      } else if (s.category == AssessmentCategory.nightSchool) {
        leg.nightSDU += sdu;
        leg.nightShifts++;
      } else {
        leg.weekdaySDU += sdu;
        leg.weekdayShifts++;
      }
      leg.rawCodeCount += s.staffCodes.length;
      final tMap = coverageMatrix.putIfAbsent(offId, () => {});
      for (final c in s.staffCodes) {
        final norm = c.trim().toUpperCase();
        if (norm.isNotEmpty) {
          tMap[norm] = (tMap[norm] ?? 0) + 1;
        }
      }
    }

    final weekdaySlots = <AllocationSlot>[];
    final saturdaySlots = <AllocationSlot>[];
    final nightSlots = <AllocationSlot>[];

    // Seed ledgers & coverage from kept/frozen/pinned slots first
    for (final s in keptSlots) {
      if (s.category == AssessmentCategory.saturdaySchool) {
        saturdaySlots.add(s);
      } else if (s.category == AssessmentCategory.nightSchool) {
        nightSlots.add(s);
      } else {
        weekdaySlots.add(s);
      }
      recordSlotStats(s);
    }

    // Index existing pinned keys so generator never overwrites a pinned cell
    final pinnedDayOfficers = <String, Set<String>>{}; // 'w|day' -> {officerId}
    final pinnedWeekdayPos = <String>{}; // 'w|day|posLabel|firstCode'
    final pinnedSatWeeks = <int>{};
    final pinnedNightKeys = <String>{}; // 'w|nightDay|wing'

    for (final s in keptSlots) {
      if (s.category == AssessmentCategory.saturdaySchool) {
        pinnedSatWeeks.add(s.weekNumber);
      } else if (s.category == AssessmentCategory.nightSchool) {
        final wing = s.department.toUpperCase().contains('FEMALE') ? 'G' : 'B';
        final tok = _nightDayTokenFromSlot(s);
        pinnedNightKeys.add('${s.weekNumber}|$tok|$wing');
      } else {
        final dk = '${s.weekNumber}|${s.dayOfWeek.toLowerCase()}';
        if (s.officerId != null) {
          pinnedDayOfficers.putIfAbsent(dk, () => {}).add(s.officerId!);
        }
        final first = s.staffCodes.isNotEmpty ? s.staffCodes.first : '';
        pinnedWeekdayPos.add('$dk|${s.positionLabel}|$first');
      }
    }

    // -------------------------------------------------------------------------
    // 1. WEEKDAY CIRCULAR SCHEDULE (with Dynamic N-Bucketing & Segment Rebalance)
    // -------------------------------------------------------------------------
    final activeStartWeek =
        freezeBeforeWeek != null && freezeBeforeWeek > engineConfig.startWeek
            ? freezeBeforeWeek
            : engineConfig.startWeek;

    var latestBuckets = <AllocationBucket>[];
    var dayCounter = 0;

    // Group contiguous weeks that share the exact same active officer set
    var weekCursor = activeStartWeek;
    while (weekCursor <= engineConfig.endWeek) {
      final segOfficers = assessingOfficers
          .where((o) => o.isEligibleForWeek(weekCursor))
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));

      var segEnd = weekCursor;
      while (segEnd + 1 <= engineConfig.endWeek) {
        final nextOfficers = assessingOfficers
            .where((o) => o.isEligibleForWeek(segEnd + 1))
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
        if (_sameOfficerIds(segOfficers, nextOfficers)) {
          segEnd++;
        } else {
          break;
        }
      }

      if (segOfficers.isEmpty) {
        warnings.add('Weeks $weekCursor–$segEnd: No active officers available.');
        weekCursor = segEnd + 1;
        continue;
      }

      final buckets = buildDynamicWeekdayBuckets(
        teachers: weekdayTeachers,
        officerCount: segOfficers.length,
        config: engineConfig,
      );
      latestBuckets = buckets;

      // Order segOfficers into circular queue minimizing already-assessed teachers
      // and prioritizing lowest cumulative SDU when segment starts after Week 1
      final orderedOfficers = _orderCircularQueue(
        officers: segOfficers,
        buckets: buckets,
        ledger: ledger,
        coverageMatrix: coverageMatrix,
        hasHistory: freezeBeforeWeek != null || weekCursor > engineConfig.startWeek,
      );

      final n = orderedOfficers.length;
      final bucketCount = buckets.length;

      for (var w = weekCursor; w <= segEnd; w++) {
        for (var dIdx = 0; dIdx < engineConfig.weekdayNames.length; dIdx++) {
          final dayName = engineConfig.weekdayNames[dIdx];
          final date = DateGuardrail.scheduledDateFor(
            termStartDate: appConfig.termStartDate,
            weekNumber: w,
            dayOfWeek: dayName,
          );
          final dk = '$w|${dayName.toLowerCase()}';
          final busyOfficers = Set<String>.from(
            pinnedDayOfficers[dk] ?? const <String>{},
          );

          // If this entire day already had kept/frozen weekday slots, check skip
          final dayHadKept = weekdaySlots.any(
            (s) =>
                s.weekNumber == w &&
                s.dayOfWeek.toLowerCase() == dayName.toLowerCase() &&
                (freezeBeforeWeek != null && w < freezeBeforeWeek),
          );
          if (dayHadKept) {
            dayCounter++;
            continue;
          }

          for (var bIdx = 0; bIdx < bucketCount; bIdx++) {
            final bucket = buckets[bIdx];
            final firstCode = bucket.codes.isNotEmpty ? bucket.codes.first : '';
            if (pinnedWeekdayPos.contains('$dk|${bucket.positionLabel}|$firstCode')) {
              continue;
            }

            // Pick circularly offset officer `(bIdx + dayCounter) % n`, stepping forward if pinned today
            Officer? chosen;
            for (var probe = 0; probe < n; probe++) {
              final cand = orderedOfficers[(bIdx + dayCounter + probe) % n];
              if (!busyOfficers.contains(cand.id)) {
                chosen = cand;
                break;
              }
            }
            if (chosen == null) continue;
            busyOfficers.add(chosen.id);

            final slot = AllocationSlot(
              id: _uuid.v4(),
              termTitle: appConfig.termTitle,
              weekNumber: w,
              dayOfWeek: dayName,
              scheduledDate: date,
              category: bucket.programCategory,
              positionLabel: bucket.positionLabel,
              dutyMode: bucket.dutyMode,
              officerId: chosen.id,
              officerName: chosen.name,
              department: bucket.departmentId,
              staffCodes: bucket.codes,
              weightedEffort: bucket.weightedEffort,
            );
            weekdaySlots.add(slot);
            recordSlotStats(slot, explicitSdu: bucket.weightedEffort);
          }

          dayCounter++;
        }
      }

      weekCursor = segEnd + 1;
    }

    // -------------------------------------------------------------------------
    // 2. NIGHT ASSESSMENT SCHEDULE (DB-Only Codes, B/G Pairing, CBT Guarantee,
    //    & Global Weekly-Aware Fair Rotation)
    // -------------------------------------------------------------------------
    final nightDayPools = _buildNightDayPools(
      nightTeachers: nightTeachers,
      weekdayTeachers: weekdayTeachers,
      engineConfig: engineConfig,
    );

    if (nightDayPools.isEmpty &&
        (freezeBeforeWeek == null ||
            freezeBeforeWeek <= engineConfig.nightEndWeek)) {
      warnings.add('No Night assessment codes found in database.');
    }

    final nightStart = freezeBeforeWeek != null &&
            freezeBeforeWeek > engineConfig.nightStartWeek
        ? freezeBeforeWeek
        : engineConfig.nightStartWeek;

    final lastNightWorkedByOfficer = <String, int>{}; // globalNightSeq
    final nightDayShiftCount = <String, Map<String, int>>{}; // offId -> {dayName: count}
    final nightThursdayOfficersByWeek = <int, Set<String>>{};
    final nightWeekendOfficersByWeek = <int, Set<String>>{};
    final nightSlotCountByOfficer = <String, Map<String, int>>{};
    final lastNightSlotOfficer = <String, String>{};
    final nightSlotStreakCount = <String, int>{};
    var nightSeq = 0;
    var globalNightPick = 0;

    for (var w = nightStart; w <= engineConfig.nightEndWeek; w++) {
      if (nightDayPools.isEmpty) break;
      final eligibleResidents = assessingOfficers
          .where((o) => o.isEligibleForWeek(w) && o.isResident)
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));

      if (eligibleResidents.isEmpty) {
        warnings.add(
          'Night Week $w: No On School (Resident) non-leadership officers available; skipped.',
        );
        continue;
      }

      final shiftsThisWeek = <String, int>{};
      final resCount = eligibleResidents.length;

      for (final dayEntry in nightDayPools.entries) {
        final dayName = dayEntry.key;
        final token = _nightTokenForDay(dayName);
        final rowsForDay = dayEntry.value;
        final schedDate = DateGuardrail.scheduledDateFor(
          termStartDate: appConfig.termStartDate,
          weekNumber: w,
          dayOfWeek: dayName,
        );

        final assignedTonight = <String>{};

        for (final rowSpec in rowsForDay) {
          if (rowSpec.codes.isEmpty) continue;
          if (pinnedNightKeys.contains('$w|$token|${rowSpec.wingKey}')) {
            continue;
          }
          final slotKey = '$dayName|${rowSpec.wingKey}';

          // Tier 1 (Hard Guardrail): never double-book same night when >= 2 residents
          var candidates = eligibleResidents
              .where((o) => !assignedTonight.contains(o.id))
              .toList();
          if (candidates.isEmpty) {
            warnings.add(
              'Night Week $w $token (${rowSpec.dept}): Insufficient resident officers (need ${rowsForDay.length} residents for this night).',
            );
            continue;
          }

          // Tier 2 (Same-Week Rest Guardrail): prefer residents with 0 shifts so far this week
          final freshThisWeek = candidates
              .where((o) => (shiftsThisWeek[o.id] ?? 0) == 0)
              .toList();
          if (freshThisWeek.isNotEmpty) {
            candidates = freshThisWeek;
          }

          // Tier 3 (Global Fairness & Rotation):
          //   1) Lowest same-week Night shifts
          //   2) Lowest total Night shifts assigned so far
          //   3) Lowest shifts on this specific Night day
          //   4) Avoid consecutive weeks / overuse on the exact same (day, wing) slot
          //   5) Longest rest gap since last Night shift
          //   6) Lowest cumulative totalSDU across Weekday + Saturday + Night
          //   7) Smooth weekly-advancing round-robin index tie-breaker
          final rrBase = (globalNightPick + w) % resCount;
          final prevSlotHolder = lastNightSlotOfficer[slotKey];
          final prevSlotStreak = nightSlotStreakCount[slotKey] ?? 0;
          candidates.sort((a, b) {
            final lA = ledger[a.id]!;
            final lB = ledger[b.id]!;
            final wCmp =
                (shiftsThisWeek[a.id] ?? 0).compareTo(shiftsThisWeek[b.id] ?? 0);
            if (wCmp != 0) return wCmp;
            final nCmp = lA.nightShifts.compareTo(lB.nightShifts);
            if (nCmp != 0) return nCmp;
            final dCountA = nightDayShiftCount[a.id]?[dayName] ?? 0;
            final dCountB = nightDayShiftCount[b.id]?[dayName] ?? 0;
            final dCmp = dCountA.compareTo(dCountB);
            if (dCmp != 0) return dCmp;
            final streakA = prevSlotHolder == a.id ? prevSlotStreak : 0;
            final streakB = prevSlotHolder == b.id ? prevSlotStreak : 0;
            final streakCmp = streakA.compareTo(streakB);
            if (streakCmp != 0) return streakCmp;
            final slotCntA = nightSlotCountByOfficer[a.id]?[slotKey] ?? 0;
            final slotCntB = nightSlotCountByOfficer[b.id]?[slotKey] ?? 0;
            final slotCntCmp = slotCntA.compareTo(slotCntB);
            if (slotCntCmp != 0) return slotCntCmp;
            final lastA = lastNightWorkedByOfficer[a.id] ?? -1000;
            final lastB = lastNightWorkedByOfficer[b.id] ?? -1000;
            final gapCmp = lastA.compareTo(lastB);
            if (gapCmp != 0) return gapCmp;
            final sduCmp = lA.totalSDU.compareTo(lB.totalSDU);
            if (sduCmp != 0) return sduCmp;
            final idxA =
                (eligibleResidents.indexWhere((r) => r.id == a.id) - rrBase + resCount) %
                    resCount;
            final idxB =
                (eligibleResidents.indexWhere((r) => r.id == b.id) - rrBase + resCount) %
                    resCount;
            return idxA.compareTo(idxB);
          });

          final chosen = candidates.first;
          assignedTonight.add(chosen.id);
          shiftsThisWeek[chosen.id] = (shiftsThisWeek[chosen.id] ?? 0) + 1;
          lastNightWorkedByOfficer[chosen.id] = nightSeq;
          final dMap = nightDayShiftCount.putIfAbsent(chosen.id, () => {});
          dMap[dayName] = (dMap[dayName] ?? 0) + 1;
          nightSlotStreakCount[slotKey] =
              prevSlotHolder == chosen.id ? prevSlotStreak + 1 : 1;
          lastNightSlotOfficer[slotKey] = chosen.id;
          final sMap = nightSlotCountByOfficer.putIfAbsent(chosen.id, () => {});
          sMap[slotKey] = (sMap[slotKey] ?? 0) + 1;
          globalNightPick++;

          if (token == 'THURS') {
            nightThursdayOfficersByWeek
                .putIfAbsent(w, () => <String>{})
                .add(chosen.id);
          } else if (token == 'SAT/SUN') {
            nightWeekendOfficersByWeek
                .putIfAbsent(w, () => <String>{})
                .add(chosen.id);
          }

          final slot = AllocationSlot(
            id: _uuid.v4(),
            termTitle: appConfig.termTitle,
            weekNumber: w,
            dayOfWeek: 'Night',
            scheduledDate: schedDate,
            category: AssessmentCategory.nightSchool,
            positionLabel: rowSpec.posLabel,
            dutyMode: DutyMode.classAssessment,
            officerId: chosen.id,
            officerName: chosen.name,
            department: rowSpec.dept,
            staffCodes: rowSpec.codes,
            weightedEffort: engineConfig.nightShiftSdu,
          );
          nightSlots.add(slot);
          recordSlotStats(slot, explicitSdu: engineConfig.nightShiftSdu);
        }

        nightSeq++;
      }
    }

    // -------------------------------------------------------------------------
    // 3. SATURDAY ASSESSMENT SCHEDULE (Non-Resident Priority + Dynamic Primary Consolidation)
    // -------------------------------------------------------------------------
    final satGroups = _buildSaturdayGroups(
      saturdayTeachers: saturdayTeachers,
      weekdayTeachers: weekdayTeachers,
      totalGroupRows: engineConfig.saturdayGroupCount,
      strictSaturdaySelection: strictSaturdaySelection,
    );
    if (satGroups.isEmpty &&
        strictSaturdaySelection &&
        (freezeBeforeWeek == null ||
            freezeBeforeWeek <= engineConfig.saturdayEndWeek)) {
      warnings.add(
        'No teachers are marked for Saturday class; Saturday allocations were skipped.',
      );
    }
    final satStart = freezeBeforeWeek != null &&
            freezeBeforeWeek > engineConfig.saturdayStartWeek
        ? freezeBeforeWeek
        : engineConfig.saturdayStartWeek;
    final lastSatWeekByOfficer = <String, int>{};

    for (var w = satStart; w <= engineConfig.saturdayEndWeek; w++) {
      if (pinnedSatWeeks.contains(w)) continue;

      final satDate = DateGuardrail.scheduledDateFor(
        termStartDate: appConfig.termStartDate,
        weekNumber: w,
        dayOfWeek: 'Saturday',
      );

      // Blanket "ALL" Supervision weeks (e.g., Week 5 & Week 8)
      if (engineConfig.saturdayAllSupervisionWeeks.contains(w)) {
        for (final grp in satGroups) {
          saturdaySlots.add(
            AllocationSlot(
              id: _uuid.v4(),
              termTitle: appConfig.termTitle,
              weekNumber: w,
              dayOfWeek: 'Saturday',
              scheduledDate: satDate,
              category: AssessmentCategory.saturdaySchool,
              positionLabel: grp.positionLabel,
              dutyMode: DutyMode.classAssessment,
              officerId: null,
              officerName: 'ALL',
              department: grp.department,
              staffCodes: grp.codes,
              weightedEffort: 0.0,
            ),
          );
        }
        continue;
      }

      final eligibleAll =
          assessingOfficers.where((o) => o.isEligibleForWeek(w)).toList();
      final nonResidents =
          eligibleAll.where((o) => !o.isResident).toList();
      final residents =
          eligibleAll.where((o) => o.isResident).toList();

      final weekendNightBusy = <String>{
        ...(nightThursdayOfficersByWeek[w] ?? const <String>{}),
        ...(nightWeekendOfficersByWeek[w] ?? const <String>{}),
      };

      final assignedThisSat = <String>{};
      var residentFallbackUsed = 0;

      for (final grp in satGroups) {
        if (grp.codes.isEmpty) continue;

        // Priority 1: Non-Resident (Off School) officers
        var candidates = nonResidents
            .where((o) => !assignedThisSat.contains(o.id))
            .toList();

        // Check back-to-back Saturday fatigue among non-residents
        final restedNonRes = candidates
            .where((o) => lastSatWeekByOfficer[o.id] != w - 1)
            .toList();
        if (restedNonRes.isNotEmpty) {
          candidates = restedNonRes;
        }

        var usingResidentFallback = false;
        if (candidates.isEmpty) {
          // Fallback Priority 2: Resident officers NOT on weekend Night duty (THURS/SAT-SUN)
          usingResidentFallback = true;
          final freeResidents = residents
              .where(
                (o) =>
                    !assignedThisSat.contains(o.id) &&
                    !weekendNightBusy.contains(o.id),
              )
              .toList();
          candidates = freeResidents.isNotEmpty
              ? freeResidents
              : residents
                  .where((o) => !assignedThisSat.contains(o.id))
                  .toList();
        }

        if (candidates.isEmpty) break;

        // Sort candidates by fewest Saturday shifts, rested from previous Saturday,
        // and lowest cumulative totalSDU!
        candidates.sort((a, b) {
          final lA = ledger[a.id]!;
          final lB = ledger[b.id]!;
          final sCmp = lA.saturdayShifts.compareTo(lB.saturdayShifts);
          if (sCmp != 0) return sCmp;
          final wCmp = lA.totalSDU.compareTo(lB.totalSDU);
          if (wCmp != 0) return wCmp;
          return a.name.compareTo(b.name);
        });

        final chosen = candidates.first;
        assignedThisSat.add(chosen.id);
        lastSatWeekByOfficer[chosen.id] = w;
        if (usingResidentFallback && chosen.isResident) {
          residentFallbackUsed++;
        }

        final slot = AllocationSlot(
          id: _uuid.v4(),
          termTitle: appConfig.termTitle,
          weekNumber: w,
          dayOfWeek: 'Saturday',
          scheduledDate: satDate,
          category: AssessmentCategory.saturdaySchool,
          positionLabel: grp.positionLabel,
          dutyMode: DutyMode.classAssessment,
          officerId: chosen.id,
          officerName: chosen.name,
          department: grp.department,
          staffCodes: grp.codes,
          weightedEffort: engineConfig.saturdayShiftSdu,
        );
        saturdaySlots.add(slot);
        recordSlotStats(slot, explicitSdu: engineConfig.saturdayShiftSdu);
      }

      if (residentFallbackUsed > 0) {
        warnings.add(
          'Saturday WK $w: Non-resident pool insufficient for ${satGroups.length} groups; '
          '$residentFallbackUsed lowest-effort resident officer(s) assigned as fallback.',
        );
      }
    }

    // -------------------------------------------------------------------------
    // 4. COVERAGE AUDIT & FINAL EFFORT LEDGERS
    // -------------------------------------------------------------------------
    final coverage = _auditCoverage(
      weekdayTeachers: weekdayTeachers,
      weekdaySlots: weekdaySlots,
      officers: assessingOfficers,
      coverageMatrix: coverageMatrix,
    );

    final finalLedgers = <String, OfficerEffortLedger>{
      for (final e in ledger.entries) e.key: e.value.toImmutable(),
    };

    return AllocationResult(
      weekdaySchedule: weekdaySlots,
      saturdaySchedule: saturdaySlots,
      nightSchedule: nightSlots,
      buckets: latestBuckets,
      effortSummaryByOfficer: finalLedgers,
      coverageReport: coverage,
      warnings: warnings,
    );
  }

  /// Dynamically partitions [teachers] into exact [officerCount] weekday rows
  /// following the canonical school hierarchy:
  /// 1. `NURSERY CONT.ROOM/PHYSICAL`
  /// 2. `PRIMARY CONT.ROOM`
  /// 3. `CLASSROOM (PRI/SEC)` (if bridge needed)
  /// 4. `CLASSROOM (PRI)`
  /// 5. `SNR SEC. CONT.ROOM` (mandatory whenever Secondary teachers exist)
  /// 6. `JNR SEC CONT.ROOM` (mandatory whenever Secondary teachers exist & budget allows)
  /// 7. `CLASSROOM (SEC)`
  ///
  /// Respects the capacity/effort equivalency ratio (e.g., 7 Control Room ≈ 5 SEC Classroom)
  /// and keeps departments clustered with natural numeric sorting and zero duplicates.
  static List<AllocationBucket> buildDynamicWeekdayBuckets({
    required List<TeacherCode> teachers,
    required int officerCount,
    AllocationEngineConfig config = const AllocationEngineConfig(),
  }) {
    // 1. Strict deduplication by uppercase code
    final uniqueByCode = <String, TeacherCode>{};
    for (final t in teachers) {
      final c = t.code.trim().toUpperCase();
      if (c.isEmpty) continue;
      uniqueByCode.putIfAbsent(c, () => t);
    }
    final allTeachers = uniqueByCode.values.toList();
    if (allTeachers.isEmpty || officerCount <= 0) return const [];

    final targetTotal = min(officerCount, allTeachers.length);

    final nurPool = <TeacherCode>[];
    final priPool = <TeacherCode>[];
    final secPool = <TeacherCode>[];

    for (final t in allTeachers) {
      if (t.section == TeacherSection.nursery) {
        nurPool.add(t);
      } else if (t.section == TeacherSection.primary) {
        priPool.add(t);
      } else {
        secPool.add(t);
      }
    }

    final nurCap = config.profileFor(LocationCategory.nurseryControlRoom).baseCapacity;
    final priCtrlCap = config.profileFor(LocationCategory.primaryControlRoom).baseCapacity;
    final priSecCap = config.profileFor(LocationCategory.classroomPriSec).baseCapacity;
    final priClsCap = config.profileFor(LocationCategory.classroomPri).baseCapacity;
    final snrCtrlCap = config.profileFor(LocationCategory.snrSecControlRoom).baseCapacity;
    final jnrCtrlCap = config.profileFor(LocationCategory.jnrSecControlRoom).baseCapacity;
    final secClsCap = config.profileFor(LocationCategory.classroomSec).baseCapacity;

    // Helper: sort teachers strictly by departmentId + chronological natural code
    List<TeacherCode> clusterByDepartment(List<TeacherCode> input) {
      final byDept = <String, List<TeacherCode>>{};
      for (final t in input) {
        byDept.putIfAbsent(t.departmentId, () => []).add(t);
      }
      final deptKeys = byDept.keys.toList()..sort();
      final out = <TeacherCode>[];
      for (final dk in deptKeys) {
        final g = byDept[dk]!
          ..sort((a, b) => compareStaffCodesNaturally(a.code, b.code));
        out.addAll(g);
      }
      return out;
    }

    // Helper: true proportional scaling `k = totalItems / sumW` so SNR SEC (cap 7)
    // carries ~1.4x CLASSROOM (SEC) (cap 5), while JNR SEC (cap 5) carries the
    // same code count as CLASSROOM (SEC) (`±1` across evenly spaced ties).
    List<int> apportionByCapacity(int totalItems, List<int> weights) {
      final k = weights.length;
      if (k == 0) return const [];
      if (totalItems <= k) {
        return List<int>.generate(k, (i) => i < totalItems ? 1 : 0);
      }
      final sumW = weights.fold<int>(0, (a, b) => a + b);
      final scale = totalItems / sumW;
      final exacts = [for (final w in weights) scale * w];
      final sizes = [for (final e in exacts) max(1, e.floor())];
      var diff = totalItems - sizes.fold<int>(0, (a, b) => a + b);

      while (diff > 0) {
        var bestIdx = 0;
        var bestScore = -1e9;
        for (var i = 0; i < k; i++) {
          final deficit = exacts[i] - sizes[i];
          final tie = (weights[i] * 0.0005) + (i * 0.00001);
          if (deficit + tie > bestScore) {
            bestScore = deficit + tie;
            bestIdx = i;
          }
        }
        sizes[bestIdx]++;
        diff--;
      }
      while (diff < 0) {
        var bestIdx = -1;
        var bestSurplus = -1e9;
        for (var i = 0; i < k; i++) {
          if (sizes[i] <= 1) continue;
          final surplus = sizes[i] - exacts[i];
          if (surplus > bestSurplus) {
            bestSurplus = surplus;
            bestIdx = i;
          }
        }
        if (bestIdx == -1) break;
        sizes[bestIdx]--;
        diff++;
      }
      return sizes;
    }

    // 2. Pre-order pools with Control Room hints first
    final nurOrdered = clusterByDepartment(nurPool);
    final priCtrlPool = priPool
        .where((t) => t.locationCategory == LocationCategory.primaryControlRoom)
        .toList()
      ..sort((a, b) => compareStaffCodesNaturally(a.code, b.code));
    final priClsPool = clusterByDepartment(
      priPool
          .where((t) => t.locationCategory != LocationCategory.primaryControlRoom)
          .toList(),
    );

    final snrHint = clusterByDepartment(
      secPool
          .where((t) => t.locationCategory == LocationCategory.snrSecControlRoom)
          .toList(),
    );
    final jnrHint = clusterByDepartment(
      secPool
          .where(
            (t) =>
                (t.section == TeacherSection.juniorSec ||
                    t.locationCategory == LocationCategory.jnrSecControlRoom) &&
                t.locationCategory != LocationCategory.snrSecControlRoom,
          )
          .toList(),
    );
    final secClsPool = clusterByDepartment(
      secPool
          .where(
            (t) =>
                t.locationCategory != LocationCategory.snrSecControlRoom &&
                t.locationCategory != LocationCategory.jnrSecControlRoom &&
                t.section != TeacherSection.juniorSec,
          )
          .toList(),
    );

    // 3. Determine fair cross-section bridging & macro row budgets:
    //    - Bridge leftover Nursery rows with Primary classroom teachers so no
    //      Nursery row is starved (e.g., 9 NUR + 3 PRI = 2 rows of 6).
    //    - Create a CLASSROOM (PRI/SEC) bridge row whenever Primary has a partial
    //      remainder (or small Primary count) and Secondary teachers exist.
    final nurWork = List<TeacherCode>.from(nurOrdered);
    final priClsWork = List<TeacherCode>.from(priClsPool);
    final priCtrlWork = List<TeacherCode>.from(priCtrlPool);
    final secClsWork = List<TeacherCode>.from(secClsPool);

    // Initial Nursery row count
    final nurRows = nurWork.isEmpty
        ? 0
        : max(1, (nurWork.length / nurCap).round()).clamp(1, targetTotal);
    if (nurRows > 0 && targetTotal >= 3) {
      final idealNur = nurRows * nurCap;
      final nurDeficit = idealNur - nurWork.length;
      if (nurDeficit > 0 && priClsWork.length >= nurDeficit + 2) {
        // Borrow from the tail of Primary classroom pool to fill Nursery rows cleanly
        final borrowCount = min(nurDeficit, priClsWork.length - 2);
        final borrowed = priClsWork.sublist(priClsWork.length - borrowCount);
        priClsWork.removeRange(priClsWork.length - borrowCount, priClsWork.length);
        nurWork.addAll(borrowed);
      }
    }

    // Remaining Primary pool after Nursery bridge
    final priRemainingTotal = priCtrlWork.length + priClsWork.length;
    final secTotal = snrHint.length + jnrHint.length + secClsWork.length;

    // Decide whether a CLASSROOM (PRI/SEC) bridge row should be created
    final priSecBridge = <TeacherCode>[];
    var hasPriSecRow = false;
    if (priRemainingTotal > 0 &&
        secTotal > 0 &&
        targetTotal >= (nurRows + 3)) {
      final priAvg = (priCtrlCap + priClsCap) / 2.0;
      final estPriRows = priRemainingTotal / priAvg;
      final fullPriRows = estPriRows.floor();
      final priLeftover = priRemainingTotal - (fullPriRows * priClsCap);

      // Bridge when Primary is small (< priClsCap) OR leaves 1..(priSecCap - 1) leftover
      // OR when borrowing 4 Primary + 1 Secondary creates exact balanced 7-code Primary rows!
      var takePriForBridge = 0;
      if (priRemainingTotal < priClsCap) {
        takePriForBridge = min(priRemainingTotal, max(1, priSecCap - 1));
      } else if (priLeftover > 0 && priLeftover < priSecCap) {
        takePriForBridge = priLeftover;
      } else if (priLeftover == priSecCap && priClsWork.length >= priSecCap) {
        // e.g. 26 PRI = 7 (PRI CONT) + 7 (PRI) + 8 (PRI) + 4 PRI + 1 SEC (PRI/SEC)!
        takePriForBridge = priSecCap - 1;
      }

      if (takePriForBridge > 0) {
        final takeSecForBridge =
            min(priSecCap - takePriForBridge, secClsWork.length);
        if (takeSecForBridge > 0) {
          for (var i = 0; i < takePriForBridge; i++) {
            if (priClsWork.isNotEmpty) {
              priSecBridge.add(priClsWork.removeAt(0));
            } else if (priCtrlWork.isNotEmpty) {
              priSecBridge.add(priCtrlWork.removeLast());
            }
          }
          for (var i = 0; i < takeSecForBridge; i++) {
            if (secClsWork.isNotEmpty) {
              priSecBridge.add(secClsWork.removeLast());
            }
          }
          if (priSecBridge.isNotEmpty) {
            hasPriSecRow = true;
          }
        }
      }
    }

    // Macro row budgets for remaining pools: NUR, PRI (pure), PRI/SEC (0 or 1), SEC
    final purePriList = <TeacherCode>[...priCtrlWork, ...priClsWork];
    final pureSecList = <TeacherCode>[...snrHint, ...jnrHint, ...secClsWork];

    final fixedBridgeRows = hasPriSecRow ? 1 : 0;
    final availableForMacro = max(1, targetTotal - fixedBridgeRows);

    final pools = <String, ({List<TeacherCode> list, double avgCap})>{
      if (nurWork.isNotEmpty) 'NUR': (list: nurWork, avgCap: nurCap.toDouble()),
      if (purePriList.isNotEmpty)
        'PRI': (list: purePriList, avgCap: (priCtrlCap + priClsCap) / 2.0),
      if (pureSecList.isNotEmpty)
        'SEC': (
          list: pureSecList,
          avgCap: (snrCtrlCap + jnrCtrlCap + secClsCap * 4) / 6.0,
        ),
    };

    final rowBudget = <String, int>{
      for (final e in pools.entries)
        e.key: max(1, (e.value.list.length / e.value.avgCap).round())
            .clamp(1, e.value.list.length),
    };

    var sumRows = rowBudget.values.fold<int>(0, (a, b) => a + b);

    while (sumRows > availableForMacro) {
      String? shrinkKey;
      var lowestLoad = double.infinity;
      for (final e in pools.entries) {
        final cur = rowBudget[e.key]!;
        if (cur <= 1) continue;
        final nextLoad = e.value.list.length / ((cur - 1) * e.value.avgCap);
        if (nextLoad < lowestLoad) {
          lowestLoad = nextLoad;
          shrinkKey = e.key;
        }
      }
      if (shrinkKey == null) {
        final smallest = pools.entries.reduce(
          (a, b) => a.value.list.length <= b.value.list.length ? a : b,
        );
        rowBudget[smallest.key] = 0;
        pools.remove(smallest.key);
        sumRows = rowBudget.values.fold<int>(0, (a, b) => a + b);
        continue;
      }
      rowBudget[shrinkKey] = rowBudget[shrinkKey]! - 1;
      sumRows--;
    }

    while (sumRows < availableForMacro) {
      String? growKey;
      var highestLoad = -1.0;
      for (final e in pools.entries) {
        final cur = rowBudget[e.key]!;
        if (cur >= e.value.list.length) continue;
        final load = e.value.list.length / (cur * e.value.avgCap);
        final bias = e.key == 'SEC' ? 0.005 : 0.0;
        if (load + bias > highestLoad) {
          highestLoad = load + bias;
          growKey = e.key;
        }
      }
      if (growKey == null) break;
      rowBudget[growKey] = rowBudget[growKey]! + 1;
      sumRows++;
    }

    final rawBuckets = <AllocationBucket>[];

    void addBucketsForCategories(
      List<TeacherCode> orderedTeachers,
      List<LocationCategory> rowCategories,
    ) {
      if (orderedTeachers.isEmpty || rowCategories.isEmpty) return;
      final weights = [
        for (final cat in rowCategories) config.profileFor(cat).baseCapacity,
      ];
      final sizes = apportionByCapacity(orderedTeachers.length, weights);
      var offset = 0;
      for (var i = 0; i < rowCategories.length; i++) {
        final sz = sizes[i];
        if (sz <= 0) continue;
        final slice = orderedTeachers.sublist(offset, offset + sz);
        offset += sz;
        final cat = rowCategories[i];
        final profile = config.profileFor(cat);
        final domDept = _dominantDepartmentId(slice, cat.name.toUpperCase());
        rawBuckets.add(
          AllocationBucket(
            rowIndex: rawBuckets.length,
            locationCategory: cat,
            positionLabel: profile.positionLabel,
            dutyMode: profile.dutyMode,
            programCategory: profile.programCategory,
            departmentId: domDept,
            teachers: slice,
            weightedEffort: profile.effortFor(slice.length),
          ),
        );
      }
    }

    // 4a. NURSERY (Canonical Rank 1: NURSERY CONT.ROOM/PHYSICAL)
    final finalNurRows = rowBudget['NUR'] ?? 0;
    if (finalNurRows > 0 && nurWork.isNotEmpty) {
      addBucketsForCategories(
        nurWork,
        List<LocationCategory>.filled(
          finalNurRows,
          LocationCategory.nurseryControlRoom,
        ),
      );
    }

    // 4b. PRIMARY CONTROL ROOM (Rank 2) -> CLASSROOM (PRI/SEC) (Rank 3) -> CLASSROOM (PRI) (Rank 4)
    final priRows = rowBudget['PRI'] ?? 0;
    if (priRows > 0 && purePriList.isNotEmpty) {
      if (priRows == 1) {
        final singleCat = priCtrlWork.isNotEmpty || purePriList.length >= priCtrlCap - 1
            ? LocationCategory.primaryControlRoom
            : LocationCategory.classroomPri;
        addBucketsForCategories(purePriList, [singleCat]);
        if (hasPriSecRow) {
          addBucketsForCategories(priSecBridge, [LocationCategory.classroomPriSec]);
        }
      } else {
        final ctrlCount = max(1, (priRows / 3).round()).clamp(1, priRows - 1);
        final clsCount = priRows - ctrlCount;
        final priCats = <LocationCategory>[
          ...List<LocationCategory>.filled(ctrlCount, LocationCategory.primaryControlRoom),
          ...List<LocationCategory>.filled(clsCount, LocationCategory.classroomPri),
        ];
        final weights = [
          for (final cat in priCats) config.profileFor(cat).baseCapacity,
        ];
        final sizes = apportionByCapacity(purePriList.length, weights);

        var offset = 0;
        // Emit PRIMARY CONT.ROOM rows first (Rank 2)
        for (var i = 0; i < ctrlCount; i++) {
          final sz = sizes[i];
          if (sz <= 0) continue;
          final slice = purePriList.sublist(offset, offset + sz);
          offset += sz;
          final profile = config.profileFor(LocationCategory.primaryControlRoom);
          rawBuckets.add(
            AllocationBucket(
              rowIndex: rawBuckets.length,
              locationCategory: LocationCategory.primaryControlRoom,
              positionLabel: profile.positionLabel,
              dutyMode: profile.dutyMode,
              programCategory: profile.programCategory,
              departmentId: _dominantDepartmentId(slice, 'PRIMARY'),
              teachers: slice,
              weightedEffort: profile.effortFor(slice.length),
            ),
          );
        }

        // Emit CLASSROOM (PRI/SEC) right after PRIMARY CONT.ROOM (Rank 3)
        if (hasPriSecRow) {
          addBucketsForCategories(priSecBridge, [LocationCategory.classroomPriSec]);
        }

        // Emit CLASSROOM (PRI) rows (Rank 4)
        for (var i = ctrlCount; i < priCats.length; i++) {
          final sz = sizes[i];
          if (sz <= 0) continue;
          final slice = purePriList.sublist(offset, offset + sz);
          offset += sz;
          final profile = config.profileFor(LocationCategory.classroomPri);
          rawBuckets.add(
            AllocationBucket(
              rowIndex: rawBuckets.length,
              locationCategory: LocationCategory.classroomPri,
              positionLabel: profile.positionLabel,
              dutyMode: profile.dutyMode,
              programCategory: profile.programCategory,
              departmentId: _dominantDepartmentId(slice, 'PRIMARY'),
              teachers: slice,
              weightedEffort: profile.effortFor(slice.length),
            ),
          );
        }
      }
    } else if (hasPriSecRow) {
      addBucketsForCategories(priSecBridge, [LocationCategory.classroomPriSec]);
    }

    // 4c. SECONDARY (Canonical Ranks 5, 6, 7:
    //     SNR SEC. CONT.ROOM -> JNR SEC CONT.ROOM -> CLASSROOM (SEC))
    final secRows = rowBudget['SEC'] ?? 0;
    if (secRows > 0 && pureSecList.isNotEmpty) {
      final secCats = <LocationCategory>[];
      if (secRows == 1) {
        secCats.add(LocationCategory.snrSecControlRoom);
      } else if (secRows == 2) {
        secCats.add(LocationCategory.snrSecControlRoom);
        secCats.add(LocationCategory.classroomSec);
      } else {
        final snrCtrlRows = secRows >= 10 ? 2 : 1;
        final jnrCtrlRows = secRows >= 15 ? 2 : 1;
        final clsSecRows = max(1, secRows - snrCtrlRows - jnrCtrlRows);
        for (var i = 0; i < snrCtrlRows; i++) {
          secCats.add(LocationCategory.snrSecControlRoom);
        }
        for (var i = 0; i < jnrCtrlRows; i++) {
          secCats.add(LocationCategory.jnrSecControlRoom);
        }
        for (var i = 0; i < clsSecRows; i++) {
          secCats.add(LocationCategory.classroomSec);
        }
      }

      final weights = [
        for (final cat in secCats) config.profileFor(cat).baseCapacity,
      ];
      final sizes = apportionByCapacity(pureSecList.length, weights);

      final snrCtrlTarget = [
        for (var i = 0; i < secCats.length; i++)
          if (secCats[i] == LocationCategory.snrSecControlRoom) sizes[i],
      ].fold<int>(0, (a, b) => a + b);

      final jnrCtrlTarget = [
        for (var i = 0; i < secCats.length; i++)
          if (secCats[i] == LocationCategory.jnrSecControlRoom) sizes[i],
      ].fold<int>(0, (a, b) => a + b);

      final snrQueue = <TeacherCode>[...snrHint, ...secClsWork];
      final jnrQueue = <TeacherCode>[...jnrHint];

      final snrCtrlAssigned = <TeacherCode>[];
      while (snrCtrlAssigned.length < snrCtrlTarget && snrQueue.isNotEmpty) {
        snrCtrlAssigned.add(snrQueue.removeAt(0));
      }
      while (snrCtrlAssigned.length < snrCtrlTarget && jnrQueue.isNotEmpty) {
        snrCtrlAssigned.add(jnrQueue.removeAt(0));
      }

      final jnrCtrlAssigned = <TeacherCode>[];
      while (jnrCtrlAssigned.length < jnrCtrlTarget && jnrQueue.isNotEmpty) {
        jnrCtrlAssigned.add(jnrQueue.removeAt(0));
      }
      while (jnrCtrlAssigned.length < jnrCtrlTarget && snrQueue.isNotEmpty) {
        jnrCtrlAssigned.add(snrQueue.removeAt(0));
      }

      final clsSecAssigned = clusterByDepartment([...snrQueue, ...jnrQueue]);
      final orderedSec = <TeacherCode>[
        ...snrCtrlAssigned,
        ...jnrCtrlAssigned,
        ...clsSecAssigned,
      ];

      addBucketsForCategories(orderedSec, secCats);
    }

    // Re-index cleanly 0..N-1 in canonical top-to-bottom order
    return [
      for (var i = 0; i < rawBuckets.length; i++)
        AllocationBucket(
          rowIndex: i,
          locationCategory: rawBuckets[i].locationCategory,
          positionLabel: rawBuckets[i].positionLabel,
          dutyMode: rawBuckets[i].dutyMode,
          programCategory: rawBuckets[i].programCategory,
          departmentId: rawBuckets[i].departmentId,
          teachers: rawBuckets[i].teachers,
          weightedEffort: rawBuckets[i].weightedEffort,
        ),
    ];
  }

  /// Orders officers into the circular queue. When resuming mid-term
  /// ([hasHistory] = true), greedily aligns each officer to a starting bucket
  /// whose teachers they have assessed fewest times so far (tie-break: lowest SDU).
  static List<Officer> _orderCircularQueue({
    required List<Officer> officers,
    required List<AllocationBucket> buckets,
    required Map<String, _MutableLedger> ledger,
    required Map<String, Map<String, int>> coverageMatrix,
    required bool hasHistory,
  }) {
    if (!hasHistory) {
      return List<Officer>.from(officers)
        ..sort((a, b) => a.name.compareTo(b.name));
    }

    final remaining = List<Officer>.from(officers);
    final ordered = <Officer>[];

    for (var bIdx = 0; bIdx < buckets.length && remaining.isNotEmpty; bIdx++) {
      final bucket = buckets[bIdx];
      Officer best = remaining.first;
      var bestScore = double.infinity;
      for (final cand in remaining) {
        final tMap = coverageMatrix[cand.id] ?? const {};
        var priorHits = 0;
        for (final c in bucket.codes) {
          priorHits += tMap[c.toUpperCase()] ?? 0;
        }
        final sdu = ledger[cand.id]?.totalSDU ?? 0.0;
        final score = (priorHits * 100.0) + sdu;
        if (score < bestScore) {
          bestScore = score;
          best = cand;
        }
      }
      ordered.add(best);
      remaining.remove(best);
    }
    ordered.addAll(remaining);
    return ordered;
  }

  static Map<
      String,
      List<({String wingKey, String posLabel, String dept, List<String> codes})>>
      _buildNightDayPools({
    required List<TeacherCode> nightTeachers,
    required List<TeacherCode> weekdayTeachers,
    required AllocationEngineConfig engineConfig,
  }) {
    // Combine strictly DB-sourced nightTeachers + any weekdayTeachers carrying a nightCode!
    final pool = <String, TeacherCode>{};
    for (final t in [...nightTeachers, ...weekdayTeachers]) {
      final nCode = t.nightCode.trim().toUpperCase();
      if (nCode.isEmpty) continue;
      pool.putIfAbsent(
        nCode,
        () => TeacherCode(
          code: nCode,
          teacherName: t.teacherName,
          section: t.section,
          departmentId: t.departmentId,
          locationCategory: t.locationCategory,
          nightCode: nCode,
          nightDayOfWeek: t.nightDayOfWeek,
          genderWing: TeacherCode.inferWing(
            nCode,
            department: t.departmentId,
          ),
          programCategory: AssessmentCategory.nightSchool,
        ),
      );
    }

    if (pool.isEmpty) return const {};

    String normDay(String raw) {
      final u = raw.trim().toLowerCase();
      if (u.startsWith('mon')) return 'Monday';
      if (u.startsWith('tue')) return 'Tuesday';
      if (u.startsWith('thu')) return 'Thursday';
      if (u.startsWith('sat') || u.startsWith('sun')) return 'Saturday';
      return '';
    }

    // Group matching Boys (B) & Girls (G) of the SAME baseCode into atomic cohorts
    // so e.g. `33B` and `33G` ALWAYS land on the EXACT SAME NIGHT on adjacent rows!
    final cohortsByBase = <String,
        ({
          String baseCode,
          List<String> boys,
          List<String> girls,
          String explicitDay,
        })>{};

    final sortedEntries = pool.values.toList()
      ..sort((a, b) => compareStaffCodesNaturally(a.code, b.code));

    for (final t in sortedEntries) {
      final parsed = TeacherCode.parseNightCohort(
        t.code,
        department: t.departmentId,
      );
      final d = normDay(t.nightDayOfWeek);
      final existing = cohortsByBase[parsed.baseCode];
      final boys = existing?.boys ?? <String>[];
      final girls = existing?.girls ?? <String>[];
      final expDay = (existing?.explicitDay.isNotEmpty ?? false)
          ? existing!.explicitDay
          : d;
      if (parsed.wing == NightGenderWing.girls) {
        if (!girls.contains(t.code)) girls.add(t.code);
      } else {
        if (!boys.contains(t.code)) boys.add(t.code);
      }
      cohortsByBase[parsed.baseCode] = (
        baseCode: parsed.baseCode,
        boys: boys,
        girls: girls,
        explicitDay: expDay,
      );
    }

    final dayBuckets = <String, ({List<String> boys, List<String> girls})>{};
    final unassignedCohorts =
        <({String baseCode, List<String> boys, List<String> girls})>[];

    final orderedCohorts = cohortsByBase.values.toList()
      ..sort((a, b) => compareStaffCodesNaturally(a.baseCode, b.baseCode));

    for (final c in orderedCohorts) {
      if (c.explicitDay.isNotEmpty) {
        final b = dayBuckets.putIfAbsent(
          c.explicitDay,
          () => (boys: <String>[], girls: <String>[]),
        );
        b.boys.addAll(c.boys);
        b.girls.addAll(c.girls);
      } else {
        unassignedCohorts.add(
          (baseCode: c.baseCode, boys: c.boys, girls: c.girls),
        );
      }
    }

    final defaultNightDays = engineConfig.defaultNightDays.isNotEmpty
        ? engineConfig.defaultNightDays
        : const ['Monday', 'Tuesday', 'Thursday', 'Saturday'];

    // Distribute atomic unassigned cohorts round-robin across defaultNightDays
    // so paired (B, G) cohorts NEVER split onto different days!
    for (var i = 0; i < unassignedCohorts.length; i++) {
      final targetDay = defaultNightDays[i % defaultNightDays.length];
      final b = dayBuckets.putIfAbsent(
        targetDay,
        () => (boys: <String>[], girls: <String>[]),
      );
      b.boys.addAll(unassignedCohorts[i].boys);
      b.girls.addAll(unassignedCohorts[i].girls);
    }

    const dayOrder = {
      'Monday': 1,
      'Tuesday': 2,
      'Thursday': 3,
      'Saturday': 4,
    };

    // Ensure every configured CBT day appears in Night Schedule:
    // if Night classroom codes exist on that CBT day -> append C.B.T;
    // if NO Night classroom codes exist on that CBT day -> generate dedicated `NIGHT C.B.T (<day>)` row!
    final allDaysSet = <String>{...dayBuckets.keys};
    for (final rawCbt in engineConfig.cbtDays) {
      final cbtDay = normDay(rawCbt);
      if (cbtDay.isNotEmpty) {
        allDaysSet.add(cbtDay);
      }
    }

    final activeDays = allDaysSet.toList()
      ..sort((a, b) => (dayOrder[a] ?? 9).compareTo(dayOrder[b] ?? 9));

    final result = <String,
        List<({String wingKey, String posLabel, String dept, List<String> codes})>>{};
    for (final d in activeDays) {
      final token = _nightTokenForDay(d);
      final isCbt = engineConfig.isCbtDay(d);
      final entry = dayBuckets[d];
      final boys = List<String>.from(entry?.boys ?? const [])
        ..sort(compareStaffCodesNaturally);
      final girls = List<String>.from(entry?.girls ?? const [])
        ..sort(compareStaffCodesNaturally);

      final rows =
          <({String wingKey, String posLabel, String dept, List<String> codes})>[];

      if (boys.isNotEmpty) {
        rows.add((
          wingKey: 'B',
          posLabel: 'NIGHT CLASSROOM ($token)',
          dept: 'MALE STUDENT TUTOR',
          codes: [
            ...boys,
            if (isCbt) 'C.B.T',
          ],
        ));
      }
      if (girls.isNotEmpty) {
        rows.add((
          wingKey: 'G',
          posLabel: 'NIGHT CLASSROOM ($token)',
          dept: 'FEMALE STUDENTS TUTORS',
          codes: [
            ...girls,
            if (isCbt) 'C.B.T',
          ],
        ));
      }
      if (rows.isEmpty && isCbt) {
        // Dedicated Night C.B.T row so CBT supervision is never dropped
        rows.add((
          wingKey: 'CBT',
          posLabel: 'NIGHT C.B.T ($token)',
          dept: 'CBT SUPERVISION',
          codes: const ['C.B.T'],
        ));
      }

      if (rows.isNotEmpty) {
        result[d] = rows;
      }
    }
    return result;
  }

  static List<({String positionLabel, String department, List<String> codes})>
      _buildSaturdayGroups({
    required List<TeacherCode> saturdayTeachers,
    required List<TeacherCode> weekdayTeachers,
    int totalGroupRows = 6,
    bool strictSaturdaySelection = false,
  }) {
    final secCodes = <String>[];
    final priCodes = <String>[];
    final seenSec = <String>{};
    final seenPri = <String>{};

    for (final t in saturdayTeachers) {
      final c = t.code.trim().toUpperCase();
      if (c.isEmpty) continue;
      final isPri = t.section == TeacherSection.primary ||
          t.section == TeacherSection.nursery ||
          t.departmentId.contains('PRI') ||
          c.startsWith('SAT-P') ||
          c.startsWith('PRI');
      if (isPri) {
        if (seenPri.add(c)) priCodes.add(c);
      } else {
        if (seenSec.add(c)) secCodes.add(c);
      }
    }

    if (secCodes.isEmpty && priCodes.isEmpty) {
      if (strictSaturdaySelection) {
        return const [];
      }
      for (final t in weekdayTeachers) {
        final c = t.code.trim().toUpperCase();
        if (c.isEmpty) continue;
        if (t.section == TeacherSection.primary) {
          if (seenPri.add(c)) priCodes.add(c);
        } else if (t.section == TeacherSection.juniorSec ||
            t.section == TeacherSection.seniorSec) {
          if (seenSec.add(c)) secCodes.add(c);
        }
      }
    }

    secCodes.sort(compareStaffCodesNaturally);
    priCodes.sort(compareStaffCodesNaturally);

    // Consolidate Primary into 1 row when <= 8 codes and reassign freed row(s) to Secondary
    final maxRows = totalGroupRows.clamp(1, 6);
    var priRowCount = 0;
    var secRowCount = 0;
    if (priCodes.isEmpty && secCodes.isNotEmpty) {
      secRowCount = min(maxRows, secCodes.length);
    } else if (secCodes.isEmpty && priCodes.isNotEmpty) {
      priRowCount = priCodes.length <= 8 ? 1 : min(maxRows, 2);
    } else if (priCodes.isNotEmpty && secCodes.isNotEmpty) {
      priRowCount = priCodes.length <= 8 ? 1 : min(2, maxRows - 1);
      secRowCount = min(secCodes.length, max(1, maxRows - priRowCount));
    }

    final secSlices =
        secRowCount > 0 ? _evenChunks(secCodes, secRowCount) : const <List<String>>[];
    final priSlices =
        priRowCount > 0 ? _evenChunks(priCodes, priRowCount) : const <List<String>>[];

    return [
      for (final s in secSlices)
        if (s.isNotEmpty)
          (
            positionLabel: 'SATURDAY SEC',
            department: 'SECONDARY SCHOOL',
            codes: s,
          ),
      for (final p in priSlices)
        if (p.isNotEmpty)
          (
            positionLabel: 'SATURDAY PRI',
            department: 'PRIMARY SCHOOL',
            codes: p,
          ),
    ];
  }

  static CoverageReport _auditCoverage({
    required List<TeacherCode> weekdayTeachers,
    required List<AllocationSlot> weekdaySlots,
    required List<Officer> officers,
    required Map<String, Map<String, int>> coverageMatrix,
  }) {
    final expectedCodes = weekdayTeachers
        .map((t) => t.code.trim().toUpperCase())
        .where((c) => c.isNotEmpty)
        .toSet();

    final seenAcrossTerm = <String>{};
    final codesByDay = <String, Map<String, int>>{};

    for (final s in weekdaySlots) {
      final dk = 'Wk ${s.weekNumber} ${s.dayOfWeek}';
      final dayCounts = codesByDay.putIfAbsent(dk, () => {});
      for (final raw in s.staffCodes) {
        final c = raw.trim().toUpperCase();
        if (c.isEmpty) continue;
        seenAcrossTerm.add(c);
        dayCounts[c] = (dayCounts[c] ?? 0) + 1;
      }
    }

    final uncovered = expectedCodes.difference(seenAcrossTerm).toList()
      ..sort(compareStaffCodesNaturally);

    final duplicatesPerDay = <String, List<String>>{};
    codesByDay.forEach((dayKey, counts) {
      final dups = counts.entries
          .where((e) => e.value > 1)
          .map((e) => e.key)
          .toList()
        ..sort(compareStaffCodesNaturally);
      if (dups.isNotEmpty) {
        duplicatesPerDay[dayKey] = dups;
      }
    });

    final totalExpected = expectedCodes.isEmpty ? 1 : expectedCodes.length;
    final pctByOfficer = <String, double>{};
    for (final o in officers) {
      final assessedSet = (coverageMatrix[o.id] ?? const {})
          .keys
          .where(expectedCodes.contains)
          .toSet();
      pctByOfficer[o.id] =
          ((assessedSet.length / totalExpected) * 100.0).clamp(0.0, 100.0);
    }

    return CoverageReport(
      uncoveredTeacherCodes: uncovered,
      duplicateCodesPerDay: duplicatesPerDay,
      officerTeacherCoverageMatrix: coverageMatrix,
      coveragePercentByOfficer: pctByOfficer,
    );
  }

  static List<List<String>> _evenChunks(List<String> items, int buckets) {
    if (buckets <= 0) return const [];
    if (items.isEmpty) return List.generate(buckets, (_) => <String>[]);
    final base = items.length ~/ buckets;
    final rem = items.length % buckets;
    final out = <List<String>>[];
    var offset = 0;
    for (var i = 0; i < buckets; i++) {
      final len = base + (i < rem ? 1 : 0);
      out.add(items.sublist(offset, offset + len));
      offset += len;
    }
    return out;
  }

  static bool _sameOfficerIds(List<Officer> a, List<Officer> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].isResident != b[i].isResident) {
        return false;
      }
    }
    return true;
  }

  static String _dominantDepartmentId(
    List<TeacherCode> teachers,
    String fallback,
  ) {
    final counts = <String, int>{};
    for (final t in teachers) {
      final d = t.departmentId.trim();
      if (d.isEmpty) continue;
      counts[d] = (counts[d] ?? 0) + 1;
    }
    if (counts.isEmpty) return fallback;
    var best = fallback;
    var bestCount = -1;
    counts.forEach((k, v) {
      if (v > bestCount) {
        best = k;
        bestCount = v;
      }
    });
    return best;
  }

  static String _nightDayTokenFromSlot(AllocationSlot slot) {
    final u = slot.positionLabel.toUpperCase();
    if (u.contains('MON')) return 'MON';
    if (u.contains('TUE')) return 'TUES';
    if (u.contains('WED')) return 'WED';
    if (u.contains('THU')) return 'THURS';
    if (u.contains('FRI')) return 'FRI';
    return 'SAT/SUN';
  }

  static String _nightTokenForDay(String dayName) {
    return switch (dayName.trim().toLowerCase()) {
      'monday' || 'mon' => 'MON',
      'tuesday' || 'tue' || 'tues' => 'TUES',
      'wednesday' || 'wed' => 'WED',
      'thursday' || 'thu' || 'thurs' => 'THURS',
      'friday' || 'fri' => 'FRI',
      _ => 'SAT/SUN',
    };
  }

  static String? _resolveOfficerKey(
    AllocationSlot s,
    List<Officer> officers,
    Map<String, _MutableLedger> ledger,
  ) {
    if (s.officerId != null && ledger.containsKey(s.officerId)) {
      return s.officerId;
    }
    final upper = s.officerName.trim().toUpperCase();
    if (upper.isEmpty || upper == 'ALL') return null;
    for (final o in officers) {
      if (o.name.trim().toUpperCase() == upper) return o.id;
    }
    return null;
  }

  static double _slotSdu(AllocationSlot s, AllocationEngineConfig cfg) {
    if (s.officerName.trim().toUpperCase() == 'ALL') return 0.0;
    if (s.category == AssessmentCategory.saturdaySchool) {
      return cfg.saturdayShiftSdu;
    }
    if (s.category == AssessmentCategory.nightSchool) {
      return cfg.nightShiftSdu;
    }
    if (s.weightedEffort > 0 &&
        s.weightedEffort != 1.0 &&
        s.staffCodes.isNotEmpty) {
      return s.weightedEffort;
    }
    final posU = s.positionLabel.toUpperCase();
    LocationCategory loc = LocationCategory.classroomSec;
    if (posU.contains('NURSERY')) {
      loc = LocationCategory.nurseryControlRoom;
    } else if (posU.contains('PRIMARY CONT')) {
      loc = LocationCategory.primaryControlRoom;
    } else if (posU.contains('PRI/SEC')) {
      loc = LocationCategory.classroomPriSec;
    } else if (posU.contains('(PRI)')) {
      loc = LocationCategory.classroomPri;
    } else if (posU.contains('SNR SEC')) {
      loc = LocationCategory.snrSecControlRoom;
    } else if (posU.contains('JNR SEC')) {
      loc = LocationCategory.jnrSecControlRoom;
    }
    return cfg.profileFor(loc).effortFor(s.staffCodes.length);
  }
}

class _MutableLedger {
  _MutableLedger({
    required this.officerId,
    required this.officerName,
    required this.isResident,
  });

  final String officerId;
  final String officerName;
  final bool isResident;
  double weekdaySDU = 0.0;
  double saturdaySDU = 0.0;
  double nightSDU = 0.0;
  int rawCodeCount = 0;
  int weekdayShifts = 0;
  int saturdayShifts = 0;
  int nightShifts = 0;

  double get totalSDU => weekdaySDU + saturdaySDU + nightSDU;

  OfficerEffortLedger toImmutable() => OfficerEffortLedger(
        officerId: officerId,
        officerName: officerName,
        isResident: isResident,
        weekdaySDU: weekdaySDU,
        saturdaySDU: saturdaySDU,
        nightSDU: nightSDU,
        rawCodeCount: rawCodeCount,
        weekdayShifts: weekdayShifts,
        saturdayShifts: saturdayShifts,
        nightShifts: nightShifts,
      );
}
