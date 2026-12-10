import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/models/assessment_models.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/screens/admin_teachers_screen.dart';
import 'package:jc_appraisal_app/services/app_update_service.dart';
import 'package:jc_appraisal_app/state/appraisal_store.dart';
import 'package:jc_appraisal_app/widgets/web_frontend_download_banner.dart';

UserProfile _adminProfile() => UserProfile(
      id: 'admin-1',
      email: 'head@jcbest.edu.ng',
      fullName: 'HEAD OF ASSESSMENT',
      role: UserRole.superAdmin,
      dutyMode: DutyMode.controlRoom,
      status: AccountStatus.active,
      isOwner: true,
      createdAt: DateTime(2026, 9, 1),
    );

AssessmentSubmission _makeSubmission({
  required String id,
  required StaffMember staff,
  required int week,
  required DateTime date,
}) {
  return AssessmentSubmission(
    id: id,
    teacherId: staff.id,
    canonicalTeacherKey: staff.id,
    staffId: staff.id,
    teacherCode: staff.staffCode,
    enteredTeacherName: staff.name,
    matchedTeacherName: staff.name,
    teacherNameSnapshot: staff.name,
    teacherCodeSnapshot: staff.staffCode,
    department: staff.effectiveDepartment(),
    officerId: 'off-1',
    officerName: 'IFEANYI',
    category: AssessmentCategory.secondary,
    weekNumber: week,
    cycleNumber: 1,
    dayOfWeek: 'Monday',
    date: date,
    classRoom: 'SS2 A',
    subject: 'MATHEMATICS',
    termTitle: 'FIRST TERM 2026/2027',
    subScores: const {
      0: [3.0, 3.0],
      1: [3.0, 3.0],
    },
  );
}

void main() {
  group('Feature 1: Teacher Name-Change & Deletion Consent Engine', () {
    test('AppraisalConfig persists defaultDeleteRecordsWeekThreshold (default 7)', () {
      const def = AppraisalConfig();
      expect(def.defaultDeleteRecordsWeekThreshold, equals(7));

      final custom = AppraisalConfig.fromConfigMaps(
        schoolName: 'JC-BEST',
        termTitle: 'FIRST TERM 2026/2027',
        allocationConfig: def.copyWith(defaultDeleteRecordsWeekThreshold: 5).toAllocationConfigJson(),
      );
      expect(custom.defaultDeleteRecordsWeekThreshold, equals(5));
    });

    test('inspectTeacherAppraisalHistory + Delete Teacher Only keeps 100% of records with snapshot', () async {
      const staff = StaffMember(
        id: 'st-1',
        staffCode: 'SEC-10',
        name: 'MR EMMANUEL ADE',
        department: 'Academic',
        staffGroup: 'PHYSICAL SCIENCES',
        schoolSection: 'SENIOR_SECONDARY',
      );
      final subs = [
        _makeSubmission(
          id: 'sub-1',
          staff: staff,
          week: 1,
          date: DateTime(2026, 9, 14),
        ),
        _makeSubmission(
          id: 'sub-2',
          staff: staff,
          week: 3,
          date: DateTime(2026, 9, 28),
        ),
      ];
      final store = AppraisalStore(offlineTestMode: true)
        ..seedTestSession(
          user: _adminProfile(),
          staff: [staff],
          submissions: subs,
        );

      final summaries = await store.inspectTeacherAppraisalHistory([staff]);
      final summary = summaries[staff.id]!;
      expect(summary.recordCount, equals(2));
      expect(summary.weeksRecorded, equals(2));
      expect(summary.firstRecordDate, equals(DateTime(2026, 9, 14)));

      // Delete Teacher Only (Keep Records)
      await store.deleteStaffWithConsent(
        staffToDelete: [staff],
        summariesByStaffId: summaries,
        deleteRecordsForStaffIds: const {},
      );

      expect(store.staffRegistry, isEmpty);
      expect(store.submissions.length, equals(2));
      for (final s in store.submissions) {
        expect(s.staffId, isNull);
        expect(s.effectiveTeacherNameSnapshot, equals('MR EMMANUEL ADE'));
        expect(s.effectiveTeacherCodeSnapshot, equals('SEC-10'));
      }
      // Canonical teacher still reconstructs from kept records for reporting
      expect(
        store.teachers.any((t) => t.name.contains('EMMANUEL')),
        isTrue,
      );
    });

    testWidgets('Name Change Consent: 1 day of records prompts Keep vs Remove before saving', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const staff = StaffMember(
        id: 'st-rename',
        staffCode: 'SEC-14',
        name: 'JOHN OKORO',
        department: 'Academic',
        staffGroup: 'PHYSICAL SCIENCES',
        schoolSection: 'SENIOR_SECONDARY',
      );
      final sub = _makeSubmission(
        id: 'sub-day-1',
        staff: staff,
        week: 2,
        date: DateTime(2026, 9, 21),
      );
      final store = AppraisalStore(offlineTestMode: true)
        ..seedTestSession(
          user: _adminProfile(),
          staff: [staff],
          submissions: [sub],
        );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AdminTeachersScreen(store: store)),
        ),
      );
      await tester.pumpAndSettle();

      // Open Edit Teacher modal
      await tester.tap(find.byTooltip('Edit Teacher').first);
      await tester.pumpAndSettle();

      // Change teacher name to a replacement teacher
      final nameField = find.widgetWithText(TextField, 'Teacher Name');
      await tester.enterText(nameField, 'MARY BELLO');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await tester.pumpAndSettle();

      // Must show Name-Change Consent Dialog (nothing deleted automatically!)
      expect(
        find.text('Teacher Name Changed — Appraisal Records Found'),
        findsOneWidget,
      );
      expect(find.textContaining('1 appraisal record(s)'), findsOneWidget);
      expect(find.textContaining('1 week(s)'), findsOneWidget);
      expect(find.text('Keep Appraisal Records'), findsOneWidget);
      expect(find.text('Remove Old Records & Save'), findsOneWidget);

      // Cancel first -> nothing saved, nothing deleted
      await tester.tap(find.widgetWithText(TextButton, 'Cancel').last);
      await tester.pumpAndSettle();
      expect(store.staffRegistry.single.name, equals('JOHN OKORO'));
      expect(store.submissions.length, equals(1));

      // Save again and choose "Remove Old Records & Save"
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove Old Records & Save'));
      await tester.pumpAndSettle();

      expect(store.staffRegistry.single.name, equals('MARY BELLO'));
      expect(store.submissions, isEmpty);
    });

    testWidgets('Single Teacher Delete Consent: identifies teacher + week count and respects Keep vs Delete All', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const staff = StaffMember(
        id: 'st-single',
        staffCode: 'PRI-04',
        name: 'GRACE DANJUMA',
        department: 'Academic',
        staffGroup: 'PRIMARY',
        schoolSection: 'PRIMARY',
      );
      final subs = [
        _makeSubmission(
          id: 's1',
          staff: staff,
          week: 1,
          date: DateTime(2026, 9, 14),
        ),
        _makeSubmission(
          id: 's2',
          staff: staff,
          week: 2,
          date: DateTime(2026, 9, 21),
        ),
        _makeSubmission(
          id: 's3',
          staff: staff,
          week: 3,
          date: DateTime(2026, 9, 28),
        ),
      ];
      final store = AppraisalStore(offlineTestMode: true)
        ..seedTestSession(
          user: _adminProfile(),
          staff: [staff],
          submissions: subs,
        );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AdminTeachersScreen(store: store)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Delete Teacher').first);
      await tester.pumpAndSettle();

      expect(
        find.text('Delete Teacher — Appraisal Records Detected'),
        findsOneWidget,
      );
      expect(find.textContaining('GRACE DANJUMA (Code PRI-04)'), findsOneWidget);
      expect(find.textContaining('3 appraisal record(s) across 3 week(s)'), findsOneWidget);
      expect(find.text('Delete Teacher Only (Keep Records)'), findsOneWidget);
      expect(find.text('Delete Teacher & Appraisal Records'), findsOneWidget);

      await tester.tap(find.text('Delete Teacher Only (Keep Records)'));
      await tester.pumpAndSettle();

      expect(store.staffRegistry, isEmpty);
      expect(store.submissions.length, equals(3));
      expect(store.submissions.every((s) => s.staffId == null), isTrue);
    });

    testWidgets('Bulk Delete Consent: dynamic threshold stepper/apply & live checkbox overrides', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const tHigh = StaffMember(
        id: 't-high',
        staffCode: 'SEC-01',
        name: 'ALPHA VETERAN',
        department: 'Academic',
        staffGroup: 'LANGUAGES',
        schoolSection: 'SENIOR_SECONDARY',
      );
      const tMid = StaffMember(
        id: 't-mid',
        staffCode: 'SEC-02',
        name: 'BETA MIDTERM',
        department: 'Academic',
        staffGroup: 'LANGUAGES',
        schoolSection: 'SENIOR_SECONDARY',
      );
      const tLow = StaffMember(
        id: 't-low',
        staffCode: 'SEC-03',
        name: 'GAMMA NEWCOMER',
        department: 'Academic',
        staffGroup: 'LANGUAGES',
        schoolSection: 'SENIOR_SECONDARY',
      );
      const tZero = StaffMember(
        id: 't-zero',
        staffCode: 'SEC-04',
        name: 'DELTA NORECORDS',
        department: 'Academic',
        staffGroup: 'LANGUAGES',
        schoolSection: 'SENIOR_SECONDARY',
      );

      final subs = <AssessmentSubmission>[
        for (var w = 1; w <= 8; w++)
          _makeSubmission(
            id: 'h-$w',
            staff: tHigh,
            week: w,
            date: DateTime(2026, 9, 14).add(Duration(days: (w - 1) * 7)),
          ),
        for (var w = 1; w <= 5; w++)
          _makeSubmission(
            id: 'm-$w',
            staff: tMid,
            week: w,
            date: DateTime(2026, 9, 14).add(Duration(days: (w - 1) * 7)),
          ),
        _makeSubmission(
          id: 'l-1',
          staff: tLow,
          week: 1,
          date: DateTime(2026, 9, 14),
        ),
      ];

      final store = AppraisalStore(offlineTestMode: true)
        ..seedTestSession(
          user: _adminProfile(),
          staff: [tHigh, tMid, tLow, tZero],
          submissions: subs,
        );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AdminTeachersScreen(store: store)),
        ),
      );
      await tester.pumpAndSettle();

      // Enter multi-select & Select All
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Select All'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Delete Selected (4)'));
      await tester.pumpAndSettle();

      expect(find.text('Bulk Delete & Appraisal Consent'), findsOneWidget);
      expect(
        find.text('+ 1 selected teacher(s) with no appraisal records'),
        findsOneWidget,
      );
      // Default threshold = 7 -> tMid (5 wks) & tLow (1 wk) checked (2 deleted), tHigh (8 wks) kept (1 kept)
      expect(
        find.text(
          'Confirm Delete (4 teachers removed • 2 appraisal histories deleted • 1 histories kept)',
        ),
        findsOneWidget,
      );

      // Lower threshold dynamically to 4 -> tMid (5 wks) switches live to Will keep records!
      final thresholdInput = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(thresholdInput, '4');
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Confirm Delete (4 teachers removed • 1 appraisal histories deleted • 2 histories kept)',
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.text(
          'Confirm Delete (4 teachers removed • 1 appraisal histories deleted • 2 histories kept)',
        ),
      );
      await tester.pumpAndSettle();

      expect(store.staffRegistry, isEmpty);
      // tHigh (8) + tMid (5) = 13 records kept; tLow (1) removed!
      expect(store.submissions.length, equals(13));
      expect(
        store.submissions.any((s) => s.effectiveTeacherCodeSnapshot == 'SEC-03'),
        isFalse,
      );
      expect(
        store.submissions.every((s) => s.staffId == null),
        isTrue,
      );
    });
  });

  group('Feature 2: PWA Auto-Update Detection & Zero-Jargon Banner', () {
    setUp(() {
      AppUpdateService.instance.resetForTest();
    });

    tearDown(() {
      AppUpdateService.instance.resetForTest();
    });

    test('Manifest parser + version detector handles build_id & version+build_number cleanly', () async {
      expect(
        AppUpdateService.extractVersionToken(
          '{"app_name":"jc_appraisal_app","version":"2.0.0","build_number":"3","package_name":"jc_appraisal_app"}',
        ),
        equals('2.0.0+3'),
      );
      expect(
        AppUpdateService.extractVersionToken(
          '{"build_id":"20261206190000","version":"2.0.0","build_number":"3"}',
        ),
        equals('20261206190000'),
      );
      expect(
        AppUpdateService.extractVersionToken('{"offline":true}'),
        isNull,
      );

      final svc = AppUpdateService.instance;
      svc.testCheckServiceWorker = () async => false;

      // Matching version -> no update banner
      svc.testFetchManifest = () async =>
          '{"version":"2.0.0","build_number":"3","build_id":"2.0.0+3"}';
      final same = await svc.checkForUpdate(currentBuildOverride: '2.0.0+3');
      expect(same, isFalse);
      expect(svc.stateNotifier.value.shouldShowBanner, isFalse);

      // Newer remote version.json -> update detected!
      svc.testFetchManifest = () async =>
          '{"version":"2.0.0","build_number":"4","build_id":"2.0.0+4"}';
      final newer = await svc.checkForUpdate(currentBuildOverride: '2.0.0+3');
      expect(newer, isTrue);
      expect(svc.stateNotifier.value.shouldShowBanner, isTrue);

      // Dismiss hides for current remote version, new version re-shows
      svc.dismissForNow();
      expect(svc.stateNotifier.value.shouldShowBanner, isFalse);
      svc.testFetchManifest = () async => '{"build_id":"2.0.0+5"}';
      await svc.checkForUpdate(currentBuildOverride: '2.0.0+3');
      expect(svc.stateNotifier.value.shouldShowBanner, isTrue);
    });

    test('vercel.json and sw.js never cache version.json', () {
      final vercel = File('vercel.json').readAsStringSync();
      expect(vercel, contains('version\\\\.json'));
      expect(vercel, contains('no-store'));

      final sw = File('web/sw.js').readAsStringSync();
      expect(sw.contains("'./version.json'"), isFalse);
      expect(sw, contains("url.pathname.endsWith('/version.json')"));
      expect(sw, contains("cache: 'no-store'"));
      expect(sw, contains('SKIP_WAITING'));
    });

    testWidgets('AppUpdateBanner uses zero jargon copy & invokes update on Download Update tap', (tester) async {
      final svc = AppUpdateService.instance;
      svc.allowBannerInTests = true;
      var applied = false;
      svc.testFetchManifest = () async => '{"build_id":"2.0.1+10"}';
      svc.testCheckServiceWorker = () async => false;
      svc.testApplyUpdate = () async {
        applied = true;
      };

      await svc.checkForUpdate(currentBuildOverride: '2.0.0+3');

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: AppUpdateBanner()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('New Update Available'), findsOneWidget);
      expect(
        find.text(
          'A newer version of the app is ready with the latest improvements.',
        ),
        findsOneWidget,
      );
      expect(find.text('Download Update'), findsOneWidget);
      expect(find.text('Later'), findsOneWidget);

      // Ensure zero forbidden jargon words appear anywhere in the banner
      const forbiddenJargon = [
        'frontend',
        'redeployed',
        'cache',
        'service worker',
        'build',
        'bundle',
        'version hash',
      ];
      for (final word in forbiddenJargon) {
        expect(
          find.textContaining(RegExp(word, caseSensitive: false)),
          findsNothing,
          reason: 'Forbidden technical jargon "$word" found in AppUpdateBanner',
        );
      }

      // Tap Later -> hides banner
      await tester.tap(find.text('Later'));
      await tester.pump();
      expect(find.text('New Update Available'), findsNothing);

      // Trigger another newer deploy -> banner re-appears & Download Update runs cleanly
      svc.testFetchManifest = () async => '{"build_id":"2.0.1+11"}';
      await svc.checkForUpdate(currentBuildOverride: '2.0.0+3');
      await tester.pump();
      expect(find.text('New Update Available'), findsOneWidget);

      await tester.tap(find.text('Download Update'));
      await tester.pump();
      expect(applied, isTrue);
    });
  });
}
