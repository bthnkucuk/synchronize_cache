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
  ];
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
}
