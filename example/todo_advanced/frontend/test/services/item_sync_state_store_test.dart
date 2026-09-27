// The store behind the chips reads the outbox rows of the items on screen,
// and only those.
//
// It used to watch the whole `sync_outbox` joined with its meta table and
// derive a state for every queued item on every change: memory grew with
// the outbox, and every write cost a pass over all of it. With the Search
// lab's generated rows a queue of tens of thousands is ordinary, while a
// screen shows a dozen cards.
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show OpType, SyncOutboxCompanion;
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/services/item_sync_state.dart';
import 'package:todo_advanced_frontend/services/item_sync_state_store.dart';

/// Every SELECT the database answered, with the number of rows it returned.
final class _SelectProbe extends QueryInterceptor {
  final List<({String sql, List<Object?> args, int rows})> selects = [];

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(executor, statement, args);
    selects.add((sql: statement, args: args, rows: rows.length));
    return rows;
  }

  /// The selects that read the outbox — the store's, since nothing else
  /// runs in these tests.
  Iterable<({String sql, List<Object?> args, int rows})> get outboxReads =>
      selects.where((select) => select.sql.contains('sync_outbox'));
}

void main() {
  late _SelectProbe probe;
  late AppDatabase db;
  late ItemSyncStateStore store;

  setUp(() {
    probe = _SelectProbe();
    db = AppDatabase(NativeDatabase.memory().interceptWith(probe));
    store = ItemSyncStateStore(db: db, maxTryCount: 5);
  });

  tearDown(() async {
    store.dispose();
    await db.close();
  });

  /// Queues [count] creates, `todo-0` … `todo-<count - 1>`, in one batch.
  Future<void> queueCreates(int count) => db.batch(
    (batch) => batch.insertAll(db.syncOutbox, [
      for (var i = 0; i < count; i++)
        SyncOutboxCompanion.insert(
          opId: 'op-$i',
          kind: 'todos',
          entityId: 'todo-$i',
          op: OpType.upsert,
          ts: 1700000000000 + i,
          payload: const Value('{}'),
        ),
    ]),
  );

  /// Waits until the store reports [expected] for the item.
  Future<void> expectStatus(ItemKey key, ItemSyncStatus expected) async {
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (store.stateFor(key.$1, key.$2).status != expected) {
      if (DateTime.now().isAfter(deadline)) {
        fail(
          '$key stayed "${store.stateFor(key.$1, key.$2).status.name}", '
          'expected "${expected.name}"',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('a 10,000-row outbox costs the store one indexed read of the items '
      'on screen', () async {
    await queueCreates(10000);
    for (final id in ['todo-7', 'todo-4200', 'todo-9999']) {
      store.track(('todos', id));
    }

    probe.selects.clear();
    store.start();
    await expectStatus(('todos', 'todo-9999'), ItemSyncStatus.onlyOnThisDevice);

    final reads = probe.outboxReads.toList();
    expect(reads, isNotEmpty);
    // Three rows came back, not ten thousand: memory is bounded by what the
    // screen shows, whatever the size of the queue.
    expect(reads.map((read) => read.rows), everyElement(3));
    expect(store.states.keys.toSet(), {
      ('todos', 'todo-7'),
      ('todos', 'todo-4200'),
      ('todos', 'todo-9999'),
    });

    // And SQLite finds them through the (kind, entity_id) index instead of
    // walking the queue, so the cost of a read does not grow with it either.
    final plan = await db
        .customSelect(
          'EXPLAIN QUERY PLAN ${reads.last.sql}',
          variables: [for (final arg in reads.last.args) Variable<Object>(arg)],
        )
        .get();
    final steps = [for (final row in plan) row.read<String>('detail')];
    expect(
      steps.where((step) => step.contains('SCAN sync_outbox')),
      isEmpty,
      reason: 'plan: $steps',
    );
    expect(
      steps.any((step) => step.contains('idx_sync_outbox_kind_entity')),
      isTrue,
      reason: 'plan: $steps',
    );
  });

  test('an item nobody looks at is not read, and reports nothing', () async {
    await queueCreates(2);
    store
      ..track(('todos', 'todo-0'))
      ..start();

    await expectStatus(('todos', 'todo-0'), ItemSyncStatus.onlyOnThisDevice);

    expect(store.states.keys.toSet(), {('todos', 'todo-0')});
    expect(store.stateFor('todos', 'todo-1'), ItemSyncState.synced);
    expect(
      probe.outboxReads.expand((read) => read.args),
      isNot(contains('todo-1')),
    );
  });

  test(
    'an item that scrolls into view is answered without a restart',
    () async {
      await queueCreates(3);
      store
        ..track(('todos', 'todo-0'))
        ..start();
      await expectStatus(('todos', 'todo-0'), ItemSyncStatus.onlyOnThisDevice);

      store.track(('todos', 'todo-2'));

      await expectStatus(('todos', 'todo-2'), ItemSyncStatus.onlyOnThisDevice);
    },
  );

  test('an item that leaves the screen is no longer read', () async {
    await queueCreates(2);
    final untrack = store.track(('todos', 'todo-0'));
    store
      ..track(('todos', 'todo-1'))
      ..start();
    await expectStatus(('todos', 'todo-0'), ItemSyncStatus.onlyOnThisDevice);

    untrack();
    probe.selects.clear();
    // Any write to the outbox makes the store read again.
    await db.customStatement('UPDATE sync_outbox SET try_count = 1');

    await expectStatus(('todos', 'todo-1'), ItemSyncStatus.onlyOnThisDevice);
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (probe.outboxReads.isEmpty && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(probe.outboxReads, isNotEmpty);
    expect(
      probe.outboxReads.expand((read) => read.args),
      isNot(contains('todo-0')),
    );
  });

  test('two cards of the same item share one registration', () async {
    await queueCreates(1);
    final first = store.track(('todos', 'todo-0'));
    final second = store.track(('todos', 'todo-0'));

    first();
    expect(store.trackedKeys, {('todos', 'todo-0')});

    second();
    expect(store.trackedKeys, isEmpty);
  });

  test('tracking before start reads nothing — a widget test builds the '
      'chips without a live query', () async {
    await queueCreates(1);
    probe.selects.clear();

    store.track(('todos', 'todo-0'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(probe.outboxReads, isEmpty);
  });
}
