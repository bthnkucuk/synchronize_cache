// The engine reads "now" from `SyncConfig.clock`: the full resync schedule,
// the time a run ends, when an operation was tried and when it is tried
// again. A device whose clock is off, or a week going by, can be shown
// without changing the device's clock or waiting.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

const _kind = 'test_item';

/// A clock a test moves by hand.
final class _Clock {
  DateTime now = DateTime.utc(2026, 5, 1, 12);

  DateTime call() => now;
}

/// Fails every push with [failure] while it is set.
class _Transport extends MockTransport {
  Object? failure;
  final List<Duration> pushedAt = [];
  Duration Function() elapsed = () => Duration.zero;

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushedAt.add(elapsed());
    final error = failure;
    if (error == null) return super.push(ops);
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(opId: op.opId, result: PushError(error)),
      ],
    );
  }
}

void main() {
  late TestDatabase db;
  late _Clock clock;
  late _Transport transport;

  setUp(() {
    db = TestDatabase();
    clock = _Clock();
    transport = _Transport();
  });
  tearDown(() => db.close());

  SyncEngine<TestDatabase> engine({SyncConfig? config}) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: transport,
      tables: [
        SyncableTable<TestItem>(
          kind: _kind,
          table: db.testItems,
          fromJson: TestItem.fromJson,
          toJson: (item) => item.toJson(),
          toInsertable: (item) => item.toInsertable(),
          getId: (item) => item.id,
          getUpdatedAt: (item) => item.updatedAt,
        ),
      ],
      config: config ?? SyncConfig(clock: clock.call),
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Future<void> queue(String id) =>
      db.enqueue(UpsertOp.create(kind: _kind, id: id, payloadJson: {'id': id}));

  test('the full resync is due by the engine\'s clock', () async {
    final e = engine();
    final resyncs = <FullResyncStarted>[];
    final sub = e.events.listen((event) {
      if (event is FullResyncStarted) resyncs.add(event);
    });
    addTearDown(sub.cancel);

    await e.sync();
    expect(resyncs, hasLength(1), reason: 'the first sync');

    clock.now = clock.now.add(const Duration(days: 6));
    await e.sync();
    expect(resyncs, hasLength(1), reason: 'six days: not due yet');

    clock.now = clock.now.add(const Duration(days: 1));
    await e.sync();
    expect(resyncs, hasLength(2), reason: 'a week went by');
  });

  test('a run ends at the clock\'s time', () async {
    final e = engine();
    final completed = <SyncCompleted>[];
    final sub = e.events.listen((event) {
      if (event is SyncCompleted) completed.add(event);
    });
    addTearDown(sub.cancel);

    final result = await e.syncRun(pullKinds: const {});
    await pumpEventQueue();

    expect(completed.single.at, clock.now);
    expect(completed.single.took, Duration.zero);
    expect(result.duration, Duration.zero);
  });

  test('an operation is tried, fails and is retried at the clock\'s '
      'times', () async {
    final e = engine(
      config: SyncConfig(
        clock: clock.call,
        pushOnEnqueue: true,
        backoffMin: const Duration(minutes: 1),
      ),
    );
    await queue('a');
    transport.failure = const NetworkException('offline');

    await e.sync(pullKinds: const {});

    final entry = (await e.getOutboxEntries()).single;
    expect(entry.lastTriedAt, clock.now);
    expect(entry.nextAttemptAt, clock.now.add(const Duration(minutes: 1)));
  });

  test('on a fake clock the retries back off exactly, up to '
      'backoffMax', () {
    fakeAsync((async) {
      final fakeDb = TestDatabase();
      final e = SyncEngine<TestDatabase>(
        db: fakeDb,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: _kind,
            table: fakeDb.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
            getId: (item) => item.id,
            getUpdatedAt: (item) => item.updatedAt,
          ),
        ],
        config: SyncConfig(
          clock: () => DateTime.utc(2026).add(async.elapsed),
          pushOnEnqueue: true,
          backoffMin: const Duration(seconds: 1),
          backoffMax: const Duration(seconds: 5),
        ),
      );
      transport
        ..failure = const NetworkException('offline')
        ..elapsed = () => async.elapsed;
      unawaited(
        fakeDb.enqueue(
          UpsertOp.create(kind: _kind, id: 'a', payloadJson: const {'id': 'a'}),
        ),
      );
      async.flushMicrotasks();
      unawaited(e.sync(pullKinds: const {}));
      async.elapse(const Duration(seconds: 30));

      final gaps = [
        for (var i = 1; i < transport.pushedAt.length; i++)
          transport.pushedAt[i] - transport.pushedAt[i - 1],
      ];
      expect(gaps.take(6), [
        const Duration(seconds: 1),
        const Duration(seconds: 2),
        const Duration(seconds: 4),
        const Duration(seconds: 5),
        const Duration(seconds: 5),
        const Duration(seconds: 5),
      ]);

      e.dispose();
      unawaited(fakeDb.close());
      async.flushMicrotasks();
    });
  });

  test('without a clock it is the device\'s', () {
    expect(const SyncConfig().clock, isNull);
    final before = DateTime.now();
    final now = const SyncConfig().now();
    expect(now.isBefore(before), isFalse);
    expect(const SyncConfig().copyWith(clock: clock.call).now(), clock.now);
  });

  test('coalesces retries for multiple offline kinds into 1 shared timer and retries all of them', () async {
    await db.close();
    fakeAsync((async) {
      final fakeDb = TestDatabase();
      final multiTransport = _Transport()
        ..failure = const NetworkException('offline')
        ..elapsed = () => async.elapsed;
      final e = SyncEngine<TestDatabase>(
        db: fakeDb,
        transport: multiTransport,
        tables: [
          SyncableTable<TestItem>(
            kind: _kind,
            table: fakeDb.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
            getId: (item) => item.id,
            getUpdatedAt: (item) => item.updatedAt,
          ),
          SyncableTable<ScopedItem>(
            kind: 'scoped',
            table: fakeDb.scopedItems,
            fromJson: ScopedItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
            getId: (item) => item.id,
            getUpdatedAt: (item) => item.updatedAt,
          ),
          SyncableTable<Card>(
            kind: 'cards',
            table: fakeDb.cards,
            fromJson: Card.fromJson,
            toJson: (card) => card.toJson(),
            toInsertable: (card) => card.toInsertable(),
            getId: (card) => card.id,
            getUpdatedAt: (card) => card.updatedAt,
          ),
        ],
        config: SyncConfig(
          clock: () => DateTime.utc(2026).add(async.elapsed),
          pushOnEnqueue: true,
          backoffMin: const Duration(seconds: 10),
          backoffMax: const Duration(minutes: 1),
        ),
      );
      try {
        unawaited(
          Future.wait([
            fakeDb.enqueue(
              UpsertOp.create(
                kind: _kind,
                id: 'i1',
                payloadJson: const {'id': 'i1', 'name': 'i1'},
              ),
            ),
            fakeDb.enqueue(
              UpsertOp.create(
                kind: 'scoped',
                id: 's1',
                payloadJson: const {'id': 's1', 'user_id': 'u1', 'name': 's1'},
              ),
            ),
            fakeDb.enqueue(
              UpsertOp.create(
                kind: 'cards',
                id: 'c1',
                payloadJson: const {'id': 'c1', 'title': 'c1'},
              ),
            ),
          ]).then((_) => e.sync(pullKinds: const {})),
        );
        async.flushMicrotasks();

        expect(async.pendingTimers.length, 1);

        multiTransport.failure = null;
        async.elapse(const Duration(seconds: 10));

        expect(async.pendingTimers, isEmpty);
        expect(multiTransport.pushedOps.map((op) => op.kind).toSet(), {
          _kind,
          'scoped',
          'cards',
        });
      } finally {
        e.dispose();
        unawaited(fakeDb.close());
        async
          ..flushMicrotasks()
          ..elapse(Duration.zero)
          ..flushMicrotasks();
      }
    });
  });
}
