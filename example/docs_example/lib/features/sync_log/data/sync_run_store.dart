import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:drift/drift.dart';

/// Where the sync log keeps its runs across a refresh: the `sync_log` table
/// of the user's database on this device ([SyncLogRuns]), one row per run
/// with the run as JSON.
final class SyncRunStore {
  new(this._db);

  final AppDatabase _db;

  /// The latest [limit] runs, newest first. A row this version cannot read
  /// is left out.
  Future<List<SyncRun>> load({required int limit}) async {
    final rows =
        await (_db.select(_db.syncLogRuns)
              ..orderBy([(run) => OrderingTerm.desc(run.startedAt)])
              ..limit(limit))
            .get();
    return [for (final row in rows) ?_decode(row.body)];
  }

  /// Writes [run] — a new one, or a newer state of one — then keeps the
  /// latest [keep].
  ///
  /// Two statements, not a transaction: in a browser whose database lives
  /// in IndexedDB, drift writes a statement outside a transaction to
  /// IndexedDB before it answers, and a transaction only once a later
  /// statement outside one comes — so the last run a page saved in a
  /// transaction was gone after a reload (QA round 3's N3; `DurableCommits`
  /// says why). The trim needs no transaction: a run left over by a page
  /// that went between the two goes with the next save.
  Future<void> save(SyncRun run, {required int keep}) async {
    await _db
        .into(_db.syncLogRuns)
        .insertOnConflictUpdate(
          SyncLogRunsCompanion.insert(
            id: run.id,
            startedAt: run.startedAt.toUtc(),
            body: jsonEncode(run.toJson(), toEncodable: _encodable),
          ),
        );
    await _db.customStatement(
      'DELETE FROM sync_log WHERE id NOT IN '
      '(SELECT id FROM sync_log ORDER BY started_at DESC LIMIT ?)',
      [keep],
    );
  }

  /// Forgets every run.
  Future<void> clear() => _db.delete(_db.syncLogRuns).go();

  static SyncRun? _decode(String body) {
    try {
      return SyncRun.fromJson(
        (jsonDecode(body) as Map).cast<String, Object?>(),
      );
    } on Object {
      return null;
    }
  }

  /// A value JSON has no form for, as text: a time in ISO form.
  static Object? _encodable(Object? value) =>
      value is DateTime ? value.toUtc().toIso8601String() : '$value';
}
