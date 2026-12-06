import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jc_appraisal_app/main.dart';
import 'package:jc_appraisal_app/models/phase2_models.dart';
import 'package:jc_appraisal_app/state/appraisal_store.dart';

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
}
