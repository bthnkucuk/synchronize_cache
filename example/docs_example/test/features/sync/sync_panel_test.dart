import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/sync/views/sync_discard_dialog_view.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/stacking.dart';
import '../../helpers/test_app.dart';

/// The sync panel: the window's sync status opens it; it says what waits
/// and when it goes, and its buttons send it now. How a run went is said in
/// the window, once the panel no longer covers it.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<TestApp> openPanel(WidgetTester tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes');
    await tester.tap(
      find.descendant(
        of: DemoWindowFinder.window,
        matching: find.text('Online'),
      ),
    );
    await app.settle(tester);
    return app;
  }

  // QA 2026-09-28 F17 (experiment 10): with live updates off — the tests'
  // sessions have no live feed — the pill said "Online" while the
  // connection was off and every send failed.
  testWidgets('the connection off, live updates off: a send that finds no '
      'connection makes the pill say Offline; one that gets through, '
      'Online', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final session = app.session.value.session!;
    AppConnection pill() =>
        tester.widget<AppStatusPill>(find.byType(AppStatusPill)).connection;
    expect(pill(), AppConnection.online);

    session.sync.network.online = false;
    await TestApp.drive(tester, session.todos.create(title: 'Made offline'));
    await TestApp.drive(tester, session.sync.service.sendNow());
    await app.settleSync(tester);
    expect(pill(), AppConnection.offline);
    expect(
      tester.widget<AppStatusPill>(find.byType(AppStatusPill)).tooltip,
      contains('No connection'),
    );

    session.sync.network.online = true;
    await TestApp.drive(tester, session.sync.service.sendNow());
    await app.settleSync(tester);
    expect(pill(), AppConnection.online);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('the sync status opens the panel over the window: the '
      'switches, the intervals, the buttons', (tester) async {
    final app = await openPanel(tester);

    expect(app.location.path, '/app/sync');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      SyncPanelSheetRoute(),
    ]);
    for (final text in [
      'Automatic sync',
      'Send right after every change',
      'Live updates',
      'Send now',
      'Get changes',
      'Sync now',
      'Full resync',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }

    // Automatic sync on: the intervals and the countdown.
    await tester.tap(find.text('Automatic sync'));
    await app.settle(tester);
    expect(find.text('every minute'), findsOneWidget);
    expect(find.textContaining('Next automatic sync in'), findsOneWidget);
    expect(
      app.session.value.session!.sync.service.value.autoSync.enabled,
      isTrue,
    );

    await tester.tap(find.text('Automatic sync'));
    await app.settle(tester);
    await app.close(tester);
  });

  // App review 2026-09-28 #7: the switch promised "a burst of edits is one
  // request" when every edit was a request of its own. The outbox folds the
  // edits of one item now; several items are still a request each.
  testWidgets('"Send right after every change" says what it sends: the '
      'edits of one item as one request', (tester) async {
    final app = await openPanel(tester);

    expect(
      find.textContaining('a burst of edits is one request'),
      findsNothing,
    );
    expect(
      find.text(
        "Waits 250 ms after your last edit, then sends each item's edits as "
        'one request. Receiving still waits for a sync.',
      ),
      findsOneWidget,
    );

    await app.close(tester);
  });

  testWidgets('Send now sends what waits; how it went is said in the '
      'window once the panel is closed', (tester) async {
    final app = await openPanel(tester);
    final session = app.session.value.session!;
    await TestApp.drive(tester, session.todos.create(title: 'Queued'));
    await app.settle(tester);
    expect(find.text('1 change waiting to be sent'), findsOneWidget);

    await tester.tap(find.text('Send now'));
    await app.settleSync(tester);
    expect(find.text('0 changes waiting to be sent'), findsOneWidget);
    expect(find.textContaining('Last: Send now'), findsOneWidget);
    // Not yet: the panel covers the window.
    expect(find.text('Send now finished'), findsNothing);

    await tester.tap(find.byTooltip('Close'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.descendant(
        of: DemoWindowFinder.window,
        matching: find.text('Send now finished'),
      ),
      findsOneWidget,
    );
    expect(session.sync.service.value.message, isNull, reason: 'shown once');

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('Discard stuck asks first, with a dialog route over the panel', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sync/discard');

    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      SyncPanelSheetRoute(),
      SyncDiscardDialogRoute(),
    ]);
    expect(find.text('Discard the stuck changes?'), findsOneWidget);

    await tester.tap(find.text('Keep them queued'));
    await app.settle(tester);
    expect(app.location.path, '/app/sync');

    await app.close(tester);
  });

  // App fixes 2026-09-28 #0: a route opened over a sheet must never make the
  // sheet vanish under it. The panel's "Discard stuck" pushes its question
  // over the panel; checked frame by frame, as the user sheet's are.
  testWidgets('"Discard stuck" asks over the panel: the panel stays under '
      'the question at every frame, and "Keep them queued" comes back to '
      'it', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final session = app.session.value.session!;
    await TestApp.drive(tester, session.todos.create(title: 'Rejected'));
    // Out of retries, as five rejections leave it.
    await TestApp.drive(
      tester,
      session.db.customUpdate(
        'UPDATE sync_outbox SET try_count = 5',
        updates: {session.db.syncOutbox},
      ),
    );
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(Uri.parse('/app/sync')),
    );
    await app.settle(tester);
    expect(find.text('Discard stuck'), findsOneWidget);

    await tester.tap(find.text('Discard stuck'));
    await expectStaysUnder(
      tester,
      below: find.byType(SyncPanelView),
      above: find.text('Discard the stuck changes?'),
    );
    expect(find.text('Discard the stuck changes?'), findsOneWidget);
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      SyncPanelSheetRoute(),
      SyncDiscardDialogRoute(),
    ]);

    await tester.tap(find.text('Keep them queued'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/sync');
    expect(find.byType(SyncPanelView), findsOneWidget);
    expect(find.text('Discard stuck'), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });
}
