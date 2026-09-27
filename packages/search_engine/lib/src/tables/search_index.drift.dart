// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:search_engine/src/tables/search_index.drift.dart' as i1;
import 'package:search_engine/src/tables/search_index.dart' as i2;

typedef $$SearchIndexTableCreateCompanionBuilder =
    i1.SearchIndexCompanion Function({
      required String kind,
      required String userId,
      required int liveGeneration,
      i0.Value<int?> buildingGeneration,
      required int storageVersion,
      i0.Value<int> rowid,
    });
typedef $$SearchIndexTableUpdateCompanionBuilder =
    i1.SearchIndexCompanion Function({
      i0.Value<String> kind,
      i0.Value<String> userId,
      i0.Value<int> liveGeneration,
      i0.Value<int?> buildingGeneration,
      i0.Value<int> storageVersion,
      i0.Value<int> rowid,
    });

class $$SearchIndexTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchIndexTable> {
  $$SearchIndexTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get liveGeneration => $composableBuilder(
    column: $table.liveGeneration,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get buildingGeneration => $composableBuilder(
    column: $table.buildingGeneration,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get storageVersion => $composableBuilder(
    column: $table.storageVersion,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$SearchIndexTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchIndexTable> {
  $$SearchIndexTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get liveGeneration => $composableBuilder(
    column: $table.liveGeneration,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get buildingGeneration => $composableBuilder(
    column: $table.buildingGeneration,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get storageVersion => $composableBuilder(
    column: $table.storageVersion,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$SearchIndexTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchIndexTable> {
  $$SearchIndexTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  i0.GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  i0.GeneratedColumn<int> get liveGeneration => $composableBuilder(
    column: $table.liveGeneration,
    builder: (column) => column,
  );

  i0.GeneratedColumn<int> get buildingGeneration => $composableBuilder(
    column: $table.buildingGeneration,
    builder: (column) => column,
  );

  i0.GeneratedColumn<int> get storageVersion => $composableBuilder(
    column: $table.storageVersion,
    builder: (column) => column,
  );
}

class $$SearchIndexTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$SearchIndexTable,
          i1.SearchIndexRow,
          i1.$$SearchIndexTableFilterComposer,
          i1.$$SearchIndexTableOrderingComposer,
          i1.$$SearchIndexTableAnnotationComposer,
          $$SearchIndexTableCreateCompanionBuilder,
          $$SearchIndexTableUpdateCompanionBuilder,
          (
            i1.SearchIndexRow,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$SearchIndexTable,
              i1.SearchIndexRow
            >,
          ),
          i1.SearchIndexRow,
          i0.PrefetchHooks Function()
        > {
  $$SearchIndexTableTableManager(
    i0.GeneratedDatabase db,
    i1.$SearchIndexTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$SearchIndexTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$SearchIndexTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$SearchIndexTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> kind = const i0.Value.absent(),
                i0.Value<String> userId = const i0.Value.absent(),
                i0.Value<int> liveGeneration = const i0.Value.absent(),
                i0.Value<int?> buildingGeneration = const i0.Value.absent(),
                i0.Value<int> storageVersion = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.SearchIndexCompanion(
                kind: kind,
                userId: userId,
                liveGeneration: liveGeneration,
                buildingGeneration: buildingGeneration,
                storageVersion: storageVersion,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String kind,
                required String userId,
                required int liveGeneration,
                i0.Value<int?> buildingGeneration = const i0.Value.absent(),
                required int storageVersion,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.SearchIndexCompanion.insert(
                kind: kind,
                userId: userId,
                liveGeneration: liveGeneration,
                buildingGeneration: buildingGeneration,
                storageVersion: storageVersion,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$SearchIndexTable, i1.SearchIndexRow>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$SearchIndexTable,
                    i1.SearchIndexRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SearchIndexTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$SearchIndexTable,
      i1.SearchIndexRow,
      i1.$$SearchIndexTableFilterComposer,
      i1.$$SearchIndexTableOrderingComposer,
      i1.$$SearchIndexTableAnnotationComposer,
      $$SearchIndexTableCreateCompanionBuilder,
      $$SearchIndexTableUpdateCompanionBuilder,
      (
        i1.SearchIndexRow,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i1.$SearchIndexTable,
          i1.SearchIndexRow
        >,
      ),
      i1.SearchIndexRow,
      i0.PrefetchHooks Function()
    >;

class $SearchIndexTable extends i2.SearchIndex
    with i0.TableInfo<$SearchIndexTable, i1.SearchIndexRow> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SearchIndexTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _kindMeta = const i0.VerificationMeta(
    'kind',
  );
  @override
  late final i0.GeneratedColumn<String> kind = i0.GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _userIdMeta = const i0.VerificationMeta(
    'userId',
  );
  @override
  late final i0.GeneratedColumn<String> userId = i0.GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _liveGenerationMeta =
      const i0.VerificationMeta('liveGeneration');
  @override
  late final i0.GeneratedColumn<int> liveGeneration = i0.GeneratedColumn<int>(
    'live_generation',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _buildingGenerationMeta =
      const i0.VerificationMeta('buildingGeneration');
  @override
  late final i0.GeneratedColumn<int> buildingGeneration =
      i0.GeneratedColumn<int>(
        'building_generation',
        aliasedName,
        true,
        type: i0.DriftSqlType.int,
        requiredDuringInsert: false,
      );
  static const i0.VerificationMeta _storageVersionMeta =
      const i0.VerificationMeta('storageVersion');
  @override
  late final i0.GeneratedColumn<int> storageVersion = i0.GeneratedColumn<int>(
    'storage_version',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [
    kind,
    userId,
    liveGeneration,
    buildingGeneration,
    storageVersion,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'search_index';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.SearchIndexRow> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('live_generation')) {
      context.handle(
        _liveGenerationMeta,
        liveGeneration.isAcceptableOrUnknown(
          data['live_generation']!,
          _liveGenerationMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_liveGenerationMeta);
    }
    if (data.containsKey('building_generation')) {
      context.handle(
        _buildingGenerationMeta,
        buildingGeneration.isAcceptableOrUnknown(
          data['building_generation']!,
          _buildingGenerationMeta,
        ),
      );
    }
    if (data.containsKey('storage_version')) {
      context.handle(
        _storageVersionMeta,
        storageVersion.isAcceptableOrUnknown(
          data['storage_version']!,
          _storageVersionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_storageVersionMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {kind, userId};
  @override
  i1.SearchIndexRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.SearchIndexRow(
      kind: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      liveGeneration: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}live_generation'],
      )!,
      buildingGeneration: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}building_generation'],
      ),
      storageVersion: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}storage_version'],
      )!,
    );
  }

  @override
  $SearchIndexTable createAlias(String alias) {
    return $SearchIndexTable(attachedDatabase, alias);
  }
}

class SearchIndexRow extends i0.DataClass
    implements i0.Insertable<i1.SearchIndexRow> {
  /// The registered kind.
  final String kind;

  /// The user whose documents the table holds; `''` for the shared ones.
  final String userId;

  /// The generation queries read: `global_search__<kind>__<user>__g<n>`.
  final int liveGeneration;

  /// The generation a rebuild is filling, `null` when none is running. A
  /// rebuild that was interrupted leaves this set; the next `start()` throws
  /// that table away and begins again, while the live one keeps answering.
  final int? buildingGeneration;

  /// The layout and tokenizer this package wrote the table with. When a new
  /// version of the package changes them, the kind is rebuilt silently.
  final int storageVersion;
  const SearchIndexRow({
    required this.kind,
    required this.userId,
    required this.liveGeneration,
    this.buildingGeneration,
    required this.storageVersion,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['kind'] = i0.Variable<String>(kind);
    map['user_id'] = i0.Variable<String>(userId);
    map['live_generation'] = i0.Variable<int>(liveGeneration);
    if (!nullToAbsent || buildingGeneration != null) {
      map['building_generation'] = i0.Variable<int>(buildingGeneration);
    }
    map['storage_version'] = i0.Variable<int>(storageVersion);
    return map;
  }

  i1.SearchIndexCompanion toCompanion(bool nullToAbsent) {
    return i1.SearchIndexCompanion(
      kind: i0.Value(kind),
      userId: i0.Value(userId),
      liveGeneration: i0.Value(liveGeneration),
      buildingGeneration: buildingGeneration == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(buildingGeneration),
      storageVersion: i0.Value(storageVersion),
    );
  }

  factory SearchIndexRow.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return SearchIndexRow(
      kind: serializer.fromJson<String>(json['kind']),
      userId: serializer.fromJson<String>(json['userId']),
      liveGeneration: serializer.fromJson<int>(json['liveGeneration']),
      buildingGeneration: serializer.fromJson<int?>(json['buildingGeneration']),
      storageVersion: serializer.fromJson<int>(json['storageVersion']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'kind': serializer.toJson<String>(kind),
      'userId': serializer.toJson<String>(userId),
      'liveGeneration': serializer.toJson<int>(liveGeneration),
      'buildingGeneration': serializer.toJson<int?>(buildingGeneration),
      'storageVersion': serializer.toJson<int>(storageVersion),
    };
  }

  i1.SearchIndexRow copyWith({
    String? kind,
    String? userId,
    int? liveGeneration,
    i0.Value<int?> buildingGeneration = const i0.Value.absent(),
    int? storageVersion,
  }) => i1.SearchIndexRow(
    kind: kind ?? this.kind,
    userId: userId ?? this.userId,
    liveGeneration: liveGeneration ?? this.liveGeneration,
    buildingGeneration: buildingGeneration.present
        ? buildingGeneration.value
        : this.buildingGeneration,
    storageVersion: storageVersion ?? this.storageVersion,
  );
  SearchIndexRow copyWithCompanion(i1.SearchIndexCompanion data) {
    return SearchIndexRow(
      kind: data.kind.present ? data.kind.value : this.kind,
      userId: data.userId.present ? data.userId.value : this.userId,
      liveGeneration: data.liveGeneration.present
          ? data.liveGeneration.value
          : this.liveGeneration,
      buildingGeneration: data.buildingGeneration.present
          ? data.buildingGeneration.value
          : this.buildingGeneration,
      storageVersion: data.storageVersion.present
          ? data.storageVersion.value
          : this.storageVersion,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SearchIndexRow(')
          ..write('kind: $kind, ')
          ..write('userId: $userId, ')
          ..write('liveGeneration: $liveGeneration, ')
          ..write('buildingGeneration: $buildingGeneration, ')
          ..write('storageVersion: $storageVersion')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    kind,
    userId,
    liveGeneration,
    buildingGeneration,
    storageVersion,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.SearchIndexRow &&
          other.kind == this.kind &&
          other.userId == this.userId &&
          other.liveGeneration == this.liveGeneration &&
          other.buildingGeneration == this.buildingGeneration &&
          other.storageVersion == this.storageVersion);
}

class SearchIndexCompanion extends i0.UpdateCompanion<i1.SearchIndexRow> {
  final i0.Value<String> kind;
  final i0.Value<String> userId;
  final i0.Value<int> liveGeneration;
  final i0.Value<int?> buildingGeneration;
  final i0.Value<int> storageVersion;
  final i0.Value<int> rowid;
  const SearchIndexCompanion({
    this.kind = const i0.Value.absent(),
    this.userId = const i0.Value.absent(),
    this.liveGeneration = const i0.Value.absent(),
    this.buildingGeneration = const i0.Value.absent(),
    this.storageVersion = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  SearchIndexCompanion.insert({
    required String kind,
    required String userId,
    required int liveGeneration,
    this.buildingGeneration = const i0.Value.absent(),
    required int storageVersion,
    this.rowid = const i0.Value.absent(),
  }) : kind = i0.Value(kind),
       userId = i0.Value(userId),
       liveGeneration = i0.Value(liveGeneration),
       storageVersion = i0.Value(storageVersion);
  static i0.Insertable<i1.SearchIndexRow> custom({
    i0.Expression<String>? kind,
    i0.Expression<String>? userId,
    i0.Expression<int>? liveGeneration,
    i0.Expression<int>? buildingGeneration,
    i0.Expression<int>? storageVersion,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (kind != null) 'kind': kind,
      if (userId != null) 'user_id': userId,
      if (liveGeneration != null) 'live_generation': liveGeneration,
      if (buildingGeneration != null) 'building_generation': buildingGeneration,
      if (storageVersion != null) 'storage_version': storageVersion,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.SearchIndexCompanion copyWith({
    i0.Value<String>? kind,
    i0.Value<String>? userId,
    i0.Value<int>? liveGeneration,
    i0.Value<int?>? buildingGeneration,
    i0.Value<int>? storageVersion,
    i0.Value<int>? rowid,
  }) {
    return i1.SearchIndexCompanion(
      kind: kind ?? this.kind,
      userId: userId ?? this.userId,
      liveGeneration: liveGeneration ?? this.liveGeneration,
      buildingGeneration: buildingGeneration ?? this.buildingGeneration,
      storageVersion: storageVersion ?? this.storageVersion,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (kind.present) {
      map['kind'] = i0.Variable<String>(kind.value);
    }
    if (userId.present) {
      map['user_id'] = i0.Variable<String>(userId.value);
    }
    if (liveGeneration.present) {
      map['live_generation'] = i0.Variable<int>(liveGeneration.value);
    }
    if (buildingGeneration.present) {
      map['building_generation'] = i0.Variable<int>(buildingGeneration.value);
    }
    if (storageVersion.present) {
      map['storage_version'] = i0.Variable<int>(storageVersion.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SearchIndexCompanion(')
          ..write('kind: $kind, ')
          ..write('userId: $userId, ')
          ..write('liveGeneration: $liveGeneration, ')
          ..write('buildingGeneration: $buildingGeneration, ')
          ..write('storageVersion: $storageVersion, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
