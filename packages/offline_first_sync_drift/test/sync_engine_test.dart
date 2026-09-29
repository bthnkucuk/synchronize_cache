import 'dart:async';

import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart' hide isNotNull, isNull;

import 'fixtures/test_database.dart';

// Мок транспорта
class MockTransport implements TransportAdapter {
  final List<Map<String, dynamic>> pullResponses = [];
  final List<Op> pushedOps = [];
  bool healthStatus = true;
  int pullCallCount = 0;
  int pushCallCount = 0;
  String? lastAfterId;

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
    lastAfterId = afterId;
    return PullPage(items: pullResponses);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushCallCount++;
    pushedOps.addAll(ops);
    return BatchPushResult(
      results: ops
          .map((op) => OpPushResult(opId: op.opId, result: const PushSuccess()))
          .toList(),
    );
  }

  @override
  Future<PushResult> forcePush(Op op) async {
    pushedOps.add(op);
    return const PushSuccess();
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => healthStatus;
}

void main() {
  late TestDatabase db;

  setUp(() async {
    db = TestDatabase();
  });

  tearDown(() async {
    await db.close();
  });

  group('SyncEngine', () {
    test('sync calls pull for registered kinds', () async {
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await engine.sync();

      // Pull вызывается для каждого зарегистрированного kind
      expect(transport.pullCallCount, 1);
    });

    test('sync pushes outbox operations', () async {
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'test-op-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      await engine.sync();

      expect(transport.pushedOps.length, 1);
      expect(transport.pushedOps.first.opId, 'test-op-1');
    });

    test('sync pulls and inserts items', () async {
      final transport = MockTransport();
      transport.pullResponses.addAll([
        {
          'id': 'pulled-1',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
          'name': 'Pulled Item',
        },
      ]);

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await engine.sync();

      final items = await db.select(db.testItems).get();
      expect(items.length, 1);
      expect(items.first.name, 'Pulled Item');
    });

    test('sync emits SyncStarted events', () async {
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      final events = <SyncEvent>[];
      final sub = engine.events.listen(events.add);

      await engine.sync();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      await sub.cancel();

      // Должно быть 2 SyncStarted: один для push, один для pull
      expect(events.whereType<SyncStarted>().length, 2);
    });

    test('sync emits SyncCompleted event', () async {
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      final events = <SyncEvent>[];
      final sub = engine.events.listen(events.add);

      await engine.sync();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      await sub.cancel();

      expect(events.whereType<SyncCompleted>().length, 1);
    });

    test('sync updates cursor after pull', () async {
      final transport = MockTransport();
      final now = DateTime.now().toUtc();
      transport.pullResponses.addAll([
        {
          'id': 'cursor-test-1',
          'updated_at': now.toIso8601String(),
          'name': 'Test',
        },
      ]);

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await engine.sync();

      final cursor = await db.getCursor('test_item');
      expect(cursor != null, isTrue);
      expect(cursor!.lastId, 'cursor-test-1');
    });

    test('sync clears outbox after successful push', () async {
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'clear-test-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {},
        ),
      );

      expect((await db.takeOutbox()).length, 1);

      await engine.sync();

      expect((await db.takeOutbox()).length, 0);
    });

    test('sync can filter by kinds', () async {
      final transport = MockTransport();
      SyncableTable<TestItem> table(String kind) => SyncableTable<TestItem>(
        kind: kind,
        table: db.testItems,
        fromJson: TestItem.fromJson,
        toJson: (item) => item.toJson(),
        toInsertable: (item) => item.toInsertable(),
      );
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [table('test_item'), table('other_kind')],
      );
      addTearDown(engine.dispose);

      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );
      await db.enqueue(
        UpsertOp(
          opId: 'filtered-out',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      // ignore: deprecated_member_use_from_same_package
      await engine.sync(kinds: {'other_kind'});

      // Pulled other_kind only, and did not push test_item: legacy kinds
      // applies to both.
      expect(transport.pullCallCount, 1);
      expect(transport.pushCallCount, 0);
      expect(await db.takeOutbox(), hasLength(1));
      // A kind the engine has no table for is a mistake, not a filter that
      // matches nothing.
      await expectLater(
        // ignore: deprecated_member_use_from_same_package
        engine.sync(kinds: {'not_a_table'}),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('sync supports independent pushKinds and pullKinds', () async {
      final transport = MockTransport();
      SyncableTable<TestItem> table(String kind) => SyncableTable<TestItem>(
        kind: kind,
        table: db.testItems,
        fromJson: TestItem.fromJson,
        toJson: (item) => item.toJson(),
        toInsertable: (item) => item.toInsertable(),
      );
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [table('test_item'), table('other_kind')],
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'split-kinds-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );

      await engine.sync(pushKinds: {'test_item'}, pullKinds: {'other_kind'});

      // test_item pushed and not pulled; other_kind pulled.
      expect(transport.pushCallCount, 1);
      expect(transport.pullCallCount, 1);
      expect((await db.takeOutbox()).length, 0);
    });

    test('startAuto and stopAuto', () async {
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      )..startAuto(interval: const Duration(milliseconds: 100));
      addTearDown(engine.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 250));

      engine
        ..stopAuto()
        ..dispose();

      // Should have synced at least once
      expect(transport.pullCallCount, greaterThan(0));
    });
  });

  group('Error handling', () {
    test('sync throws on transport failure', () async {
      final errorTransport = _FailingTransport();
      final engine = SyncEngine(
        db: db,
        transport: errorTransport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await expectLater(engine.sync(), throwsA(isA<Exception>()));
    });

    test('sync emits error event before throwing', () async {
      final errorTransport = _FailingTransport();
      final engine = SyncEngine(
        db: db,
        transport: errorTransport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      final events = <SyncEvent>[];
      final sub = engine.events.listen(events.add);

      try {
        await engine.sync();
      } catch (_) {
        // Expected
      }

      await Future<void>.delayed(const Duration(milliseconds: 50));
      await sub.cancel();

      expect(events.whereType<SyncErrorEvent>().length, greaterThan(0));
    });

    test('sync stops current run after PushError and does not spin', () async {
      final transport = ErrorResultTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'push-error-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      final stats = await engine.sync();
      expect(stats.errors, 1);

      // Item stays queued for a future sync attempt.
      expect((await db.takeOutbox()).length, 1);
    });

    test('push emits OperationFailedEvent on PushError', () async {
      // Transport that returns error once, then success
      final transport = _ErrorOnceTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'op-error-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      final events = <SyncEvent>[];
      final sub = engine.events.listen(events.add);

      await engine.sync();

      await Future<void>.delayed(const Duration(milliseconds: 50));
      await sub.cancel();

      final failedEvents = events.whereType<OperationFailedEvent>().toList();
      expect(failedEvents.length, 1);
      expect(failedEvents.first.opId, 'op-error-1');
      expect(failedEvents.first.kind, 'test_item');
      expect(failedEvents.first.entityId, 'item-1');
      expect(failedEvents.first.willRetry, true);
    });

    test(
      'skipConflictingOps removes unresolved conflicts from outbox',
      () async {
        final transport = ErrorPushTransport(
          serverData: {'id': 'item-1', 'name': 'Server'},
          serverTimestamp: DateTime.now().toUtc(),
        );
        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
          config: const SyncConfig(
            // With manual strategy and no resolver, conflicts won't be resolved
            conflictStrategy: ConflictStrategy.manual,
            skipConflictingOps: true,
          ),
        );
        addTearDown(engine.dispose);

        await db.enqueue(
          UpsertOp(
            opId: 'op-conflict-1',
            kind: 'test_item',
            id: 'item-1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'id': 'item-1', 'name': 'Local'},
          ),
        );

        await engine.sync();

        // Verify outbox is empty (skipConflictingOps removed the unresolved conflict)
        final remainingOps = await db.takeOutbox();
        expect(remainingOps.length, 0);
      },
    );

    test(
      'push throws MaxRetriesExceededException after retries exhausted',
      () async {
        // Create a transport that throws during push (not PushError, but actual exception)
        final transport = _ExceptionThrowingPushTransport();
        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
          config: const SyncConfig(
            maxPushRetries: 1,
            backoffMin: Duration.zero,
            retryTransportErrorsInEngine: true,
          ),
        );
        addTearDown(engine.dispose);

        await db.enqueue(
          UpsertOp(
            opId: 'op-throw-1',
            kind: 'test_item',
            id: 'item-1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'id': 'item-1', 'name': 'Test'},
          ),
        );

        await expectLater(
          engine.sync(),
          throwsA(isA<MaxRetriesExceededException>()),
        );
      },
    );
  });

  group('Retry logic', () {
    test('sync retries push on failure', () async {
      final transport = RetryTransport(failCount: 2);
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: const SyncConfig(
          maxPushRetries: 3,
          backoffMin: Duration(milliseconds: 10), // Fast retry for test
          backoffMultiplier: 1.0,
          retryTransportErrorsInEngine: true,
        ),
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'op-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      await engine.sync();

      expect(transport.pushAttempts, 3); // 2 failures + 1 success

      // Verify outbox is empty
      expect((await db.takeOutbox()).length, 0);
    });

    test('sync gives up after max retries', () async {
      final transport = RetryTransport(failCount: 5);
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: const SyncConfig(
          maxPushRetries: 3,
          backoffMin: Duration(milliseconds: 10),
          backoffMultiplier: 1.0,
          retryTransportErrorsInEngine: true,
        ),
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'op-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      await expectLater(engine.sync(), throwsA(isA<Exception>()));

      expect(transport.pushAttempts, 3); // Max retries reached

      // Verify outbox is NOT empty
      expect((await db.takeOutbox()).length, 1);
    });
  });

  group('SyncRunResult and pending push tracking', () {
    test(
      'syncRun throws when legacy kinds is combined with split filters',
      () async {
        final transport = MockTransport();
        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
        );
        addTearDown(engine.dispose);

        await expectLater(
          () => engine.syncRun(kinds: {'test_item'}, pushKinds: {'test_item'}),
          throwsArgumentError,
        );
      },
    );

    test('syncRun returns structured push/pull result', () async {
      final transport = MockTransport();
      final now = DateTime.now().toUtc();
      transport.pullResponses.add({
        'id': 'pull-1',
        'updated_at': now.toIso8601String(),
        'name': 'Pulled',
      });

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );
      await db.enqueue(
        UpsertOp(
          opId: 'sync-run-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Local'},
        ),
      );

      final result = await engine.syncRun(
        pushKinds: {'test_item'},
        pullKinds: {'test_item'},
      );

      expect(result.push.pushed, 1);
      expect(result.pull.pulled, 1);
      expect(result.kindsPushed, {'test_item'});
      expect(result.kindsPulled, {'test_item'});
      expect(result.stuckOpsCount, 0);
      expect(result.hadErrors, isFalse);
    });

    test('syncRun scheduled fullResync keeps push/pull stats', () async {
      final transport = MockTransport();
      final now = DateTime.now().toUtc();
      transport.pullResponses.add({
        'id': 'pull-full-1',
        'updated_at': now.toIso8601String(),
        'name': 'Pulled',
      });
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'sync-run-full-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Local'},
        ),
      );

      // No full-resync cursor set -> syncRun() takes scheduled full-resync path.
      final result = await engine.syncRun();
      expect(result.push.pushed, 1);
      expect(result.pull.pulled, 1);
      expect(result.stats.pushed, 1);
      expect(result.stats.pulled, 1);
    });

    test('syncRun captures firstError on PushError', () async {
      final transport = ErrorResultTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );
      await db.enqueue(
        UpsertOp(
          opId: 'sync-run-error-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Local'},
        ),
      );

      final result = await engine.syncRun(
        pushKinds: {'test_item'},
        pullKinds: const <String>{},
      );

      expect(result.stats.errors, 1);
      expect(result.firstError != null, isTrue);
      expect(result.hadErrors, isTrue);
    });

    test(
      'watchPendingPushCount excludes stuck operations by default',
      () async {
        final transport = MockTransport();
        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
          config: const SyncConfig(maxOutboxTryCount: 2),
        );
        addTearDown(engine.dispose);

        await db.enqueue(
          UpsertOp(
            opId: 'pending-op',
            kind: 'test_item',
            id: 'item-1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'id': 'item-1', 'name': 'Local'},
          ),
        );

        final pendingBefore = await engine.watchPendingPushCount().first;
        expect(pendingBefore, 1);

        await db.incrementOutboxTryCount(['pending-op']);
        await db.incrementOutboxTryCount(['pending-op']);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final pendingAfter = await engine.watchPendingPushCount().first;
        final pendingIncludingStuck = await engine
            .watchPendingPushCount(includeStuck: true)
            .first;

        expect(pendingAfter, 0);
        expect(pendingIncludingStuck, 1);
      },
    );
  });

  group('Outbox operations', () {
    test('enqueue UpsertOp', () async {
      await db.enqueue(
        UpsertOp(
          opId: 'upsert-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      final ops = await db.takeOutbox();
      expect(ops.length, 1);
      expect(ops.first, isA<UpsertOp>());
    });

    test('enqueue DeleteOp', () async {
      await db.enqueue(
        DeleteOp(
          opId: 'delete-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
        ),
      );

      final ops = await db.takeOutbox();
      expect(ops.length, 1);
      expect(ops.first, isA<DeleteOp>());
    });

    test('takeOutbox respects limit', () async {
      for (var i = 0; i < 10; i++) {
        await db.enqueue(
          UpsertOp(
            opId: 'limit-$i',
            kind: 'test_item',
            id: 'item-$i',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {},
          ),
        );
      }

      final ops = await db.takeOutbox(limit: 3);
      expect(ops.length, 3);
    });

    test('ackOutbox removes operations', () async {
      await db.enqueue(
        UpsertOp(
          opId: 'ack-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {},
        ),
      );
      await db.enqueue(
        UpsertOp(
          opId: 'ack-2',
          kind: 'test_item',
          id: 'item-2',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {},
        ),
      );

      await db.ackOutbox(['ack-1']);

      final ops = await db.takeOutbox();
      expect(ops.length, 1);
      expect(ops.first.opId, 'ack-2');
    });

    test('recordOutboxFailures writes meta and ackOutbox clears it', () async {
      final outboxService = OutboxService(db);
      await outboxService.enqueue(
        UpsertOp(
          opId: 'meta-op-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1'},
        ),
      );

      await outboxService.recordFailures({'meta-op-1': 'boom'});

      final metaRows = await db
          .customSelect(
            'SELECT last_error FROM sync_outbox_meta WHERE op_id = ?',
            variables: [Variable.withString('meta-op-1')],
          )
          .get();
      expect(metaRows.length, 1);
      expect(metaRows.first.read<String>('last_error'), 'boom');

      await db.ackOutbox(['meta-op-1']);

      final metaAfterAck = await db
          .customSelect(
            'SELECT op_id FROM sync_outbox_meta WHERE op_id = ?',
            variables: [Variable.withString('meta-op-1')],
          )
          .get();
      expect(metaAfterAck, isEmpty);
    });

    test('getStuckOutbox validates minTryCount', () async {
      await expectLater(
        () => db.getStuckOutbox(minTryCount: 0),
        throwsArgumentError,
      );
    });
  });

  group('Cursor operations', () {
    test('getCursor returns null for unknown kind', () async {
      final cursor = await db.getCursor('unknown');
      expect(cursor == null, isTrue);
    });

    test('setCursor and getCursor roundtrip', () async {
      final original = Cursor(
        ts: DateTime(2024, 1, 1, 12, 0, 0).toUtc(),
        lastId: 'last-id-123',
      );

      await db.setCursor('test_kind', original);
      final retrieved = await db.getCursor('test_kind');

      expect(retrieved != null, isTrue);
      expect(retrieved!.lastId, original.lastId);
      expect(retrieved.ts.year, 2024);
    });
  });

  group('ConflictUtils.preservingMerge', () {
    test('merges non-conflicting fields', () {
      final local = {'name': 'Local Name', 'mood': 5};
      final server = {'name': 'Server Name', 'energy': 7};

      final result = ConflictUtils.preservingMerge(local, server);

      expect(result.data['name'], 'Local Name');
      expect(result.data['energy'], 7);
      expect(result.data['mood'], 5);
      expect(result.localFields, contains('name'));
      expect(result.localFields, contains('mood'));
      expect(result.serverFields, contains('energy'));
    });

    test('keeps local changes when server has null', () {
      final local = {'notes': 'My notes'};
      final server = {'notes': null, 'mood': 5};

      final result = ConflictUtils.preservingMerge(local, server);

      expect(result.data['notes'], 'My notes');
      expect(result.data['mood'], 5);
    });

    test('keeps server value when local is null', () {
      final local = <String, Object?>{'notes': null};
      final server = {'notes': 'Server notes'};

      final result = ConflictUtils.preservingMerge(local, server);

      expect(result.data['notes'], 'Server notes');
    });

    test('unions lists correctly', () {
      final local = {
        'tags': ['a', 'b', 'c'],
      };
      final server = {
        'tags': ['b', 'd'],
      };

      final result = ConflictUtils.preservingMerge(local, server);
      final tags = result.data['tags'] as List;

      expect(tags, containsAll(['a', 'b', 'c', 'd']));
    });

    test('unions lists of objects by id', () {
      final local = {
        'items': [
          {'id': '1', 'name': 'Local 1'},
          {'id': '3', 'name': 'Local 3'},
        ],
      };
      final server = {
        'items': [
          {'id': '1', 'name': 'Server 1'},
          {'id': '2', 'name': 'Server 2'},
        ],
      };

      final result = ConflictUtils.preservingMerge(local, server);
      final items = result.data['items'] as List;

      expect(items.length, 3);
    });

    test('respects changedFields', () {
      final local = {'name': 'Local', 'mood': 10, 'notes': 'Local notes'};
      final server = {'name': 'Server', 'mood': 5, 'notes': 'Server notes'};

      final result = ConflictUtils.preservingMerge(
        local,
        server,
        changedFields: {'mood'},
      );

      expect(result.data['name'], 'Server');
      expect(result.data['mood'], 10);
      expect(result.data['notes'], 'Server notes');
    });

    test('does not lose server data', () {
      final local = {'mood': 5};
      final server = {'mood': 3, 'energy': 7, 'notes': 'Server notes'};

      final result = ConflictUtils.preservingMerge(local, server);

      expect(result.data['mood'], 5);
      expect(result.data['energy'], 7);
      expect(result.data['notes'], 'Server notes');
    });

    test('handles nested objects', () {
      final local = {
        'settings': {'theme': 'dark', 'fontSize': 14},
      };
      final server = {
        'settings': {'theme': 'light', 'language': 'en'},
      };

      final result = ConflictUtils.preservingMerge(local, server);
      final settings = result.data['settings'] as Map<String, Object?>;

      expect(settings['theme'], 'dark');
      expect(settings['fontSize'], 14);
      expect(settings['language'], 'en');
    });

    test('preserves system fields from server', () {
      final local = {
        'id': 'local-id',
        'updatedAt': '2024-01-01T00:00:00Z',
        'name': 'Local',
      };
      final server = {
        'id': 'server-id',
        'updatedAt': '2024-01-02T00:00:00Z',
        'name': 'Server',
      };

      final result = ConflictUtils.preservingMerge(local, server);

      expect(result.data['id'], 'server-id');
      expect(result.data['updatedAt'], '2024-01-02T00:00:00Z');
      expect(result.data['name'], 'Local');
    });
  });

  group('autoPreserve conflict strategy', () {
    test('autoPreserve merges and force-pushes', () async {
      final serverData = {
        'id': 'item-1',
        'name': 'Server Name',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'energy': 7,
      };

      final transport = ConflictingTransport(
        serverData: serverData,
        serverTimestamp: DateTime.now().toUtc(),
      );

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.autoPreserve,
        ),
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'conflict-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Local Name', 'mood': 5},
        ),
      );

      final events = <SyncEvent>[];
      final sub = engine.events.listen(events.add);

      await engine.sync();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await sub.cancel();

      expect(transport.forcePushCalled, isTrue);
      expect(events.whereType<ConflictDetectedEvent>().length, 1);
      expect(events.whereType<DataMergedEvent>().length, 1);
      expect(events.whereType<ConflictResolvedEvent>().length, 1);
    });

    test('autoPreserve emits DataMergedEvent with correct fields', () async {
      final serverData = {
        'id': 'item-1',
        'name': 'Server Name',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

      final transport = ConflictingTransport(
        serverData: serverData,
        serverTimestamp: DateTime.now().toUtc(),
      );

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.autoPreserve,
        ),
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'merge-test',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'mood': 5},
        ),
      );

      final events = <SyncEvent>[];
      final sub = engine.events.listen(events.add);

      await engine.sync();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await sub.cancel();

      final mergeEvent = events.whereType<DataMergedEvent>().first;
      expect(mergeEvent.kind, 'test_item');
      expect(mergeEvent.entityId, 'item-1');
      expect(mergeEvent.localFields, contains('mood'));
    });
  });

  group('Full Resync', () {
    test('fullResync resets cursors and pulls all data', () async {
      final transport = MockTransport();
      final now = DateTime.now().toUtc();
      transport.pullResponses.addAll([
        {
          'id': 'item-1',
          'updated_at': now.toIso8601String(),
          'name': 'Full Resync Item',
        },
      ]);

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.setCursor(
        'test_item',
        Cursor(ts: DateTime(2024, 1, 1).toUtc(), lastId: 'old-item'),
      );

      await engine.fullResync();

      final cursor = await db.getCursor('test_item');
      expect(cursor != null, isTrue);
      expect(cursor!.lastId, 'item-1');

      final items = await db.select(db.testItems).get();
      expect(items.length, 1);
      expect(items.first.name, 'Full Resync Item');
    });

    test(
      'fullResync emits FullResyncStarted event with manual reason',
      () async {
        final transport = MockTransport();
        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
        );
        addTearDown(engine.dispose);

        final events = <SyncEvent>[];
        final sub = engine.events.listen(events.add);

        await engine.fullResync();
        await Future<void>.delayed(const Duration(milliseconds: 10));

        await sub.cancel();

        final fullResyncEvents = events.whereType<FullResyncStarted>().toList();
        expect(fullResyncEvents.length, 1);
        expect(fullResyncEvents.first.reason, FullResyncReason.manual);
      },
    );

    test('sync triggers fullResync when interval exceeded', () async {
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: const SyncConfig(fullResyncInterval: Duration(days: 7)),
      );
      addTearDown(engine.dispose);

      final events = <SyncEvent>[];
      final sub = engine.events.listen(events.add);

      await engine.sync();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      await sub.cancel();

      final fullResyncEvents = events.whereType<FullResyncStarted>().toList();
      expect(fullResyncEvents.length, 1);
      expect(fullResyncEvents.first.reason, FullResyncReason.scheduled);
    });

    test(
      'sync does not trigger fullResync when interval not exceeded',
      () async {
        final transport = MockTransport();
        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
          config: const SyncConfig(fullResyncInterval: Duration(days: 7)),
        );
        addTearDown(engine.dispose);

        await db.setCursor(
          CursorKinds.fullResync,
          Cursor(ts: DateTime.now().toUtc(), lastId: ''),
        );

        final events = <SyncEvent>[];
        final sub = engine.events.listen(events.add);

        await engine.sync();
        await Future<void>.delayed(const Duration(milliseconds: 10));

        await sub.cancel();

        final fullResyncEvents = events.whereType<FullResyncStarted>().toList();
        expect(fullResyncEvents, isEmpty);
      },
    );

    test('fullResync pushes outbox before resetting cursors', () async {
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'before-resync',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      await engine.fullResync();

      expect(transport.pushedOps.length, 1);
      expect(transport.pushedOps.first.opId, 'before-resync');

      final outbox = await db.takeOutbox();
      expect(outbox, isEmpty);
    });

    test('fullResync with clearData clears tables', () async {
      final transport = MockTransport();
      final now = DateTime.now().toUtc();
      transport.pullResponses.addAll([
        {
          'id': 'new-item',
          'updated_at': now.toIso8601String(),
          'name': 'New Item After Clear',
        },
      ]);

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db
          .into(db.testItems)
          .insert(
            TestItemsCompanion.insert(
              id: 'old-item',
              name: 'Old Item',
              updatedAt: DateTime(2024, 1, 1).toUtc(),
            ),
          );

      final itemsBefore = await db.select(db.testItems).get();
      expect(itemsBefore.length, 1);
      expect(itemsBefore.first.id, 'old-item');

      await engine.fullResync(clearData: true);

      final itemsAfter = await db.select(db.testItems).get();
      expect(itemsAfter.length, 1);
      expect(itemsAfter.first.id, 'new-item');
      expect(itemsAfter.first.name, 'New Item After Clear');
    });

    test('fullResync saves lastFullResync timestamp', () async {
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      final beforeSync = DateTime.now().toUtc();
      await engine.fullResync();
      final afterSync = DateTime.now().toUtc();

      final cursor = await db.getCursor(CursorKinds.fullResync);
      expect(cursor != null, isTrue);
      expect(
        cursor!.ts.isAfter(beforeSync.subtract(const Duration(seconds: 1))),
        isTrue,
      );
      expect(
        cursor.ts.isBefore(afterSync.add(const Duration(seconds: 1))),
        isTrue,
      );
    });

    test('fullResync returns SyncStats', () async {
      final transport = MockTransport();
      final now = DateTime.now().toUtc();
      transport.pullResponses.addAll([
        {'id': 'item-1', 'updated_at': now.toIso8601String(), 'name': 'Item 1'},
        {'id': 'item-2', 'updated_at': now.toIso8601String(), 'name': 'Item 2'},
      ]);

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'op-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      final stats = await engine.fullResync();

      expect(stats.pushed, 1);
      expect(stats.pulled, 2);
    });

    test('concurrent fullResync calls are prevented', () async {
      final transport = SlowTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      final future1 = engine.fullResync();
      final future2 = engine.fullResync();

      final results = await Future.wait([future1, future2]);

      expect(results[1].pushed, 0);
      expect(results[1].pulled, 0);
    });
  });

  group('UpsertOp with baseUpdatedAt and changedFields', () {
    test('enqueue preserves baseUpdatedAt', () async {
      final baseTime = DateTime(2024, 1, 1, 12, 0, 0).toUtc();

      await db.enqueue(
        UpsertOp(
          opId: 'base-test',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
          baseUpdatedAt: baseTime,
        ),
      );

      final ops = await db.takeOutbox();
      expect(ops.length, 1);

      final op = ops.first as UpsertOp;
      expect(op.baseUpdatedAt, baseTime);
      expect(op.isNewRecord, isFalse);
    });

    test('enqueue preserves changedFields', () async {
      await db.enqueue(
        UpsertOp(
          opId: 'changed-test',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test', 'mood': 5},
          changedFields: const {'mood'},
        ),
      );

      final ops = await db.takeOutbox();
      expect(ops.length, 1);

      final op = ops.first as UpsertOp;
      expect(op.changedFields, {'mood'});
    });

    test('isNewRecord returns true when baseUpdatedAt is null', () async {
      await db.enqueue(
        UpsertOp(
          opId: 'new-record',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'New'},
        ),
      );

      final ops = await db.takeOutbox();
      final op = ops.first as UpsertOp;
      expect(op.isNewRecord, isTrue);
    });
  });

  group('ConflictStrategy tests', () {
    test('serverWins accepts server data on conflict', () async {
      final now = DateTime.now().toUtc();
      final serverData = {
        'id': 'item-1',
        'name': 'Server Name',
        'updated_at': now.toIso8601String(),
      };
      final transport = ConflictingTransport(
        serverData: serverData,
        serverTimestamp: now,
      );

      final events = <SyncEvent>[];
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
      );
      addTearDown(engine.dispose);

      engine.events.listen(events.add);

      await db.enqueue(
        UpsertOp(
          opId: 'server-wins-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: now,
          payloadJson: {
            'id': 'item-1',
            'name': 'Local Name',
            'updated_at': now.toIso8601String(),
          },
        ),
      );

      await engine.sync();

      expect(events.whereType<ConflictDetectedEvent>().length, 1);
      expect(events.whereType<ConflictResolvedEvent>().length, 1);

      final items = await db.select(db.testItems).get();
      expect(items.length, 1);
      expect(items.first.name, 'Server Name');
    });

    test('clientWins force pushes client data', () async {
      final now = DateTime.now().toUtc();
      final serverData = {
        'id': 'item-2',
        'name': 'Server Name',
        'updated_at': now.toIso8601String(),
      };
      final transport = ConflictingTransport(
        serverData: serverData,
        serverTimestamp: now,
      );

      final events = <SyncEvent>[];
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: const SyncConfig(conflictStrategy: ConflictStrategy.clientWins),
      );
      addTearDown(engine.dispose);

      engine.events.listen(events.add);

      await db.enqueue(
        UpsertOp(
          opId: 'client-wins-op',
          kind: 'test_item',
          id: 'item-2',
          localTimestamp: now,
          payloadJson: {
            'id': 'item-2',
            'name': 'Local Name',
            'updated_at': now.toIso8601String(),
          },
        ),
      );

      await engine.sync();

      expect(events.whereType<ConflictDetectedEvent>().length, 1);
      expect(transport.forcePushCalled, isTrue);
    });

    test('lastWriteWins accepts client when local is newer', () async {
      final oldServerTime = DateTime.now()
          .subtract(const Duration(hours: 2))
          .toUtc();
      final serverData = {
        'id': 'item-3',
        'name': 'Old Server Name',
        'updated_at': oldServerTime.toIso8601String(),
      };
      final transport = ConflictingTransport(
        serverData: serverData,
        serverTimestamp: oldServerTime,
      );

      final events = <SyncEvent>[];
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.lastWriteWins,
        ),
      );
      addTearDown(engine.dispose);

      engine.events.listen(events.add);

      final newLocalTime = DateTime.now().toUtc();
      await db.enqueue(
        UpsertOp(
          opId: 'lww-client-op',
          kind: 'test_item',
          id: 'item-3',
          localTimestamp: newLocalTime,
          payloadJson: {
            'id': 'item-3',
            'name': 'New Local Name',
            'updated_at': newLocalTime.toIso8601String(),
          },
        ),
      );

      await engine.sync();

      expect(events.whereType<ConflictDetectedEvent>().length, 1);
      expect(transport.forcePushCalled, isTrue);
    });

    test('lastWriteWins accepts server when server is newer', () async {
      final newServerTime = DateTime.now()
          .add(const Duration(hours: 1))
          .toUtc();
      final serverData = {
        'id': 'item-4',
        'name': 'New Server Name',
        'updated_at': newServerTime.toIso8601String(),
      };
      final transport = ConflictingTransport(
        serverData: serverData,
        serverTimestamp: newServerTime,
      );

      final events = <SyncEvent>[];
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.lastWriteWins,
        ),
      );
      addTearDown(engine.dispose);

      engine.events.listen(events.add);

      final oldLocalTime = DateTime.now()
          .subtract(const Duration(hours: 2))
          .toUtc();
      await db.enqueue(
        UpsertOp(
          opId: 'lww-server-op',
          kind: 'test_item',
          id: 'item-4',
          localTimestamp: oldLocalTime,
          payloadJson: {
            'id': 'item-4',
            'name': 'Old Local Name',
            'updated_at': oldLocalTime.toIso8601String(),
          },
        ),
      );

      await engine.sync();

      expect(events.whereType<ConflictDetectedEvent>().length, 1);
      expect(events.whereType<ConflictResolvedEvent>().length, 1);
      expect(transport.forcePushCalled, isFalse);

      final items = await db.select(db.testItems).get();
      expect(items.length, 1);
      expect(items.first.name, 'New Server Name');
    });

    test('merge strategy merges data', () async {
      final now = DateTime.now().toUtc();
      final serverData = {
        'id': 'item-5',
        'name': 'Server Name',
        'updated_at': now.toIso8601String(),
      };
      final transport = ConflictingTransport(
        serverData: serverData,
        serverTimestamp: now,
      );

      final events = <SyncEvent>[];
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.merge,
          mergeFunction: (local, server) => {...server, ...local},
        ),
      );
      addTearDown(engine.dispose);

      engine.events.listen(events.add);

      await db.enqueue(
        UpsertOp(
          opId: 'merge-op',
          kind: 'test_item',
          id: 'item-5',
          localTimestamp: now,
          payloadJson: {
            'id': 'item-5',
            'name': 'Local Name',
            'updated_at': now.toIso8601String(),
          },
        ),
      );

      await engine.sync();

      expect(events.whereType<ConflictDetectedEvent>().length, 1);
      expect(transport.forcePushCalled, isTrue);
    });

    test('manual strategy with resolver', () async {
      final now = DateTime.now().toUtc();
      final serverData = {
        'id': 'item-6',
        'name': 'Server Name',
        'updated_at': now.toIso8601String(),
      };
      final transport = ConflictingTransport(
        serverData: serverData,
        serverTimestamp: now,
      );

      var resolverCalled = false;
      final events = <SyncEvent>[];
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (conflict) async {
            resolverCalled = true;
            return const AcceptServer();
          },
        ),
      );
      addTearDown(engine.dispose);

      engine.events.listen(events.add);

      await db.enqueue(
        UpsertOp(
          opId: 'manual-op',
          kind: 'test_item',
          id: 'item-6',
          localTimestamp: now,
          payloadJson: {
            'id': 'item-6',
            'name': 'Local Name',
            'updated_at': now.toIso8601String(),
          },
        ),
      );

      await engine.sync();

      expect(resolverCalled, isTrue);
      expect(events.whereType<ConflictResolvedEvent>().length, 1);
    });

    test('resolver can return DiscardOperation', () async {
      final now = DateTime.now().toUtc();
      final serverData = {
        'id': 'item-8',
        'name': 'Server Name',
        'updated_at': now.toIso8601String(),
      };
      final transport = ConflictingTransport(
        serverData: serverData,
        serverTimestamp: now,
      );

      final events = <SyncEvent>[];
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (conflict) async => const DiscardOperation(),
        ),
      );
      addTearDown(engine.dispose);

      engine.events.listen(events.add);

      await db.enqueue(
        UpsertOp(
          opId: 'discard-op',
          kind: 'test_item',
          id: 'item-8',
          localTimestamp: now,
          payloadJson: {
            'id': 'item-8',
            'name': 'Local Name',
            'updated_at': now.toIso8601String(),
          },
        ),
      );

      await engine.sync();

      expect(events.whereType<ConflictResolvedEvent>().length, 1);
    });
  });

  group('DeleteOp tests', () {
    test('enqueue DeleteOp preserves baseUpdatedAt', () async {
      final baseTime = DateTime(2024, 1, 1, 12, 0, 0).toUtc();

      await db.enqueue(
        DeleteOp(
          opId: 'delete-base-test',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          baseUpdatedAt: baseTime,
        ),
      );

      final ops = await db.takeOutbox();
      expect(ops.length, 1);

      final op = ops.first as DeleteOp;
      expect(op.baseUpdatedAt, baseTime);
    });

    test('DeleteOp syncs correctly', () async {
      final transport = MockTransport();
      final now = DateTime.now().toUtc();

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        DeleteOp(
          opId: 'delete-op-1',
          kind: 'test_item',
          id: 'item-to-delete',
          localTimestamp: now,
        ),
      );

      await engine.sync();

      expect(transport.pushedOps.length, 1);
      expect(transport.pushedOps.first, isA<DeleteOp>());
      expect(transport.pushedOps.first.id, 'item-to-delete');

      final outbox = await db.takeOutbox();
      expect(outbox, isEmpty);
    });
  });

  group('PushNotFound handling', () {
    test('an upsert the server answers with "not found" is not dropped '
        'silently', () async {
      final transport = NotFoundTransport();

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp(
          opId: 'not-found-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: {
            'id': 'item-1',
            'name': 'Test',
            'updated_at': DateTime.now().toIso8601String(),
          },
        ),
      );

      final failures = <OperationFailedEvent>[];
      final sub = engine.events
          .where((e) => e is OperationFailedEvent)
          .cast<OperationFailedEvent>()
          .listen(failures.add);
      addTearDown(sub.cancel);

      final stats = await engine.sync();
      await pumpEventQueue();

      // It used to be acknowledged like a success: the edit vanished without
      // an event or a counter. It is a rejection of this op.
      expect(stats.errors, 1);
      expect((await db.takeOutbox()).map((op) => op.opId), ['not-found-op']);
      expect(
        failures.single.error,
        isA<TransportException>().having((e) => e.statusCode, 'status', 404),
      );

      // …and like every rejection it ends up stuck, where the app can see it.
      for (var i = 0; i < 4; i++) {
        await engine.sync();
      }
      expect((await engine.getStuckOperations()).map((op) => op.opId), [
        'not-found-op',
      ]);
    });

    test('a delete the server answers with "not found" is done', () async {
      final engine = SyncEngine(
        db: db,
        transport: NotFoundTransport(),
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);
      await db.enqueue(
        DeleteOp(
          opId: 'gone-already',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
        ),
      );

      final stats = await engine.sync();

      expect(stats.errors, 0);
      expect(await db.takeOutbox(), isEmpty);
    });
  });

  group('Drift DAC queries', () {
    test('filter outbox by kind using DAC', () async {
      await db.enqueue(
        UpsertOp(
          opId: 'dac-op-1',
          kind: 'users',
          id: 'user-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'user-1', 'name': 'User 1'},
        ),
      );

      await db.enqueue(
        UpsertOp(
          opId: 'dac-op-2',
          kind: 'posts',
          id: 'post-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'post-1', 'title': 'Post 1'},
        ),
      );

      final allOps = await db.takeOutbox();
      expect(allOps.length, 2);

      await db.ackOutbox(['dac-op-1', 'dac-op-2']);
    });

    test('takeOutbox can filter by kinds', () async {
      await db.enqueue(
        UpsertOp(
          opId: 'kind-filter-1',
          kind: 'users',
          id: 'user-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'user-1'},
        ),
      );
      await db.enqueue(
        UpsertOp(
          opId: 'kind-filter-2',
          kind: 'posts',
          id: 'post-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'post-1'},
        ),
      );

      final onlyUsers = await db.takeOutbox(kinds: {'users'});
      expect(onlyUsers.length, 1);
      expect(onlyUsers.first.kind, 'users');

      await db.ackOutbox(['kind-filter-1', 'kind-filter-2']);
    });

    test(
      'outbox ordering follows the queue, never a clock that went back',
      () async {
        // Three edits queued in this order, stamped as if the device clock had
        // been set back two hours between the first and the second: they are
        // dispatched as they were queued, and their stamps say so.
        final time1 = DateTime.now().subtract(const Duration(hours: 2)).toUtc();
        final time2 = DateTime.now().subtract(const Duration(hours: 1)).toUtc();
        final time3 = DateTime.now().toUtc();

        await db.enqueue(
          UpsertOp(
            opId: 'order-op-3',
            kind: 'test_item',
            id: 'item-3',
            localTimestamp: time3,
            payloadJson: const {'id': 'item-3', 'name': 'Third'},
          ),
        );

        await db.enqueue(
          UpsertOp(
            opId: 'order-op-1',
            kind: 'test_item',
            id: 'item-1',
            localTimestamp: time1,
            payloadJson: const {'id': 'item-1', 'name': 'First'},
          ),
        );

        await db.enqueue(
          UpsertOp(
            opId: 'order-op-2',
            kind: 'test_item',
            id: 'item-2',
            localTimestamp: time2,
            payloadJson: const {'id': 'item-2', 'name': 'Second'},
          ),
        );

        final ops = await db.takeOutbox();
        expect(ops.length, 3);
        expect(ops[0].opId, 'order-op-3');
        expect(ops[1].opId, 'order-op-1');
        expect(ops[2].opId, 'order-op-2');
        expect(
          ops[0].localTimestamp.millisecondsSinceEpoch,
          time3.millisecondsSinceEpoch,
          reason: 'its own stamp, at the millisecond the queue stores',
        );
        expect(ops[1].localTimestamp.isAfter(ops[0].localTimestamp), isTrue);
        expect(ops[2].localTimestamp.isAfter(ops[1].localTimestamp), isTrue);

        await db.ackOutbox(['order-op-1', 'order-op-2', 'order-op-3']);
      },
    );

    test('cursor operations', () async {
      final cursor1 = Cursor(ts: DateTime.now().toUtc(), lastId: 'item-1');
      await db.setCursor('users', cursor1);

      final cursor2 = Cursor(ts: DateTime.now().toUtc(), lastId: 'item-2');
      await db.setCursor('posts', cursor2);

      final userCursor = await db.getCursor('users');
      expect(userCursor != null, isTrue);
      expect(userCursor!.lastId, 'item-1');

      final postCursor = await db.getCursor('posts');
      expect(postCursor != null, isTrue);
      expect(postCursor!.lastId, 'item-2');

      await db.resetAllCursors({'users', 'posts'});

      final resetUserCursor = await db.getCursor('users');
      expect(resetUserCursor == null, isTrue);

      final resetPostCursor = await db.getCursor('posts');
      expect(resetPostCursor == null, isTrue);
    });

    test('cursor update replaces existing', () async {
      final cursor1 = Cursor(ts: DateTime.now().toUtc(), lastId: 'old-id');
      await db.setCursor('test_kind', cursor1);

      final cursor2 = Cursor(ts: DateTime.now().toUtc(), lastId: 'new-id');
      await db.setCursor('test_kind', cursor2);

      final cursor = await db.getCursor('test_kind');
      expect(cursor != null, isTrue);
      expect(cursor!.lastId, 'new-id');

      await db.resetAllCursors({'test_kind'});
    });
  });

  group('CursorService methods', () {
    test('reset sets cursor to epoch zero', () async {
      final engine = SyncEngine(
        db: db,
        transport: MockTransport(),
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.setCursor(
        'test_kind',
        Cursor(ts: DateTime.now().toUtc(), lastId: 'some-id'),
      );

      final cursorService = CursorService(db);
      await cursorService.reset('test_kind');

      final cursor = await db.getCursor('test_kind');
      expect(cursor != null, isTrue);
      expect(cursor!.ts.millisecondsSinceEpoch, 0);
      expect(cursor.lastId, '');
    });

    test('getLastFullResync returns null when not set', () async {
      final cursorService = CursorService(db);
      final lastFullResync = await cursorService.getLastFullResync();
      expect(lastFullResync == null, isTrue);
    });

    test('setLastFullResync and getLastFullResync work together', () async {
      final cursorService = CursorService(db);
      final timestamp = DateTime.now().toUtc();

      await cursorService.setLastFullResync(timestamp);

      final lastFullResync = await cursorService.getLastFullResync();
      expect(lastFullResync != null, isTrue);
      expect(
        lastFullResync!.difference(timestamp).inSeconds.abs(),
        lessThan(1),
      );
    });
  });

  group('OutboxService methods', () {
    test('hasOperations returns false when empty', () async {
      final outboxService = OutboxService(db);
      final hasOps = await outboxService.hasOperations();
      expect(hasOps, isFalse);
    });

    test('hasOperations returns true when not empty', () async {
      final outboxService = OutboxService(db);

      await outboxService.enqueue(
        UpsertOp(
          opId: 'has-ops-test',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      final hasOps = await outboxService.hasOperations();
      expect(hasOps, isTrue);

      await outboxService.ack(['has-ops-test']);
    });

    test('purgeOlderThan removes old operations', () async {
      final outboxService = OutboxService(db);
      final oldTime = DateTime.now().subtract(const Duration(days: 30)).toUtc();

      await outboxService.enqueue(
        UpsertOp(
          opId: 'old-purge-op',
          kind: 'test_item',
          id: 'item-old',
          localTimestamp: oldTime,
          payloadJson: const {'id': 'item-old', 'name': 'Old'},
        ),
      );

      final threshold = DateTime.now()
          .subtract(const Duration(days: 7))
          .toUtc();
      final deleted = await outboxService.purgeOlderThan(threshold);

      expect(deleted, 1);
    });
  });

  group('SyncDatabase methods', () {
    test('purgeOutboxOlderThan removes old operations', () async {
      final oldTime = DateTime.now().subtract(const Duration(days: 30)).toUtc();
      final newTime = DateTime.now().toUtc();

      await db.enqueue(
        UpsertOp(
          opId: 'old-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: oldTime,
          payloadJson: const {'id': 'item-1', 'name': 'Old'},
        ),
      );

      await db.enqueue(
        UpsertOp(
          opId: 'new-op',
          kind: 'test_item',
          id: 'item-2',
          localTimestamp: newTime,
          payloadJson: const {'id': 'item-2', 'name': 'New'},
        ),
      );

      final threshold = DateTime.now()
          .subtract(const Duration(days: 7))
          .toUtc();
      final deleted = await db.purgeOutboxOlderThan(threshold);

      expect(deleted, 1);

      final remaining = await db.takeOutbox();
      expect(remaining.length, 1);
      expect(remaining.first.opId, 'new-op');
    });

    test('ackOutbox with empty list does nothing', () async {
      await db.enqueue(
        UpsertOp(
          opId: 'op-1',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'id': 'item-1', 'name': 'Test'},
        ),
      );

      await db.ackOutbox([]);

      final ops = await db.takeOutbox();
      expect(ops.length, 1);
    });

    test('resetAllCursors with empty set does nothing', () async {
      await db.setCursor(
        'test_item',
        Cursor(ts: DateTime.now().toUtc(), lastId: 'item-1'),
      );

      await db.resetAllCursors({});

      final cursor = await db.getCursor('test_item');
      expect(cursor != null, isTrue);
    });

    test('clearSyncableTables clears specified tables', () async {
      await db
          .into(db.testItems)
          .insert(
            TestItemsCompanion.insert(
              id: 'item-1',
              name: 'Test Item',
              updatedAt: DateTime.now().toUtc(),
            ),
          );

      final itemsBefore = await db.select(db.testItems).get();
      expect(itemsBefore.length, 1);

      await db.clearSyncableTables(['test_items']);

      final itemsAfter = await db.select(db.testItems).get();
      expect(itemsAfter, isEmpty);
    });
  });

  group('SyncEngine getters', () {
    test('outbox returns OutboxService', () async {
      final engine = SyncEngine(
        db: db,
        transport: MockTransport(),
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      final outbox = engine.outbox;
      expect(outbox, isA<OutboxService>());
    });

    test('cursors returns CursorService', () async {
      final engine = SyncEngine(
        db: db,
        transport: MockTransport(),
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      final cursors = engine.cursors;
      expect(cursors, isA<CursorService>());
    });
  });

  group('SyncEngine validation', () {
    test('throws on duplicate table kinds', () {
      final transport = MockTransport();
      expect(
        () => SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'dup',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
            SyncableTable<TestItem>(
              kind: 'dup',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
        ),
        throwsArgumentError,
      );
    });
  });

  group('Pull with deleted items', () {
    test('pull handles items with deletedAt', () async {
      final deletedItemTime = DateTime.now()
          .subtract(const Duration(days: 1))
          .toUtc();

      final transport = DeletedItemsTransport(
        items: [
          {
            'id': 'deleted-1',
            'name': 'Deleted Item',
            'updated_at': deletedItemTime.toIso8601String(),
            'deleted_at': deletedItemTime.toIso8601String(),
          },
          {
            'id': 'active-1',
            'name': 'Active Item',
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
        ],
      );

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      final events = <SyncEvent>[];
      engine.events.listen(events.add);
      // The row the tombstone deletes: one this device has. (The tombstone
      // of a row it never had is not stored: pull_tombstones_test.dart.)
      await db
          .into(db.testItems)
          .insert(
            TestItem(
              id: 'deleted-1',
              name: 'Deleted Item',
              updatedAt: deletedItemTime.subtract(const Duration(hours: 1)),
            ).toInsertable(),
          );

      await engine.sync();

      final cacheUpdateEvents = events.whereType<CacheUpdateEvent>().toList();
      expect(cacheUpdateEvents, isNotEmpty);
      expect(cacheUpdateEvents.first.deletes, 1);
      expect(cacheUpdateEvents.first.upserts, 1);
      expect(cacheUpdateEvents.first.unknownDeletes, 0);
    });
  });

  group('Pull with uuid field', () {
    test('pull uses uuid when id and ID are not present', () async {
      final transport = UuidItemsTransport(
        items: [
          {
            'uuid': 'uuid-12345',
            'name': 'UUID Item',
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
        ],
      );

      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'test_item',
            table: db.testItems,
            fromJson: (json) => TestItem(
              id: json['uuid'] as String? ?? json['id'] as String,
              name: json['name'] as String,
              updatedAt: DateTime.parse(json['updated_at'] as String),
            ),
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await engine.sync();
    });
  });

  // ---------------------------------------------------------------------------
  // Per-kind concurrent sync lock tests
  // ---------------------------------------------------------------------------

  group('Per-kind concurrent sync locks', () {
    SyncEngine makeEngine({
      required TransportAdapter transport,
      SyncConfig config = const SyncConfig(),
    }) => SyncEngine(
      db: db,
      transport: transport,
      tables: [
        SyncableTable<TestItem>(
          kind: 'test_item',
          table: db.testItems,
          fromJson: TestItem.fromJson,
          toJson: (item) => item.toJson(),
          toInsertable: (item) => item.toInsertable(),
        ),
      ],
      config: config,
    );

    // Sets a fresh full-resync cursor so tests don't trigger a scheduled resync.
    Future<void> seedFullResyncCursor(TestDatabase db) async {
      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );
    }

    test('same kind: five concurrent sync calls share one Future', () async {
      final transport = _KindTrackingSlowTransport();
      final engine = makeEngine(transport: transport);
      await seedFullResyncCursor(db);

      // Launch 5 concurrent syncs for the same kind.
      final futures = List.generate(
        5,
        (_) => engine.sync(pullKinds: {'test_item'}),
      );
      final results = await Future.wait(futures);

      // Only 1 pull call expected — all 5 callers share the same Future.
      expect(transport.pullCallCount, 1);
      // All callers receive the same (zero) pulled count.
      expect(results.every((s) => s.pulled == 0), isTrue);
    });

    test('different kinds: concurrent syncs run in parallel (both complete)', () async {
      // A slow transport that records which kinds were pulled.
      final transport = _KindTrackingSlowTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'kind_a',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );

      // Both calls are issued before either completes (SlowTransport delays).
      final f1 = engine.sync(pullKinds: {'kind_a'});
      final f2 = engine.sync(pushKinds: {'kind_a'});

      await Future.wait([f1, f2]);

      // Both pull calls eventually complete successfully.
      // kind_a was requested in both calls — they should share the same future.
      expect(transport.pullCallCount, 1);
    });

    test('disjoint kinds: concurrent syncs each do their own pull', () async {
      // Two-table engine.
      final transport = _KindTrackingSlowTransport();
      SyncableTable<TestItem> table(String kind) => SyncableTable<TestItem>(
        kind: kind,
        table: db.testItems,
        fromJson: TestItem.fromJson,
        toJson: (item) => item.toJson(),
        toInsertable: (item) => item.toInsertable(),
      );
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [table('kind_a'), table('kind_b')],
      );
      addTearDown(engine.dispose);

      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );

      // kind_a and kind_b are registered; issue parallel pulls for each.
      final f1 = engine.sync(pullKinds: {'kind_a'});
      final f2 = engine.sync(pullKinds: {'kind_b'});

      final results = await Future.wait([f1, f2]);
      // One pull each: neither joined the other's run.
      expect(transport.pullCallCount, 2);
      expect(transport.pulledKinds, unorderedEquals(['kind_a', 'kind_b']));
      expect(results.length, 2);
      // A kind without a table is not pulled "as nothing": it is a mistake.
      await expectLater(
        engine.sync(pullKinds: {'unregistered_kind'}),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('overlapping kinds: in-flight kind shares, new kind starts fresh', () async {
      // Transport that delays so we can interleave calls.
      final transport = _KindTrackingSlowTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestItem>(
            kind: 'kind_a',
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
      );
      addTearDown(engine.dispose);

      await db.setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );

      // First call starts a run for kind_a (slow transport → still in flight).
      final f1 = engine.sync(pullKinds: {'kind_a'});

      // Second call for the same kind → should JOIN f1.
      final f2 = engine.sync(pullKinds: {'kind_a'});

      await Future.wait([f1, f2]);

      // kind_a should only have been pulled once (shared future).
      expect(transport.pullCallCount, 1);
    });

    test(
      'full-resync gate: concurrent syncs share _fullResyncFuture',
      () async {
        final transport = _KindTrackingSlowTransport();
        final engine = makeEngine(transport: transport);
        // No full-resync cursor → needsFullResync == true.

        // Two concurrent sync calls when full resync is due.
        final f1 = engine.sync(pullKinds: {'test_item'});
        final f2 = engine.sync(pullKinds: {'test_item'});

        final results = await Future.wait([f1, f2]);

        // Only 1 pull expected — both callers shared the full-resync Future.
        expect(transport.pullCallCount, 1);
        // Both get the same SyncStats (both get pulled == 0).
        expect(results[0].pulled, equals(results[1].pulled));
      },
    );
  });

  group('PushSuccess server data write-back', () {
    test(
      'PushSuccess with serverData updates local row updatedAt to server value',
      () async {
        // Client pushes with one updatedAt; server returns a trigger-bumped
        // updatedAt. After the push, the local row must reflect the server's
        // canonical updatedAt — not the value the client sent.
        final clientUpdatedAt = DateTime.utc(2026, 1, 1, 10);
        final serverUpdatedAt = DateTime.utc(2026, 1, 1, 10, 0, 5);

        final transport = _CanonicalRowPushTransport(
          rowsByKindAndId: {
            'test_item': {
              'item-1': {
                'id': 'item-1',
                'name': 'Local Name',
                'updated_at': serverUpdatedAt.toIso8601String(),
              },
            },
          },
        );

        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
        );
        addTearDown(engine.dispose);

        // Seed local row at clientUpdatedAt (the value the client believed it
        // was sending).
        await db
            .into(db.testItems)
            .insertOnConflictUpdate(
              TestItem(
                id: 'item-1',
                updatedAt: clientUpdatedAt,
                name: 'Local Name',
              ).toInsertable(),
            );

        await db.enqueue(
          UpsertOp(
            opId: 'writeback-op-1',
            kind: 'test_item',
            id: 'item-1',
            localTimestamp: clientUpdatedAt,
            payloadJson: {
              'id': 'item-1',
              'name': 'Local Name',
              'updated_at': clientUpdatedAt.toIso8601String(),
            },
          ),
        );

        await engine.sync();

        final stored = await (db.select(
          db.testItems,
        )..where((t) => t.id.equals('item-1'))).getSingle();
        expect(
          stored.updatedAt.toUtc(),
          serverUpdatedAt,
          reason:
              'Local row should reflect the server-bumped updated_at after '
              'a successful push (PushSuccess.serverData was previously '
              'discarded by PushService).',
        );
      },
    );

    test(
      'PushSuccess with serverData lands all server-bumped fields locally',
      () async {
        // The canonical row may differ from what the client sent in fields
        // beyond updated_at — e.g. server-side normalisation. All of those
        // must land in the local row.
        final clientUpdatedAt = DateTime.utc(2026, 2, 1, 10);
        final serverUpdatedAt = DateTime.utc(2026, 2, 1, 10, 0, 5);

        final transport = _CanonicalRowPushTransport(
          rowsByKindAndId: {
            'test_item': {
              'item-2': {
                'id': 'item-2',
                'name': 'Server Normalised Name',
                'updated_at': serverUpdatedAt.toIso8601String(),
              },
            },
          },
        );

        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
        );
        addTearDown(engine.dispose);

        await db
            .into(db.testItems)
            .insertOnConflictUpdate(
              TestItem(
                id: 'item-2',
                updatedAt: clientUpdatedAt,
                name: 'Local Original Name',
              ).toInsertable(),
            );

        await db.enqueue(
          UpsertOp(
            opId: 'writeback-op-2',
            kind: 'test_item',
            id: 'item-2',
            localTimestamp: clientUpdatedAt,
            payloadJson: {
              'id': 'item-2',
              'name': 'Local Original Name',
              'updated_at': clientUpdatedAt.toIso8601String(),
            },
          ),
        );

        await engine.sync();

        final stored = await (db.select(
          db.testItems,
        )..where((t) => t.id.equals('item-2'))).getSingle();
        expect(stored.name, 'Server Normalised Name');
        expect(stored.updatedAt.toUtc(), serverUpdatedAt);
      },
    );

    test(
      'DeleteOp PushSuccess (serverData null) does not crash and acks op',
      () async {
        // Delete success returns 204 with empty body → PushSuccess(serverData:
        // null). The write-back code path must early-return (no row to apply).
        final transport = _CanonicalRowPushTransport(rowsByKindAndId: {});

        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
        );
        addTearDown(engine.dispose);

        await db.enqueue(
          DeleteOp(
            opId: 'delete-writeback-op',
            kind: 'test_item',
            id: 'item-to-delete',
            localTimestamp: DateTime.now().toUtc(),
          ),
        );

        await engine.sync();

        // Op was acked despite no serverData on the delete success.
        expect(await db.takeOutbox(), isEmpty);
      },
    );

    test(
      'PushSuccess with null serverData (e.g. legacy endpoint) is a no-op',
      () async {
        // Some older endpoints may answer 200 with no body. The library must
        // still ack and not throw.
        final transport = _CanonicalRowPushTransport(rowsByKindAndId: {});

        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
        );
        addTearDown(engine.dispose);

        await db.enqueue(
          UpsertOp(
            opId: 'no-body-upsert',
            kind: 'test_item',
            id: 'item-no-body',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: {
              'id': 'item-no-body',
              'name': 'X',
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
          ),
        );

        await engine.sync();

        // Op was acked; no exception thrown.
        expect(await db.takeOutbox(), isEmpty);
      },
    );

    test(
      'multiple ops in one flush each get their server row written back',
      () async {
        // Three upserts to three different ids; each gets a distinct
        // server-bumped updatedAt. After the flush, each local row reflects
        // its respective server response.
        final t0 = DateTime.utc(2026, 3, 1, 10);
        final s1 = DateTime.utc(2026, 3, 1, 10, 0, 1);
        final s2 = DateTime.utc(2026, 3, 1, 10, 0, 2);
        final s3 = DateTime.utc(2026, 3, 1, 10, 0, 3);

        final transport = _CanonicalRowPushTransport(
          rowsByKindAndId: {
            'test_item': {
              'a': {'id': 'a', 'name': 'A', 'updated_at': s1.toIso8601String()},
              'b': {'id': 'b', 'name': 'B', 'updated_at': s2.toIso8601String()},
              'c': {'id': 'c', 'name': 'C', 'updated_at': s3.toIso8601String()},
            },
          },
        );

        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: 'test_item',
              table: db.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
            ),
          ],
        );
        addTearDown(engine.dispose);

        for (final id in ['a', 'b', 'c']) {
          await db
              .into(db.testItems)
              .insertOnConflictUpdate(
                TestItem(
                  id: id,
                  updatedAt: t0,
                  name: id.toUpperCase(),
                ).toInsertable(),
              );
          await db.enqueue(
            UpsertOp(
              opId: 'op-$id',
              kind: 'test_item',
              id: id,
              localTimestamp: t0,
              payloadJson: {
                'id': id,
                'name': id.toUpperCase(),
                'updated_at': t0.toIso8601String(),
              },
            ),
          );
        }

        await engine.sync();

        final rows = await (db.select(
          db.testItems,
        )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
        expect(rows.length, 3);
        expect(rows[0].id, 'a');
        expect(rows[0].updatedAt.toUtc(), s1);
        expect(rows[1].id, 'b');
        expect(rows[1].updatedAt.toUtc(), s2);
        expect(rows[2].id, 'c');
        expect(rows[2].updatedAt.toUtc(), s3);
      },
    );
  });

  // History: "Round 2" (#4) overwrote every op's base with the local row's
  // `updated_at` right before dispatch, to fix stale-base 409s on rapid
  // back-to-back edits. That treated an app-owned column as the server-known
  // version, which breaks when the app stamps `updated_at` on edit (every edit
  // became a conflict) or when a pull stores another client's write there (a
  // real conflict was swallowed). The stale-base problem is now solved where
  // the version is actually learned: a successful push re-bases the entity's
  // queued ops (see test/server_version_chain_test.dart). These tests keep
  // the guarantees of Round 2 that still hold and pin the ones that changed.
  group('Base version on dispatch (formerly Round 2 re-stamp)', () {
    SyncableTable<TestItem> testItemTable(TestDatabase db) =>
        SyncableTable<TestItem>(
          kind: 'test_item',
          table: db.testItems,
          fromJson: TestItem.fromJson,
          toJson: (item) => item.toJson(),
          toInsertable: (item) => item.toInsertable(),
        );

    test('local row moved on without the op → wire keeps the base the op was '
        'made against', () async {
      // CHANGED. This state (row at T_new, queued op based on T_old) used
      // to be "fixed" by dispatching T_new. But the engine cannot know the
      // row's version came from OUR previous push: a pull writes another
      // client's version into the same column, and dispatching that would
      // overwrite their write without the conflict the server must report.
      // When the newer version IS ours, the successful push has already
      // re-based this op in the outbox, so this state no longer arises
      // from back-to-back edits (covered by the happy-path test below).
      final tOld = DateTime.utc(2026, 4, 1, 10);
      final tNew = DateTime.utc(2026, 4, 1, 10, 0, 5);

      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [testItemTable(db)],
      );
      addTearDown(engine.dispose);

      // Local row holds a newer version the queued op knows nothing about.
      await db
          .into(db.testItems)
          .insertOnConflictUpdate(
            TestItem(
              id: 'item-1',
              updatedAt: tNew,
              name: 'Local',
            ).toInsertable(),
          );

      // The op was enqueued against T_old and never re-based.
      await db.enqueue(
        UpsertOp(
          opId: 'stale-base-op',
          kind: 'test_item',
          id: 'item-1',
          localTimestamp: tOld,
          baseUpdatedAt: tOld,
          payloadJson: {
            'id': 'item-1',
            'name': 'Local',
            'updated_at': tOld.toIso8601String(),
          },
        ),
      );

      await engine.sync();

      expect(transport.pushedOps, hasLength(1));
      final dispatched = transport.pushedOps.single as UpsertOp;
      expect(
        dispatched.baseUpdatedAt,
        tOld,
        reason:
            'The base is the version the edit was made against; the server '
            'decides whether that is still current.',
      );
    });

    test(
      'outbox base equals local base → wire matches both (non-stale baseline)',
      () async {
        // The non-stale case: nothing has shifted local since enqueue.
        // Re-stamp produces the same value; wire is identical to the outbox.
        final t = DateTime.utc(2026, 4, 2, 10);

        final transport = MockTransport();
        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [testItemTable(db)],
        );
        addTearDown(engine.dispose);

        await db
            .into(db.testItems)
            .insertOnConflictUpdate(
              TestItem(
                id: 'item-1',
                updatedAt: t,
                name: 'Local',
              ).toInsertable(),
            );

        await db.enqueue(
          UpsertOp(
            opId: 'same-base-op',
            kind: 'test_item',
            id: 'item-1',
            localTimestamp: t,
            baseUpdatedAt: t,
            payloadJson: {
              'id': 'item-1',
              'name': 'Local',
              'updated_at': t.toIso8601String(),
            },
          ),
        );

        await engine.sync();

        expect(transport.pushedOps, hasLength(1));
        final dispatched = transport.pushedOps.single as UpsertOp;
        expect(dispatched.baseUpdatedAt, t);
      },
    );

    test(
      'local row missing → wire falls back to op.baseUpdatedAt (defensive)',
      () async {
        // Op has a non-null base, but local row is gone (e.g. concurrent
        // delete or a race). Re-stamp must NOT crash; it must keep the op's
        // existing base.
        final tBase = DateTime.utc(2026, 4, 3, 10);

        final transport = MockTransport();
        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [testItemTable(db)],
        );
        addTearDown(engine.dispose);

        // Note: NO local row inserted for 'ghost-id'.
        await db.enqueue(
          UpsertOp(
            opId: 'ghost-op',
            kind: 'test_item',
            id: 'ghost-id',
            localTimestamp: tBase,
            baseUpdatedAt: tBase,
            payloadJson: {
              'id': 'ghost-id',
              'name': 'Ghost',
              'updated_at': tBase.toIso8601String(),
            },
          ),
        );

        await engine.sync();

        expect(transport.pushedOps, hasLength(1));
        final dispatched = transport.pushedOps.single as UpsertOp;
        expect(
          dispatched.baseUpdatedAt,
          tBase,
          reason:
              'When local row is missing, re-stamp must defensively keep '
              'the op.baseUpdatedAt — not silently change it.',
        );
      },
    );

    test(
      'UpsertOp with null baseUpdatedAt (first write) → wire still has null',
      () async {
        // First-write semantics: the consumer asked the server to reject if
        // the row already exists. Re-stamp must NEVER fabricate a base just
        // because a local row happens to exist.
        final transport = MockTransport();
        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [testItemTable(db)],
        );
        addTearDown(engine.dispose);

        // A local row DOES exist for this id — re-stamp would happily read
        // its updatedAt, but the rule says: if op.baseUpdatedAt is null,
        // keep it null.
        final localStamp = DateTime.utc(2026, 4, 4, 10);
        await db
            .into(db.testItems)
            .insertOnConflictUpdate(
              TestItem(
                id: 'first-write',
                updatedAt: localStamp,
                name: 'Pre-existing',
              ).toInsertable(),
            );

        await db.enqueue(
          UpsertOp(
            opId: 'first-write-op',
            kind: 'test_item',
            id: 'first-write',
            localTimestamp: localStamp,
            // baseUpdatedAt deliberately omitted (null) → first-write.
            payloadJson: {
              'id': 'first-write',
              'name': 'Pre-existing',
              'updated_at': localStamp.toIso8601String(),
            },
          ),
        );

        await engine.sync();

        expect(transport.pushedOps, hasLength(1));
        final dispatched = transport.pushedOps.single as UpsertOp;
        expect(
          dispatched.baseUpdatedAt,
          equals(null),
          reason:
              'Re-stamp must respect first-write semantics: never fabricate '
              'a base for an op that did not have one.',
        );
        expect(dispatched.isNewRecord, isTrue);
      },
    );

    test('DeleteOp with null baseUpdatedAt → wire still has no base', () async {
      // Delete first-write semantics analogue — same rule, different op.
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [testItemTable(db)],
      );
      addTearDown(engine.dispose);

      final localStamp = DateTime.utc(2026, 4, 5, 10);
      await db
          .into(db.testItems)
          .insertOnConflictUpdate(
            TestItem(
              id: 'delete-no-base',
              updatedAt: localStamp,
              name: 'Doomed',
            ).toInsertable(),
          );

      await db.enqueue(
        DeleteOp(
          opId: 'delete-no-base-op',
          kind: 'test_item',
          id: 'delete-no-base',
          localTimestamp: localStamp,
          // baseUpdatedAt omitted (null).
        ),
      );

      await engine.sync();

      expect(transport.pushedOps, hasLength(1));
      final dispatched = transport.pushedOps.single as DeleteOp;
      expect(
        dispatched.baseUpdatedAt,
        equals(null),
        reason:
            'DeleteOp with null base must stay null after re-stamp '
            '(first-write delete semantics).',
      );
    });

    test(
      'DeleteOp: local row moved on without the op → wire keeps its base',
      () async {
        // CHANGED, symmetric to the upsert case above: deleting on top of a
        // version this client never saw must surface as a conflict.
        final tOld = DateTime.utc(2026, 4, 6, 10);
        final tNew = DateTime.utc(2026, 4, 6, 10, 0, 7);

        final transport = MockTransport();
        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [testItemTable(db)],
        );
        addTearDown(engine.dispose);

        await db
            .into(db.testItems)
            .insertOnConflictUpdate(
              TestItem(
                id: 'delete-stale',
                updatedAt: tNew,
                name: 'Doomed',
              ).toInsertable(),
            );

        await db.enqueue(
          DeleteOp(
            opId: 'delete-stale-op',
            kind: 'test_item',
            id: 'delete-stale',
            localTimestamp: tOld,
            baseUpdatedAt: tOld,
          ),
        );

        await engine.sync();

        expect(transport.pushedOps, hasLength(1));
        final dispatched = transport.pushedOps.single as DeleteOp;
        expect(dispatched.baseUpdatedAt, tOld);
      },
    );

    test(
      'happy path: the version returned for op-1 becomes the base of op-2',
      () async {
        // The integration test the task describes. Two ops in flight on the
        // same id with stale bases. After op1 succeeds:
        //   - Round 1 writes the server-bumped row (s1) to local.
        //   - Round 2 re-stamps op2's wire base to s1 before sending.
        // Both ops succeed end-to-end, even though their outbox bases were
        // frozen at the same stale t0.
        //
        // We use _CanonicalRowPushTransport so PushSuccess.serverData is the
        // server's bumped row (Round 1 path). We also wrap it in a recording
        // adapter so we can inspect each op's wire base at the moment of
        // dispatch (each batch is a separate push call).
        final t0 = DateTime.utc(2026, 4, 7, 10);
        final s1 = DateTime.utc(2026, 4, 7, 10, 0, 1);
        final s2 = DateTime.utc(2026, 4, 7, 10, 0, 2);

        // Two distinct server rows: op1 → s1 row, op2 → s2 row. The mock
        // updates its row registration after op1 to model the trigger
        // bumping the version each PUT.
        final transport = _RoundTwoIntegrationTransport(
          initialRow: {
            'id': 'item-x',
            'name': 'Initial',
            'updated_at': s1.toIso8601String(),
          },
          // After op1 (or op2) lands, the next push for item-x sees a
          // bumped row.
          afterEachPush: (op) => {
            'id': 'item-x',
            'name': 'Bumped after ${op.opId}',
            'updated_at': s2.toIso8601String(),
          },
        );

        final engine = SyncEngine(
          db: db,
          transport: transport,
          tables: [testItemTable(db)],
        );
        addTearDown(engine.dispose);

        // Seed local row at t0 so the first push's re-stamp lookup yields t0.
        await db
            .into(db.testItems)
            .insertOnConflictUpdate(
              TestItem(
                id: 'item-x',
                updatedAt: t0,
                name: 'Initial',
              ).toInsertable(),
            );

        // Two stale-base ops queued in fast succession.
        await db.enqueue(
          UpsertOp(
            opId: 'op-1',
            kind: 'test_item',
            id: 'item-x',
            localTimestamp: t0,
            baseUpdatedAt: t0,
            payloadJson: {
              'id': 'item-x',
              'name': 'Edit 1',
              'updated_at': t0.toIso8601String(),
            },
          ),
        );
        await db.enqueue(
          UpsertOp(
            opId: 'op-2',
            kind: 'test_item',
            id: 'item-x',
            localTimestamp: t0,
            baseUpdatedAt: t0,
            payloadJson: {
              'id': 'item-x',
              'name': 'Edit 2',
              'updated_at': t0.toIso8601String(),
            },
          ),
        );

        // Both ops sit in the outbox together and, with the default page
        // size, are taken together. PushService sends only the first op of
        // an entity per pass; when op-1 succeeds, the version the server
        // returned (s1) is written into op-2's base, and the next pass sends
        // op-2. This used to need `pageSize: 1` to work: sent in one batch,
        // both ops carried the same base and op-2 was rejected as stale.
        final engine2 = SyncEngine(
          db: db,
          transport: transport,
          tables: [testItemTable(db)],
        );
        addTearDown(engine2.dispose);

        await engine2.sync();

        // Both ops were dispatched.
        expect(transport.recordedOps, hasLength(2));

        // op-1 should have been dispatched with the original base t0
        // (matched local at the time, since nothing had been written back
        // yet).
        expect(
          (transport.recordedOps[0] as UpsertOp).baseUpdatedAt,
          t0,
          reason: 'op-1 dispatches first, with the base it was made against.',
        );

        // After op-1 succeeds, Round 1 writes s1 back to local. When op-2
        // is dispatched, re-stamp reads s1 — NOT t0.
        expect(
          (transport.recordedOps[1] as UpsertOp).baseUpdatedAt,
          s1,
          reason:
              'op-2 is re-based onto the version the server returned for '
              'op-1, eliminating the stale-base 409 the live tup-api saw.',
        );

        // Outbox should be drained (both succeeded).
        expect(await db.takeOutbox(), isEmpty);
      },
    );

    test('unregistered kind → not this engine\'s to push', () async {
      // An op of a kind not in _tables is another engine's on the same
      // database (QA N17): it is left queued, and naming its kind is a
      // mistake. It used to be pushed with this engine's transport.
      final transport = MockTransport();
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [testItemTable(db)],
      );
      addTearDown(engine.dispose);

      final tBase = DateTime.utc(2026, 4, 8, 10);

      // Enqueue a stranger-kind op directly into outbox — bypass enqueue
      // helpers because they may guard kinds. Use the lowest-level path.
      await db.enqueue(
        UpsertOp(
          opId: 'stranger-op',
          kind: 'unknown_kind',
          id: 'whatever',
          localTimestamp: tBase,
          baseUpdatedAt: tBase,
          payloadJson: const {'id': 'whatever'},
        ),
      );

      await engine.sync();
      await engine.fullResync();

      expect(transport.pushedOps, isEmpty);
      final queued = await db.takeOutbox();
      expect(queued.single.opId, 'stranger-op');
      expect((queued.single as UpsertOp).baseUpdatedAt, tBase);
      await expectLater(
        engine.sync(pushKinds: const {'unknown_kind'}),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}

/// Transport for the Round 1 + Round 2 integration test.
///
/// Each `push(ops)` call:
///   1. Records the ops list (so the test can inspect what `_baseUpdatedAt`
///      each op carried at dispatch time).
///   2. Returns `PushSuccess` with the currently-registered server row for
///      `(kind=test_item, id=item-x)`.
///   3. Calls [afterEachPush] for the last op in the batch and uses its
///      return value as the row served on the **next** push call. Models a
///      backend trigger bumping `updated_at` after each successful upsert.
class _RoundTwoIntegrationTransport implements TransportAdapter {
  _RoundTwoIntegrationTransport({
    required Map<String, Object?> initialRow,
    required this.afterEachPush,
  }) : _currentRow = initialRow;

  Map<String, Object?> _currentRow;
  final Map<String, Object?> Function(Op lastOp) afterEachPush;

  final List<Op> recordedOps = [];

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    recordedOps.addAll(ops);
    final results = <OpPushResult>[];
    for (final op in ops) {
      results.add(
        OpPushResult(
          opId: op.opId,
          result: PushSuccess(
            serverData: Map<String, Object?>.from(_currentRow),
          ),
        ),
      );
    }
    if (ops.isNotEmpty) {
      _currentRow = afterEachPush(ops.last);
    }
    return BatchPushResult(results: results);
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

/// Transport whose [push] returns each op as `PushSuccess` with the canonical
/// row pre-registered for `(kind, id)`. Models a server that responds with the
/// trigger-bumped row on a successful upsert (cf. tup-api PR #34) and replies
/// with `PushSuccess(serverData: null)` for any op whose `(kind, id)` is not
/// registered (modelling DELETE-success / no-body endpoints).
class _CanonicalRowPushTransport implements TransportAdapter {
  _CanonicalRowPushTransport({required this.rowsByKindAndId});

  /// kind → (entityId → canonical JSON row).
  final Map<String, Map<String, Map<String, Object?>>> rowsByKindAndId;

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    final results = <OpPushResult>[];
    for (final op in ops) {
      final row = rowsByKindAndId[op.kind]?[op.id];
      results.add(
        OpPushResult(
          opId: op.opId,
          result: PushSuccess(serverData: row),
        ),
      );
    }
    return BatchPushResult(results: results);
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

/// Transport that records which kinds were pulled and introduces a small delay
/// so concurrent calls can be issued before any completes.
class _KindTrackingSlowTransport implements TransportAdapter {
  int pullCallCount = 0;
  final List<String> pulledKinds = [];

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    pullCallCount++;
    pulledKinds.add(kind);
    return const PullPage(items: []);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: ops
        .map((op) => OpPushResult(opId: op.opId, result: const PushSuccess()))
        .toList(),
  );

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

class DeletedItemsTransport implements TransportAdapter {
  final List<Map<String, dynamic>> items;

  DeletedItemsTransport({required this.items});

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => PullPage(items: items);

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: ops
        .map((op) => OpPushResult(opId: op.opId, result: const PushSuccess()))
        .toList(),
  );

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

class UuidItemsTransport implements TransportAdapter {
  final List<Map<String, dynamic>> items;

  UuidItemsTransport({required this.items});

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => PullPage(items: items);

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: ops
        .map((op) => OpPushResult(opId: op.opId, result: const PushSuccess()))
        .toList(),
  );

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

class _FailingTransport implements TransportAdapter {
  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    throw Exception('Network error');
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    throw Exception('Network error');
  }

  @override
  Future<PushResult> forcePush(Op op) async {
    throw Exception('Network error');
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async {
    throw Exception('Network error');
  }

  @override
  Future<bool> health() async => false;
}

class RetryTransport implements TransportAdapter {
  int pushAttempts = 0;
  final int failCount;

  RetryTransport({this.failCount = 2});

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushAttempts++;
    if (pushAttempts <= failCount) {
      throw Exception('Network error attempt $pushAttempts');
    }
    return BatchPushResult(
      results: ops
          .map((op) => OpPushResult(opId: op.opId, result: const PushSuccess()))
          .toList(),
    );
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

class ConflictingTransport implements TransportAdapter {
  final Map<String, Object?> serverData;
  final DateTime serverTimestamp;
  int pushCallCount = 0;
  bool forcePushCalled = false;

  ConflictingTransport({
    required this.serverData,
    required this.serverTimestamp,
  });

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushCallCount++;
    return BatchPushResult(
      results: ops
          .map(
            (op) => OpPushResult(
              opId: op.opId,
              result: PushConflict(
                serverData: serverData,
                serverTimestamp: serverTimestamp,
              ),
            ),
          )
          .toList(),
    );
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async {
    forcePushCalled = true;
    return const PushSuccess();
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

class SlowTransport implements TransportAdapter {
  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return BatchPushResult(
      results: ops
          .map((op) => OpPushResult(opId: op.opId, result: const PushSuccess()))
          .toList(),
    );
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return const PullPage(items: []);
  }

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

class RetryingConflictTransport implements TransportAdapter {
  final Map<String, Object?> serverData;
  final DateTime serverTimestamp;
  int forcePushCallCount = 0;
  final int conflictCount;

  RetryingConflictTransport({
    required this.serverData,
    required this.serverTimestamp,
    this.conflictCount = 1,
  });

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: ops
        .map(
          (op) => OpPushResult(
            opId: op.opId,
            result: PushConflict(
              serverData: serverData,
              serverTimestamp: serverTimestamp,
            ),
          ),
        )
        .toList(),
  );

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async {
    forcePushCallCount++;
    if (forcePushCallCount <= conflictCount) {
      return PushConflict(
        serverData: serverData,
        serverTimestamp: serverTimestamp,
      );
    }
    return const PushSuccess();
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

class NotFoundTransport implements TransportAdapter {
  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: ops
        .map((op) => OpPushResult(opId: op.opId, result: const PushNotFound()))
        .toList(),
  );

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

class ErrorResultTransport implements TransportAdapter {
  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: ops
        .map(
          (op) => OpPushResult(
            opId: op.opId,
            result: PushError(Exception('Push error')),
          ),
        )
        .toList(),
  );

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

class ErrorPushTransport implements TransportAdapter {
  final Map<String, Object?> serverData;
  final DateTime serverTimestamp;

  ErrorPushTransport({required this.serverData, required this.serverTimestamp});

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: ops
        .map(
          (op) => OpPushResult(
            opId: op.opId,
            result: PushConflict(
              serverData: serverData,
              serverTimestamp: serverTimestamp,
            ),
          ),
        )
        .toList(),
  );

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async =>
      PushError(Exception('Force push failed'));

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

/// Transport that returns PushError on first call, then PushSuccess.
class _ErrorOnceTransport implements TransportAdapter {
  int _pushCallCount = 0;

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    _pushCallCount++;
    return BatchPushResult(
      results: ops
          .map(
            (op) => OpPushResult(
              opId: op.opId,
              result: _pushCallCount == 1
                  ? PushError(Exception('Temporary error'))
                  : const PushSuccess(),
            ),
          )
          .toList(),
    );
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

/// Transport that throws exception during push (for testing exception wrapping).
class _ExceptionThrowingPushTransport implements TransportAdapter {
  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    throw Exception('Network connection failed');
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}
