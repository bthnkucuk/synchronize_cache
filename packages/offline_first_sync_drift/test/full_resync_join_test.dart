// A request that meets a full resync under way joins it (QA WK-3: a wake
// must not start a second pull beside the resync's pages). The resync pushes
// everything and pulls every kind — but what it has already done when the
// request arrives it does not do again for it: a write queued after the
// resync pushed, a wake for a kind whose pull the resync has begun. Joined
// and dropped, the write waited for the next sync, and the change the wake
// announced for the next change of that kind.
import 'dart:async';

import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';
import 'fixtures/versioned_server.dart';

const _items = 'test_item';
const _cards = 'card';

/// One server per kind; a pull of [gated] waits for [gate].
class _TwoKinds implements TransportAdapter {
  final items = VersionedServer();
  final cards = VersionedServer();
  final List<String> pulls = [];
  String? gated;
  Completer<void>? gate;

  VersionedServer of(String kind) => kind == _cards ? cards : items;

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    pulls.add(kind);
    final wait = gate;
    if (kind == gated && wait != null) await wait.future;
    return of(kind).pull(
      kind: kind,
      updatedSince: updatedSince,
      pageSize: pageSize,
      pageToken: pageToken,
      afterId: afterId,
      includeDeleted: includeDeleted,
    );
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: [
      for (final op in ops) ...(await of(op.kind).push([op])).results,
    ],
  );

  @override
  Future<PushResult> forcePush(Op op) => of(op.kind).forcePush(op);

  @override
  Future<FetchResult> fetch({required String kind, required String id}) =>
      of(kind).fetch(kind: kind, id: id);

  @override
  Future<bool> health() async => true;
}

void main() {
  late TestDatabase db;
  late _TwoKinds server;

  setUp(() {
    db = TestDatabase();
    server = _TwoKinds();
  });

  tearDown(() => db.close());

  SyncableTable<TestItem> items() => SyncableTable<TestItem>(
    kind: _items,
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (e) => e.toJson(),
    toInsertable: (e) => e.toInsertable(),
    getId: (e) => e.id,
    getUpdatedAt: (e) => e.updatedAt,
  );

  SyncEngine<TestDatabase> engine() {
    final e = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      // Pulled in this order: items first, then cards.
      tables: [
        items(),
        SyncableTable<Card>(
          kind: _cards,
          table: db.cards,
          fromJson: Card.fromJson,
          toJson: (c) => c.toJson(),
          toInsertable: (c) => c.toInsertable(),
          getId: (c) => c.id,
          getUpdatedAt: (c) => c.updatedAt,
        ),
      ],
    );
    addTearDown(e.dispose);
    return e;
  }

  Future<void> until(bool Function() done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) fail('timed out');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  int pullsOf(String kind) => server.pulls.where((k) => k == kind).length;

  test('a wake for a kind the resync has pulled already waits for it, then '
      'pulls that kind once more: the change it announced arrives', () async {
    server.items.writeAsAnotherDevice('a', {'name': 'before'});
    final e = engine();
    server
      ..gated = _cards
      ..gate = Completer<void>();
    final resync = e.fullResync();
    await until(() => server.pulls.contains(_cards));

    // Items are pulled; the resync is on cards. Another device changes an
    // item, and its wake asks for items.
    server.items.writeAsAnotherDevice('b', {'name': 'after the resync'});
    final wake = e.sync(
      pushKinds: {_items},
      pullKinds: {_items},
      trigger: SyncTrigger.wake,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(pullsOf(_items), 1, reason: 'no pull beside the resync\'s');

    server.gate!.complete();
    await resync;
    final stats = await wake;

    expect(pullsOf(_items), 2, reason: 'one catch-up after the resync');
    expect(stats.pulled, greaterThanOrEqualTo(1));
    final names = {
      for (final row in await db.select(db.testItems).get()) row.id: row.name,
    };
    expect(names, {'a': 'before', 'b': 'after the resync'});
  });

  test(
    'a wake for a kind the resync has not begun to pull just joins it',
    () async {
      final e = engine();
      final gate = Completer<void>();
      server
        ..gated = _items
        ..gate = gate;
      final resync = e.fullResync();
      // The resync is on items, the first kind; cards are still to come.
      await until(() => server.pulls.contains(_items));

      final wake = e.sync(
        pushKinds: {_cards},
        pullKinds: {_cards},
        trigger: SyncTrigger.wake,
      );
      gate.complete();
      await resync;
      await wake;

      expect(pullsOf(_cards), 1, reason: 'joined: the resync pulled cards');
      expect(pullsOf(_items), 1);
    },
  );

  test('a write queued after the resync pushed is pushed once the resync is '
      'over, by the push its write asked for', () async {
    final e = engine();
    server
      ..gated = _cards
      ..gate = Completer<void>();
    final resync = e.fullResync();
    await until(() => server.pulls.contains(_cards));

    final at = DateTime.utc(2026, 5, 1, 13);
    await SyncWriter<TestDatabase>(db)
        .forTable(items())
        .insertAndEnqueue(
          TestItem(id: 'queued', updatedAt: at, name: 'written meanwhile'),
          localTimestamp: at,
        );
    // What pushOnEnqueue's debounce asks for after the write.
    final push = e.sync(pushKinds: {_items}, pullKinds: const {});
    server.gate!.complete();
    await resync;
    final stats = await push;

    expect(stats.pushed, 1);
    expect(server.items.rows.keys, contains('queued'));
    expect(await db.takeOutbox(limit: 10), isEmpty);
  });
}
