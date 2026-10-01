import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/src/tables/sync_data_classes.dart';

/// Additional metadata for outbox operations.
///
/// It records the last attempt time and last error for each operation —
/// what a "stuck" or "failed" badge shows — and two marks the engine keeps:
/// an operation a push has taken ([lastTriedAt] set) is never folded into,
/// and a conflict that waits for a decision is written down in [lastError].
@UseRowClass(SyncOutboxMetaData)
class SyncOutboxMeta extends Table {
  /// Operation identifier.
  TextColumn get opId => text()();

  /// Last attempt timestamp (UTC milliseconds): when a push took the
  /// operation or it last failed. Null for an operation a `SyncWriter`
  /// queued that no push has taken yet.
  IntColumn get lastTriedAt => integer().nullable()();

  /// Last error message for this operation; while its conflict waits for a
  /// decision, `Unresolved conflict: ` and the server's side as JSON.
  TextColumn get lastError => text().nullable()();

  @override
  Set<Column> get primaryKey => {opId};

  @override
  String get tableName => 'sync_outbox_meta';
}
