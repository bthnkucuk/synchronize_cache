import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/models/search_document.dart';
import 'package:search_engine/src/models/search_write.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/hook_transport.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

String? _poisonTitle(Article row) => row.id == 'poison'
    ? throw StateError('cannot read this one')
    : row.headline;

/// Counts the FTS5 commands that reached SQLite.
class _Commands extends QueryInterceptor {
  final List<String> statements = [];

  List<String> of(String command) => [
    for (final statement in statements)
      if (statement.contains("'$command'")) statement,
  ];

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    statements.add(statement);
    return super.runCustom(executor, statement, args);
  }
}

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  group('keeping the index in shape', () {
    late _Commands commands;
    late TestDatabase watched;

    setUp(() {
      commands = _Commands();
      watched = TestDatabase(NativeDatabase.memory().interceptWith(commands));
      addTearDown(watched.close);
    });

    test('a table a pass left in pieces is merged afterwards, in bounded '
        'steps', () async {
      final search = engineFor(
        watched,
        tables: [watched.notes],
        // Any table in more than one piece counts as fragmented here.
        config: quiet.copyWith(maxSegments: 1, batchSize: 4),
      );
      await search.start(userId: 'u1');
      for (var i = 0; i < 12; i++) {
        await putNote(watched, id: 'n$i', title: 'note number $i');
      }

      await search.indexNow();

      expect(
        commands.of('merge'),
        isNotEmpty,
        reason: 'the table the pass wrote in three batches is tidied',
      );
      expect(
        commands.of('merge'),
        hasLength(lessThanOrEqualTo(64)),
        reason: 'bounded: steps until one changes nothing, never optimize',
      );
      expect(commands.of('optimize'), isEmpty);
    });

    test('a table in shape is left alone', () async {
      final search = engineFor(watched, tables: [watched.notes]);
      await search.start(userId: 'u1');
      await putNote(watched, id: 'n1', title: 'one note');

      await search.indexNow();

      expect(commands.of('merge'), isEmpty);
    });

    test('optimize is there for an app that wants it', () async {
      final search = engineFor(watched, tables: [watched.notes]);
      await search.start(userId: 'u1');
      // A table exists once a document was written into it; before that
      // there is nothing to optimize.
      await putNote(watched, id: 'n1', title: 'one note');
      await search.indexNow();

      await search.optimize();

      expect(commands.of('optimize'), hasLength(1));
    });

    test('verify rebuilds the kinds SQLite cannot read', () async {
      final search = engineFor(watched, tables: [watched.notes]);
      await search.start(userId: 'u1');
      await putNote(watched, id: 'n1', title: 'a note about foxes');
      await search.indexNow();

      expect(await search.verify(), isEmpty);

      // What corruption looks like from the outside: the shadow table that
      // holds the postings is emptied behind SQLite's back.
      await watched.customStatement(
        'DELETE FROM global_search__notes__u7531__g0_data',
      );

      final broken = await search.verify();

      expect(broken, equals({'notes'}));
      await search.indexNow();
      expect(
        await hits(search, 'foxes'),
        equals(['n1']),
        reason: 'a damaged kind is built again',
      );
    });
  });

  group('a kind whose table is damaged', () {
    /// An engine over notes and tags, both indexed, and then the notes
    /// table damaged the way `verify` sees it.
    Future<SearchEngine<TestDatabase>> damaged({
      SearchConfig config = quiet,
    }) async {
      final search = engineFor(db, tables: [db.notes, db.tags], config: config);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note about foxes');
      await putTag(db, id: 't1', label: 'a tag about foxes');
      await search.indexNow();
      await db.customStatement(
        'DELETE FROM global_search__notes__u7531__g0_data',
      );
      return search;
    }

    test('is left out of a search of every kind, named, and reported '
        'once', () async {
      final search = await damaged();
      final events = recordEvents(search);

      final first = await search.search(const SearchQuery(text: 'foxes'));
      final watched = await search
          .watch(const SearchQuery(text: 'foxes'))
          .first;
      await pumpEventQueue();

      for (final results in [first, watched]) {
        expect(
          results.hits.map((hit) => hit.id),
          equals(['t1']),
          reason: 'every other kind still answers',
        );
        expect(results.failedKinds.keys, equals(['notes']));
      }
      final reported = events.whereType<IndexingErrorEvent>().toList();
      expect(reported, hasLength(1), reason: 'once, not once per search');
      expect(reported.single.kind, equals('notes'));
      expect('${reported.single.error}', contains('malformed'));
    });

    test('is built again by the next pass, without verify()', () async {
      final search = await damaged();
      final events = recordEvents(search);
      await search.search(const SearchQuery(text: 'foxes'));

      await search.indexNow();

      final results = await search.search(const SearchQuery(text: 'foxes'));
      expect(results.failedKinds, isEmpty);
      expect(results.hits.map((hit) => hit.id), unorderedEquals(['n1', 't1']));
      await pumpEventQueue();
      expect(
        events.whereType<RebuildStarted>().single.kinds,
        equals({'notes'}),
      );
    });

    test('wakes that pass up itself', () async {
      final search = await damaged(
        config: quiet.copyWith(indexDebounce: const Duration(milliseconds: 5)),
      );

      await search.search(const SearchQuery(text: 'foxes'));

      await eventually(
        () async =>
            (await search.search(const SearchQuery(text: 'foxes')))
                .failedKinds
                .isEmpty,
        reason: 'nobody called indexNow() or verify()',
      );
      expect(await hits(search, 'note about'), equals(['n1']));
    });

    test('anything else still fails the search', () async {
      final search = await damaged();
      await db.customStatement('DROP TABLE search_lookup');

      await expectLater(
        search.search(const SearchQuery(text: 'foxes', kinds: {'tags'})),
        throwsA(
          predicate<Object>((error) => '$error'.contains('no such table')),
        ),
        reason: 'a table that is gone is no damage the engine can repair',
      );
    });
  });

  group('stuck documents', () {
    late SearchEngine<TestDatabase> search;

    setUp(() async {
      search = engineFor(
        db,
        tables: [
          db.notes,
          articlesOf(db, title: _poisonTitle),
        ],
      );
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note that indexes fine');
      await putArticle(db, id: 'poison', headline: 'unreadable');
      for (var attempt = 0; attempt < quiet.maxTryCount; attempt++) {
        await search.indexNow();
      }
    });

    test('are listed with what went wrong', () async {
      final stuck = await search.getStuckDocuments();

      expect(stuck, hasLength(1));
      expect(stuck.single.kind, equals('article'));
      expect(stuck.single.id, equals('poison'));
      expect(stuck.single.userId, equals('u1'));
      expect(stuck.single.tryCount, equals(quiet.maxTryCount));
      expect(stuck.single.lastError, contains('cannot read this one'));
      expect(stuck.single.lastTriedAt, isNotNull);
    });

    test('can be asked for by kind', () async {
      expect(await search.getStuckDocuments(kinds: const {'notes'}), isEmpty);
      expect(
        await search.getStuckDocuments(kinds: const {'article'}),
        hasLength(1),
      );
    });

    test('belong to the user that is signed in', () async {
      await search.start(userId: 'u2');

      expect(await search.getStuckDocuments(), isEmpty);
    });

    test('retry gives them a new budget, due now', () async {
      await search.retryStuckDocuments();

      expect(await search.getStuckDocuments(), isEmpty);
      final stats = await search.indexNow();
      expect(stats.failed, equals(1), reason: 'it was tried again');
      expect((await search.getStuckDocuments()), hasLength(0));
      expect((await queued(db)).single.tryCount, equals(1));
    });

    test('drop forgets them and leaves the index as it is', () async {
      // The article never made it into the index, but the note did.
      expect(await hits(search, 'indexes fine'), equals(['n1']));

      await search.dropStuckDocuments();

      expect(await search.getStuckDocuments(), isEmpty);
      expect(await queued(db), isEmpty);
      expect(await hits(search, 'indexes fine'), equals(['n1']));
    });

    test('drop can be asked for by kind', () async {
      await search.dropStuckDocuments(kinds: const {'notes'});
      expect(await search.getStuckDocuments(), hasLength(1));

      await search.dropStuckDocuments(kinds: const {'article'});
      expect(await search.getStuckDocuments(), isEmpty);
    });

    test('are refused while nobody is signed in', () async {
      await search.stop();

      expect(search.getStuckDocuments, throwsStateError);
    });
  });

  group('rebuild', () {
    late SearchEngine<TestDatabase> search;

    setUp(() async {
      search = engineFor(db, tables: [db.notes, db.tags]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note about foxes');
      await putTag(db, id: 't1', label: 'a tag about foxes');
      await search.indexNow();
    });

    test('brings back a document that was removed by hand', () async {
      await search.transport.writeAll(const [
        SearchDelete(originalId: 'n1', kind: 'notes', userId: 'u1'),
      ]);
      expect(await hits(search, 'note about'), isEmpty);

      final stats = await search.rebuild(kinds: const {'notes'});

      expect(stats.indexed, equals(1));
      expect(await hits(search, 'note about'), equals(['n1']));
    });

    test('removes what is in the index without a row behind it', () async {
      await search.transport.writeAll(const [
        SearchUpsert(
          SearchDocument(
            originalId: 'ghost',
            userId: 'u1',
            kind: 'notes',
            title: 'a ghost about foxes',
            description: '',
            content: '',
          ),
          keepContent: false,
        ),
      ]);
      expect(await hits(search, 'ghost'), equals(['ghost']));

      await search.rebuild(kinds: const {'notes'});

      expect(await hits(search, 'ghost'), isEmpty);
      expect(await hits(search, 'foxes'), unorderedEquals(['n1', 't1']));
    });

    test('leaves the kinds it was not asked about alone', () async {
      await search.transport.writeAll(const [
        SearchDelete(originalId: 't1', kind: 'tags', userId: ''),
      ]);

      await search.rebuild(kinds: const {'notes'});

      expect(
        await hits(search, 'foxes'),
        equals(['n1']),
        reason: 'tags were not rebuilt, so the tag is still missing',
      );

      await search.rebuild();
      expect(await hits(search, 'foxes'), unorderedEquals(['n1', 't1']));
    });
  });

  group('clear', () {
    test('removes exactly that user, and detaches from them', () async {
      final search = engineFor(db, tables: [db.notes, db.tags]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', userId: 'u1', title: 'a note about foxes');
      await putTag(db, id: 't1', label: 'a tag about foxes');
      await search.indexNow();
      await search.start(userId: 'u2');
      await putNote(db, id: 'n2', userId: 'u2', title: 'another note, foxes');
      await search.indexNow();
      await search.start(userId: 'u1');

      await search.clear(userId: 'u1');

      expect(search.userId, isNull, reason: 'it was attached to that user');
      expect(await hits(search, 'foxes', userId: 'u1'), equals(['t1']));
      expect(
        await hits(search, 'foxes', userId: 'u2'),
        unorderedEquals(['n2', 't1']),
        reason: 'the other user and the shared tag are untouched',
      );
      final states = await db.select(db.searchState).get();
      expect(states.map((state) => state.userId), isNot(contains('u1')));
      expect((await queued(db)).where((row) => row.userId == 'u1'), isEmpty);
    });

    test('works while the engine is stopped', () async {
      final search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note about foxes');
      await search.indexNow();
      await search.stop();

      await search.clear(userId: 'u1');

      expect(await hits(search, 'foxes', userId: 'u1'), isEmpty);
    });

    test('works on an engine that was never started', () async {
      final first = engineFor(db, tables: [db.notes]);
      await first.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note about foxes');
      await first.indexNow();
      first.dispose();

      // The sign-out path of an app that builds its engine and clears
      // before it ever starts one.
      final second = engineFor(db, tables: [db.notes]);
      await second.clear(userId: 'u1');

      expect(await db.select(db.searchLookup).get(), isEmpty);
      expect(await queued(db), isEmpty);
      expect(await db.select(db.searchState).get(), isEmpty);
    });

    test('a user that starts again is indexed from scratch', () async {
      final search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note about foxes');
      await search.indexNow();

      await search.clear(userId: 'u1');
      await search.start(userId: 'u1');
      await search.indexNow();

      expect(await hits(search, 'foxes'), equals(['n1']));
    });

    test('clearing another user leaves an active rebuild untouched', () async {
      late final SearchEngine<TestDatabase> search;
      search = engineFor(
        db,
        tables: [db.notes],
        config: quiet.copyWith(batchSize: 2),
        transport: HookTransport(
          DriftFtsSearchTransport(db),
          afterUpsertText: (_) async {
            if (search.transport.isRebuilding('notes', userId: 'u1') &&
                !search.isPaused) {
              search.pause();
            }
          },
        ),
      );

      await search.start(userId: 'u2');
      await putNote(db, id: 'u2-1', userId: 'u2', title: 'u2 note');
      await search.indexNow();

      await search.start(userId: 'u1');
      for (var i = 0; i < 6; i++) {
        await putNote(db, id: 'n$i', userId: 'u1', title: 'u1 note $i');
      }
      await search.indexNow();

      await search.rebuild(kinds: const {'notes'});
      expect(search.transport.isRebuilding('notes', userId: 'u1'), isTrue);

      await search.clear(userId: 'u2');

      expect(search.transport.isRebuilding('notes', userId: 'u1'), isTrue);
      final indexRow =
          await (db.select(db.searchIndex)
                ..where((t) => t.kind.equals('notes') & t.userId.equals('u1')))
              .getSingle();
      expect(indexRow.buildingGeneration, equals(1));
    });

    test('clearing a user whose index was rebuilt by another engine drops all '
        'generations', () async {
      final first = engineFor(db, tables: [db.notes]);
      await first.start(userId: 'u1');
      await putNote(db, id: 'n1', userId: 'u1', title: 'first generation');
      await first.indexNow();

      // Another engine rebuilds u1 from g0 to g1 while `first` still caches g0.
      final second = engineFor(db, tables: [db.notes]);
      await second.start(userId: 'u1');
      await second.rebuild(kinds: const {'notes'});
      expect(
        await documentTables(db),
        equals(['global_search__notes__u7531__g1']),
      );
      second.dispose();

      await first.clear(userId: 'u1');

      expect(await documentTables(db), isEmpty);
      expect(await db.select(db.searchIndex).get(), isEmpty);
      expect(await db.select(db.searchLookup).get(), isEmpty);
    });
  });
}
