// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:offline_first_sync_drift/src/tables/sync_data_classes.dart'
    as i1;
import 'package:offline_first_sync_drift/src/tables/meta.drift.dart' as i2;
import 'package:offline_first_sync_drift/src/tables/meta.dart' as i3;

typedef $$SyncMetaTableCreateCompanionBuilder = i2.SyncMetaCompanion Function({
  required String key,
  required String value,
  i0.Value<int> rowid,
});
typedef $$SyncMetaTableUpdateCompanionBuilder = i2.SyncMetaCompanion Function({
  i0.Value<String> key,
  i0.Value<String> value,
  i0.Value<int> rowid,
});

class $$SyncMetaTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i2.$SyncMetaTable> {
  $$SyncMetaTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$SyncMetaTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i2.$SyncMetaTable> {
  $$SyncMetaTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$SyncMetaTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i2.$SyncMetaTable> {
  $$SyncMetaTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  i0.GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$SyncMetaTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i2.$SyncMetaTable,
          i1.SyncMetaData,
          i2.$$SyncMetaTableFilterComposer,
          i2.$$SyncMetaTableOrderingComposer,
          i2.$$SyncMetaTableAnnotationComposer,
          $$SyncMetaTableCreateCompanionBuilder,
          $$SyncMetaTableUpdateCompanionBuilder,
          (
            i1.SyncMetaData,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i2.$SyncMetaTable,
              i1.SyncMetaData
            >,
          ),
          i1.SyncMetaData,
          i0.PrefetchHooks Function()
        > {
  $$SyncMetaTableTableManager(i0.GeneratedDatabase db, i2.$SyncMetaTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i2.$$SyncMetaTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i2.$$SyncMetaTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i2.$$SyncMetaTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            i0.Value<String> key = const i0.Value.absent(),
            i0.Value<String> value = const i0.Value.absent(),
            i0.Value<int> rowid = const i0.Value.absent(),
          }) => i2.SyncMetaCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback:
              ({
                required String key,
                required String value,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i2.SyncMetaCompanion.insert(
                key: key,
                value: value,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i2.$SyncMetaTable, i1.SyncMetaData>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i2.$SyncMetaTable,
                    i1.SyncMetaData
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncMetaTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i2.$SyncMetaTable,
      i1.SyncMetaData,
      i2.$$SyncMetaTableFilterComposer,
      i2.$$SyncMetaTableOrderingComposer,
      i2.$$SyncMetaTableAnnotationComposer,
      $$SyncMetaTableCreateCompanionBuilder,
      $$SyncMetaTableUpdateCompanionBuilder,
      (
        i1.SyncMetaData,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i2.$SyncMetaTable,
          i1.SyncMetaData
        >,
      ),
      i1.SyncMetaData,
      i0.PrefetchHooks Function()
    >;

class $SyncMetaTable extends i3.SyncMeta
    with i0.TableInfo<$SyncMetaTable, i1.SyncMetaData> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncMetaTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _keyMeta = const i0.VerificationMeta('key');
  @override
  late final i0.GeneratedColumn<String> key = i0.GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _valueMeta = const i0.VerificationMeta(
    'value',
  );
  @override
  late final i0.GeneratedColumn<String> value = i0.GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_meta';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.SyncMetaData> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {key};
  @override
  i1.SyncMetaData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.SyncMetaData(
      key: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $SyncMetaTable createAlias(String alias) {
    return $SyncMetaTable(attachedDatabase, alias);
  }
}

class SyncMetaCompanion extends i0.UpdateCompanion<i1.SyncMetaData> {
  final i0.Value<String> key;
  final i0.Value<String> value;
  final i0.Value<int> rowid;
  const SyncMetaCompanion({
    this.key = const i0.Value.absent(),
    this.value = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  SyncMetaCompanion.insert({
    required String key,
    required String value,
    this.rowid = const i0.Value.absent(),
  }) : key = i0.Value(key),
       value = i0.Value(value);
  static i0.Insertable<i1.SyncMetaData> custom({
    i0.Expression<String>? key,
    i0.Expression<String>? value,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i2.SyncMetaCompanion copyWith({
    i0.Value<String>? key,
    i0.Value<String>? value,
    i0.Value<int>? rowid,
  }) {
    return i2.SyncMetaCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (key.present) {
      map['key'] = i0.Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = i0.Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncMetaCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
