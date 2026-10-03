import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import 'local_column_database.drift.dart';

export 'local_column_database.drift.dart';

/// A synced table with drift's own data class (no `@UseRowClass`) and two
/// columns only the device fills — the server never sends them: [localNote],
/// without a SQL default, and [pinned], with one.
class Notes extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get localNote => text().nullable()();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
  tables: [Notes],
)
class LocalColumnDatabase extends $LocalColumnDatabase with SyncDatabaseMixin {
  LocalColumnDatabase([QueryExecutor? executor])
    : super(executor ?? NativeDatabase.memory());

  @override
  int get schemaVersion => 1;
}
