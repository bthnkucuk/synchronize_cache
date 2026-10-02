import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:search_engine/search_engine.dart';
import 'package:soak/src/device/device_database.drift.dart';

export 'package:soak/src/device/device_database.drift.dart';

/// The demo's `todos` (example/docs_example `lib/database/tables/todos.dart`),
/// copied column for column: the soak's main kind.
class Todos extends Table with SyncColumns, Searchable {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get title => text().withLength(min: 1, max: 255)();
  TextColumn get description => text().nullable()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
  IntColumn get priority => integer().withDefault(const Constant(3))();
  DateTimeColumn get dueDate => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  SearchText get searchText =>
      SearchText(title: title, description: description);
}

/// The demo's `notes`: the kind whose body can be megabytes.
class Notes extends Table with SyncColumns, Searchable {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get title => text().withLength(min: 1, max: 255)();
  TextColumn get body => text().nullable()();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();
  TextColumn get attachmentUrl => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  SearchText get searchText => SearchText(title: title, description: body);
}

/// The demo's `tags` (case "serverWins"): the kind the backend seeds in
/// bulk (`POST /simulate/seed`).
class Tags extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get name => text().withLength(min: 1, max: 255)();
  TextColumn get color => text().withDefault(const Constant('yellow'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// The demo's `labels` (partial updates).
class Labels extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get name => text().withLength(min: 1, max: 255)();
  TextColumn get colour => text().withDefault(const Constant('yellow'))();
  TextColumn get note => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {id};
}

/// The demo's `readings`: the kind a second engine sends in batches.
class Readings extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get sensor => text()();
  RealColumn get value => real()();
  DateTimeColumn get takenAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One soak device's database: the demo's synced kinds, the sync tables and
/// the search engine's, in a file of its own.
@DriftDatabase(
  include: {
    'package:offline_first_sync_drift/src/sync_tables.drift',
    'package:search_engine/src/tables/search_tables.drift',
  },
  tables: [Todos, Notes, Tags, Labels, Readings],
)
class DeviceDatabase extends $DeviceDatabase
    with SyncDatabaseMixin, SearchDatabaseMixin {
  new(super.e);

  /// The database in [path], a file — its size is one of the measurements —
  /// opened as the demo app opens its own natively (`drift_flutter`'s
  /// `driftDatabase`): SQLite on a background isolate, the default journal.
  factory file(String path) =>
      DeviceDatabase(NativeDatabase.createInBackground(File(path)));

  @override
  int get schemaVersion => 1;
}
