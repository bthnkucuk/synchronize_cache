import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/lab/data/scenarios/search_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/sync_scenarios.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The lab's three scenario runners, each in a tab of its own: a summary,
/// "Run all", and one result row per scenario with its verdict and its
/// evidence. A run is a user made up for it, on a scratch database — here
/// the backend in memory and a database in memory.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<TestApp> open(
    WidgetTester tester,
    String location, {
    TestScreen screen = TestScreen.desktop,
  }) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: location, screen: screen);
    return app;
  }

  /// The result row of [id], built — on screen or in the list's cache.
  AppResultRow row(WidgetTester tester, String id) =>
      tester.widget<AppResultRow>(
        find.byKey(ValueKey('scenario $id'), skipOffstage: false),
      );

  /// Pumps until [done], at most a while.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (i % 5 == 4) await TestApp.realTurn(tester);
    }
    expect(done(), isTrue, reason: 'never came');
  }

  testWidgets('/app/lab/sync opens the sync scenarios in a tab of their own: '
      'nothing run yet', (tester) async {
    final app = await open(tester, '/app/lab/sync');

    expect(find.byType(SyncLabView), findsOneWidget);
    expect(DemoWindowFinder.activeId(tester), '/app/lab/sync');
    expect(
      find.text('Summary: 0 passed, 0 failed, ${syncScenarios.length} not run'),
      findsOneWidget,
    );
    expect(row(tester, 'K1-1').state, AppResultState.notRun);
    expect(find.textContaining('http://backend.test'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('?run= runs the scenarios it names as the page opens — no tap '
      '— writes every outcome to the log, and leaves the URL once started; '
      'an id the list has not is said in the log', (tester) async {
    final lines = <String>[];
    final listening = DI.talker.stream.listen(
      (line) => lines.add(line.message ?? ''),
    );
    addTearDown(listening.cancel);
    final app = await open(tester, '/app/lab/sync?run=K1-3,nope');

    await until(tester, () => row(tester, 'K1-3').state == AppResultState.pass);
    expect(app.location.path, '/app/lab/sync');
    expect(app.location.queryParameters, isNot(contains('run')));
    expect(lines, contains('[scenarios] sync: no scenario "nope"'));
    expect(
      lines,
      contains(
        allOf(
          startsWith('[scenario] K1-3 PASS in '),
          contains('ms — Checklist length over 4 conflict rounds'),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('scenario K1-4')),
      300,
      scrollable: find
          .descendant(
            of: find.byType(SyncLabView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(row(tester, 'K1-4').state, AppResultState.notRun);

    await app.close(tester);
  });

  testWidgets('a scenario runs as a user made up for it and says PASS with '
      'its evidence; the others wait their turn meanwhile', (tester) async {
    final app = await open(tester, '/app/lab/sync');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('scenario K1-3')),
      300,
      scrollable: find
          .descendant(
            of: find.byType(SyncLabView),
            matching: find.byType(Scrollable),
          )
          .first,
    );

    await tester.ensureVisible(find.text('Run K1-3'));
    await tester.pump();
    await tester.tap(find.text('Run K1-3'));
    await tester.pump();
    expect(row(tester, 'K1-3').state, AppResultState.running);
    expect(row(tester, 'K1-4').onRun, isNull, reason: 'one at a time');

    await until(tester, () => row(tester, 'K1-3').state == AppResultState.pass);
    expect(
      row(tester, 'K1-3').details,
      startsWith('Checklist length over 4 conflict rounds'),
    );
    expect(row(tester, 'K1-4').onRun, isNotNull);
    // The made-up user signed in, and was reset and signed out after.
    final paths = [for (final r in app.backend.requests) r.url.path];
    expect(paths, containsAllInOrder(['/auth/login', '/reset']));
    expect(paths.last, '/auth/logout');

    await app.close(tester);
  });

  testWidgets('/app/lab/users lists the user scenarios', (tester) async {
    final app = await open(tester, '/app/lab/users');

    expect(find.byType(UsersLabView), findsOneWidget);
    for (final id in ['U1', 'U2']) {
      expect(find.byKey(ValueKey('scenario $id')), findsOneWidget, reason: id);
    }
    expect(find.textContaining('SCENARIO'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('the Search lab ends with the search scenarios', (tester) async {
    final app = await open(tester, '/app/lab/search');
    final first = searchScenarios.first.id;
    await tester.scrollUntilVisible(
      find.byKey(ValueKey('scenario $first')),
      400,
      scrollable: find
          .descendant(
            of: find.byType(SearchLabView),
            matching: find.byType(Scrollable),
          )
          .first,
    );

    expect(find.text('Search scenarios'), findsOneWidget);
    expect(row(tester, first).state, AppResultState.notRun);

    await app.close(tester);
  });

  testWidgets('a phone at 320 wide shows a runner without an overflow', (
    tester,
  ) async {
    final app = await open(tester, '/app/lab/sync', screen: TestScreen.narrow);

    await tester.scrollUntilVisible(
      find.text('Run all scenarios'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(SyncLabView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Run all scenarios'), findsOneWidget);

    await app.close(tester);
  });
}
