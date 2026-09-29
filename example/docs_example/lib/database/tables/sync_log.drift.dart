// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:docs_example/database/tables/sync_log.drift.dart' as i1;
import 'package:docs_example/database/tables/sync_log.dart' as i2;

typedef $$SyncLogRunsTableCreateCompanionBuilder =
    i1.SyncLogRunsCompanion Function({
      required String id,
      required DateTime startedAt,
      required String body,
      i0.Value<int> rowid,
    });
typedef $$SyncLogRunsTableUpdateCompanionBuilder =
    i1.SyncLogRunsCompanion Function({
      i0.Value<String> id,
      i0.Value<DateTime> startedAt,
      i0.Value<String> body,
      i0.Value<int> rowid,
    });

class $$SyncLogRunsTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SyncLogRunsTable> {
  $$SyncLogRunsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$SyncLogRunsTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SyncLogRunsTable> {
  $$SyncLogRunsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$SyncLogRunsTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SyncLogRunsTable> {
  $$SyncLogRunsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  i0.GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);
}

class $$SyncLogRunsTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$SyncLogRunsTable,
          i1.StoredSyncRun,
          i1.$$SyncLogRunsTableFilterComposer,
          i1.$$SyncLogRunsTableOrderingComposer,
          i1.$$SyncLogRunsTableAnnotationComposer,
          $$SyncLogRunsTableCreateCompanionBuilder,
          $$SyncLogRunsTableUpdateCompanionBuilder,
          (
            i1.StoredSyncRun,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$SyncLogRunsTable,
              i1.StoredSyncRun
            >,
          ),
          i1.StoredSyncRun,
          i0.PrefetchHooks Function()
        > {
  $$SyncLogRunsTableTableManager(
    i0.GeneratedDatabase db,
    i1.$SyncLogRunsTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$SyncLogRunsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$SyncLogRunsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$SyncLogRunsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<DateTime> startedAt = const i0.Value.absent(),
                i0.Value<String> body = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.SyncLogRunsCompanion(
                id: id,
                startedAt: startedAt,
                body: body,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required DateTime startedAt,
                required String body,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.SyncLogRunsCompanion.insert(
                id: id,
                startedAt: startedAt,
                body: body,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$SyncLogRunsTable, i1.StoredSyncRun>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$SyncLogRunsTable,
                    i1.StoredSyncRun
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncLogRunsTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$SyncLogRunsTable,
      i1.StoredSyncRun,
      i1.$$SyncLogRunsTableFilterComposer,
      i1.$$SyncLogRunsTableOrderingComposer,
      i1.$$SyncLogRunsTableAnnotationComposer,
      $$SyncLogRunsTableCreateCompanionBuilder,
      $$SyncLogRunsTableUpdateCompanionBuilder,
      (
        i1.StoredSyncRun,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i1.$SyncLogRunsTable,
          i1.StoredSyncRun
        >,
      ),
      i1.StoredSyncRun,
      i0.PrefetchHooks Function()
    >;
i0.Index get idxSyncLogStartedAt => i0.Index(
  'idx_sync_log_started_at',
  'CREATE INDEX IF NOT EXISTS idx_sync_log_started_at ON sync_log (started_at)',
);

class $SyncLogRunsTable extends i2.SyncLogRuns
    with i0.TableInfo<$SyncLogRunsTable, i1.StoredSyncRun> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncLogRunsTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _startedAtMeta = const i0.VerificationMeta(
    'startedAt',
  );
  @override
  late final i0.GeneratedColumn<DateTime> startedAt =
      i0.GeneratedColumn<DateTime>(
        'started_at',
        aliasedName,
        false,
        type: i0.DriftSqlType.dateTime,
        requiredDuringInsert: true,
      );
  static const i0.VerificationMeta _bodyMeta = const i0.VerificationMeta(
    'body',
  );
  @override
  late final i0.GeneratedColumn<String> body = i0.GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [id, startedAt, body];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_log';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.StoredSyncRun> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('started_at')) {
      context.handle(
        _startedAtMeta,
        startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i1.StoredSyncRun map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.StoredSyncRun(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      startedAt: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}started_at'],
      )!,
      body: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
    );
  }

  @override
  $SyncLogRunsTable createAlias(String alias) {
    return $SyncLogRunsTable(attachedDatabase, alias);
  }
}

class StoredSyncRun extends i0.DataClass
    implements i0.Insertable<i1.StoredSyncRun> {
  /// The run's id, a UUID v7: `/app/sync-log/<id>`.
  final String id;

  /// When the run started.
  final DateTime startedAt;

  /// The run, as `SyncRun.toJson` writes it.
  final String body;
  const StoredSyncRun({
    required this.id,
    required this.startedAt,
    required this.body,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    map['started_at'] = i0.Variable<DateTime>(startedAt);
    map['body'] = i0.Variable<String>(body);
    return map;
  }

  i1.SyncLogRunsCompanion toCompanion(bool nullToAbsent) {
    return i1.SyncLogRunsCompanion(
      id: i0.Value(id),
      startedAt: i0.Value(startedAt),
      body: i0.Value(body),
    );
  }

  factory StoredSyncRun.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return StoredSyncRun(
      id: serializer.fromJson<String>(json['id']),
      startedAt: serializer.fromJson<DateTime>(json['startedAt']),
      body: serializer.fromJson<String>(json['body']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'startedAt': serializer.toJson<DateTime>(startedAt),
      'body': serializer.toJson<String>(body),
    };
  }

  i1.StoredSyncRun copyWith({String? id, DateTime? startedAt, String? body}) =>
      i1.StoredSyncRun(
        id: id ?? this.id,
        startedAt: startedAt ?? this.startedAt,
        body: body ?? this.body,
      );
  StoredSyncRun copyWithCompanion(i1.SyncLogRunsCompanion data) {
    return StoredSyncRun(
      id: data.id.present ? data.id.value : this.id,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      body: data.body.present ? data.body.value : this.body,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StoredSyncRun(')
          ..write('id: $id, ')
          ..write('startedAt: $startedAt, ')
          ..write('body: $body')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, startedAt, body);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.StoredSyncRun &&
          other.id == this.id &&
          other.startedAt == this.startedAt &&
          other.body == this.body);
}

class SyncLogRunsCompanion extends i0.UpdateCompanion<i1.StoredSyncRun> {
  final i0.Value<String> id;
  final i0.Value<DateTime> startedAt;
  final i0.Value<String> body;
  final i0.Value<int> rowid;
  const SyncLogRunsCompanion({
    this.id = const i0.Value.absent(),
    this.startedAt = const i0.Value.absent(),
    this.body = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  SyncLogRunsCompanion.insert({
    required String id,
    required DateTime startedAt,
    required String body,
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id),
       startedAt = i0.Value(startedAt),
       body = i0.Value(body);
  static i0.Insertable<i1.StoredSyncRun> custom({
    i0.Expression<String>? id,
    i0.Expression<DateTime>? startedAt,
    i0.Expression<String>? body,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (startedAt != null) 'started_at': startedAt,
      if (body != null) 'body': body,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.SyncLogRunsCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<DateTime>? startedAt,
    i0.Value<String>? body,
    i0.Value<int>? rowid,
  }) {
    return i1.SyncLogRunsCompanion(
      id: id ?? this.id,
      startedAt: startedAt ?? this.startedAt,
      body: body ?? this.body,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (startedAt.present) {
      map['started_at'] = i0.Variable<DateTime>(startedAt.value);
    }
    if (body.present) {
      map['body'] = i0.Variable<String>(body.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncLogRunsCompanion(')
          ..write('id: $id, ')
          ..write('startedAt: $startedAt, ')
          ..write('body: $body, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
