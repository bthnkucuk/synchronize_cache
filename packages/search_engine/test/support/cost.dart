import 'package:search_engine/src/internal/fts_tables.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/transport/drift_fts_search_transport.dart';

import 'test_database.dart';

/// The median times of [runs] runs of [first] and of [second], measured
/// side by side: both are run a few times before anything is timed, and
/// their timed runs alternate, so neither pays for a cold VM or a busy
/// moment of the machine alone. A median keeps one slow run from deciding;
/// a threshold in milliseconds would only say how fast this machine is.
Future<(Duration first, Duration second)> compareMedians(
  Future<void> Function() first,
  Future<void> Function() second, {
  int runs = 9,
  int warmUp = 3,
}) async {
  for (var i = 0; i < warmUp; i++) {
    await first();
    await second();
  }
  final a = <Duration>[];
  final b = <Duration>[];
  for (var i = 0; i < runs; i++) {
    a.add(await _time(first));
    b.add(await _time(second));
  }
  return (_median(a), _median(b));
}

Future<Duration> _time(Future<void> Function() body) async {
  final watch = Stopwatch()..start();
  await body();
  return watch.elapsed;
}

Duration _median(List<Duration> times) =>
    (times.toList()..sort())[times.length ~/ 2];

/// Runs [statement] and reads every row it returns.
Future<void> run(TestDatabase db, Statement statement) =>
    db.customSelect(statement.sql, variables: statement.variables).get();

/// What SQLite plans to do with [statement], one step per line.
Future<List<String>> planOf(TestDatabase db, Statement statement) async {
  final rows = await db
      .customSelect(
        'EXPLAIN QUERY PLAN ${statement.sql}',
        variables: statement.variables,
      )
      .get();
  return [for (final row in rows) row.read<String>('detail')];
}

/// Puts [rows] rows of [kind] into the queue with one statement, `seq` 1 to
/// [rows], all due now — a queue the size of a first sync, without the
/// first sync.
Future<void> fillQueue(
  TestDatabase db, {
  required int rows,
  String kind = 'notes',
  String userId = 'u1',
}) => db.customStatement(
  'WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n '
  'WHERE i < ?) '
  'INSERT INTO search_queue (kind, entity_id, user_id, seq, '
  'enqueued_at_ms, try_count, content_pending) '
  "SELECT ?, 'n' || i, ?, i, 0, 0, 0 FROM n",
  [rows, kind, userId],
);

/// Puts [rows] documents of [kind] into `search_lookup` and its FTS5 table
/// with two statements — an index the size of a big app, without indexing.
///
/// Every second document holds the word `kişi`, whose trigrams a query for
/// `ısı` matches once the Turkish folding has done its part: a query that
/// matches half of everything is what a page statement is measured on.
/// Timestamps are unique and grow with the rowid, so an order by date has
/// no ties to break.
Future<void> fillIndex(
  TestDatabase db, {
  required int rows,
  String kind = 'notes',
  String userId = 'u1',
}) async {
  final table = DriftFtsSearchTransport.tableOf(kind, userId, 0);
  await FtsTables(db).create(table);
  await db.customStatement(
    'INSERT INTO search_index (kind, user_id, live_generation, '
    'building_generation, storage_version) VALUES (?, ?, 0, NULL, ?)',
    [kind, userId, searchStorageVersion],
  );
  // The lookup rows first: their ids are the documents' rowids.
  await db.customStatement(
    'WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n '
    'WHERE i < ?) '
    'INSERT INTO search_lookup (original_id, kind, user_id, generation, '
    'scope, updated_at_ms) '
    "SELECT 'd' || i, ?, ?, 0, NULL, 1700000000000 + i FROM n",
    [rows, kind, userId],
  );
  await db.customStatement(
    'INSERT INTO $table (rowid, title, description, content) '
    'SELECT id, '
    "CASE WHEN i % 2 = 0 THEN 'kişi ' ELSE 'kalem ' END || (i % 97) || ' bulut', "
    "'deniz orman ' || (i % 13) || ' rüzgar güneş yıldız', "
    "'toprak ateş su hava ağaç çiçek kuş balık kedi köpek ' || (i % 5) "
    'FROM (SELECT id, CAST(SUBSTR(original_id, 2) AS INTEGER) AS i '
    'FROM search_lookup WHERE kind = ? AND user_id = ? AND generation = 0) '
    'ORDER BY id',
    [kind, userId],
  );
}
