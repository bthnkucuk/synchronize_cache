import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift/src/internal/server_rows.dart';
import 'package:test/test.dart' hide isNull, isNotNull;

import '../fixtures/test_database.dart';

// PushService is highly coupled to drift internals (customSelect for base
// re-stamping, insertOnConflictUpdate for server-row write-back). We use a
// real in-memory TestDatabase + mocktail TransportAdapter + a real
// OutboxService and a no-op ConflictService stub, focusing on:
//   - early exit for empty kinds filter
//   - successful push acks + counter accounting
//   - server-data write-back on success
//   - error path: increments tryCount via outbox, breaks loop, doesn't ack
//   - retry-with-backoff path triggered by retryTransportErrorsInEngine
//   - MaxRetriesExceededException when retries exhausted
//   - conflict resolution branch interaction (skipConflictingOps)

class _MockTransport extends Mock implements TransportAdapter;

// ignore: must_be_immutable
final class _StubConflictService implements ConflictService {
  _StubConflictService(this._result);

  final ConflictResolutionResult _result;
  int callCount = 0;

  @override
  bool get persistsConflictMarks => false;

  @override
  Future<ConflictResolutionResult> resolve(Op op, PushConflict serverConflict) {
    callCount++;
    return Future.value(_result);
  }

  @override
  Future<ConflictResolutionResult> resolveParsed(
    Op op,
    PushConflict serverConflict,
    ParsedServerRow parsed,
  ) => resolve(op, serverConflict);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

UpsertOp _upsert({String id = 'item-1', DateTime? base}) => UpsertOp(
  opId: 'op-$id',
  kind: 'test_item',
  id: id,
  localTimestamp: DateTime.utc(2024, 6, 1, 12),
  payloadJson: {
    'id': id,
    'updated_at': '2024-06-01T12:00:00.000Z',
    'name': 'Local-$id',
  },
  baseUpdatedAt: base,
);

void main() {
  setUpAll(() {
    registerFallbackValue(_upsert());
    registerFallbackValue(<Op>[]);
  });

  late TestDatabase db;
  late _MockTransport transport;
  late StreamController<SyncEvent> events;
  late OutboxService outbox;
  late SyncableTable<TestItem> testItemTable;
  late Map<String, SyncableTable<dynamic>> tables;

  setUp(() {
    db = TestDatabase();
    transport = _MockTransport();
    events = StreamController<SyncEvent>.broadcast();
    outbox = OutboxService(db);
    testItemTable = SyncableTable<TestItem>(
      kind: 'test_item',
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (e) => e.toJson(),
      toInsertable: (e) => e.toInsertable(),
      getId: (e) => e.id,
    );
    tables = {'test_item': testItemTable};
  });

  tearDown(() async {
    await db.close();
    await events.close();
  });

  PushService buildService({
    SyncConfig? config,
    ConflictService? conflictService,
  }) => PushService(
    db: db,
    outbox: outbox,
    transport: transport,
    conflictService:
        conflictService ?? _StubConflictService(const ConflictUnresolved()),
    tables: tables,
    config: config ?? const SyncConfig(),
    events: events,
  );

  group('PushService.pushAll', () {
    test(
      'returns empty stats and skips transport for empty kinds filter',
      () async {
        final service = buildService();

        final stats = await service.pushAll(kinds: <String>{});

        expect(stats.pushed, 0);
        expect(stats.conflicts, 0);
        expect(stats.errors, 0);
        verifyNever(() => transport.push(any()));
      },
    );

    test('returns empty stats when outbox is empty', () async {
      when(() => transport.push(any()))
          .thenAnswer((_) async => const BatchPushResult(results: []));

      final service = buildService();
      final stats = await service.pushAll();

      expect(stats.pushed, 0);
      verifyNever(() => transport.push(any()));
    });

    test(
      'pushes ops, acks success, emits events, writes back server data',
      () async {
        final op = _upsert(id: 'a');
        await outbox.enqueue(op);

        when(() => transport.push(any())).thenAnswer((invocation) async {
          final ops = invocation.positionalArguments[0] as List<Op>;
          return BatchPushResult(
            results: ops
                .map(
                  (o) => OpPushResult(
                    opId: o.opId,
                    result: const PushSuccess(
                      serverData: {
                        'id': 'a',
                        'updated_at': '2024-06-01T13:00:00.000Z',
                        'name': 'Server-A',
                      },
                    ),
                  ),
                )
                .toList(),
          );
        });

        final captured = <SyncEvent>[];
        final sub = events.stream.listen(captured.add);

        final stats = await buildService().pushAll();

        expect(stats.pushed, 1);
        expect(stats.errors, 0);
        expect(stats.conflicts, 0);

        // Outbox emptied (acked).
        final pending = await outbox.take(
          limit: 100,
          maxTryCountExclusive: null,
        );
        expect(pending, isEmpty);

        // Local row reflects server data (write-back).
        final rows = await db.select(db.testItems).get();
        expect(rows.first.name, 'Server-A');

        await Future<void>.delayed(Duration.zero);
        await sub.cancel();
        expect(captured.whereType<OperationPushedEvent>(), hasLength(1));
        expect(captured.whereType<PushBatchProcessedEvent>(), hasLength(1));
      },
    );

    test('does not write the answer back over a row whose delete is queued '
        'behind the pushed upsert; the delete goes out on the version it '
        'produced (P12)', () async {
      // Created and deleted before a push: the row is soft-deleted here.
      final deletedAt = DateTime.utc(2024, 6, 1, 12, 1);
      await db
          .into(db.testItems)
          .insert(
            TestItem(
              id: 'a',
              updatedAt: deletedAt,
              deletedAtLocal: deletedAt,
              name: 'Local-a',
            ).toInsertable(),
          );
      await outbox.enqueue(_upsert(id: 'a'));
      await outbox.enqueue(
        DeleteOp(
          opId: 'op-del-a',
          kind: 'test_item',
          id: 'a',
          localTimestamp: deletedAt,
          baseUpdatedAt: DateTime.utc(2024, 6, 1, 12),
        ),
      );
      final sent = <Op>[];
      when(() => transport.push(any())).thenAnswer((invocation) async {
        final ops = invocation.positionalArguments[0] as List<Op>;
        sent.addAll(ops);
        return BatchPushResult(
          results: [
            for (final o in ops)
              OpPushResult(
                opId: o.opId,
                result: o is UpsertOp
                    ? const PushSuccess(
                        serverData: {
                          'id': 'a',
                          'updated_at': '2024-06-01T13:00:00.000Z',
                          'name': 'Server-A',
                        },
                      )
                    // A delete is answered with 204: nothing to write back.
                    : const PushSuccess(),
              ),
          ],
        );
      });

      final stats = await buildService().pushAll();

      expect(stats.pushed, 2);
      expect(sent.map((o) => o.opId), ['op-a', 'op-del-a']);
      expect(
        (sent[1] as DeleteOp).baseUpdatedAt,
        DateTime.utc(2024, 6, 1, 13),
        reason: 're-based onto the version the upsert produced',
      );
      final row = (await db.select(db.testItems).get()).single;
      expect(
        row.deletedAtLocal,
        deletedAt,
        reason: 'the row deleted here must not come back',
      );
      expect(row.name, 'Local-a');
    });

    test('treats PushNotFound for a delete as success (acks) and PushError as '
        'failure', () async {
      final ok = _upsert(id: 'ok');
      // A delete of something that is already gone has what it wanted.
      final nf = DeleteOp(
        opId: 'op-nf',
        kind: 'test_item',
        id: 'nf',
        localTimestamp: DateTime.utc(2024, 6, 1, 12),
      );
      final er = _upsert(id: 'er');
      await outbox.enqueue(ok);
      await outbox.enqueue(nf);
      await outbox.enqueue(er);

      when(() => transport.push(any())).thenAnswer((invocation) async {
        final ops = invocation.positionalArguments[0] as List<Op>;
        return BatchPushResult(
          results: ops.map((o) {
            if (o.id == 'ok') {
              return OpPushResult(opId: o.opId, result: const PushSuccess());
            }
            if (o.id == 'nf') {
              return OpPushResult(opId: o.opId, result: const PushNotFound());
            }
            return OpPushResult(opId: o.opId, result: const PushError('boom'));
          }).toList(),
        );
      });

      final captured = <SyncEvent>[];
      final sub = events.stream.listen(captured.add);

      final stats = await buildService().pushAll();

      expect(stats.pushed, 1);
      expect(stats.errors, 1);

      // After break-on-error, the failed op stays in outbox; ok+nf acked.
      final pending = await outbox.take(limit: 100, maxTryCountExclusive: null);
      expect(pending.map((o) => o.id), ['er']);

      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(captured.whereType<OperationFailedEvent>(), hasLength(1));
    });

    test('rethrows existing SyncException without wrapping', () async {
      await outbox.enqueue(_upsert());

      const original = NetworkException('boom');
      when(() => transport.push(any())).thenThrow(original);

      try {
        await buildService().pushAll();
        fail('expected SyncException');
      } catch (e) {
        expect(identical(e, original), isTrue);
      }
    });

    test(
      'wraps unknown exceptions in SyncOperationException(phase: push)',
      () async {
        await outbox.enqueue(_upsert());
        when(() => transport.push(any())).thenThrow(StateError('weird'));

        try {
          await buildService().pushAll();
          fail('expected SyncOperationException');
        } on SyncOperationException catch (e) {
          expect(e.phase, 'push');
          expect(e.cause, isA<StateError>());
        }
      },
    );
  });

  group('PushService conflict branch', () {
    test('records resolved conflict and acks op', () async {
      final op = _upsert(id: 'c1');
      await outbox.enqueue(op);

      when(() => transport.push(any())).thenAnswer((invocation) async {
        final ops = invocation.positionalArguments[0] as List<Op>;
        return BatchPushResult(
          results: ops
              .map(
                (o) => OpPushResult(
                  opId: o.opId,
                  result: PushConflict(
                    serverData: {'id': 'c1', 'name': 'Server'},
                    serverTimestamp: DateTime.utc(2024, 6, 5),
                  ),
                ),
              )
              .toList(),
        );
      });

      final conflictService = _StubConflictService(
        const ConflictResolved(resolution: AcceptServer()),
      );

      final service = buildService(conflictService: conflictService);

      final stats = await service.pushAll();

      expect(stats.conflicts, 1);
      expect(stats.conflictsResolved, 1);
      expect(conflictService.callCount, 1);

      final pending = await outbox.take(limit: 100, maxTryCountExclusive: null);
      expect(pending, isEmpty);
    });

    for (final resolution in [
      const DeferResolution(),
      const AcceptMerged({'id': 'c4', 'name': 'merged'}),
    ]) {
      test(
        'an unresolved conflict keeps the op (${resolution.runtimeType})',
        () async {
          await outbox.enqueue(_upsert(id: 'c4'));
          when(() => transport.push(any())).thenAnswer((invocation) async {
            final ops = invocation.positionalArguments[0] as List<Op>;
            return BatchPushResult(
              results: [
                for (final o in ops)
                  OpPushResult(
                    opId: o.opId,
                    result: PushConflict(
                      serverData: const {'id': 'c4'},
                      serverTimestamp: DateTime.utc(2024, 6, 5),
                    ),
                  ),
              ],
            );
          });

          final service = buildService(
            conflictService: _StubConflictService(
              ConflictUnresolved(resolution: resolution),
            ),
          );
          final stats = await service.pushAll();

          expect(stats.conflicts, 1);
          expect(stats.conflictsResolved, 0);
          final pending = await outbox.take(
            limit: 100,
            maxTryCountExclusive: null,
          );
          expect(pending.map((op) => op.id), ['c4']);
        },
      );
    }

    test(
      'a conflict that stays unresolved is pushed once per pushAll, not in a '
      'loop',
      () async {
        // Regression: an unresolved conflict was neither acked nor counted
        // as a failure, so the `while (true)` in pushAll re-took and
        // re-pushed the same op forever (sync() never returned).
        await outbox.enqueue(_upsert(id: 'spin'));

        var pushCall = 0;
        when(() => transport.push(any())).thenAnswer((invocation) async {
          pushCall++;
          if (pushCall > 10) {
            // Safety valve so a regression fails the test instead of
            // hanging the suite.
            throw StateError('push loop is spinning');
          }
          final ops = invocation.positionalArguments[0] as List<Op>;
          return BatchPushResult(
            results: ops
                .map(
                  (o) => OpPushResult(
                    opId: o.opId,
                    result: PushConflict(
                      serverData: const {'id': 'spin'},
                      serverTimestamp: DateTime.utc(2024, 6, 5),
                    ),
                  ),
                )
                .toList(),
          );
        });

        final conflictStub = _StubConflictService(const ConflictUnresolved());
        final service = buildService(conflictService: conflictStub);

        final stats = await service.pushAll();

        expect(pushCall, 1, reason: 'one push per pushAll run');
        expect(conflictStub.callCount, 1);
        expect(stats.conflicts, 1);
        expect(stats.conflictsResolved, 0);

        // The op is still queued so the next sync can retry it.
        final pending = await outbox.take(
          limit: 100,
          maxTryCountExclusive: null,
        );
        expect(pending.map((op) => op.id), ['spin']);
      },
    );

    test('unresolved conflict is retried by the next pushAll', () async {
      // First push returns a conflict that stays unresolved; the op must
      // remain queued. The NEXT pushAll run retries it and succeeds.
      await outbox.enqueue(_upsert(id: 'c3'));

      var pushCall = 0;
      when(() => transport.push(any())).thenAnswer((invocation) async {
        pushCall++;
        final ops = invocation.positionalArguments[0] as List<Op>;
        if (pushCall == 1) {
          return BatchPushResult(
            results: ops
                .map(
                  (o) => OpPushResult(
                    opId: o.opId,
                    result: PushConflict(
                      serverData: const {'id': 'c3'},
                      serverTimestamp: DateTime.utc(2024, 6, 5),
                    ),
                  ),
                )
                .toList(),
          );
        }
        return BatchPushResult(
          results: ops
              .map(
                (o) => OpPushResult(opId: o.opId, result: const PushSuccess()),
              )
              .toList(),
        );
      });

      final conflictStub = _StubConflictService(const ConflictUnresolved());
      final service = buildService(conflictService: conflictStub);

      final first = await service.pushAll();
      expect(pushCall, 1);
      expect(conflictStub.callCount, 1);
      expect(first.conflicts, 1);
      expect(first.pushed, 0);
      expect(
        await outbox.take(limit: 100, maxTryCountExclusive: null),
        hasLength(1),
        reason: 'unresolved op stays queued',
      );

      final second = await service.pushAll();
      expect(pushCall, 2);
      expect(second.pushed, 1);
      expect(
        await outbox.take(limit: 100, maxTryCountExclusive: null),
        isEmpty,
      );
    });

    test('unusable conflict payload fails in batch and aligns PushStats with '
        'PushBatchProcessedEvent', () async {
      final captured = <SyncEvent>[];
      final sub = events.stream.listen(captured.add);
      addTearDown(sub.cancel);

      await outbox.enqueue(_upsert(id: 'item-1'));
      when(() => transport.push(any())).thenAnswer(
        (_) async => BatchPushResult(
          results: [
            OpPushResult(
              opId: 'op-item-1',
              result: PushConflict(
                // Wrong entity id: unusable for item-1.
                serverData: const {
                  'id': 'other-item',
                  'name': 'Wrong',
                  'updated_at': '2024-06-02T00:00:00.000Z',
                },
                serverTimestamp: DateTime.utc(2024, 6, 2),
              ),
            ),
          ],
        ),
      );

      final stub = _StubConflictService(const ConflictUnresolved());
      final stats = await buildService(conflictService: stub).pushAll();
      await Future<void>.delayed(Duration.zero);

      expect(stub.callCount, 0);
      expect(stats.conflicts, 0);
      expect(stats.errors, 1);
      final batch = captured.whereType<PushBatchProcessedEvent>().single;
      expect(batch.conflictCount, 0);
      expect(batch.errorCount, 1);
      expect(captured.whereType<OperationFailedEvent>(), hasLength(1));
    });

    test(
      'throwing conflict resolver still counts conflict in PushStats matching '
      'PushBatchProcessedEvent',
      () async {
        final captured = <SyncEvent>[];
        final sub = events.stream.listen(captured.add);
        addTearDown(sub.cancel);

        await outbox.enqueue(_upsert(id: 'item-1'));
        when(() => transport.push(any())).thenAnswer(
          (_) async => BatchPushResult(
            results: [
              OpPushResult(
                opId: 'op-item-1',
                result: PushConflict(
                  serverData: const {
                    'id': 'item-1',
                    'name': 'Server',
                    'updated_at': '2024-06-02T00:00:00.000Z',
                  },
                  serverTimestamp: DateTime.utc(2024, 6, 2),
                ),
              ),
            ],
          ),
        );

        final config = SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (_) => throw StateError('resolver boom'),
        );
        final realConflicts = ConflictService(
          transport: transport,
          tables: tables,
          config: config,
          tableConflictConfigs: const {},
          events: events,
        );
        final stats = await buildService(
          config: config,
          conflictService: realConflicts,
        ).pushAll();
        await Future<void>.delayed(Duration.zero);

        expect(stats.conflicts, 1);
        expect(stats.conflictsResolved, 0);
        expect(stats.errors, 1);
        final batch = captured.whereType<PushBatchProcessedEvent>().single;
        expect(batch.conflictCount, 1);
        expect(captured.whereType<OperationFailedEvent>(), hasLength(1));
      },
    );

    test(
      'standalone PushService + ConflictService(outbox: null) still persists '
      'deferred unresolved conflicts',
      () async {
        await outbox.enqueue(_upsert(id: 'item-1'));
        when(() => transport.push(any())).thenAnswer(
          (_) async => BatchPushResult(
            results: [
              OpPushResult(
                opId: 'op-item-1',
                result: PushConflict(
                  serverData: const {
                    'id': 'item-1',
                    'name': 'Server',
                    'updated_at': '2024-06-02T00:00:00.000Z',
                  },
                  serverTimestamp: DateTime.utc(2024, 6, 2),
                ),
              ),
            ],
          ),
        );

        final config = SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (_) async => const DeferResolution(),
        );
        final standaloneConflicts = ConflictService(
          transport: transport,
          tables: tables,
          config: config,
          tableConflictConfigs: const {},
          events: events,
          // Intentionally omit `outbox:`.
        );
        final stats = await buildService(
          config: config,
          conflictService: standaloneConflicts,
        ).pushAll();

        expect(stats.conflicts, 1);
        expect(stats.conflictsResolved, 0);
        final unresolved = await outbox.getUnresolvedConflicts();
        expect(unresolved, hasLength(1));
        expect(unresolved.single.opId, 'op-item-1');
      },
    );
  });
}
