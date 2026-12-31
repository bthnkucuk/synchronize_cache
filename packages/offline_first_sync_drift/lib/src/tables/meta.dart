import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/src/tables/sync_data_classes.dart';

/// Key-value metadata table for engine-wide sync state (database owner claim,
/// last full-resync timestamp, and interrupted full-resync marker).
@UseRowClass(SyncMetaData)
class SyncMeta extends Table {
  /// Metadata key (see `MetaKeys`).
  TextColumn get key => text()();

  /// Serialized metadata value.
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};

  @override
  String get tableName => 'sync_meta';
}
