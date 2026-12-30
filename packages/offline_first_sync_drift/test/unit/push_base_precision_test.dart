// An operation enqueued before the outbox stored microseconds carries a base
// cut to milliseconds; the push restores the lost digits from the local row
// when that still holds the same version (server_version_chain_test.dart
// shows why that matters). It used to read the row with one SELECT per
// operation: a hundred round trips for a batch of a hundred. These tests pin
// down that it is one SELECT per kind (and per 500 ids), that operations
// which need nothing are not read at all, and that the rule is the same.
import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift/src/internal/base_precision.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _kind = 'test_item';

/// A kind whose table is keyed on `(user_id, id)`.
const _scopedKind = 'scoped_item';

/// A version as the outbox of an older release stored it: cut to
/// milliseconds.
final _cut = DateTime.utc(2026, 5, 1, 12, 0, 0, 123);

DateTime? _baseOf(Op op) => switch (op) {
  UpsertOp(:final baseUpdatedAt) => baseUpdatedAt,
  DeleteOp(:final baseUpdatedAt) => baseUpdatedAt,
};

UpsertOp _edit(String id, {String kind = _kind, DateTime? base}) => UpsertOp(
  opId: 'op-$kind-$id',
  kind: kind,
  id: id,
  localTimestamp: DateTime.utc(2026, 5, 2),
  payloadJson: {'user_id': 'u1', 'id': id, 'name': 'edit'},
  baseUpdatedAt: base,
);

/// Records the SELECTs that reach the database.
class _Selects extends QueryInterceptor {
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
}

/// Accepts every operation, without a body, and keeps what it was sent.
class _Server implements TransportAdapter {
  final List<Op> pushed = [];

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushed.addAll(ops);
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(opId: op.opId, result: const PushSuccess()),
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
  }) async => const PullPage(items: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

void main() {
  late _Selects selects;
  late TestDatabase db;
  late StreamController<SyncEvent> events;
  late _Server server;

  setUp(() {
    selects = _Selects();
    db = TestDatabase(NativeDatabase.memory().interceptWith(selects));
    events = StreamController<SyncEvent>.broadcast();
    server = _Server();
  });

  tearDown(() async {
    await db.close();
    await events.close();
  });

  /// Pushes everything queued, in one batch, and returns the SELECTs that
  /// read rows of the synced tables meanwhile.
  Future<List<(String, List<Object?>)>> pushAndRecordReads() async {
    final tables = <String, SyncableTable<dynamic>>{
      _kind: SyncableTable<TestItem>(
        kind: _kind,
        table: db.testItems,
        fromJson: TestItem.fromJson,
        toJson: (e) => e.toJson(),
        toInsertable: (e) => e.toInsertable(),
        getId: (e) => e.id,
        getUpdatedAt: (e) => e.updatedAt,
      ),
      _scopedKind: SyncableTable<ScopedItem>(
        kind: _scopedKind,
        table: db.scopedItems,
        fromJson: ScopedItem.fromJson,
        toJson: (e) => e.toJson(),
        toInsertable: (e) => e.toInsertable(),
        getId: (e) => e.id,
        getUpdatedAt: (e) => e.updatedAt,
      ),
    };
    const config = SyncConfig(pageSize: 1000);
    selects.statements.clear();

    await PushService(
      db: db,
      outbox: OutboxService(db),
      transport: server,
      conflictService: ConflictService<TestDatabase>(
        db: db,
        transport: server,
        tables: tables,
        config: config,
        tableConflictConfigs: const {},
        events: events,
      ),
      tables: tables,
      config: config,
      events: events,
    ).pushAll();

    return [
      for (final statement in selects.statements)
        if (statement.$1.contains('FROM "test_items"') ||
            statement.$1.contains('FROM "scoped_items"'))
          statement,
    ];
  }

  test('a batch of 100 operations over two kinds reads their rows with two '
      'SELECTs, not 100', () async {
    for (var i = 0; i < 50; i++) {
      await db.enqueue(_edit('a$i', base: _cut));
      await db.enqueue(_edit('b$i', kind: _scopedKind, base: _cut));
    }

    final reads = await pushAndRecordReads();

    expect(server.pushed, hasLength(100));
    expect(reads, hasLength(2));
  });

  test('operations whose base kept its digits, has none, or is of a kind '
      'without a table read no row', () async {
    await db.enqueue(
      _edit('precise', base: _cut.add(const Duration(microseconds: 1))),
    );
    await db.enqueue(_edit('created'));
    await db.enqueue(_edit('unregistered', kind: 'other_kind', base: _cut));

    final reads = await pushAndRecordReads();

    // The kind without a table is not this push's at all (QA N17): another
    // engine on the database sends it.
    expect(server.pushed, hasLength(2));
    expect(reads, isEmpty);
    expect([for (final op in await db.takeOutbox()) op.kind], ['other_kind']);
  });

  test('600 operations of one kind are read in two SELECTs of at most 500 '
      'ids', () async {
    await db.batch((b) {
      b.insertAll(db.syncOutbox, [
        for (var i = 0; i < 600; i++)
          SyncOutboxCompanion.insert(
            opId: 'op-$i',
            kind: _kind,
            entityId: 'e-$i',
            op: OpType.upsert,
            ts: _cut.millisecondsSinceEpoch + i,
            payload: Value('{"id": "e-$i", "name": "edit"}'),
            baseUpdatedAt: Value(_cut.microsecondsSinceEpoch),
          ),
      ]);
    });

    final reads = await pushAndRecordReads();

    expect(server.pushed, hasLength(600));
    expect([for (final (_, args) in reads) args.length], [500, 100]);
  });

  test('each base is restored exactly when it was before', () async {
    Future<void> localRow(String id, DateTime updatedAt) => db
        .into(db.testItems)
        .insert(
          TestItemsCompanion.insert(
            id: id,
            name: 'synced',
            updatedAt: updatedAt,
          ),
        );
    final precise = _cut.add(const Duration(microseconds: 456));
    // The row still holds the version the base was cut from.
    await localRow('unchanged', precise);
    await db.enqueue(_edit('unchanged', base: _cut));
    // The row moved on to another millisecond: its version is not the base.
    await localRow('moved on', precise.add(const Duration(milliseconds: 3)));
    await db.enqueue(_edit('moved on', base: _cut));
    // Nothing to recover from.
    await db.enqueue(_edit('absent', base: _cut));
    // Nothing lost: the base stays what the app said, whatever the row holds.
    await localRow('precise', _cut.add(const Duration(microseconds: 999)));
    await db.enqueue(_edit('precise', base: precise));
    // Deletes carry a base too.
    await localRow('deleted', precise);
    await db.enqueue(
      DeleteOp(
        opId: 'op-delete',
        kind: _kind,
        id: 'deleted',
        localTimestamp: DateTime.utc(2026, 5, 2),
        baseUpdatedAt: _cut,
      ),
    );

    await pushAndRecordReads();

    expect(
      {for (final op in server.pushed) op.id: _baseOf(op)},
      {
        'unchanged': precise,
        'moved on': _cut,
        'absent': _cut,
        'precise': precise,
        'deleted': precise,
      },
    );
  });

  test('withPreciseBases over 200 rows schedules O(1) microtasks', () async {
    const rowCount = 200;
    final precise = _cut.add(const Duration(microseconds: 456));
    await db.batch((b) {
      b.insertAll(db.testItems, [
        for (var i = 0; i < rowCount; i++)
          TestItemsCompanion.insert(
            id: 'item-$i',
            name: 'Item $i',
            updatedAt: precise,
          ),
      ]);
    });

    final tableConfig = SyncableTable<TestItem>(
      kind: _kind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );
    final recovery = BasePrecisionRecovery(db, {_kind: tableConfig});
    final ops = [
      for (var i = 0; i < rowCount; i++)
        UpsertOp(
          opId: 'op-$i',
          kind: _kind,
          id: 'item-$i',
          localTimestamp: _cut,
          payloadJson: {'id': 'item-$i', 'name': 'Item $i'},
          baseUpdatedAt: _cut,
        ),
    ];

    // Warm DB connection so first-open setup microtasks are excluded.
    await db.getSyncOwner();

    var microtasks = 0;
    final recovered = await runZoned(
      () => recovery.withPreciseBases(ops),
      zoneSpecification: ZoneSpecification(
        scheduleMicrotask: (self, parent, zone, f) {
          microtasks++;
          parent.scheduleMicrotask(zone, f);
        },
      ),
    );

    expect(recovered, hasLength(rowCount));
    expect((recovered.first as UpsertOp).baseUpdatedAt, precise);
    expect(microtasks, lessThanOrEqualTo(25));
  });

  test(
    'withPreciseBases returns synchronously with 0 microtasks on no-op path',
    () async {
      final tableConfig = SyncableTable<TestItem>(
        kind: _kind,
        table: db.testItems,
        fromJson: TestItem.fromJson,
        toJson: (item) => item.toJson(),
        toInsertable: (item) => item.toInsertable(),
        getId: (item) => item.id,
        getUpdatedAt: (item) => item.updatedAt,
      );
      final recovery = BasePrecisionRecovery(db, {_kind: tableConfig});
      final ops = [
        for (var i = 0; i < 50; i++)
          UpsertOp(
            opId: 'create-$i',
            kind: _kind,
            id: 'item-$i',
            localTimestamp: DateTime.utc(2026, 1, 1),
            payloadJson: {'id': 'item-$i', 'name': 'Item $i'},
          ),
      ];

      var microtasks = 0;
      final FutureOr<List<Op>> result = runZoned(
        () => recovery.withPreciseBases(ops),
        zoneSpecification: ZoneSpecification(
          scheduleMicrotask: (self, parent, zone, f) {
            microtasks++;
            parent.scheduleMicrotask(zone, f);
          },
        ),
      );
      final resolved = result is Future<List<Op>> ? await result : result;

      expect(resolved, same(ops));
      expect(microtasks, 0);
    },
  );
}
