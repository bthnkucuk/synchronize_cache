import 'package:drift/drift.dart';

/// The sync log's runs — what `/app/sync-log` lists — so the log outlives a
/// refresh: one row per run of the sync, the run itself as JSON
/// (`SyncRun.toJson`), newest by [startedAt].
///
/// The last `SyncRunLog.maxRuns` are kept; the store drops older ones in the
/// transaction that writes a new one, and "Clear" drops them all. A run
/// names this user's records (their titles), so it lives in this user's
/// database on this device, beside the records — never in the device's own
/// database, which every user of the device shares.
///
/// The index is created `IF NOT EXISTS`, as every other statement of the
/// schema, so a creation that meets a schema already there completes it
/// (QA round 5's N36; SQLite stores the statement without the clause, so
/// the schema itself — and its dumps — is the same).
@DataClassName('StoredSyncRun')
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_sync_log_started_at '
  'ON sync_log (started_at)',
)
class SyncLogRuns extends Table {
  /// The run's id, a UUID v7: `/app/sync-log/<id>`.
  TextColumn get id => text()();

  /// When the run started.
  DateTimeColumn get startedAt => dateTime()();

  /// The run, as `SyncRun.toJson` writes it.
  TextColumn get body => text()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'sync_log';
}
