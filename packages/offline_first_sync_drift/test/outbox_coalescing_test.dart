// Edits of one row that are still waiting for a push are one operation: the
// writer folds a new edit into the latest queued upsert of the same row, as
// long as no push has taken it. Toggling a todo twice used to queue two
// operations and send two requests.
import 'dart:async';

import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

const _kind = 'test_item';
const _cardKind = 'card';

DateTime? _baseOf(Op op) => switch (op) {
  UpsertOp(:final baseUpdatedAt) => baseUpdatedAt,
  DeleteOp(:final baseUpdatedAt) => baseUpdatedAt,
};

String? _nameOf(Op op) => (op as UpsertOp).payloadJson['name'] as String?;

/// A server with exact-match optimistic concurrency that can hold a push
/// open ([gate]) and fail every op ([failWith]).
class _Server implements TransportAdapter {
  final Map<String, Map<String, Object?>> rows = {};

  /// Every op a (non-forced) push carried, in order.
  final List<Op> received = [];

  /// How many ops each push carried.
  final List<int> batchSizes = [];

  int conflicts = 0;

  /// When set, a push waits for it before it answers.
  Completer<void>? gate;

  /// Completed as soon as a push has the ops in hand.
  Completer<void>? entered;

  /// When set, every op is answered with this error.
  Object? failWith;

  /// Ids whose push fails with a server error.
  final Set<String> failingIds = {};

  /// Rows the next pull of a kind hands out.
  final Map<String, List<Map<String, Object?>>> nextPull = {};

  DateTime _clock = DateTime.utc(2026, 5, 1, 12, 0, 0, 0, 111);

  DateTime versionOf(String id) =>
      DateTime.parse(rows[id]!['updated_at']! as String);

  String _tick() {
    _clock = _clock.add(const Duration(seconds: 1, microseconds: 7));
    return _clock.toIso8601String();
  }

  PushResult _apply(Op op) {
    received.add(op);
    if (failWith case final Object error) return PushError(error);
    if (failingIds.contains(op.id)) {
      return PushError(TransportException.httpError(500));
    }
    final current = rows[op.id];
    final base = _baseOf(op);
    if (current != null && base != null && versionOf(op.id) != base) {
      conflicts++;
      return PushConflict(
        serverData: current,
        serverTimestamp: versionOf(op.id),
      );
    }
    if (op is! UpsertOp) {
      rows.remove(op.id);
      return const PushSuccess();
    }
    final row = {...op.payloadJson, 'updated_at': _tick()};
    rows[op.id] = row;
    return PushSuccess(serverData: row);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    batchSizes.add(ops.length);
    entered?.complete();
    entered = null;
    final wait = gate;
    if (wait != null) await wait.future;
    return BatchPushResult(
      results: [
        for (final op in ops) OpPushResult(opId: op.opId, result: _apply(op)),
      ],
    );
  }

  @override
  Future<PushResult> forcePush(Op op) async {
    final row = {...(op as UpsertOp).payloadJson, 'updated_at': _tick()};
    rows[op.id] = row;
    return PushSuccess(serverData: row);
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => PullPage(items: nextPull.remove(kind) ?? const []);

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

void main() {
  late TestDatabase db;
  late _Server server;
  late SyncableTable<TestItem> table;
  late SyncableTable<Card> cardTable;
  late SyncEntityWriter<TestItem, TestDatabase> writer;
  late SyncEntityWriter<Card, TestDatabase> cardWriter;
  late int opIds;

  setUp(() {
    db = TestDatabase();
    server = _Server();
    opIds = 0;
    table = SyncableTable<TestItem>(
      kind: _kind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );
    cardTable = SyncableTable<Card>(
      kind: _cardKind,
      table: db.cards,
      fromJson: Card.fromJson,
      toJson: (card) => card.toJson(),
      toInsertable: (card) => card.toInsertable(),
      getId: (card) => card.id,
      getUpdatedAt: (card) => card.updatedAt,
    );
    final syncWriter = SyncWriter<TestDatabase>(
      db,
      opIdFactory: () => 'op-${++opIds}',
    );
    writer = syncWriter.forTable(table);
    cardWriter = syncWriter.forTable(cardTable);
  });

  tearDown(() => db.close());

  SyncEngine<TestDatabase> engine({SyncConfig config = const SyncConfig()}) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [table, cardTable],
      config: config,
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Future<TestItem> local(String id) async => (await (db.select(
    db.testItems,
  )..where((t) => t.id.equals(id))).get()).single;

  Future<Card> localCard(String id) async =>
      (await (db.select(db.cards)..where((t) => t.id.equals(id))).get()).single;

  /// Creates a row and pushes it, so that it carries the server's version.
  Future<TestItem> createSynced(SyncEngine<TestDatabase> e, String id) async {
    await writer.insertAndEnqueue(
      TestItem(id: id, name: 'created', updatedAt: DateTime.now().toUtc()),
    );
    await e.sync(pullKinds: const {});
    return local(id);
  }

  /// An edit the way an app makes one: the whole row written, `updatedAt`
  /// stamped with "now", the version it was made on as the base.
  Future<void> edit(String id, String name) async {
    final before = await local(id);
    await writer.replaceAndEnqueue(
      TestItem(id: id, name: name, updatedAt: DateTime.now().toUtc()),
      baseUpdatedAt: before.updatedAt,
      changedFields: const {'name'},
    );
  }

  Future<void> editCard(String id, {String? title, String? body}) async {
    final before = await localCard(id);
    await cardWriter.replaceAndEnqueue(
      Card(
        id: id,
        title: title ?? before.title,
        body: body ?? before.body,
        updatedAt: DateTime.now().toUtc(),
      ),
      baseUpdatedAt: before.updatedAt,
      changedFields: {if (title != null) 'title', if (body != null) 'body'},
    );
  }

  test('three edits of one row are one operation: the last payload, every '
      'changed field, and the first edit\'s id, place and base', () async {
    final e = engine();
    await cardWriter.insertAndEnqueue(
      Card(
        id: 'c',
        title: 'created',
        body: 'created',
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    await e.sync(pullKinds: const {});
    final synced = await localCard('c');
    final firstOpId = 'op-${opIds + 1}';

    await editCard('c', title: 'title 1');
    final queuedFirst = (await db.takeOutbox()).single;
    await editCard('c', body: 'body 1');
    await editCard('c', title: 'title 2');

    final op = (await db.takeOutbox()).single as UpsertOp;
    expect(op.opId, firstOpId);
    expect(op.payloadJson['title'], 'title 2');
    expect(op.payloadJson['body'], 'body 1');
    expect(op.changedFields, {'title', 'body'});
    expect(
      op.baseUpdatedAt,
      synced.updatedAt,
      reason: 'conflict detection stays on the version the first edit saw',
    );
    expect(op.localTimestamp, queuedFirst.localTimestamp);

    final stats = await e.sync(pullKinds: const {});
    expect(stats.pushed, 1);
    expect(server.conflicts, 0);
    expect(server.rows['c']!['title'], 'title 2');
    expect(server.rows['c']!['body'], 'body 1');
  });

  test('an edit of a row whose creation is still queued is part of the '
      'creation', () async {
    final e = engine();
    await writer.insertAndEnqueue(
      TestItem(id: 'a', name: 'created', updatedAt: DateTime.now().toUtc()),
    );
    await edit('a', 'renamed');

    final op = (await db.takeOutbox()).single as UpsertOp;
    expect(op.isNewRecord, isTrue, reason: 'still a creation');
    expect(op.payloadJson['name'], 'renamed');

    await e.sync(pullKinds: const {});
    expect(server.received, hasLength(1));
    expect(server.rows['a']!['name'], 'renamed');
  });

  test('folding a replaceAndEnqueueDiff soft-delete into an untaken create '
      'preserves deleted_at and updated_at', () async {
    final t0 = DateTime.utc(2026, 5, 1, 10);
    final created = Card(
      id: 'c1',
      updatedAt: t0,
      title: 'Draft',
      body: 'Initial',
    );
    await cardWriter.insertAndEnqueue(created, localTimestamp: t0);

    final t1 = DateTime.utc(2026, 5, 1, 10, 5);
    final softDeleted = Card(
      id: 'c1',
      updatedAt: t1,
      deletedAt: t1,
      title: 'Cancelled draft',
      body: 'Initial',
    );
    await cardWriter.replaceAndEnqueueDiff(
      before: created,
      after: softDeleted,
      baseUpdatedAt: t0,
      localTimestamp: t1,
    );

    final op = (await db.takeOutbox()).single as UpsertOp;
    expect(op.payloadJson['title'], 'Cancelled draft');
    expect(op.payloadJson['deleted_at'], t1.toIso8601String());
    expect(op.payloadJson['updated_at'], t1.toIso8601String());
  });

  test('an edit while the row\'s operation is being pushed is a second '
      'operation, re-based once the first is through', () async {
    final e = engine();
    await createSynced(e, 'a');
    server.received.clear();
    await edit('a', 'first');

    server
      ..gate = Completer<void>()
      ..entered = Completer<void>();
    final entered = server.entered!.future;
    final run = e.sync(pullKinds: const {});
    await entered;

    // The push has "first" in hand: nothing may change it any more.
    await edit('a', 'second');
    await edit('a', 'third');
    final queued = await db.takeOutbox();
    expect(queued.map(_nameOf), ['first', 'third']);

    server.gate!.complete();
    await run;

    expect(server.received.map(_nameOf), ['first', 'third']);
    expect(server.conflicts, 0, reason: 're-based onto the first push');
    expect(server.rows['a']!['name'], 'third');
    expect(await db.takeOutbox(), isEmpty);
  });

  test('an edit folded in after the push of an earlier one keeps the queued '
      'edit\'s field', () async {
    // The row used to be written back from the server when the first push
    // was through — without the title edit still queued behind it — and the
    // body edit made after that read the row without the title: folded in as
    // a whole row, it would have undone the edit it was folded into. The
    // push no longer writes over a row with an edit waiting; the fold keeps
    // the queued edit's fields all the same, for a row written over by
    // anything else.
    final e = engine();
    for (final id in ['c', 'd']) {
      await cardWriter.insertAndEnqueue(
        Card(
          id: id,
          title: 'created',
          body: 'created',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
    }
    await e.sync(pullKinds: const {});
    await editCard('c', body: 'body 1');
    await editCard('d', title: 'd title');
    // `d` fails, which ends the run after the first batch: the title edit of
    // `c` stays queued behind the written-back row.
    server
      ..failingIds.add('d')
      ..gate = Completer<void>()
      ..entered = Completer<void>();
    final entered = server.entered!.future;
    final run = e.sync(pullKinds: const {});
    await entered;
    await editCard('c', title: 'my title');
    server
      ..gate!.complete()
      ..gate = null;
    await run;
    expect(
      (await localCard('c')).title,
      'my title',
      reason: 'not written back while the title edit waits',
    );

    await editCard('c', body: 'body 2');
    final queued = (await db.takeOutbox()).where((op) => op.id == 'c');
    expect(queued, hasLength(1), reason: 'folded into the queued title edit');

    server.failingIds.clear();
    await e.sync(pullKinds: const {});
    expect(server.rows['c']!['title'], 'my title');
    expect(server.rows['c']!['body'], 'body 2');
    expect(server.conflicts, 0);
  });

  test('an edit folded in after a pull brought the server row keeps the '
      'queued edit\'s field', () async {
    final e = engine();
    await cardWriter.insertAndEnqueue(
      Card(
        id: 'c',
        title: 'created',
        body: 'created',
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    await e.sync(pullKinds: const {});
    await db.setCursor(
      CursorKinds.fullResync,
      Cursor(ts: DateTime.now().toUtc(), lastId: ''),
    );
    await editCard('c', title: 'my title');

    // Another device changes the body. The pull used to store the server's
    // row over the local one, title edit and all; a row with an edit waiting
    // keeps this device's version now.
    server.rows['c'] = {
      ...server.rows['c']!,
      'body': 'their body',
      'updated_at': DateTime.utc(2026, 5, 2).toIso8601String(),
    };
    server.nextPull[_cardKind] = [server.rows['c']!];
    await e.sync(pushKinds: const {}, pullKinds: {_cardKind});
    expect((await localCard('c')).title, 'my title', reason: 'not pulled over');

    await editCard('c', body: 'my body');
    final op = (await db.takeOutbox()).single as UpsertOp;
    expect(op.payloadJson['title'], 'my title');
    expect(op.payloadJson['body'], 'my body');
    expect(op.changedFields, {'title', 'body'});

    await e.sync(pullKinds: const {});
    expect(server.conflicts, 1, reason: 'based on the version before theirs');
    expect(server.rows['c']!['title'], 'my title');
    expect(server.rows['c']!['body'], 'my body');
  });

  test('toggle and toggle back is one operation carrying the base value, and '
      'it is sent', () async {
    final e = engine();
    await createSynced(e, 'a');
    server.received.clear();

    await edit('a', 'toggled');
    await edit('a', 'created');

    final op = (await db.takeOutbox()).single as UpsertOp;
    expect(op.payloadJson['name'], 'created');

    final stats = await e.sync(pullKinds: const {});
    expect(
      stats.pushed,
      1,
      reason: 'the server may have moved since; it is told all the same',
    );
    expect(server.received.map(_nameOf), ['created']);
  });

  test('the pending count counts rows with changes, not edits', () async {
    final e = engine();
    await createSynced(e, 'a');
    await createSynced(e, 'b');
    final counts = <int>[];
    final sub = e.watchPendingPushCount().listen(counts.add);
    addTearDown(sub.cancel);

    await edit('a', 'one');
    await edit('a', 'two');
    await edit('a', 'three');
    await edit('b', 'one');
    await pumpEventQueue();

    expect(counts.last, 2);
  });

  test('a fold keeps the operation where it was in the queue', () async {
    final e = engine();
    await createSynced(e, 'a');
    await createSynced(e, 'b');

    await edit('a', 'a-1');
    await edit('b', 'b-1');
    await edit('a', 'a-2');

    final ops = await db.takeOutbox();
    expect(ops.map((op) => (op.id, _nameOf(op))), [('a', 'a-2'), ('b', 'b-1')]);
  });

  test('deletes are never merged, and nothing is merged across one', () async {
    await writer.insertAndEnqueue(
      TestItem(id: 'a', name: 'created', updatedAt: DateTime.now().toUtc()),
    );
    await writer.writeAndEnqueueDelete(localWrite: () async {}, id: 'a');
    await writer.insertAndEnqueue(
      TestItem(id: 'b', name: 'b', updatedAt: DateTime.now().toUtc()),
    );
    // Created again after the delete: a new operation after it, and edits
    // of the new row fold into that one.
    await db.customStatement("DELETE FROM test_items WHERE id = 'a'");
    await writer.insertAndEnqueue(
      TestItem(id: 'a', name: 'again', updatedAt: DateTime.now().toUtc()),
    );
    await edit('a', 'again, edited');

    final ops = await db.takeOutbox();
    expect(
      [
        for (final op in ops)
          (
            op.id,
            op is DeleteOp ? 'delete' : (op as UpsertOp).payloadJson['name'],
          ),
      ],
      [('a', 'created'), ('a', 'delete'), ('b', 'b'), ('a', 'again, edited')],
    );
  });

  test('an operation whose push failed is not changed: its retry is the '
      'same request', () async {
    final e = engine();
    await createSynced(e, 'a');
    server.received.clear();
    await edit('a', 'one');

    server.failWith = const NetworkException('connection reset');
    await e.sync(pullKinds: const {});
    await edit('a', 'two');

    final ops = await db.takeOutbox();
    expect(ops.map(_nameOf), ['one', 'two']);

    server.failWith = null;
    await e.sync(pullKinds: const {});
    expect(server.rows['a']!['name'], 'two');
    expect(server.conflicts, 0);
  });

  test('an operation a push took is not changed, even when that push never '
      'finished', () async {
    // The app was closed while the request was out: the server may have
    // applied it. Folding an edit into it would send the edit under the key
    // of a request the server already answered.
    await writer.insertAndEnqueue(
      TestItem(id: 'a', name: 'created', updatedAt: DateTime.now().toUtc()),
    );
    final taken = (await db.takeOutbox()).single;
    await db.markOutboxTaken([taken.opId]);

    await edit('a', 'renamed');

    expect((await db.takeOutbox()).map(_nameOf), ['created', 'renamed']);
  });

  test('enqueueCoalescing names the operation that holds the change', () async {
    final first = UpsertOp.create(
      kind: _kind,
      id: 'a',
      opId: 'first',
      payloadJson: const {'id': 'a', 'name': 'one'},
      changedFields: const {'name'},
    );
    final second = UpsertOp.create(
      kind: _kind,
      id: 'a',
      opId: 'second',
      payloadJson: const {'id': 'a', 'name': 'two'},
      changedFields: const {'name'},
    );

    expect(await db.enqueueCoalescing(first), 'first');
    expect(await db.enqueueCoalescing(second), 'first');
    expect((await db.takeOutbox()).map(_nameOf), ['two']);
  });

  test('marking an operation as taken keeps its last error', () async {
    await db.enqueueCoalescing(
      UpsertOp.create(
        kind: _kind,
        id: 'a',
        opId: 'first',
        payloadJson: const {'id': 'a', 'name': 'one'},
      ),
    );
    await db.recordOutboxFailures({'first': 'boom'}, countAttempts: false);
    await db.markOutboxTaken(['first'], at: DateTime.utc(2026, 5, 3));

    final meta = await db.select(db.syncOutboxMeta).getSingle();
    expect(meta.lastError, 'boom');
    expect(meta.lastTriedAt, DateTime.utc(2026, 5, 3).millisecondsSinceEpoch);
  });

  test('purging operations removes their metadata too', () async {
    for (final (opId, id) in [('old', 'a'), ('new', 'b')]) {
      await db.enqueueCoalescing(
        UpsertOp.create(
          kind: _kind,
          id: id,
          opId: opId,
          payloadJson: {'id': id, 'name': opId},
          localTimestamp: opId == 'old'
              ? DateTime.utc(2026, 5, 1)
              : DateTime.utc(2026, 5, 3),
        ),
      );
    }

    await db.purgeOutboxOlderThan(DateTime.utc(2026, 5, 2));

    final meta = await db.select(db.syncOutboxMeta).get();
    expect(meta.map((m) => m.opId), ['new']);
  });

  test('without the metadata table nothing is folded, and nothing '
      'fails', () async {
    await db.customStatement('DROP TABLE sync_outbox_meta');
    for (final (opId, name) in [('first', 'one'), ('second', 'two')]) {
      await db.enqueueCoalescing(
        UpsertOp.create(
          kind: _kind,
          id: 'a',
          opId: opId,
          payloadJson: {'id': 'a', 'name': name},
          changedFields: const {'name'},
        ),
      );
    }
    await db.markOutboxTaken(['first']);

    expect((await db.takeOutbox()).map(_nameOf), ['one', 'two']);
  });

  test('a plain enqueue queues every operation as it always did', () async {
    final first = UpsertOp.create(
      kind: _kind,
      id: 'a',
      opId: 'first',
      payloadJson: const {'id': 'a', 'name': 'one'},
    );
    final second = UpsertOp.create(
      kind: _kind,
      id: 'a',
      opId: 'second',
      payloadJson: const {'id': 'a', 'name': 'two'},
    );

    await db.enqueue(first);
    await db.enqueue(second);

    expect((await db.takeOutbox()).map((op) => op.opId), ['first', 'second']);
  });

  test('a writer made with coalesce: false queues every edit', () async {
    final e = engine();
    await createSynced(e, 'a');
    final plain = SyncWriter<TestDatabase>(db, coalesce: false).forTable(table);

    for (final name in ['one', 'two', 'three']) {
      final before = await local('a');
      await plain.replaceAndEnqueue(
        TestItem(id: 'a', name: name, updatedAt: DateTime.now().toUtc()),
        baseUpdatedAt: before.updatedAt,
        changedFields: const {'name'},
      );
    }

    expect((await db.takeOutbox()).map(_nameOf), ['one', 'two', 'three']);
  });

  test('pushOnEnqueue: a burst of edits of one row is one request after the '
      'debounce', () async {
    final e = engine(
      config: const SyncConfig(
        pushOnEnqueue: true,
        enqueuePushDebounce: Duration(milliseconds: 80),
      ),
    );
    await createSynced(e, 'a');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    server
      ..received.clear()
      ..batchSizes.clear();

    await edit('a', 'one');
    await edit('a', 'two');
    await edit('a', 'three');
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(server.batchSizes, [1]);
    expect(server.received.map(_nameOf), ['three']);
  });
}
