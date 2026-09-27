import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:search_engine/search_engine.dart';

import 'database.drift.dart';
import 'tables/app_settings.dart';
import 'tables/notes.dart';
import 'tables/search_lab.dart';
import 'tables/todos.dart';

export '../models/note.dart';
export '../models/todo.dart';
// Modular generation puts the companions and the `toInsertable()` extensions
// next to each table. Re-exporting them keeps `import 'database.dart'` the
// one import the rest of the app needs.
export 'tables/app_settings.drift.dart';
export 'tables/notes.drift.dart';
export 'tables/search_lab.drift.dart';
export 'tables/todos.drift.dart';

/// Application database with offline-first sync and full-text search.
///
/// Two mixins, two jobs:
/// - [SyncDatabaseMixin] brings the outbox and the pull cursors.
/// - [SearchDatabaseMixin] brings the FTS5 index, the lookup table beside it
///   and the engine's own queue and state tables. All four arrive with the
///   `include:` below; none of them is listed in `tables:`.
///
/// Everything else is the app's own: two synced kinds ([Todos], [Notes]), a
/// key/value table for this device's sync preferences, and the Search lab's
/// local-only kinds ([Articles] with their [ArticleSections], [Quotes],
/// [Messages]).
@DriftDatabase(
  include: {
    'package:offline_first_sync_drift/src/sync_tables.drift',
    'package:search_engine/src/tables/search_tables.drift',
  },
  tables: [
    Todos,
    Notes,
    AppSettings,
    Articles,
    ArticleSections,
    Quotes,
    Messages,
  ],
)
class AppDatabase extends $AppDatabase
    with SyncDatabaseMixin, SearchDatabaseMixin {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  /// Locations of the SQLite WebAssembly module and the drift worker, both
  /// served from `web/`. Only used when running in a browser — by every
  /// database of the app, and by the deletion of one.
  static final webOptions = DriftWebOptions(
    sqlite3Wasm: Uri.parse('sqlite3.wasm'),
    driftWorker: Uri.parse('drift_worker.js'),
  );

  /// Opens a persistent database for Flutter.
  static QueryExecutor _openConnection() {
    return driftDatabase(name: 'todo_advanced', web: webOptions);
  }

  /// Opens a persistent database with custom name.
  ///
  /// The name is what keeps users and devices apart: each signed-in user has
  /// a database of their own on each device, `todo_advanced_<device>_<user>`
  /// (see `Device.databaseNameFor`), which shares nothing with any other
  /// except the server.
  ///
  /// [interceptor] sees every statement sent to it; the sync scenarios use
  /// one to count transactions and to read query plans.
  static AppDatabase open({
    String name = 'todo_advanced',
    QueryInterceptor? interceptor,
  }) {
    final connection = driftDatabase(name: name, web: webOptions);
    return AppDatabase(
      interceptor == null ? connection : connection.interceptWith(interceptor),
    );
  }

  /// Five, without a history: nothing of this example is published, so the
  /// migration steps and dumps of the versions before this one were weight
  /// without a reader and are gone. The number stays, because databases of
  /// this version already exist; a database of an earlier one is built again
  /// from nothing (see `migration`). `drift_schemas/` holds the dump of this
  /// version, so that the first real migration has a base to be verified
  /// against; `test/database/migration_test.dart` says how.
  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
    },
    onUpgrade: (m, from, to) async {
      // A database of a build from before this version — the user-less
      // `todo_advanced` of the first builds, the scratch database of the
      // scenarios — is built again from nothing: nothing of this example is
      // published, so there is no migration to write, and what such a
      // database held is a demo's rows. The search engine's tables and its
      // FTS5 tables and triggers go through `resetSearchSchema`, which knows
      // them; everything else is dropped and created in today's shape.
      for (final table in allTables) {
        await m.deleteTable(table.actualTableName);
      }
      await resetSearchSchema(m);
      await m.createAll();
    },
  );
}
