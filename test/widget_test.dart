import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/main.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/state/appraisal_store.dart';
import 'package:jc_appraisal_app/theme/glass_theme.dart';
import 'package:jc_appraisal_app/widgets/glass_widgets.dart';

void main() {
  testWidgets('Unauthenticated boot shows clean Sign-In only', (
    WidgetTester tester,
  ) async {
    final store = AppraisalStore(offlineTestMode: true);
    await tester.pumpWidget(JcAppraisalApp(store: store));
    await tester.pump();

    expect(find.text('JC-BEST APPRAISAL'), findsOneWidget);
    expect(find.text('Sign In'), findsNWidgets(2)); // Title + button
    expect(find.byType(TextField), findsNWidgets(2));

    expect(find.textContaining('Sign Up'), findsNothing);
    expect(find.textContaining('Register'), findsNothing);
    expect(find.textContaining('Private Directorate'), findsNothing);
  });

  testWidgets('Admin view shows Analysis, Appraisal, Account & Desktop Admin Panel', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final store = AppraisalStore(offlineTestMode: true);
    store.seedTestSession(
      user: UserProfile(
        id: 'admin-1',
        email: 'ifeanyiof360@gmail.com',
        fullName: 'HEAD OF ASSESSMENT',
        role: UserRole.superAdmin,
        dutyMode: DutyMode.controlRoom,
        status: AccountStatus.active,
        isOwner: true,
        createdAt: DateTime(2026, 9, 1),
      ),
    );

    await tester.pumpWidget(JcAppraisalApp(store: store));
    await tester.pump();

    expect(find.text('Analysis'), findsWidgets);
    expect(find.text('Appraisal'), findsWidgets);
    expect(find.text('Admin Panel'), findsWidgets);
    expect(find.text('Account'), findsWidgets);
    expect(find.text('Directorate Assessments Done'), findsOneWidget);
    expect(find.text('Appraisal Overview'), findsOneWidget);

    final verticalScrollable = find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first;

    await tester.scrollUntilVisible(
      find.text('Top 10 Teachers Overall'),
      300,
      scrollable: verticalScrollable,
    );
    expect(find.text('Top 10 Teachers Overall'), findsOneWidget);
    expect(find.text('Lowest Scoring Teachers Overall'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Top 5 by Department'),
      300,
      scrollable: verticalScrollable,
    );
    expect(find.text('Top 5 by Department'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Recent Assessments'),
      300,
      scrollable: verticalScrollable,
    );
    expect(find.text('Recent Assessments'), findsOneWidget);
  });

  testWidgets('Directorate view shows Home, Assess, History, Account', (
    WidgetTester tester,
  ) async {
    final store = AppraisalStore(offlineTestMode: true);
    store.seedTestSession(
      user: UserProfile(
        id: 'dir-1',
        email: 'officer@jcbest.edu.ng',
        fullName: 'CHIAMAKA',
        role: UserRole.directorate,
        dutyMode: DutyMode.classAssessment,
        status: AccountStatus.active,
        createdAt: DateTime(2026, 9, 1),
      ),
    );

    await tester.pumpWidget(JcAppraisalApp(store: store));
    await tester.pump();

    expect(find.text('Home'), findsWidgets);
    expect(find.text('Assess'), findsWidgets);
    expect(find.text('Sheets'), findsWidgets);
    expect(find.text('History'), findsWidgets);
    expect(find.text('Account'), findsWidgets);
    expect(find.text('My Top 5 Highest-Scoring Teachers'), findsOneWidget);
    expect(find.text('My Top 4 Lowest-Scoring Teachers'), findsOneWidget);
    expect(find.text('Admin Panel'), findsNothing);
  });

  testWidgets('Light Mode renders dark high-contrast charcoal ink across screens', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    // 1. Unauthenticated Sign-In in Light Mode
    final unauthStore = AppraisalStore(offlineTestMode: true);
    await unauthStore.setThemeMode(ThemeMode.light);
    await tester.pumpWidget(
      JcAppraisalApp(key: const ValueKey('light-unauth'), store: unauthStore),
    );
    await tester.pump();

    final signInTitle = tester.widget<Text>(find.text('Sign In').first);
    expect(signInTitle.style?.color, equals(GlassPalette.lightTextPrimary));

    // 2. Admin Account, Settings Subpage, Overview & Config in Light Mode
    final store = AppraisalStore(offlineTestMode: true);
    await store.setThemeMode(ThemeMode.light);
    store.seedTestSession(
      user: UserProfile(
        id: 'admin-light',
        email: 'ifeanyiof360@gmail.com',
        fullName: 'OKEKE IFEANYI',
        role: UserRole.superAdmin,
        dutyMode: DutyMode.controlRoom,
        status: AccountStatus.active,
        isOwner: true,
        secretQuestion: 'What city were you born in?',
        secretAnswer: 'Abuja',
        createdAt: DateTime(2026, 9, 1),
      ),
    );

    await tester.pumpWidget(
      JcAppraisalApp(key: const ValueKey('light-admin'), store: store),
    );
    await tester.pump();

    // Exports tab lives in the Executive group (admin view only, not Admin Panel)
    await tester.tap(find.text('Exports').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Excel Exports'), findsOneWidget);
    expect(find.text("Teachers' Appraisal"), findsOneWidget);
    expect(find.text('Primary Assessment'), findsOneWidget);
    expect(find.text('Secondary Assessment'), findsOneWidget);
    expect(find.textContaining('Download All'), findsOneWidget);
    final exportsScrollable = find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .last;
    await tester.scrollUntilVisible(
      find.text('Night Assessment'),
      300,
      scrollable: exportsScrollable,
    );
    expect(find.text('Saturday Assessment'), findsOneWidget);
    expect(find.text('Night Assessment'), findsOneWidget);

    // Open Account -> Settings Subpage
    await tester.tap(find.text('Account').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.tap(find.text('Settings').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    final identityTitle = tester.widget<Text>(find.text('Account Identity'));
    expect(identityTitle.style?.color, equals(GlassPalette.lightTextPrimary));
    expect(find.text('Appearance'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    // Open Admin Panel -> Overview & Config
    await tester.tap(find.text('Admin Panel').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('System Overview'), findsOneWidget);
    expect(find.byType(SculptedIconBadge), findsWidgets);
    final overviewTitle = tester.widget<Text>(find.text('System Overview'));
    expect(overviewTitle.style?.color, equals(GlassPalette.lightTextPrimary));

    await tester.tap(find.text('Config').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final configHeading = tester.widget<Text>(
      find.text('Term & Schedule Configuration'),
    );
    expect(configHeading.style?.color, equals(GlassPalette.lightTextPrimary));

    // Resize to compact mobile phone viewport (iPhone portrait) & check no overflow
    tester.view.physicalSize = const Size(390, 844);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(tester.takeException(), isNull);
  });
}
