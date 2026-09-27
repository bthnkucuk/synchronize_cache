// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:search_engine/src/tables/search_lookup.drift.dart' as i1;
import 'package:search_engine/src/tables/search_lookup.dart' as i2;
import 'package:drift/src/runtime/query_builder/query_builder.dart' as i3;

typedef $$SearchLookupTableCreateCompanionBuilder =
    i1.SearchLookupCompanion Function({
      i0.Value<int> id,
      required String originalId,
      required String kind,
      required String userId,
      i0.Value<int> generation,
      i0.Value<String?> scope,
      i0.Value<int?> updatedAtMs,
    });
typedef $$SearchLookupTableUpdateCompanionBuilder =
    i1.SearchLookupCompanion Function({
      i0.Value<int> id,
      i0.Value<String> originalId,
      i0.Value<String> kind,
      i0.Value<String> userId,
      i0.Value<int> generation,
      i0.Value<String?> scope,
      i0.Value<int?> updatedAtMs,
    });

class $$SearchLookupTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchLookupTable> {
  $$SearchLookupTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get originalId => $composableBuilder(
    column: $table.originalId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get scope => $composableBuilder(
    column: $table.scope,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get updatedAtMs => $composableBuilder(
    column: $table.updatedAtMs,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$SearchLookupTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchLookupTable> {
  $$SearchLookupTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get originalId => $composableBuilder(
    column: $table.originalId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get scope => $composableBuilder(
    column: $table.scope,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get updatedAtMs => $composableBuilder(
    column: $table.updatedAtMs,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$SearchLookupTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchLookupTable> {
  $$SearchLookupTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<String> get originalId => $composableBuilder(
    column: $table.originalId,
    builder: (column) => column,
  );

  i0.GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  i0.GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  i0.GeneratedColumn<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => column,
  );

  i0.GeneratedColumn<String> get scope =>
      $composableBuilder(column: $table.scope, builder: (column) => column);

  i0.GeneratedColumn<int> get updatedAtMs => $composableBuilder(
    column: $table.updatedAtMs,
    builder: (column) => column,
  );
}

class $$SearchLookupTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$SearchLookupTable,
          i1.SearchLookupData,
          i1.$$SearchLookupTableFilterComposer,
          i1.$$SearchLookupTableOrderingComposer,
          i1.$$SearchLookupTableAnnotationComposer,
          $$SearchLookupTableCreateCompanionBuilder,
          $$SearchLookupTableUpdateCompanionBuilder,
          (
            i1.SearchLookupData,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$SearchLookupTable,
              i1.SearchLookupData
            >,
          ),
          i1.SearchLookupData,
          i0.PrefetchHooks Function()
        > {
  $$SearchLookupTableTableManager(
    i0.GeneratedDatabase db,
    i1.$SearchLookupTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$SearchLookupTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$SearchLookupTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$SearchLookupTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<int> id = const i0.Value.absent(),
                i0.Value<String> originalId = const i0.Value.absent(),
                i0.Value<String> kind = const i0.Value.absent(),
                i0.Value<String> userId = const i0.Value.absent(),
                i0.Value<int> generation = const i0.Value.absent(),
                i0.Value<String?> scope = const i0.Value.absent(),
                i0.Value<int?> updatedAtMs = const i0.Value.absent(),
              }) => i1.SearchLookupCompanion(
                id: id,
                originalId: originalId,
                kind: kind,
                userId: userId,
                generation: generation,
                scope: scope,
                updatedAtMs: updatedAtMs,
              ),
          createCompanionCallback:
              ({
                i0.Value<int> id = const i0.Value.absent(),
                required String originalId,
                required String kind,
                required String userId,
                i0.Value<int> generation = const i0.Value.absent(),
                i0.Value<String?> scope = const i0.Value.absent(),
                i0.Value<int?> updatedAtMs = const i0.Value.absent(),
              }) => i1.SearchLookupCompanion.insert(
                id: id,
                originalId: originalId,
                kind: kind,
                userId: userId,
                generation: generation,
                scope: scope,
                updatedAtMs: updatedAtMs,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$SearchLookupTable, i1.SearchLookupData>(
                    table,
                  ),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$SearchLookupTable,
                    i1.SearchLookupData
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SearchLookupTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$SearchLookupTable,
      i1.SearchLookupData,
      i1.$$SearchLookupTableFilterComposer,
      i1.$$SearchLookupTableOrderingComposer,
      i1.$$SearchLookupTableAnnotationComposer,
      $$SearchLookupTableCreateCompanionBuilder,
      $$SearchLookupTableUpdateCompanionBuilder,
      (
        i1.SearchLookupData,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i1.$SearchLookupTable,
          i1.SearchLookupData
        >,
      ),
      i1.SearchLookupData,
      i0.PrefetchHooks Function()
    >;
i0.Index get idxSearchLookupUserKindScope => i0.Index(
  'idx_search_lookup_user_kind_scope',
  'CREATE INDEX IF NOT EXISTS idx_search_lookup_user_kind_scope ON search_lookup (user_id, kind, scope)',
);

class $SearchLookupTable extends i2.SearchLookup
    with i0.TableInfo<$SearchLookupTable, i1.SearchLookupData> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SearchLookupTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<int> id = i0.GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _originalIdMeta = const i0.VerificationMeta(
    'originalId',
  );
  @override
  late final i0.GeneratedColumn<String> originalId = i0.GeneratedColumn<String>(
    'original_id',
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
  static const i0.VerificationMeta _generationMeta = const i0.VerificationMeta(
    'generation',
  );
  @override
  late final i0.GeneratedColumn<int> generation = i0.GeneratedColumn<int>(
    'generation',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const i3.Constant(0),
  );
  static const i0.VerificationMeta _scopeMeta = const i0.VerificationMeta(
    'scope',
  );
  @override
  late final i0.GeneratedColumn<String> scope = i0.GeneratedColumn<String>(
    'scope',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _updatedAtMsMeta = const i0.VerificationMeta(
    'updatedAtMs',
  );
  @override
  late final i0.GeneratedColumn<int> updatedAtMs = i0.GeneratedColumn<int>(
    'updated_at_ms',
    aliasedName,
    true,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [
    id,
    originalId,
    kind,
    userId,
    generation,
    scope,
    updatedAtMs,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'search_lookup';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.SearchLookupData> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('original_id')) {
      context.handle(
        _originalIdMeta,
        originalId.isAcceptableOrUnknown(data['original_id']!, _originalIdMeta),
      );
    } else if (isInserting) {
      context.missing(_originalIdMeta);
    }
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
    if (data.containsKey('generation')) {
      context.handle(
        _generationMeta,
        generation.isAcceptableOrUnknown(data['generation']!, _generationMeta),
      );
    }
    if (data.containsKey('scope')) {
      context.handle(
        _scopeMeta,
        scope.isAcceptableOrUnknown(data['scope']!, _scopeMeta),
      );
    }
    if (data.containsKey('updated_at_ms')) {
      context.handle(
        _updatedAtMsMeta,
        updatedAtMs.isAcceptableOrUnknown(
          data['updated_at_ms']!,
          _updatedAtMsMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i1.SearchLookupData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.SearchLookupData(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      originalId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}original_id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      generation: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}generation'],
      )!,
      scope: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}scope'],
      ),
      updatedAtMs: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}updated_at_ms'],
      ),
    );
  }

  @override
  $SearchLookupTable createAlias(String alias) {
    return $SearchLookupTable(attachedDatabase, alias);
  }
}

class SearchLookupData extends i0.DataClass
    implements i0.Insertable<i1.SearchLookupData> {
  /// The document's rowid in its FTS5 table — an alias of this table's own
  /// rowid, so SQLite hands it out and it is unique across every document
  /// table at once.
  ///
  /// A batch of documents is written in the order of this column, which is
  /// what keeps FTS5 from writing out a segment in the middle of it.
  final int id;

  /// Id of the row the document was built from.
  final String originalId;

  /// The registered kind the row belongs to, which is also the FTS5 table it
  /// is indexed in.
  final String kind;

  /// Owner of the row, `''` for the documents of a table without a user
  /// column — those belong to everybody who uses the database.
  final String userId;

  /// Which generation of the kind's table the document is in.
  ///
  /// Part of the document's key, which is what lets a rebuild fill its new
  /// generation while the live one keeps answering: a document written into
  /// generation n+1 is a row beside the live one, not a replacement of it.
  /// The swap drops every row that is not of the generation it makes live,
  /// in the transaction that makes it live.
  final int generation;

  /// Value the app declared as `SearchText.scope` (a project id, a folder),
  /// `null` when the kind has no scope column.
  final String? scope;

  /// `updated_at` of the indexed row (ms since epoch, UTC), `null` when the
  /// table has no such column.
  final int? updatedAtMs;
  const SearchLookupData({
    required this.id,
    required this.originalId,
    required this.kind,
    required this.userId,
    required this.generation,
    this.scope,
    this.updatedAtMs,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<int>(id);
    map['original_id'] = i0.Variable<String>(originalId);
    map['kind'] = i0.Variable<String>(kind);
    map['user_id'] = i0.Variable<String>(userId);
    map['generation'] = i0.Variable<int>(generation);
    if (!nullToAbsent || scope != null) {
      map['scope'] = i0.Variable<String>(scope);
    }
    if (!nullToAbsent || updatedAtMs != null) {
      map['updated_at_ms'] = i0.Variable<int>(updatedAtMs);
    }
    return map;
  }

  i1.SearchLookupCompanion toCompanion(bool nullToAbsent) {
    return i1.SearchLookupCompanion(
      id: i0.Value(id),
      originalId: i0.Value(originalId),
      kind: i0.Value(kind),
      userId: i0.Value(userId),
      generation: i0.Value(generation),
      scope: scope == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(scope),
      updatedAtMs: updatedAtMs == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(updatedAtMs),
    );
  }

  factory SearchLookupData.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return SearchLookupData(
      id: serializer.fromJson<int>(json['id']),
      originalId: serializer.fromJson<String>(json['originalId']),
      kind: serializer.fromJson<String>(json['kind']),
      userId: serializer.fromJson<String>(json['userId']),
      generation: serializer.fromJson<int>(json['generation']),
      scope: serializer.fromJson<String?>(json['scope']),
      updatedAtMs: serializer.fromJson<int?>(json['updatedAtMs']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'originalId': serializer.toJson<String>(originalId),
      'kind': serializer.toJson<String>(kind),
      'userId': serializer.toJson<String>(userId),
      'generation': serializer.toJson<int>(generation),
      'scope': serializer.toJson<String?>(scope),
      'updatedAtMs': serializer.toJson<int?>(updatedAtMs),
    };
  }

  i1.SearchLookupData copyWith({
    int? id,
    String? originalId,
    String? kind,
    String? userId,
    int? generation,
    i0.Value<String?> scope = const i0.Value.absent(),
    i0.Value<int?> updatedAtMs = const i0.Value.absent(),
  }) => i1.SearchLookupData(
    id: id ?? this.id,
    originalId: originalId ?? this.originalId,
    kind: kind ?? this.kind,
    userId: userId ?? this.userId,
    generation: generation ?? this.generation,
    scope: scope.present ? scope.value : this.scope,
    updatedAtMs: updatedAtMs.present ? updatedAtMs.value : this.updatedAtMs,
  );
  SearchLookupData copyWithCompanion(i1.SearchLookupCompanion data) {
    return SearchLookupData(
      id: data.id.present ? data.id.value : this.id,
      originalId: data.originalId.present
          ? data.originalId.value
          : this.originalId,
      kind: data.kind.present ? data.kind.value : this.kind,
      userId: data.userId.present ? data.userId.value : this.userId,
      generation: data.generation.present
          ? data.generation.value
          : this.generation,
      scope: data.scope.present ? data.scope.value : this.scope,
      updatedAtMs: data.updatedAtMs.present
          ? data.updatedAtMs.value
          : this.updatedAtMs,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SearchLookupData(')
          ..write('id: $id, ')
          ..write('originalId: $originalId, ')
          ..write('kind: $kind, ')
          ..write('userId: $userId, ')
          ..write('generation: $generation, ')
          ..write('scope: $scope, ')
          ..write('updatedAtMs: $updatedAtMs')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, originalId, kind, userId, generation, scope, updatedAtMs);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.SearchLookupData &&
          other.id == this.id &&
          other.originalId == this.originalId &&
          other.kind == this.kind &&
          other.userId == this.userId &&
          other.generation == this.generation &&
          other.scope == this.scope &&
          other.updatedAtMs == this.updatedAtMs);
}

class SearchLookupCompanion extends i0.UpdateCompanion<i1.SearchLookupData> {
  final i0.Value<int> id;
  final i0.Value<String> originalId;
  final i0.Value<String> kind;
  final i0.Value<String> userId;
  final i0.Value<int> generation;
  final i0.Value<String?> scope;
  final i0.Value<int?> updatedAtMs;
  const SearchLookupCompanion({
    this.id = const i0.Value.absent(),
    this.originalId = const i0.Value.absent(),
    this.kind = const i0.Value.absent(),
    this.userId = const i0.Value.absent(),
    this.generation = const i0.Value.absent(),
    this.scope = const i0.Value.absent(),
    this.updatedAtMs = const i0.Value.absent(),
  });
  SearchLookupCompanion.insert({
    this.id = const i0.Value.absent(),
    required String originalId,
    required String kind,
    required String userId,
    this.generation = const i0.Value.absent(),
    this.scope = const i0.Value.absent(),
    this.updatedAtMs = const i0.Value.absent(),
  }) : originalId = i0.Value(originalId),
       kind = i0.Value(kind),
       userId = i0.Value(userId);
  static i0.Insertable<i1.SearchLookupData> custom({
    i0.Expression<int>? id,
    i0.Expression<String>? originalId,
    i0.Expression<String>? kind,
    i0.Expression<String>? userId,
    i0.Expression<int>? generation,
    i0.Expression<String>? scope,
    i0.Expression<int>? updatedAtMs,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (originalId != null) 'original_id': originalId,
      if (kind != null) 'kind': kind,
      if (userId != null) 'user_id': userId,
      if (generation != null) 'generation': generation,
      if (scope != null) 'scope': scope,
      if (updatedAtMs != null) 'updated_at_ms': updatedAtMs,
    });
  }

  i1.SearchLookupCompanion copyWith({
    i0.Value<int>? id,
    i0.Value<String>? originalId,
    i0.Value<String>? kind,
    i0.Value<String>? userId,
    i0.Value<int>? generation,
    i0.Value<String?>? scope,
    i0.Value<int?>? updatedAtMs,
  }) {
    return i1.SearchLookupCompanion(
      id: id ?? this.id,
      originalId: originalId ?? this.originalId,
      kind: kind ?? this.kind,
      userId: userId ?? this.userId,
      generation: generation ?? this.generation,
      scope: scope ?? this.scope,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<int>(id.value);
    }
    if (originalId.present) {
      map['original_id'] = i0.Variable<String>(originalId.value);
    }
    if (kind.present) {
      map['kind'] = i0.Variable<String>(kind.value);
    }
    if (userId.present) {
      map['user_id'] = i0.Variable<String>(userId.value);
    }
    if (generation.present) {
      map['generation'] = i0.Variable<int>(generation.value);
    }
    if (scope.present) {
      map['scope'] = i0.Variable<String>(scope.value);
    }
    if (updatedAtMs.present) {
      map['updated_at_ms'] = i0.Variable<int>(updatedAtMs.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SearchLookupCompanion(')
          ..write('id: $id, ')
          ..write('originalId: $originalId, ')
          ..write('kind: $kind, ')
          ..write('userId: $userId, ')
          ..write('generation: $generation, ')
          ..write('scope: $scope, ')
          ..write('updatedAtMs: $updatedAtMs')
          ..write(')'))
        .toString();
  }
}

i0.Index get idxSearchLookupDocument => i0.Index(
  'idx_search_lookup_document',
  'CREATE UNIQUE INDEX IF NOT EXISTS idx_search_lookup_document ON search_lookup (kind, user_id, generation, original_id)',
);
