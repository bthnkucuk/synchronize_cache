// A rebuild must never be visible as an empty index: the new documents are
// written into the next generation of the kind's table while the live one
// keeps answering, and the two are swapped in one transaction.
import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/internal/fts_tables.dart';
import 'package:search_engine/src/tables/search_index.drift.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/hook_transport.dart';
import '../support/test_database.dart';

/// Runs [onIndexRead] the moment a statement has read `search_index` — the
/// window between a search resolving the generation it will read and running
/// the statements that read it.
class _AfterGenerationRead extends QueryInterceptor {
  void Function()? onIndexRead;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(executor, statement, args);
    if (statement.contains('search_index')) {
      final hook = onIndexRead;
      onIndexRead = null;
      hook?.call();
    }
    return rows;
  }
}

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  /// The generation [kind] answers from for [userId] — `''` for a kind
  /// without a user column, whose documents are everybody's.
  Future<int> liveGeneration(String kind, {String userId = 'u1'}) async {
    final row = await (db.select(
      db.searchIndex,
    )..where((t) => t.kind.equals(kind) & t.userId.equals(userId))).getSingle();
    return row.liveGeneration;
  }

  test('a kind keeps answering with the old documents until the new ones '
      'are complete', () async {
    late final SearchEngine<TestDatabase> search;
    final seenDuringRebuild = <String>[];
    search = engineFor(
      db,
      tables: [db.notes, db.tags],
      // Every document of the rebuild is written while the search below
      // looks at what the index answers.
      transport: HookTransport(
        DriftFtsSearchTransport(db),
        onUpsertText: (document) async {
          if (!search.transport.isRebuilding('notes', userId: 'u1')) return;
          seenDuringRebuild.addAll(await hits(search, 'first version'));
        },
      ),
    );
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'the first version');
    await putTag(db, id: 't1', label: 'a tag of the first version');
    await search.indexNow();
    expect(await hits(search, 'first version'), unorderedEquals(['n1', 't1']));

    // The row changes, and only then is the kind rebuilt.
    await putNote(db, id: 'n1', title: 'the second version');
    await search.rebuild(kinds: const {'notes'});

    expect(
      seenDuringRebuild,
      contains('n1'),
      reason: 'the old document answered while the new one was written',
    );
    expect(await hits(search, 'second version'), equals(['n1']));
    expect(await hits(search, 'first version'), equals(['t1']));
    expect(await liveGeneration('notes'), equals(1));
    expect(
      await liveGeneration('tags', userId: ''),
      isZero,
      reason: 'the other kind was not touched',
    );
    expect(
      await documentTables(db),
      unorderedEquals(<String>[
        'global_search__notes__u7531__g1',
        'global_search__tags__shared__g0',
      ]),
      reason: 'the old generation is gone',
    );
  });

  /// How many lookup rows one generation of [kind] holds.
  Future<int> lookupRows(String kind, {required int generation}) async =>
      (await (db.select(db.searchLookup)..where(
                (t) => t.kind.equals(kind) & t.generation.equals(generation),
              ))
              .get())
          .length;

  test('a rebuild does not take the live documents out of the index one by '
      'one', () async {
    late final SearchEngine<TestDatabase> search;
    final liveDuringRebuild = <int>[];
    search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(batchSize: 10),
      transport: HookTransport(
        DriftFtsSearchTransport(db),
        // After the write — which is the moment a document of the new
        // generation used to replace the lookup row of the live one.
        afterUpsertText: (document) async {
          if (!search.transport.isRebuilding('notes', userId: 'u1')) return;
          liveDuringRebuild.add((await hits(search, 'marker')).length);
        },
      ),
    );
    await search.start(userId: 'u1');
    for (var i = 0; i < 60; i++) {
      await putNote(db, id: 'n$i', title: 'marker note $i');
    }
    await search.indexNow();
    expect((await hits(search, 'marker')).length, equals(60));

    await search.rebuild(kinds: const {'notes'});

    expect(liveDuringRebuild, hasLength(60), reason: 'looked at every write');
    expect(
      liveDuringRebuild.toSet(),
      equals({60}),
      reason: 'every search during the rebuild saw the whole live index',
    );
    expect((await hits(search, 'marker')).length, equals(60));
  });

  test(
    'the documents of a half-written rebuild are not counted twice',
    () async {
      late final SearchEngine<TestDatabase> search;
      search = engineFor(
        db,
        tables: [db.notes],
        config: quiet.copyWith(batchSize: 10),
        transport: HookTransport(
          DriftFtsSearchTransport(db),
          // One batch into the rebuild, stop: the pass ends at the next batch
          // boundary, so the new generation is filled but never swapped.
          afterUpsertText: (document) async {
            if (search.transport.isRebuilding('notes', userId: 'u1') &&
                !search.isPaused) {
              search.pause();
            }
          },
        ),
      );
      await search.start(userId: 'u1');
      for (var i = 0; i < 60; i++) {
        await putNote(db, id: 'n$i', title: 'marker note $i');
      }
      await search.indexNow();

      await search.rebuild(kinds: const {'notes'});

      expect(
        await lookupRows('notes', generation: 1),
        equals(10),
        reason: 'one batch of the new generation is written',
      );
      expect(search.transport.isRebuilding('notes', userId: 'u1'), isTrue);
      expect((await hits(search, 'marker')).length, equals(60));
      expect(
        (await search.watchIndexState().first).documents,
        equals(60),
        reason: 'a status line counts the documents that can be found',
      );
    },
  );

  test('a document that cannot be written does not hold the swap up', () async {
    final search = engineFor(
      db,
      tables: [db.notes],
      transport: HookTransport(
        DriftFtsSearchTransport(db),
        onUpsertText: (document) async {
          if (document.originalId == 'n2') {
            throw StateError('this row will never be indexed');
          }
        },
      ),
    );
    final events = recordEvents(search);
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'a note about foxes');
    await putNote(db, id: 'n2', title: 'the poison note about foxes');
    await putNote(db, id: 'n3', title: 'another note about foxes');
    await search.indexNow();
    expect(await hits(search, 'foxes'), unorderedEquals(['n1', 'n3']));
    events.clear();

    await search.rebuild(kinds: const {'notes'});

    expect(
      search.transport.isRebuilding('notes', userId: 'u1'),
      isFalse,
      reason: 'the swap did not wait for the row that cannot be written',
    );
    expect(await liveGeneration('notes'), equals(1));
    expect(await hits(search, 'foxes'), unorderedEquals(['n1', 'n3']));
    expect(
      events.whereType<DocumentFailedEvent>().map((event) => event.id),
      equals(['n2']),
      reason: 'and it is reported like any other failure',
    );
    expect(
      (await queued(db)).single.entityId,
      equals('n2'),
      reason: 'it stays queued, to be retried into the new live generation',
    );
  });

  test('a swap between resolving a generation and reading it', () async {
    final interceptor = _AfterGenerationRead();
    final watched = TestDatabase(
      NativeDatabase.memory().interceptWith(interceptor),
    );
    addTearDown(watched.close);
    late final SearchEngine<TestDatabase> search;
    search = engineFor(
      watched,
      tables: [watched.notes],
      config: quiet.copyWith(batchSize: 10),
      transport: HookTransport(
        DriftFtsSearchTransport(watched),
        // Stop the rebuild with its new generation written but not swapped.
        afterUpsertText: (document) async {
          if (search.transport.isRebuilding('notes', userId: 'u1') &&
              !search.isPaused) {
            search.pause();
          }
        },
      ),
    );
    await search.start(userId: 'u1');
    for (var i = 0; i < 20; i++) {
      await putNote(watched, id: 'n$i', title: 'marker note $i');
    }
    await search.indexNow();
    await search.rebuild(kinds: const {'notes'});
    expect(search.transport.isRebuilding('notes', userId: 'u1'), isTrue);

    // The swap asks for the database in exactly the window a search has
    // between learning which generation is live and reading it.
    Future<void>? swap;
    // From the root zone: a swap is the drain's work, never something that
    // happens inside a search's own transaction.
    interceptor.onIndexRead = () => swap = Zone.root.run(
      () => search.transport.finishRebuild('notes', userId: 'u1'),
    );
    final found = await hits(search, 'marker');
    await swap;

    expect(
      found,
      hasLength(20),
      reason: 'the live generation answered, whole, before the swap ran',
    );
    expect((await hits(search, 'marker')).length, equals(10));
  });

  test(
    'searches during a whole rebuild never fail and never see less',
    () async {
      final search = engineFor(
        db,
        tables: [db.notes],
        config: quiet.copyWith(batchSize: 10),
      );
      await search.start(userId: 'u1');
      for (var i = 0; i < 200; i++) {
        await putNote(db, id: 'n$i', title: 'marker note $i');
      }
      await search.indexNow();
      expect((await hits(search, 'marker', limit: 300)).length, equals(200));

      var hammering = true;
      var fewest = 200;
      final hammer = Future<void>(() async {
        while (hammering) {
          fewest = min(
            fewest,
            (await hits(search, 'marker', limit: 300)).length,
          );
          await Future<void>.delayed(Duration.zero);
        }
      });

      await search.rebuild(kinds: const {'notes'});
      hammering = false;
      // Whatever went wrong in there comes out here.
      await hammer;

      expect(fewest, equals(200), reason: 'no search saw a half-built index');
      expect((await hits(search, 'marker', limit: 300)).length, equals(200));
    },
  );

  test('a document whose row is gone does not come back', () async {
    final search = engineFor(db, tables: [db.notes]);
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'a note about foxes');
    await putNote(db, id: 'n2', title: 'another note about foxes');
    await search.indexNow();
    // Deleted behind the engine's back, so nothing is queued for it.
    await db.customStatement('DROP TRIGGER "search_engine__project_notes__ad"');
    await (db.delete(db.notes)..where((t) => t.id.equals('n2'))).go();

    await search.rebuild();

    expect(await hits(search, 'foxes'), equals(['n1']));
  });

  test('an interrupted rebuild leaves the old index answering, and the next '
      'start finishes it', () async {
    final first = engineFor(db, tables: [db.notes]);
    await first.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'the first version');
    await first.indexNow();

    // A rebuild that gets as far as its new table and then stops.
    await first.transport.beginRebuild('notes', userId: 'u1');
    await putNote(db, id: 'n1', title: 'the second version');
    first.dispose();

    expect(
      await hits(first, 'first version', userId: 'u1'),
      equals(['n1']),
      reason: 'the live table still answers',
    );

    final second = engineFor(db, tables: [db.notes]);
    await second.start(userId: 'u1');
    await second.indexNow();

    expect(await hits(second, 'second version'), equals(['n1']));
    expect(
      await documentTables(db),
      equals(['global_search__notes__u7531__g1']),
      reason:
          'one table is left: the half-written one was thrown away and '
          'the rebuild started over into that generation',
    );
  });

  test('a bumped indexVersion rebuilds beside the live index', () async {
    final first = engineFor(db, tables: [db.notes]);
    await first.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'a note about foxes');
    await first.indexNow();
    first.dispose();

    final second = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(indexVersion: 2),
    );
    final events = recordEvents(second);
    await second.start(userId: 'u1');

    expect(
      await hits(second, 'foxes'),
      equals(['n1']),
      reason: 'the old documents answer until the new ones are written',
    );
    await second.indexNow();
    await pumpEventQueue();

    expect(await hits(second, 'foxes'), equals(['n1']));
    expect(await liveGeneration('notes'), equals(1));
    expect(
      events.whereType<RebuildStarted>().single.reason,
      equals(RebuildReason.indexVersion),
    );
  });

  test('a changed storage version rebuilds every kind, silently', () async {
    final first = engineFor(db, tables: [db.notes]);
    await first.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'a note about foxes');
    await first.indexNow();
    first.dispose();
    // What a package upgrade with another tokenizer looks like.
    await (db.update(
      db.searchIndex,
    )..where((t) => t.kind.equals('notes'))).write(
      const SearchIndexCompanion(
        storageVersion: Value(searchStorageVersion - 1),
      ),
    );

    final second = engineFor(db, tables: [db.notes]);
    final events = recordEvents(second);
    await second.start(userId: 'u1');
    expect(await hits(second, 'foxes'), equals(['n1']));
    await second.indexNow();
    await pumpEventQueue();

    expect(await hits(second, 'foxes'), equals(['n1']));
    expect(await liveGeneration('notes'), equals(1));
    expect(
      events.whereType<RebuildStarted>().single.reason,
      equals(RebuildReason.storageVersion),
    );
  });

  test("a rebuild of one user leaves another user's documents where they "
      'are', () async {
    final search = engineFor(db, tables: [db.notes]);
    await putNote(db, id: 'n2', userId: 'u2', title: 'a note of u2');
    await search.start(userId: 'u2');
    await search.indexNow();
    await putNote(db, id: 'n1', userId: 'u1', title: 'a note of u1');
    await search.start(userId: 'u1');
    await search.indexNow();

    await search.rebuild(kinds: const {'notes'});

    expect(await liveGeneration('notes'), equals(1));
    expect(
      await liveGeneration('notes', userId: 'u2'),
      isZero,
      reason: 'their table is their own; nobody rebuilt it',
    );
    expect(await hits(search, 'note of u2', userId: 'u2'), equals(['n2']));
    await search.start(userId: 'u2');
    expect(await hits(search, 'note of u2'), equals(['n2']));
  });

  test('a concurrent rebuild waits for an active pass instead of swapping an '
      'empty table', () async {
    final blockContent = Completer<void>();
    final inContent = Completer<void>();
    final beginRebuildDone = Completer<void>();
    final allowEnqueue = Completer<void>();

    final search = engineFor(
      db,
      tables: [
        db.notes,
        SearchableTable.of(
          db.tags,
          content: (tag) async {
            if (!inContent.isCompleted) inContent.complete();
            await blockContent.future;
            return 'tag body ${tag.label}';
          },
        ),
      ],
      transport: HookTransport(
        DriftFtsSearchTransport(db),
        afterBeginRebuild: (kind, userId) async {
          if (kind == 'notes' && !beginRebuildDone.isCompleted) {
            beginRebuildDone.complete();
            await allowEnqueue.future;
          }
        },
      ),
    );

    await search.start(userId: 'u1');
    for (var i = 0; i < 10; i++) {
      await putNote(db, id: 'n$i', title: 'important document $i');
    }
    await search.indexNow();
    expect((await hits(search, 'important')).length, equals(10));

    // Hold drainLock on 'tags' while 'notes' has nothing queued.
    await putTag(db, id: 't1', label: 'alpha');
    final activeDrain = search.indexNow();
    await inContent.future;

    // Starting rebuild(kinds: {'notes'}) must queue behind activeDrain rather
    // than mutating generation state while activeDrain is still running.
    final rebuilding = search.rebuild(kinds: const {'notes'});
    await pumpEventQueue();
    expect(beginRebuildDone.isCompleted, isFalse);

    blockContent.complete();
    await activeDrain;

    search.pause();
    allowEnqueue.complete();
    await rebuilding;

    expect((await hits(search, 'important')).length, equals(10));
  });
}
