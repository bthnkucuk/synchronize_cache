// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:search_engine/src/tables/search_state.drift.dart' as i1;
import 'package:search_engine/src/tables/search_state.dart' as i2;

typedef $$SearchStateTableCreateCompanionBuilder =
    i1.SearchStateCompanion Function({
      required String userId,
      required String kind,
      required int indexVersion,
      required int backfilledAtMs,
      i0.Value<int> rowid,
    });
typedef $$SearchStateTableUpdateCompanionBuilder =
    i1.SearchStateCompanion Function({
      i0.Value<String> userId,
      i0.Value<String> kind,
      i0.Value<int> indexVersion,
      i0.Value<int> backfilledAtMs,
      i0.Value<int> rowid,
    });

class $$SearchStateTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchStateTable> {
  $$SearchStateTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get indexVersion => $composableBuilder(
    column: $table.indexVersion,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get backfilledAtMs => $composableBuilder(
    column: $table.backfilledAtMs,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$SearchStateTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchStateTable> {
  $$SearchStateTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get indexVersion => $composableBuilder(
    column: $table.indexVersion,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get backfilledAtMs => $composableBuilder(
    column: $table.backfilledAtMs,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$SearchStateTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchStateTable> {
  $$SearchStateTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  i0.GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  i0.GeneratedColumn<int> get indexVersion => $composableBuilder(
    column: $table.indexVersion,
    builder: (column) => column,
  );

  i0.GeneratedColumn<int> get backfilledAtMs => $composableBuilder(
    column: $table.backfilledAtMs,
    builder: (column) => column,
  );
}

class $$SearchStateTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$SearchStateTable,
          i1.SearchStateRow,
          i1.$$SearchStateTableFilterComposer,
          i1.$$SearchStateTableOrderingComposer,
          i1.$$SearchStateTableAnnotationComposer,
          $$SearchStateTableCreateCompanionBuilder,
          $$SearchStateTableUpdateCompanionBuilder,
          (
            i1.SearchStateRow,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$SearchStateTable,
              i1.SearchStateRow
            >,
          ),
          i1.SearchStateRow,
          i0.PrefetchHooks Function()
        > {
  $$SearchStateTableTableManager(
    i0.GeneratedDatabase db,
    i1.$SearchStateTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$SearchStateTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$SearchStateTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$SearchStateTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> userId = const i0.Value.absent(),
                i0.Value<String> kind = const i0.Value.absent(),
                i0.Value<int> indexVersion = const i0.Value.absent(),
                i0.Value<int> backfilledAtMs = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.SearchStateCompanion(
                userId: userId,
                kind: kind,
                indexVersion: indexVersion,
                backfilledAtMs: backfilledAtMs,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String userId,
                required String kind,
                required int indexVersion,
                required int backfilledAtMs,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.SearchStateCompanion.insert(
                userId: userId,
                kind: kind,
                indexVersion: indexVersion,
                backfilledAtMs: backfilledAtMs,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$SearchStateTable, i1.SearchStateRow>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$SearchStateTable,
                    i1.SearchStateRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SearchStateTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$SearchStateTable,
      i1.SearchStateRow,
      i1.$$SearchStateTableFilterComposer,
      i1.$$SearchStateTableOrderingComposer,
      i1.$$SearchStateTableAnnotationComposer,
      $$SearchStateTableCreateCompanionBuilder,
      $$SearchStateTableUpdateCompanionBuilder,
      (
        i1.SearchStateRow,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i1.$SearchStateTable,
          i1.SearchStateRow
        >,
      ),
      i1.SearchStateRow,
      i0.PrefetchHooks Function()
    >;

class $SearchStateTable extends i2.SearchState
    with i0.TableInfo<$SearchStateTable, i1.SearchStateRow> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SearchStateTable(this.attachedDatabase, [this._alias]);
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
  static const i0.VerificationMeta _indexVersionMeta =
      const i0.VerificationMeta('indexVersion');
  @override
  late final i0.GeneratedColumn<int> indexVersion = i0.GeneratedColumn<int>(
    'index_version',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _backfilledAtMsMeta =
      const i0.VerificationMeta('backfilledAtMs');
  @override
  late final i0.GeneratedColumn<int> backfilledAtMs = i0.GeneratedColumn<int>(
    'backfilled_at_ms',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [
    userId,
    kind,
    indexVersion,
    backfilledAtMs,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'search_state';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.SearchStateRow> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('index_version')) {
      context.handle(
        _indexVersionMeta,
        indexVersion.isAcceptableOrUnknown(
          data['index_version']!,
          _indexVersionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_indexVersionMeta);
    }
    if (data.containsKey('backfilled_at_ms')) {
      context.handle(
        _backfilledAtMsMeta,
        backfilledAtMs.isAcceptableOrUnknown(
          data['backfilled_at_ms']!,
          _backfilledAtMsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_backfilledAtMsMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {userId, kind};
  @override
  i1.SearchStateRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.SearchStateRow(
      userId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      indexVersion: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}index_version'],
      )!,
      backfilledAtMs: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}backfilled_at_ms'],
      )!,
    );
  }

  @override
  $SearchStateTable createAlias(String alias) {
    return $SearchStateTable(attachedDatabase, alias);
  }
}

class SearchStateRow extends i0.DataClass
    implements i0.Insertable<i1.SearchStateRow> {
  /// Owner of the indexed rows, `''` when the table has no user column.
  final String userId;

  /// Registered kind.
  final String kind;

  /// `SearchConfig.indexVersion` the documents were built with.
  final int indexVersion;

  /// When the last backfill of this pair finished (ms since epoch, UTC).
  final int backfilledAtMs;
  const SearchStateRow({
    required this.userId,
    required this.kind,
    required this.indexVersion,
    required this.backfilledAtMs,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['user_id'] = i0.Variable<String>(userId);
    map['kind'] = i0.Variable<String>(kind);
    map['index_version'] = i0.Variable<int>(indexVersion);
    map['backfilled_at_ms'] = i0.Variable<int>(backfilledAtMs);
    return map;
  }

  i1.SearchStateCompanion toCompanion(bool nullToAbsent) {
    return i1.SearchStateCompanion(
      userId: i0.Value(userId),
      kind: i0.Value(kind),
      indexVersion: i0.Value(indexVersion),
      backfilledAtMs: i0.Value(backfilledAtMs),
    );
  }

  factory SearchStateRow.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return SearchStateRow(
      userId: serializer.fromJson<String>(json['userId']),
      kind: serializer.fromJson<String>(json['kind']),
      indexVersion: serializer.fromJson<int>(json['indexVersion']),
      backfilledAtMs: serializer.fromJson<int>(json['backfilledAtMs']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'userId': serializer.toJson<String>(userId),
      'kind': serializer.toJson<String>(kind),
      'indexVersion': serializer.toJson<int>(indexVersion),
      'backfilledAtMs': serializer.toJson<int>(backfilledAtMs),
    };
  }

  i1.SearchStateRow copyWith({
    String? userId,
    String? kind,
    int? indexVersion,
    int? backfilledAtMs,
  }) => i1.SearchStateRow(
    userId: userId ?? this.userId,
    kind: kind ?? this.kind,
    indexVersion: indexVersion ?? this.indexVersion,
    backfilledAtMs: backfilledAtMs ?? this.backfilledAtMs,
  );
  SearchStateRow copyWithCompanion(i1.SearchStateCompanion data) {
    return SearchStateRow(
      userId: data.userId.present ? data.userId.value : this.userId,
      kind: data.kind.present ? data.kind.value : this.kind,
      indexVersion: data.indexVersion.present
          ? data.indexVersion.value
          : this.indexVersion,
      backfilledAtMs: data.backfilledAtMs.present
          ? data.backfilledAtMs.value
          : this.backfilledAtMs,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SearchStateRow(')
          ..write('userId: $userId, ')
          ..write('kind: $kind, ')
          ..write('indexVersion: $indexVersion, ')
          ..write('backfilledAtMs: $backfilledAtMs')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(userId, kind, indexVersion, backfilledAtMs);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.SearchStateRow &&
          other.userId == this.userId &&
          other.kind == this.kind &&
          other.indexVersion == this.indexVersion &&
          other.backfilledAtMs == this.backfilledAtMs);
}

class SearchStateCompanion extends i0.UpdateCompanion<i1.SearchStateRow> {
  final i0.Value<String> userId;
  final i0.Value<String> kind;
  final i0.Value<int> indexVersion;
  final i0.Value<int> backfilledAtMs;
  final i0.Value<int> rowid;
  const SearchStateCompanion({
    this.userId = const i0.Value.absent(),
    this.kind = const i0.Value.absent(),
    this.indexVersion = const i0.Value.absent(),
    this.backfilledAtMs = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  SearchStateCompanion.insert({
    required String userId,
    required String kind,
    required int indexVersion,
    required int backfilledAtMs,
    this.rowid = const i0.Value.absent(),
  }) : userId = i0.Value(userId),
       kind = i0.Value(kind),
       indexVersion = i0.Value(indexVersion),
       backfilledAtMs = i0.Value(backfilledAtMs);
  static i0.Insertable<i1.SearchStateRow> custom({
    i0.Expression<String>? userId,
    i0.Expression<String>? kind,
    i0.Expression<int>? indexVersion,
    i0.Expression<int>? backfilledAtMs,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (userId != null) 'user_id': userId,
      if (kind != null) 'kind': kind,
      if (indexVersion != null) 'index_version': indexVersion,
      if (backfilledAtMs != null) 'backfilled_at_ms': backfilledAtMs,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.SearchStateCompanion copyWith({
    i0.Value<String>? userId,
    i0.Value<String>? kind,
    i0.Value<int>? indexVersion,
    i0.Value<int>? backfilledAtMs,
    i0.Value<int>? rowid,
  }) {
    return i1.SearchStateCompanion(
      userId: userId ?? this.userId,
      kind: kind ?? this.kind,
      indexVersion: indexVersion ?? this.indexVersion,
      backfilledAtMs: backfilledAtMs ?? this.backfilledAtMs,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (userId.present) {
      map['user_id'] = i0.Variable<String>(userId.value);
    }
    if (kind.present) {
      map['kind'] = i0.Variable<String>(kind.value);
    }
    if (indexVersion.present) {
      map['index_version'] = i0.Variable<int>(indexVersion.value);
    }
    if (backfilledAtMs.present) {
      map['backfilled_at_ms'] = i0.Variable<int>(backfilledAtMs.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SearchStateCompanion(')
          ..write('userId: $userId, ')
          ..write('kind: $kind, ')
          ..write('indexVersion: $indexVersion, ')
          ..write('backfilledAtMs: $backfilledAtMs, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
