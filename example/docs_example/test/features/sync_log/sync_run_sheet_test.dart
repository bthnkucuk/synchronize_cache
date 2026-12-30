import 'dart:convert';

import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/sync_log/views/sync_run_sheet_view.dart';
import 'package:docs_example/features/sync_log/widgets/sync_run_row.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/sync_harness.dart' show backendUrl, signIn;
import '../../helpers/test_app.dart';

/// A run's sheet, `/app/sync-log/:runId`: what started the run and what it
/// moved, then a page per record it touched — the arrows, a swipe or ←/→
/// turn them, and the record on screen is in the URL (`?op=`), so a refresh
/// opens the same one. A page tells the record in words, and field by field
/// who won.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Finder inSheet(Finder finder) =>
      find.descendant(of: find.byType(SyncRunSheetView), matching: finder);

  /// Alice's app with two todos synced: the first sync of the database, a
  /// full resync that sends both and reads them back — four records.
  Future<(TestApp, Session)> synced(WidgetTester tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sync-log');
    final session = app.session.value.session!;
    await TestApp.drive(tester, session.todos.create(title: 'Buy milk'));
    await TestApp.drive(tester, session.todos.create(title: 'Call mum'));
    await TestApp.drive(tester, session.sync.service.sync());
    await app.settleSync(tester);
    return (app, session);
  }

  testWidgets("a run's row opens its sheet: what started it, then a page per "
      'record — the arrows and the keys turn them, and the URL says which', (
    tester,
  ) async {
    final (app, session) = await synced(tester);
    final run = session.sync.runs.value.runs.single;
    expect(run.operations, hasLength(4));

    await tester.tap(find.byType(SyncRunRow));
    await app.settle(tester);

    expect(app.location.path, '/app/sync-log/${run.id}');
    expect(
      inSheet(find.textContaining('Sync · full resync · ')),
      findsOneWidget,
    );
    expect(inSheet(find.text('2 SENT')), findsOneWidget);
    expect(
      inSheet(find.textContaining('You asked for it: it sent what was queued')),
      findsOneWidget,
    );
    expect(inSheet(find.text('1 of 4')), findsOneWidget);
    expect(inSheet(find.text('Created on the server')), findsOneWidget);

    await tester.tap(inSheet(find.byTooltip('Next operation')));
    await app.settle(tester);
    expect(inSheet(find.text('2 of 4')), findsOneWidget);
    expect(app.location.queryParameters['op'], '2');

    // The pager has the keyboard: → and ← turn the pages, End goes last.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await app.settle(tester);
    expect(inSheet(find.text('3 of 4')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await app.settle(tester);
    expect(inSheet(find.text('4 of 4')), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.descendant(
              of: inSheet(find.byTooltip('Next operation')),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
      reason: 'the last page has no next one',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await app.settle(tester);
    expect(inSheet(find.text('3 of 4')), findsOneWidget);
    expect(app.location.queryParameters['op'], '3');

    await app.close(tester);
  });

  // QA round 5, CT-2: a full resync's sheet said "5 RECEIVED" of five rows
  // of another device it read again unchanged.
  testWidgets('a full resync that reads again what was here already says '
      'so apart: "0 received", "2 read again"', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sync-log');
    final session = app.session.value.session!;
    await TestApp.drive(tester, session.sync.service.sync());
    await app.settleSync(tester);
    // Another device's two tags arrive (the Cases lab's burst).
    await TestApp.drive(
      tester,
      app.backend.client.post(
        backendUrl.replace(path: '/simulate/seed'),
        headers: {
          'Authorization': await TestApp.drive(
            tester,
            signIn(app.backend, 'alice'),
          ),
          'X-Device-Id': 'LAB',
        },
        body: jsonEncode({
          'kind': 'tags',
          'count': 2,
          'prefix': 'lab',
          'fields': {'color': 'yellow'},
        }),
      ),
    );
    await TestApp.drive(tester, session.sync.service.getChanges());
    await app.settleSync(tester);

    await TestApp.drive(tester, session.sync.service.fullResync());
    await app.settleSync(tester);
    await tester.tap(find.byType(SyncRunRow).first);
    await app.settle(tester);

    expect(inSheet(find.textContaining('Full resync')), findsWidgets);
    expect(inSheet(find.text('0 RECEIVED')), findsOneWidget);
    expect(inSheet(find.text('2 READ AGAIN')), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a swipe turns the page too', (tester) async {
    final (app, session) = await synced(tester);
    final run = session.sync.runs.value.runs.single;
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        appLocation(DemoRouteId.syncRun, pathParameters: {'runId': run.id}),
      ),
    );
    await app.settle(tester);

    await tester.fling(
      inSheet(find.text('Created on the server')),
      const Offset(-300, 0),
      1000,
    );
    await app.settle(tester);
    expect(inSheet(find.text('2 of 4')), findsOneWidget);

    await app.close(tester);
  });

  testWidgets("a refresh of a run's URL opens the same record, over the log", (
    tester,
  ) async {
    final (first, session) = await synced(tester);
    final id = session.sync.runs.value.runs.single.id;
    // The same device and user, the app opened again at the run's URL.
    await first.close(tester);
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sync-log/$id?op=2');

    // A fresh in-memory database has no runs: the sheet says so.
    expect(
      inSheet(find.text('This run is no longer in the log')),
      findsOneWidget,
    );
    expect(find.byType(SyncLogView), findsOneWidget, reason: 'the log beneath');

    await app.close(tester);
  });

  testWidgets('a conflict page tells the strategy, whose version won, and why, '
      'field by field', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sync-log');
    final session = app.session.value.session!;
    final tag = await TestApp.drive(tester, session.cases.addTag('work'));
    await TestApp.drive(tester, session.sync.service.sync());
    await app.settleSync(tester);
    // The Lab's other device renames it on the server.
    final token = session.credentials.token!;
    await TestApp.drive(
      tester,
      app.backend.client.post(
        Uri.parse('http://backend.test/simulate/edit'),
        headers: {'Authorization': 'Bearer $token', 'X-Device-Id': 'LAB'},
        body: jsonEncode({
          'kind': 'tags',
          'id': tag.id,
          'fields': {'name': 'team'},
        }),
      ),
    );
    await TestApp.drive(tester, session.cases.renameTag(tag, 'office'));
    await TestApp.drive(tester, session.sync.service.sendNow());
    await app.settleSync(tester);

    final run = session.sync.runs.value.runs.first;
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        appLocation(DemoRouteId.syncRun, pathParameters: {'runId': run.id}),
      ),
    );
    await app.settle(tester);

    // One record: no pager.
    expect(inSheet(find.byType(AppPager)), findsNothing);
    expect(
      inSheet(find.text("Conflict — the Lab's other device's version kept")),
      findsOneWidget,
    );
    expect(inSheet(find.text('SERVERWINS')), findsOneWidget);
    expect(
      inSheet(find.textContaining("The table's strategy is serverWins")),
      findsOneWidget,
    );
    expect(inSheet(find.text('SERVER')), findsOneWidget);
    expect(
      inSheet(
        find.text("you changed it here, but serverWins keeps the server's"),
      ),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a phone at 320 wide shows a run and its pages without an '
      'overflow', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(
      tester,
      location: '/app/sync-log',
      screen: TestScreen.narrow,
    );
    final session = app.session.value.session!;
    await TestApp.drive(tester, session.todos.create(title: 'Buy milk'));
    await TestApp.drive(tester, session.sync.service.sync());
    await app.settleSync(tester);
    final run = session.sync.runs.value.runs.single;
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        appLocation(DemoRouteId.syncRun, pathParameters: {'runId': run.id}),
      ),
    );
    await app.settle(tester);

    expect(tester.takeException(), isNull);
    expect(inSheet(find.text('1 of 2')), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a run the log no longer has says so', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sync-log/0192f0c4-no-such-run');

    expect(
      inSheet(find.text('This run is no longer in the log')),
      findsOneWidget,
    );

    await app.close(tester);
  });
}
