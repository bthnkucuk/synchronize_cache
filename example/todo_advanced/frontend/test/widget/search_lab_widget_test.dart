@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/repositories/note_repository.dart';
import 'package:todo_advanced_frontend/search/app_search.dart';
import 'package:todo_advanced_frontend/search/search_lab_data.dart';
import 'package:todo_advanced_frontend/search/search_lab_runner.dart';
import 'package:todo_advanced_frontend/services/lab_actions.dart';
import 'package:todo_advanced_frontend/sync/note_sync.dart';
import 'package:todo_advanced_frontend/ui/screens/search_lab_screen.dart';

import '../helpers/search_harness.dart';
import '../helpers/test_database.dart';

/// The Search lab, without touching the network or writing a hundred
/// thousand rows: what it offers, and what it says about the index.
///
/// As in the search screen's tests, everything that writes happens in
/// `setUp`: an indexing pass started inside the fake-async zone of
/// `testWidgets` waits for database I/O only a pump can advance.
///
/// Run with: `flutter test test/widget/ --tags widget`
void main() {
  late AppDatabase db;
  late AppSearch search;
  late SearchLabRunner runner;

  setUp(() async {
    db = createTestDatabase();
    search = createTestSearch(db, debounce: const Duration(minutes: 5));
    await SearchLabData(db).generate(count: 9);
    await search.start(userId: testUser);
    await search.indexNow();

    runner = SearchLabRunner(data: SearchLabData(db), search: search);
    await runner.refresh();
  });

  tearDown(() async {
    runner.dispose();
    search.dispose();
    await db.close();
  });

  Widget app() => MultiProvider(
    providers: [
      Provider<AppDatabase>.value(value: db),
      Provider<AppSearch>.value(value: search),
      Provider<NoteRepository>.value(
        value: NoteRepository(db, noteSyncTable(db)),
      ),
      Provider<LabActions>(
        create: (_) =>
            LabActions(backendUrl: 'http://localhost:8080', user: testUser),
        dispose: (_, actions) => actions.dispose(),
      ),
      ChangeNotifierProvider<SearchLabRunner>.value(value: runner),
    ],
    child: const MaterialApp(home: SearchLabScreen()),
  );

  Future<void> open(WidgetTester tester) async {
    // Tall, so most of the lab is on screen at once: it is a long list, and
    // a ListView only builds what it shows.
    tester.view
      ..physicalSize = const Size(1000, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pump();
  }

  /// Scrolls [what] into view when the list has not built it yet. The page
  /// has scrollables of its own inside the cards, so the outermost one — the
  /// lab's list — is named explicitly.
  Future<void> reveal(WidgetTester tester, Finder what) async {
    if (what.evaluate().isNotEmpty) return;
    await tester.scrollUntilVisible(
      what,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('offers every size, the wipe and the mix it writes', (
    tester,
  ) async {
    await open(tester);

    for (final size in labBulkSizes) {
      expect(find.text('+${size ~/ 1000}k'), findsOneWidget);
    }
    expect(find.text('Wipe lab data'), findsOneWidget);
    expect(find.textContaining(labMixDescription), findsOneWidget);
    expect(find.textContaining('takes minutes in a browser'), findsOneWidget);

    await close(tester);
  });

  testWidgets('says why the index was last filled from scratch', (
    tester,
  ) async {
    await open(tester);

    // The engine decides this inside `start()`, before any screen exists —
    // `lastRebuild` is the only way a screen can show it.
    expect(find.textContaining('Last rebuild: first start'), findsOneWidget);
    expect(find.textContaining('5 kinds'), findsOneWidget);

    await close(tester);
  });

  testWidgets('reports what the index holds and what the lab wrote', (
    tester,
  ) async {
    await open(tester);

    expect(find.textContaining('9 documents indexed'), findsOneWidget);
    expect(find.textContaining('4 quotes'), findsOneWidget);

    await close(tester);
  });

  testWidgets('the stuck card offers looking, retrying and giving up', (
    tester,
  ) async {
    await open(tester);
    await reveal(tester, find.text('Look'));

    expect(find.text('Look'), findsOneWidget);
    // Nothing is known to be stuck yet, so there is nothing to act on.
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Retry them'))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Give up on them'),
          )
          .onPressed,
      isNull,
    );

    await close(tester);
  });

  testWidgets('the add-one card asks for the kind and the text', (
    tester,
  ) async {
    await open(tester);
    await reveal(tester, find.text('Add one item'));

    expect(find.text('Add one item'), findsOneWidget);
    expect(find.text('Add it and time it'), findsOneWidget);
    // Messages are the default kind, so the channel is asked for too.
    expect(find.text('Sender'), findsOneWidget);
    expect(find.text('#${labChannels.first}'), findsOneWidget);

    await close(tester);
  });
}
