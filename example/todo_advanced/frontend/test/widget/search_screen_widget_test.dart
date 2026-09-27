@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/repositories/note_repository.dart';
import 'package:todo_advanced_frontend/repositories/todo_repository.dart';
import 'package:todo_advanced_frontend/search/app_search.dart';
import 'package:todo_advanced_frontend/search/search_lab_data.dart';
import 'package:todo_advanced_frontend/search/search_lab_runner.dart';
import 'package:todo_advanced_frontend/sync/note_sync.dart';
import 'package:todo_advanced_frontend/sync/todo_sync.dart';
import 'package:todo_advanced_frontend/ui/screens/search_screen.dart';

import '../helpers/search_harness.dart';
import '../helpers/test_database.dart';

/// The search screen against a real index: what a user types, what comes
/// back, and what the chips do to it.
///
/// Everything that writes to the database happens in `setUp`, outside the
/// fake-async zone `testWidgets` runs in: an indexing pass started inside it
/// waits for database I/O that only a pump can advance, and deadlocks. The
/// tests below only read, which is all a search screen ever does.
///
/// Run with: `flutter test test/widget/ --tags widget`
void main() {
  /// The debounce `SearchEngine.results()` applies to what is typed, plus
  /// room for the query itself.
  const settle = Duration(milliseconds: 400);

  late AppDatabase db;
  late AppSearch search;
  late TodoRepository todos;
  late NoteRepository notes;
  late SearchLabRunner runner;

  setUp(() async {
    db = createTestDatabase();
    // A debounce no test reaches: the engine must not wake up by itself
    // while the fake clock is in charge.
    search = createTestSearch(db, debounce: const Duration(minutes: 5));
    todos = TodoRepository(db, todoSyncTable(db), userId: testUser);
    notes = NoteRepository(db, noteSyncTable(db), userId: testUser);

    await todos.create(title: 'Harbour inspection', description: 'the pier');
    await todos.create(title: 'Reservation for dinner');
    await notes.create(title: 'Işık Raporu', body: 'harbour notes');
    await db
        .into(db.quotes)
        .insert(
          QuotesCompanion.insert(
            id: 'q1',
            author: 'Ian Doyle',
            body: 'a reservation is a promise',
            updatedAt: DateTime.utc(2026),
          ),
        );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: 'm1',
            sender: 'Ayşe',
            body: 'the harbour is closed',
            channel: 'random',
            updatedAt: DateTime.utc(2026),
          ),
        );

    // The channels the chips are built from: nothing in the app lists them,
    // the messages do. Three of these say the same word, one says a
    // hashtag that is no channel.
    for (final (id, channel, body) in [
      ('m2', 'duyurular', 'sunucu bakımda'),
      ('m3', 'destek', 'sunucu yanıt vermiyor'),
      ('m4', 'random', 'sunucu yine mi çöktü'),
      ('m5', 'random', 'kim #kahve istiyor'),
    ]) {
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              id: id,
              sender: 'Işıl Kaya',
              body: body,
              channel: channel,
              updatedAt: DateTime.utc(2026),
            ),
          );
    }

    // Twenty-five quotes carrying the same word, so one page (twenty per
    // kind) cannot show them all.
    for (var i = 0; i < 25; i++) {
      await db
          .into(db.quotes)
          .insert(
            QuotesCompanion.insert(
              id: 'many-$i',
              author: 'Ian Doyle',
              body: 'lantern number $i',
              updatedAt: DateTime.utc(2026),
            ),
          );
    }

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
      Provider<TodoRepository>.value(value: todos),
      Provider<NoteRepository>.value(value: notes),
      ChangeNotifierProvider<SearchLabRunner>.value(value: runner),
    ],
    child: const MaterialApp(home: SearchScreen()),
  );

  /// Shows the screen and lets its first queries answer.
  ///
  /// On a wide window, because the kind chips are a row that scrolls
  /// sideways: at the default 800 points the last of them is off-screen and
  /// every test would be about scrolling instead of about searching.
  Future<void> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1400, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pump();
  }

  /// Lets the engine's debounce and the query behind it run.
  ///
  /// Twice, because changing the kinds or the channel builds a new stream:
  /// its debounce timer is only scheduled once the stream has been listened
  /// to, which is inside the first pump, and a pump does not fire the timers
  /// it created itself.
  Future<void> settleQuery(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(settle);
    await tester.pump(settle);
    await tester.pump();
  }

  /// Types [query] and lets it answer.
  Future<void> type(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await settleQuery(tester);
  }

  /// Taps a kind chip and lets the query behind it run again.
  Future<void> selectKind(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(ChoiceChip, label));
    await settleQuery(tester);
  }

  /// The chip of [channel].
  Finder chip(String channel) => find.widgetWithText(FilterChip, '#$channel');

  /// Whether the chip of [channel] is picked.
  bool picked(WidgetTester tester, String channel) =>
      tester.widget<FilterChip>(chip(channel)).selected;

  /// What the search box holds.
  String box(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  /// Taps the chip of [channel] and lets the query behind it run again.
  Future<void> pick(WidgetTester tester, String channel) async {
    await tester.tap(chip(channel));
    await settleQuery(tester);
  }

  /// Disposes the tree and lets drift's timers finish, so no stream outlives
  /// the test.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('says what is indexed before anything is typed', (tester) async {
    await open(tester);

    expect(find.textContaining('34 documents indexed'), findsOneWidget);
    expect(find.text('Type to search'), findsOneWidget);

    await close(tester);
  });

  testWidgets('the generator sizes are offered here too', (tester) async {
    await open(tester);

    for (final size in labBulkSizes) {
      expect(find.text('+${size ~/ 1000}k'), findsOneWidget);
    }
    expect(find.text('Wipe lab data'), findsOneWidget);

    await close(tester);
  });

  testWidgets('a typed word finds every kind it is in, grouped', (
    tester,
  ) async {
    await open(tester);
    await type(tester, 'harbour');

    expect(find.textContaining('3 results'), findsOneWidget);
    // One header per kind, with the number of matches of that kind.
    expect(find.text('Todos (1)'), findsOneWidget);
    expect(find.text('Notes (1)'), findsOneWidget);
    expect(find.text('Messages (1)'), findsOneWidget);
    // The matched run is a span of its own, so the title is no longer one
    // piece of text — this is the highlighting, seen from outside.
    expect(find.textContaining('inspection', findRichText: true), findsWidgets);

    await close(tester);
  });

  testWidgets('a kind chip narrows the results to that kind', (tester) async {
    await open(tester);
    await type(tester, 'reservation');
    expect(find.textContaining('2 results'), findsOneWidget);

    await selectKind(tester, 'Quotes');

    expect(find.textContaining('1 result'), findsOneWidget);
    expect(find.text('Quotes (1)'), findsNothing, reason: 'one kind, no head');
    expect(find.textContaining('Ian Doyle', findRichText: true), findsWidgets);

    await close(tester);
  });

  testWidgets('a query without diacritics finds the row with them', (
    tester,
  ) async {
    await open(tester);
    await type(tester, 'isik');

    expect(find.textContaining('1 result'), findsOneWidget);
    // Matched without the diacritics, shown with them.
    expect(find.textContaining('Raporu', findRichText: true), findsWidgets);

    await close(tester);
  });

  testWidgets('the channel chips are the channels the messages are in', (
    tester,
  ) async {
    await open(tester);

    expect(chip('destek'), findsOneWidget);
    expect(chip('duyurular'), findsOneWidget);
    expect(chip('random'), findsOneWidget);
    expect(
      find.byType(FilterChip),
      findsNWidgets(3),
      reason: 'a channel no message is in is not offered',
    );

    await close(tester);
  });

  testWidgets('two channel chips find the messages of both, and nothing '
      'else', (tester) async {
    await open(tester);
    await type(tester, 'sunucu');
    expect(find.textContaining('3 results'), findsOneWidget);

    await pick(tester, 'duyurular');
    await pick(tester, 'destek');

    expect(picked(tester, 'duyurular'), isTrue);
    expect(picked(tester, 'destek'), isTrue);
    expect(find.textContaining('2 results'), findsOneWidget);
    expect(
      find.textContaining('çöktü', findRichText: true),
      findsNothing,
      reason: 'that one is in #random',
    );

    await close(tester);
  });

  testWidgets('a channel that has no match answers nothing', (tester) async {
    await open(tester);
    await type(tester, 'harbour');
    expect(find.textContaining('3 results'), findsOneWidget);

    await pick(tester, 'destek');

    expect(find.textContaining('0 results'), findsOneWidget);
    expect(find.textContaining('Nothing matches'), findsOneWidget);

    await close(tester);
  });

  testWidgets('a typed #tag becomes a picked chip and leaves the box', (
    tester,
  ) async {
    await open(tester);
    await type(tester, '#duyurular sunucu');

    expect(box(tester), 'sunucu');
    expect(picked(tester, 'duyurular'), isTrue);
    expect(find.textContaining('1 result'), findsOneWidget);
    expect(find.textContaining('bakımda', findRichText: true), findsWidgets);

    await close(tester);
  });

  testWidgets('a tag is taken once a space follows it', (tester) async {
    await open(tester);
    await type(tester, '#destek');

    expect(box(tester), '#destek', reason: 'it may begin a longer word');
    expect(picked(tester, 'destek'), isFalse);

    await type(tester, '#destek ');

    expect(box(tester), isEmpty);
    expect(picked(tester, 'destek'), isTrue);
    expect(find.text('Type to search'), findsOneWidget);

    await close(tester);
  });

  testWidgets('a #word that is no channel is searched for as text', (
    tester,
  ) async {
    await open(tester);
    await type(tester, '#kahve ');

    expect(box(tester), '#kahve ');
    expect(
      find.byWidgetPredicate(
        (widget) => widget is FilterChip && widget.selected,
      ),
      findsNothing,
    );
    expect(find.textContaining('1 result'), findsOneWidget);
    expect(find.textContaining('istiyor', findRichText: true), findsWidgets);

    await close(tester);
  });

  testWidgets('a kind without channels shows no channel chips, and drops '
      'the picked ones', (tester) async {
    await open(tester);
    await pick(tester, 'random');

    await selectKind(tester, 'Todos');

    expect(find.byType(FilterChip), findsNothing);

    await selectKind(tester, 'Messages');

    expect(chip('random'), findsOneWidget);
    expect(
      picked(tester, 'random'),
      isFalse,
      reason: 'a chip nobody could see does not keep filtering',
    );

    await close(tester);
  });

  testWidgets('a query with more matches than fit offers Show more', (
    tester,
  ) async {
    await open(tester);
    await type(tester, 'lantern');

    expect(find.textContaining('25 results'), findsOneWidget);
    expect(find.textContaining('showing 20'), findsWidgets);
    expect(find.text('Quotes (25) — showing 20'), findsOneWidget);

    // The button sits under twenty tiles, and a ListView only builds what it
    // shows. What pressing it does is `PagedResults.followedBy`, which
    // `test/search/paged_results_test.dart` covers: the query behind it is
    // database I/O that a fake-async pump cannot advance.
    await tester.scrollUntilVisible(
      find.text('Show more'),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();

    final button = find.widgetWithText(OutlinedButton, 'Show more');
    expect(button, findsWidgets);
    expect(tester.widget<OutlinedButton>(button.first).onPressed, isNotNull);

    await close(tester);
  });

  testWidgets('a two-letter query is not run at all', (tester) async {
    await open(tester);
    await type(tester, 'ha');

    expect(find.text('Type at least 3 characters'), findsOneWidget);
    expect(find.textContaining('results ·'), findsNothing);
    expect(find.textContaining('has nothing shorter to match'), findsOneWidget);

    await close(tester);
  });

  testWidgets('the sort buttons offer relevance and recency', (tester) async {
    await open(tester);

    expect(find.text('Best match'), findsOneWidget);
    expect(find.text('Newest'), findsOneWidget);

    await close(tester);
  });
}
