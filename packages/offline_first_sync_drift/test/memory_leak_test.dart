import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:leak_tracker/leak_tracker.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

const _kind = 'test_item';
const _noResyncConfig = SyncConfig(fullResyncInterval: Duration(days: 365));
const _pushConfig = SyncConfig(
  pushOnEnqueue: true,
  enqueuePushDebounce: Duration(milliseconds: 20),
  enqueuePushMaxWait: Duration(milliseconds: 50),
  backoffMin: Duration(seconds: 30),
  backoffMax: Duration(minutes: 1),
);
const _fastRetryConfig = SyncConfig(
  pushOnEnqueue: true,
  enqueuePushDebounce: Duration(milliseconds: 20),
  backoffMin: Duration(milliseconds: 30),
  backoffMax: Duration(milliseconds: 100),
);

Future<void> _gcAndExpect(List<(WeakReference<Object>, String)> targets) async {
  await forceGC(
    fullGcCycles: defaultNumberOfGcCycles,
    timeout: const Duration(seconds: 10),
  );
  for (final (ref, label) in targets) {
    String? retainingPath;
    if (ref.target != null) {
      try {
        retainingPath = await formattedRetainingPath(ref);
      } on Object {
        // VM service unavailable without `--enable-vmservice`.
      }
    }
    expect(
      ref.target,
      isNull,
      reason: retainingPath ?? '$label was not GC-collected.',
    );
  }
}

TestDatabase _openDb() {
  final db = TestDatabase();
  addTearDown(db.close);
  return db;
}

SyncableTable<TestItem> _testItemTable(TestDatabase db) =>
    SyncableTable<TestItem>(
      kind: _kind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );

SyncEngine<TestDatabase> _createEngine(
  TestDatabase db,
  TransportAdapter transport, {
  SyncConfig config = const SyncConfig(),
  List<SyncableTable<dynamic>>? tables,
  String? owner,
}) => SyncEngine<TestDatabase>(
  db: db,
  transport: transport,
  tables: tables ?? [_testItemTable(db)],
  config: config,
  owner: owner,
);

SyncCoordinator _createCoordinator(
  SyncEngine<TestDatabase> engine, {
  bool pullOnStartup = false,
}) => SyncCoordinator(
  engine: engine,
  pullOnStartup: pullOnStartup,
  autoInterval: const Duration(minutes: 1),
  pushOnOutboxChanges: true,
  pushDebounce: const Duration(seconds: 5),
);

UpsertOp _upsertOp(String id) =>
    UpsertOp.create(kind: _kind, id: id, payloadJson: {'id': id, 'name': id});

Future<void> _seedResync(TestDatabase db) => db.setCursor(
  CursorKinds.fullResync,
  Cursor(ts: DateTime.now().toUtc(), lastId: ''),
);

void _tick(
  FakeAsync async, [
  Duration duration = const Duration(milliseconds: 50),
]) => async
  ..flushMicrotasks()
  ..elapse(duration)
  ..flushMicrotasks();

void _withFakeDb(void Function(FakeAsync async, TestDatabase db) body) =>
    fakeAsync((async) {
      final db = TestDatabase();
      try {
        body(async, db);
      } finally {
        unawaited(db.close());
        _tick(async, Duration.zero);
      }
    });

final class _ControllableTransport extends MockTransport {
  _ControllableTransport({this.started, this.gate, this.onPush});

  final List<Object> failures = [];
  final Completer<void>? started;
  final Completer<void>? gate;
  final void Function()? onPush;

  Future<void> _pause() async {
    if (started != null && !started!.isCompleted) started!.complete();
    if (gate != null) await gate!.future;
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
    pullCallCount++;
    await _pause();
    return const PullPage(items: []);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushCallCount++;
    onPush?.call();
    await _pause();
    final error = failures.isEmpty ? null : failures.removeAt(0);
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(
            opId: op.opId,
            result: error == null ? const PushSuccess() : PushError(error),
          ),
      ],
    );
  }
}

/// Listener receiver whose GC collection proves stream unsubscription.
final class _SubscriberToken {
  final Completer<void> received = Completer<void>();

  void onData(Object? _) {
    if (!received.isCompleted) received.complete();
  }
}

// Scope-isolated helpers: return only WeakReference(s) before forceGC() runs.

Future<WeakReference<Object>> _exerciseEngine(
  TestDatabase db,
  void Function() onPostDisposePush,
) async {
  var disposed = false;
  final transport = _ControllableTransport(
    onPush: () {
      if (disposed) onPostDisposePush();
    },
  )..failures.add(const NetworkException('offline'));
  final engine = _createEngine(db, transport, config: _pushConfig);

  var eventsDone = false;
  final retryScheduled = Completer<void>();
  final eventsSub = engine.events.listen(
    (_) {},
    onDone: () => eventsDone = true,
  );
  final watchSub = engine.watchOutboxEntries().listen((entries) {
    if (entries.any((entry) => entry.nextAttemptAt != null) &&
        !retryScheduled.isCompleted) {
      retryScheduled.complete();
    }
  });
  try {
    engine.startAuto(interval: const Duration(minutes: 5));
    await engine.fullResync();
    await engine.sync();

    final writer = db.syncWriter().forTable(_testItemTable(db));
    await writer.insertAndEnqueue(
      TestItem(id: 'r1', updatedAt: DateTime.utc(2026, 1, 1), name: 'r1'),
    );
    await retryScheduled.future.timeout(const Duration(seconds: 5));
    expect((await engine.getOutboxEntries()).single.nextAttemptAt, isNotNull);

    // Leave active debounce + maxWait timers right when dispose() runs.
    await writer.insertAndEnqueue(
      TestItem(id: 'd1', updatedAt: DateTime.utc(2026, 1, 2), name: 'd1'),
    );
    return WeakReference<Object>(engine);
  } finally {
    await watchSub.cancel();
    disposed = true;
    engine.dispose();
    await pumpEventQueue();
    expect(eventsDone, isTrue);
    await eventsSub.cancel();
  }
}

Future<WeakReference<Object>> _disposeMidFlight(
  TestDatabase db, {
  required bool isPull,
  required bool fail,
}) async {
  final (started, gate) = (Completer<void>(), Completer<void>());
  final transport = _ControllableTransport(started: started, gate: gate);
  final engine = _createEngine(db, transport, config: _fastRetryConfig);
  try {
    await _seedResync(db);
    if (!isPull) await db.enqueue(_upsertOp('mid-$fail'));
    Object? caught;
    final run = isPull
        ? engine.sync(pushKinds: const {})
        : engine.sync(pullKinds: const {});
    final done = run.then<void>(
      (_) {},
      onError: (Object error) {
        caught = error;
      },
    );
    await started.future;
    engine.dispose();
    if (fail) {
      gate.completeError(const NetworkException('cut'));
    } else {
      gate.complete();
    }
    await done;
    await pumpEventQueue();
    expect(caught, fail ? isA<SyncException>() : isNull);
    expect(isPull ? transport.pullCallCount : transport.pushCallCount, 1);
    return WeakReference<Object>(engine);
  } finally {
    if (!engine.isDisposed) engine.dispose();
  }
}

Future<WeakReference<Object>> _exerciseCoordinator(
  SyncEngine<TestDatabase> engine,
  TestDatabase db, {
  Completer<void>? started,
  Completer<void>? gate,
}) async {
  final coordinator = _createCoordinator(
    engine,
    pullOnStartup: started != null,
  );
  try {
    final startFuture = coordinator.start();
    if (started != null && gate != null) {
      await started.future;
      coordinator.dispose();
      gate.complete();
      await startFuture;
    } else {
      await startFuture;
      await db.enqueue(_upsertOp('coord-1'));
      await pumpEventQueue();
    }
    return WeakReference<Object>(coordinator);
  } finally {
    coordinator.dispose();
  }
}

Future<(WeakReference<Object>, WeakReference<Object>)> _subscribeAndCancelOnce(
  SyncEngine<TestDatabase> engine,
  TestDatabase db,
  int index,
) async {
  final entriesToken = _SubscriberToken();
  final countToken = _SubscriberToken();
  final entriesSub = engine.watchOutboxEntries().listen(entriesToken.onData);
  final countSub = engine.watchPendingPushCount().listen(countToken.onData);
  try {
    await Future.wait([
      entriesToken.received.future,
      countToken.received.future,
    ]);
    if (index.isEven) {
      await db.enqueue(_upsertOp('churn-$index'));
      await pumpEventQueue();
    }
    return (
      WeakReference<Object>(entriesToken),
      WeakReference<Object>(countToken),
    );
  } finally {
    await entriesSub.cancel();
    await countSub.cancel();
  }
}

Future<WeakReference<Object>> _runBatchEngine(
  TestDatabase db,
  int index,
  void Function() onPostDisposePush,
) async {
  var disposed = false;
  final engine = _createEngine(
    db,
    _ControllableTransport(
      onPush: () {
        if (disposed) onPostDisposePush();
      },
    ),
    config: _pushConfig,
  );
  final eventsSub = engine.events.listen((_) {});
  try {
    await db.enqueue(_upsertOp('batch-$index'));
    await engine.sync(pullKinds: const {});
    return WeakReference<Object>(engine);
  } finally {
    disposed = true;
    engine.dispose();
    await eventsSub.cancel();
  }
}

Future<List<(WeakReference<Object>, String)>> _exerciseRootDb() async {
  final db = TestDatabase();
  final engine = _createEngine(db, MockTransport(), config: _pushConfig);
  final entriesSub = engine.watchOutboxEntries().listen((_) {});
  final countSub = engine.watchPendingPushCount().listen((_) {});
  try {
    await db
        .syncWriter()
        .forTable(_testItemTable(db))
        .insertAndEnqueue(
          TestItem(id: 'root', updatedAt: DateTime.utc(2026), name: 'root'),
        );
    await engine.sync();
    return [
      (WeakReference<Object>(engine), 'SyncEngine'),
      (WeakReference<Object>(db), 'TestDatabase'),
    ];
  } finally {
    await entriesSub.cancel();
    await countSub.cancel();
    engine.dispose();
    await db.close();
  }
}

void main() {
  group('SyncEngine GC & churn', () {
    test('disposed SyncEngine is GC-collected while db stays open', () async {
      final db = _openDb();
      var postDisposePushes = 0;
      final ref = await _exerciseEngine(db, () => postDisposePushes++);
      db.notifyOutboxCommitted(_kind);
      await pumpEventQueue();
      expect(postDisposePushes, 0);
      await _gcAndExpect([(ref, 'SyncEngine')]);
    });

    test('mid-flight dispose during push/pull (value & error)', () async {
      final db = _openDb();
      await _gcAndExpect([
        (await _disposeMidFlight(db, isPull: false, fail: false), 'push val'),
        (await _disposeMidFlight(db, isPull: false, fail: true), 'push err'),
        (await _disposeMidFlight(db, isPull: true, fail: false), 'pull val'),
        (await _disposeMidFlight(db, isPull: true, fail: true), 'pull err'),
      ]);
    });

    test('15-engine churn on shared db releases all engines', () async {
      final db = _openDb();
      await _seedResync(db);
      var postDisposePushes = 0;
      final refs = [
        for (var i = 0; i < 15; i++)
          (
            await _runBatchEngine(db, i, () => postDisposePushes++),
            'Engine #$i',
          ),
      ];
      db.notifyOutboxCommitted(_kind);
      await pumpEventQueue();
      expect(postDisposePushes, 0);
      await _gcAndExpect(refs);
    });

    test('20x outbox stream churn releases all 40 subscribers', () async {
      final db = _openDb();
      final transport = _ControllableTransport()
        ..failures.add(const NetworkException('offline'));
      final engine = _createEngine(db, transport, config: _pushConfig);
      addTearDown(engine.dispose);
      await _seedResync(db);

      final refs = <(WeakReference<Object>, String)>[];
      for (var i = 0; i < 20; i++) {
        final (entriesRef, countRef) = await _subscribeAndCancelOnce(
          engine,
          db,
          i,
        );
        refs
          ..add((entriesRef, 'entries #$i'))
          ..add((countRef, 'count #$i'));
      }
      await engine.sync(pullKinds: const {});
      await db.enqueue(_upsertOp('after-churn'));
      await pumpEventQueue();
      await _gcAndExpect(refs);
    });
  });

  group('SyncCoordinator GC & disposal', () {
    test('disposed SyncCoordinator is GC-collected', () async {
      final db = _openDb();
      final engine = _createEngine(
        db,
        _ControllableTransport(),
        config: _noResyncConfig,
      );
      addTearDown(engine.dispose);
      await _seedResync(db);

      final ref = await _exerciseCoordinator(engine, db);
      await _gcAndExpect([(ref, 'SyncCoordinator')]);
    });

    // Regression guard: disposing SyncCoordinator while pullOnStartup is
    // in-flight must neither attach a Drift outbox subscription (which would
    // retain the coordinator) nor arm a periodic auto-sync timer.
    test('mid-flight dispose during pullOnStartup leaks no sub', () async {
      final db = _openDb();
      final (started, gate) = (Completer<void>(), Completer<void>());
      final engine = _createEngine(
        db,
        _ControllableTransport(started: started, gate: gate),
        config: _noResyncConfig,
      );
      addTearDown(engine.dispose);
      await _seedResync(db);
      final ref = await _exerciseCoordinator(
        engine,
        db,
        started: started,
        gate: gate,
      );
      await _gcAndExpect([(ref, 'SyncCoordinator (mid-flight pullOnStartup)')]);
    });
  });

  group('fakeAsync zero-timer & logical leak guards', () {
    test('zero pending timers after SyncEngine.dispose()', () {
      _withFakeDb((async, db) {
        final transport = _ControllableTransport()
          ..failures.add(const NetworkException('offline'));
        final engine = _createEngine(
          db,
          transport,
          config: const SyncConfig(
            pushOnEnqueue: true,
            enqueuePushDebounce: Duration(seconds: 5),
            enqueuePushMaxWait: Duration(seconds: 15),
            backoffMin: Duration(seconds: 10),
          ),
        )..startAuto(interval: const Duration(minutes: 1));
        try {
          unawaited(
            db
                .enqueue(_upsertOp('f1'))
                .then((_) => engine.sync(pullKinds: const {})),
          );
          _tick(async);
          db.notifyOutboxCommitted(_kind);
          async.flushMicrotasks();
          expect(async.pendingTimers.length, greaterThanOrEqualTo(4));

          final before = (transport.pushCallCount, transport.pullCallCount);
          engine.dispose();
          async.flushMicrotasks();
          expect(async.pendingTimers, isEmpty);
          _tick(async, const Duration(days: 30));
          expect((transport.pushCallCount, transport.pullCallCount), before);
        } finally {
          if (!engine.isDisposed) engine.dispose();
        }
      });

      // Deterministic proof that a mid-flight failing push after dispose
      // schedules zero zombie retry timers.
      _withFakeDb((async, db) {
        final (started, gate) = (Completer<void>(), Completer<void>());
        final transport = _ControllableTransport(started: started, gate: gate);
        final engine = _createEngine(db, transport, config: _fastRetryConfig);
        try {
          unawaited(
            _seedResync(db)
                .then((_) => db.enqueue(_upsertOp('mid-err')))
                .then((_) => engine.sync(pullKinds: const {}))
                .catchError((Object _) => const SyncStats()),
          );
          _tick(async);
          expect(started.isCompleted, isTrue);

          engine.dispose();
          gate.completeError(const NetworkException('offline'));
          _tick(async, const Duration(days: 1));
          expect(async.pendingTimers, isEmpty);
          expect(transport.pushCallCount, 1);
        } finally {
          if (!engine.isDisposed) engine.dispose();
        }
      });
    });

    test('zero pending timers after SyncCoordinator.dispose()', () {
      _withFakeDb((async, db) {
        final transport = _ControllableTransport();
        final engine = _createEngine(db, transport, config: _noResyncConfig);
        final coordinator = _createCoordinator(engine);
        try {
          unawaited(
            _seedResync(db)
                .then((_) => coordinator.start())
                .then((_) => db.enqueue(_upsertOp('c1'))),
          );
          _tick(async);
          expect(async.pendingTimers.length, greaterThanOrEqualTo(2));

          coordinator.dispose();
          // Drain Drift's Duration.zero StreamQueryStore eviction timer only.
          _tick(async, Duration.zero);
          expect(async.pendingTimers, isEmpty);
          _tick(async, const Duration(days: 30));
          expect((transport.pushCallCount, transport.pullCallCount), (0, 0));
        } finally {
          coordinator.dispose();
          engine.dispose();
        }
      });
    });

    // Regression guard: resuming after pullOnStartup on a disposed coordinator
    // must not arm `_engine.startAuto(...)` or leave any pending timers.
    test('mid-flight SyncCoordinator.dispose() leaves zero timers', () {
      _withFakeDb((async, db) {
        final (started, gate) = (Completer<void>(), Completer<void>());
        final engine = _createEngine(
          db,
          _ControllableTransport(started: started, gate: gate),
          config: _noResyncConfig,
        );
        final coordinator = _createCoordinator(engine, pullOnStartup: true);
        try {
          unawaited(_seedResync(db).then((_) => coordinator.start()));
          _tick(async);
          expect(started.isCompleted, isTrue);
          coordinator.dispose();
          gate.complete();
          _tick(async, Duration.zero);
          expect(async.pendingTimers, isEmpty, reason: 'No zombie auto timer.');
        } finally {
          engine.dispose();
        }
      });
    });

    test('30x fail-and-recover retry cycles leave zero timers', () {
      _withFakeDb((async, db) {
        final transport = _ControllableTransport();
        final engine = _createEngine(db, transport, config: _fastRetryConfig);
        try {
          unawaited(_seedResync(db));
          async.flushMicrotasks();
          for (var i = 0; i < 30; i++) {
            transport.failures.add(const NetworkException('offline'));
            unawaited(
              db
                  .enqueue(_upsertOp('cycle-$i'))
                  .then((_) => engine.sync(pullKinds: const {})),
            );
            _tick(async, const Duration(milliseconds: 100));
          }
          expect(async.pendingTimers, isEmpty);
          expect(transport.pushCallCount, 60);
        } finally {
          engine.dispose();
        }
      });
    });

    test('failed SyncEngine ctor attaches zero outbox listeners', () {
      _withFakeDb((async, db) {
        var pushes = 0;
        final transport = _ControllableTransport(onPush: () => pushes++);
        expect(
          () => _createEngine(db, transport, config: _pushConfig, owner: ''),
          throwsArgumentError,
        );
        expect(
          () => _createEngine(
            db,
            transport,
            config: _pushConfig,
            tables: [_testItemTable(db), _testItemTable(db)],
          ),
          throwsArgumentError,
        );
        db.notifyOutboxCommitted(_kind);
        _tick(async, const Duration(minutes: 1));
        expect(async.pendingTimers, isEmpty);
        expect(pushes, 0);
      });
    });
  });

  test('closing root TestDatabase releases engine & db to GC', () async {
    await _gcAndExpect(await _exerciseRootDb());
  });
}
