// Deterministic StuckOperationsService query-plan & SQL batching, EventBus
// zero-listener allocation gating, and SyncErrorInfo cause-unwrapping
// regression suite for `offline_first_sync_drift` (SC-20..SC-22).
//
// Guards all verified invariants with zero wall-clock timing flakiness.
import 'dart:async';
import 'dart:collection';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _itemKind = 'test_item';
final _baseTime = DateTime.utc(2026, 6, 1, 12);

/// Records SQL selects, updates, inserts, and batch operations executed
/// through Drift.
final class _SqlRecorder extends QueryInterceptor {
  final List<(String sql, List<Object?> args)> selects = [];
  final List<(String sql, List<Object?> args)> updates = [];
  final List<(String sql, List<Object?> args)> batchStatements = [];

  void reset() {
    selects.clear();
    updates.clear();
    batchStatements.clear();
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
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    updates.add((statement, args));
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    for (final arg in statements.arguments) {
      batchStatements.add((
        statements.statements[arg.statementIndex],
        arg.arguments,
      ));
    }
    return super.runBatched(executor, statements);
  }
}

/// Scriptable transport for Round 3 core scenarios.
final class _ScriptedTransport implements TransportAdapter {
  _ScriptedTransport({this.onPush, this.onPull, this.onFetch});

  Future<BatchPushResult> Function(List<Op> ops)? onPush;
  Future<PullPage> Function(String kind, DateTime updatedSince, int pageSize)?
  onPull;
  Future<FetchResult> Function(String kind, String id)? onFetch;

  @override
  Future<BatchPushResult> push(List<Op> ops) async => onPush != null
      ? await onPush!(ops)
      : BatchPushResult(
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
  }) async => onPull != null
      ? await onPull!(kind, updatedSince, pageSize)
      : const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      onFetch != null ? await onFetch!(kind, id) : const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

final class _ReadCounter {
  int reads = 0;
}

/// Thin `MapBase` wrapper counting every key lookup so `ConflictUtils.mergeInfoOf`
/// traversal is measured deterministically without timing jitter.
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

/// Minimal `StreamController<SyncEvent>` reporting `hasListener == false` while
/// recording every event eagerly constructed and handed to `add()`.
final class _NoListenerEventController implements StreamController<SyncEvent> {
  final List<SyncEvent> addedEvents = [];
  bool _closed = false;

  @override
  bool get hasListener => false;

  @override
  bool get isClosed => _closed;

  @override
  bool get isPaused => false;

  @override
  void add(SyncEvent event) {
    if (_closed) throw StateError('Controller is closed');
    addedEvents.add(event);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(
    Stream<SyncEvent> source, {
    bool? cancelOnError,
  }) async {}

  @override
  Future<void> close() async {
    _closed = true;
  }

  @override
  Future<void> get done => Future<void>.value();

  @override
  ControllerCallback? get onCancel => null;

  @override
  set onCancel(ControllerCallback? onCancelHandler) {}

  @override
  ControllerCallback? get onListen => null;

  @override
  set onListen(ControllerCallback? onListenHandler) {}

  @override
  ControllerCallback? get onPause => null;

  @override
  set onPause(ControllerCallback? onPauseHandler) {}

  @override
  ControllerCallback? get onResume => null;

  @override
  set onResume(ControllerCallback? onResumeHandler) {}

  @override
  StreamSink<SyncEvent> get sink => throw UnimplementedError();

  @override
  Stream<SyncEvent> get stream => const Stream<SyncEvent>.empty();
}

(TestDatabase, _SqlRecorder) _openRecordedDb() {
  final recorder = _SqlRecorder();
  final db = TestDatabase(NativeDatabase.memory().interceptWith(recorder));
  return (db, recorder);
}

SyncableTable<TestItem> _itemsTable(TestDatabase db) => SyncableTable<TestItem>(
  kind: _itemKind,
  table: db.testItems,
  fromJson: TestItem.fromJson,
  toJson: (item) => item.toJson(),
  toInsertable: (item) => item.toInsertable(),
  getId: (item) => item.id,
);

Future<List<String>> _explainPlan(
  TestDatabase db,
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

void main() {
  group('SC-20: StuckOperationsService O(S*N) query plan & redundant '
      '_handOver SQL round-trips', () {
    test(
      'SC-20a: StuckOperationsService._stuckOf uses '
      'idx_sync_outbox_kind_entity (kind=? AND entity_id=?) instead of '
      'scanning idx_sync_outbox_kind_ts (kind=?) across all queued ops',
      () async {
        final (db, recorder) = _openRecordedDb();
        addTearDown(db.close);
        await db.ensureSyncIndexes();

        final serverItem = {
          'id': 'stuck-1',
          'name': 'Server version',
          'updated_at': _baseTime.toIso8601String(),
        };
        final engine = SyncEngine(
          db: db,
          transport: _ScriptedTransport(
            onFetch: (kind, id) async => FetchSuccess(data: serverItem),
          ),
          tables: [_itemsTable(db)],
          config: const SyncConfig(maxOutboxTryCount: 3),
        );
        addTearDown(engine.dispose);

        // Seed 1 stuck op and several non-stuck ops of the same kind.
        await db.outbox.enqueue(
          UpsertOp(
            opId: 'op-stuck',
            kind: _itemKind,
            id: 'stuck-1',
            localTimestamp: _baseTime,
            payloadJson: serverItem,
            baseUpdatedAt: _baseTime,
          ),
        );
        for (var i = 0; i < 3; i++) {
          await db.outbox.incrementTryCount(['op-stuck']);
        }
        for (var i = 0; i < 20; i++) {
          await db.outbox.enqueue(
            UpsertOp(
              opId: 'op-live-$i',
              kind: _itemKind,
              id: 'live-$i',
              localTimestamp: _baseTime.add(Duration(seconds: i + 1)),
              payloadJson: {
                'id': 'live-$i',
                'name': 'Live $i',
                'updated_at': _baseTime.toIso8601String(),
              },
            ),
          );
        }

        recorder.reset();
        await engine.dropStuckOperations();

        final stuckOfSelects = recorder.selects.where(
          (entry) =>
              entry.$1.contains('FROM sync_outbox') &&
              entry.$1.contains('SELECT op_id, base_updated_at'),
        );
        expect(stuckOfSelects, isNotEmpty);

        final (sql, args) = stuckOfSelects.first;
        final plan = await _explainPlan(db, sql, args);
        final planText = plan.join('\n');

        // Because ORDER BY ts, rowid omits unary `+ts`, SQLite chooses
        // `idx_sync_outbox_kind_ts (kind=?)` and scans every queued row of
        // `kind` on every stuck entity dropped: O(S * N).
        expect(
          planText,
          contains('idx_sync_outbox_kind_entity (kind=? AND entity_id=?)'),
          reason:
              'StuckOperationsService._stuckOf should seek by '
              '(kind, entity_id) via idx_sync_outbox_kind_entity (using '
              'ORDER BY +ts, rowid), not scan every op of the kind via '
              'idx_sync_outbox_kind_ts. Actual EXPLAIN QUERY PLAN:\n$planText',
        );
      },
    );

    test('SC-20b: StuckOperationsService._discard + _handOver does not '
        're-query and re-update sync_outbox 3x/2x for the same (kind, id) '
        'inside one transaction', () async {
      final (db, recorder) = _openRecordedDb();
      addTearDown(db.close);
      await db.ensureSyncIndexes();

      final t0 = _baseTime;
      final t1 = _baseTime.add(const Duration(seconds: 10));
      final t2 = _baseTime.add(const Duration(seconds: 20));

      await db
          .into(db.testItems)
          .insert(
            TestItem(
              id: 'item-1',
              name: 'Newer local edit',
              updatedAt: t2,
            ).toInsertable(),
          );

      // Older stuck op with a base version.
      await db.outbox.enqueue(
        UpsertOp(
          opId: 'op-stuck',
          kind: _itemKind,
          id: 'item-1',
          localTimestamp: t1,
          payloadJson: {
            'id': 'item-1',
            'name': 'Stuck edit',
            'updated_at': t1.toIso8601String(),
          },
          baseUpdatedAt: t0,
        ),
      );
      for (var i = 0; i < 3; i++) {
        await db.outbox.incrementTryCount(['op-stuck']);
      }

      // Newer non-stuck edit queued behind the stuck op with changedFields.
      await db.outbox.enqueue(
        UpsertOp(
          opId: 'op-newer',
          kind: _itemKind,
          id: 'item-1',
          localTimestamp: t2,
          payloadJson: {
            'id': 'item-1',
            'name': 'Newer local edit',
            'updated_at': t2.toIso8601String(),
          },
          baseUpdatedAt: t1,
          changedFields: const {'name'},
        ),
      );

      final engine = SyncEngine(
        db: db,
        transport: _ScriptedTransport(
          onFetch: (kind, id) async => FetchSuccess(
            data: {
              'id': 'item-1',
              'name': 'Server title',
              'updated_at': t0.toIso8601String(),
            },
          ),
        ),
        tables: [_itemsTable(db)],
        config: const SyncConfig(maxOutboxTryCount: 3),
      );
      addTearDown(engine.dispose);

      recorder.reset();
      await engine.dropStuckOperations();

      // Count sync_outbox reads/writes performed inside _discard/_handOver
      // (excluding the initial _stuckRows page query and _stuckOf lookup).
      final handOverSelects = recorder.selects.where((entry) {
        final sql = entry.$1;
        return sql.contains('FROM sync_outbox') &&
            !sql.contains('GROUP BY kind, entity_id') &&
            !sql.contains('SELECT op_id, base_updated_at');
      }).toList();

      final handOverUpdates = [
        ...recorder.updates.where(
          (entry) => entry.$1.contains('UPDATE sync_outbox'),
        ),
        ...recorder.batchStatements.where(
          (entry) => entry.$1.contains('UPDATE sync_outbox'),
        ),
      ];

      // Currently executes 3 separate SELECTs on sync_outbox for the exact
      // same (kind, id):
      //   1. _laterOps (`SELECT op, changed_fields ...`)
      //   2. rebaseAll -> queuedEntityIds (`SELECT DISTINCT entity_id ...`)
      //   3. rebaseAll -> _carryServerRow (`SELECT op_id, payload, changed_fields ...`)
      // and 2 separate UPDATEs (`base_updated_at` then batch `payload`).
      expect(
        handOverSelects.length,
        lessThanOrEqualTo(1),
        reason:
            'After _laterOps reads sync_outbox for (kind, id) inside the '
            '_discard transaction, _handOver should not run 2 extra SELECTs '
            '(queuedEntityIds + _carryServerRow) on the same (kind, id). '
            'Actual SELECTs (${handOverSelects.length}): '
            '${handOverSelects.map((e) => e.$1).toList()}',
      );
      expect(
        handOverUpdates.length,
        lessThanOrEqualTo(1),
        reason:
            '_handOver should combine base_updated_at and payload updates '
            'into a single UPDATE statement per later op instead of running '
            'separate rebase + _carryServerRow updates. '
            'Actual UPDATEs (${handOverUpdates.length}): '
            '${handOverUpdates.map((e) => e.$1).toList()}',
      );
    });
  });

  group('SC-21: EventBus zero-listener CPU & allocation waste', () {
    test('SC-21a: ConflictService runs ConflictUtils.mergeInfoOf full '
        'deepEquals even when engine.events has 0 external listeners', () async {
      Future<int> runManualMerge({required bool attachListener}) async {
        final db = TestDatabase(NativeDatabase.memory());
        final t0 = _baseTime;
        final tServer = _baseTime.add(const Duration(seconds: 5));
        final nestedPayload = <String, Object?>{
          for (var i = 0; i < 20; i++) 'k$i': 'v$i',
        };
        final localRow = <String, Object?>{
          'id': 'item-1',
          'name': 'Local name',
          'updated_at': t0.toIso8601String(),
          'meta': Map<String, Object?>.of(nestedPayload),
        };
        final serverRow = <String, Object?>{
          'id': 'item-1',
          'name': 'Server name',
          'updated_at': tServer.toIso8601String(),
          'meta': <String, Object?>{
            for (var i = 0; i < 20; i++) 'k$i': i == 19 ? 'server-v19' : 'v$i',
          },
        };

        final counter = _ReadCounter();
        var pushCall = 0;
        final transport = _ScriptedTransport(
          onPush: (ops) async {
            pushCall++;
            if (pushCall == 1) {
              return BatchPushResult(
                results: [
                  OpPushResult(
                    opId: ops.single.opId,
                    result: PushConflict(
                      serverData: serverRow,
                      serverTimestamp: tServer,
                    ),
                  ),
                ],
              );
            }
            // Resolution push: accept without reading `op.payloadJson`.
            return BatchPushResult(
              results: [
                OpPushResult(
                  opId: ops.single.opId,
                  result: PushSuccess(
                    serverData: {
                      'id': 'item-1',
                      'name': 'Merged name',
                      'updated_at': _baseTime
                          .add(const Duration(seconds: 10))
                          .toIso8601String(),
                    },
                  ),
                ),
              ],
            );
          },
        );

        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [_itemsTable(db)],
          config: SyncConfig(
            conflictStrategy: ConflictStrategy.manual,
            conflictResolver: (conflict) async =>
                AcceptMerged(<String, Object?>{
                  'id': 'item-1',
                  'name': 'Merged name',
                  'updated_at': tServer.toIso8601String(),
                  'meta': _CountingMap(
                    Map<String, Object?>.of(nestedPayload),
                    counter,
                  ),
                }),
          ),
        );
        StreamSubscription<SyncEvent>? sub;
        try {
          await db.outbox.enqueue(
            UpsertOp(
              opId: 'op-1',
              kind: _itemKind,
              id: 'item-1',
              localTimestamp: t0,
              payloadJson: localRow,
              baseUpdatedAt: t0,
            ),
          );

          if (attachListener) {
            sub = engine.events.listen((_) {});
          }

          final stats = await engine.sync(pullKinds: const {});
          expect(stats.conflictsResolved, 1);
          return counter.reads;
        } finally {
          await sub?.cancel();
          engine.dispose();
          await db.close();
        }
      }

      final readsWithListener = await runManualMerge(attachListener: true);
      final readsWithoutListener = await runManualMerge(attachListener: false);

      // `_resolutionOp`'s `_fingerprint` reads the 20 nested keys once (20
      // reads). `ConflictUtils.mergeInfoOf` reads all 20 nested keys twice
      // more (once vs local, once vs server = +40 reads) solely to build a
      // `DataMergedEvent`. With 0 listeners on `engine.events`, `mergeInfoOf`
      // should be skipped entirely.
      expect(readsWithListener, greaterThanOrEqualTo(60));
      expect(
        readsWithoutListener,
        lessThan(readsWithListener),
        reason:
            'With 0 listeners on engine.events, ConflictService should skip '
            'ConflictUtils.mergeInfoOf (which exists solely for '
            'DataMergedEvent). Measured nested map reads: '
            '0-listener=$readsWithoutListener vs 1-listener=$readsWithListener '
            '(permanent _forwardEvent subscription hides zero-listener state).',
      );
    });

    test(
      'SC-21b: PullService eagerly copies page rows and emits '
      'non-error progress events even when events.hasListener is false',
      () async {
        final db = TestDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        final table = _itemsTable(db);
        final events = _NoListenerEventController();
        addTearDown(events.close);

        final pullService = PullService(
          db: db,
          transport: _ScriptedTransport(
            onPull: (kind, updatedSince, pageSize) async => PullPage(
              items: [
                for (var i = 0; i < 5; i++)
                  {
                    'id': 'item-$i',
                    'name': 'Item $i',
                    'updated_at': _baseTime
                        .add(Duration(seconds: i))
                        .toIso8601String(),
                  },
              ],
            ),
          ),
          tables: {_itemKind: table},
          cursorService: CursorService(db),
          config: const SyncConfig(eventsCarryRows: true, pageSize: 50),
          events: events,
        );

        final stats = await pullService.pullKind(_itemKind);
        expect(stats.pulled, 5);

        // When `events.hasListener` is false, PullService should skip building
        // `[...jsons.nonNulls]` and emitting CacheUpdateEvent /
        // PullPageProcessedEvent / SyncProgress.
        expect(
          events.addedEvents,
          isEmpty,
          reason:
              'PullService eagerly constructed and emitted '
              '${events.addedEvents.length} events '
              '(${events.addedEvents.map((e) => e.runtimeType).toList()}) '
              'including a copied PullPageProcessedEvent.rows list even though '
              'events.hasListener is false.',
        );
      },
    );
  });

  group('SC-22: SyncErrorInfo.fromError fails to unwrap SyncException causes '
      '(PushService misclassifies outages & counts tryCount)', () {
    test('SC-22a: SyncErrorInfo.fromError unwraps SyncOperationException '
        'causes and preserves TransportException.retryAfter through '
        'NetworkException wrappers', () {
      const wrapped503 = SyncOperationException(
        'Push failed',
        phase: 'push',
        cause: TransportException(
          'Service unavailable',
          statusCode: 503,
          retryAfter: Duration(seconds: 30),
        ),
      );
      final info503 = SyncErrorInfo.fromError(wrapped503);

      expect(
        info503.category,
        SyncErrorCategory.server,
        reason:
            'SyncOperationException wrapping TransportException(503) should '
            'classify as server, not ${info503.category}.',
      );
      expect(info503.retryable, isTrue);
      expect(info503.isEnvironmental, isTrue);
      expect(info503.statusCode, 503);
      expect(info503.retryAfter, const Duration(seconds: 30));

      final wrappedTimeout = SyncOperationException(
        'Pull failed',
        phase: 'pull',
        cause: TimeoutException('timed out'),
      );
      final infoTimeout = SyncErrorInfo.fromError(wrappedTimeout);
      expect(infoTimeout.category, SyncErrorCategory.network);
      expect(infoTimeout.retryable, isTrue);
      expect(infoTimeout.isEnvironmental, isTrue);

      const wrapped429 = NetworkException(
        'Wrapped rate limit',
        TransportException(
          'Too many requests',
          statusCode: 429,
          retryAfter: Duration(seconds: 60),
        ),
      );
      final info429 = SyncErrorInfo.fromError(wrapped429);
      expect(
        info429.retryAfter,
        const Duration(seconds: 60),
        reason:
            'NetworkException wrapping TransportException(429, retryAfter: 60s) '
            'should preserve retryAfter instead of dropping it to null.',
      );
    });

    test('SC-22b: PushService treats SyncOperationException(cause: 503) as '
        'environmental — does not increment tryCount and schedules retry '
        'with Retry-After', () async {
      final db = TestDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      await db.outbox.enqueue(
        UpsertOp(
          opId: 'op-1',
          kind: _itemKind,
          id: 'item-1',
          localTimestamp: _baseTime,
          payloadJson: {
            'id': 'item-1',
            'name': 'Draft',
            'updated_at': _baseTime.toIso8601String(),
          },
        ),
      );

      const wrappedOutage = SyncOperationException(
        'Upstream push proxy failed',
        phase: 'push',
        cause: TransportException(
          'Service unavailable',
          statusCode: 503,
          retryAfter: Duration(seconds: 30),
        ),
      );

      final engine = SyncEngine(
        db: db,
        transport: _ScriptedTransport(
          onPush: (ops) async => BatchPushResult(
            results: [
              OpPushResult(
                opId: ops.single.opId,
                result: const PushError(wrappedOutage),
              ),
            ],
          ),
        ),
        tables: [_itemsTable(db)],
        config: SyncConfig(
          maxOutboxTryCount: 3,
          pushOnEnqueue: true,
          clock: () => _baseTime,
        ),
      );
      addTearDown(engine.dispose);

      final result = await engine.syncRun(pullKinds: const {});
      final entries = await db.outbox.getEntries(kinds: const {_itemKind});
      final watched = await engine.watchOutboxEntry(_itemKind, 'item-1').first;

      // Because PushService calls SyncErrorInfo.fromError(error).isEnvironmental
      // directly (while SyncEngine stacked separate _isEnvironmental/_retryAfterOf
      // band-aid loops), wrapped 503 errors increment tryCount (parking valid
      // ops as stuck after 3 outages), report unknown/non-environmental in
      // firstError, and fail to schedule automatic retries (nextAttemptAt=null).
      expect(
        entries.single.tryCount,
        0,
        reason:
            'Wrapped 503 outage is environmental and must not consume the '
            'operation retry budget (tryCount). Actual tryCount: '
            '${entries.single.tryCount}.',
      );
      expect(result.firstError?.isEnvironmental, isTrue);
      expect(result.firstError?.retryAfter, const Duration(seconds: 30));
      expect(
        watched.single.nextAttemptAt,
        _baseTime.add(const Duration(seconds: 30)),
      );
    });
  });
}
