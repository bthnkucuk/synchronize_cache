import 'dart:async';

import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart' hide isNotNull, isNull;

import 'fixtures/test_database.dart';

/// A transport whose push and pull wait at a gate, so a run can be held in
/// flight while another request for the same kind arrives.
class _GatedTransport implements TransportAdapter {
  Completer<void> pushGate = Completer<void>()..complete();
  Completer<void> pullGate = Completer<void>()..complete();
  int pushCallCount = 0;
  int pullCallCount = 0;
  final List<String> calls = [];

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    pullCallCount++;
    calls.add('pull');
    await pullGate.future;
    return const PullPage(items: []);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushCallCount++;
    calls.add('push');
    await pushGate.future;
    return BatchPushResult(
      results: ops
          .map((op) => OpPushResult(opId: op.opId, result: const PushSuccess()))
          .toList(),
    );
  }

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

SyncableTable<TestItem> _table(TestDatabase db) => SyncableTable<TestItem>(
  kind: 'kind_a',
  table: db.testItems,
  fromJson: TestItem.fromJson,
  toJson: (item) => item.toJson(),
  toInsertable: (item) => item.toInsertable(),
  getId: (item) => item.id,
  getUpdatedAt: (item) => item.updatedAt,
);

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late TestDatabase db;
  late _GatedTransport transport;
  late SyncEngine engine;

  setUp(() async {
    db = TestDatabase();
    transport = _GatedTransport();
    engine = SyncEngine(db: db, transport: transport, tables: [_table(db)]);
    await db.setCursor(
      CursorKinds.fullResync,
      Cursor(ts: DateTime.now().toUtc(), lastId: ''),
    );
  });

  tearDown(() async {
    engine.dispose();
    await db.close();
  });

  Future<void> enqueue(String id) => db
      .syncWriter()
      .forTable(_table(db))
      .insertAndEnqueue(
        TestItem(id: id, updatedAt: DateTime.utc(2024, 1, 1), name: id),
      );

  group('a run of a kind that does less than a request asks', () {
    test('a pull asked for while a push runs happens once the push is over '
        '(a wake during the debounced push after a write)', () async {
      await enqueue('a-1');
      transport.pushGate = Completer<void>();
      final pushOnly = engine.sync(pushKinds: {'kind_a'}, pullKinds: const {});
      await _until(() => transport.pushCallCount == 1);

      final both = engine.sync(pushKinds: {'kind_a'}, pullKinds: {'kind_a'});
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(transport.pullCallCount, 0, reason: 'the push still runs');

      transport.pushGate.complete();
      await pushOnly;
      await both;
      expect(transport.calls, ['push', 'pull']);
      expect(transport.pushCallCount, 1, reason: 'the push was shared');
    });

    test(
      'a push asked for while a pull runs is sent once the pull is over',
      () async {
        transport.pullGate = Completer<void>();
        final pullOnly = engine.sync(
          pullKinds: {'kind_a'},
          pushKinds: const {},
        );
        await _until(() => transport.pullCallCount == 1);

        await enqueue('a-2');
        final pushOnly = engine.sync(
          pushKinds: {'kind_a'},
          pullKinds: const {},
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(transport.pushCallCount, 0, reason: 'the pull still runs');

        transport.pullGate.complete();
        await pullOnly;
        final stats = await pushOnly;
        expect(transport.calls, ['pull', 'push']);
        expect(stats.pushed, 1);
      },
    );

    test('a request the run under way covers joins it', () async {
      transport.pullGate = Completer<void>();
      final first = engine.sync(pullKinds: {'kind_a'}, pushKinds: const {});
      await _until(() => transport.pullCallCount == 1);
      final second = engine.sync(pullKinds: {'kind_a'}, pushKinds: const {});
      // The second request reads the cursors before it looks for the run
      // under way; give it the time, or the gate opens first.
      await Future<void>.delayed(const Duration(milliseconds: 30));
      transport.pullGate.complete();
      await Future.wait([first, second]);
      expect(transport.pullCallCount, 1);
    });

    test('a push asked for after an in-flight push+pull entered its pull phase '
        'still pushes the new write without double-counting', () async {
      await enqueue('before-pull');
      transport.pullGate = Completer<void>();
      final fullSync = engine.sync();
      await _until(() => transport.pullCallCount == 1);

      await enqueue('written-during-pull');
      final pushAfterWrite = engine.sync(
        pushKinds: {'kind_a'},
        pullKinds: const {},
        trigger: SyncTrigger.enqueue,
      );

      transport.pullGate.complete();
      final fullStats = await fullSync;
      final pushStats = await pushAfterWrite;

      expect(fullStats.pushed, 1);
      expect(pushStats.pushed, 1);
      expect(transport.calls, ['push', 'pull', 'push']);
      expect(await db.takeOutbox(), isEmpty);
    });

    test('a push asked for during a failing pull still runs and succeeds once '
        'the pull finishes', () async {
      transport.pullGate = Completer<void>();
      final fullSync = engine.sync();
      await _until(() => transport.pullCallCount == 1);

      await enqueue('written-during-failing-pull');
      final pushAfterWrite = engine.sync(
        pushKinds: {'kind_a'},
        pullKinds: const {},
        trigger: SyncTrigger.enqueue,
      );

      transport.pullGate.completeError(const NetworkException('pull offline'));
      await expectLater(fullSync, throwsA(isA<SyncException>()));
      final pushStats = await pushAfterWrite;

      expect(pushStats.pushed, 1);
      expect(transport.calls, ['pull', 'push']);
      expect(await db.takeOutbox(), isEmpty);
    });
  });

  group('every run is named on the events stream', () {
    test('SyncRunStarted and SyncCompleted carry the same id, the kinds, the '
        'phases and the trigger', () async {
      final events = <SyncEvent>[];
      final sub = engine.events.listen(events.add);
      await enqueue('a-3');
      await engine.sync();
      await sub.cancel();

      final started = events.whereType<SyncRunStarted>().single;
      final completed = events.whereType<SyncCompleted>().single;
      expect(started.runId, completed.runId);
      expect(started.trigger, SyncTrigger.manual);
      expect(completed.trigger, SyncTrigger.manual);
      expect(started.kinds, {'kind_a'});
      expect(completed.kinds, {'kind_a'});
      expect(started.push, isTrue);
      expect(started.pull, isTrue);
      expect(completed.push, isTrue);
      expect(completed.pull, isTrue);
      expect(events.indexOf(started), lessThan(events.indexOf(completed)));
    });

    test(
      'the periodic timer says auto, the push after a write says enqueue',
      () async {
        final events = <SyncEvent>[];
        final sub = engine.events.listen(events.add);
        engine.startAuto(interval: const Duration(milliseconds: 40));
        await _until(
          () => events.whereType<SyncCompleted>().any(
            (e) => e.trigger == SyncTrigger.auto,
          ),
        );
        engine.stopAuto();
        await sub.cancel();
        final auto = events.whereType<SyncRunStarted>().firstWhere(
          (e) => e.trigger == SyncTrigger.auto,
        );
        expect(auto.push, isTrue);
        expect(auto.pull, isTrue);

        engine.dispose();
        engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [_table(db)],
          config: const SyncConfig(
            pushOnEnqueue: true,
            enqueuePushDebounce: Duration(milliseconds: 20),
          ),
        );
        final more = <SyncEvent>[];
        final sub2 = engine.events.listen(more.add);
        await enqueue('a-4');
        await _until(
          () => more.whereType<SyncCompleted>().any(
            (e) => e.trigger == SyncTrigger.enqueue,
          ),
        );
        await sub2.cancel();
        final enqueued = more.whereType<SyncRunStarted>().firstWhere(
          (e) => e.trigger == SyncTrigger.enqueue,
        );
        expect(enqueued.push, isTrue);
        expect(enqueued.pull, isFalse);
        expect(enqueued.kinds, {'kind_a'});
      },
    );
  });
}
