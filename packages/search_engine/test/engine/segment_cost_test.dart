// What a batch of writes leaves behind in the FTS5 table: one segment, or
// one per document. A `DELETE … WHERE rowid IN (…)` on a virtual table
// counts as a multi-row write, SQLite opens a statement savepoint for it,
// and FTS5 answers every savepoint by flushing its pending terms into a new
// segment — a first index of 100,000 documents spent a third of its time on
// that, for deletes that removed nothing.
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  /// How many segments [table] holds — what FTS5 keeps in its `_idx` shadow
  /// table, one row per (segment, page).
  Future<int> segmentsOf(String table) async {
    final row = await db
        .customSelect('SELECT COUNT(DISTINCT segid) AS n FROM ${table}_idx')
        .getSingle();
    return row.read<int>('n');
  }

  test('a batch of 200 documents leaves one segment behind, not one per '
      'document', () async {
    final search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(batchSize: 200),
    );
    await search.start(userId: 'u1');
    final table = DriftFtsSearchTransport.tableOf('notes', 'u1', 0);
    // Merging off, so that what the batch wrote is what is counted.
    await db.batch((b) {
      b.insertAll(db.notes, [
        for (var i = 0; i < 200; i++)
          NotesCompanion.insert(
            id: 'n$i',
            userId: 'u1',
            title: Value('note $i about the river'),
            updatedAt: DateTime.utc(2026),
          ),
      ]);
    });
    await search.indexNow();
    await db.customStatement(
      "INSERT INTO $table($table, rank) VALUES('automerge', 0)",
    );
    // A second batch, written into a table that merges nothing by itself.
    await db.batch((b) {
      b.insertAll(db.notes, [
        for (var i = 200; i < 400; i++)
          NotesCompanion.insert(
            id: 'n$i',
            userId: 'u1',
            title: Value('note $i about the river'),
            updatedAt: DateTime.utc(2026),
          ),
      ]);
    });
    final before = await segmentsOf(table);

    await search.indexNow();

    expect(
      await segmentsOf(table) - before,
      equals(1),
      reason:
          'one transaction, one flush: a segment per document means a '
          'statement savepoint was opened for every write',
    );
  });
}
