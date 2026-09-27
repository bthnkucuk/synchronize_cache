// The query API: what an app asks for and what it gets back.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

/// Counts the SELECTs that reached SQLite.
class _Selects extends QueryInterceptor {
  final List<String> statements = [];

  void reset() => statements.clear();

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    statements.add(statement);
    return super.runSelect(executor, statement, args);
  }
}

void main() {
  late TestDatabase db;
  late SearchEngine<TestDatabase> search;

  /// The notes of this test have their content somewhere else, so a match in
  /// the content can be told from one in the title.
  Future<SearchEngine<TestDatabase>> engineWithContent() async {
    final engine = engineFor(
      db,
      tables: [
        notesWithContent(
          db,
          content: (note) async => note.id == 'content' ? 'rhubarb' : '',
          dependsOnNodes: false,
        ),
        db.tags,
      ],
    );
    await engine.start(userId: 'u1');
    return engine;
  }

  setUp(() {
    db = openDatabase();
  });

  group('groups and paging', () {
    setUp(() async {
      search = engineFor(db, tables: [db.notes, db.tags]);
      await search.start(userId: 'u1');
      for (var i = 0; i < 5; i++) {
        await putNote(db, id: 'n$i', title: 'note $i about foxes');
      }
      for (var i = 0; i < 3; i++) {
        await putTag(db, id: 't$i', label: 'tag $i about foxes');
      }
      await search.indexNow();
    });

    test('one group per kind, in registration order, with its total', () async {
      final results = await search.search(
        const SearchQuery(text: 'foxes', limit: 2),
      );

      expect(
        results.groups.map((group) => group.kind),
        equals(['notes', 'tags']),
      );
      expect(results.totalsByKind, equals({'notes': 5, 'tags': 3}));
      expect(results.groups.first.hits, hasLength(2));
      expect(results.groups.first.hasMore, isTrue);
      expect(results.total, equals(8));
      expect(results.took, greaterThan(Duration.zero));
    });

    test('limit and offset walk through one kind at a time', () async {
      const first = SearchQuery(text: 'foxes', kinds: {'notes'}, limit: 2);
      final second = first.nextPage();

      final page1 = await search.search(first);
      final page2 = await search.search(second);

      expect(page1.hits, hasLength(2));
      expect(page2.hits, hasLength(2));
      expect(
        page1.hits.map((hit) => hit.id),
        isNot(equals(page2.hits.map((hit) => hit.id))),
      );
      expect(
        page2.groups.single.total,
        equals(5),
        reason: 'the total is the matches, not the page',
      );
    });

    test('a kind with no match is left out', () async {
      final results = await search.search(const SearchQuery(text: 'tag 1'));

      expect(results.groups.map((group) => group.kind), equals(['tags']));
    });

    test(
      'the total is the same on every page, the last one included',
      () async {
        const first = SearchQuery(text: 'foxes', kinds: {'notes'}, limit: 2);

        final totals = [
          for (final query in [
            first,
            first.nextPage(),
            first.nextPage().nextPage(),
          ])
            (await search.search(query)).groups.single.total,
        ];

        expect(totals, equals([5, 5, 5]));
      },
    );

    test('a page past the end of a kind leaves the kind out', () async {
      final results = await search.search(
        const SearchQuery(text: 'foxes', limit: 2, offset: 4),
      );

      expect(
        results.groups.map((group) => group.kind),
        equals(['notes']),
        reason: 'notes still have a fifth match; the three tags are behind',
      );
      expect(results.groups.single.hits, hasLength(1));
    });
  });

  group('ranking', () {
    test('title beats description beats content', () async {
      search = await engineWithContent();
      await putNote(db, id: 'title', title: 'rhubarb');
      await putNote(db, id: 'desc', title: 'a note', description: 'rhubarb');
      await putNote(db, id: 'content', title: 'another note');
      await search.indexNow();

      final results = await search.search(const SearchQuery(text: 'rhubarb'));

      expect(
        results.hits.map((hit) => hit.id),
        equals(['title', 'desc', 'content']),
      );
    });

    test('among equals the newest row comes first', () async {
      search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(
        db,
        id: 'old',
        title: 'foxes',
        updatedAt: DateTime.utc(2020),
      );
      await putNote(
        db,
        id: 'new',
        title: 'foxes',
        updatedAt: DateTime.utc(2026),
      );
      await search.indexNow();

      final results = await search.search(const SearchQuery(text: 'foxes'));

      expect(results.hits.map((hit) => hit.id), equals(['new', 'old']));
    });

    test('recency puts the newest first whatever matched', () async {
      search = await engineWithContent();
      await putNote(
        db,
        id: 'title',
        title: 'rhubarb',
        updatedAt: DateTime.utc(2020),
      );
      await putNote(
        db,
        id: 'content',
        title: 'another note',
        updatedAt: DateTime.utc(2026),
      );
      await search.indexNow();

      final results = await search.search(
        const SearchQuery(text: 'rhubarb', sort: SearchSort.recency),
      );
      // One per page, so it is the database that had to put the newer row
      // first and not the list in memory.
      final firstPage = await search.search(
        const SearchQuery(text: 'rhubarb', sort: SearchSort.recency, limit: 1),
      );

      expect(results.hits.map((hit) => hit.id), equals(['content', 'title']));
      expect(firstPage.hits.single.id, equals('content'));
    });

    test('a scope narrows the search to one project', () async {
      search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'here', title: 'foxes', projectId: 'p1');
      await putNote(db, id: 'there', title: 'foxes', projectId: 'p2');
      await putNote(db, id: 'nowhere', title: 'foxes');
      await search.indexNow();

      final results = await search.search(
        const SearchQuery(text: 'foxes', scope: 'p1'),
      );

      expect(results.hits.map((hit) => hit.id), equals(['here']));
      expect(results.groups.single.total, equals(1));
      expect(results.hits.single.scope, equals('p1'));
    });
  });

  group('segments', () {
    setUp(() async {
      search = engineFor(
        db,
        tables: [db.notes],
        config: quiet.copyWith(foldings: {SearchFolding.turkish}),
      );
      await search.start(userId: 'u1');
    });

    List<String> matched(List<SearchSegment> segments) => [
      for (final segment in segments)
        if (segment.isMatch) segment.text,
    ];

    test('every match in a field is marked', () async {
      await putNote(db, id: 'n1', title: 'foxes and more foxes');
      await search.indexNow();

      final hit = (await search.search(const SearchQuery(text: 'foxes')))
          .hits
          .single;

      expect(matched(hit.title), equals(['foxes', 'foxes']));
      expect(hit.plainTitle, equals('foxes and more foxes'));
    });

    test('a match found without its accents keeps them', () async {
      await putNote(db, id: 'n1', title: 'büyük şehir');
      await search.indexNow();

      final hit = (await search.search(const SearchQuery(text: 'sehir')))
          .hits
          .single;

      expect(matched(hit.title), equals(['şehir']));
    });

    test('a match found through a folding is marked too', () async {
      await putNote(db, id: 'n1', title: 'Iğdır');
      await search.indexNow();

      final hit = (await search.search(const SearchQuery(text: 'ığdır')))
          .hits
          .single;

      expect(matched(hit.title), equals(['Iğdır']));
    });

    test(
      'private-use characters in the text are kept and mark nothing',
      () async {
        // What the marks used to be made of, before they were made in Dart:
        // a document holding them is stored as it is and matched on its
        // letters alone.
        await putNote(db, id: 'n1', title: 'foxes \uE000everywhere\uE001');
        await search.indexNow();

        final hit = (await search.search(const SearchQuery(text: 'foxes')))
            .hits
            .single;

        expect(matched(hit.title), equals(['foxes']));
        expect(hit.plainTitle, equals('foxes \uE000everywhere\uE001'));
      },
    );

    test('a snippet crops the content around the match', () async {
      final engine = engineFor(
        db,
        tables: [
          notesWithContent(
            db,
            content: (note) async =>
                '${'padding ' * 60}rhubarb${' padding' * 60}',
            dependsOnNodes: false,
          ),
        ],
      );
      await engine.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note');
      await engine.indexNow();

      final hit = (await engine.search(const SearchQuery(text: 'rhubarb')))
          .hits
          .single;

      expect(matched(hit.snippet), equals(['rhubarb']));
      expect(hit.plainSnippet, contains('…'));
      expect(hit.plainSnippet.length, lessThan(300));
      expect(
        hit.title,
        isNot(contains(predicate<SearchSegment>((s) => s.isMatch))),
      );
    });
  });

  group('queries an app asked to answer anyway', () {
    setUp(() async {
      search = engineFor(
        db,
        tables: [db.notes],
        // What a Chinese or Japanese app sets: two characters are a word.
        config: quiet.copyWith(
          foldings: {SearchFolding.turkish},
          minQueryLength: 1,
        ),
      );
      await search.start(userId: 'u1');
      await putNote(db, id: 'ab', title: 'ab', description: 'two letters');
      await putNote(db, id: 'cjk', title: '北京大学', description: 'a university');
      await putNote(db, id: 'long', title: 'ab meeting about foxes');
      await search.indexNow();
    });

    test('two Latin letters fall back to a LIKE', () async {
      final results = await search.search(const SearchQuery(text: 'ab'));

      expect(results.usedFallback, isTrue);
      expect(results.hits.map((hit) => hit.id), containsAll(['ab', 'long']));
      expect(
        results.hits.first.title.any((segment) => segment.isMatch),
        isTrue,
        reason: 'the fallback marks what it matched too',
      );
    });

    test('the fallback counts every match, not the page', () async {
      final results = await search.search(
        const SearchQuery(text: 'ab', limit: 1),
      );

      expect(results.groups.single.hits, hasLength(1));
      expect(results.groups.single.total, equals(2));
    });

    test('two CJK characters are a whole word, and still found', () async {
      final results = await search.search(const SearchQuery(text: '北京'));

      expect(results.usedFallback, isTrue);
      expect(results.hits.map((hit) => hit.id), equals(['cjk']));
    });

    test('several short words all have to be there', () async {
      expect(
        (await search.search(const SearchQuery(text: 'ab 北京'))).hits,
        isEmpty,
      );
      expect(
        (await search.search(const SearchQuery(text: '北京 学'))).hits
            .map((hit) => hit.id),
        equals(['cjk']),
      );
    });

    test('the wildcards of LIKE are what the user typed', () async {
      await putNote(db, id: 'percent', title: '5% off');
      await putNote(db, id: 'fifty', title: '50 off');
      await putNote(db, id: 'ab', title: 'ab');
      await search.indexNow();

      expect(
        (await search.search(const SearchQuery(text: '5%'))).hits
            .map((hit) => hit.id),
        equals(['percent']),
      );
      expect(
        (await search.search(const SearchQuery(text: 'a_'))).hits,
        isEmpty,
        reason: 'an underscore is an underscore, not any character',
      );
    });

    test('a short word next to a long one is simply left out', () async {
      final results = await search.search(const SearchQuery(text: 'ab foxes'));

      expect(results.usedFallback, isFalse);
      expect(results.hits.map((hit) => hit.id), equals(['long']));
    });

    test('nothing is too short when an app says so', () async {
      final results = await search.search(const SearchQuery(text: 'a'));

      expect(results.tooShort, isFalse);
      expect(results.usedFallback, isTrue);
    });
  });

  group('queries that are too short to run', () {
    late _Selects counter;
    late TestDatabase watched;

    setUp(() async {
      counter = _Selects();
      watched = TestDatabase(NativeDatabase.memory().interceptWith(counter));
      addTearDown(watched.close);
      search = engineFor(
        watched,
        tables: [watched.notes],
        config: quiet.copyWith(foldings: {SearchFolding.turkish}),
      );
      await search.start(userId: 'u1');
      await putNote(watched, id: 'cagri', title: 'Çağrı merkezi');
      await putNote(watched, id: 'camera', title: 'camera');
      await putNote(watched, id: 'tokyo', title: '東京タワー');
      await putNote(watched, id: 'ab', title: 'ab meeting');
      await search.indexNow();
      counter.reset();
    });

    test('one or two characters are not searched for at all', () async {
      for (final text in ['ça', 'ca', 'ab', '東京', 'a']) {
        final results = await search.search(SearchQuery(text: text));

        expect(results.tooShort, isTrue, reason: text);
        expect(results.groups, isEmpty, reason: text);
        expect(results.usedFallback, isFalse, reason: text);
      }
      expect(
        counter.statements,
        isEmpty,
        reason: 'nothing was worth asking the database',
      );
    });

    test('from the third character the index answers, and folds', () async {
      final withCedilla = await search.search(const SearchQuery(text: 'çağ'));
      final without = await search.search(const SearchQuery(text: 'cag'));

      expect(withCedilla.tooShort, isFalse);
      expect(withCedilla.hits.map((hit) => hit.id), equals(['cagri']));
      expect(
        without.hits.map((hit) => hit.id),
        equals(withCedilla.hits.map((hit) => hit.id)),
        reason: 'the tokenizer folds ç, so both spellings are one query',
      );
      expect(without.total, equals(withCedilla.total));
    });

    test('a short word next to a long one is simply left out', () async {
      final results = await search.search(
        const SearchQuery(text: 'ab meeting'),
      );

      expect(results.tooShort, isFalse);
      expect(results.hits.map((hit) => hit.id), equals(['ab']));
    });
  });

  group('rowsOf', () {
    test('reads one query per kind and leaves out what is gone', () async {
      final counter = _Selects();
      final watched = TestDatabase(
        NativeDatabase.memory().interceptWith(counter),
      );
      addTearDown(watched.close);
      final engine = engineFor(watched, tables: [watched.notes, watched.tags]);
      await engine.start(userId: 'u1');
      await putNote(watched, id: 'n1', title: 'a note about foxes');
      await putNote(watched, id: 'n2', title: 'another note, foxes');
      await putTag(watched, id: 't1', label: 'a tag about foxes');
      await engine.indexNow();
      final hits = (await engine.search(const SearchQuery(text: 'foxes'))).hits;
      // Gone behind the engine's back, so its document is still there.
      await watched.customStatement(
        'DROP TRIGGER "search_engine__project_notes__ad"',
      );
      await (watched.delete(
        watched.notes,
      )..where((t) => t.id.equals('n2'))).go();
      counter.reset();

      final rows = await engine.rowsOf<Object>(hits);

      expect(rows, hasLength(2));
      expect(
        rows.entries.map((entry) => entry.key.id),
        unorderedEquals(['n1', 't1']),
      );
      expect(rows[hits.firstWhere((hit) => hit.id == 'n1')], isA<Note>());
      expect(
        counter.statements.where((s) => s.contains('project_notes')),
        hasLength(1),
      );
      expect(counter.statements.where((s) => s.contains('tags')), hasLength(1));
    });

    test('rowOf answers one hit', () async {
      search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note about foxes');
      await search.indexNow();
      final hit = (await search.search(const SearchQuery(text: 'foxes')))
          .hits
          .single;

      expect((await search.rowOf<Note>(hit))?.id, equals('n1'));
    });
  });

  group('what a search costs before it reads anything', () {
    test('the query is expanded once, not once per kind', () async {
      var expansions = 0;
      search = engineFor(
        db,
        tables: allTables(db),
        config: quiet.copyWith(
          queryVariants: (term) {
            expansions++;
            return const [];
          },
        ),
      );
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'rhubarb pie');
      await search.indexNow();

      await search.search(const SearchQuery(text: 'rhubarb pie'));

      // One expansion per word of the query, whatever the number of kinds:
      // folding a word runs every configured folding and this hook, which
      // an app may have made expensive.
      expect(expansions, equals(2));
    });
  });

  group('who sees what', () {
    test(
      'shared documents belong to everybody, other users to nobody',
      () async {
        search = engineFor(db, tables: [db.notes, db.tags]);
        await search.start(userId: 'u1');
        await putNote(db, id: 'mine', title: 'a note about foxes');
        await putTag(db, id: 'shared', label: 'a tag about foxes');
        await search.indexNow();
        await putNote(db, id: 'theirs', userId: 'u2', title: 'their foxes');
        await search.start(userId: 'u2');
        await search.indexNow();

        final theirs = await search.search(const SearchQuery(text: 'foxes'));
        expect(
          theirs.hits.map((hit) => hit.id),
          unorderedEquals(['theirs', 'shared']),
        );

        await search.start(userId: 'u1');
        final mine = await search.search(const SearchQuery(text: 'foxes'));
        expect(
          mine.hits.map((hit) => hit.id),
          unorderedEquals(['mine', 'shared']),
        );
      },
    );

    test('searching without a user says which call is missing; a stream '
        'waits for one', () async {
      search = engineFor(db, tables: [db.notes]);

      expect(
        () => search.search(const SearchQuery(text: 'foxes')),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('start(userId'),
          ),
        ),
      );
      // They follow whoever signs in; see streaming_test.dart.
      expect(() => search.watch(const SearchQuery(text: 'x')), returnsNormally);
      expect(() => search.results(const Stream.empty()), returnsNormally);
    });
  });

  group('what a user types is text, not syntax', () {
    setUp(() async {
      search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'quotes "and" stars * and colons:');
      await putNote(db, id: 'n2', title: 'NEAR the AND of it');
      await search.indexNow();
    });

    for (final query in [
      '"and"',
      'stars *',
      'colons:',
      'AND',
      'NEAR(',
      '"',
      'x OR y',
    ]) {
      test('«$query» is searched for, not interpreted', () async {
        await expectLater(
          search.search(SearchQuery(text: query)),
          completion(isA<SearchResults>()),
        );
      });
    }

    test('a query of nothing but punctuation finds nothing', () async {
      final results = await search.search(const SearchQuery(text: '... !!!'));

      expect(results.hits, isEmpty);
      expect(results.isEmpty, isTrue);
    });
  });
}
