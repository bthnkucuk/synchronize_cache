import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:fake_async/fake_async.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

final class _FlakyPullTransport extends MockTransport {
  bool failPull = true;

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
    if (failPull) throw const NetworkException('offline');
    return const PullPage(items: []);
  }
}

void main() {
  group('SyncCoordinator', () {
    late TestDatabase db;
    late MockTransport transport;
    late SyncEngine<TestDatabase> engine;

    setUp(() async {
      db = TestDatabase();
      transport = MockTransport();
      engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => TestItemsCompanion.insert(
              updatedAt: item.updatedAt,
              deletedAt: Value(item.deletedAt),
              deletedAtLocal: Value(item.deletedAtLocal),
              id: item.id,
              name: item.name,
            ),
          ),
        ],
        config: const SyncConfig(fullResyncInterval: Duration(days: 365)),
      );
    });

    tearDown(() async {
      engine.dispose();
      await db.close();
    });

    test('pullOnStartup runs pull-only sync', () async {
      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );

      final coordinator = SyncCoordinator(engine: engine, pullOnStartup: true);
      addTearDown(coordinator.dispose);

      await coordinator.start();

      expect(transport.pullCallCount, 1);
      expect(transport.pushCallCount, 0);
    });

    test('pushOnOutboxChanges pushes with debounce', () async {
      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );

      final coordinator = SyncCoordinator(
        engine: engine,
        pushOnOutboxChanges: true,
        outboxPollInterval: const Duration(milliseconds: 20),
        pushDebounce: const Duration(milliseconds: 30),
      );
      addTearDown(coordinator.dispose);

      await coordinator.start();

      await db.enqueue(
        UpsertOp(
          opId: 'coord-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(transport.pushCallCount, greaterThanOrEqualTo(1));
      expect((await db.takeOutbox()).isEmpty, isTrue);
    });

    test('fromLegacyConfig maps old SyncConfig flags', () async {
      final coordinator = SyncCoordinator.fromLegacyConfig(
        engine: engine,
        config: const SyncConfig(
          pullOnStartup: true,
          pushImmediately: true,
          reconcileInterval: Duration(minutes: 1),
        ),
      );
      addTearDown(coordinator.dispose);

      expect(coordinator.pullOnStartup, isTrue);
      expect(coordinator.pushOnOutboxChanges, isTrue);
      expect(coordinator.autoInterval, const Duration(minutes: 1));
    });

    test(
      'pushOnOutboxChanges reacts to new ops even when stuck ops exist',
      () async {
        await db.setCursor(
          CursorKinds.fullResync,
          Cursor(ts: DateTime.now().toUtc(), lastId: ''),
        );

        await db.enqueue(
          UpsertOp(
            opId: 'stuck-op',
            kind: 'test_item',
            id: 'stuck-1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'id': 'stuck-1', 'name': 'Stuck'},
          ),
        );
        for (var i = 0; i < 5; i++) {
          await db.incrementOutboxTryCount(['stuck-op']);
        }

        final coordinator = SyncCoordinator(
          engine: engine,
          pushOnOutboxChanges: true,
          pushDebounce: const Duration(milliseconds: 30),
        );
        addTearDown(coordinator.dispose);

        await coordinator.start();

        await db.enqueue(
          UpsertOp(
            opId: 'fresh-op',
            kind: 'test_item',
            id: 'fresh-1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'id': 'fresh-1', 'name': 'Fresh'},
          ),
        );

        await Future<void>.delayed(const Duration(milliseconds: 500));

        expect(transport.pushCallCount, greaterThanOrEqualTo(1));

        final remaining = await db.takeOutbox();
        expect(remaining.length, 1);
        expect(remaining.first.opId, 'stuck-op');
      },
    );

    test(
      'failed pullOnStartup does not brick subsequent start() calls',
      () async {
        await db.setCursor(
          CursorKinds.fullResync,
          Cursor(ts: DateTime.now().toUtc(), lastId: ''),
        );

        final flaky = _FlakyPullTransport();
        final flakyEngine = SyncEngine<TestDatabase>(
          db: db,
          transport: flaky,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
          config: const SyncConfig(fullResyncInterval: Duration(days: 365)),
        );
        addTearDown(flakyEngine.dispose);

        final coordinator = SyncCoordinator(
          engine: flakyEngine,
          pullOnStartup: true,
          autoInterval: const Duration(minutes: 1),
        );
        addTearDown(coordinator.dispose);

        await expectLater(
          coordinator.start(),
          throwsA(isA<NetworkException>()),
        );
        expect(flaky.pullCallCount, 1);

        flaky.failPull = false;
        await coordinator.start();
        expect(flaky.pullCallCount, 2);
      },
    );
  });

  test('SyncCoordinator cancels pending push debounce timer when outbox empties before it fires', () {
    fakeAsync((async) {
      final fakeDb = TestDatabase();
      final fakeEngine = SyncEngine<TestDatabase>(
        db: fakeDb,
        transport: MockTransport(),
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: fakeDb.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
            getId: (item) => item.id,
            getUpdatedAt: (item) => item.updatedAt,
          ),
        ],
        config: const SyncConfig(fullResyncInterval: Duration(days: 365)),
      );
      final coord = SyncCoordinator(
        engine: fakeEngine,
        pushOnOutboxChanges: true,
        pushDebounce: const Duration(seconds: 5),
      );
      final syncStarts = <SyncRunStarted>[];
      final sub = fakeEngine.events.listen((event) {
        if (event is SyncRunStarted) syncStarts.add(event);
      });
      try {
        final op = UpsertOp.create(
          kind: 'test_item',
          id: 'd1',
          localTimestamp: DateTime.utc(2026, 1, 1),
          payloadJson: const {'id': 'd1', 'name': 'd1'},
        );
        unawaited(
          fakeDb
              .setCursor(
                CursorKinds.fullResync,
                Cursor(ts: DateTime.utc(2026, 1, 1), lastId: ''),
              )
              .then((_) => coord.start())
              .then((_) => fakeDb.enqueue(op)),
        );
        async.flushMicrotasks();
        expect(async.pendingTimers, hasLength(1));

        unawaited(fakeDb.ackOutbox([op.opId]));
        async.flushMicrotasks();

        expect(async.pendingTimers, isEmpty);
        syncStarts.clear();

        async.elapse(const Duration(seconds: 10));
        expect(syncStarts, isEmpty);
      } finally {
        unawaited(sub.cancel());
        coord.dispose();
        fakeEngine.dispose();
        unawaited(fakeDb.close());
        async
          ..flushMicrotasks()
          ..elapse(Duration.zero)
          ..flushMicrotasks();
      }
    });
  });
}
