import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

/// Records push batches and pull calls (with optional deterministic gates) so
/// tests can verify cross-kind ordering, batching, concurrency, and deferral.
final class _RecordingTransport implements TransportAdapter {
  final List<String> trace = [];
  final List<Set<String>> pushBatches = [];
  final List<(String kind, DateTime updatedSince)> pulls = [];
  final Map<String, List<Map<String, dynamic>>> pullData = {};
  final Set<String> failingPushKinds = {};
  Completer<void>? pushStarted;
  Completer<void>? pushGate;
  Completer<void>? pullStarted;
  Completer<void>? pullGate;

  List<String> get pulledKinds => [for (final (k, _) in pulls) k];

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    final kinds = {for (final op in ops) op.kind};
    pushBatches.add(kinds);
    trace.add('push:${(kinds.toList()..sort()).join('+')}');
    if (pushStarted case final s? when !s.isCompleted) s.complete();
    if (pushGate case final gate?) await gate.future;
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(
            opId: op.opId,
            result: failingPushKinds.contains(op.kind)
                ? PushError(NetworkException('blocked ${op.kind}'))
                : const PushSuccess(),
          ),
      ],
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
    pulls.add((kind, updatedSince));
    trace.add('pull:$kind');
    if (pullStarted case final s? when !s.isCompleted) s.complete();
    if (pullGate case final gate?) await gate.future;
    return PullPage(items: pullData[kind] ?? const []);
  }

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

SyncableTable<TestItem> _itemsTable(TestDatabase db, String kind) =>
    SyncableTable<TestItem>(
      kind: kind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );

SyncableTable<Card> _cardsTable(TestDatabase db, String kind) =>
    SyncableTable<Card>(
      kind: kind,
      table: db.cards,
      fromJson: Card.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );

SyncableTable<ScopedItem> _scopedTable(TestDatabase db, String kind) =>
    SyncableTable<ScopedItem>(
      kind: kind,
      table: db.scopedItems,
      fromJson: ScopedItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );

Future<void> _recreateScopedWithParentFk(TestDatabase db) async {
  await db.customStatement('PRAGMA foreign_keys = ON');
  await db.customStatement('DROP TABLE scoped_items');
  await db.customStatement(
    'CREATE TABLE scoped_items ('
    'updated_at INTEGER NOT NULL, '
    'deleted_at INTEGER NULL, '
    'deleted_at_local INTEGER NULL, '
    'user_id TEXT NOT NULL REFERENCES test_items(id), '
    'id TEXT NOT NULL, '
    'name TEXT NOT NULL, '
    'PRIMARY KEY (user_id, id))',
  );
}

void main() {
  late TestDatabase db;
  late _RecordingTransport transport;

  setUp(() {
    db = TestDatabase();
    transport = _RecordingTransport();
  });

  tearDown(() => db.close());

  Future<void> markFullResyncFresh([TestDatabase? target]) =>
      (target ?? db).setCursor(
        CursorKinds.fullResync,
        Cursor(ts: DateTime.now().toUtc(), lastId: ''),
      );

  group('batchMultiKindSync', () {
    test(
      'pushOnEnqueue coalesces multi-kind writes (debounce + maxWait) and '
      'coalesces simultaneously due retries into one batch via public API',
      () {
        fakeAsync((async) {
          final fakeDb = TestDatabase();
          final fakeTransport = _RecordingTransport()
            ..failingPushKinds.addAll({'wallets', 'wallet_deltas', 'card'});
          final engine = SyncEngine<TestDatabase>(
            db: fakeDb,
            transport: fakeTransport,
            tables: [
              _itemsTable(fakeDb, 'wallets'),
              _cardsTable(fakeDb, 'card'),
            ],
            outboxOnlyKinds: const {'wallet_deltas'},
            config: SyncConfig(
              pushOnEnqueue: true,
              batchMultiKindSync: true,
              enqueuePushDebounce: const Duration(milliseconds: 200),
              enqueuePushMaxWait: const Duration(milliseconds: 350),
              backoffMin: const Duration(seconds: 1),
              clock: () => DateTime.utc(2026, 1, 1).add(async.elapsed),
            ),
          );

          unawaited(markFullResyncFresh(fakeDb));
          async.flushMicrotasks();

          // Rapid writes across 3 kinds 100ms apart: debounce keeps resetting,
          // so maxWait (350ms) fires one coalesced batch containing all 3.
          unawaited(() async {
            await fakeDb.enqueue(
              UpsertOp.create(
                kind: 'wallets',
                id: 'w1',
                payloadJson: const {'id': 'w1', 'name': 'w'},
              ),
            );
            fakeDb.notifyOutboxCommitted('wallets');
          }());
          async
            ..flushMicrotasks()
            ..elapse(const Duration(milliseconds: 150));

          unawaited(() async {
            await fakeDb.enqueue(
              UpsertOp.create(
                kind: 'wallet_deltas',
                id: 'w1~op1',
                payloadJson: const {'delta': 10},
              ),
            );
            fakeDb.notifyOutboxCommitted('wallet_deltas');
          }());
          async
            ..flushMicrotasks()
            ..elapse(const Duration(milliseconds: 150));

          unawaited(() async {
            await fakeDb.enqueue(
              UpsertOp.create(
                kind: 'card',
                id: 'c1',
                payloadJson: const {'id': 'c1', 'title': 't'},
              ),
            );
            fakeDb.notifyOutboxCommitted('card');
          }());
          async.flushMicrotasks();

          expect(fakeTransport.pushBatches, isEmpty);

          // 350ms maxWait elapses -> 1 combined push (fails offline).
          async.elapse(const Duration(milliseconds: 60));
          expect(fakeTransport.pushBatches, [
            {'wallets', 'wallet_deltas', 'card'},
          ]);

          // Back online before 1s retry timer -> all 3 kinds retry in 1 batch.
          fakeTransport.failingPushKinds.clear();
          async.elapse(const Duration(seconds: 1));
          expect(fakeTransport.pushBatches, [
            {'wallets', 'wallet_deltas', 'card'},
            {'wallets', 'wallet_deltas', 'card'},
          ]);

          engine.dispose();
          unawaited(fakeDb.close());
          async.flushMicrotasks();
        });
      },
    );

    test(
      'incremental sync pushes all kinds in one batch strictly before any pull',
      () async {
        await markFullResyncFresh();
        final engine = SyncEngine<TestDatabase>(
          db: db,
          transport: transport,
          tables: [_itemsTable(db, 'wallets'), _cardsTable(db, 'card')],
          outboxOnlyKinds: const {'wallet_deltas'},
          config: const SyncConfig(
            batchMultiKindSync: true,
            pullBlockedByOutboxKinds: {
              'wallets': {'wallet_deltas'},
            },
          ),
        );
        addTearDown(engine.dispose);

        await db.enqueue(
          UpsertOp.create(
            kind: 'wallet_deltas',
            id: 'u1~gold~op1',
            payloadJson: const {'amount': 50},
          ),
        );
        await db.enqueue(
          UpsertOp.create(
            kind: 'card',
            id: 'c1',
            payloadJson: const {'id': 'c1', 'title': 't'},
          ),
        );

        final res = await engine.syncRun();

        expect(transport.pushBatches, [
          {'wallet_deltas', 'card'},
        ]);
        expect(transport.trace.first, 'push:card+wallet_deltas');
        expect(transport.pulledKinds, ['wallets', 'card']);
        expect(res.kindsPushed, {'wallets', 'card', 'wallet_deltas'});
        expect(res.kindsPulled, {'wallets', 'card'});
      },
    );

    test(
      'pullBlockedByOutboxKinds defers snapshot pull while blocker is queued '
      'and keeps fullResyncInProgress until unblocked so blocked kind pulls '
      'from cursor 0',
      () async {
        await markFullResyncFresh();
        // Give wallets an existing non-zero cursor to prove fullResync resets
        // it to epoch 0 while preserving optimistic local rows until unblocked.
        await db.setCursor(
          'wallets',
          Cursor(ts: DateTime.utc(2026, 1, 1, 12), lastId: 'u1~gold'),
        );
        await db
            .into(db.testItems)
            .insert(
              TestItemsCompanion.insert(
                id: 'u1~gold',
                name: 'optimistic-150',
                updatedAt: DateTime.utc(2026, 1, 1),
              ),
            );
        transport.pullData['wallets'] = [
          {
            'id': 'u1~gold',
            'name': 'server-150',
            'updated_at': '2026-01-02T00:00:00.000Z',
          },
        ];
        transport.pullData['card'] = [
          {
            'id': 'c-server',
            'title': 'from-server',
            'updated_at': '2026-01-02T00:00:00.000Z',
          },
        ];
        transport.failingPushKinds.add('wallet_deltas');

        final engine = SyncEngine<TestDatabase>(
          db: db,
          transport: transport,
          tables: [_itemsTable(db, 'wallets'), _cardsTable(db, 'card')],
          outboxOnlyKinds: const {'wallet_deltas'},
          config: const SyncConfig(
            batchMultiKindSync: true,
            pullBlockedByOutboxKinds: {
              'wallets': {'wallet_deltas'},
            },
          ),
        );
        addTearDown(engine.dispose);

        await db.enqueue(
          UpsertOp.create(
            kind: 'wallet_deltas',
            id: 'u1~gold~op1',
            payloadJson: const {'delta': 50},
          ),
        );

        // 1. Incremental sync: wallet_deltas fails -> wallets skipped, card pulls.
        final inc = await engine.syncRun();
        expect(inc.kindsPulled, {'card'});
        expect(transport.pulledKinds, ['card']);
        expect(
          (await db.select(db.testItems).getSingle()).name,
          'optimistic-150',
        );

        // 2. fullResync(clearData: true): wallets local row is preserved, its
        // cursor is reset, and fullResyncInProgress remains set.
        transport.pulls.clear();
        final full = await engine.fullResyncRun(clearData: true);
        expect(full.kindsPulled, {'card'});
        expect(transport.pulledKinds, ['card']);
        expect(
          (await db.select(db.testItems).getSingle()).name,
          'optimistic-150',
        );
        expect(await db.getCursor(CursorKinds.fullResyncInProgress), isNotNull);

        // 3. Once wallet_deltas unblocks, the next sync resumes full resync:
        // wallets pulls from epoch 0, card pulls incrementally from its saved
        // cursor, and fullResyncInProgress clears.
        transport.failingPushKinds.clear();
        transport.pulls.clear();
        final resumed = await engine.syncRun();
        expect(resumed.kindsPulled, {'wallets', 'card'});
        final walletsPull = transport.pulls.singleWhere(
          (p) => p.$1 == 'wallets',
        );
        final cardPull = transport.pulls.singleWhere((p) => p.$1 == 'card');
        expect(
          walletsPull.$2,
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        );
        expect(cardPull.$2, DateTime.utc(2026, 1, 2));
        expect((await db.select(db.testItems).getSingle()).name, 'server-150');
        expect(await db.getCursor(CursorKinds.fullResyncInProgress), isNull);
      },
    );

    test(
      'cold sync(pushKinds: {}) runs initial pull without pushing local outbox, '
      'and a concurrent sync() joining it still pushes its queued ops',
      () async {
        await db.enqueue(
          UpsertOp.create(
            kind: 'wallets',
            id: 'local-1',
            payloadJson: const {'id': 'local-1', 'name': 'local'},
          ),
        );
        transport
          ..pullStarted = Completer<void>()
          ..pullGate = Completer<void>()
          ..pullData['wallets'] = [
            {
              'id': 'server-1',
              'name': 'server',
              'updated_at': '2026-01-02T00:00:00.000Z',
            },
          ];

        final engine = SyncEngine<TestDatabase>(
          db: db,
          transport: transport,
          tables: [_itemsTable(db, 'wallets')],
          config: const SyncConfig(batchMultiKindSync: true),
        );
        addTearDown(engine.dispose);

        final coldPull = engine.syncRun(pushKinds: const {});
        await transport.pullStarted!.future;
        // Concurrent sync() wants to push local-1 while coldPull is pulling.
        final joiner = engine.syncRun();
        transport.pullGate!.complete();

        final coldRes = await coldPull;
        final joinRes = await joiner;

        expect(coldRes.kindsPushed, isEmpty);
        expect(coldRes.pull.pulled, 1);
        expect(transport.pushBatches, [
          {'wallets'},
        ]);
        expect(joinRes.push.pushed, 1);
        expect(await db.takeOutbox(), isEmpty);
      },
    );

    test(
      'concurrent multi-kind sync calls share one coordinated run, and a '
      'push+pull caller shares an active push-only batch without re-pushing',
      () async {
        await markFullResyncFresh();
        transport
          ..pushStarted = Completer<void>()
          ..pushGate = Completer<void>();
        await db.enqueue(
          UpsertOp.create(
            kind: 'wallets',
            id: 'w1',
            payloadJson: const {'id': 'w1', 'name': 'w'},
          ),
        );
        final engine = SyncEngine<TestDatabase>(
          db: db,
          transport: transport,
          tables: [_itemsTable(db, 'wallets'), _cardsTable(db, 'card')],
          config: const SyncConfig(batchMultiKindSync: true),
        );
        addTearDown(engine.dispose);

        // 1. Two identical multi-kind syncRun() calls return the same Future.
        final first = engine.syncRun();
        await transport.pushStarted!.future;
        final second = engine.syncRun();
        transport.pushGate!.complete();

        final results = await Future.wait([first, second]);
        expect(identical(results[0], results[1]), isTrue);
        expect(transport.pushBatches.length, 1);
        expect(transport.pulledKinds, ['wallets', 'card']);
        expect(results[0].push.pushed, 1);

        // 2. Active multi-kind push-only run meets a push+pull syncRun():
        // shares the push (1 push total) and follows with pull.
        transport
          ..pushBatches.clear()
          ..pulls.clear()
          ..pushStarted = Completer<void>()
          ..pushGate = Completer<void>();
        await db.enqueue(
          UpsertOp.create(
            kind: 'wallets',
            id: 'w2',
            payloadJson: const {'id': 'w2', 'name': 'w2'},
          ),
        );
        final pushOnly = engine.syncRun(
          pushKinds: const {'wallets', 'card'},
          pullKinds: const {},
        );
        await transport.pushStarted!.future;
        final pushAndPull = engine.syncRun();
        transport.pushGate!.complete();

        final both = await pushAndPull;
        await pushOnly;
        expect(transport.pushBatches.length, 1);
        expect(both.push.pushed, 1);
        expect(transport.pulledKinds, ['wallets', 'card']);
      },
    );

    test(
      'incremental multi-kind pull respects FK parent-before-child order, and '
      'single-kind child pull is deferred when its FK parent is blocked',
      () async {
        await _recreateScopedWithParentFk(db);
        await markFullResyncFresh();

        transport.pullData['parents'] = [
          {
            'id': 'u1',
            'name': 'Alice',
            'updated_at': '2026-01-01T00:00:00.000Z',
          },
        ];
        transport.pullData['children'] = [
          {
            'user_id': 'u1',
            'id': 'c1',
            'name': 'Child',
            'updated_at': '2026-01-01T00:00:00.000Z',
          },
        ];

        final engine = SyncEngine<TestDatabase>(
          db: db,
          transport: transport,
          // Register child BEFORE parent intentionally.
          tables: [_scopedTable(db, 'children'), _itemsTable(db, 'parents')],
          outboxOnlyKinds: const {'parent_deltas'},
          config: const SyncConfig(
            batchMultiKindSync: true,
            skipInvalidPulledRows: false,
            pullBlockedByOutboxKinds: {
              'parents': {'parent_deltas'},
            },
          ),
        );
        addTearDown(engine.dispose);

        // Single-kind child pull while parent_deltas is queued must be skipped
        // so children never violate FK constraints against a blocked parent.
        await db.enqueue(
          UpsertOp.create(
            kind: 'parent_deltas',
            id: 'u1~op1',
            payloadJson: const {'delta': 1},
          ),
        );
        final blockedChild = await engine.syncRun(
          pushKinds: const {},
          pullKinds: const {'children'},
        );
        expect(blockedChild.kindsPulled, isEmpty);
        expect(transport.pulledKinds, isEmpty);

        // Clear blocker and run multi-kind sync: parents pulls before children.
        final res = await engine.syncRun();
        expect(transport.pulledKinds, ['parents', 'children']);
        expect(res.pull.pulled, 2);
        expect(res.pull.errors, 0);
      },
    );

    test('permanently stuck blocker op (tryCount >= maxOutboxTryCount) does not starve snapshot pull', () async {
      await markFullResyncFresh();
      transport.pullData['parents'] = [
        {
          'id': 'u1',
          'name': 'ServerAuthoritative',
          'updated_at': '2026-01-01T00:00:00.000Z',
        },
      ];

      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: transport,
        tables: [_itemsTable(db, 'parents')],
        outboxOnlyKinds: const {'parent_deltas'},
        config: const SyncConfig(
          batchMultiKindSync: true,
          maxOutboxTryCount: 2,
          pullBlockedByOutboxKinds: {
            'parents': {'parent_deltas'},
          },
        ),
      );
      addTearDown(engine.dispose);

      await db.enqueue(
        UpsertOp.create(
          kind: 'parent_deltas',
          id: 'u1~stuck1',
          payloadJson: const {'delta': 1},
        ),
      );
      // Active (tryCount == 0 < 2) blocker still defers snapshot pull.
      final blocked = await engine.syncRun(
        pushKinds: const {},
        pullKinds: const {'parents'},
      );
      expect(blocked.kindsPulled, isEmpty);

      // Once the blocker op reaches maxOutboxTryCount (parked as stuck),
      // snapshot pull is unblocked so the client can reconcile from server.
      await db.customStatement(
        'UPDATE sync_outbox SET try_count = 2 WHERE kind = ?',
        ['parent_deltas'],
      );
      final unblocked = await engine.syncRun(
        pushKinds: const {},
        pullKinds: const {'parents'},
      );
      expect(unblocked.kindsPulled, {'parents'});
      expect(unblocked.pull.pulled, 1);
    });
  });
}
