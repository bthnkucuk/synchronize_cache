// A row with operations still queued shows this device's version: no writer
// of server rows — the push's write-back, the pull, the resolution of a
// conflict of an earlier operation, a full resync's clean slate — puts the
// server's row over it. The last operation's write-back does, once nothing
// of the row is queued any more.
//
// Found by the docs app's probes P7 and P12 (2026-09-28): a todo created and
// deleted before a push came back as "Synced" after a push-only sync — the
// answer to its upsert was written over the soft-deleted row, and the
// DELETE's 204 writes nothing back — and an edit made while its row was in
// flight reverted on screen for a round trip.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';
import 'fixtures/versioned_server.dart';

const _kind = 'test_item';

void main() {
  late TestDatabase db;
  late VersionedServer server;

  setUp(() {
    db = TestDatabase();
    server = VersionedServer();
  });

  tearDown(() => db.close());

  SyncableTable<TestItem> table() => SyncableTable<TestItem>(
    kind: _kind,
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (e) => e.toJson(),
    toInsertable: (e) => e.toInsertable(),
    getId: (e) => e.id,
    getUpdatedAt: (e) => e.updatedAt,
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

  SyncEntityWriter<TestItem, TestDatabase> writer() =>
      SyncWriter<TestDatabase>(db).forTable(table());

  Future<TestItem?> row(String id) => (db.select(
    db.testItems,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  /// An edit of [id]'s name the way an app makes it: the row written, and an
  /// upsert of that field queued against the version the row has.
  Future<void> edit(String id, String name) async {
    final current = (await row(id))!;
    final at = DateTime.now().toUtc();
    await writer().replaceAndEnqueue(
      TestItem(id: id, updatedAt: at, name: name),
      baseUpdatedAt: current.updatedAt,
      changedFields: {'name'},
      localTimestamp: at,
    );
  }

  /// A delete the way an app makes it: the row marked, a delete queued
  /// against the version it had.
  Future<void> delete(String id) async {
    final current = (await row(id))!;
    final at = DateTime.now().toUtc();
    await writer().writeAndEnqueueDelete(
      localWrite: () => db
          .update(db.testItems)
          .replace(
            TestItem(
              id: id,
              updatedAt: at,
              deletedAtLocal: at,
              name: current.name,
            ).toInsertable(),
          ),
      id: id,
      baseUpdatedAt: current.updatedAt,
      localTimestamp: at,
    );
  }

  /// A row both sides hold at the same version.
  Future<SyncEngine<TestDatabase>> synced(
    Map<String, String> names, {
    SyncConfig config = const SyncConfig(),
  }) async {
    for (final MapEntry(key: id, value: name) in names.entries) {
      server.writeAsAnotherDevice(id, {'name': name});
    }
    final e = engine(config: config);
    await e.sync();
    return e;
  }

  String describe(Op op) => switch (op) {
    UpsertOp(:final payloadJson) => '${payloadJson['name']}',
    DeleteOp() => 'DELETE',
  };

  group('the push', () {
    test('does not write the answer to an upsert over a row whose delete is '
        'queued behind it: created and deleted before a push, the row stays '
        'hidden after a push-only sync (P12)', () async {
      final e = engine();
      await e.sync(); // the first sync of a database: a full resync
      final at = DateTime.now().toUtc();
      await writer().insertAndEnqueue(
        TestItem(id: 'a', updatedAt: at, name: 'created here'),
        localTimestamp: at,
      );
      await delete('a');

      await e.sync(pushKinds: {_kind}, pullKinds: const {});

      expect(server.batches.map((ops) => ops.map(describe).toList()), [
        ['created here'],
        ['DELETE'],
      ]);
      expect(await db.takeOutbox(limit: 10), isEmpty);
      final local = (await row('a'))!;
      expect(
        local.deletedAtLocal,
        isNotNull,
        reason: 'the answer to the create must not un-delete the row',
      );
    });

    test('the delete behind a create is sent on the version the create '
        'produced', () async {
      final e = engine();
      await e.sync();
      final at = DateTime.now().toUtc();
      await writer().insertAndEnqueue(
        TestItem(id: 'a', updatedAt: at, name: 'created here'),
        localTimestamp: at,
      );
      await delete('a');
      DateTime? created;
      server.onPush = (ops) async {
        if (server.batches.length == 2) created = server.versionOf('a');
      };

      await e.sync(pushKinds: {_kind}, pullKinds: const {});

      expect(created, isNotNull);
      expect(VersionedServer.baseOf(server.batches[1].single), created);
      expect(server.rows['a']!['deleted_at'], isNotNull);
    });

    test('does not write the answer to a push over an edit made while it was '
        'on its way; the edit is shown all along and its own answer is '
        'written once nothing of the row is queued (P7)', () async {
      final e = await synced({'a': 'before the push'});
      await edit('a', 'sent while the server is slow');
      String? shownWhileTheSecondWasOut;
      server.onPush = (ops) async {
        if (server.batches.length == 1) {
          await edit('a', 'edited while it was on its way');
        } else {
          shownWhileTheSecondWasOut = (await row('a'))!.name;
        }
      };

      await e.sync(pushKinds: {_kind}, pullKinds: const {});

      expect(server.batches.map((ops) => ops.map(describe).toList()), [
        ['sent while the server is slow'],
        ['edited while it was on its way'],
      ]);
      expect(shownWhileTheSecondWasOut, 'edited while it was on its way');
      final local = (await row('a'))!;
      expect(local.name, 'edited while it was on its way');
      expect(local.updatedAt, server.versionOf('a'));
      expect(await db.takeOutbox(limit: 10), isEmpty);
    });

    test('still re-bases the operation queued behind the one it pushed, and '
        'lays its fields over the answer', () async {
      final e = await synced({'a': 'before the push'});
      await edit('a', 'first');
      DateTime? firstVersion;
      server.onPush = (ops) async {
        if (server.batches.length == 1) await edit('a', 'second');
        if (server.batches.length == 2) firstVersion = server.versionOf('a');
      };

      await e.sync(pushKinds: {_kind}, pullKinds: const {});

      final second = server.batches[1].single as UpsertOp;
      // The version the first push produced: the second one is no conflict.
      expect(second.baseUpdatedAt, firstVersion);
      expect(second.payloadJson['updated_at'], firstVersion!.toIso8601String());
      expect(server.dispatched, hasLength(2));
      expect(server.rows['a']!['name'], 'second');
    });
  });

  group('the pull', () {
    test('does not write a pulled row over a row with an operation queued, '
        'and stores the rest of the page', () async {
      final e = await synced({'a': 'v0', 'b': 'b0'});
      await edit('a', 'mine');
      server
        ..writeAsAnotherDevice('a', {'name': 'theirs'})
        ..writeAsAnotherDevice('b', {'name': 'b1'});

      await e.sync(pushKinds: const {}, pullKinds: {_kind});

      expect((await row('a'))!.name, 'mine');
      expect((await row('b'))!.name, 'b1');
      // The operation still carries what it was based on: its push meets
      // the other device's version as a conflict.
      final op = (await db.takeOutbox(limit: 10)).single as UpsertOp;
      expect(op.payloadJson['name'], 'mine');
    });

    test('keeps the local version of a row whose operation is stuck', () async {
      final e = await synced({'a': 'v0'});
      await edit('a', 'refused by the server');
      await db.customStatement('UPDATE sync_outbox SET try_count = 5');
      server.writeAsAnotherDevice('a', {'name': 'theirs'});

      await e.sync(pushKinds: const {}, pullKinds: {_kind});

      expect((await row('a'))!.name, 'refused by the server');
      expect(await e.getStuckOperations(), hasLength(1));
    });

    test('does not write a tombstone over a row with an edit queued; the '
        'edit meets the delete as a conflict', () async {
      final e = await synced({'a': 'v0'});
      await edit('a', 'edited here');
      server.deleteAsAnotherDevice('a');

      await e.sync(pushKinds: const {}, pullKinds: {_kind});

      final local = (await row('a'))!;
      expect(local.name, 'edited here');
      expect(local.deletedAt, isNull);
    });

    test('writes the row once its operations are through', () async {
      final e = await synced({'a': 'v0'});
      await edit('a', 'mine');
      server.writeAsAnotherDevice('b', {'name': 'another row'});

      await e.sync();

      final local = (await row('a'))!;
      expect(local.name, 'mine');
      expect(local.updatedAt, server.versionOf('a'));
      expect((await row('b'))!.name, 'another row');
    });
  });

  group('the resolution of a conflict', () {
    test('does not write the server row over a row whose later edit is '
        'queued; that edit goes out on the resolved version', () async {
      final e = await synced(
        {'a': 'v0'},
        config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
      );
      await edit('a', 'first');
      server.writeAsAnotherDevice('a', {'name': 'theirs'});
      String? shownWhileTheSecondWasOut;
      server.onPush = (ops) async {
        if (server.batches.length == 1) {
          await edit('a', 'second');
        } else {
          shownWhileTheSecondWasOut = (await row('a'))!.name;
        }
      };

      final stats = await e.sync(pushKinds: {_kind}, pullKinds: const {});

      expect(stats.conflicts, 1);
      expect(stats.conflictsResolved, 1);
      expect(shownWhileTheSecondWasOut, 'second');
      final second = server.batches[1].single as UpsertOp;
      expect(second.payloadJson['name'], 'second');
      expect(server.rows['a']!['name'], 'second');
      final local = (await row('a'))!;
      expect(local.name, 'second');
      expect(local.updatedAt, server.versionOf('a'));
    });

    test('DiscardOperation leaves the row as the server has it', () async {
      final e = await synced(
        {'a': 'v0'},
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (_) async => const DiscardOperation(),
        ),
      );
      await edit('a', 'given up');
      server.writeAsAnotherDevice('a', {'name': 'theirs'});

      await e.sync(pushKinds: {_kind}, pullKinds: const {});

      expect(await db.takeOutbox(limit: 10), isEmpty);
      final local = (await row('a'))!;
      expect(local.name, 'theirs');
      expect(local.updatedAt, server.versionOf('a'));
    });

    test('DiscardOperation after pulls that kept the row: the row still ends '
        'as the server has it', () async {
      final e = await synced(
        {'a': 'v0'},
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (_) async => const DiscardOperation(),
        ),
      );
      await edit('a', 'given up');
      server.writeAsAnotherDevice('a', {'name': 'theirs'});
      await e.sync(pushKinds: const {}, pullKinds: {_kind});

      await e.sync();

      expect((await row('a'))!.name, 'theirs');
    });
  });

  group('a full resync with clearData', () {
    test(
      'keeps a row that has changes waiting; the rest is read again',
      () async {
        final e = await synced({'a': 'v0', 'b': 'b0'});
        await edit('a', 'refused by the server');
        await db.customStatement('UPDATE sync_outbox SET try_count = 5');

        await e.fullResync(clearData: true);

        expect((await row('a'))!.name, 'refused by the server');
        expect((await row('b'))!.name, 'b0');
        expect(await e.getStuckOperations(), hasLength(1));
      },
    );
  });
}
