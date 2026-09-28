import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/sync_log/widgets/sync_log_row.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The sync log tab: what the session's sync did, newest first, each line
/// with its level and its time; "Clear" forgets them, "Sync now" runs a
/// sync, and the window says how it went. Ported from todo_advanced's sync
/// log screen.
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

  testWidgets('with nothing logged it says so, and offers no Clear', (
    tester,
  ) async {
    final app = await open(tester);
    final log = app.session.value.session!.sync.log;
    log.clear();
    await app.settle(tester);

    expect(inLog(find.text('No sync events yet')), findsOneWidget);
    expect(inLog(find.byTooltip('Clear the log')), findsNothing);
    expect(DemoWindowFinder.activeId(tester), '/app/sync-log');

    await app.close(tester);
  });

  testWidgets('the lines show newest first, each with its level and its '
      'time; Clear forgets them', (tester) async {
    final app = await open(tester);
    final log = app.session.value.session!.sync.log..clear();
    log
      ..add('Pushed a todo')
      ..add('The live feed is down', level: SyncLogLevel.warning)
      ..add('The server refused the push', level: SyncLogLevel.error);
    await app.settle(tester);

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

  testWidgets('Sync now runs a sync: its lines come in, and the window says '
      'how it went', (tester) async {
    final app = await open(tester);
    final session = app.session.value.session!;
    session.sync.log.clear();
    await TestApp.drive(tester, session.todos.create(title: 'Queued'));
    await app.settle(tester);

    await tester.tap(inLog(find.text('Sync now')));
    await app.settleSync(tester);

    expect([
      for (final entry in session.sync.log.value) entry.message,
    ], contains(startsWith('Sync — ')));
    expect(inLog(find.textContaining('Sync — ')), findsOneWidget);
    expect(
      find.descendant(
        of: DemoWindowFinder.window,
        matching: find.text('Sync finished'),
      ),
      findsOneWidget,
    );
    expect(inLog(find.text('Sync now')), findsOneWidget, reason: 'done');

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a phone at 320 wide shows the log without an overflow', (
    tester,
  ) async {
    final app = await open(tester, screen: TestScreen.narrow);
    app.session.value.session!.sync.log.add(
      'A long line about a sync that failed for a reason that takes more '
      'than one line to say, and then some more',
      level: SyncLogLevel.error,
    );
    await app.settle(tester);

    expect(tester.takeException(), isNull);
    expect(inLog(find.byType(SyncLogRow)), findsWidgets);

    await app.close(tester);
  });
}
