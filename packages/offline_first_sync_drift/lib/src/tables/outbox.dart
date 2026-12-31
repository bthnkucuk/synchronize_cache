import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/src/tables/sync_data_classes.dart';

/// Outbox table for synchronization operations.
/// Stores local changes and per-operation attempt/conflict metadata until
/// they are acknowledged by the server.
///
/// The indexes back the queries the engine repeats for every batch or every
/// pushed op, which would otherwise scan the whole queue each time:
///  * `(kind, ts)` — `take` for one kind reads the next batch in dispatch
///    order, without sorting the queue;
///  * `(ts)` — the same for `take` without a kind filter (full resync) and
///    for `purgeOlderThan`;
///  * `(kind, entity_id)` — finding, folding, and re-basing ops still queued
///    for an entity;
///  * `(try_count, kind)` — covering index for stuck and pending outbox counts
///    without scanning or heap-fetching payloads.
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_sync_outbox_kind_ts '
  'ON sync_outbox (kind, ts)',
)
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_sync_outbox_ts ON sync_outbox (ts)',
)
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_sync_outbox_kind_entity '
  'ON sync_outbox (kind, entity_id)',
)
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_sync_outbox_try_kind '
  'ON sync_outbox (try_count, kind)',
)
@UseRowClass(SyncOutboxData)
class SyncOutbox extends Table {
  /// Unique operation identifier.
  TextColumn get opId => text()();

  /// Entity kind (for example, `daily_feeling`).
  TextColumn get kind => text()();

  /// Entity ID.
  TextColumn get entityId => text()();

  /// Operation type: `upsert` or `delete`.
  TextColumn get op => text()();

  /// JSON payload for upsert operations.
  TextColumn get payload => text().nullable()();

  /// Operation timestamp (UTC milliseconds).
  IntColumn get ts => integer()();

  /// Number of send attempts.
  IntColumn get tryCount => integer().withDefault(const Constant(0))();

  /// Timestamp when data was last fetched from server (UTC microseconds).
  IntColumn get baseUpdatedAt => integer().nullable()();

  /// JSON array with changed field names.
  TextColumn get changedFields => text().nullable()();

  /// Last attempt timestamp (UTC milliseconds): set when a push takes or
  /// records a failure/conflict for the operation; null while untaken (and
  /// eligible for coalescing).
  IntColumn get lastTriedAt => integer().nullable()();

  /// Last failure message for this operation, cleared once acknowledged.
  TextColumn get lastError => text().nullable()();

  /// JSON snapshot of an unresolved conflict waiting for a decision.
  TextColumn get conflictJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {opId};

  @override
  String get tableName => 'sync_outbox';
}
