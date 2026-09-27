// What the engine does with a first sync of tens of thousands of rows. The
// assertions are about shape, not speed: one transaction and one row-loading
// query per BATCH, whatever the number of rows. A stopwatch would only tell
// us how busy this machine is; the counters tell us whether the work is
// O(batches) — which is what keeps the web build usable.
import 'package:drift/drift.dart';
import 'package:search_engine/search_engine.dart';
import 'package:drift/native.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

/// Counts what reaches SQLite.
class _Counter extends QueryInterceptor {
  int transactions = 0;
  final List<String> selects = [];

  void reset() {
    transactions = 0;
    selects.clear();
  }

  /// Queries that load rows of the indexed table itself.
  int get sourceLoads =>
      selects.where((s) => s.contains('project_notes')).length;

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    transactions++;
    return super.beginTransaction(parent);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects.add(statement);
    return super.runSelect(executor, statement, args);
  }
}

void main() {
  const rows = 5000;
  const batchSize = 500;
  const batches = rows ~/ batchSize;

  late _Counter counter;
  late TestDatabase db;

  setUp(() {
    counter = _Counter();
    db = TestDatabase(NativeDatabase.memory().interceptWith(counter));
    addTearDown(db.close);
  });

  test('$rows rows are indexed per batch, not per row', () async {
    await db.batch((b) {
      b.insertAll(db.notes, [
        for (var i = 0; i < rows; i++)
          NotesCompanion.insert(
            id: 'n$i',
            userId: 'u1',
            title: Value('note number $i'),
            description: const Value('bulk generated'),
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
      ]);
    });

    final search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(batchSize: batchSize),
    );
    await search.start(userId: 'u1');
    counter.reset();

    final elapsed = Stopwatch()..start();
    final stats = await search.indexNow();
    elapsed.stop();

    expect(stats.indexed, equals(rows));
    expect(await queued(db), isEmpty);

    final found = await search.transport.search(
      const SearchQuery(text: 'bulk generated', limit: rows),
      userId: 'u1',
      kinds: search.kinds,
    );
    expect(found.hits, hasLength(rows), reason: 'every row must be searchable');

    // One transaction per batch to write it, plus the batch that takes the
    // queue rows; a per-document transaction would be 5000 of them.
    expect(
      counter.transactions,
      lessThanOrEqualTo(batches + 2),
      reason: 'expected about one transaction per batch, not per document',
    );
    // One query per batch to load its rows (plus the queue takes, which do
    // not touch project_notes).
    expect(
      counter.sourceLoads,
      lessThanOrEqualTo(batches + 1),
      reason: 'rows must be loaded by the batch, not one by one',
    );

    // Information only — never assert on it.
    // ignore: avoid_print
    print(
      'indexed $rows rows in ${elapsed.elapsedMilliseconds} ms '
      '(${counter.transactions} transactions, '
      '${counter.sourceLoads} row-loading queries, '
      '${await _indexSize(db)} KB of index; three text columns now that the '
      'tokenizer folds diacritics, six before)',
    );
  });

  test('$rows rows with a content callback stay per batch too', () async {
    await db.batch((b) {
      b.insertAll(db.notes, [
        for (var i = 0; i < rows; i++)
          NotesCompanion.insert(
            id: 'n$i',
            userId: 'u1',
            title: Value('note number $i'),
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
      ]);
    });

    final search = engineFor(
      db,
      tables: [
        notesWithContent(
          db,
          content: (note) async => 'bulk content of ${note.id}',
        ),
      ],
      config: quiet.copyWith(batchSize: batchSize),
    );
    await search.start(userId: 'u1');
    counter.reset();

    final elapsed = Stopwatch()..start();
    final stats = await search.indexNow();
    elapsed.stop();

    expect(stats.indexed, equals(rows));
    expect(stats.failed, isZero);
    expect(await queued(db), isEmpty);
    expect(await hits(search, 'bulk content of n4999'), equals(['n4999']));

    // One transaction per batch for the documents, and one per
    // contentWriteChunk texts of a batch for their content: chunks, never
    // documents.
    final contentChunks =
        batches * (batchSize / const SearchConfig().contentWriteChunk).ceil();
    expect(
      counter.transactions,
      lessThanOrEqualTo(batches + contentChunks + 2),
      reason: 'the content pass must write a chunk at a time as well',
    );
    expect(counter.sourceLoads, lessThanOrEqualTo(batches + 1));

    // ignore: avoid_print
    print(
      'indexed $rows rows with content in ${elapsed.elapsedMilliseconds} ms '
      '(${counter.transactions} transactions)',
    );
  });

  test('the backfill queues a whole table with one statement', () async {
    await db.batch((b) {
      b.insertAll(db.notes, [
        for (var i = 0; i < rows; i++)
          NotesCompanion.insert(
            id: 'n$i',
            userId: 'u1',
            title: Value('note number $i'),
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
      ]);
    });
    final search = engineFor(db, tables: [db.notes]);
    counter.reset();

    await search.start(userId: 'u1');

    expect(await queued(db), hasLength(rows));
    expect(
      counter.sourceLoads,
      isZero,
      reason: 'the backfill is an INSERT … SELECT, it reads nothing into Dart',
    );
  });

  test('the queue hands out its next seq through the index on seq', () async {
    final search = engineFor(db, tables: [db.notes]);
    await search.start(userId: 'u1');

    final plan = await db
        .customSelect('EXPLAIN QUERY PLAN SELECT MAX(seq) FROM search_queue')
        .get();

    expect(
      plan.map((row) => row.read<String>('detail')).join(' '),
      contains('idx_search_queue_seq'),
      reason:
          'a trigger that scanned the queue would slow every write down '
          'as the queue grows',
    );
  });
}

/// How much SQLite is holding for the search tables, in kilobytes.
Future<int> _indexSize(TestDatabase db) async {
  final row = await db
      .customSelect(
        "SELECT SUM(pgsize) AS bytes FROM dbstat WHERE name LIKE 'global%'",
      )
      .getSingleOrNull();
  return ((row?.readNullable<int>('bytes') ?? 0) / 1024).round();
}
