import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/sync_log/widgets/sync_log_row.dart';
import 'package:docs_example/features/sync_log/widgets/sync_run_row.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show FullResyncReason, SyncTrigger;

import '../../design/harness.dart' show desktop, pumpDesign;
import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The sync log tab: the session's runs, newest first — a row each, which
/// opens the run's sheet — and every line the sync wrote behind "Every
/// line". "Clear" forgets both, "Sync now" runs a sync, and the window says
/// how it went. Ported from the earlier demo's sync log screen.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<TestApp> open(
    WidgetTester tester, {
    TestScreen screen = TestScreen.desktop,
  }) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sync-log', screen: screen);
    return app;
  }

  Finder inLog(Finder finder) =>
      find.descendant(of: find.byType(SyncLogView), matching: finder);

  Future<void> showLines(WidgetTester tester, TestApp app) async {
    await tester.tap(inLog(find.text('Every line')));
    await app.settle(tester);
  }

  testWidgets('with nothing logged it says so, and offers no Clear', (
    tester,
  ) async {
    final app = await open(tester);
    app.session.value.session!.sync.log.clear();
    await app.settle(tester);

    expect(inLog(find.text('No runs yet')), findsOneWidget);
    expect(inLog(find.byTooltip('Clear the log')), findsNothing);
    expect(DemoWindowFinder.activeId(tester), '/app/sync-log');

    await showLines(tester, app);
    expect(inLog(find.text('No sync events yet')), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('every line shows newest first, each with its level and its '
      'time; Clear forgets them', (tester) async {
    final app = await open(tester);
    final log = app.session.value.session!.sync.log..clear();
    log
      ..add('Pushed a todo')
      ..add('The live feed is down', level: SyncLogLevel.warning)
      ..add('The server refused the push', level: SyncLogLevel.error);
    await app.settle(tester);
    await showLines(tester, app);

    final rows = tester.widgetList<SyncLogRow>(inLog(find.byType(SyncLogRow)));
    expect(
      [for (final row in rows) row.entry.message],
      ['The server refused the push', 'The live feed is down', 'Pushed a todo'],
    );
    for (final level in ['Error', 'Warning', 'Info']) {
      expect(
        inLog(
          find.byWidgetPredicate(
            (widget) => widget is Icon && widget.semanticLabel == level,
          ),
        ),
        findsOneWidget,
        reason: level,
      );
    }
    expect(
      tester
          .widget<AppSectionHeader>(inLog(find.byType(AppSectionHeader)))
          .count,
      3,
    );
    final time = SyncLogRow.timeOf(log.value.last.timestamp);
    expect(time, matches(RegExp(r'^\d\d:\d\d:\d\d$')));
    expect(inLog(find.text(time)), findsWidgets);

    await tester.tap(inLog(find.byTooltip('Clear the log')));
    await app.settle(tester);
    expect(log.value, isEmpty);
    expect(inLog(find.text('No sync events yet')), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('Sync now runs a sync: its run comes in as a row, its lines '
      'too, and the window says how it went', (tester) async {
    final app = await open(tester);
    final session = app.session.value.session!;
    session.sync.log.clear();
    await TestApp.drive(tester, session.todos.create(title: 'Queued'));
    await app.settle(tester);

    await tester.tap(inLog(find.text('Sync now')));
    await app.settleSync(tester);

    final row = tester.widget<SyncRunRow>(inLog(find.byType(SyncRunRow)));
    expect(row.run.counts.sent, 1);
    // The first sync of a database reads everything: a full resync.
    expect(inLog(find.text('Sync · full resync')), findsOneWidget);
    expect(
      tester
          .widget<AppSectionHeader>(inLog(find.byType(AppSectionHeader)))
          .count,
      1,
    );
    expect([
      for (final entry in session.sync.log.value) entry.message,
    ], contains(startsWith('Sync — ')));
    expect(
      find.descendant(
        of: DemoWindowFinder.window,
        matching: find.text('Sync finished'),
      ),
      findsOneWidget,
    );
    expect(inLog(find.text('Sync now')), findsOneWidget, reason: 'done');

    // Clear forgets the runs too.
    await tester.tap(inLog(find.byTooltip('Clear the log')));
    await app.settleSync(tester);
    expect(session.sync.runs.value.runs, isEmpty);
    expect(inLog(find.text('No runs yet')), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA round 6, N45: every run's row read its kind twice — "Full resync
  // Full resync 0 sent · 0 received · 11 read again · …": its icon carried
  // the title as a label, beside the title.
  testWidgets("a run's row reads its kind once", (tester) async {
    final semantics = tester.ensureSemantics();
    final started = DateTime.utc(2026, 9, 30, 2, 23, 31);
    await pumpDesign(
      tester,
      SyncRunRow(
        run: SyncRun(
          id: 'run',
          trigger: SyncTrigger.manual,
          kinds: const {'todos'},
          push: true,
          pull: true,
          fullResync: FullResyncReason.manual,
          startedAt: started,
          endedAt: started.add(const Duration(milliseconds: 40)),
          device: 'A',
        ),
        onTap: () {},
      ),
      size: desktop,
    );
    final label = tester.getSemantics(find.byType(SyncRunRow)).label;
    expect(
      SyncService.fullResyncRun.allMatches(label),
      hasLength(1),
      reason: label,
    );
    semantics.dispose();
  });

  // Round H: the two catch-ups — back on screen, the network back — carry
  // the automatic sync's trigger; drawn by it, "Back on screen" had the
  // timer beside it.
  test('a catch-up is drawn by its cause, not by the trigger it shares '
      'with the automatic sync', () {
    SyncRun run(String what) => SyncRun(
      id: 'run',
      trigger: SyncTrigger.auto,
      kinds: const {'todos'},
      push: true,
      pull: true,
      startedAt: DateTime.utc(2026, 10),
      device: 'A',
      what: what,
    );

    expect(
      SyncRunRow.iconOf(run(SyncService.backOnScreenRun)),
      LucideIcons.monitorUp,
    );
    expect(
      SyncRunRow.iconOf(run(SyncService.networkBackRun)),
      LucideIcons.wifi,
    );
    expect(SyncRunRow.iconOf(run(SyncService.autoSyncRun)), LucideIcons.timer);
  });

  testWidgets('a phone at 320 wide shows the runs and the lines without an '
      'overflow', (tester) async {
    final app = await open(tester, screen: TestScreen.narrow);
    final session = app.session.value.session!;
    await TestApp.drive(tester, session.todos.create(title: 'Queued'));
    await TestApp.drive(tester, session.sync.service.sync());
    await app.settleSync(tester);
    session.sync.log.add(
      'A long line about a sync that failed for a reason that takes more '
      'than one line to say, and then some more',
      level: SyncLogLevel.error,
    );
    await app.settle(tester);

    expect(tester.takeException(), isNull);
    expect(inLog(find.byType(SyncRunRow)), findsWidgets);

    await showLines(tester, app);
    expect(tester.takeException(), isNull);
    expect(inLog(find.byType(SyncLogRow)), findsWidgets);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });
}
