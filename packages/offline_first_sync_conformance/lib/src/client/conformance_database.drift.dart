// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:offline_first_sync_drift/src/tables/cursors.drift.dart' as i1;
import 'package:offline_first_sync_drift/src/tables/outbox_meta.drift.dart'
    as i2;
import 'package:offline_first_sync_drift/src/tables/outbox.drift.dart' as i3;
import 'package:offline_first_sync_conformance/src/client/conformance_database.drift.dart'
    as i4;
import 'package:offline_first_sync_conformance/src/client/conformance_database.dart'
    as i5;

typedef $$ConformanceRecordsTableCreateCompanionBuilder =
    i4.ConformanceRecordsCompanion Function({
      required DateTime updatedAt,
      i0.Value<DateTime?> deletedAt,
      i0.Value<DateTime?> deletedAtLocal,
      required String id,
      required String data,
      i0.Value<int> rowid,
    });
typedef $$ConformanceRecordsTableUpdateCompanionBuilder =
    i4.ConformanceRecordsCompanion Function({
      i0.Value<DateTime> updatedAt,
      i0.Value<DateTime?> deletedAt,
      i0.Value<DateTime?> deletedAtLocal,
      i0.Value<String> id,
      i0.Value<String> data,
      i0.Value<int> rowid,
    });

class $$ConformanceRecordsTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i4.$ConformanceRecordsTable> {
  $$ConformanceRecordsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get deletedAt => $composableBuilder(
    column: $table.deletedAt,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get deletedAtLocal => $composableBuilder(
    column: $table.deletedAtLocal,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get data => $composableBuilder(
    column: $table.data,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$ConformanceRecordsTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i4.$ConformanceRecordsTable> {
  $$ConformanceRecordsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get deletedAt => $composableBuilder(
    column: $table.deletedAt,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get deletedAtLocal => $composableBuilder(
    column: $table.deletedAtLocal,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get data => $composableBuilder(
    column: $table.data,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$ConformanceRecordsTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i4.$ConformanceRecordsTable> {
  $$ConformanceRecordsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get deletedAt =>
      $composableBuilder(column: $table.deletedAt, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get deletedAtLocal => $composableBuilder(
    column: $table.deletedAtLocal,
    builder: (column) => column,
  );

  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<String> get data =>
      $composableBuilder(column: $table.data, builder: (column) => column);
}

class $$ConformanceRecordsTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i4.$ConformanceRecordsTable,
          i4.ConformanceRecord,
          i4.$$ConformanceRecordsTableFilterComposer,
          i4.$$ConformanceRecordsTableOrderingComposer,
          i4.$$ConformanceRecordsTableAnnotationComposer,
          $$ConformanceRecordsTableCreateCompanionBuilder,
          $$ConformanceRecordsTableUpdateCompanionBuilder,
          (
            i4.ConformanceRecord,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i4.$ConformanceRecordsTable,
              i4.ConformanceRecord
            >,
          ),
          i4.ConformanceRecord,
          i0.PrefetchHooks Function()
        > {
  $$ConformanceRecordsTableTableManager(
    i0.GeneratedDatabase db,
    i4.$ConformanceRecordsTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => i4
              .$$ConformanceRecordsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i4.$$ConformanceRecordsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              i4.$$ConformanceRecordsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                i0.Value<DateTime> updatedAt = const i0.Value.absent(),
                i0.Value<DateTime?> deletedAt = const i0.Value.absent(),
                i0.Value<DateTime?> deletedAtLocal = const i0.Value.absent(),
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<String> data = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i4.ConformanceRecordsCompanion(
                updatedAt: updatedAt,
                deletedAt: deletedAt,
                deletedAtLocal: deletedAtLocal,
                id: id,
                data: data,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required DateTime updatedAt,
                i0.Value<DateTime?> deletedAt = const i0.Value.absent(),
                i0.Value<DateTime?> deletedAtLocal = const i0.Value.absent(),
                required String id,
                required String data,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i4.ConformanceRecordsCompanion.insert(
                updatedAt: updatedAt,
                deletedAt: deletedAt,
                deletedAtLocal: deletedAtLocal,
                id: id,
                data: data,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    i4.$ConformanceRecordsTable,
                    i4.ConformanceRecord
                  >(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i4.$ConformanceRecordsTable,
                    i4.ConformanceRecord
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ConformanceRecordsTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i4.$ConformanceRecordsTable,
      i4.ConformanceRecord,
      i4.$$ConformanceRecordsTableFilterComposer,
      i4.$$ConformanceRecordsTableOrderingComposer,
      i4.$$ConformanceRecordsTableAnnotationComposer,
      $$ConformanceRecordsTableCreateCompanionBuilder,
      $$ConformanceRecordsTableUpdateCompanionBuilder,
      (
        i4.ConformanceRecord,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i4.$ConformanceRecordsTable,
          i4.ConformanceRecord
        >,
      ),
      i4.ConformanceRecord,
      i0.PrefetchHooks Function()
    >;

abstract class $ConformanceDatabase extends i0.GeneratedDatabase {
  $ConformanceDatabase(i0.QueryExecutor e) : super(e);
  $ConformanceDatabaseManager get managers => $ConformanceDatabaseManager(this);
  late final i1.$SyncCursorsTable syncCursors = i1.$SyncCursorsTable(this);
  late final i2.$SyncOutboxMetaTable syncOutboxMeta = i2.$SyncOutboxMetaTable(
    this,
  );
  late final i3.$SyncOutboxTable syncOutbox = i3.$SyncOutboxTable(this);
  late final i4.$ConformanceRecordsTable conformanceRecords = i4
      .$ConformanceRecordsTable(this);
  @override
  Iterable<i0.TableInfo<i0.Table, Object?>> get allTables =>
      allSchemaEntities.whereType<i0.TableInfo<i0.Table, Object?>>();
  @override
  List<i0.DatabaseSchemaEntity> get allSchemaEntities => [
    syncCursors,
    syncOutboxMeta,
    syncOutbox,
    i3.idxSyncOutboxKindTs,
    i3.idxSyncOutboxTs,
    i3.idxSyncOutboxKindEntity,
    conformanceRecords,
  ];
  @override
  i0.DriftDatabaseOptions get options =>
      const i0.DriftDatabaseOptions(storeDateTimeAsText: true);
}

class $ConformanceDatabaseManager {
  final $ConformanceDatabase _db;
  $ConformanceDatabaseManager(this._db);
  i1.$$SyncCursorsTableTableManager get syncCursors =>
      i1.$$SyncCursorsTableTableManager(_db, _db.syncCursors);
  i2.$$SyncOutboxMetaTableTableManager get syncOutboxMeta =>
      i2.$$SyncOutboxMetaTableTableManager(_db, _db.syncOutboxMeta);
  i3.$$SyncOutboxTableTableManager get syncOutbox =>
      i3.$$SyncOutboxTableTableManager(_db, _db.syncOutbox);
  i4.$$ConformanceRecordsTableTableManager get conformanceRecords =>
      i4.$$ConformanceRecordsTableTableManager(_db, _db.conformanceRecords);
}

class $ConformanceRecordsTable extends i5.ConformanceRecords
    with i0.TableInfo<$ConformanceRecordsTable, i4.ConformanceRecord> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ConformanceRecordsTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _updatedAtMeta = const i0.VerificationMeta(
    'updatedAt',
  );
  @override
  late final i0.GeneratedColumn<DateTime> updatedAt =
      i0.GeneratedColumn<DateTime>(
        'updated_at',
        aliasedName,
        false,
        type: i0.DriftSqlType.dateTime,
        requiredDuringInsert: true,
      );
  static const i0.VerificationMeta _deletedAtMeta = const i0.VerificationMeta(
    'deletedAt',
  );
  @override
  late final i0.GeneratedColumn<DateTime> deletedAt =
      i0.GeneratedColumn<DateTime>(
        'deleted_at',
        aliasedName,
        true,
        type: i0.DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  static const i0.VerificationMeta _deletedAtLocalMeta =
      const i0.VerificationMeta('deletedAtLocal');
  @override
  late final i0.GeneratedColumn<DateTime> deletedAtLocal =
      i0.GeneratedColumn<DateTime>(
        'deleted_at_local',
        aliasedName,
        true,
        type: i0.DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _dataMeta = const i0.VerificationMeta(
    'data',
  );
  @override
  late final i0.GeneratedColumn<String> data = i0.GeneratedColumn<String>(
    'data',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [
    updatedAt,
    deletedAt,
    deletedAtLocal,
    id,
    data,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'conformance_records';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i4.ConformanceRecord> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('deleted_at')) {
      context.handle(
        _deletedAtMeta,
        deletedAt.isAcceptableOrUnknown(data['deleted_at']!, _deletedAtMeta),
      );
    }
    if (data.containsKey('deleted_at_local')) {
      context.handle(
        _deletedAtLocalMeta,
        deletedAtLocal.isAcceptableOrUnknown(
          data['deleted_at_local']!,
          _deletedAtLocalMeta,
        ),
      );
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('data')) {
      context.handle(
        _dataMeta,
        this.data.isAcceptableOrUnknown(data['data']!, _dataMeta),
      );
    } else if (isInserting) {
      context.missing(_dataMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i4.ConformanceRecord map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i4.ConformanceRecord(
      updatedAt: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deletedAt: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}deleted_at'],
      ),
      deletedAtLocal: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}deleted_at_local'],
      ),
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      data: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}data'],
      )!,
    );
  }

  @override
  $ConformanceRecordsTable createAlias(String alias) {
    return $ConformanceRecordsTable(attachedDatabase, alias);
  }
}

class ConformanceRecord extends i0.DataClass
    implements i0.Insertable<i4.ConformanceRecord> {
  /// Last update time (UTC).
  final DateTime updatedAt;

  /// Server-side deletion time (UTC), null if not deleted.
  final DateTime? deletedAt;

  /// Local deletion time (UTC), used for deferred cleanup.
  final DateTime? deletedAtLocal;
  final String id;

  /// The record's other fields, as a JSON object.
  final String data;
  const ConformanceRecord({
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
    required this.id,
    required this.data,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['updated_at'] = i0.Variable<DateTime>(updatedAt);
    if (!nullToAbsent || deletedAt != null) {
      map['deleted_at'] = i0.Variable<DateTime>(deletedAt);
    }
    if (!nullToAbsent || deletedAtLocal != null) {
      map['deleted_at_local'] = i0.Variable<DateTime>(deletedAtLocal);
    }
    map['id'] = i0.Variable<String>(id);
    map['data'] = i0.Variable<String>(data);
    return map;
  }

  i4.ConformanceRecordsCompanion toCompanion(bool nullToAbsent) {
    return i4.ConformanceRecordsCompanion(
      updatedAt: i0.Value(updatedAt),
      deletedAt: deletedAt == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(deletedAt),
      deletedAtLocal: deletedAtLocal == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(deletedAtLocal),
      id: i0.Value(id),
      data: i0.Value(data),
    );
  }

  factory ConformanceRecord.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return ConformanceRecord(
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deletedAt: serializer.fromJson<DateTime?>(json['deletedAt']),
      deletedAtLocal: serializer.fromJson<DateTime?>(json['deletedAtLocal']),
      id: serializer.fromJson<String>(json['id']),
      data: serializer.fromJson<String>(json['data']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deletedAt': serializer.toJson<DateTime?>(deletedAt),
      'deletedAtLocal': serializer.toJson<DateTime?>(deletedAtLocal),
      'id': serializer.toJson<String>(id),
      'data': serializer.toJson<String>(data),
    };
  }

  i4.ConformanceRecord copyWith({
    DateTime? updatedAt,
    i0.Value<DateTime?> deletedAt = const i0.Value.absent(),
    i0.Value<DateTime?> deletedAtLocal = const i0.Value.absent(),
    String? id,
    String? data,
  }) => i4.ConformanceRecord(
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt.present ? deletedAt.value : this.deletedAt,
    deletedAtLocal: deletedAtLocal.present
        ? deletedAtLocal.value
        : this.deletedAtLocal,
    id: id ?? this.id,
    data: data ?? this.data,
  );
  ConformanceRecord copyWithCompanion(i4.ConformanceRecordsCompanion data) {
    return ConformanceRecord(
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deletedAt: data.deletedAt.present ? data.deletedAt.value : this.deletedAt,
      deletedAtLocal: data.deletedAtLocal.present
          ? data.deletedAtLocal.value
          : this.deletedAtLocal,
      id: data.id.present ? data.id.value : this.id,
      data: data.data.present ? data.data.value : this.data,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ConformanceRecord(')
          ..write('updatedAt: $updatedAt, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('deletedAtLocal: $deletedAtLocal, ')
          ..write('id: $id, ')
          ..write('data: $data')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(updatedAt, deletedAt, deletedAtLocal, id, data);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i4.ConformanceRecord &&
          other.updatedAt == this.updatedAt &&
          other.deletedAt == this.deletedAt &&
          other.deletedAtLocal == this.deletedAtLocal &&
          other.id == this.id &&
          other.data == this.data);
}

class ConformanceRecordsCompanion
    extends i0.UpdateCompanion<i4.ConformanceRecord> {
  final i0.Value<DateTime> updatedAt;
  final i0.Value<DateTime?> deletedAt;
  final i0.Value<DateTime?> deletedAtLocal;
  final i0.Value<String> id;
  final i0.Value<String> data;
  final i0.Value<int> rowid;
  const ConformanceRecordsCompanion({
    this.updatedAt = const i0.Value.absent(),
    this.deletedAt = const i0.Value.absent(),
    this.deletedAtLocal = const i0.Value.absent(),
    this.id = const i0.Value.absent(),
    this.data = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  ConformanceRecordsCompanion.insert({
    required DateTime updatedAt,
    this.deletedAt = const i0.Value.absent(),
    this.deletedAtLocal = const i0.Value.absent(),
    required String id,
    required String data,
    this.rowid = const i0.Value.absent(),
  }) : updatedAt = i0.Value(updatedAt),
       id = i0.Value(id),
       data = i0.Value(data);
  static i0.Insertable<i4.ConformanceRecord> custom({
    i0.Expression<DateTime>? updatedAt,
    i0.Expression<DateTime>? deletedAt,
    i0.Expression<DateTime>? deletedAtLocal,
    i0.Expression<String>? id,
    i0.Expression<String>? data,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deletedAt != null) 'deleted_at': deletedAt,
      if (deletedAtLocal != null) 'deleted_at_local': deletedAtLocal,
      if (id != null) 'id': id,
      if (data != null) 'data': data,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i4.ConformanceRecordsCompanion copyWith({
    i0.Value<DateTime>? updatedAt,
    i0.Value<DateTime?>? deletedAt,
    i0.Value<DateTime?>? deletedAtLocal,
    i0.Value<String>? id,
    i0.Value<String>? data,
    i0.Value<int>? rowid,
  }) {
    return i4.ConformanceRecordsCompanion(
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt ?? this.deletedAt,
      deletedAtLocal: deletedAtLocal ?? this.deletedAtLocal,
      id: id ?? this.id,
      data: data ?? this.data,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (updatedAt.present) {
      map['updated_at'] = i0.Variable<DateTime>(updatedAt.value);
    }
    if (deletedAt.present) {
      map['deleted_at'] = i0.Variable<DateTime>(deletedAt.value);
    }
    if (deletedAtLocal.present) {
      map['deleted_at_local'] = i0.Variable<DateTime>(deletedAtLocal.value);
    }
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (data.present) {
      map['data'] = i0.Variable<String>(data.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ConformanceRecordsCompanion(')
          ..write('updatedAt: $updatedAt, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('deletedAtLocal: $deletedAtLocal, ')
          ..write('id: $id, ')
          ..write('data: $data, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
