import 'package:docs_example/database/database.drift.dart';
import 'package:docs_example/database/database.steps.dart';
import 'package:docs_example/database/tables/app_settings.dart';
import 'package:docs_example/database/tables/cases.dart';
import 'package:docs_example/database/tables/features.dart';
import 'package:docs_example/database/tables/notes.dart';
import 'package:docs_example/database/tables/search_lab.dart';
import 'package:docs_example/database/tables/sync_log.dart';
import 'package:docs_example/database/tables/todos.dart';
import 'package:docs_example/database/web_options.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:search_engine/search_engine.dart';

export 'package:docs_example/database/tables/app_settings.drift.dart';
export 'package:docs_example/database/tables/cases.drift.dart';
export 'package:docs_example/database/tables/features.drift.dart';
export 'package:docs_example/database/tables/notes.drift.dart';
export 'package:docs_example/database/tables/search_lab.drift.dart';
export 'package:docs_example/database/tables/sync_log.drift.dart';
export 'package:docs_example/database/tables/todos.drift.dart';
export 'package:docs_example/features/cases/model/case_records.dart';
export 'package:docs_example/features/notes/model/note.dart';
export 'package:docs_example/features/tables/model/feature_records.dart';
export 'package:docs_example/features/todos/model/todo.dart';

/// The database of one user on one device: `docs_example_<device>_<user>`.
///
/// Two mixins, two jobs, as in any app of the library:
/// - [SyncDatabaseMixin] brings the outbox and the pull cursors;
/// - [SearchDatabaseMixin] brings the search engine's queue, state and
///   lookup tables.
/// Both arrive with the `include:` below and are not listed in `tables:`.
///
/// The app's own tables: the two synced kinds of the demo ([Todos],
/// [Notes]), the four small synced kinds of the conflict-strategy cases
/// ([Tags], [Preferences], [Progress], [Counters]), the tables of the
/// features that had no table of their own ([Labels], [Checklists] with
/// their [ChecklistItems], [Readings]), the user's sync preferences on this
/// device ([AppSettings]), the sync log's runs ([SyncLogRuns]), and the
/// Search lab's local-only kinds ([Articles] with their
/// [ArticleSections], [Quotes], [Messages]).
@DriftDatabase(
  include: {
    'package:offline_first_sync_drift/src/sync_tables.drift',
    'package:search_engine/src/tables/search_tables.drift',
  },
  tables: [
    AppSettings,
    Todos,
    Notes,
    Articles,
    ArticleSections,
    Quotes,
    Messages,
    SyncLogRuns,
    Tags,
    Preferences,
    Progress,
    Counters,
    Labels,
    Checklists,
    ChecklistItems,
    Readings,
  ],
)
class AppDatabase extends $AppDatabase
    with SyncDatabaseMixin, SearchDatabaseMixin {
  new(super.executor);

  /// Opens the database [name] where the platform keeps databases: a file
  /// natively, IndexedDB or OPFS in a browser.
  ///
  /// The name keeps users and devices apart (`Device.databaseNameFor`):
  /// each user has a database of their own on each device, which shares
  /// nothing with any other except the server.
  ///
  /// [interceptor] sees every statement sent to it; the sync scenarios use
  /// one to count transactions and to read query plans.
  static AppDatabase open({
    required String name,
    QueryInterceptor? interceptor,
  }) {
    final connection = driftDatabase(name: name, web: webDatabaseOptions);
    return AppDatabase(
      interceptor == null ? connection : connection.interceptWith(interceptor),
    );
  }

  /// 1: phase 1 of the demo — the settings, the outbox and the search
  /// engine's tables. 2: the demo's kinds. 3: the device stamp on todos and
  /// notes (`device_id`), the sync log's runs (`sync_log`), and the four
  /// kinds of the conflict-strategy cases. 4: the tables of the features
  /// that had no table of their own — labels, checklists and their items,
  /// readings.
  ///
  /// Every version is dumped in `drift_schemas/app_database/`, the steps
  /// between them are generated into `database.steps.dart`, and
  /// `test/database/migration_test.dart` checks each step against the dumps.
  /// A new version: bump this, then, in `example/docs_example`,
  ///
  ///     fvm dart run drift_dev schema dump lib/database/database.dart drift_schemas/app_database/
  ///     fvm dart run drift_dev schema steps drift_schemas/app_database/ lib/database/database.steps.dart
  ///     fvm dart run drift_dev schema generate --data-classes --companions drift_schemas/app_database/ test/database/generated_migrations/
  ///
  /// and write its `fromNToN+1` below and its test.
  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: stepByStep(
      // The demo's kinds arrive: the two synced ones and the Search lab's.
      // Their search triggers are the engine's — `SearchEngine.start()`
      // installs them for every registered kind and queues the rows.
      from1To2: (m, schema) async {
        await m.createTable(schema.todos);
        await m.createTable(schema.notes);
        await m.createTable(schema.articles);
        await m.createTable(schema.articleSections);
        await m.createTable(schema.quotes);
        await m.createTable(schema.messages);
        await m.createIndex(schema.idxArticlesUpdatedAt);
        await m.createIndex(schema.idxArticleSectionsArticle);
        await m.createIndex(schema.idxMessagesChannel);
      },
      // Where a record came from — the device stamp — on the two kinds
      // there were; the sync log's runs, kept across a refresh; and the
      // kinds of the conflict-strategy cases. A row written before has no
      // device: the sync log says so.
      from2To3: (m, schema) async {
        await m.addColumn(schema.todos, schema.todos.deviceId);
        await m.addColumn(schema.notes, schema.notes.deviceId);
        await m.createTable(schema.syncLog);
        await m.createIndex(schema.idxSyncLogStartedAt);
        await m.createTable(schema.tags);
        await m.createTable(schema.preferences);
        await m.createTable(schema.progress);
        await m.createTable(schema.counters);
      },
      // The tables of the features that had no table of their own: the
      // Tables page's Writing, Relations and Transport groups.
      from3To4: (m, schema) async {
        await m.createTable(schema.labels);
        await m.createTable(schema.checklists);
        await m.createTable(schema.checklistItems);
        await m.createTable(schema.readings);
      },
    ),
    // `checklist_items` references its checklist with a foreign key, which
    // SQLite only enforces — and only cascades — when this is on. No other
    // table has one.
    beforeOpen: (details) => customStatement('PRAGMA foreign_keys = ON'),
  );
}
