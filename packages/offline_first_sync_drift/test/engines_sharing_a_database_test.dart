import 'dart:async';

import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart' hide isNotNull, isNull;

import 'fixtures/test_database.dart';

/// Records every push and answers each op as the test says (success by
/// default).
class _Transport implements TransportAdapter {
  _Transport(this.name);

  /// Which engine this is the transport of, for the failure messages.
  final String name;

  final List<Op> pushed = [];
  final List<Op> forced = [];
  final List<(String, String)> fetched = [];

  /// A conflict for every op of these kinds, instead of a success.
  Set<String> conflictKinds = const {};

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
  Future<BatchPushResult> push(List<Op> ops) async {
    pushed.addAll(ops);
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(
            opId: op.opId,
            result: conflictKinds.contains(op.kind)
                ? PushConflict(
                    serverData: {
                      'id': op.id,
                      'name': 'server',
                      'updated_at': '2026-09-29T12:00:00.000Z',
                    },
                    serverTimestamp: DateTime.utc(2026, 9, 29, 12),
                  )
                : PushSuccess(
                    serverData: {
                      'id': op.id,
                      'name': 'server',
                      'updated_at': '2026-09-29T12:00:00.000Z',
                    },
                  ),
          ),
      ],
    );
  }

  @override
  Future<PushResult> forcePush(Op op) async {
    forced.add(op);
    return const PushSuccess();
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async {
    fetched.add((kind, id));
    return const FetchNotFound();
  }

  @override
  Future<bool> health() async => true;

  Set<String> get pushedKinds => {for (final op in pushed) op.kind};
}

SyncableTable<TestItem> _table(TestDatabase db, String kind) =>
    SyncableTable<TestItem>(
      kind: kind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );

UpsertOp _op(String kind, String id, {int n = 0}) => UpsertOp(
  opId: '$kind-$id-$n',
  kind: kind,
  id: id,
  localTimestamp: DateTime.utc(2026, 9, 29, 10, 0, n),
  payloadJson: {
    'id': id,
    'name': '$kind $id',
    'updated_at': '2026-09-29T10:00:00.000Z',
  },
  baseUpdatedAt: DateTime.utc(2026, 9, 29, 9),
);

/// Keeps the scheduled full resync out of the way of runs that are not
/// about it.
Future<void> _noResyncDue(TestDatabase db) => db.setCursor(
  CursorKinds.fullResync,
  Cursor(ts: DateTime.now().toUtc(), lastId: ''),
);

Future<List<String>> _queuedKinds(TestDatabase db) async => [
  for (final entry in await db.getOutboxEntries()) entry.kind,
];

void main() {
  late TestDatabase db;
  late _Transport sessionWire;
  late _Transport readingsWire;
  late SyncEngine<TestDatabase> session;
  late SyncEngine<TestDatabase> readings;

  SyncEngine<TestDatabase> engine(
    _Transport transport,
    String kind, {
    SyncConfig config = const SyncConfig(),
  }) {
    final built = SyncEngine(
      db: db,
      transport: transport,
      tables: [_table(db, kind)],
      config: config,
    );
    addTearDown(built.dispose);
    return built;
  }

  setUp(() async {
    db = TestDatabase();
    addTearDown(db.close);
    sessionWire = _Transport('session');
    readingsWire = _Transport('readings');
  });

  group('an engine pushes only the kinds it has tables for (QA N17)', () {
    setUp(() async {
      session = engine(sessionWire, 'todos');
      readings = engine(readingsWire, 'readings');
      await db.enqueue(_op('todos', 't1'));
      await db.enqueue(_op('readings', 'r1'));
      await db.enqueue(_op('readings', 'r2'));
    });

    test('a full resync pushes its own queue and leaves the other '
        "engine's alone", () async {
      await session.fullResync();

      expect(sessionWire.pushedKinds, {
        'todos',
      }, reason: 'the readings went out as PUT /readings/<id> (QA N17)');
      expect(await _queuedKinds(db), ['readings', 'readings']);
    });

    test('so does a sync with every kind, and a push-only one', () async {
      await _noResyncDue(db);

      await session.sync();
      await session.sync(pullKinds: const {});

      expect(sessionWire.pushedKinds, {'todos'});
      expect(await _queuedKinds(db), ['readings', 'readings']);
    });

    test('each engine sends its own queue', () async {
      await _noResyncDue(db);

      await readings.sync(pullKinds: const {});
      await session.fullResync();

      expect(readingsWire.pushedKinds, {'readings'});
      expect(readingsWire.pushed, hasLength(2));
      expect(sessionWire.pushedKinds, {'todos'});
      expect(await _queuedKinds(db), isEmpty);
    });

    test('a kind without a table, named on purpose, is a mistake', () async {
      await _noResyncDue(db);

      await expectLater(
        session.sync(pushKinds: const {'readings'}),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        session.sync(pullKinds: const {'readings'}),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        session.syncRun(pushKinds: const {'todos', 'readings'}),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        // ignore: deprecated_member_use_from_same_package
        session.sync(kinds: const {'readings'}),
        throwsA(isA<ArgumentError>()),
      );
      expect(sessionWire.pushed, isEmpty, reason: 'nothing was sent');
      expect(await _queuedKinds(db), ['todos', 'readings', 'readings']);
    });

    test('its stuck operations are its own', () async {
      await db.recordOutboxFailures({
        'todos-t1-0': 'refused',
        'readings-r1-0': 'refused',
      });
      for (var i = 1; i < const SyncConfig().maxOutboxTryCount; i++) {
        await db.incrementOutboxTryCount(['todos-t1-0', 'readings-r1-0']);
      }

      expect(
        [for (final op in await session.getStuckOperations()) op.kind],
        ['todos'],
      );
      await session.retryStuckOperations();
      expect(
        [for (final op in await readings.getStuckOperations()) op.id],
        ['r1'],
        reason: "the session's retry left the readings' budget alone",
      );

      await readings.dropStuckOperations();
      expect(sessionWire.fetched, isEmpty);
      expect(readingsWire.fetched, [('readings', 'r1')]);
      expect(await _queuedKinds(db), ['todos', 'readings']);
      await expectLater(
        session.dropStuckOperations(kinds: const {'readings'}),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('it resumes only the conflicts of its own kinds', () async {
      await _noResyncDue(db);
      sessionWire.conflictKinds = const {'todos'};
      readingsWire.conflictKinds = const {'readings'};
      final deferring = SyncEngine(
        db: db,
        transport: sessionWire,
        tables: [_table(db, 'todos')],
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (_) async => const DeferResolution(),
        ),
      );
      addTearDown(deferring.dispose);
      final deferringReadings = SyncEngine(
        db: db,
        transport: readingsWire,
        tables: [_table(db, 'readings')],
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (_) async => const DeferResolution(),
        ),
      );
      addTearDown(deferringReadings.dispose);
      await deferring.sync(pullKinds: const {});
      await deferringReadings.sync(pullKinds: const {});
      sessionWire.pushed.clear();

      final resumed = await deferring.resumeConflicts();

      expect(resumed.kindsPushed, {'todos'});
      expect(sessionWire.pushedKinds, {'todos'});
    });
  });

  group('two engines on one database each push after a write (labs round)', () {
    SyncEntityWriter<TestItem, TestDatabase> writer(String kind) =>
        db.syncWriter().forTable(_table(db, kind));

    Future<void> write(String kind, String id) => writer(kind).insertAndEnqueue(
      TestItem(id: id, updatedAt: DateTime.utc(2026, 9, 29), name: id),
    );

    const eager = SyncConfig(
      pushOnEnqueue: true,
      enqueuePushDebounce: Duration(milliseconds: 40),
    );

    test(
      'the second engine does not take the first one\'s push-after-write',
      () async {
        session = engine(sessionWire, 'todos', config: eager);
        readings = engine(readingsWire, 'readings', config: eager);
        await _noResyncDue(db);

        await write('todos', 't1');
        await write('readings', 'r1');
        await Future<void>.delayed(const Duration(milliseconds: 250));

        expect(sessionWire.pushedKinds, {
          'todos',
        }, reason: 'the session engine pushed after its write');
        expect(readingsWire.pushedKinds, {'readings'});
        expect(await _queuedKinds(db), isEmpty);
      },
    );

    test(
      "a write of the other engine's kind does not push through this one",
      () async {
        session = engine(sessionWire, 'todos', config: eager);
        await _noResyncDue(db);

        await write('readings', 'r1');
        await Future<void>.delayed(const Duration(milliseconds: 250));

        expect(sessionWire.pushed, isEmpty);
        expect(await _queuedKinds(db), ['readings']);
      },
    );

    test(
      'an engine that is disposed stops pushing, the other goes on',
      () async {
        session = engine(sessionWire, 'todos', config: eager);
        readings = engine(readingsWire, 'readings', config: eager);
        await _noResyncDue(db);

        readings.dispose();
        await write('todos', 't1');
        await write('readings', 'r1');
        await Future<void>.delayed(const Duration(milliseconds: 250));

        expect(sessionWire.pushedKinds, {'todos'});
        expect(readingsWire.pushed, isEmpty);
      },
    );
  });
}
