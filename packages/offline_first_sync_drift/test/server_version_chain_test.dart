// How the push path decides which server version an op is based on.
//
// The server in these tests follows the documented protocol to the letter
// (docs/backend-transport.md): it stores `updated_at` with microsecond
// precision, bumps it on every write, and answers 409 whenever
// `existing.updated_at != _baseUpdatedAt`.
//
// The writers here queue every edit as an operation of its own
// (`coalesce: false`): what is tested is a chain of queued operations of one
// entity, which a coalescing writer still makes when an edit comes while
// the previous one is being pushed (see outbox_coalescing_test.dart).
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

const _kind = 'test_item';

/// A kind whose table is keyed on `(user_id, id)`.
const _scopedKind = 'scoped_item';

/// A kind with two fields of its own.
const _cardKind = 'card';

DateTime? _baseOf(Op op) => switch (op) {
  UpsertOp(:final baseUpdatedAt) => baseUpdatedAt,
  DeleteOp(:final baseUpdatedAt) => baseUpdatedAt,
};

/// An in-memory server with exact-match optimistic concurrency.
class _ExactMatchServer implements TransportAdapter {
  final Map<String, Map<String, Object?>> rows = {};

  /// Every op in the order it reached the server (push and force push).
  final List<Op> dispatched = [];

  /// How many ops each `push` call carried.
  final List<int> batchSizes = [];

  /// Ids whose (non-forced) push fails with a server error.
  final Set<String> failingIds = {};

  /// Ids whose forced push fails with a server error.
  final Set<String> forceFailingIds = {};

  /// When false the server answers a successful write without a body.
  bool returnsRow = true;

  /// Rows handed out by the next `pull`.
  List<Map<String, Object?>> nextPull = [];

  int conflicts = 0;

  // Microsecond precision, like PostgreSQL `timestamptz` or `DateTime.now()`.
  DateTime _clock = DateTime.utc(2026, 5, 1, 12, 0, 0, 0, 111);

  DateTime versionOf(String id) =>
      DateTime.parse(rows[id]!['updated_at']! as String);

  /// A write by another client: bumps the version behind our back.
  DateTime writeAsAnotherClient(String id, String name) =>
      writeRowAsAnotherClient(id, {'name': name});

  /// The same, for a row with any fields.
  DateTime writeRowAsAnotherClient(String id, Map<String, Object?> fields) {
    rows[id] = {'id': id, ...fields, 'updated_at': _tick()};
    return versionOf(id);
  }

  String _tick() {
    _clock = _clock.add(const Duration(seconds: 1, microseconds: 7));
    return _clock.toIso8601String();
  }

  PushResult _apply(Op op, {required bool force}) {
    dispatched.add(op);
    if (!force && failingIds.contains(op.id)) {
      return PushError(StateError('server error for ${op.id}'));
    }
    if (force && forceFailingIds.contains(op.id)) {
      return PushError(StateError('server error forcing ${op.id}'));
    }

    final current = rows[op.id];
    final base = _baseOf(op);
    if (!force && current != null && base != null && versionOf(op.id) != base) {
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
    return returnsRow ? PushSuccess(serverData: row) : const PushSuccess();
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    batchSizes.add(ops.length);
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(opId: op.opId, result: _apply(op, force: false)),
      ],
    );
  }

  @override
  Future<PushResult> forcePush(Op op) async => _apply(op, force: true);

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    final items = nextPull;
    nextPull = [];
    return PullPage(items: items);
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

void main() {
  late TestDatabase db;
  late _ExactMatchServer server;
  late SyncableTable<TestItem> table;
  late SyncEntityWriter<TestItem, TestDatabase> writer;
  late SyncableTable<ScopedItem> scopedTable;
  late SyncEntityWriter<ScopedItem, TestDatabase> scopedWriter;
  late SyncableTable<Card> cardTable;
  late SyncEntityWriter<Card, TestDatabase> cardWriter;

  setUp(() {
    db = TestDatabase();
    server = _ExactMatchServer();
    table = SyncableTable<TestItem>(
      kind: _kind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );
    writer = SyncWriter<TestDatabase>(db, coalesce: false).forTable(table);
    scopedTable = SyncableTable<ScopedItem>(
      kind: _scopedKind,
      table: db.scopedItems,
      fromJson: ScopedItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );
    scopedWriter = SyncWriter<TestDatabase>(
      db,
      coalesce: false,
    ).forTable(scopedTable);
    cardTable = SyncableTable<Card>(
      kind: _cardKind,
      table: db.cards,
      fromJson: Card.fromJson,
      toJson: (card) => card.toJson(),
      toInsertable: (card) => card.toInsertable(),
      getId: (card) => card.id,
      getUpdatedAt: (card) => card.updatedAt,
    );
    cardWriter = SyncWriter<TestDatabase>(
      db,
      coalesce: false,
    ).forTable(cardTable);
  });

  tearDown(() => db.close());

  SyncEngine<TestDatabase> engine({SyncConfig config = const SyncConfig()}) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [table],
      config: config,
    );
    addTearDown(engine.dispose);
    return engine;
  }

  /// An engine for the table keyed on `(user_id, id)` only: the tests that
  /// hand out [_ExactMatchServer.nextPull] must keep it for their own kind.
  SyncEngine<TestDatabase> scopedEngine() {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [scopedTable],
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Future<TestItem> local(String id) async => (await (db.select(
    db.testItems,
  )..where((t) => t.id.equals(id))).get()).single;

  Future<ScopedItem> localScoped(String id) async => (await (db.select(
    db.scopedItems,
  )..where((t) => t.id.equals(id))).get()).single;

  /// Creates an item and syncs it, so the local row carries the server version.
  Future<TestItem> createSynced(
    SyncEngine<TestDatabase> engine,
    String id,
  ) async {
    await writer.insertAndEnqueue(
      TestItem(id: id, name: 'created', updatedAt: DateTime.now().toUtc()),
    );
    // A full sync, not a push-only one: the first sync that pulls is the
    // database's initial full resync (which pushes whatever is queued), and
    // the tests below must not have it fire in the middle of their steps.
    await engine.sync();
    final synced = await local(id);
    expect(synced.updatedAt, server.versionOf(id), reason: 'write-back');
    return synced;
  }

  /// An app that, like most, stamps `updatedAt` with "now" on every edit and
  /// passes the version it edited as the base.
  Future<void> editLikeAnApp(String id, String name) async {
    final before = await local(id);
    await writer.replaceAndEnqueue(
      TestItem(id: id, name: name, updatedAt: DateTime.now().toUtc()),
      baseUpdatedAt: before.updatedAt,
      changedFields: {'name'},
    );
  }

  /// An engine for the kind with two fields; its server is the same one.
  SyncEngine<TestDatabase> cardEngine({
    SyncConfig config = const SyncConfig(),
  }) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [cardTable],
      config: config,
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Future<Card> localCard(String id) async =>
      (await (db.select(db.cards)..where((t) => t.id.equals(id))).get()).single;

  /// One field of a card edited the way an app does it: the whole row is
  /// written, and `changedFields` says which field the edit is about.
  Future<void> editCardLikeAnApp(
    String id, {
    String? title,
    String? body,
  }) async {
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

  group('an app that bumps updatedAt on every edit', () {
    test('an edit after sync is accepted without a conflict', () async {
      // Regression (K1-10): the base used to be overwritten with the local
      // row's `updated_at` just before dispatch. The edit itself had set that
      // column to "now", so every edit was rejected as a conflict although
      // nobody else had touched the entity.
      final e = engine();
      final synced = await createSynced(e, 'a');

      await editLikeAnApp('a', 'edited');
      final stats = await e.sync(pullKinds: const {});

      expect(server.conflicts, 0);
      expect(stats.conflicts, 0);
      expect(stats.pushed, 1);
      expect(_baseOf(server.dispatched.last), synced.updatedAt);
      expect(server.rows['a']!['name'], 'edited');
    });

    test('several edits before one sync are chained, in one run', () async {
      // Each edit is based on the row the previous edit left behind, whose
      // `updated_at` is a local clock value. Only the first base is a real
      // server version; the others must be re-based as the chain advances.
      final e = engine();
      await createSynced(e, 'a');

      await editLikeAnApp('a', 'first');
      await editLikeAnApp('a', 'second');
      await editLikeAnApp('a', 'third');
      final stats = await e.sync(pullKinds: const {});

      expect(server.conflicts, 0);
      expect(stats.pushed, 3);
      expect(server.rows['a']!['name'], 'third');
      expect((await local('a')).updatedAt, server.versionOf('a'));
      expect(await db.takeOutbox(), isEmpty);
    });
  });

  group('ops of one entity', () {
    test('reach the server one per batch, oldest first, with the default '
        'page size', () async {
      final e = engine();
      await createSynced(e, 'a');
      await createSynced(e, 'b');
      server.dispatched.clear();
      server.batchSizes.clear();

      await editLikeAnApp('a', 'a-1');
      await editLikeAnApp('b', 'b-1');
      await editLikeAnApp('a', 'a-2');
      await e.sync(pullKinds: const {});

      // First pass: the first op of each entity. Second pass: the rest.
      expect(server.batchSizes, [2, 1]);
      expect(
        [
          for (final op in server.dispatched)
            (op as UpsertOp).payloadJson['name'],
        ],
        ['a-1', 'b-1', 'a-2'],
      );
      expect(server.conflicts, 0);
    });

    test(
      'a later op is based on the version the earlier one produced',
      () async {
        final e = engine();
        await createSynced(e, 'a');
        server.dispatched.clear();

        await editLikeAnApp('a', 'first');
        await editLikeAnApp('a', 'second');

        final versions = <DateTime>[];
        final subscription = e.events.listen((event) {
          if (event is OperationPushedEvent) {
            versions.add(server.versionOf('a'));
          }
        });
        addTearDown(subscription.cancel);
        await e.sync(pullKinds: const {});

        expect(server.dispatched, hasLength(2));
        expect(
          _baseOf(server.dispatched[1]),
          versions.first,
          reason: 'the version the server assigned to the first edit',
        );
      },
    );

    test('are not sent past one that failed', () async {
      // Applying "second" while "first" is still queued would let the older
      // payload overwrite the newer one when "first" is retried.
      final e = engine();
      await createSynced(e, 'a');
      server.dispatched.clear();

      await editLikeAnApp('a', 'first');
      await editLikeAnApp('a', 'second');
      server.failingIds.add('a');
      await e.sync(pullKinds: const {});

      expect(
        [
          for (final op in server.dispatched)
            (op as UpsertOp).payloadJson['name'],
        ],
        ['first'],
      );
      expect(await db.takeOutbox(), hasLength(2));

      server.failingIds.clear();
      await e.sync(pullKinds: const {});

      expect(server.rows['a']!['name'], 'second');
      expect(server.conflicts, 0);
      expect(await db.takeOutbox(), isEmpty);
    });
  });

  group('another client wrote in the meantime', () {
    test('the conflict is reported after a pull brought the other client\'s '
        'version', () async {
      // The base used to be replaced by the local row's `updated_at`. A pull
      // that stored the other client's version there made the queued edit
      // look up to date, and it silently overwrote that client's write. The
      // pull no longer writes over a row with an edit waiting at all; the
      // base is what the edit was made on either way.
      final e = engine(
        config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
      );
      final synced = await createSynced(e, 'a');
      server.dispatched.clear();

      await editLikeAnApp('a', 'mine');
      server.writeAsAnotherClient('a', 'theirs');
      server.nextPull = [server.rows['a']!];
      await e.sync(pushKinds: const {}, pullKinds: {_kind});
      expect(
        (await local('a')).name,
        'mine',
        reason: 'a row with an edit waiting keeps this device\'s version',
      );

      final stats = await e.sync(pullKinds: const {});

      expect(_baseOf(server.dispatched.first), synced.updatedAt);
      expect(stats.conflicts, 1);
      expect(server.rows['a']!['name'], 'theirs', reason: 'serverWins');
      expect((await local('a')).name, 'theirs', reason: 'resolved');
    });

    test(
      'after a merge is force-pushed, the next edit is not a conflict',
      () async {
        // The force push bumps the server version. The local row used to keep
        // the merged data with the version it replaced, so the very next edit
        // conflicted again.
        final e = engine();
        await createSynced(e, 'a');

        await editLikeAnApp('a', 'mine');
        server.writeAsAnotherClient('a', 'theirs');
        final first = await e.sync(pullKinds: const {});
        expect(first.conflicts, 1);
        expect(first.conflictsResolved, 1);
        expect((await local('a')).updatedAt, server.versionOf('a'));

        server.conflicts = 0;
        await editLikeAnApp('a', 'mine again');
        final second = await e.sync(pullKinds: const {});

        expect(server.conflicts, 0);
        expect(second.pushed, 1);
      },
    );

    test('an op queued behind a resolved conflict is re-based too', () async {
      final e = engine();
      await createSynced(e, 'a');

      await editLikeAnApp('a', 'first');
      await editLikeAnApp('a', 'second');
      server.writeAsAnotherClient('a', 'theirs');
      final stats = await e.sync(pullKinds: const {});

      expect(
        stats.conflicts,
        1,
        reason: 'only the first edit really conflicts',
      );
      expect(server.rows['a']!['name'], 'second');
      expect(await db.takeOutbox(), isEmpty);
    });

    test('a resolution whose forced push fails is reported, and the op stays '
        'queued for the next sync', () async {
      final e = engine(
        config: const SyncConfig(conflictStrategy: ConflictStrategy.clientWins),
      );
      await createSynced(e, 'a');
      final events = <SyncEvent>[];
      final subscription = e.events.listen(events.add);
      addTearDown(subscription.cancel);

      await editLikeAnApp('a', 'mine');
      server.writeAsAnotherClient('a', 'theirs');
      server.forceFailingIds.add('a');
      final first = await e.sync(pullKinds: const {});

      expect(first.conflicts, 1);
      expect(first.conflictsResolved, 0);
      final unresolved = events.whereType<ConflictUnresolvedEvent>().single;
      expect(unresolved.conflict.entityId, 'a');
      expect(unresolved.reason, contains('push of the resolution'));
      expect(server.rows['a']!['name'], 'theirs', reason: 'nothing forced');
      expect((await db.takeOutbox()).map((op) => op.id), ['a']);

      // The server takes the forced push next time: resolved then.
      server.forceFailingIds.clear();
      final second = await e.sync(pullKinds: const {});

      expect(second.conflictsResolved, 1);
      expect(server.rows['a']!['name'], 'mine');
      expect(await db.takeOutbox(), isEmpty);
    });

    test('an op queued behind a resolved conflict carries the resolution, '
        'not the row as it was before it', () async {
      // Two edits of one card are queued: the title, then the body. Another
      // client changed the title in the meantime, so the first edit
      // conflicts and the server wins. The second edit was enqueued with the
      // whole row as the app had it — the title of the first edit included —
      // and pushed like that it put that title back on the server, as
      // silently as a push can.
      final e = cardEngine(
        config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
      );
      await cardWriter.insertAndEnqueue(
        Card(
          id: 'c',
          title: 'created',
          body: 'created',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      await e.sync();

      await editCardLikeAnApp('c', title: 'my title');
      await editCardLikeAnApp('c', body: 'my body');
      server.writeRowAsAnotherClient('c', {
        'title': 'their title',
        'body': 'created',
      });
      final stats = await e.sync(pullKinds: const {});

      expect(stats.conflicts, 1, reason: 'the title edit conflicts');
      expect(stats.conflictsResolved, 1);
      expect(
        server.rows['c']!['title'],
        'their title',
        reason: 'the resolution stands: the body edit carried it along',
      );
      expect(server.rows['c']!['body'], 'my body', reason: 'and its own field');
      expect(await db.takeOutbox(), isEmpty);
      final card = await localCard('c');
      expect((card.title, card.body), ('their title', 'my body'));
    });
  });

  group('a server that answers writes without a body', () {
    test('cannot re-base, so a queued follow-up edit is resolved as a '
        'conflict instead of being lost', () async {
      server.returnsRow = false;
      final e = engine();
      await writer.insertAndEnqueue(
        TestItem(id: 'a', name: 'created', updatedAt: DateTime.now().toUtc()),
      );
      await e.sync(pullKinds: const {});

      // No write-back happened: the app only knows its own local timestamp.
      await editLikeAnApp('a', 'edited');
      final stats = await e.sync(pullKinds: const {});

      expect(stats.conflicts, 1);
      expect(stats.conflictsResolved, 1);
      expect(server.rows['a']!['name'], 'edited');
    });
  });

  group('ops enqueued by a version that stored milliseconds', () {
    test('recover the full-precision version from an unchanged local '
        'row', () async {
      final e = engine();
      final synced = await createSynced(e, 'a');
      expect(synced.updatedAt.microsecond, isNot(0));
      server.dispatched.clear();

      final truncated = DateTime.fromMillisecondsSinceEpoch(
        synced.updatedAt.millisecondsSinceEpoch,
        isUtc: true,
      );
      await db.customStatement(
        'INSERT INTO sync_outbox '
        '(op_id, kind, entity_id, op, payload, ts, try_count, base_updated_at) '
        "VALUES ('legacy', '$_kind', 'a', 'upsert', ?, ?, 0, ?)",
        [
          '{"id":"a","name":"legacy edit"}',
          truncated.millisecondsSinceEpoch,
          truncated.millisecondsSinceEpoch,
        ],
      );

      await e.sync(pullKinds: const {});

      expect(_baseOf(server.dispatched.single), synced.updatedAt);
      expect(server.conflicts, 0);
    });

    test('recover it from a table keyed on more than one column too', () async {
      // The lookup used to need a single-column primary key. An app that
      // scopes its tables to the owner (`primaryKey => {userId, id}`) kept
      // the truncated base and the server rejected it as stale.
      final e = scopedEngine();
      await scopedWriter.insertAndEnqueue(
        ScopedItem(
          userId: 'u1',
          id: 'a',
          name: 'created',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      await e.sync();
      final synced = await localScoped('a');
      expect(synced.updatedAt, server.versionOf('a'), reason: 'write-back');
      expect(synced.updatedAt.microsecond, isNot(0));
      server.dispatched.clear();

      final truncated = DateTime.fromMillisecondsSinceEpoch(
        synced.updatedAt.millisecondsSinceEpoch,
        isUtc: true,
      );
      await db.customStatement(
        'INSERT INTO sync_outbox '
        '(op_id, kind, entity_id, op, payload, ts, try_count, base_updated_at) '
        "VALUES ('legacy', '$_scopedKind', 'a', 'upsert', ?, ?, 0, ?)",
        [
          '{"user_id":"u1","id":"a","name":"legacy edit"}',
          truncated.millisecondsSinceEpoch,
          truncated.millisecondsSinceEpoch,
        ],
      );

      await e.sync(pullKinds: const {});

      expect(
        server.conflicts,
        0,
        reason: 'a base the server cannot match is a stale one',
      );
      expect(_baseOf(server.dispatched.single), synced.updatedAt);
    });
  });
}
