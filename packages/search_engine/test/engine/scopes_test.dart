// Scopes: a search narrowed to several of them, and the list of them an app
// builds its chips from.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/internal/fts_index.dart';
import 'package:search_engine/src/internal/fts_query.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/internal/sql_statement.dart';
import 'package:test/test.dart';

import '../support/cost.dart';
import '../support/harness.dart';
import '../support/hook_transport.dart';
import '../support/test_database.dart';

/// Short enough for a test to wait out, long enough to be a throttle.
const Duration _throttle = Duration(milliseconds: 20);

/// Counts the reads of a kind's scopes that have come back — so a test
/// knows the list was read again, and can then say what was emitted.
class _ScopeReads extends QueryInterceptor {
  int count = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(executor, statement, args);
    if (statement.contains('WITH RECURSIVE found')) count++;
    return rows;
  }
}

void main() {
  late TestDatabase db;
  late SearchEngine<TestDatabase> search;

  setUp(() {
    db = openDatabase();
  });

  group('a search narrowed to scopes', () {
    setUp(() async {
      search = engineFor(db, tables: [db.notes, db.tags]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'p1a', title: 'foxes in p1', projectId: 'p1');
      await putNote(db, id: 'p1b', title: 'more foxes in p1', projectId: 'p1');
      await putNote(db, id: 'p2', title: 'foxes in p2', projectId: 'p2');
      await putNote(db, id: 'p3', title: 'foxes in p3', projectId: 'p3');
      await putNote(db, id: 'none', title: 'foxes in no project');
      await putTag(db, id: 't1', label: 'a tag about foxes');
      await search.indexNow();
    });

    Future<List<String>> ids(SearchQuery query) async => [
      for (final hit in (await search.search(query)).hits) hit.id,
    ];

    test('two scopes find the rows of both, and nothing else', () async {
      final results = await search.search(
        const SearchQuery(text: 'foxes', scopes: {'p1', 'p2'}),
      );

      expect(
        results.hits.map((hit) => hit.id),
        unorderedEquals(['p1a', 'p1b', 'p2']),
      );
      expect(results.hits.map((hit) => hit.scope).toSet(), {'p1', 'p2'});
      expect(results.totalsByKind, {'notes': 3});
    });

    test(
      'the total counts the matches of every scope, on every page',
      () async {
        const first = SearchQuery(
          text: 'foxes',
          kinds: {'notes'},
          scopes: {'p1', 'p2'},
          limit: 1,
        );
        final pages = [
          for (final query in [
            first,
            first.nextPage(),
            first.nextPage().nextPage(),
          ])
            (await search.search(query)).groups.single,
        ];

        expect([for (final page in pages) page.total], [3, 3, 3]);
        expect(
          {for (final page in pages) ...page.hits.map((hit) => hit.id)},
          {'p1a', 'p1b', 'p2'},
          reason: 'the pages hold exactly what the total counts',
        );
      },
    );

    test('scope and scopes narrow together', () async {
      expect(
        await ids(
          const SearchQuery(text: 'foxes', scope: 'p3', scopes: {'p2'}),
        ),
        unorderedEquals(['p2', 'p3']),
      );
    });

    test('no scopes, or an empty set of them, narrow nothing', () async {
      const everything = ['p1a', 'p1b', 'p2', 'p3', 'none', 't1'];

      expect(
        await ids(const SearchQuery(text: 'foxes')),
        unorderedEquals(everything),
      );
      expect(
        await ids(const SearchQuery(text: 'foxes', scopes: {})),
        unorderedEquals(everything),
      );
    });

    test('a kind without a scope column has nothing in any scope', () async {
      expect(await ids(const SearchQuery(text: 'foxes', kinds: {'tags'})), [
        't1',
      ]);
      expect(
        await ids(
          const SearchQuery(text: 'foxes', kinds: {'tags'}, scopes: {'p1'}),
        ),
        isEmpty,
      );
    });

    test('results() narrows to the scopes it was given', () async {
      final first = await search
          .results(Stream.value('foxes'), scopes: {'p2', 'p3'})
          .first;

      expect(first.hits.map((hit) => hit.id), unorderedEquals(['p2', 'p3']));
      expect(first.query.scopes, {'p2', 'p3'});
    });
  });

  test('the fallback narrows to scopes as well', () async {
    search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(minQueryLength: 1),
    );
    await search.start(userId: 'u1');
    for (final project in ['p1', 'p2', 'p3']) {
      await putNote(db, id: 'ab-$project', title: 'ab', projectId: project);
    }
    await search.indexNow();

    final results = await search.search(
      const SearchQuery(text: 'ab', scopes: {'p1', 'p3'}),
    );

    expect(results.usedFallback, isTrue);
    expect(
      results.hits.map((hit) => hit.id),
      unorderedEquals(['ab-p1', 'ab-p3']),
    );
    expect(results.groups.single.total, 2);
  });

  group('a query with scopes', () {
    test('is equal to the same query whatever order its scopes came in', () {
      expect(
        const SearchQuery(text: 'x', scopes: {'a', 'b'}),
        equals(const SearchQuery(text: 'x', scopes: {'b', 'a'})),
      );
      expect(
        const SearchQuery(text: 'x', scopes: {'a', 'b'}).hashCode,
        const SearchQuery(text: 'x', scopes: {'b', 'a'}).hashCode,
      );
      expect(
        const SearchQuery(text: 'x', scopes: {'a'}),
        isNot(equals(const SearchQuery(text: 'x', scopes: {'a', 'b'}))),
      );
    });

    test('keeps them on the next page', () {
      expect(
        const SearchQuery(text: 'x', scope: 'a', scopes: {'b'}).nextPage(),
        const SearchQuery(text: 'x', scope: 'a', scopes: {'b'}, offset: 20),
      );
    });

    test('is narrowed to scope and scopes together', () {
      expect(
        const SearchQuery(
          text: 'x',
          scope: 'a',
          scopes: {'b', 'a'},
        ).scopeFilter,
        {'a', 'b'},
      );
      expect(const SearchQuery(text: 'x').scopeFilter, isEmpty);
    });
  });

  group('the plan of a page narrowed to scopes', () {
    /// The page of "kalem" over [scopes], as the transport builds it for
    /// u1's table and the shared one.
    Statement pageOver(Set<String> scopes) => FtsQuery(
      query: SearchQuery(text: 'kalem', scopes: scopes),
      userId: 'u1',
      kind: 'notes',
      branches: [
        for (final owner in ['u1', ''])
          (
            table: FtsIndex.tableOf('notes', owner, 0),
            generation: 0,
            scope: owner,
          ),
      ],
      terms: searchableTerms(const QueryFolding(), 'kalem'),
      config: const SearchConfig(),
    ).page();

    test('several scopes are one IN, and one scope keeps its =', () {
      expect(pageOver({'a', 'b'}).sql, contains('l.scope IN (?, ?)'));
      expect(pageOver({'a'}).sql, contains('l.scope = ?'));
      expect(pageOver({'a'}).sql, isNot(contains(' IN (')));
    });

    test('the lookup rows of a two-scope page are found by rowid, for the '
        'page and for its total, and search_lookup is never scanned', () async {
      await fillIndex(db, rows: 1000);
      await fillIndex(db, rows: 1000, userId: '');

      final steps = await planOf(db, pageOver({'a', 'b'}));
      final lookups = [
        for (final step in steps)
          if (RegExp(r'^(SCAN|SEARCH) (l|search_lookup)\b').hasMatch(step))
            step,
      ];

      expect(lookups, [
        'SEARCH l USING INTEGER PRIMARY KEY (rowid=?)',
        'SEARCH l USING INTEGER PRIMARY KEY (rowid=?)',
      ], reason: steps.join('\n'));
    });
  });

  group('the scopes of a kind', () {
    test(
      'are the scopes its indexed documents are in, sorted, each once',
      () async {
        search = engineFor(db, tables: [db.notes]);
        await search.start(userId: 'u1');
        await putNote(db, id: 'n1', title: 'one', projectId: 'p2');
        await putNote(db, id: 'n2', title: 'two', projectId: 'p1');
        await putNote(db, id: 'n3', title: 'three', projectId: 'p1');
        await putNote(db, id: 'n4', title: 'four', projectId: 'p3');
        await putNote(db, id: 'n5', title: 'five, in no project');
        expect(
          await search.scopesOf('notes'),
          isEmpty,
          reason: 'a queued row is not in the index yet',
        );

        await search.indexNow();

        expect(await search.scopesOf('notes'), ['p1', 'p2', 'p3']);
      },
    );

    test('a kind without a scope column has none', () async {
      search = engineFor(db, tables: [db.notes, db.tags]);
      await search.start(userId: 'u1');
      await putTag(db, id: 't1', label: 'a tag');
      await search.indexNow();

      expect(await search.scopesOf('tags'), isEmpty);
    });

    test("are those of the user's own documents and of the shared ones, "
        "never another user's", () async {
      search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u2');
      await putNote(db, id: 'mine', title: 'mine', projectId: 'p-mine');
      // A row without an owner is everybody's: its trigger queues it as
      // shared, and whoever is signed in indexes it.
      await putNote(
        db,
        id: 'shared',
        userId: '',
        title: 'shared',
        projectId: 'p-shared',
      );
      await putNote(
        db,
        id: 'theirs',
        userId: 'u2',
        title: 'theirs',
        projectId: 'p-theirs',
      );
      await search.indexNow();
      await search.start(userId: 'u1');
      await search.indexNow();

      expect(await search.scopesOf('notes'), ['p-mine', 'p-shared']);

      await search.start(userId: 'u2');
      expect(await search.scopesOf('notes'), ['p-shared', 'p-theirs']);
    });

    test(
      "a rebuild's half-written generation is not listed until the swap",
      () async {
        late final SearchEngine<TestDatabase> engine;
        var paused = false;
        engine = engineFor(
          db,
          tables: [db.notes],
          config: quiet.copyWith(batchSize: 10),
          transport: HookTransport(
            DriftFtsSearchTransport(db),
            // One batch into the rebuild, stop: the pass ends at the next
            // batch boundary, with the new generation written in part.
            afterUpsertText: (document) async {
              if (!paused &&
                  engine.transport.isRebuilding('notes', userId: 'u1')) {
                paused = true;
                engine.pause();
              }
            },
          ),
        );
        await engine.start(userId: 'u1');
        for (var i = 0; i < 30; i++) {
          await putNote(db, id: 'n$i', title: 'note $i', projectId: 'before');
        }
        await engine.indexNow();
        // Every row moves on, and the rebuild writes them into the next
        // generation.
        for (var i = 0; i < 30; i++) {
          await putNote(db, id: 'n$i', title: 'note $i', projectId: 'after');
        }

        await engine.rebuild(kinds: const {'notes'});

        expect(engine.transport.isRebuilding('notes', userId: 'u1'), isTrue);
        expect(
          await engine.scopesOf('notes'),
          equals(['before']),
          reason: 'what a search can find until the swap',
        );

        engine.resume();
        await engine.indexNow();

        expect(engine.transport.isRebuilding('notes', userId: 'u1'), isFalse);
        expect(await engine.scopesOf('notes'), ['after']);
      },
    );

    test('need a user — the stream waits for one — and a kind the engine '
        'indexes', () async {
      search = engineFor(db, tables: [db.notes]);

      expect(
        () => search.scopesOf('notes'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('scopesOf()'),
          ),
        ),
      );
      expect(() => search.watchScopesOf('notes'), returnsNormally);

      await search.start(userId: 'u1');

      expect(
        () => search.scopesOf('note'),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('it indexes notes'),
          ),
        ),
      );
      expect(() => search.watchScopesOf('note'), throwsArgumentError);
    });
  });

  group('watching the scopes of a kind', () {
    late _ScopeReads reads;

    setUp(() async {
      reads = _ScopeReads();
      db = TestDatabase(NativeDatabase.memory().interceptWith(reads));
      addTearDown(db.close);
      search = engineFor(
        db,
        tables: [db.notes, db.tags],
        config: quiet.copyWith(watchThrottle: _throttle),
      );
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'one', projectId: 'p1');
      await search.indexNow();
    });

    /// Everything the stream said, newest last — once it has said the
    /// first thing.
    Future<List<List<String>>> watch() async {
      final lists = <List<String>>[];
      final subscription = search.watchScopesOf('notes').listen(lists.add);
      addTearDown(subscription.cancel);
      await eventually(() async => lists.isNotEmpty);
      return lists;
    }

    test('starts with the scopes as they are', () async {
      expect(await watch(), [
        ['p1'],
      ]);
    });

    test('a batch that adds a scope brings the new list', () async {
      final lists = await watch();

      await putNote(db, id: 'n2', title: 'two', projectId: 'p2');
      await search.indexNow();

      await eventually(
        () async => lists.length == 2,
        reason: 'the batch announced search_lookup',
      );
      expect(lists, [
        ['p1'],
        ['p1', 'p2'],
      ]);
    });

    test('follows the signed-in user, and lists nothing while nobody '
        'is', () async {
      final lists = await watch();
      await putNote(db, id: 'n2', userId: 'u2', title: 'two', projectId: 'p2');

      await search.start(userId: 'u2');
      await search.indexNow();
      await eventually(
        () async => lists.last.contains('p2'),
        reason: "the list is u2's now",
      );
      expect(lists.skip(1), everyElement(isNot(contains('p1'))));

      await search.stop();
      await eventually(
        () async => lists.last.isEmpty,
        reason: 'nobody is signed in',
      );
    });

    test('a batch of another kind is read, and says nothing', () async {
      final lists = await watch();
      final before = reads.count;

      await putTag(db, id: 't1', label: 'a tag');
      await search.indexNow();
      await eventually(
        () async => reads.count > before,
        reason: 'every batch announces search_lookup, whatever its kind',
      );
      await pumpEventQueue();

      expect(lists, [
        ['p1'],
      ], reason: 'the same list is not emitted twice');
    });
  });
}
