// Deterministic SQLite EXPLAIN QUERY PLAN, lifecycle GC/leak, linear
// conflict-merge, and PullService batching regression suite for
// `offline_first_sync_drift` (SC-13..SC-17).
//
// Guards all verified invariants with zero wall-clock timing flakiness.
import 'dart:async';
import 'dart:collection';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:leak_tracker/leak_tracker.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _itemKind = 'test_item';
const _cardKind = 'card';
const _scopedKind = 'scoped_item';
final _baseTime = DateTime.utc(2026, 5, 1, 12);

/// Records SQL statements, bound arguments, and Drift batch invocations.
final class _SqlRecorder extends QueryInterceptor {
  int batches = 0;
  final List<int> batchStatementCounts = [];
  final List<(String sql, List<Object?> args)> selects = [];
  final List<(String sql, List<Object?> args)> inserts = [];

  void reset() {
    batches = 0;
    batchStatementCounts.clear();
    selects.clear();
    inserts.clear();
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    batches++;
    batchStatementCounts.add(statements.arguments.length);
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
}

/// Scriptable transport for Round 2 pull/sync scenarios.
final class _ScriptedTransport implements TransportAdapter {
  _ScriptedTransport({this.onPull});

  PullPage Function(String kind, DateTime updatedSince, int pageSize)? onPull;

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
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

/// Thin `MapBase` wrapper counting every value lookup to prove asymptotic
/// traversal complexity (`O(D)` vs `O(D^2)`) deterministically.
final class _CountingMap extends MapBase<String, Object?> {
  _CountingMap(this._inner, this._counter);

  final Map<String, Object?> _inner;
  final _ReadCounter _counter;

  @override
  Object? operator [](Object? key) {
    _counter.reads++;
    return _inner[key];
  }

  @override
  void operator []=(String key, Object? value) => _inner[key] = value;

  @override
  void clear() => _inner.clear();

  @override
  Iterable<String> get keys => _inner.keys;

  @override
  Object? remove(Object? key) => _inner.remove(key);
}

final class _ReadCounter {
  int reads = 0;
}

Map<String, Object?> _nestedChain(
  int depth, {
  required String leafValue,
  required _ReadCounter counter,
}) {
  Map<String, Object?> current = _CountingMap(<String, Object?>{
    'leaf': leafValue,
  }, counter);
  for (var level = depth - 1; level >= 1; level--) {
    current = _CountingMap(<String, Object?>{'nested': current}, counter);
  }
  return current;
}

(TestDatabase, _SqlRecorder) _openRecordedDb() {
  final recorder = _SqlRecorder();
  final db = TestDatabase(NativeDatabase.memory().interceptWith(recorder));
  addTearDown(db.close);
  return (db, recorder);
}

Future<List<String>> _explainPlan(
  GeneratedDatabase db,
  String sql,
  List<Object?> args,
) async {
  final rows = await db
      .customSelect(
        'EXPLAIN QUERY PLAN $sql',
        variables: [for (final arg in args) Variable<Object>(arg)],
      )
      .get();
  return [for (final row in rows) row.read<String>('detail')];
}

SyncableTable<TestItem> _testItemTable(TestDatabase db) =>
    SyncableTable<TestItem>(
      kind: _itemKind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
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

/// Creates a `SyncEngine`, attaches an active `watchOutboxEntry` consumer via
/// `drain()` (which listens until the stream closes without holding a
/// subscription reference in the caller frame), disposes the engine, and
/// returns a `WeakReference` to verify GC collection.
Future<WeakReference<SyncEngine<TestDatabase>>>
_createAndDisposeWithActiveWatcher(TestDatabase db) async {
  final engine = SyncEngine<TestDatabase>(
    db: db,
    transport: _ScriptedTransport(),
    tables: [_testItemTable(db)],
  );
  unawaited(engine.watchOutboxEntry(_itemKind, 'item-1').drain<void>());
  await Future<void>.delayed(Duration.zero);
  engine.dispose();
  return WeakReference(engine);
}

void main() {
  group(
    'SC-13: O(N^2) SQLite query plan on EVERY enqueue & SyncWriter write',
    () {
      test(
        'SC-13a: _foldIntoQueued (every SyncWriter write) looks up the entity '
        'via idx_sync_outbox_kind_entity, NOT by scanning idx_sync_outbox_kind_ts',
        () async {
          final (db, recorder) = _openRecordedDb();
          await db.ensureSyncIndexes();

          recorder.reset();
          await db.enqueueCoalescing(
            UpsertOp(
              opId: 'op-1',
              kind: _itemKind,
              id: 'e-1',
              localTimestamp: _baseTime,
              payloadJson: const {'id': 'e-1', 'name': 'one'},
            ),
          );

          final (sql, args) = recorder.selects.singleWhere(
            (entry) => entry.$1.contains('never_taken'),
          );
          final plan = await _explainPlan(db, sql, args);

          expect(
            plan.first,
            contains('idx_sync_outbox_kind_entity (kind=? AND entity_id=?)'),
            reason:
                '_foldIntoQueued uses ORDER BY ts DESC without unary +ts, so '
                'SQLite picks idx_sync_outbox_kind_ts (kind=?) and scans EVERY '
                'queued op of the kind on every SyncWriter insert/update '
                '(O(N^2) for N offline writes). Actual plan: $plan',
          );
        },
      );

      test(
        'SC-13b: enqueue base_updated_at subquery looks up the entity via '
        'idx_sync_outbox_kind_entity, NOT by scanning idx_sync_outbox_kind_ts',
        () async {
          final (db, recorder) = _openRecordedDb();
          await db.ensureSyncIndexes();

          recorder.reset();
          await db.enqueue(
            UpsertOp(
              opId: 'op-edit-1',
              kind: _itemKind,
              id: 'e-1',
              localTimestamp: _baseTime,
              payloadJson: const {'id': 'e-1', 'name': 'edited'},
              baseUpdatedAt: _baseTime,
            ),
          );

          final (sql, args) = recorder.inserts.singleWhere(
            (entry) => entry.$1.contains('INSERT INTO sync_outbox'),
          );
          final plan = await _explainPlan(db, sql, args);

          expect(
            plan.any(
              (step) => step.contains(
                'idx_sync_outbox_kind_entity (kind=? AND entity_id=?)',
              ),
            ),
            isTrue,
            reason:
                'enqueue() base_updated_at subquery uses ORDER BY ts DESC '
                'without unary +ts, so SQLite picks idx_sync_outbox_kind_ts '
                '(kind=?) and scans EVERY queued row of that kind on every '
                'update enqueue (O(N^2) for N offline updates). Actual plan: '
                '$plan',
          );
        },
      );
    },
  );

  group('SC-14: SyncEngine.watchOutboxEntries memory leak & zombie stream', () {
    test('SC-14a: engine.dispose() closes active watchOutboxEntry streams and '
        'stops zombie SQL queries on subsequent DB writes', () async {
      final (db, recorder) = _openRecordedDb();
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: _ScriptedTransport(),
        tables: [_testItemTable(db)],
      );

      var done = false;
      final emissions = <List<OutboxEntry>>[];
      final sub = engine
          .watchOutboxEntry(_itemKind, 't1')
          .listen(emissions.add, onDone: () => done = true);
      addTearDown(sub.cancel);

      await pumpEventQueue();
      expect(emissions, hasLength(1));

      engine.dispose();
      await pumpEventQueue();

      recorder.reset();
      await db.enqueue(
        UpsertOp(
          opId: 'after-dispose',
          kind: _itemKind,
          id: 't1',
          localTimestamp: _baseTime,
          payloadJson: const {'id': 't1', 'name': 'zombie'},
        ),
      );
      await pumpEventQueue();

      final zombieLeftJoinSelects = recorder.selects
          .where((entry) => entry.$1.contains('LEFT JOIN sync_outbox_meta'))
          .length;

      expect(
        done,
        isTrue,
        reason:
            'SyncEngine.dispose() closes _retryChanges without closing '
            'watchOutboxEntries controllers or cancelling Drift rowsSub '
            '(done=$done, postDisposeEmissions=${emissions.length - 1}, '
            'zombieSelects=$zombieLeftJoinSelects).',
      );
      expect(zombieLeftJoinSelects, 0);
    });

    test('SC-14b: disposed SyncEngine is GC-collected even when a caller '
        'relied on engine.dispose() to close watchOutboxEntry', () async {
      final db = TestDatabase();
      addTearDown(db.close);

      final engineRef = await _createAndDisposeWithActiveWatcher(db);

      await forceGC(
        fullGcCycles: defaultNumberOfGcCycles,
        timeout: const Duration(seconds: 10),
      );

      expect(
        engineRef.target,
        isNull,
        reason:
            'Disposed SyncEngine was pinned in RAM and could not be '
            'GC-collected because db.streamQueries retained rowsSub -> '
            'emit() -> SyncEngine after engine.dispose().',
      );
    });
  });

  group('SC-15: Missing indexes, full-table SCANs & TEMP B-TREE sorts', () {
    test('SC-15a: countStuckOutbox (all kinds) does not full-table SCAN '
        'sync_outbox', () async {
      final (db, recorder) = _openRecordedDb();
      await db.ensureSyncIndexes();

      recorder.reset();
      await db.countStuckOutbox(minTryCount: 5);

      final (sql, args) = recorder.selects.single;
      final plan = await _explainPlan(db, sql, args);

      expect(
        plan.every((step) => step.contains('INDEX')),
        isTrue,
        reason:
            'countStuckOutbox(minTryCount: 5) executes a full table SCAN '
            'on sync_outbox because no index covers try_count. Plan: $plan',
      );
    });

    test('SC-15b: multi-kind getOutboxEntries, getStuckOutbox, and '
        'getUnresolvedConflicts avoid TEMP B-TREE sorts', () async {
      final (db, recorder) = _openRecordedDb();
      await db.ensureSyncIndexes();
      const multiKinds = {_itemKind, _cardKind, _scopedKind};

      recorder.reset();
      await db.getOutboxEntries(kinds: multiKinds);
      final (entriesSql, entriesArgs) = recorder.selects.single;
      final entriesPlan = await _explainPlan(db, entriesSql, entriesArgs);

      recorder.reset();
      await db.getStuckOutbox(minTryCount: 5, kinds: multiKinds);
      final (stuckSql, stuckArgs) = recorder.selects.single;
      final stuckPlan = await _explainPlan(db, stuckSql, stuckArgs);

      recorder.reset();
      await db.getUnresolvedConflicts(kinds: multiKinds);
      final (conflictsSql, conflictsArgs) = recorder.selects.single;
      final conflictsPlan = await _explainPlan(db, conflictsSql, conflictsArgs);

      final tempBtrees = <String, List<String>>{
        if (entriesPlan.any((s) => s.contains('TEMP B-TREE')))
          'getOutboxEntries': entriesPlan,
        if (stuckPlan.any((s) => s.contains('TEMP B-TREE')))
          'getStuckOutbox': stuckPlan,
        if (conflictsPlan.any((s) => s.contains('TEMP B-TREE')))
          'getUnresolvedConflicts': conflictsPlan,
      };

      expect(
        tempBtrees,
        isEmpty,
        reason:
            'Multi-kind outbox queries omit the +kind index hint used by '
            'takeOutbox, causing TEMP B-TREE sorts across all rows of those '
            'kinds: $tempBtrees',
      );
    });

    test(
      'SC-15c: _unblockedPullKinds checks blocker existence with O(1) '
      'EXISTS/LIMIT 1 or covering index instead of scanning every blocker row',
      () async {
        final (db, recorder) = _openRecordedDb();
        await db.ensureSyncIndexes();
        await db.setCursor(
          CursorKinds.fullResync,
          Cursor(ts: _baseTime, lastId: ''),
        );

        final engine = SyncEngine<TestDatabase>(
          db: db,
          transport: _ScriptedTransport(),
          tables: [_testItemTable(db), _cardTable(db)],
          config: SyncConfig(
            clock: () => _baseTime.add(const Duration(minutes: 1)),
            batchMultiKindSync: true,
            pullBlockedByOutboxKinds: const {
              _cardKind: {_itemKind},
            },
          ),
        );
        addTearDown(engine.dispose);

        recorder.reset();
        await engine.sync(pushKinds: const {});

        final (sql, args) = recorder.selects.singleWhere(
          (entry) =>
              entry.$1.contains('sync_outbox') &&
              entry.$1.contains('try_count < ?'),
        );
        final plan = await _explainPlan(db, sql, args);

        expect(
          plan.any((step) => step.contains('COVERING INDEX')) ||
              sql.contains('EXISTS'),
          isTrue,
          reason:
              '_unblockedPullKinds runs SELECT DISTINCT kind WHERE kind IN '
              '(...) AND try_count < ?, heap-fetching every queued row of '
              'every blocker kind instead of stopping at 1 row (EXISTS / '
              'COVERING INDEX on (kind, try_count)). SQL: $sql | Plan: $plan',
        );
      },
    );
  });

  group('SC-16: ConflictUtils.preservingMerge O(D^2) nested-map traversal', () {
    test('merging a depth-20 nested map chain reads entries in O(D) rather '
        'than O(D^2) redundant deepEquals passes', () {
      const smallDepth = 10;
      const largeDepth = 20;

      final smallCounter = _ReadCounter();
      ConflictUtils.preservingMerge(
        _nestedChain(smallDepth, leafValue: 'local', counter: smallCounter),
        _nestedChain(smallDepth, leafValue: 'server', counter: smallCounter),
      );

      final largeCounter = _ReadCounter();
      ConflictUtils.preservingMerge(
        _nestedChain(largeDepth, leafValue: 'local', counter: largeCounter),
        _nestedChain(largeDepth, leafValue: 'server', counter: largeCounter),
      );

      // Doubling depth from 10 to 20 must scale linearly (~2.0x), not
      // quadratically (~3.7x–4.0x) from re-running deepEquals at every level.
      final scalingRatio = largeCounter.reads / smallCounter.reads;
      expect(
        scalingRatio,
        lessThan(2.5),
        reason:
            'ConflictUtils._preservingMerge runs deepEquals down the full '
            'nested subtree in Pass 1 and then recurses _preservingMerge in '
            'Pass 2, producing O(D^2) reads: depth=$smallDepth took '
            '${smallCounter.reads} reads, depth=$largeDepth took '
            '${largeCounter.reads} reads (ratio: '
            '${scalingRatio.toStringAsFixed(2)}x; linear is ~2.00x).',
      );
    });
  });

  group(
    'SC-17: PullService empty-batch round-trip & empty-outbox IN binding',
    () {
      test('SC-17a: pulling a page of unknown tombstones (stored.isEmpty) does '
          'not execute an empty Drift runBatched([]) round-trip', () async {
        final (db, recorder) = _openRecordedDb();
        await db.ensureSyncIndexes();
        await db.setCursor(
          CursorKinds.fullResync,
          Cursor(ts: _baseTime, lastId: ''),
        );

        final transport = _ScriptedTransport(
          onPull: (kind, updatedSince, pageSize) => PullPage(
            items: [
              for (var i = 0; i < 20; i++)
                {
                  'id': 'gone-$i',
                  'name': 'Gone $i',
                  'updated_at': _baseTime
                      .add(Duration(seconds: i + 1))
                      .toIso8601String(),
                  'deleted_at': _baseTime
                      .add(Duration(seconds: i + 1))
                      .toIso8601String(),
                },
            ],
          ),
        );

        final engine = SyncEngine<TestDatabase>(
          db: db,
          transport: transport,
          tables: [_testItemTable(db)],
          config: SyncConfig(
            clock: () => _baseTime.add(const Duration(minutes: 1)),
          ),
        );
        addTearDown(engine.dispose);

        recorder.reset();
        await engine.sync(pushKinds: const {});

        final emptyBatches = recorder.batchStatementCounts
            .where((count) => count == 0)
            .length;

        expect(
          emptyBatches,
          0,
          reason:
              'When stored.isEmpty (all rows are unknown tombstones or '
              'waiting on local ops), PullService still calls _db.batch(...) '
              'which issues runBatched with 0 statements '
              '(actual emptyBatches=$emptyBatches).',
        );
      });

      test('SC-17b: pulling pages when sync_outbox is empty avoids binding '
          'pageSize IN-clause variables per page', () async {
        const pageSize = 100;
        final (db, recorder) = _openRecordedDb();
        await db.ensureSyncIndexes();
        await db.setCursor(
          CursorKinds.fullResync,
          Cursor(ts: _baseTime, lastId: ''),
        );

        var pageNumber = 0;
        final transport = _ScriptedTransport(
          onPull: (kind, updatedSince, limit) {
            pageNumber++;
            if (pageNumber > 2) return const PullPage(items: []);
            final offset = (pageNumber - 1) * pageSize;
            return PullPage(
              items: [
                for (var i = 0; i < pageSize; i++)
                  {
                    'id': 'row-${offset + i}',
                    'name': 'Row ${offset + i}',
                    'updated_at': _baseTime
                        .add(Duration(seconds: offset + i + 1))
                        .toIso8601String(),
                  },
              ],
              nextPageToken: pageNumber == 1 ? 'p2' : null,
            );
          },
        );

        final engine = SyncEngine<TestDatabase>(
          db: db,
          transport: transport,
          tables: [_testItemTable(db)],
          config: SyncConfig(
            pageSize: pageSize,
            clock: () => _baseTime.add(const Duration(minutes: 1)),
          ),
        );
        addTearDown(engine.dispose);

        recorder.reset();
        await engine.sync(pushKinds: const {});

        final outboxBoundArgs = recorder.selects
            .where((entry) => entry.$1.contains('FROM sync_outbox'))
            .fold<int>(0, (sum, entry) => sum + entry.$2.length);

        expect(
          outboxBoundArgs,
          lessThanOrEqualTo(10),
          reason:
              'Even with sync_outbox completely empty, PullService runs '
              'queuedEntityIds with 101 bound variables per 100-row page '
              '(actual total bound args across 2 pages: $outboxBoundArgs).',
        );
      });
    },
  );
}
