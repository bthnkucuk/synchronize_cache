// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:search_engine/src/tables/search_state.drift.dart' as i1;
import 'package:search_engine/src/tables/search_queue.drift.dart' as i2;
import 'package:search_engine/src/tables/search_lookup.drift.dart' as i3;
import 'package:search_engine/src/tables/search_index.drift.dart' as i4;
import 'package:offline_first_sync_drift/src/tables/cursors.drift.dart' as i5;
import 'package:offline_first_sync_drift/src/tables/outbox_meta.drift.dart'
    as i6;
import 'package:offline_first_sync_drift/src/tables/outbox.drift.dart' as i7;
import 'package:docs_example/database/tables/app_settings.drift.dart' as i8;
import 'package:docs_example/database/tables/todos.drift.dart' as i9;
import 'package:docs_example/database/tables/notes.drift.dart' as i10;
import 'package:docs_example/database/tables/search_lab.drift.dart' as i11;
import 'package:docs_example/database/tables/sync_log.drift.dart' as i12;
import 'package:docs_example/database/tables/cases.drift.dart' as i13;
import 'package:docs_example/database/tables/features.drift.dart' as i14;

abstract class $AppDatabase extends i0.GeneratedDatabase {
  $AppDatabase(i0.QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final i1.$SearchStateTable searchState = i1.$SearchStateTable(this);
  late final i2.$SearchQueueTable searchQueue = i2.$SearchQueueTable(this);
  late final i3.$SearchLookupTable searchLookup = i3.$SearchLookupTable(this);
  late final i4.$SearchIndexTable searchIndex = i4.$SearchIndexTable(this);
  late final i5.$SyncCursorsTable syncCursors = i5.$SyncCursorsTable(this);
  late final i6.$SyncOutboxMetaTable syncOutboxMeta = i6.$SyncOutboxMetaTable(
    this,
  );
  late final i7.$SyncOutboxTable syncOutbox = i7.$SyncOutboxTable(this);
  late final i8.$AppSettingsTable appSettings = i8.$AppSettingsTable(this);
  late final i9.$TodosTable todos = i9.$TodosTable(this);
  late final i10.$NotesTable notes = i10.$NotesTable(this);
  late final i11.$ArticlesTable articles = i11.$ArticlesTable(this);
  late final i11.$ArticleSectionsTable articleSections = i11
      .$ArticleSectionsTable(this);
  late final i11.$QuotesTable quotes = i11.$QuotesTable(this);
  late final i11.$MessagesTable messages = i11.$MessagesTable(this);
  late final i12.$SyncLogRunsTable syncLogRuns = i12.$SyncLogRunsTable(this);
  late final i13.$TagsTable tags = i13.$TagsTable(this);
  late final i13.$PreferencesTable preferences = i13.$PreferencesTable(this);
  late final i13.$ProgressTable progress = i13.$ProgressTable(this);
  late final i13.$CountersTable counters = i13.$CountersTable(this);
  late final i14.$LabelsTable labels = i14.$LabelsTable(this);
  late final i14.$ChecklistsTable checklists = i14.$ChecklistsTable(this);
  late final i14.$ChecklistItemsTable checklistItems = i14.$ChecklistItemsTable(
    this,
  );
  late final i14.$ReadingsTable readings = i14.$ReadingsTable(this);
  @override
  Iterable<i0.TableInfo<i0.Table, Object?>> get allTables =>
      allSchemaEntities.whereType<i0.TableInfo<i0.Table, Object?>>();
  @override
  List<i0.DatabaseSchemaEntity> get allSchemaEntities => [
    searchState,
    searchQueue,
    i2.idxSearchQueueSeq,
    searchLookup,
    i3.idxSearchLookupUserKindScope,
    i3.idxSearchLookupDocument,
    searchIndex,
    syncCursors,
    syncOutboxMeta,
    syncOutbox,
    i7.idxSyncOutboxKindTs,
    i7.idxSyncOutboxTs,
    i7.idxSyncOutboxKindEntity,
    appSettings,
    todos,
    notes,
    articles,
    articleSections,
    quotes,
    messages,
    syncLogRuns,
    tags,
    preferences,
    progress,
    counters,
    labels,
    checklists,
    checklistItems,
    readings,
    i11.idxArticlesUpdatedAt,
    i11.idxArticleSectionsArticle,
    i11.idxMessagesChannel,
    i12.idxSyncLogStartedAt,
  ];
  @override
  i0.StreamQueryUpdateRules get streamUpdateRules =>
      const i0.StreamQueryUpdateRules([
        i0.WritePropagation(
          on: i0.TableUpdateQuery.onTableName(
            'checklists',
            limitUpdateKind: i0.UpdateKind.delete,
          ),
          result: [
            i0.TableUpdate('checklist_items', kind: i0.UpdateKind.delete),
          ],
        ),
      ]);
  @override
  i0.DriftDatabaseOptions get options =>
      const i0.DriftDatabaseOptions(storeDateTimeAsText: true);
}

class $AppDatabaseManager {
  final $AppDatabase _db;
  $AppDatabaseManager(this._db);
  i1.$$SearchStateTableTableManager get searchState =>
      i1.$$SearchStateTableTableManager(_db, _db.searchState);
  i2.$$SearchQueueTableTableManager get searchQueue =>
      i2.$$SearchQueueTableTableManager(_db, _db.searchQueue);
  i3.$$SearchLookupTableTableManager get searchLookup =>
      i3.$$SearchLookupTableTableManager(_db, _db.searchLookup);
  i4.$$SearchIndexTableTableManager get searchIndex =>
      i4.$$SearchIndexTableTableManager(_db, _db.searchIndex);
  i5.$$SyncCursorsTableTableManager get syncCursors =>
      i5.$$SyncCursorsTableTableManager(_db, _db.syncCursors);
  i6.$$SyncOutboxMetaTableTableManager get syncOutboxMeta =>
      i6.$$SyncOutboxMetaTableTableManager(_db, _db.syncOutboxMeta);
  i7.$$SyncOutboxTableTableManager get syncOutbox =>
      i7.$$SyncOutboxTableTableManager(_db, _db.syncOutbox);
  i8.$$AppSettingsTableTableManager get appSettings =>
      i8.$$AppSettingsTableTableManager(_db, _db.appSettings);
  i9.$$TodosTableTableManager get todos =>
      i9.$$TodosTableTableManager(_db, _db.todos);
  i10.$$NotesTableTableManager get notes =>
      i10.$$NotesTableTableManager(_db, _db.notes);
  i11.$$ArticlesTableTableManager get articles =>
      i11.$$ArticlesTableTableManager(_db, _db.articles);
  i11.$$ArticleSectionsTableTableManager get articleSections =>
      i11.$$ArticleSectionsTableTableManager(_db, _db.articleSections);
  i11.$$QuotesTableTableManager get quotes =>
      i11.$$QuotesTableTableManager(_db, _db.quotes);
  i11.$$MessagesTableTableManager get messages =>
      i11.$$MessagesTableTableManager(_db, _db.messages);
  i12.$$SyncLogRunsTableTableManager get syncLogRuns =>
      i12.$$SyncLogRunsTableTableManager(_db, _db.syncLogRuns);
  i13.$$TagsTableTableManager get tags =>
      i13.$$TagsTableTableManager(_db, _db.tags);
  i13.$$PreferencesTableTableManager get preferences =>
      i13.$$PreferencesTableTableManager(_db, _db.preferences);
  i13.$$ProgressTableTableManager get progress =>
      i13.$$ProgressTableTableManager(_db, _db.progress);
  i13.$$CountersTableTableManager get counters =>
      i13.$$CountersTableTableManager(_db, _db.counters);
  i14.$$LabelsTableTableManager get labels =>
      i14.$$LabelsTableTableManager(_db, _db.labels);
  i14.$$ChecklistsTableTableManager get checklists =>
      i14.$$ChecklistsTableTableManager(_db, _db.checklists);
  i14.$$ChecklistItemsTableTableManager get checklistItems =>
      i14.$$ChecklistItemsTableTableManager(_db, _db.checklistItems);
  i14.$$ReadingsTableTableManager get readings =>
      i14.$$ReadingsTableTableManager(_db, _db.readings);
}
