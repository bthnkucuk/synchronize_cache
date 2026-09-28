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
@DataClassName('StoredSyncRun')
@TableIndex(name: 'idx_sync_log_started_at', columns: {#startedAt})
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
