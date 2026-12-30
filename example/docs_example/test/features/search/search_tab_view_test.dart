import 'package:docs_example/database/database.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/search/model/app_search_query.dart';
import 'package:docs_example/features/search/views/search_item_sheet_view.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The search tab against a real index: what a user types, what comes back,
/// what the chips do to it — and all of it in the URL, which is the one
/// source of the search: a link or a refresh shows the same results, the
/// browser's back brings a search back. Ported from the earlier demo's
/// `search_screen_widget_test.dart`.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// What the tests search: two todos, a note, a quote and five messages
  /// in three channels — three of them say "sunucu", one says a hashtag
  /// that is no channel — and twenty-five quotes carrying the same word, so
  /// one page (twenty per kind) cannot show them all.
  Future<void> seed(WidgetTester tester, TestApp app, Session session) async {
    Future<void> write() async {
      await session.todos.create(
        title: 'Harbour inspection',
        description: 'the pier',
      );
      await session.todos.create(title: 'Reservation for dinner');
      await session.notes.create(title: 'Işık Raporu', body: 'harbour notes');
      final db = session.db;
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
      for (final (id, channel, body) in [
        ('m1', 'random', 'the harbour is closed'),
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
      for (var i = 0; i < 25; i++) {
        await db
            .into(db.quotes)
            .insert(
              QuotesCompanion.insert(
                id: 'many-$i',
                author: 'Ian Doyle',
                body: 'lantern number $i',
                updatedAt: DateTime.utc(2026, 1, 1, 0, i),
              ),
            );
      }
      await session.search.indexNow();
      // The lab's totals are read when a run ends, or when asked.
      await session.labRunner.refresh();
    }

    await TestApp.drive(tester, write());
    await app.settle(tester);
  }

  /// The app at [location], with the data above indexed.
  Future<(TestApp, Session)> open(
    WidgetTester tester, {
    String location = '/app/search',
    TestScreen screen = TestScreen.desktop,
  }) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: location, screen: screen);
    final session = app.session.value.session!;
    await seed(tester, app, session);
    return (app, session);
  }

  Finder inSearch(Finder finder) =>
      find.descendant(of: find.byType(SearchTabView), matching: finder);

  Finder field() => inSearch(find.byType(TextField));

  /// What the search field holds.
  String box(WidgetTester tester) =>
      tester.widget<TextField>(field()).controller!.text;

  /// The URL's search.
  Map<String, String> url(TestApp app) => {
    for (final MapEntry(:key, :value) in app.location.queryParameters.entries)
      if (key != 'device') key: value,
  };

  /// Lets the engine's debounce, and the query behind it, run.
  Future<void> answer(WidgetTester tester, TestApp app) async {
    await app.settle(tester);
    await app.settle(tester);
  }

  /// Types [text] into the field and lets it answer.
  Future<void> type(WidgetTester tester, TestApp app, String text) async {
    await tester.enterText(field(), text);
    await answer(tester, app);
  }

  Finder kindChip(String label) =>
      inSearch(find.widgetWithText(ChoiceChip, label));

  Finder channelChip(String channel) =>
      inSearch(find.widgetWithText(FilterChip, '#$channel'));

  bool selected(WidgetTester tester, Finder chip) =>
      switch (tester.widget(chip)) {
        final ChoiceChip chip => chip.selected,
        final FilterChip chip => chip.selected,
        _ => throw StateError('not a chip'),
      };

  Future<void> tap(WidgetTester tester, TestApp app, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await answer(tester, app);
  }

  /// The heads over the kinds' hits, as "Kind count".
  List<String> heads(WidgetTester tester) => [
    for (final head in tester.widgetList<AppSectionHeader>(
      inSearch(find.byType(AppSectionHeader)),
    ))
      '${head.title} ${head.count}',
  ];

  Finder status(String text) => inSearch(find.textContaining(text));

  testWidgets('before anything is typed it says what to do, and the URL '
      'says nothing', (tester) async {
    final (app, _) = await open(tester);

    expect(status('Type to search'), findsOneWidget);
    expect(
      inSearch(find.text('Search everything on this device')),
      findsWidgets,
    );
    expect(app.location.path, '/app/search');
    expect(url(app), isEmpty);
    expect(selected(tester, kindChip('Everything')), isTrue);

    await app.close(tester);
  });

  testWidgets('it says what is indexed before anything is typed, and '
      'offers the lab\'s sizes to fill the index', (tester) async {
    final (app, _) = await open(tester);

    expect(inSearch(find.textContaining('34 documents indexed')), findsOne);
    for (final size in ['+1k', '+10k', '+100k', 'Wipe lab data']) {
      expect(inSearch(find.text(size)), findsOneWidget, reason: size);
    }
    expect(inSearch(find.textContaining('Lab rows:')), findsOneWidget);

    await app.close(tester);
  });

  // App review 2026-09-28 #10: a kind the index could not read was left out
  // of the results, and the line said nothing — the engine names it in
  // `SearchResults.failedKinds`.
  testWidgets('a kind whose index cannot be read is left out, and the line '
      'says which, and that it is being repaired', (tester) async {
    final (app, session) = await open(tester);
    await type(tester, app, 'harbour');
    expect(status('3 results'), findsOneWidget);
    expect(status('left out'), findsNothing);

    // The notes' index table, damaged: its data blocks gone — what the
    // engine's own tests do to it.
    final damaged = await TestApp.drive(tester, () async {
      final tables = await session.db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE name LIKE "
            "'global_search__notes__%_data'",
          )
          .get();
      for (final table in tables) {
        await session.db.customStatement(
          'DELETE FROM "${table.read<String>('name')}"',
        );
      }
      return tables.length;
    }());
    expect(damaged, isPositive);
    // The next search leaves the notes out, and says so; the engine then
    // builds their index again by itself, and the note is found again.
    await tester.enterText(field(), 'harbour notes');
    final lines = <String>{};
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (frame % 5 == 4) await TestApp.realTurn(tester);
      for (final text in tester.widgetList<Text>(status(' ms'))) {
        lines.add(text.data!);
      }
    }

    expect(
      lines,
      contains(
        matches(
          RegExp(
            r'^0 results · [\d.]+ ms · Notes left out: their index is '
            r'being repaired$',
          ),
        ),
      ),
    );
    expect(status('1 result ·'), findsOneWidget, reason: 'repaired');
    expect(status('left out'), findsNothing);

    await app.close(tester);
  });

  testWidgets('a typed word finds every kind it is in, grouped, the '
      'matched run marked — and the URL says what was typed', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, 'harbour');

    expect(status('3 results'), findsOneWidget);
    expect(heads(tester), ['Todos 1', 'Notes 1', 'Messages 1']);
    // The matched run is a span of its own: the title is no longer one
    // piece of text.
    expect(
      inSearch(find.textContaining('inspection', findRichText: true)),
      findsWidgets,
    );
    expect(url(app), {'q': 'harbour'});
    expect(DemoWindowFinder.activeId(tester), '/app/search');

    await app.close(tester);
  });

  testWidgets('a kind\'s chip narrows the search to that kind; a second one '
      'adds its kind; Everything takes the filter off', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, 'reservation');
    expect(status('2 results'), findsOneWidget);

    await tap(tester, app, kindChip('Quotes'));
    expect(status('1 result'), findsOneWidget);
    expect(heads(tester), isEmpty, reason: 'one kind, no head');
    expect(
      inSearch(find.textContaining('Ian Doyle', findRichText: true)),
      findsWidgets,
    );
    expect(url(app), {'q': 'reservation', 'kinds': 'quotes'});
    expect(app.location.query, contains('kinds=quotes'));

    await tap(tester, app, kindChip('Todos'));
    expect(status('2 results'), findsOneWidget);
    expect(heads(tester), ['Todos 1', 'Quotes 1']);
    // A list in the URL, in the chips' order and with a bare comma.
    expect(app.location.query, contains('kinds=todos,quotes'));
    expect(selected(tester, kindChip('Everything')), isFalse);

    await tap(tester, app, kindChip('Everything'));
    expect(url(app), {'q': 'reservation'});
    expect(status('2 results'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('a query without diacritics finds the row with them, shown '
      'as it was written', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, 'isik');

    expect(status('1 result'), findsOneWidget);
    expect(
      inSearch(find.textContaining('Raporu', findRichText: true)),
      findsWidgets,
    );

    await app.close(tester);
  });

  testWidgets('the channel chips are the channels the messages are in', (
    tester,
  ) async {
    final (app, _) = await open(tester);

    for (final channel in ['destek', 'duyurular', 'random']) {
      expect(channelChip(channel), findsOneWidget, reason: channel);
    }
    expect(
      inSearch(find.byType(FilterChip)),
      findsNWidgets(3),
      reason: 'a channel no message is in is not offered',
    );

    await app.close(tester);
  });

  testWidgets('two channel chips find the messages of both and nothing '
      'else, and the URL lists them', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, 'sunucu');
    expect(status('3 results'), findsOneWidget);

    await tap(tester, app, channelChip('duyurular'));
    await tap(tester, app, channelChip('destek'));

    expect(selected(tester, channelChip('duyurular')), isTrue);
    expect(selected(tester, channelChip('destek')), isTrue);
    expect(status('2 results'), findsOneWidget);
    expect(
      inSearch(find.textContaining('çöktü', findRichText: true)),
      findsNothing,
      reason: 'that one is in #random',
    );
    expect(url(app), {'q': 'sunucu', 'scopes': 'destek,duyurular'});

    await app.close(tester);
  });

  testWidgets('a channel that has no match answers nothing, and says which '
      'channels narrowed it', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, 'harbour');
    expect(status('3 results'), findsOneWidget);

    await tap(tester, app, channelChip('destek'));

    expect(status('0 results'), findsOneWidget);
    expect(inSearch(find.text('Nothing matches “harbour”')), findsOneWidget);
    expect(
      inSearch(find.textContaining('#destek are searched')),
      findsOneWidget,
    );

    await app.close(tester);
  });

  testWidgets('a typed #tag becomes a picked chip and leaves the field', (
    tester,
  ) async {
    final (app, _) = await open(tester);
    await type(tester, app, '#duyurular sunucu');

    expect(box(tester), 'sunucu');
    expect(selected(tester, channelChip('duyurular')), isTrue);
    expect(status('1 result'), findsOneWidget);
    expect(
      inSearch(find.textContaining('bakımda', findRichText: true)),
      findsWidgets,
    );
    expect(url(app), {'q': 'sunucu', 'scopes': 'duyurular'});

    await app.close(tester);
  });

  testWidgets('a tag is taken once a space follows it — or the field is '
      'submitted', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, '#destek');

    expect(box(tester), '#destek', reason: 'it may begin a longer word');
    expect(selected(tester, channelChip('destek')), isFalse);

    await type(tester, app, '#destek ');
    expect(box(tester), isEmpty);
    expect(selected(tester, channelChip('destek')), isTrue);
    expect(status('Type to search'), findsOneWidget);

    await type(tester, app, '#random');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await answer(tester, app);
    expect(box(tester), isEmpty);
    expect(selected(tester, channelChip('random')), isTrue);
    expect(url(app), {'scopes': 'destek,random'});

    await app.close(tester);
  });

  testWidgets('a #word that is no channel is searched for as text', (
    tester,
  ) async {
    final (app, _) = await open(tester);
    await type(tester, app, '#kahve ');

    expect(box(tester), '#kahve ');
    expect(
      inSearch(
        find.byWidgetPredicate(
          (widget) => widget is FilterChip && widget.selected,
        ),
      ),
      findsNothing,
    );
    expect(status('1 result'), findsOneWidget);
    expect(
      inSearch(find.textContaining('istiyor', findRichText: true)),
      findsWidgets,
    );

    await app.close(tester);
  });

  testWidgets('kinds without channels show no channel chips, and drop the '
      'picked ones', (tester) async {
    final (app, _) = await open(tester);
    await tap(tester, app, channelChip('random'));
    expect(url(app), {'scopes': 'random'});

    await tap(tester, app, kindChip('Todos'));
    expect(inSearch(find.byType(FilterChip)), findsNothing);
    expect(url(app), {'kinds': 'todos'});

    await tap(tester, app, kindChip('Messages'));
    expect(channelChip('random'), findsOneWidget);
    expect(
      selected(tester, channelChip('random')),
      isFalse,
      reason: 'a chip nobody could see does not keep filtering',
    );

    await app.close(tester);
  });

  testWidgets('more matches than a page holds offer Show more, which asks '
      'for the next page — page=2 in the URL', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, 'lantern');

    expect(status('25 results'), findsOneWidget);
    expect(status('showing 20'), findsWidgets);
    expect(heads(tester), ['Quotes 25']);

    final more = inSearch(find.widgetWithText(OutlinedButton, 'Show more'));
    await tester.scrollUntilVisible(
      more,
      400,
      scrollable: inSearch(find.byType(Scrollable)).first,
    );
    await tester.tap(more);
    await answer(tester, app);

    expect(url(app), {'q': 'lantern', 'page': '2'});
    expect(more, findsNothing, reason: 'every match is on screen');
    await tester.scrollUntilVisible(
      status('25 results'),
      -400,
      scrollable: inSearch(find.byType(Scrollable)).first,
    );
    expect(status('showing'), findsNothing);

    // A new question starts from the first page again.
    await type(tester, app, 'lanterns');
    expect(url(app), {'q': 'lanterns'});

    await app.close(tester);
  });

  testWidgets('a two-letter query is not run at all', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, 'ha');

    expect(status('Type at least 3 characters'), findsOneWidget);
    expect(status('results ·'), findsNothing);
    expect(
      inSearch(find.textContaining('nothing shorter to match')),
      findsOneWidget,
    );

    await app.close(tester);
  });

  testWidgets('the order is the best match or the newest; the newest is one '
      'list across the kinds', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, 'harbour');
    expect(heads(tester), hasLength(3));

    await tap(tester, app, inSearch(find.text('Newest')));

    expect(url(app), {'q': 'harbour', 'sort': 'recency'});
    expect(heads(tester), isEmpty);
    expect(status('3 results'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('opened by its URL — a link, a refresh — the search is there: '
      'the field, the chips, the pages', (tester) async {
    final (app, _) = await open(
      tester,
      location: '/app/search?q=lantern&kinds=quotes,todos&page=2',
    );

    expect(box(tester), 'lantern');
    expect(selected(tester, kindChip('Quotes')), isTrue);
    expect(selected(tester, kindChip('Todos')), isTrue);
    expect(selected(tester, kindChip('Everything')), isFalse);
    expect(status('25 results'), findsOneWidget);
    expect(status('showing'), findsNothing, reason: 'both pages are there');
    expect(app.coordinator.module.demoTabs.activeRoute, isA<SearchTab>());

    await app.close(tester);
  });

  testWidgets('the field follows the URL: another search opened by its URL '
      'replaces what was typed', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, 'harbour');

    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/search?q=sunucu&scopes=destek'),
      ),
    );
    await answer(tester, app);

    expect(box(tester), 'sunucu');
    expect(selected(tester, channelChip('destek')), isTrue);
    expect(status('1 result'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('a search changed while another tab is on screen stays with '
      'its tab: the reader is not taken to it', (tester) async {
    final (app, _) = await open(tester);
    await tap(tester, app, DemoWindowFinder.tab('/app/todos'));
    expect(app.location.path, '/app/todos');

    final search = app.coordinator.module.demoTabs.pinned
        .whereType<SearchTab>()
        .single;
    search.setSearch(app.coordinator, const AppSearchQuery(text: 'harbour'));
    await answer(tester, app);
    expect(app.location.path, '/app/todos');
    expect(app.location.queryParameters, isEmpty);

    await tap(tester, app, DemoWindowFinder.tab('/app/search'));
    expect(url(app), {'q': 'harbour'});
    expect(box(tester), 'harbour');
    expect(status('3 results'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('a hit opens its row: a todo or a note in its tab — and the '
      'search tab keeps its search meanwhile', (tester) async {
    final (app, session) = await open(tester);
    await type(tester, app, 'harbour');
    final todo = (await TestApp.drive(
      tester,
      session.todos.getAll(),
    )).firstWhere((todo) => todo.title == 'Harbour inspection');

    await tap(
      tester,
      app,
      inSearch(find.textContaining('inspection', findRichText: true)).first,
    );
    expect(app.location.path, '/app/todos/${todo.id}');
    expect(DemoWindowFinder.activeId(tester), '/app/todos/${todo.id}');

    await tap(tester, app, DemoWindowFinder.tab('/app/search'));
    expect(app.location.path, '/app/search');
    expect(url(app), {'q': 'harbour'});
    expect(box(tester), 'harbour');

    await tap(
      tester,
      app,
      inSearch(find.textContaining('Raporu', findRichText: true)).first,
    );
    expect(app.location.path, startsWith('/app/notes/'));
    expect(app.coordinator.module.demoTabs.opened, hasLength(2));

    await app.close(tester);
  });

  testWidgets('a hit of the lab\'s kinds opens a sheet over the search, and '
      'closing it leaves the search as it was', (tester) async {
    final (app, _) = await open(tester);
    await type(tester, app, 'reservation');

    await tap(
      tester,
      app,
      inSearch(find.textContaining('promise', findRichText: true)).first,
    );

    expect(app.location.path, '/app/search/items/quotes/q1');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      SearchItemSheetRoute(kind: 'quotes', id: 'q1'),
    ]);
    expect(find.byType(SearchItemSheetView), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SearchItemSheetView),
        matching: find.text('a reservation is a promise'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Close'));
    await answer(tester, app);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SearchItemSheetView), findsNothing);
    expect(app.location.path, '/app/search');
    expect(url(app), {'q': 'reservation'});

    await app.close(tester);
  });

  testWidgets('a lab row that is gone says so', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/search/items/messages/nobody');

    expect(find.text('Not on this device any more'), findsOneWidget);
    expect(app.coordinator.module.demoTabs.activeRoute, isA<SearchTab>());

    await app.close(tester);
  });

  testWidgets('a phone at 320 wide shows the controls and the hits without '
      'an overflow', (tester) async {
    final (app, _) = await open(tester, screen: TestScreen.narrow);
    await type(tester, app, 'sunucu');

    expect(tester.takeException(), isNull);
    expect(status('3 results'), findsOneWidget);

    await app.close(tester);
  });
}
