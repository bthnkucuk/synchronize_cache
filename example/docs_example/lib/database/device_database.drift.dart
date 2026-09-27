// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:search_engine/src/tables/search_state.drift.dart' as i1;
import 'package:search_engine/src/tables/search_queue.drift.dart' as i2;
import 'package:search_engine/src/tables/search_lookup.drift.dart' as i3;
import 'package:search_engine/src/tables/search_index.drift.dart' as i4;
import 'package:docs_example/database/tables/app_settings.drift.dart' as i5;
import 'package:docs_example/database/tables/docs.drift.dart' as i6;
import 'package:docs_example/database/tables/logs.drift.dart' as i7;

abstract class $DeviceDatabase extends i0.GeneratedDatabase {
  $DeviceDatabase(i0.QueryExecutor e) : super(e);
  $DeviceDatabaseManager get managers => $DeviceDatabaseManager(this);
  late final i1.$SearchStateTable searchState = i1.$SearchStateTable(this);
  late final i2.$SearchQueueTable searchQueue = i2.$SearchQueueTable(this);
  late final i3.$SearchLookupTable searchLookup = i3.$SearchLookupTable(this);
  late final i4.$SearchIndexTable searchIndex = i4.$SearchIndexTable(this);
  late final i5.$AppSettingsTable appSettings = i5.$AppSettingsTable(this);
  late final i6.$DocsTable docs = i6.$DocsTable(this);
  late final i7.$LogsTable logs = i7.$LogsTable(this);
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
    appSettings,
    docs,
    logs,
    i7.idxLogsTime,
  ];
  @override
  i0.DriftDatabaseOptions get options =>
      const i0.DriftDatabaseOptions(storeDateTimeAsText: true);
}

class $DeviceDatabaseManager {
  final $DeviceDatabase _db;
  $DeviceDatabaseManager(this._db);
  i1.$$SearchStateTableTableManager get searchState =>
      i1.$$SearchStateTableTableManager(_db, _db.searchState);
  i2.$$SearchQueueTableTableManager get searchQueue =>
      i2.$$SearchQueueTableTableManager(_db, _db.searchQueue);
  i3.$$SearchLookupTableTableManager get searchLookup =>
      i3.$$SearchLookupTableTableManager(_db, _db.searchLookup);
  i4.$$SearchIndexTableTableManager get searchIndex =>
      i4.$$SearchIndexTableTableManager(_db, _db.searchIndex);
  i5.$$AppSettingsTableTableManager get appSettings =>
      i5.$$AppSettingsTableTableManager(_db, _db.appSettings);
  i6.$$DocsTableTableManager get docs =>
      i6.$$DocsTableTableManager(_db, _db.docs);
  i7.$$LogsTableTableManager get logs =>
      i7.$$LogsTableTableManager(_db, _db.logs);
}
