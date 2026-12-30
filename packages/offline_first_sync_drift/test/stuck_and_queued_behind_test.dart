// Operations of a row queued behind one that failed.
//
// QA round 2 (2026-09-28): F13 — an edit made after a failed send became an
// operation of its own based on this device's own write time, "a server
// version the server never had"; F25 — after "Discard stuck" the item's next
// queued edit met a 409 from this device itself ("meanwhile, on another
// one"). Proposals SE-1 and SE-2.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';
import 'fixtures/versioned_server.dart';

const _kind = 'card';

void main() {
  late TestDatabase db;
  late VersionedServer server;

  setUp(() {
    db = TestDatabase();
    server = VersionedServer();
  });

  tearDown(() => db.close());

  SyncableTable<Card> table() => SyncableTable<Card>(
    kind: _kind,
    table: db.cards,
    fromJson: Card.fromJson,
    toJson: (c) => c.toJson(),
    toInsertable: (c) => c.toInsertable(),
    getId: (c) => c.id,
    getUpdatedAt: (c) => c.updatedAt,
  );

  SyncEngine<TestDatabase> engine({SyncConfig config = const SyncConfig()}) {
    final e = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [table()],
      config: config,
    );
    addTearDown(e.dispose);
    return e;
  }

  Future<Card?> card(String id) =>
      (db.select(db.cards)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// An edit the way an app makes it: the whole row written with a new
  /// `updated_at`, queued against the version the local row has, naming the
  /// fields it changed.
  Future<void> edit(
    String id, {
    String? title,
    String? body,
    bool coalesce = true,
  }) async {
    final current = (await card(id))!;
    final at = DateTime.now().toUtc();
    await SyncWriter<TestDatabase>(db, coalesce: coalesce)
        .forTable(table())
        .replaceAndEnqueue(
          Card(
            id: id,
            updatedAt: at,
            title: title ?? current.title,
            body: body ?? current.body,
          ),
          baseUpdatedAt: current.updatedAt,
          changedFields: {if (title != null) 'title', if (body != null) 'body'},
          localTimestamp: at,
        );
  }

  Future<SyncEngine<TestDatabase>> syncedCard({
    SyncConfig config = const SyncConfig(),
  }) async {
    server.writeAsAnotherDevice('c', {'title': 'title 0', 'body': 'body 0'});
    final e = engine(config: config);
    await e.sync();
    return e;
  }

  DateTime? baseOf(Op op) => VersionedServer.baseOf(op);

  group('SE-2: an operation queued behind a failed one', () {
    test('is based on the server version the device holds, not on this '
        'device\'s own write time (F13)', () async {
      final e = await syncedCard();
      final version = server.versionOf('c');
      // The server is down for the first send.
      server.answer = (_) => PushError(TransportException.httpError(503));
      await edit('c', title: 'first');
      await e.sync(pushKinds: {_kind}, pullKinds: const {});
      await edit('c', body: 'second');

      final entries = await e.getOutboxEntries(ids: {'c'});
      expect(entries, hasLength(2), reason: 'the first was taken: no fold');
      expect(entries[0].baseUpdatedAt, version);
      expect(entries[1].baseUpdatedAt, version);

      server.answer = null;
      final stats = await e.sync(pushKinds: {_kind}, pullKinds: const {});
      expect(stats.pushed, 2);
      expect(stats.conflicts, 0);
      expect(server.rows['c'], containsPair('title', 'first'));
      expect(server.rows['c'], containsPair('body', 'second'));
    });

    test('also when every write is an operation of its own (coalesce: '
        'false)', () async {
      final e = await syncedCard();
      final version = server.versionOf('c');
      await edit('c', title: 'first', coalesce: false);
      await edit('c', body: 'second', coalesce: false);

      final entries = await e.getOutboxEntries(ids: {'c'});
      expect(
        [for (final entry in entries) entry.baseUpdatedAt],
        [version, version],
      );
    });
  });

  group('SE-1: discarding a stuck operation with a later one of its row '
      'queued', () {
    /// A title edit the server refuses until it is stuck, then a body edit
    /// queued behind it.
    Future<SyncEngine<TestDatabase>> stuckTitleThenBody() async {
      final e = await syncedCard();
      server.answer = (op) =>
          op is UpsertOp && op.payloadJson['title'] == 'refused title'
          ? PushError(TransportException.httpError(422))
          : null;
      await edit('c', title: 'refused title');
      for (var i = 0; i < const SyncConfig().maxOutboxTryCount; i++) {
        await e.sync(pushKinds: {_kind}, pullKinds: const {});
      }
      expect(await e.getStuckOperations(), hasLength(1));
      await edit('c', body: 'my body');
      return e;
    }

    test('the later edit goes out as a plain PUT on the server\'s version: '
        'no 409, and without the dropped edit (F25)', () async {
      final e = await stuckTitleThenBody();
      final version = server.versionOf('c');

      await e.dropStuckOperations();

      final left = await db.takeOutbox();
      expect(left, hasLength(1));
      final later = left.single as UpsertOp;
      expect(baseOf(later), version);
      expect(later.payloadJson['title'], 'title 0', reason: 'dropped');
      expect(later.payloadJson['body'], 'my body');
      final local = (await card('c'))!;
      expect(local.title, 'title 0', reason: 'the row loses the dropped edit');
      expect(local.body, 'my body', reason: 'and keeps the later one');

      server.answer = null;
      final sent = server.dispatched.length;
      final stats = await e.sync(pushKinds: {_kind}, pullKinds: const {});

      expect(stats.conflicts, 0);
      expect(stats.pushed, 1);
      expect(server.dispatched.skip(sent).map(baseOf), [version]);
      expect(server.rows['c'], containsPair('title', 'title 0'));
      expect(server.rows['c'], containsPair('body', 'my body'));
      expect((await card('c'))!.updatedAt, server.versionOf('c'));
    });

    test('a later operation queued with a base the server never had (by an '
        'older version of this package) is re-based onto the dropped '
        'one\'s', () async {
      final e = await stuckTitleThenBody();
      final version = server.versionOf('c');
      // What an older version queued: the local write time as the base.
      await db.customStatement(
        'UPDATE sync_outbox SET base_updated_at = base_updated_at + 1000000 '
        'WHERE try_count = 0',
      );

      await e.dropStuckOperations();
      server.answer = null;
      final stats = await e.sync(pushKinds: {_kind}, pullKinds: const {});

      expect(stats.conflicts, 0);
      expect(server.rows['c'], containsPair('body', 'my body'));
      expect(server.dispatched.map(baseOf).last, version);
    });

    test('another device\'s write in the meantime is still a conflict — a '
        'real one — and the dropped edit never reaches the server', () async {
      final e = await stuckTitleThenBody();
      server.writeAsAnotherDevice('c', {'title': 'their title'});

      await e.dropStuckOperations();
      final local = (await card('c'))!;
      expect(local.title, 'their title');
      expect(local.body, 'my body');

      server.answer = null;
      final stats = await e.sync(pushKinds: {_kind}, pullKinds: const {});

      expect(stats.conflicts, 1);
      expect(server.rows['c'], containsPair('title', 'their title'));
      expect(server.rows['c'], containsPair('body', 'my body'));
      expect(
        server.dispatched
            .whereType<UpsertOp>()
            .skip(5)
            .map((op) => op.payloadJson['title']),
        everyElement(isNot('refused title')),
      );
    });

    test('the server cannot be asked: the stuck operation is kept, and so '
        'is everything else', () async {
      final e = await stuckTitleThenBody();
      server.onFetch = (_) => const FetchError(NetworkException('offline'));

      await e.dropStuckOperations();

      expect(await e.getStuckOperations(), hasLength(1));
      expect(await db.takeOutbox(limit: 10), hasLength(2));
      expect((await card('c'))!.title, 'refused title');
    });

    test('dropping a stuck create (baseUpdatedAt == null) carries the server '
        'row into a later queued op', () async {
      final e = engine(config: const SyncConfig(maxOutboxTryCount: 2));
      server.writeAsAnotherDevice('c1', {
        'title': 'Server title',
        'body': 'Server body',
      });

      final createdAt = DateTime.utc(2026, 5, 1, 11);
      final writer = SyncWriter<TestDatabase>(db).forTable(table());
      await writer.insertAndEnqueue(
        Card(
          id: 'c1',
          updatedAt: createdAt,
          title: 'Refused create title',
          body: 'Create body',
        ),
        localTimestamp: createdAt,
      );

      server.answer = (op) =>
          op is UpsertOp && op.payloadJson['title'] == 'Refused create title'
          ? PushError(TransportException.httpError(422))
          : null;
      await e.sync(pushKinds: {_kind}, pullKinds: const {});
      await e.sync(pushKinds: {_kind}, pullKinds: const {});
      expect(await e.getStuckOperations(), hasLength(1));

      final editedAt = DateTime.utc(2026, 5, 1, 11, 5);
      await writer.replaceAndEnqueue(
        Card(
          id: 'c1',
          updatedAt: editedAt,
          title: 'Refused create title',
          body: 'Valid follow-up body',
        ),
        baseUpdatedAt: createdAt,
        changedFields: const {'body'},
        localTimestamp: editedAt,
      );

      await e.dropStuckOperations();

      final local = (await card('c1'))!;
      expect(local.title, 'Server title');
      expect(local.body, 'Valid follow-up body');

      final remaining = (await db.takeOutbox()).single as UpsertOp;
      expect(remaining.payloadJson['title'], 'Server title');
      expect(remaining.payloadJson['body'], 'Valid follow-up body');
    });

    test('dropping a stuck op removes a cleared field omitted by toJson from '
        'both the local row and later queued op', () async {
      final omitEmptyBodyTable = SyncableTable<Card>(
        kind: _kind,
        table: db.cards,
        fromJson: (json) =>
            Card.fromJson({...json, 'body': json['body'] ?? ''}),
        toJson: (c) => {
          for (final entry in c.toJson().entries)
            if (entry.key != 'body' || c.body.isNotEmpty)
              entry.key: entry.value,
        },
        toInsertable: (c) => c.toInsertable(),
        getId: (c) => c.id,
        getUpdatedAt: (c) => c.updatedAt,
      );
      server.writeAsAnotherDevice('c2', {
        'title': 'Server title',
        'body': 'Server body',
      });
      final e = SyncEngine<TestDatabase>(
        db: db,
        transport: server,
        tables: [omitEmptyBodyTable],
        config: const SyncConfig(maxOutboxTryCount: 2),
      );
      addTearDown(e.dispose);
      await e.sync();

      final version = server.versionOf('c2');
      final writer = SyncWriter<TestDatabase>(db).forTable(omitEmptyBodyTable);
      server.answer = (op) =>
          op is UpsertOp && op.payloadJson['title'] == 'Refused title'
          ? PushError(TransportException.httpError(422))
          : null;
      await writer.replaceAndEnqueue(
        Card(
          id: 'c2',
          updatedAt: DateTime.utc(2026, 5, 1, 12),
          title: 'Refused title',
          body: 'Server body',
        ),
        baseUpdatedAt: version,
        changedFields: const {'title'},
      );
      await e.sync(pushKinds: {_kind}, pullKinds: const {});
      await e.sync(pushKinds: {_kind}, pullKinds: const {});

      // Follow-up edit clears `body`, which `toJson` omits (`includeIfNull: false`).
      await writer.replaceAndEnqueue(
        Card(
          id: 'c2',
          updatedAt: DateTime.utc(2026, 5, 1, 12, 5),
          title: 'Refused title',
          body: '',
        ),
        baseUpdatedAt: version,
        changedFields: const {'body'},
      );

      await e.dropStuckOperations();

      final local = (await card('c2'))!;
      expect(local.title, 'Server title');
      expect(local.body, '');
      final remaining = (await db.takeOutbox()).single as UpsertOp;
      expect(remaining.payloadJson['title'], 'Server title');
      expect(remaining.payloadJson.containsKey('body'), isFalse);
    });
  });
}
