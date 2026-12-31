import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift/src/internal/sqlite_errors.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

final class _FakeSqliteException implements Exception {
  const _FakeSqliteException(this.code, this.message);
  final int code;
  final String message;

  @override
  String toString() => 'SqliteException($code): $message';
}

final class _RollbackFailureInterceptor extends QueryInterceptor {
  bool failNextInsert = false;

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (failNextInsert && statement.contains('sync_outbox')) {
      failNextInsert = false;
      throw CouldNotRollBackException(
        const _FakeSqliteException(13, 'database or disk is full'),
        StackTrace.current,
        Exception('cannot rollback - no transaction is active'),
      );
    }
    return super.runInsert(executor, statement, args);
  }
}

UpsertOp _upsert(
  String id, {
  String kind = 'items',
  String? opId,
  DateTime? ts,
  DateTime? base,
  Map<String, Object?>? payload,
  Set<String>? changedFields,
}) => UpsertOp(
  opId: opId ?? 'op-$kind-$id',
  kind: kind,
  id: id,
  localTimestamp: ts ?? DateTime.utc(2024, 1, 1),
  payloadJson: payload ?? {'id': id, 'k': 'v'},
  baseUpdatedAt: base,
  changedFields: changedFields,
);

void main() {
  late TestDatabase db;
  late OutboxService service;

  setUp(() {
    db = TestDatabase();
    service = db.outbox;
  });

  tearDown(() async {
    await db.close();
  });

  group('OutboxService', () {
    group('enqueue & validation', () {
      test('persists op, notifies listeners, and validates text', () async {
        final committed = <String>[];
        db.addOutboxCommittedListener(committed.add);

        await service.enqueue(_upsert('1'));
        expect(committed, ['items']);
        final ops = await service.take();
        expect(ops, hasLength(1));
        expect(ops.single.opId, 'op-items-1');

        await expectLater(
          service.enqueue(
            _upsert('2', payload: const {'id': '2', 'bad': 'a\u0000b'}),
          ),
          throwsArgumentError,
        );
        expect(committed, ['items']);
      });

      test('defers notifications until writeInTransaction commits', () async {
        final committed = <String>[];
        db.addOutboxCommittedListener(committed.add);

        await db.writeInTransaction(() async {
          await service.enqueue(_upsert('1'));
          expect(committed, isEmpty);
        });
        expect(committed, ['items']);
      });

      test('wraps closed-db errors in DatabaseException', () async {
        await service.hasOperations();
        await db.close();
        await expectLater(
          service.enqueue(_upsert('1')),
          throwsA(isA<DatabaseException>()),
        );
      });
    });

    group('enqueueCoalescing', () {
      test(
        'folds untaken upserts of the same entity and stops once taken',
        () async {
          final first = await service.enqueueCoalescing(
            _upsert('1', opId: 'op-1', payload: const {'id': '1', 'a': 1}),
          );
          final second = await service.enqueueCoalescing(
            _upsert('1', opId: 'op-2', payload: const {'id': '1', 'a': 2}),
          );
          expect(second, first);
          expect(await service.take(), hasLength(1));

          await service.markTaken([first]);
          final third = await service.enqueueCoalescing(
            _upsert('1', opId: 'op-3', payload: const {'id': '1', 'a': 3}),
          );
          expect(third, 'op-3');
          expect(await service.take(), hasLength(2));
        },
      );
    });

    group('take, ack, hasOperations, and streams', () {
      test(
        'respects limit, kinds, maxTryCountExclusive, and firstPerEntity',
        () async {
          await service.enqueue(_upsert('1', opId: 'op-a1', kind: 'a'));
          await service.enqueue(_upsert('1', opId: 'op-a2', kind: 'a'));
          await service.enqueue(_upsert('2', opId: 'op-b1', kind: 'b'));
          await service.recordFailures({'op-b1': 'err'});

          expect(await service.take(limit: 1), hasLength(1));
          expect((await service.take(kinds: const {'a'})).map((o) => o.opId), [
            'op-a1',
            'op-a2',
          ]);
          expect(
            (await service.take(
              kinds: const {'a'},
              firstPerEntity: true,
            )).map((o) => o.opId),
            ['op-a1'],
          );
          expect(
            (await service.take(maxTryCountExclusive: 1)).map((o) => o.opId),
            ['op-a1', 'op-a2'],
          );
          expect(await service.take(kinds: const {}), isEmpty);
        },
      );

      test('ack removes operations and ignores empty input', () async {
        await service.ack(const []);
        await service.enqueue(_upsert('1', opId: 'op-1'));
        await service.enqueue(_upsert('2', opId: 'op-2'));
        await service.ack(const ['op-1']);
        expect((await service.take()).map((o) => o.opId), ['op-2']);
      });

      test(
        'hasOperations and watchHasOperations reflect queue state',
        () async {
          expect(await service.hasOperations(), isFalse);
          expect(await service.hasOperations(kinds: const {}), isFalse);
          await service.enqueue(_upsert('1', kind: 'a'));
          expect(await service.hasOperations(), isTrue);
          expect(await service.hasOperations(kinds: const {'a'}), isTrue);
          expect(await service.hasOperations(kinds: const {'b'}), isFalse);
          expect(await service.watchHasOperations().first, isTrue);
          expect(await service.watchPendingCount().first, 1);
        },
      );
    });

    group('stuck operations, try counts, failures, and conflicts', () {
      test('tracks failures, stuck counts, reset, and delete', () async {
        await service.enqueue(_upsert('1', opId: 'op-1', kind: 'a'));
        await service.enqueue(_upsert('2', opId: 'op-2', kind: 'b'));
        await service.incrementTryCount(const ['op-1']);
        await service.incrementTryCount(const ['op-1']);
        await service.recordFailures({'op-1': 'bad'});
        expect(await service.countStuck(minTryCount: 3), 1);
        expect(await service.watchStuckCount(minTryCount: 3).first, 1);
        expect((await service.getStuck(minTryCount: 3)).map((o) => o.opId), [
          'op-1',
        ]);
        expect(await service.resetStuck(minTryCount: 3), 1);
        expect(await service.countStuck(minTryCount: 3), 0);

        await service.recordFailures({'op-2': 'bad2'});
        await service.resetTryCount(const ['op-2']);
        expect((await service.getEntries()).last.tryCount, 0);

        await service.recordFailures({'op-2': 'bad3'});
        expect(
          await service.deleteStuck(minTryCount: 1, kinds: const {'b'}),
          1,
        );
        expect((await service.take()).map((o) => o.opId), ['op-1']);
      });

      test('validates minTryCount > 0', () async {
        await expectLater(
          service.getStuck(minTryCount: 0),
          throwsArgumentError,
        );
        await expectLater(
          service.resetStuck(minTryCount: 0),
          throwsArgumentError,
        );
        await expectLater(
          service.deleteStuck(minTryCount: -1),
          throwsArgumentError,
        );
      });

      test(
        'recordConflict persists and clears on subsequent failure',
        () async {
          await service.enqueue(_upsert('1', opId: 'op-1'));
          await service.recordConflict(
            'op-1',
            serverData: const {'id': '1', 'name': 'Server'},
            serverTimestamp: DateTime.utc(2026, 1, 1),
            serverVersion: 'v2',
          );
          final conflicts = await service.getUnresolvedConflicts();
          expect(conflicts, hasLength(1));
          expect(conflicts.single.serverVersion, 'v2');
          expect(
            (await service.getEntries()).single.hasUnresolvedConflict,
            isTrue,
          );

          await service.recordFailures({'op-1': 'err'}, countAttempts: false);
          expect(await service.getUnresolvedConflicts(), isEmpty);
          expect((await service.getEntries()).single.lastError, 'err');
        },
      );
    });

    group('purge & rebase', () {
      test('purgeOlderThan and purgeExcess prune matching ops', () async {
        final t1 = DateTime.utc(2024, 1, 1);
        final t2 = DateTime.utc(2024, 1, 2);
        final t3 = DateTime.utc(2024, 1, 3);
        await service.enqueue(_upsert('1', opId: 'op-1', ts: t1));
        await service.enqueue(_upsert('2', opId: 'op-2', ts: t2));
        await service.enqueue(_upsert('3', opId: 'op-3', ts: t3));

        expect(await service.purgeOlderThan(t1), 1);
        expect(await service.purgeExcess(kind: 'items', keepLatest: 1), 1);
        expect((await service.take()).map((o) => o.opId), ['op-3']);
      });

      test(
        'rebaseAll updates baseUpdatedAt and overlays changedFields',
        () async {
          final v1 = DateTime.utc(2024, 1, 1);
          final v2 = DateTime.utc(2024, 1, 2, 0, 0, 0, 0, 123);
          await service.enqueue(
            _upsert(
              '1',
              opId: 'op-1',
              base: v1,
              payload: const {'id': '1', 'a': 'local-a', 'b': 'stale-b'},
              changedFields: const {'a'},
            ),
          );
          final count = await service.rebaseAll(
            {('items', '1'): v2},
            serverRows: const {
              ('items', '1'): {'id': '1', 'a': 'server-a', 'b': 'server-b'},
            },
          );
          expect(count, 1);
          final op = (await service.take()).single as UpsertOp;
          expect(op.baseUpdatedAt, v2);
          expect(op.payloadJson, {'id': '1', 'a': 'local-a', 'b': 'server-b'});
        },
      );

      test('queuedEntityIds and queued identify pending entities', () async {
        await service.enqueue(_upsert('1', opId: 'op-1', kind: 'a'));
        expect(await service.queuedEntityIds('a', const ['1', '2']), const {
          '1',
        });
        expect(
          await service.queuedEntityIds(
            'a',
            const ['1'],
            exceptOpIds: const ['op-1'],
          ),
          isEmpty,
        );
        expect(await service.queued(const [('a', '1'), ('a', '2')]), const {
          ('a', '1'),
        });
      });

      test(
        'guardDb unwraps CouldNotRollBackException preserving SQLite code across '
        'enqueueCoalescing, SyncWriter.enqueueUpsert, and db.enqueueRawJson',
        () async {
          final interceptor = _RollbackFailureInterceptor();
          final fullDb = TestDatabase(
            NativeDatabase.memory().interceptWith(interceptor),
          );
          addTearDown(fullDb.close);

          for (final action in <Future<void> Function()>[
            () => fullDb.outbox.enqueueCoalescing(_upsert('1', opId: 'op-c1')),
            () => fullDb.syncWriter().enqueueUpsert(
              kind: 'items',
              id: '2',
              payloadJson: const {'id': '2'},
            ),
            () => fullDb.enqueueRawJson(
              kind: 'items',
              id: '3',
              payloadJson: const {'id': '3'},
            ),
          ]) {
            interceptor.failNextInsert = true;
            await expectLater(
              action(),
              throwsA(
                isA<DatabaseException>()
                    .having(
                      (e) => e.message,
                      'message',
                      contains('SQLITE_FULL'),
                    )
                    .having(
                      (e) => e.cause,
                      'cause',
                      isNot(isA<CouldNotRollBackException>()),
                    )
                    .having((e) => sqliteResultCodeOf(e), 'sqliteCode', 13),
              ),
            );
          }
        },
      );
    });
  });
}
