// Deterministic performance, SQL, memory/GC, SSOT, and modular-boundary
// regression suite for `offline_first_sync_drift` (SC-1..SC-9).
//
// Guards all verified invariants with zero wall-clock timing flakiness.
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _itemKind = 'test_item';
const _cardKind = 'card';
const _scopedKind = 'scoped_item';
const _slugKind = 'slug_item';
final _baseTime = DateTime.utc(2026, 5, 1, 12);

/// Records every SQL statement, transaction, and Drift batch executed on the
/// database for deterministic query-budget assertions.
final class _SqlRecorder extends QueryInterceptor {
  int transactions = 0;
  int batches = 0;
  final List<(String sql, List<Object?> args)> selects = [];
  final List<(String sql, List<Object?> args)> inserts = [];
  final List<(String sql, List<Object?> args)> updates = [];
  final List<(String sql, List<Object?> args)> deletes = [];
  final List<(String sql, List<Object?> args)> customs = [];

  void reset() {
    transactions = 0;
    batches = 0;
    selects.clear();
    inserts.clear();
    updates.clear();
    deletes.clear();
    customs.clear();
  }

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    transactions++;
    return super.beginTransaction(parent);
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    batches++;
    return super.runBatched(executor, statements);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects.add((statement, args));
    return super.runSelect(executor, statement, args);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    inserts.add((statement, args));
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    updates.add((statement, args));
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    deletes.add((statement, args));
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    customs.add((statement, args));
    return super.runCustom(executor, statement, args);
  }
}

/// Scriptable in-memory transport for deterministic sync scenarios.
final class _ScriptedTransport implements TransportAdapter {
  _ScriptedTransport({this.onPush, this.onPull});

  BatchPushResult Function(List<Op> ops)? onPush;
  PullPage Function(String kind, DateTime updatedSince, int pageSize)? onPull;

  @override
  Future<BatchPushResult> push(List<Op> ops) async =>
      onPush?.call(ops) ??
      BatchPushResult(
        results: [
          for (final op in ops)
            OpPushResult(opId: op.opId, result: const PushSuccess()),
        ],
      );

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async =>
      onPull?.call(kind, updatedSince, pageSize) ?? const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

(TestDatabase, _SqlRecorder) _openRecordedDb() {
  final recorder = _SqlRecorder();
  final db = TestDatabase(NativeDatabase.memory().interceptWith(recorder));
  addTearDown(db.close);
  return (db, recorder);
}

SyncableTable<TestItem> _testItemTable(
  TestDatabase db, {
  bool withGetId = true,
  bool withGetUpdatedAt = true,
  TestItem Function(Map<String, dynamic> json)? fromJson,
  Map<String, dynamic> Function(TestItem item)? toJson,
}) => SyncableTable<TestItem>(
  kind: _itemKind,
  table: db.testItems,
  fromJson: fromJson ?? TestItem.fromJson,
  toJson: toJson ?? (item) => item.toJson(),
  toInsertable: (item) => item.toInsertable(),
  getId: withGetId ? (item) => item.id : null,
  getUpdatedAt: withGetUpdatedAt ? (item) => item.updatedAt : null,
);

SyncableTable<Card> _cardTable(TestDatabase db) => SyncableTable<Card>(
  kind: _cardKind,
  table: db.cards,
  fromJson: Card.fromJson,
  toJson: (card) => card.toJson(),
  toInsertable: (card) => card.toInsertable(),
  getId: (card) => card.id,
  getUpdatedAt: (card) => card.updatedAt,
);

SyncableTable<ScopedItem> _scopedTable(TestDatabase db) =>
    SyncableTable<ScopedItem>(
      kind: _scopedKind,
      table: db.scopedItems,
      fromJson: ScopedItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );

SyncableTable<SlugItem> _slugTable(TestDatabase db) => SyncableTable<SlugItem>(
  kind: _slugKind,
  table: db.slugItems,
  fromJson: SlugItem.fromJson,
  toJson: (item) => item.toJson(),
  toInsertable: (item) => item.toInsertable(),
  getId: (item) => item.slug,
  getUpdatedAt: (item) => item.updatedAt,
);

String _packageRoot() {
  final current = Directory.current.path;
  if (File('$current/lib/offline_first_sync_drift.dart').existsSync()) {
    return current;
  }
  return '$current/packages/offline_first_sync_drift';
}

void main() {
  group('SC-1: Push write-back & rebaseQueuedOutboxOps N+1 SQL explosion', () {
    test('rebasing 30 entities with queued follow-up ops executes O(1) SQL '
        'round-trips instead of 3N+2', () async {
      const entityCount = 30;
      final (db, recorder) = _openRecordedDb();
      final serverVersion = _baseTime.add(
        const Duration(seconds: 5, microseconds: 123),
      );

      // Enqueue 2 distinct operations per entity (e.g., an edit made while
      // the first batch was taken or with coalesce disabled).
      final writer = db.syncWriter(coalesce: false);
      final itemWriter = writer.forTable(_testItemTable(db));
      for (var i = 0; i < entityCount; i++) {
        final id = 'item-$i';
        final v1 = TestItem(
          id: id,
          name: 'first-$i',
          updatedAt: _baseTime.add(Duration(microseconds: i + 1)),
        );
        await itemWriter.insertAndEnqueue(v1);
        await itemWriter.replaceAndEnqueue(
          TestItem(
            id: id,
            name: 'second-$i',
            updatedAt: _baseTime.add(Duration(seconds: 1, microseconds: i + 1)),
          ),
          baseUpdatedAt: _baseTime.add(Duration(microseconds: i + 1)),
          changedFields: const {'name'},
        );
      }

      var pushBatchCount = 0;
      final transport = _ScriptedTransport(
        onPush: (ops) {
          pushBatchCount++;
          // Stop after pass 1 by failing pass 2 so we isolate pass 1's
          // rebase + carry SQL cost for all 30 entities.
          if (pushBatchCount > 1) {
            return BatchPushResult(
              results: [
                for (final op in ops)
                  OpPushResult(
                    opId: op.opId,
                    result: const PushError(NetworkException('stop pass 2')),
                  ),
              ],
            );
          }
          return BatchPushResult(
            results: [
              for (final op in ops)
                OpPushResult(
                  opId: op.opId,
                  result: PushSuccess(
                    serverData: {
                      'id': op.id,
                      'name': 'server-${op.id}',
                      'updated_at': serverVersion.toIso8601String(),
                    },
                  ),
                ),
            ],
          );
        },
      );

      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: transport,
        tables: [_testItemTable(db)],
        config: const SyncConfig(pageSize: 100),
      );
      addTearDown(engine.dispose);
      await db.ensureSyncIndexes();

      recorder.reset();
      await engine.sync(pullKinds: const {});

      final carrySelects = recorder.selects
          .where(
            (entry) =>
                entry.$1.contains('FROM sync_outbox') &&
                entry.$1.contains('changed_fields IS NOT NULL'),
          )
          .length;
      final queuedIdSelects = recorder.selects
          .where(
            (entry) =>
                entry.$1.contains('SELECT DISTINCT entity_id FROM sync_outbox'),
          )
          .length;
      final rebaseUpdates = recorder.updates
          .where(
            (entry) =>
                entry.$1.contains('UPDATE sync_outbox SET base_updated_at'),
          )
          .length;

      final summary =
          'measured for $entityCount entities: '
          'queuedIdSelects=$queuedIdSelects, '
          'rebaseUpdates=$rebaseUpdates, '
          'carrySelects=$carrySelects, '
          'driftBatches=${recorder.batches}';

      expect(
        rebaseUpdates,
        lessThanOrEqualTo(2),
        reason:
            'Rebasing $entityCount entities should batch base_updated_at '
            'updates in O(1) statements, not 1 UPDATE per entity ($summary).',
      );
      expect(
        carrySelects,
        lessThanOrEqualTo(2),
        reason:
            'Carrying server rows for $entityCount entities should batch '
            'into O(1) SELECTs, not 1 SELECT per entity ($summary).',
      );
      expect(
        recorder.batches,
        lessThanOrEqualTo(2),
        reason:
            'Carrying server rows should use 1 Drift batch, not 1 batch '
            'per entity ($summary).',
      );
      expect(
        queuedIdSelects,
        lessThanOrEqualTo(1),
        reason:
            'PushService already queried queuedEntityIds; '
            'rebaseQueuedOutboxOps runs a duplicate SELECT DISTINCT '
            '($summary).',
      );
    });
  });

  group('SC-2: SyncEngine._foreignKeys O(K^2) PRAGMA stampede', () {
    test('concurrent multi-kind sync inspects PRAGMA foreign_key_list once per '
        'table (K = 4), not K^2 (16)', () async {
      final (db, recorder) = _openRecordedDb();
      await db.ensureSyncIndexes();
      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: _baseTime, lastId: ''),
      );

      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: _ScriptedTransport(),
        tables: [
          _testItemTable(db),
          _scopedTable(db),
          _slugTable(db),
          _cardTable(db),
        ],
        config: SyncConfig(
          clock: () => _baseTime.add(const Duration(minutes: 1)),
          pullBlockedByOutboxKinds: const {
            _cardKind: {_itemKind},
          },
        ),
      );
      addTearDown(engine.dispose);

      recorder.reset();
      await engine.sync();

      final fkPragmas = recorder.selects
          .where((entry) => entry.$1.contains('PRAGMA foreign_key_list'))
          .length;

      expect(
        fkPragmas,
        lessThanOrEqualTo(4),
        reason:
            '4 registered tables should execute at most 4 PRAGMA '
            'foreign_key_list queries on first sync; missing in-flight '
            'Future deduplication caused $fkPragmas PRAGMA queries (K^2).',
      );
    });
  });

  group('SC-3: Automatic conflict write amplification & duplicate queries', () {
    test(
      'resolving 10 serverWins conflicts does not persist transient '
      'sync_outbox_meta conflict marks or duplicate queuedEntityIds',
      () async {
        const conflictCount = 10;
        final (db, recorder) = _openRecordedDb();
        await db.ensureSyncIndexes();

        for (var i = 0; i < conflictCount; i++) {
          final id = 'conflict-$i';
          await db.enqueue(
            UpsertOp(
              opId: 'op-$i',
              kind: _itemKind,
              id: id,
              localTimestamp: _baseTime,
              payloadJson: {
                'id': id,
                'name': 'local-$i',
                'updated_at': _baseTime.toIso8601String(),
              },
              baseUpdatedAt: _baseTime.add(const Duration(microseconds: 1)),
              changedFields: const {'name'},
            ),
          );
        }

        final serverTime = _baseTime.add(
          const Duration(minutes: 1, microseconds: 7),
        );
        final transport = _ScriptedTransport(
          onPush: (ops) => BatchPushResult(
            results: [
              for (final op in ops)
                OpPushResult(
                  opId: op.opId,
                  result: PushConflict(
                    serverData: {
                      'id': op.id,
                      'name': 'server-${op.id}',
                      'updated_at': serverTime.toIso8601String(),
                    },
                    serverTimestamp: serverTime,
                  ),
                ),
            ],
          ),
        );

        final engine = SyncEngine<TestDatabase>(
          db: db,
          transport: transport,
          tables: [_testItemTable(db)],
          config: const SyncConfig(
            conflictStrategy: ConflictStrategy.serverWins,
          ),
        );
        addTearDown(engine.dispose);

        recorder.reset();
        final stats = await engine.sync(pullKinds: const {});
        expect(stats.conflictsResolved, conflictCount);

        final conflictMarkWrites = recorder.inserts
            .where(
              (entry) =>
                  entry.$1.contains('INSERT INTO sync_outbox_meta') &&
                  entry.$2.any(
                    (arg) =>
                        arg is String && arg.startsWith('Unresolved conflict:'),
                  ),
            )
            .length;
        final queuedIdLookups = recorder.selects
            .where(
              (entry) => entry.$1.contains(
                'SELECT DISTINCT entity_id FROM sync_outbox',
              ),
            )
            .length;

        final summary =
            'measured for $conflictCount serverWins conflicts: '
            'conflictMarkWrites=$conflictMarkWrites, '
            'queuedIdLookups=$queuedIdLookups, '
            'transactions=${recorder.transactions}';
        expect(
          conflictMarkWrites,
          0,
          reason:
              'Automatic serverWins conflicts resolve synchronously without '
              'a user dialog and should not serialize/write+delete '
              'sync_outbox_meta conflict marks ($summary).',
        );
        expect(
          queuedIdLookups,
          lessThanOrEqualTo(conflictCount),
          reason:
              'Each settled conflict runs queuedEntityIds twice (once in '
              'ConflictService._writeServerRow and again in '
              'PushService -> rebaseAll) ($summary).',
        );
      },
    );
  });

  group('SC-4: Redundant toJson() on pulls/writes & triple fromJson()', () {
    test('SC-4a: pure pull without optional getId does not invoke toJson() on '
        'every pulled row', () async {
      const rowCount = 50;
      final (db, _) = _openRecordedDb();
      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: _baseTime, lastId: ''),
      );

      var toJsonCalls = 0;
      final transport = _ScriptedTransport(
        onPull: (kind, updatedSince, pageSize) => PullPage(
          items: [
            for (var i = 0; i < rowCount; i++)
              {
                'id': 'row-$i',
                'name': 'Row $i',
                'updated_at': _baseTime
                    .add(Duration(seconds: i + 1))
                    .toIso8601String(),
              },
          ],
        ),
      );

      // Matches SyncEngine's documented constructor example (getId omitted).
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: transport,
        tables: [
          _testItemTable(
            db,
            withGetId: false,
            toJson: (item) {
              toJsonCalls++;
              return item.toJson();
            },
          ),
        ],
        config: SyncConfig(
          clock: () => _baseTime.add(const Duration(minutes: 1)),
        ),
      );
      addTearDown(engine.dispose);

      final stats = await engine.sync(pushKinds: const {});
      expect(stats.pulled, rowCount);
      expect(
        toJsonCalls,
        0,
        reason:
            'PullService already has each row JSON map; calling idOf(entity) '
            're-serialized every pulled entity via toJson() '
            '(actual: $toJsonCalls calls for $rowCount pulled rows).',
      );
    });

    test('SC-4b: SyncEntityWriter.insertAndEnqueue and replaceAndEnqueueDiff '
        'without getId serialize each target entity once, not twice', () async {
      final (db, _) = _openRecordedDb();
      final toJsonCallsByName = <String, int>{};

      final table = _testItemTable(
        db,
        withGetId: false,
        toJson: (item) {
          toJsonCallsByName[item.name] =
              (toJsonCallsByName[item.name] ?? 0) + 1;
          return item.toJson();
        },
      );
      final writer = db.syncWriter().forTable(table);

      final initial = TestItem(id: 'e1', name: 'v1', updatedAt: _baseTime);
      await writer.insertAndEnqueue(initial);

      final updated = TestItem(
        id: 'e1',
        name: 'v2',
        updatedAt: _baseTime.add(const Duration(seconds: 1)),
      );
      await writer.replaceAndEnqueueDiff(
        before: initial,
        after: updated,
        baseUpdatedAt: _baseTime,
      );

      expect(
        toJsonCallsByName['v2'],
        1,
        reason:
            'replaceAndEnqueueDiff explicitly intends to serialize `after` '
            'once, but _replaceAndEnqueue calls _entityId(after) -> '
            'toJson(after) a second time '
            '(actual v2=${toJsonCallsByName['v2']}, v1=${toJsonCallsByName['v1']}).',
      );
    });

    test('SC-4c: resolving a serverWins conflict parses serverData with fromJson() '
        'once, not three times', () async {
      final (db, _) = _openRecordedDb();
      var fromJsonCalls = 0;
      final serverTime = _baseTime.add(
        const Duration(seconds: 10, microseconds: 5),
      );

      await db.enqueue(
        UpsertOp(
          opId: 'op-1',
          kind: _itemKind,
          id: 'e1',
          localTimestamp: _baseTime,
          payloadJson: {
            'id': 'e1',
            'name': 'mine',
            'updated_at': _baseTime.toIso8601String(),
          },
          baseUpdatedAt: _baseTime.add(const Duration(microseconds: 1)),
          changedFields: const {'name'},
        ),
      );

      final transport = _ScriptedTransport(
        onPush: (ops) => BatchPushResult(
          results: [
            OpPushResult(
              opId: ops.single.opId,
              result: PushConflict(
                serverData: {
                  'id': 'e1',
                  'name': 'theirs',
                  'updated_at': serverTime.toIso8601String(),
                },
                serverTimestamp: serverTime,
              ),
            ),
          ],
        ),
      );

      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: transport,
        tables: [
          _testItemTable(
            db,
            fromJson: (json) {
              fromJsonCalls++;
              return TestItem.fromJson(json);
            },
          ),
        ],
        config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
      );
      addTearDown(engine.dispose);

      await engine.sync(pullKinds: const {});

      expect(
        fromJsonCalls,
        1,
        reason:
            'PushService._whyUnusable (pre-resolve), '
            'ConflictService._writeServerRow, and PushService._whyUnusable '
            '(post-resolve) all call parseServerRow/fromJson on the '
            'identical conflict.serverData map (actual: $fromJsonCalls calls).',
      );
    });
  });

  group('SC-5: Outbox query, coalescing, and existence-check waste', () {
    test('SC-5a: enqueueCoalescing with changedFields == null does not fetch '
        'the discarded previous payload column from SQLite', () async {
      final (db, recorder) = _openRecordedDb();
      await db.enqueueCoalescing(
        UpsertOp(
          opId: 'op-1',
          kind: _itemKind,
          id: 'e1',
          localTimestamp: _baseTime,
          payloadJson: {
            'id': 'e1',
            'name': 'first',
            'blob': 'x' * 4096,
            'updated_at': _baseTime.toIso8601String(),
          },
        ),
      );

      recorder.reset();
      await db.enqueueCoalescing(
        UpsertOp(
          opId: 'op-2',
          kind: _itemKind,
          id: 'e1',
          localTimestamp: _baseTime.add(const Duration(seconds: 1)),
          payloadJson: {
            'id': 'e1',
            'name': 'second',
            'updated_at': _baseTime
                .add(const Duration(seconds: 1))
                .toIso8601String(),
          },
        ),
      );

      final foldSelects = recorder.selects
          .where((entry) => entry.$1.contains('never_taken'))
          .toList();
      expect(foldSelects, hasLength(1));
      expect(
        foldSelects.single.$1,
        isNot(contains('payload')),
        reason:
            '_foldIntoQueued selects and jsonDecodes the full previous '
            'payload even when op.changedFields == null discards it: '
            '${foldSelects.single.$1}',
      );
    });

    test(
      'SC-5b: getOutboxEntries short-circuits empty filters (0 SQL queries) '
      'and chunks >500 ids in SQL instead of full-table scanning sync_outbox',
      () async {
        final (db, recorder) = _openRecordedDb();
        await db.batch((batch) {
          batch.insertAll(db.syncOutbox, [
            for (var i = 0; i < 600; i++)
              SyncOutboxCompanion.insert(
                opId: 'op-$i',
                kind: _itemKind,
                entityId: 'id-$i',
                op: OpType.upsert,
                ts: _baseTime.millisecondsSinceEpoch + i,
                payload: Value('{"id":"id-$i"}'),
              ),
          ]);
        });

        recorder.reset();
        expect(await db.getOutboxEntries(kinds: const {}), isEmpty);
        expect(await db.getOutboxEntries(ids: const {}), isEmpty);
        final emptyFilterSelects = recorder.selects.length;

        recorder.reset();
        final requestedIds = {for (var i = 0; i < 501; i++) 'id-$i'};
        final entries = await db.getOutboxEntries(ids: requestedIds);
        expect(entries, hasLength(501));

        final unfilteredFullScans = recorder.selects
            .where(
              (entry) =>
                  entry.$1.contains('FROM sync_outbox') &&
                  !entry.$1.contains('entity_id IN'),
            )
            .length;
        expect(
          emptyFilterSelects,
          0,
          reason:
              'Empty kinds/ids filter sets should short-circuit without '
              'running SQL WHERE 0 queries (actual emptyFilterSelects: '
              '$emptyFilterSelects; unfilteredFullScans for 501 ids: '
              '$unfilteredFullScans).',
        );
        expect(
          unfilteredFullScans,
          0,
          reason:
              'Passing 501 ids (> maxSqlVariables=500) drops WHERE entity_id '
              'IN (...) completely and full-table scans sync_outbox in Dart '
              '(actual unfiltered full scans: $unfilteredFullScans).',
        );
      },
    );

    test('SC-5c: OutboxService.hasOperations checks existence without SELECT * '
        'full payload hydration or ORDER BY', () async {
      final (db, recorder) = _openRecordedDb();
      await db.enqueue(
        UpsertOp(
          opId: 'op-1',
          kind: _itemKind,
          id: 'e1',
          localTimestamp: _baseTime,
          payloadJson: {'id': 'e1', 'blob': 'y' * 4096},
        ),
      );

      recorder.reset();
      expect(await OutboxService(db).hasOperations(), isTrue);

      expect(recorder.selects, hasLength(1));
      final sql = recorder.selects.single.$1;
      expect(
        sql,
        isNot(contains('SELECT *')),
        reason:
            'OutboxService.hasOperations delegates to take(limit: 1), '
            'executing SELECT * + ORDER BY + full JSON decode of payload '
            'just to check isNotEmpty: $sql',
      );
    });
  });

  group('SC-6: watchOutboxEntry spurious re-emissions on unrelated retries', () {
    test(
      'watching test_item/t1 does not emit duplicate snapshots when unrelated '
      'kind `card` schedules retries',
      () {
        fakeAsync((async) {
          final db = TestDatabase();
          try {
            final transport = _ScriptedTransport(
              onPush: (ops) => BatchPushResult(
                results: [
                  for (final op in ops)
                    OpPushResult(
                      opId: op.opId,
                      result: const PushError(NetworkException('offline')),
                    ),
                ],
              ),
            );
            final engine = SyncEngine<TestDatabase>(
              db: db,
              transport: transport,
              tables: [_testItemTable(db), _cardTable(db)],
              config: const SyncConfig(
                pushOnEnqueue: true,
                enqueuePushDebounce: Duration(milliseconds: 10),
                backoffMin: Duration(milliseconds: 50),
                backoffMax: Duration(milliseconds: 100),
              ),
            );
            try {
              final emissions = <List<OutboxEntry>>[];
              final sub = engine
                  .watchOutboxEntry(_itemKind, 't1')
                  .listen(emissions.add);
              try {
                async
                  ..flushMicrotasks()
                  ..elapse(const Duration(milliseconds: 10))
                  ..flushMicrotasks();
                expect(emissions, hasLength(1));
                expect(emissions.single, isEmpty);

                // Enqueue & fail pushes ONLY for the unrelated `card` kind.
                unawaited(
                  db
                      .syncWriter()
                      .forTable(_cardTable(db))
                      .insertAndEnqueue(
                        Card(
                          id: 'c1',
                          title: 't',
                          body: 'b',
                          updatedAt: _baseTime,
                        ),
                      ),
                );
                // Let debounce + 3 backoff retry waves fire for `card`.
                async
                  ..flushMicrotasks()
                  ..elapse(const Duration(milliseconds: 350))
                  ..flushMicrotasks();

                expect(
                  emissions,
                  hasLength(1),
                  reason:
                      'Unrelated `card` writes/retries forced '
                      'watchOutboxEntry(test_item, t1) to re-emit '
                      '${emissions.length} identical empty lists instead of 1.',
                );
              } finally {
                unawaited(sub.cancel());
              }
            } finally {
              engine.dispose();
            }
          } finally {
            unawaited(db.close());
            async
              ..flushMicrotasks()
              ..elapse(Duration.zero)
              ..flushMicrotasks();
          }
        });
      },
    );
  });

  group('SC-7: Per-sync cursor query duplication & BasePrecision SELECT *', () {
    test('SC-7a: incremental sync reads full-resync metadata from sync_cursors '
        'in at most 1 query, not 2 sequential SELECTs', () async {
      final (db, recorder) = _openRecordedDb();
      await db.ensureSyncIndexes();
      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: _baseTime, lastId: ''),
      );

      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: _ScriptedTransport(),
        tables: [_testItemTable(db)],
        config: SyncConfig(
          clock: () => _baseTime.add(const Duration(minutes: 1)),
        ),
      );
      addTearDown(engine.dispose);

      recorder.reset();
      await engine.sync(pushKinds: const {});

      final metaCursorSelects = recorder.selects
          .where(
            (entry) =>
                entry.$1.contains('FROM sync_cursors') &&
                entry.$2.any(
                  (arg) =>
                      arg == CursorKinds.fullResync ||
                      arg == CursorKinds.fullResyncInProgress,
                ),
          )
          .length;

      expect(
        metaCursorSelects,
        lessThanOrEqualTo(1),
        reason:
            'Every incremental pull sync issues 2 separate SELECTs against '
            'sync_cursors (__full_resync__ and __full_resync_in_progress__): '
            'actual $metaCursorSelects.',
      );
    });

    test(
      'SC-7b: BasePrecisionRecovery on a SynchronizableTable projects only '
      'id + updated_at (no SELECT * and no toJson() fallback calls)',
      () async {
        final (db, recorder) = _openRecordedDb();
        await db.ensureSyncIndexes();

        const updateCount = 10;
        final msVersion = DateTime.utc(2026, 5, 1, 12, 0, 0, 123);
        for (var i = 0; i < updateCount; i++) {
          final id = 'ms-$i';
          await db
              .into(db.testItems)
              .insert(
                TestItemsCompanion.insert(
                  id: id,
                  name: 'Item $i',
                  updatedAt: msVersion,
                ),
              );
          await db.enqueue(
            UpsertOp(
              opId: 'op-$i',
              kind: _itemKind,
              id: id,
              localTimestamp: _baseTime,
              payloadJson: {
                'id': id,
                'name': 'Edited $i',
                'updated_at': msVersion.toIso8601String(),
              },
              baseUpdatedAt: msVersion,
            ),
          );
        }

        var toJsonCalls = 0;
        final engine = SyncEngine<TestDatabase>(
          db: db,
          transport: _ScriptedTransport(),
          // Matches SyncEngine's documented example (getUpdatedAt omitted).
          tables: [
            _testItemTable(
              db,
              withGetUpdatedAt: false,
              toJson: (item) {
                toJsonCalls++;
                return item.toJson();
              },
            ),
          ],
        );
        addTearDown(engine.dispose);

        recorder.reset();
        await engine.sync(pullKinds: const {});

        final selectStars = recorder.selects
            .where((entry) => entry.$1.contains('SELECT * FROM "test_items"'))
            .length;

        expect(
          selectStars,
          0,
          reason:
              'BasePrecisionRecovery issued SELECT * FROM "test_items" on '
              'a SynchronizableTable instead of projecting id + updated_at '
              '(actual selectStars: $selectStars, toJsonCalls: $toJsonCalls '
              'for $updateCount updates).',
        );
        expect(
          toJsonCalls,
          0,
          reason:
              'BasePrecisionRecovery called table.map + updatedAtOf -> '
              'toJson() $toJsonCalls times during push for $updateCount '
              'millisecond-precision updates.',
        );
      },
    );
  });

  group('SC-8: SSOT violations & OutboxService ArgumentError drift', () {
    test('SC-8a: OutboxService.getStuck and resetStuck preserve ArgumentError '
        'consistently with deleteStuck and SyncDatabaseMixin', () async {
      final (db, _) = _openRecordedDb();
      final outbox = OutboxService(db);

      // Baseline: deleteStuck preserves ArgumentError.
      await expectLater(
        outbox.deleteStuck(minTryCount: 0),
        throwsArgumentError,
      );
      // Bug: getStuck & resetStuck swallow ArgumentError into
      // DatabaseException due to hand-duplicated try/catch wrappers.
      await expectLater(
        outbox.getStuck(minTryCount: 0),
        throwsArgumentError,
        reason:
            'OutboxService.getStuck wraps ArgumentError into '
            'DatabaseException instead of rethrowing like deleteStuck.',
      );
      await expectLater(
        outbox.resetStuck(minTryCount: 0),
        throwsArgumentError,
        reason:
            'OutboxService.resetStuck wraps ArgumentError into '
            'DatabaseException instead of rethrowing like deleteStuck.',
      );
    });

    test(
      'SC-8b: core package maintains SSOT (Op.baseUpdatedAt on base class, '
      'single _delay helper, unified SQL quoting, no raw field literals)',
      () {
        final root = _packageRoot();
        final libDartFiles = Directory('$root/lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where(
              (f) =>
                  f.path.endsWith('.dart') &&
                  !f.path.endsWith('.drift.dart') &&
                  !f.path.endsWith('.g.dart'),
            )
            .toList();

        final opSrc = File('$root/lib/src/op.dart').readAsStringSync();
        final changedFieldsSrc = File('$root/lib/src/changed_fields.dart')
            .readAsStringSync();

        var baseOfCount = 0;
        var delayCopies = 0;
        var rawInterpolatedQuotes = 0;
        for (final file in libDartFiles) {
          final src = file.readAsStringSync();
          baseOfCount += RegExp(r'DateTime\?\s+_baseOf\s*\(')
              .allMatches(src)
              .length;
          delayCopies += RegExp(r'Future<bool>\s+_delay\s*\(')
              .allMatches(src)
              .length;
          rawInterpolatedQuotes += RegExp(r'\b(?:FROM|WHERE|SELECT)\s+"\$')
              .allMatches(src)
              .length;
        }
        // Matches both traditional and Dart 3.14 primary-constructor Op
        // declarations before UpsertOp.
        final opHeaderEnd = opSrc.indexOf('class UpsertOp');
        final opSection = opHeaderEnd > 0
            ? opSrc.substring(0, opHeaderEnd)
            : opSrc;
        final opBaseHasField = RegExp(
          r'sealed class Op\b[\s\S]*?\bbaseUpdatedAt\b',
        ).hasMatch(opSection);

        expect(
          opBaseHasField,
          isTrue,
          reason:
              'Op lacks baseUpdatedAt on the sealed base class '
              '(opBaseHasField=$opBaseHasField, _baseOf=$baseOfCount, '
              '_delay=$delayCopies, '
              'ChangedFieldsDiff references SyncFields='
              '${changedFieldsSrc.contains('SyncFields.')}, '
              'unescaped SQL identifier quotes=$rawInterpolatedQuotes).',
        );
        expect(baseOfCount, 0);
        expect(delayCopies, lessThanOrEqualTo(1));
        expect(changedFieldsSrc, contains('SyncFields.'));
        expect(rawInterpolatedQuotes, 0);
      },
    );
  });

  group('SC-9: God-Object code-line ceiling & OutboxService wrapper bloat', () {
    int countCodeLines(File file) {
      var count = 0;
      var inBlockComment = false;
      for (final line in file.readAsLinesSync()) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        if (inBlockComment) {
          if (trimmed.contains('*/')) inBlockComment = false;
          continue;
        }
        if (trimmed.startsWith('//')) continue;
        if (trimmed.startsWith('/*')) {
          if (!trimmed.contains('*/')) inBlockComment = true;
          continue;
        }
        count++;
      }
      return count;
    }

    test('sync_engine.dart stays within 1,250 non-comment code lines and '
        'outbox_service.dart stays within 180 non-comment code lines', () {
      final root = _packageRoot();
      final engineCodeLines = countCodeLines(
        File('$root/lib/src/sync_engine.dart'),
      );
      final outboxServiceCodeLines = countCodeLines(
        File('$root/lib/src/services/outbox_service.dart'),
      );

      expect(
        engineCodeLines,
        lessThanOrEqualTo(1250),
        reason:
            'sync_engine.dart has $engineCodeLines non-comment code lines '
            '(target <= 1,250 via retry_scheduler.dart + schema_graph.dart) '
            'and outbox_service.dart has $outboxServiceCodeLines code lines '
            '(target <= 180 via shared _guard<T>).',
      );
      expect(outboxServiceCodeLines, lessThanOrEqualTo(180));
    });
  });
}
