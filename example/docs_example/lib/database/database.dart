import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:search_engine/search_engine.dart';

import 'package:docs_example/database/database.drift.dart';
import 'package:docs_example/database/tables/app_settings.dart';
import 'package:docs_example/database/web_options.dart';

export 'package:docs_example/database/tables/app_settings.drift.dart';

/// The database of one user on one device: `docs_example_<device>_<user>`.
///
/// Two mixins, two jobs, as in any app of the library:
/// - [SyncDatabaseMixin] brings the outbox and the pull cursors;
/// - [SearchDatabaseMixin] brings the search engine's queue, state and
///   lookup tables.
/// Both arrive with the `include:` below and are not listed in `tables:`.
///
/// Phase 1 has no synced kind yet — the todos and notes of the demo come
/// with phase 2 — so the only table of the app's own is [AppSettings], the
/// user's sync preferences on this device. The outbox is already here: it is
/// what the app bar's queued count reads.
@DriftDatabase(
  include: {
    'package:offline_first_sync_drift/src/sync_tables.drift',
    'package:search_engine/src/tables/search_tables.drift',
  },
  tables: [AppSettings],
)
class AppDatabase extends $AppDatabase
    with SyncDatabaseMixin, SearchDatabaseMixin {
  AppDatabase(super.executor);

  /// Opens the database [name] where the platform keeps databases: a file
  /// natively, IndexedDB or OPFS in a browser.
  ///
  /// The name keeps users and devices apart (`Device.databaseNameFor`):
  /// each user has a database of their own on each device, which shares
  /// nothing with any other except the server.
  static AppDatabase open({required String name}) =>
      AppDatabase(driftDatabase(name: name, web: webDatabaseOptions));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration =>
      MigrationStrategy(onCreate: (m) => m.createAll());
}
