// How a batch of a pass reaches the database: as one statement batch, in
// rowid order, with the queue acknowledged in the same transaction — and
// one document at a time when the batch is refused.
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/internal/fts_index.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/hook_transport.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

/// Counts what reaches the executor: statement batches, and every
/// statement that does not go through one.
class _RoundTrips extends QueryInterceptor {
  int batches = 0;
  int selects = 0;
  int writes = 0;

  void reset() {
    batches = 0;
    selects = 0;
    writes = 0;
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    batches++;
    return super.runBatched(executor, statements);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects++;
    return super.runSelect(executor, statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    writes++;
    return super.runCustom(executor, statement, args);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    writes++;
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    writes++;
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    writes++;
    return super.runDelete(executor, statement, args);
  }
}

const _table = 'global_search__notes__u7531__g0';

void main() {
  Future<void> putNotes(
    TestDatabase db, {
    required int from,
    required int to,
    String title = 'note about the river',
  }) => db.batch((b) {
    b.insertAll(db.notes, [
      for (var i = from; i < to; i++)
        NotesCompanion.insert(
          id: 'n$i',
          userId: 'u1',
          title: Value('$title $i'),
          updatedAt: DateTime.utc(2026),
        ),
    ], mode: InsertMode.insertOrReplace);
  });

  Future<int> segmentsOf(TestDatabase db) async {
    final row = await db
        .customSelect('SELECT COUNT(DISTINCT segid) AS n FROM ${_table}_idx')
        .getSingle();
    return row.read<int>('n');
  }

  test('a batch of documents is two statement batches and no statement of '
      'its own: the documents, and the queue rows they came from', () async {
    final trips = _RoundTrips();
    final db = TestDatabase(NativeDatabase.memory().interceptWith(trips));
    addTearDown(db.close);
    final search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(batchSize: 100),
    );
    await search.start(userId: 'u1');
    // The first document of a kind and user creates its table; that is not
    // what is measured.
    await putNotes(db, from: 0, to: 1);
    await search.indexNow();
    await putNotes(db, from: 1, to: 100);
    trips.reset();

    final stats = await search.indexNow();

    expect(stats.indexed, equals(99));
    expect(trips.batches, equals(2), reason: 'the documents, then the queue');
    expect(
      trips.writes,
      isZero,
      reason: 'nothing is written outside the two batches',
    );
    // What a pass reads: the queue, the source rows, the rowids the
    // documents already have, and its bookkeeping — never per document.
    expect(trips.selects, lessThan(12));
    expect(await hits(search, 'river'), hasLength(100));
  });

  test("search_lookup.id is the document's rowid in its FTS5 table", () async {
    final db = openDatabase();
    final search = engineFor(db, tables: [db.notes]);
    await search.start(userId: 'u1');
    await putNotes(db, from: 0, to: 30);
    await search.indexNow();

    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS n FROM search_lookup l '
          'JOIN $_table t ON t.rowid = l.id '
          "WHERE t.title = 'note about the river ' || SUBSTR(l.original_id, 2)",
        )
        .getSingle();
    expect(row.read<int>('n'), equals(30));
  });

  test('a batch that rewrites old documents in reverse order beside new ones '
      'leaves one segment behind, not one per document', () async {
    final db = openDatabase();
    final search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(batchSize: 200),
    );
    await search.start(userId: 'u1');
    await putNotes(db, from: 0, to: 100);
    await search.indexNow();
    // Merging off, so that what the batch wrote is what is counted.
    await db.customStatement(
      "INSERT INTO $_table($_table, rank) VALUES('automerge', 0)",
    );
    // The queue's order: the newest rowid first, then downwards, then rows
    // that have no rowid yet.
    for (var i = 99; i >= 0; i--) {
      await putNotes(db, from: i, to: i + 1, title: 'note about the sea');
    }
    await putNotes(db, from: 100, to: 200, title: 'note about the sea');
    final before = await segmentsOf(db);

    await search.indexNow();

    expect(
      await segmentsOf(db) - before,
      equals(1),
      reason:
          'written in rowid order, one transaction is one segment; in queue '
          'order every rowid smaller than the one before it flushed one',
    );
    expect(await hits(search, 'sea', limit: 300), hasLength(200));
    expect(await hits(search, 'river'), isEmpty);
  });

  test('a batch the database refuses is written again one document at a '
      'time, and nothing is lost', () async {
    final db = openDatabase();
    var refused = 0;
    final search = engineFor(
      db,
      tables: [db.notes],
      transport: HookTransport(
        DriftFtsSearchTransport(db, config: quiet),
        onWriteAll: (_) async {
          refused++;
          throw StateError('no batch today');
        },
      ),
    );
    await search.start(userId: 'u1');
    await putNotes(db, from: 0, to: 30);

    final stats = await search.indexNow();

    expect(refused, equals(1));
    expect(stats.indexed, equals(30));
    expect(stats.failed, isZero);
    expect(await queued(db), isEmpty, reason: 'acknowledged one by one');
    expect(await hits(search, 'river'), hasLength(30));
  });

  test('with the batch refused, one write that fails is that document\'s '
      'failure and the rest commit', () async {
    final db = openDatabase();
    final search = engineFor(
      db,
      tables: [db.notes],
      transport: HookTransport(
        DriftFtsSearchTransport(db, config: quiet),
        onUpsertText: (document) async {
          if (document.originalId == 'n7') throw StateError('not this one');
        },
      ),
    );
    await search.start(userId: 'u1');
    await putNotes(db, from: 0, to: 20);

    final stats = await search.indexNow();

    expect(stats.indexed, equals(19));
    expect(stats.failed, equals(1));
    expect((await queued(db)).map((row) => row.entityId), equals(['n7']));
    expect(await hits(search, 'river'), hasLength(19));
  });

  test('the content pass writes a chunk as one statement batch, in one '
      'transaction with its queue rows', () async {
    final trips = _RoundTrips();
    final db = TestDatabase(NativeDatabase.memory().interceptWith(trips));
    addTearDown(db.close);
    final search = engineFor(
      db,
      tables: [
        notesWithContent(
          db,
          content: (note) async => 'the transcript of ${note.id}',
          dependsOnNodes: false,
        ),
      ],
      config: quiet.copyWith(batchSize: 100, contentWriteChunk: 100),
    );
    await search.start(userId: 'u1');
    await putNotes(db, from: 0, to: 1);
    await search.indexNow();
    await putNotes(db, from: 1, to: 50);
    trips.reset();

    final stats = await search.indexNow();

    expect(stats.contentResolved, equals(49));
    // The documents and their queue rows, then the texts and theirs.
    expect(trips.batches, equals(4));
    expect(trips.writes, isZero);
    expect(await hits(search, 'transcript'), hasLength(50));
  });

  test('through an isolate, a batch of writes costs a fraction of the same '
      'writes one at a time', () async {
    final dir = await Directory.systemTemp.createTemp('search_engine_batch');
    addTearDown(() => dir.delete(recursive: true));
    Future<Duration> drainOf({required bool batched}) async {
      final db = TestDatabase(
        NativeDatabase.createInBackground(
          File('${dir.path}/${batched ? 'batched' : 'single'}.db'),
        ),
      );
      addTearDown(db.close);
      final search = engineFor(
        db,
        tables: [db.notes],
        transport: batched
            ? null
            : HookTransport(
                DriftFtsSearchTransport(db, config: quiet),
                onWriteAll: (_) async => throw StateError('one at a time'),
              ),
      );
      await search.start(userId: 'u1');
      await putNotes(db, from: 0, to: 3000);
      final watch = Stopwatch()..start();
      await search.indexNow();
      return watch.elapsed;
    }

    // Each once: at this size the difference is not a matter of noise.
    final single = await drainOf(batched: false);
    final batched = await drainOf(batched: true);

    expect(batched * 2, lessThan(single));
    // Information only.
    // ignore: avoid_print
    print(
      'indexing 3,000 documents through an isolate: as statement batches '
      '${batched.inMilliseconds} ms, one statement at a time '
      '${single.inMilliseconds} ms',
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a stream over search_lookup hears a batch, although the batch writes '
      'the rows with statements drift cannot attribute', () async {
    final db = openDatabase();
    final search = engineFor(db, tables: [db.notes]);
    await search.start(userId: 'u1');
    final counts = <int>[];
    final subscription = db
        .tableUpdates(TableUpdateQuery.onTable(db.searchLookup))
        .asyncMap((_) => db.select(db.searchLookup).get())
        .listen((rows) => counts.add(rows.length));
    addTearDown(subscription.cancel);
    await putNotes(db, from: 0, to: 30);

    await search.indexNow();
    await pumpEventQueue();

    expect(counts, contains(30));
  });

  test('the tables hold the text and nothing else', () async {
    final db = openDatabase();
    final search = engineFor(db, tables: [db.notes]);
    await search.start(userId: 'u1');
    await putNotes(db, from: 0, to: 1);
    await search.indexNow();

    final columns = await db.customSelect('PRAGMA table_info($_table)').get();
    expect(
      columns.map((row) => row.read<String>('name')),
      equals(['title', 'description', 'content']),
    );
    expect(FtsIndex.tableOf('notes', 'u1', 0), equals(_table));
  });
}
