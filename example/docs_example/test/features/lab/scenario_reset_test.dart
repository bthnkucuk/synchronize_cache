import 'package:docs_example/config/di.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/views/scenario_reset_dialog_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// QA round 3's N1, the way back: every scenario page has "Reset the
/// scratch database…", a dialog route (`/app/lab/search/reset`, …) that
/// empties the list's scratch database — every row, and every table the
/// search index made — once it is confirmed, and says so.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Session session() => DI.session.value.session!;

  /// What a run of the search list leaves: a row, and an index table of a
  /// user it made up.
  Future<void> leaveSomething(AppDatabase db) async {
    await db
        .into(db.todos)
        .insert(
          Todo(
            id: 'scenario-left',
            userId: 'scenario-0f0f0f',
            title: 'Left behind',
            updatedAt: DateTime.utc(2026, 9, 29),
          ).toInsertable(),
        );
    await db.customStatement(
      'CREATE VIRTUAL TABLE global_search__notes__u7363__g0 USING '
      "fts5(title, description, content, tokenize = 'trigram')",
    );
  }

  Future<({int rows, int indexTables})> whatIsIn(AppDatabase db) async {
    final rows = await db.select(db.todos).get();
    final tables = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE name LIKE 'global_search%'",
        )
        .get();
    return (rows: rows.length, indexTables: tables.length);
  }

  Finder resetButton() => find.widgetWithText(
    OutlinedButton,
    'Reset the scratch database…',
    skipOffstage: false,
  );

  testWidgets('the Search lab: "Reset the scratch database…" opens its '
      'dialog route; Keep it leaves the database as it is, Reset it empties '
      'it — rows and index tables — and the window says what went', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/lab/search');
    final db = session().scratch.of('search').db;
    await TestApp.drive(tester, leaveSomething(db));
    expect(await TestApp.drive(tester, whatIsIn(db)), (
      rows: 1,
      indexTables: 1 + 5, // the table and the five FTS5 keeps beside it
    ));

    await tester.scrollUntilVisible(
      resetButton(),
      400,
      scrollable: find
          .descendant(
            of: find.byType(SearchLabView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(resetButton());
    await tester.pump();
    await tester.tap(resetButton());
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/lab/search/reset');
    expect(
      find.text('Reset the scratch database of the search scenarios?'),
      findsOneWidget,
    );
    expect(find.text('docs_example_scenarios_search'), findsOneWidget);
    expect(find.textContaining("Nothing of alice's"), findsOneWidget);

    await tester.tap(find.text('Keep it'));
    await app.settle(tester);
    expect(app.location.path, '/app/lab/search');
    expect(await TestApp.drive(tester, whatIsIn(db)), (
      rows: 1,
      indexTables: 6,
    ));

    await tester.tap(resetButton());
    await app.settle(tester);
    await tester.tap(find.text('Reset it'));
    await app.settle(tester);
    await TestApp.realTurn(tester);
    await app.settle(tester);

    expect(app.location.path, '/app/lab/search');
    expect(await TestApp.drive(tester, whatIsIn(db)), (
      rows: 0,
      indexTables: 0,
    ));
    expect(
      find.text('The scratch database of the search scenarios is empty'),
      findsOneWidget,
    );
    expect(find.textContaining('1 search index table dropped'), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('/app/lab/users/reset by its URL: the dialog over the Users '
      "lab, which resets that list's database", (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/lab/users/reset');

    expect(find.byType(UsersLabView), findsOneWidget);
    expect(
      find.text('Reset the scratch database of the user scenarios?'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('SCENARIO2'),
      ),
      findsOneWidget,
    );
    final db = session().scratch.of('users').db;
    await TestApp.drive(tester, leaveSomething(db));

    await tester.tap(find.text('Reset it'));
    await app.settle(tester);
    await TestApp.realTurn(tester);
    await app.settle(tester);

    expect(app.location.path, '/app/lab/users');
    expect(await TestApp.drive(tester, whatIsIn(db)), (
      rows: 0,
      indexTables: 0,
    ));
    expect(
      find.text('The scratch database of the user scenarios is empty'),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  test('every list has a page and a reset of its own', () {
    expect(
      {for (final list in ScenarioList.values) list.database},
      {
        'docs_example_scenarios_sync',
        'docs_example_scenarios_search',
        'docs_example_scenarios_users',
        'docs_example_scenarios_tables',
      },
    );
    for (final list in ScenarioList.values) {
      final route = ScenarioResetDialogRoute(list: list);
      expect(route.toUri().path, '${list.page.toUri().path}/reset');
    }
  });
}
