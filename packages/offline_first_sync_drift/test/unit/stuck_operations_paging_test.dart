// `getStuckOperations`, `retryStuckOperations` and `dropStuckOperations` only
// ever saw the oldest 100 stuck operations: with 250 of them the list was
// short, a retry reset 100 and a drop settled 100 — without a word. These
// tests pin down that all three handle every stuck operation:
//  * the list is complete unless the app asks for a page (`limit`);
//  * a retry is one UPDATE, whatever the count, and loads no row;
//  * a drop walks the stuck rows a page at a time, asks the server about each
//    of them exactly once, and ends when the server cannot be asked.
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

/// Three kinds on one table: dropping an operation only needs somewhere to
/// write its row back to (or remove it from).
const _kinds = ['kind_a', 'kind_b', 'kind_c'];

/// `SyncConfig.maxOutboxTryCount` by default: an op with this many attempts
/// is stuck.
const _budget = 5;

final _t0 = DateTime.utc(2026, 5, 1).millisecondsSinceEpoch;

/// Stuck entity `n`: the kinds take turns, so every page mixes them.
String _kindOf(int n) => _kinds[n % _kinds.length];

String _idOf(int n) => 'e-${n.toString().padLeft(3, '0')}';

/// Queues the stuck entities `from` … `from + count - 1`, [opsPerEntity] ops
/// each. Each round queues one op of every entity, so the ops of an entity
/// lie far apart in the queue; within a round the lower number is older.
Future<void> _seedStuck(
  TestDatabase db, {
  int from = 0,
  required int count,
  int opsPerEntity = 1,
}) => db.batch(
  (b) => b.insertAll(db.syncOutbox, [
    for (var round = 0; round < opsPerEntity; round++)
      for (var n = from; n < from + count; n++)
        SyncOutboxCompanion.insert(
          opId: 'op-${_idOf(n)}-$round',
          kind: _kindOf(n),
          entityId: _idOf(n),
          op: OpType.upsert,
          ts: _t0 + round * 1000 + n,
          payload: Value(jsonEncode({'id': _idOf(n), 'name': 'edit $round'})),
          tryCount: const Value(_budget),
        ),
  ]),
);

/// Records every statement that reaches the database.
class _Recorder extends QueryInterceptor {
  final List<(String, List<Object?>)> statements = [];

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    statements.add((statement, args));
    return super.runSelect(executor, statement, args);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    statements.add((statement, args));
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    statements.add((statement, args));
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    statements.add((statement, args));
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    statements.add((statement, args));
    return super.runCustom(executor, statement, args);
  }
}

/// A server that does not have any of the rows (dropping their operations
/// removes them), and cannot be reached for the ones [unreachable] names.
class _Server implements TransportAdapter {
  /// How often each `(kind, id)` was fetched.
  final Map<(String, String), int> fetches = {};

  bool Function(String kind, String id) unreachable = (_, _) => false;

  int get _fetchCalls => fetches.values.fold(0, (sum, n) => sum + n);

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async {
    fetches.update((kind, id), (n) => n + 1, ifAbsent: () => 1);
    // A drop that asks about the same rows again and again would never end
    // on its own. Past this many calls every row is answered, so that such a
    // loop ends and the per-row counts show what went wrong.
    if (_fetchCalls > 1000) return const FetchNotFound();
    return unreachable(kind, id)
        ? const FetchError(NetworkException('no connection'))
        : const FetchNotFound();
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async =>
      const BatchPushResult(results: []);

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
  Future<bool> health() async => true;
}

Future<List<String>> _planOf(
  GeneratedDatabase db,
  String statement,
  List<Object?> args,
) async {
  final rows = await db
      .customSelect(
        'EXPLAIN QUERY PLAN $statement',
        variables: [for (final arg in args) Variable<Object>(arg!)],
      )
      .get();
  return [for (final row in rows) row.read<String>('detail')];
}

void main() {
  late _Recorder recorder;
  late TestDatabase db;
  late _Server server;
  late SyncEngine<TestDatabase> engine;

  setUp(() {
    recorder = _Recorder();
    db = TestDatabase(NativeDatabase.memory().interceptWith(recorder));
    server = _Server();
    engine = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [
        for (final kind in _kinds)
          SyncableTable<TestItem>(
            kind: kind,
            table: db.testItems,
            fromJson: TestItem.fromJson,
            toJson: (e) => e.toJson(),
            toInsertable: (e) => e.toInsertable(),
            getId: (e) => e.id,
          ),
      ],
    );
  });

  tearDown(() async {
    engine.dispose();
    await db.close();
  });

  Future<Map<String, int>> tryCounts() async => {
    for (final row in await db.select(db.syncOutbox).get())
      row.opId: row.tryCount,
  };

  group('getStuckOperations', () {
    test('returns every stuck operation, oldest first', () async {
      await _seedStuck(db, count: 250);

      final stuck = await engine.getStuckOperations();

      expect(stuck.map((op) => op.id), [
        for (var n = 0; n < 250; n++) _idOf(n),
      ]);
    });

    test('with a limit, returns the oldest ones', () async {
      await _seedStuck(db, count: 250);

      final stuck = await engine.getStuckOperations(limit: 100);

      expect(stuck.map((op) => op.id), [
        for (var n = 0; n < 100; n++) _idOf(n),
      ]);
    });

    test('returns every stuck operation of the kinds asked for', () async {
      await _seedStuck(db, count: 250);

      final stuck = await engine.getStuckOperations(
        kinds: {'kind_a', 'kind_c'},
      );

      expect(stuck.map((op) => op.id), [
        for (var n = 0; n < 250; n++)
          if (_kindOf(n) != 'kind_b') _idOf(n),
      ]);
    });
  });

  group('retryStuckOperations', () {
    test('gives every stuck operation a new budget', () async {
      await _seedStuck(db, count: 250);

      await engine.retryStuckOperations();

      expect(await engine.getStuckOperations(), isEmpty);
      expect((await tryCounts()).values.toSet(), {0});
    });

    test('is one UPDATE that reads no row, whatever the count', () async {
      var next = 0;
      for (final count in [3, 250]) {
        await _seedStuck(db, from: next, count: count);
        next += count;
        recorder.statements.clear();

        await engine.retryStuckOperations();

        expect(
          [for (final (statement, _) in recorder.statements) statement],
          [startsWith('UPDATE sync_outbox SET try_count = 0 ')],
          reason: 'retrying $count stuck operations',
        );
      }
      expect(await engine.getStuckOperations(), isEmpty);
    });

    test('changes nothing but the attempt count of stuck operations', () async {
      await _seedStuck(db, count: 2);
      // An op that failed twice is not stuck; its count stays what it is.
      await db
          .into(db.syncOutbox)
          .insert(
            SyncOutboxCompanion.insert(
              opId: 'live',
              kind: 'kind_a',
              entityId: 'x',
              op: OpType.upsert,
              ts: _t0 + 5000,
              tryCount: const Value(2),
            ),
          );
      await db.outbox.recordFailures({
        'op-e-000-0': 'rejected',
      }, countAttempts: false);

      await engine.retryStuckOperations();

      expect(await tryCounts(), {'op-e-000-0': 0, 'op-e-001-0': 0, 'live': 2});
      expect(
        (await db.outbox.getEntries())
            .singleWhere((e) => e.opId == 'op-e-000-0')
            .lastError,
        'rejected',
      );
    });

    test('resets only the kinds asked for', () async {
      await _seedStuck(db, count: 250);

      await engine.retryStuckOperations(kinds: {'kind_b'});

      final stuck = await engine.getStuckOperations();
      expect(stuck.map((op) => op.id), [
        for (var n = 0; n < 250; n++)
          if (_kindOf(n) != 'kind_b') _idOf(n),
      ]);
    });
  });

  group('resetStuckOutbox', () {
    test('refuses a threshold that would reset every operation', () async {
      await expectLater(
        () => db.outbox.resetStuck(minTryCount: 0),
        throwsArgumentError,
      );
    });

    test('returns how many it reset; an empty kinds set resets none', () async {
      await _seedStuck(db, count: 10);

      expect(await db.outbox.resetStuck(minTryCount: _budget, kinds: {}), 0);
      expect(
        await db.outbox.resetStuck(minTryCount: _budget, kinds: {'kind_a'}),
        4,
      );
      expect(await db.outbox.resetStuck(minTryCount: _budget), 6);
    });
  });

  group('dropStuckOperations', () {
    test('settles every stuck row, fetching each one once', () async {
      await _seedStuck(db, count: 250, opsPerEntity: 2);

      await engine.dropStuckOperations();

      expect(await engine.getStuckOperations(), isEmpty);
      expect(server.fetches.keys, {
        for (var n = 0; n < 250; n++) (_kindOf(n), _idOf(n)),
      });
      expect(server.fetches.values, everyElement(1));
    });

    test('goes past rows the server cannot be asked about, reports them, '
        'and ends', () async {
      await _seedStuck(db, count: 250, opsPerEntity: 2);
      // Spread over every page, the last row of each full page among them:
      // that row is where the next page starts.
      final unreachable = {for (var n = 0; n < 150; n++) _idOf(n)};
      server.unreachable = (_, id) => unreachable.contains(id);
      final errors = <SyncErrorEvent>[];
      final sub = engine.events
          .where((e) => e is SyncErrorEvent)
          .cast<SyncErrorEvent>()
          .listen(errors.add);
      addTearDown(sub.cancel);

      await engine.dropStuckOperations();
      await pumpEventQueue();

      // They keep their operations, stuck; the other 100 are settled.
      final stuck = await engine.getStuckOperations();
      expect({for (final op in stuck) op.id}, unreachable);
      expect(server.fetches, hasLength(250));
      expect(
        server.fetches.values,
        everyElement(1),
        reason: 'no row is asked about twice',
      );
      expect(errors, hasLength(150));
      expect(errors.map((e) => e.error), everyElement(isA<NetworkException>()));
    });

    test('settles only the kinds asked for', () async {
      await _seedStuck(db, count: 250);

      await engine.dropStuckOperations(kinds: {'kind_b', 'kind_c'});

      expect(server.fetches.keys, {
        for (var n = 0; n < 250; n++)
          if (_kindOf(n) != 'kind_a') (_kindOf(n), _idOf(n)),
      });
      expect(
        {for (final op in await engine.getStuckOperations()) op.kind},
        {'kind_a'},
      );
    });

    test('reads the stuck rows a page at a time along (kind, entity_id), '
        'without sorting the queue', () async {
      await _seedStuck(db, count: 250);
      recorder.statements.clear();

      await engine.dropStuckOperations();

      final pages = [
        for (final statement in recorder.statements)
          if (statement.$1.contains('GROUP BY')) statement,
      ];
      expect(pages, hasLength(greaterThan(1)));
      for (final (statement, args) in pages) {
        final plan = await _planOf(db, statement, args);
        final reason = '$statement\n  plan: $plan';
        expect(
          plan.where((step) => step.contains('TEMP B-TREE')),
          isEmpty,
          reason: reason,
        );
        expect(
          plan.join('\n'),
          contains('idx_sync_outbox_kind_entity'),
          reason: reason,
        );
      }
    });
  });
}
