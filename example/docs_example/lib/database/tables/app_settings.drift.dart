// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:docs_example/database/tables/app_settings.drift.dart' as i1;
import 'package:docs_example/database/tables/app_settings.dart' as i2;

typedef $$AppSettingsTableCreateCompanionBuilder =
    i1.AppSettingsCompanion Function({
      required String key,
      required String value,
      i0.Value<int> rowid,
    });
typedef $$AppSettingsTableUpdateCompanionBuilder =
    i1.AppSettingsCompanion Function({
      i0.Value<String> key,
      i0.Value<String> value,
      i0.Value<int> rowid,
    });

class $$AppSettingsTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$AppSettingsTable> {
  $$AppSettingsTableFilterComposer({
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

class $$AppSettingsTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$AppSettingsTable> {
  $$AppSettingsTableOrderingComposer({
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

class $$AppSettingsTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$AppSettingsTable> {
  $$AppSettingsTableAnnotationComposer({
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

class $$AppSettingsTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$AppSettingsTable,
          i1.AppSetting,
          i1.$$AppSettingsTableFilterComposer,
          i1.$$AppSettingsTableOrderingComposer,
          i1.$$AppSettingsTableAnnotationComposer,
          $$AppSettingsTableCreateCompanionBuilder,
          $$AppSettingsTableUpdateCompanionBuilder,
          (
            i1.AppSetting,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$AppSettingsTable,
              i1.AppSetting
            >,
          ),
          i1.AppSetting,
          i0.PrefetchHooks Function()
        > {
  $$AppSettingsTableTableManager(
    i0.GeneratedDatabase db,
    i1.$AppSettingsTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$AppSettingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$AppSettingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$AppSettingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            i0.Value<String> key = const i0.Value.absent(),
            i0.Value<String> value = const i0.Value.absent(),
            i0.Value<int> rowid = const i0.Value.absent(),
          }) => i1.AppSettingsCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback:
              ({
                required String key,
                required String value,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.AppSettingsCompanion.insert(
                key: key,
                value: value,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$AppSettingsTable, i1.AppSetting>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$AppSettingsTable,
                    i1.AppSetting
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AppSettingsTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$AppSettingsTable,
      i1.AppSetting,
      i1.$$AppSettingsTableFilterComposer,
      i1.$$AppSettingsTableOrderingComposer,
      i1.$$AppSettingsTableAnnotationComposer,
      $$AppSettingsTableCreateCompanionBuilder,
      $$AppSettingsTableUpdateCompanionBuilder,
      (
        i1.AppSetting,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i1.$AppSettingsTable,
          i1.AppSetting
        >,
      ),
      i1.AppSetting,
      i0.PrefetchHooks Function()
    >;

class $AppSettingsTable extends i2.AppSettings
    with i0.TableInfo<$AppSettingsTable, i1.AppSetting> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AppSettingsTable(this.attachedDatabase, [this._alias]);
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
  static const String $name = 'app_settings';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.AppSetting> instance, {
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
  i1.AppSetting map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.AppSetting(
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
  $AppSettingsTable createAlias(String alias) {
    return $AppSettingsTable(attachedDatabase, alias);
  }
}

class AppSetting extends i0.DataClass implements i0.Insertable<i1.AppSetting> {
  final String key;
  final String value;
  const AppSetting({required this.key, required this.value});
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['key'] = i0.Variable<String>(key);
    map['value'] = i0.Variable<String>(value);
    return map;
  }

  i1.AppSettingsCompanion toCompanion(bool nullToAbsent) {
    return i1.AppSettingsCompanion(key: i0.Value(key), value: i0.Value(value));
  }

  factory AppSetting.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return AppSetting(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  i1.AppSetting copyWith({String? key, String? value}) =>
      i1.AppSetting(key: key ?? this.key, value: value ?? this.value);
  AppSetting copyWithCompanion(i1.AppSettingsCompanion data) {
    return AppSetting(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AppSetting(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.AppSetting &&
          other.key == this.key &&
          other.value == this.value);
}

class AppSettingsCompanion extends i0.UpdateCompanion<i1.AppSetting> {
  final i0.Value<String> key;
  final i0.Value<String> value;
  final i0.Value<int> rowid;
  const AppSettingsCompanion({
    this.key = const i0.Value.absent(),
    this.value = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  AppSettingsCompanion.insert({
    required String key,
    required String value,
    this.rowid = const i0.Value.absent(),
  }) : key = i0.Value(key),
       value = i0.Value(value);
  static i0.Insertable<i1.AppSetting> custom({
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

  i1.AppSettingsCompanion copyWith({
    i0.Value<String>? key,
    i0.Value<String>? value,
    i0.Value<int>? rowid,
  }) {
    return i1.AppSettingsCompanion(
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
    return (StringBuffer('AppSettingsCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
