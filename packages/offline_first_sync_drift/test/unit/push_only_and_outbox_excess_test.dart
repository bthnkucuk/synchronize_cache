import 'dart:async';

import 'package:drift/drift.dart' show Variable;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

final class _Transport extends MockTransport {
  final List<String> pulledKinds = [];
  final List<(String, String)> fetchedRows = [];
  FutureOr<PushResult> Function(Op op)? onOp;

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    pulledKinds.add(kind);
    return const PullPage(items: []);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushCallCount++;
    pushedOps.addAll(ops);
    final handler = onOp;
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(
            opId: op.opId,
            result: handler == null ? const PushSuccess() : await handler(op),
          ),
      ],
    );
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async {
    fetchedRows.add((kind, id));
    return const FetchNotFound();
  }
}

SyncableTable<TestItem> _table(TestDatabase db, [String kind = 'test_item']) =>
    SyncableTable<TestItem>(
      kind: kind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (e) => e.toJson(),
      toInsertable: (e) => e.toInsertable(),
      getId: (e) => e.id,
      getUpdatedAt: (e) => e.updatedAt,
    );

UpsertOp _op(String kind, String id, {DateTime? ts}) => UpsertOp(
  opId: '$kind-$id',
  kind: kind,
  id: id,
  localTimestamp: ts ?? DateTime.utc(2026, 10, 1, 12),
  payloadJson: {'id': id, 'name': id},
);

Future<SyncCompleted> _nextDone(SyncEngine<TestDatabase> engine) => engine
    .events
    .where((e) => e is SyncCompleted)
    .cast<SyncCompleted>()
    .first
    .timeout(const Duration(seconds: 5));

void main() {
  late TestDatabase db;
  late _Transport transport;

  setUp(() {
    db = TestDatabase();
    transport = _Transport();
  });

  tearDown(() => db.close());

  SyncEngine<TestDatabase> makeEngine({
    List<SyncableTable<dynamic>> tables = const [],
    Set<String> outboxOnlyKinds = const {},
    SyncConfig config = const SyncConfig(pullEnabled: false),
    TransportAdapter? customTransport,
  }) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: customTransport ?? transport,
      tables: tables,
      outboxOnlyKinds: outboxOnlyKinds,
      config: config,
    );
    addTearDown(engine.dispose);
    return engine;
  }

  group('SyncConfig.pullEnabled = false', () {
    test(
      'config flag, push-only sync/syncRun, cursor untouched, guards',
      () async {
        const defaults = SyncConfig();
        final disabled = defaults.copyWith(pullEnabled: false);
        expect(defaults.pullEnabled, isTrue);
        expect(disabled.pullEnabled, isFalse);
        expect(disabled.copyWith(pageSize: 42).pullEnabled, isFalse);

        final engine = makeEngine(tables: [_table(db)]);
        expect(engine.pullEnabled, isFalse);

        await db.enqueue(_op('test_item', 'i1'));
        final stats = await engine.sync();
        expect((stats.pushed, stats.pulled), (1, 0));
        expect(transport.pulledKinds, isEmpty);
        expect(await db.getCursor(CursorKinds.fullResync), isNull);
        expect(await db.getCursor(CursorKinds.fullResyncInProgress), isNull);

        final future = DateTime.utc(2099, 1, 1);
        await db.setCursor(
          CursorKinds.fullResync,
          Cursor(ts: future, lastId: 'm'),
        );
        await db.enqueue(_op('test_item', 'i2'));
        final run = await engine.syncRun();
        expect(run.stats.pushed, 1);
        expect(run.kindsPushed, {'test_item'});
        expect(run.kindsPulled, isEmpty);
        expect((await db.getCursor(CursorKinds.fullResync))?.ts, future);

        expect((await engine.sync(pullKinds: const {})).pulled, 0);
        expect((await engine.sync(pushKinds: const {})).pushed, 0);
        await expectLater(
          engine.sync(pullKinds: const {'test_item'}),
          throwsA(
            isA<ArgumentError>().having(
              (e) => '${e.message}',
              'msg',
              contains('Cannot pull when SyncConfig.pullEnabled is false'),
            ),
          ),
        );
        await expectLater(
          engine.syncRun(pullKinds: const {'test_item'}),
          throwsArgumentError,
        );
        await expectLater(
          engine.fullResync(),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'msg',
              contains(
                'Cannot run fullResync when SyncConfig.pullEnabled is false',
              ),
            ),
          ),
        );
        await expectLater(engine.fullResyncRun(), throwsStateError);
        expect(transport.pulledKinds, isEmpty);
      },
    );

    test(
      'startAuto, pushOnEnqueue via SyncWriter, and SyncCoordinator',
      () async {
        final auto = makeEngine(outboxOnlyKinds: const {'telemetry'});
        await db.enqueue(_op('telemetry', 'a1'));
        final autoDone = _nextDone(auto);
        auto.startAuto(interval: const Duration(milliseconds: 15));
        final a = await autoDone;
        auto.dispose();
        expect(
          (a.trigger, a.stats?.pushed, a.stats?.pulled),
          (SyncTrigger.auto, 1, 0),
        );

        final enq = makeEngine(
          outboxOnlyKinds: const {'telemetry'},
          config: const SyncConfig(
            pullEnabled: false,
            pushOnEnqueue: true,
            enqueuePushDebounce: Duration(milliseconds: 10),
          ),
        );
        final enqDone = _nextDone(enq);
        final writer = db.syncWriter();
        await writer.enqueueUpsert(
          kind: 'telemetry',
          id: 'e1',
          payloadJson: const {'id': 'e1', 'event': 'tap'},
        );
        final e = await enqDone;
        enq.dispose();
        expect((e.trigger, e.stats?.pushed), (SyncTrigger.enqueue, 1));

        // SyncWriter outbox-only delete + unreadable id/text/blank-kind checks.
        await writer.enqueueDelete(kind: 'telemetry', id: 'd1');
        expect((await db.takeOutbox()).single, isA<DeleteOp>());
        await db.purgeOutboxExcess(kind: 'telemetry', keepLatest: 0);
        for (final bad in [
          () => writer.enqueueUpsert(
            kind: '  ',
            id: 'x',
            payloadJson: const {'id': 'x'},
          ),
          () => writer.enqueueUpsert(
            kind: 'telemetry',
            id: 'bad\u0000id',
            payloadJson: const {'id': 'x'},
          ),
          () => writer.enqueueUpsert(
            kind: 'telemetry',
            id: 'x',
            payloadJson: const {'id': 'x', 'msg': 'lone \uD83D'},
          ),
          () => writer.enqueueDelete(kind: 'telemetry', id: '\uFEFFbom'),
        ]) {
          await expectLater(bad(), throwsArgumentError);
        }
        expect(await db.takeOutbox(), isEmpty);

        final coordEng = makeEngine(outboxOnlyKinds: const {'telemetry'});
        final coord = SyncCoordinator(
          engine: coordEng,
          pullOnStartup: true,
          pushOnOutboxChanges: true,
          pushDebounce: const Duration(milliseconds: 15),
        );
        addTearDown(coord.dispose);
        await expectLater(coord.start(), completes);

        final coordDone = _nextDone(coordEng);
        await db.enqueue(_op('telemetry', 'c1'));
        expect((await coordDone).stats?.pushed, 1);

        expect(transport.pulledKinds, isEmpty);
        expect(await db.getCursor(CursorKinds.fullResync), isNull);
      },
    );
  });

  group('SyncEngine.outboxOnlyKinds', () {
    test('validates blank, duplicate, and table-overlapping kinds', () {
      for (final (tables, outbox) in [
        (const <SyncableTable<dynamic>>[], const {'   '}),
        (const <SyncableTable<dynamic>>[], const {'events', ' events '}),
        ([_table(db, 'events')], const {'events'}),
        ([_table(db, ' events ')], const {'events'}),
      ]) {
        expect(
          () => makeEngine(tables: tables, outboxOnlyKinds: outbox),
          throwsArgumentError,
        );
      }
    });

    test(
      'pushes minimal ack, skips full write-back, and resolves 409',
      () async {
        final engine = makeEngine(
          outboxOnlyKinds: const {'telemetry'},
          config: const SyncConfig(
            pullEnabled: false,
            conflictStrategy: ConflictStrategy.serverWins,
          ),
        );
        expect(engine.outboxOnlyKinds, {'telemetry'});
        expect(engine.kinds, {'telemetry'});
        expect(() => engine.outboxOnlyKinds.add('x'), throwsUnsupportedError);
        expect(() => engine.kinds.add('x'), throwsUnsupportedError);

        await db.enqueue(_op('telemetry', 'min-1'));
        expect((await engine.sync()).pushed, 1);
        expect(await db.takeOutbox(), isEmpty);

        transport.onOp = (op) => PushSuccess(
          serverData: {'id': op.id, 'updated_at': '2026-10-01T12:05:00.000Z'},
        );
        await db.enqueue(_op('telemetry', 'full-1'));
        final full = await engine.syncRun();
        expect((full.stats.pushed, full.hadErrors), (1, false));

        transport.onOp = (op) => PushConflict(
          serverData: {'id': op.id, 'updated_at': '2026-10-01T13:00:00.000Z'},
          serverTimestamp: DateTime.utc(2026, 10, 1, 13),
        );
        await db.enqueue(_op('telemetry', 'c-1'));
        final c = await engine.syncRun();
        expect(
          (c.stats.conflicts, c.stats.conflictsResolved, c.stats.errors),
          (1, 1, 0),
        );
        expect(await db.takeOutbox(), isEmpty);
        engine.dispose();

        // autoPreserve conflict resolution on outbox-only kind pushes merged
        // resolution without failing on null local table.
        var firstAttempt = true;
        transport.onOp = (op) {
          if (firstAttempt) {
            firstAttempt = false;
            return PushConflict(
              serverData: {
                'id': op.id,
                'updated_at': '2026-10-01T14:00:00.000Z',
                'server_tag': 's',
              },
              serverTimestamp: DateTime.utc(2026, 10, 1, 14),
            );
          }
          return PushSuccess(
            serverData: {
              'id': op.id,
              'updated_at': '2026-10-01T14:01:00.000Z',
              'server_tag': 's',
              'name': op.id,
            },
          );
        };
        final autoPreserve = makeEngine(
          outboxOnlyKinds: const {'telemetry'},
          config: const SyncConfig(
            pullEnabled: false,
            conflictStrategy: ConflictStrategy.autoPreserve,
          ),
        );
        await db.enqueue(_op('telemetry', 'c-auto'));
        final ap = await autoPreserve.syncRun();
        expect(
          (ap.stats.conflicts, ap.stats.conflictsResolved, ap.stats.errors),
          (1, 1, 0),
        );
        expect(await db.takeOutbox(), isEmpty);
      },
    );

    test('stuck ops: get, retry, and drop without fetch', () async {
      var reject = true;
      transport.onOp = (_) => reject
          ? PushError(TransportException.httpError(422))
          : const PushSuccess();

      final engine = makeEngine(
        outboxOnlyKinds: const {'telemetry'},
        config: const SyncConfig(pullEnabled: false, maxOutboxTryCount: 2),
      );
      await db.enqueue(_op('telemetry', 's1'));
      await db.enqueue(_op('telemetry', 's2'));
      await engine.sync();
      await engine.sync();
      expect((await engine.getStuckOperations()).map((o) => o.id), [
        's1',
        's2',
      ]);

      reject = false;
      await engine.retryStuckOperations(kinds: const {'telemetry'});
      expect(await engine.getStuckOperations(), isEmpty);
      expect((await engine.sync()).pushed, 2);

      reject = true;
      await db.enqueue(_op('telemetry', 'drop-1'));
      await db.enqueue(_op('telemetry', 'drop-2'));
      await engine.sync();
      await engine.sync();
      await engine.dropStuckOperations();
      expect(await db.takeOutbox(), isEmpty);
      expect(
        await db.customSelect('SELECT op_id FROM sync_outbox_meta').get(),
        isEmpty,
      );
      expect(transport.fetchedRows, isEmpty);
    });

    test('mixed engine and sibling engine isolation', () async {
      final mixed = makeEngine(
        tables: [_table(db)],
        outboxOnlyKinds: const {'telemetry'},
        config: const SyncConfig(),
      );
      expect(mixed.kinds, {'test_item', 'telemetry'});

      for (final run in [mixed.syncRun, mixed.syncRun, mixed.fullResyncRun]) {
        transport.pulledKinds.clear();
        await db.enqueue(_op('test_item', 'i'));
        await db.enqueue(_op('telemetry', 't'));
        final res = await run();
        expect(res.stats.pushed, 2);
        expect(res.kindsPushed, {'test_item', 'telemetry'});
        expect(res.kindsPulled, {'test_item'});
        expect(transport.pulledKinds, ['test_item']);
      }

      await expectLater(
        mixed.sync(pullKinds: const {'telemetry'}),
        throwsA(
          isA<ArgumentError>().having(
            (e) => '${e.message}',
            'msg',
            contains('outbox-only'),
          ),
        ),
      );
      await expectLater(
        mixed.sync(pullKinds: const {'test_item', 'telemetry'}),
        throwsArgumentError,
      );

      final other = _Transport();
      final tableOnly = makeEngine(
        tables: [_table(db)],
        config: const SyncConfig(),
        customTransport: other,
      );
      await db.enqueue(_op('test_item', 'tbl'));
      await db.enqueue(_op('telemetry', 'tel'));
      expect((await tableOnly.sync()).pushed, 1);
      expect(other.pushedOps.map((o) => o.kind), ['test_item']);
      expect((await db.takeOutbox()).map((o) => o.opId), ['telemetry-tel']);
    });
  });

  group('purgeOutboxExcess & OutboxService.purgeExcess', () {
    Future<List<String>> ids([Set<String>? kinds]) async => [
      for (final op in await db.takeOutbox(kinds: kinds)) op.opId,
    ];

    Future<List<String>> metaIds() async => [
      for (final r
          in await db
              .customSelect('SELECT op_id FROM sync_outbox_meta ORDER BY op_id')
              .get())
        r.read<String>('op_id'),
    ];

    test(
      'ring-buffer order, rowid tie-break, meta cleanup, keepLatest 0',
      () async {
        final t0 = DateTime.utc(2026, 10, 1, 10);
        for (final (k, id, sec) in [
          ('logs', 'l1', 0),
          ('other', 'o1', 1),
          ('logs', 'l2', 2),
          ('logs', 'l3', 3),
          ('other', 'o2', 4),
          ('logs', 'l4', 5),
        ]) {
          await db.enqueue(_op(k, id, ts: t0.add(Duration(seconds: sec))));
        }
        await db.recordOutboxFailures({
          for (final op in await db.takeOutbox()) op.opId: 'err',
        }, countAttempts: false);

        expect(await db.purgeOutboxExcess(kind: 'logs', keepLatest: 10), 0);
        expect(await db.purgeOutboxExcess(kind: 'logs', keepLatest: 4), 0);
        expect(await db.purgeOutboxExcess(kind: 'logs', keepLatest: 2), 2);
        expect(await ids(const {'logs'}), ['logs-l3', 'logs-l4']);
        expect(await ids(const {'other'}), ['other-o1', 'other-o2']);
        expect(await metaIds(), ['logs-l3', 'logs-l4', 'other-o1', 'other-o2']);

        for (var i = 1; i <= 4; i++) {
          await db.customInsert(
            'INSERT INTO sync_outbox (op_id, kind, entity_id, op, ts, payload, try_count) '
            "VALUES (?, 'burst', ?, 'upsert', 1790850000000, '{}', 0)",
            variables: [
              Variable.withString('b-$i'),
              Variable.withString('e-$i'),
            ],
          );
        }
        expect(await db.purgeOutboxExcess(kind: 'burst', keepLatest: 2), 2);
        expect(await ids(const {'burst'}), ['b-3', 'b-4']);

        expect(await db.purgeOutboxExcess(kind: 'logs', keepLatest: 0), 2);
        expect(await ids(const {'logs'}), isEmpty);
        expect(await ids(const {'other'}), ['other-o1', 'other-o2']);
        expect(await metaIds(), ['other-o1', 'other-o2']);
      },
    );

    test(
      'validation and watchOutboxCount notification via OutboxService',
      () async {
        final outbox = OutboxService(db);
        for (final call in [
          () => db.purgeOutboxExcess(kind: '', keepLatest: 1),
          () => db.purgeOutboxExcess(kind: '   ', keepLatest: 1),
          () => db.purgeOutboxExcess(kind: 'logs', keepLatest: -1),
          () => outbox.purgeExcess(kind: '  ', keepLatest: 1),
          () => outbox.purgeExcess(kind: 'logs', keepLatest: -5),
        ]) {
          await expectLater(call(), throwsArgumentError);
        }

        for (final id in ['1', '2', '3']) {
          await db.enqueue(_op('logs', id));
        }
        final seen3 = Completer<void>();
        final seen1 = Completer<void>();
        var last = -1;
        final sub = db.watchOutboxCount(kinds: const {'logs'}).listen((c) {
          last = c;
          if (c == 3 && !seen3.isCompleted) seen3.complete();
          if (seen3.isCompleted && c == 1 && !seen1.isCompleted) {
            seen1.complete();
          }
        });
        addTearDown(sub.cancel);

        await seen3.future.timeout(const Duration(seconds: 5));
        expect(await outbox.purgeExcess(kind: 'logs', keepLatest: 1), 2);
        await seen1.future.timeout(const Duration(seconds: 5));
        expect(last, 1);
      },
    );

    test('purgeOutboxExcess racing an in-flight failed push or conflict '
        'leaves zero orphan sync_outbox_meta rows', () async {
      final pushEntered = Completer<void>();
      final releasePush = Completer<void>();
      transport.onOp = (_) async {
        if (!pushEntered.isCompleted) pushEntered.complete();
        await releasePush.future;
        return PushError(TransportException.httpError(422));
      };

      final engine = makeEngine(outboxOnlyKinds: const {'telemetry'});
      await db.enqueue(_op('telemetry', 'evicted'));

      final syncFuture = engine.sync();
      await pushEntered.future;

      // Evict the in-flight op while the push request is mid-flight.
      expect(await db.purgeOutboxExcess(kind: 'telemetry', keepLatest: 0), 1);
      releasePush.complete();
      await syncFuture;

      // Recording conflict metadata for an evicted op must also be a no-op.
      await db.recordOutboxConflict(
        'telemetry-evicted',
        serverData: const {'id': 'evicted'},
        serverTimestamp: DateTime.utc(2026, 10, 1),
      );
      expect(await db.takeOutbox(), isEmpty);
      expect(await metaIds(), isEmpty);
    });
  });
}
