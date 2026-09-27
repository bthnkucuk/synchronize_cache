// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:search_engine/src/tables/search_queue.drift.dart' as i1;
import 'package:search_engine/src/tables/search_queue.dart' as i2;
import 'package:drift/src/runtime/query_builder/query_builder.dart' as i3;

typedef $$SearchQueueTableCreateCompanionBuilder =
    i1.SearchQueueCompanion Function({
      required String kind,
      required String entityId,
      required String userId,
      required int seq,
      required int enqueuedAtMs,
      i0.Value<int> tryCount,
      i0.Value<String?> lastError,
      i0.Value<int?> lastTriedAtMs,
      i0.Value<int?> nextAttemptAtMs,
      i0.Value<bool> contentPending,
      i0.Value<int> rowid,
    });
typedef $$SearchQueueTableUpdateCompanionBuilder =
    i1.SearchQueueCompanion Function({
      i0.Value<String> kind,
      i0.Value<String> entityId,
      i0.Value<String> userId,
      i0.Value<int> seq,
      i0.Value<int> enqueuedAtMs,
      i0.Value<int> tryCount,
      i0.Value<String?> lastError,
      i0.Value<int?> lastTriedAtMs,
      i0.Value<int?> nextAttemptAtMs,
      i0.Value<bool> contentPending,
      i0.Value<int> rowid,
    });

class $$SearchQueueTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchQueueTable> {
  $$SearchQueueTableFilterComposer({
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

  i0.ColumnFilters<String> get entityId => $composableBuilder(
    column: $table.entityId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get seq => $composableBuilder(
    column: $table.seq,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get enqueuedAtMs => $composableBuilder(
    column: $table.enqueuedAtMs,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get tryCount => $composableBuilder(
    column: $table.tryCount,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get lastError => $composableBuilder(
    column: $table.lastError,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get lastTriedAtMs => $composableBuilder(
    column: $table.lastTriedAtMs,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get nextAttemptAtMs => $composableBuilder(
    column: $table.nextAttemptAtMs,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<bool> get contentPending => $composableBuilder(
    column: $table.contentPending,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$SearchQueueTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchQueueTable> {
  $$SearchQueueTableOrderingComposer({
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

  i0.ColumnOrderings<String> get entityId => $composableBuilder(
    column: $table.entityId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get seq => $composableBuilder(
    column: $table.seq,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get enqueuedAtMs => $composableBuilder(
    column: $table.enqueuedAtMs,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get tryCount => $composableBuilder(
    column: $table.tryCount,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get lastError => $composableBuilder(
    column: $table.lastError,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get lastTriedAtMs => $composableBuilder(
    column: $table.lastTriedAtMs,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get nextAttemptAtMs => $composableBuilder(
    column: $table.nextAttemptAtMs,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<bool> get contentPending => $composableBuilder(
    column: $table.contentPending,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$SearchQueueTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$SearchQueueTable> {
  $$SearchQueueTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  i0.GeneratedColumn<String> get entityId =>
      $composableBuilder(column: $table.entityId, builder: (column) => column);

  i0.GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  i0.GeneratedColumn<int> get seq =>
      $composableBuilder(column: $table.seq, builder: (column) => column);

  i0.GeneratedColumn<int> get enqueuedAtMs => $composableBuilder(
    column: $table.enqueuedAtMs,
    builder: (column) => column,
  );

  i0.GeneratedColumn<int> get tryCount =>
      $composableBuilder(column: $table.tryCount, builder: (column) => column);

  i0.GeneratedColumn<String> get lastError =>
      $composableBuilder(column: $table.lastError, builder: (column) => column);

  i0.GeneratedColumn<int> get lastTriedAtMs => $composableBuilder(
    column: $table.lastTriedAtMs,
    builder: (column) => column,
  );

  i0.GeneratedColumn<int> get nextAttemptAtMs => $composableBuilder(
    column: $table.nextAttemptAtMs,
    builder: (column) => column,
  );

  i0.GeneratedColumn<bool> get contentPending => $composableBuilder(
    column: $table.contentPending,
    builder: (column) => column,
  );
}

class $$SearchQueueTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$SearchQueueTable,
          i1.SearchQueueRow,
          i1.$$SearchQueueTableFilterComposer,
          i1.$$SearchQueueTableOrderingComposer,
          i1.$$SearchQueueTableAnnotationComposer,
          $$SearchQueueTableCreateCompanionBuilder,
          $$SearchQueueTableUpdateCompanionBuilder,
          (
            i1.SearchQueueRow,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$SearchQueueTable,
              i1.SearchQueueRow
            >,
          ),
          i1.SearchQueueRow,
          i0.PrefetchHooks Function()
        > {
  $$SearchQueueTableTableManager(
    i0.GeneratedDatabase db,
    i1.$SearchQueueTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$SearchQueueTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$SearchQueueTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$SearchQueueTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> kind = const i0.Value.absent(),
                i0.Value<String> entityId = const i0.Value.absent(),
                i0.Value<String> userId = const i0.Value.absent(),
                i0.Value<int> seq = const i0.Value.absent(),
                i0.Value<int> enqueuedAtMs = const i0.Value.absent(),
                i0.Value<int> tryCount = const i0.Value.absent(),
                i0.Value<String?> lastError = const i0.Value.absent(),
                i0.Value<int?> lastTriedAtMs = const i0.Value.absent(),
                i0.Value<int?> nextAttemptAtMs = const i0.Value.absent(),
                i0.Value<bool> contentPending = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.SearchQueueCompanion(
                kind: kind,
                entityId: entityId,
                userId: userId,
                seq: seq,
                enqueuedAtMs: enqueuedAtMs,
                tryCount: tryCount,
                lastError: lastError,
                lastTriedAtMs: lastTriedAtMs,
                nextAttemptAtMs: nextAttemptAtMs,
                contentPending: contentPending,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String kind,
                required String entityId,
                required String userId,
                required int seq,
                required int enqueuedAtMs,
                i0.Value<int> tryCount = const i0.Value.absent(),
                i0.Value<String?> lastError = const i0.Value.absent(),
                i0.Value<int?> lastTriedAtMs = const i0.Value.absent(),
                i0.Value<int?> nextAttemptAtMs = const i0.Value.absent(),
                i0.Value<bool> contentPending = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.SearchQueueCompanion.insert(
                kind: kind,
                entityId: entityId,
                userId: userId,
                seq: seq,
                enqueuedAtMs: enqueuedAtMs,
                tryCount: tryCount,
                lastError: lastError,
                lastTriedAtMs: lastTriedAtMs,
                nextAttemptAtMs: nextAttemptAtMs,
                contentPending: contentPending,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$SearchQueueTable, i1.SearchQueueRow>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$SearchQueueTable,
                    i1.SearchQueueRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SearchQueueTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$SearchQueueTable,
      i1.SearchQueueRow,
      i1.$$SearchQueueTableFilterComposer,
      i1.$$SearchQueueTableOrderingComposer,
      i1.$$SearchQueueTableAnnotationComposer,
      $$SearchQueueTableCreateCompanionBuilder,
      $$SearchQueueTableUpdateCompanionBuilder,
      (
        i1.SearchQueueRow,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i1.$SearchQueueTable,
          i1.SearchQueueRow
        >,
      ),
      i1.SearchQueueRow,
      i0.PrefetchHooks Function()
    >;
i0.Index get idxSearchQueueSeq => i0.Index(
  'idx_search_queue_seq',
  'CREATE INDEX IF NOT EXISTS idx_search_queue_seq ON search_queue (seq)',
);

class $SearchQueueTable extends i2.SearchQueue
    with i0.TableInfo<$SearchQueueTable, i1.SearchQueueRow> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SearchQueueTable(this.attachedDatabase, [this._alias]);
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
  static const i0.VerificationMeta _entityIdMeta = const i0.VerificationMeta(
    'entityId',
  );
  @override
  late final i0.GeneratedColumn<String> entityId = i0.GeneratedColumn<String>(
    'entity_id',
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
  static const i0.VerificationMeta _seqMeta = const i0.VerificationMeta('seq');
  @override
  late final i0.GeneratedColumn<int> seq = i0.GeneratedColumn<int>(
    'seq',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _enqueuedAtMsMeta =
      const i0.VerificationMeta('enqueuedAtMs');
  @override
  late final i0.GeneratedColumn<int> enqueuedAtMs = i0.GeneratedColumn<int>(
    'enqueued_at_ms',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _tryCountMeta = const i0.VerificationMeta(
    'tryCount',
  );
  @override
  late final i0.GeneratedColumn<int> tryCount = i0.GeneratedColumn<int>(
    'try_count',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const i3.Constant(0),
  );
  static const i0.VerificationMeta _lastErrorMeta = const i0.VerificationMeta(
    'lastError',
  );
  @override
  late final i0.GeneratedColumn<String> lastError = i0.GeneratedColumn<String>(
    'last_error',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _lastTriedAtMsMeta =
      const i0.VerificationMeta('lastTriedAtMs');
  @override
  late final i0.GeneratedColumn<int> lastTriedAtMs = i0.GeneratedColumn<int>(
    'last_tried_at_ms',
    aliasedName,
    true,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _nextAttemptAtMsMeta =
      const i0.VerificationMeta('nextAttemptAtMs');
  @override
  late final i0.GeneratedColumn<int> nextAttemptAtMs = i0.GeneratedColumn<int>(
    'next_attempt_at_ms',
    aliasedName,
    true,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _contentPendingMeta =
      const i0.VerificationMeta('contentPending');
  @override
  late final i0.GeneratedColumn<bool> contentPending = i0.GeneratedColumn<bool>(
    'content_pending',
    aliasedName,
    false,
    type: i0.DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: i0.GeneratedColumn.constraintIsAlways(
      'CHECK ("content_pending" IN (0, 1))',
    ),
    defaultValue: const i3.Constant(false),
  );
  @override
  List<i0.GeneratedColumn> get $columns => [
    kind,
    entityId,
    userId,
    seq,
    enqueuedAtMs,
    tryCount,
    lastError,
    lastTriedAtMs,
    nextAttemptAtMs,
    contentPending,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'search_queue';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.SearchQueueRow> instance, {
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
    if (data.containsKey('entity_id')) {
      context.handle(
        _entityIdMeta,
        entityId.isAcceptableOrUnknown(data['entity_id']!, _entityIdMeta),
      );
    } else if (isInserting) {
      context.missing(_entityIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('seq')) {
      context.handle(
        _seqMeta,
        seq.isAcceptableOrUnknown(data['seq']!, _seqMeta),
      );
    } else if (isInserting) {
      context.missing(_seqMeta);
    }
    if (data.containsKey('enqueued_at_ms')) {
      context.handle(
        _enqueuedAtMsMeta,
        enqueuedAtMs.isAcceptableOrUnknown(
          data['enqueued_at_ms']!,
          _enqueuedAtMsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_enqueuedAtMsMeta);
    }
    if (data.containsKey('try_count')) {
      context.handle(
        _tryCountMeta,
        tryCount.isAcceptableOrUnknown(data['try_count']!, _tryCountMeta),
      );
    }
    if (data.containsKey('last_error')) {
      context.handle(
        _lastErrorMeta,
        lastError.isAcceptableOrUnknown(data['last_error']!, _lastErrorMeta),
      );
    }
    if (data.containsKey('last_tried_at_ms')) {
      context.handle(
        _lastTriedAtMsMeta,
        lastTriedAtMs.isAcceptableOrUnknown(
          data['last_tried_at_ms']!,
          _lastTriedAtMsMeta,
        ),
      );
    }
    if (data.containsKey('next_attempt_at_ms')) {
      context.handle(
        _nextAttemptAtMsMeta,
        nextAttemptAtMs.isAcceptableOrUnknown(
          data['next_attempt_at_ms']!,
          _nextAttemptAtMsMeta,
        ),
      );
    }
    if (data.containsKey('content_pending')) {
      context.handle(
        _contentPendingMeta,
        contentPending.isAcceptableOrUnknown(
          data['content_pending']!,
          _contentPendingMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {kind, entityId, userId};
  @override
  i1.SearchQueueRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.SearchQueueRow(
      kind: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      entityId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}entity_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      seq: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}seq'],
      )!,
      enqueuedAtMs: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}enqueued_at_ms'],
      )!,
      tryCount: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}try_count'],
      )!,
      lastError: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}last_error'],
      ),
      lastTriedAtMs: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}last_tried_at_ms'],
      ),
      nextAttemptAtMs: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}next_attempt_at_ms'],
      ),
      contentPending: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.bool,
        data['${effectivePrefix}content_pending'],
      )!,
    );
  }

  @override
  $SearchQueueTable createAlias(String alias) {
    return $SearchQueueTable(attachedDatabase, alias);
  }
}

class SearchQueueRow extends i0.DataClass
    implements i0.Insertable<i1.SearchQueueRow> {
  /// Registered kind of the table the row belongs to.
  final String kind;

  /// Value of the table's id column — the `original_id` of the document.
  final String entityId;

  /// Owner of the row, `''` when the table has no user column.
  final String userId;

  /// Strictly increases while a queue row lives: re-enqueueing a row that is
  /// already queued always raises its `seq` above every other queued row.
  ///
  /// The drain deletes a row it has indexed by the `seq` it read, so a row
  /// that changed while it was being indexed stays queued instead of being
  /// dropped with a stale document written for it.
  final int seq;

  /// When the row was last put into the queue (ms since epoch, UTC).
  final int enqueuedAtMs;

  /// Failed attempts since the row last changed. At
  /// `SearchConfig.maxTryCount` the document is stuck and no longer retried;
  /// a new change to the row resets the counter.
  final int tryCount;

  /// Message of the last failure, kept for the stuck-document API.
  final String? lastError;

  /// When the last attempt was made (ms since epoch, UTC).
  final int? lastTriedAtMs;

  /// Earliest time the next attempt may run (ms since epoch, UTC); `null`
  /// means "due now". Set by the exponential backoff after a failure.
  final int? nextAttemptAtMs;

  /// Whether the document still needs its `content` callback to run. Set by
  /// the trigger, cleared by the content pass.
  final bool contentPending;
  const SearchQueueRow({
    required this.kind,
    required this.entityId,
    required this.userId,
    required this.seq,
    required this.enqueuedAtMs,
    required this.tryCount,
    this.lastError,
    this.lastTriedAtMs,
    this.nextAttemptAtMs,
    required this.contentPending,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['kind'] = i0.Variable<String>(kind);
    map['entity_id'] = i0.Variable<String>(entityId);
    map['user_id'] = i0.Variable<String>(userId);
    map['seq'] = i0.Variable<int>(seq);
    map['enqueued_at_ms'] = i0.Variable<int>(enqueuedAtMs);
    map['try_count'] = i0.Variable<int>(tryCount);
    if (!nullToAbsent || lastError != null) {
      map['last_error'] = i0.Variable<String>(lastError);
    }
    if (!nullToAbsent || lastTriedAtMs != null) {
      map['last_tried_at_ms'] = i0.Variable<int>(lastTriedAtMs);
    }
    if (!nullToAbsent || nextAttemptAtMs != null) {
      map['next_attempt_at_ms'] = i0.Variable<int>(nextAttemptAtMs);
    }
    map['content_pending'] = i0.Variable<bool>(contentPending);
    return map;
  }

  i1.SearchQueueCompanion toCompanion(bool nullToAbsent) {
    return i1.SearchQueueCompanion(
      kind: i0.Value(kind),
      entityId: i0.Value(entityId),
      userId: i0.Value(userId),
      seq: i0.Value(seq),
      enqueuedAtMs: i0.Value(enqueuedAtMs),
      tryCount: i0.Value(tryCount),
      lastError: lastError == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(lastError),
      lastTriedAtMs: lastTriedAtMs == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(lastTriedAtMs),
      nextAttemptAtMs: nextAttemptAtMs == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(nextAttemptAtMs),
      contentPending: i0.Value(contentPending),
    );
  }

  factory SearchQueueRow.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return SearchQueueRow(
      kind: serializer.fromJson<String>(json['kind']),
      entityId: serializer.fromJson<String>(json['entityId']),
      userId: serializer.fromJson<String>(json['userId']),
      seq: serializer.fromJson<int>(json['seq']),
      enqueuedAtMs: serializer.fromJson<int>(json['enqueuedAtMs']),
      tryCount: serializer.fromJson<int>(json['tryCount']),
      lastError: serializer.fromJson<String?>(json['lastError']),
      lastTriedAtMs: serializer.fromJson<int?>(json['lastTriedAtMs']),
      nextAttemptAtMs: serializer.fromJson<int?>(json['nextAttemptAtMs']),
      contentPending: serializer.fromJson<bool>(json['contentPending']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'kind': serializer.toJson<String>(kind),
      'entityId': serializer.toJson<String>(entityId),
      'userId': serializer.toJson<String>(userId),
      'seq': serializer.toJson<int>(seq),
      'enqueuedAtMs': serializer.toJson<int>(enqueuedAtMs),
      'tryCount': serializer.toJson<int>(tryCount),
      'lastError': serializer.toJson<String?>(lastError),
      'lastTriedAtMs': serializer.toJson<int?>(lastTriedAtMs),
      'nextAttemptAtMs': serializer.toJson<int?>(nextAttemptAtMs),
      'contentPending': serializer.toJson<bool>(contentPending),
    };
  }

  i1.SearchQueueRow copyWith({
    String? kind,
    String? entityId,
    String? userId,
    int? seq,
    int? enqueuedAtMs,
    int? tryCount,
    i0.Value<String?> lastError = const i0.Value.absent(),
    i0.Value<int?> lastTriedAtMs = const i0.Value.absent(),
    i0.Value<int?> nextAttemptAtMs = const i0.Value.absent(),
    bool? contentPending,
  }) => i1.SearchQueueRow(
    kind: kind ?? this.kind,
    entityId: entityId ?? this.entityId,
    userId: userId ?? this.userId,
    seq: seq ?? this.seq,
    enqueuedAtMs: enqueuedAtMs ?? this.enqueuedAtMs,
    tryCount: tryCount ?? this.tryCount,
    lastError: lastError.present ? lastError.value : this.lastError,
    lastTriedAtMs: lastTriedAtMs.present
        ? lastTriedAtMs.value
        : this.lastTriedAtMs,
    nextAttemptAtMs: nextAttemptAtMs.present
        ? nextAttemptAtMs.value
        : this.nextAttemptAtMs,
    contentPending: contentPending ?? this.contentPending,
  );
  SearchQueueRow copyWithCompanion(i1.SearchQueueCompanion data) {
    return SearchQueueRow(
      kind: data.kind.present ? data.kind.value : this.kind,
      entityId: data.entityId.present ? data.entityId.value : this.entityId,
      userId: data.userId.present ? data.userId.value : this.userId,
      seq: data.seq.present ? data.seq.value : this.seq,
      enqueuedAtMs: data.enqueuedAtMs.present
          ? data.enqueuedAtMs.value
          : this.enqueuedAtMs,
      tryCount: data.tryCount.present ? data.tryCount.value : this.tryCount,
      lastError: data.lastError.present ? data.lastError.value : this.lastError,
      lastTriedAtMs: data.lastTriedAtMs.present
          ? data.lastTriedAtMs.value
          : this.lastTriedAtMs,
      nextAttemptAtMs: data.nextAttemptAtMs.present
          ? data.nextAttemptAtMs.value
          : this.nextAttemptAtMs,
      contentPending: data.contentPending.present
          ? data.contentPending.value
          : this.contentPending,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SearchQueueRow(')
          ..write('kind: $kind, ')
          ..write('entityId: $entityId, ')
          ..write('userId: $userId, ')
          ..write('seq: $seq, ')
          ..write('enqueuedAtMs: $enqueuedAtMs, ')
          ..write('tryCount: $tryCount, ')
          ..write('lastError: $lastError, ')
          ..write('lastTriedAtMs: $lastTriedAtMs, ')
          ..write('nextAttemptAtMs: $nextAttemptAtMs, ')
          ..write('contentPending: $contentPending')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    kind,
    entityId,
    userId,
    seq,
    enqueuedAtMs,
    tryCount,
    lastError,
    lastTriedAtMs,
    nextAttemptAtMs,
    contentPending,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.SearchQueueRow &&
          other.kind == this.kind &&
          other.entityId == this.entityId &&
          other.userId == this.userId &&
          other.seq == this.seq &&
          other.enqueuedAtMs == this.enqueuedAtMs &&
          other.tryCount == this.tryCount &&
          other.lastError == this.lastError &&
          other.lastTriedAtMs == this.lastTriedAtMs &&
          other.nextAttemptAtMs == this.nextAttemptAtMs &&
          other.contentPending == this.contentPending);
}

class SearchQueueCompanion extends i0.UpdateCompanion<i1.SearchQueueRow> {
  final i0.Value<String> kind;
  final i0.Value<String> entityId;
  final i0.Value<String> userId;
  final i0.Value<int> seq;
  final i0.Value<int> enqueuedAtMs;
  final i0.Value<int> tryCount;
  final i0.Value<String?> lastError;
  final i0.Value<int?> lastTriedAtMs;
  final i0.Value<int?> nextAttemptAtMs;
  final i0.Value<bool> contentPending;
  final i0.Value<int> rowid;
  const SearchQueueCompanion({
    this.kind = const i0.Value.absent(),
    this.entityId = const i0.Value.absent(),
    this.userId = const i0.Value.absent(),
    this.seq = const i0.Value.absent(),
    this.enqueuedAtMs = const i0.Value.absent(),
    this.tryCount = const i0.Value.absent(),
    this.lastError = const i0.Value.absent(),
    this.lastTriedAtMs = const i0.Value.absent(),
    this.nextAttemptAtMs = const i0.Value.absent(),
    this.contentPending = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  SearchQueueCompanion.insert({
    required String kind,
    required String entityId,
    required String userId,
    required int seq,
    required int enqueuedAtMs,
    this.tryCount = const i0.Value.absent(),
    this.lastError = const i0.Value.absent(),
    this.lastTriedAtMs = const i0.Value.absent(),
    this.nextAttemptAtMs = const i0.Value.absent(),
    this.contentPending = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  }) : kind = i0.Value(kind),
       entityId = i0.Value(entityId),
       userId = i0.Value(userId),
       seq = i0.Value(seq),
       enqueuedAtMs = i0.Value(enqueuedAtMs);
  static i0.Insertable<i1.SearchQueueRow> custom({
    i0.Expression<String>? kind,
    i0.Expression<String>? entityId,
    i0.Expression<String>? userId,
    i0.Expression<int>? seq,
    i0.Expression<int>? enqueuedAtMs,
    i0.Expression<int>? tryCount,
    i0.Expression<String>? lastError,
    i0.Expression<int>? lastTriedAtMs,
    i0.Expression<int>? nextAttemptAtMs,
    i0.Expression<bool>? contentPending,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (kind != null) 'kind': kind,
      if (entityId != null) 'entity_id': entityId,
      if (userId != null) 'user_id': userId,
      if (seq != null) 'seq': seq,
      if (enqueuedAtMs != null) 'enqueued_at_ms': enqueuedAtMs,
      if (tryCount != null) 'try_count': tryCount,
      if (lastError != null) 'last_error': lastError,
      if (lastTriedAtMs != null) 'last_tried_at_ms': lastTriedAtMs,
      if (nextAttemptAtMs != null) 'next_attempt_at_ms': nextAttemptAtMs,
      if (contentPending != null) 'content_pending': contentPending,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.SearchQueueCompanion copyWith({
    i0.Value<String>? kind,
    i0.Value<String>? entityId,
    i0.Value<String>? userId,
    i0.Value<int>? seq,
    i0.Value<int>? enqueuedAtMs,
    i0.Value<int>? tryCount,
    i0.Value<String?>? lastError,
    i0.Value<int?>? lastTriedAtMs,
    i0.Value<int?>? nextAttemptAtMs,
    i0.Value<bool>? contentPending,
    i0.Value<int>? rowid,
  }) {
    return i1.SearchQueueCompanion(
      kind: kind ?? this.kind,
      entityId: entityId ?? this.entityId,
      userId: userId ?? this.userId,
      seq: seq ?? this.seq,
      enqueuedAtMs: enqueuedAtMs ?? this.enqueuedAtMs,
      tryCount: tryCount ?? this.tryCount,
      lastError: lastError ?? this.lastError,
      lastTriedAtMs: lastTriedAtMs ?? this.lastTriedAtMs,
      nextAttemptAtMs: nextAttemptAtMs ?? this.nextAttemptAtMs,
      contentPending: contentPending ?? this.contentPending,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (kind.present) {
      map['kind'] = i0.Variable<String>(kind.value);
    }
    if (entityId.present) {
      map['entity_id'] = i0.Variable<String>(entityId.value);
    }
    if (userId.present) {
      map['user_id'] = i0.Variable<String>(userId.value);
    }
    if (seq.present) {
      map['seq'] = i0.Variable<int>(seq.value);
    }
    if (enqueuedAtMs.present) {
      map['enqueued_at_ms'] = i0.Variable<int>(enqueuedAtMs.value);
    }
    if (tryCount.present) {
      map['try_count'] = i0.Variable<int>(tryCount.value);
    }
    if (lastError.present) {
      map['last_error'] = i0.Variable<String>(lastError.value);
    }
    if (lastTriedAtMs.present) {
      map['last_tried_at_ms'] = i0.Variable<int>(lastTriedAtMs.value);
    }
    if (nextAttemptAtMs.present) {
      map['next_attempt_at_ms'] = i0.Variable<int>(nextAttemptAtMs.value);
    }
    if (contentPending.present) {
      map['content_pending'] = i0.Variable<bool>(contentPending.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SearchQueueCompanion(')
          ..write('kind: $kind, ')
          ..write('entityId: $entityId, ')
          ..write('userId: $userId, ')
          ..write('seq: $seq, ')
          ..write('enqueuedAtMs: $enqueuedAtMs, ')
          ..write('tryCount: $tryCount, ')
          ..write('lastError: $lastError, ')
          ..write('lastTriedAtMs: $lastTriedAtMs, ')
          ..write('nextAttemptAtMs: $nextAttemptAtMs, ')
          ..write('contentPending: $contentPending, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
