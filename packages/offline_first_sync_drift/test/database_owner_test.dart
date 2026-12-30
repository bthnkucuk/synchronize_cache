// The owner check (0.3.0): a database is synced for the user it was first
// claimed for, and an engine for anybody else is refused before it sends or
// changes anything. The engine keeps one cursor per kind and an outbox
// without a user column, so an engine of another user on the same database
// would push the first user's queued changes with its own credentials and
// pull its rows into the first user's tables. The answer is a database per
// user; this check makes a mistake in that loud instead of silent.
import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

final class _OwnerClaimGate extends QueryInterceptor {
  _OwnerClaimGate(this.entered, this.release);

  final Completer<void> entered;
  final Completer<void> release;
  bool _tripped = false;

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (!_tripped && statement.contains('sync_cursors')) {
      _tripped = true;
      entered.complete();
      await release.future;
    }
    return super.runInsert(executor, statement, args);
  }
}

const _kind = 'test_item';

void main() {
  late TestDatabase db;

  setUp(() => db = TestDatabase());
  tearDown(() => db.close());

  SyncableTable<TestItem> table() => SyncableTable<TestItem>(
    kind: _kind,
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (item) => item.toJson(),
    toInsertable: (item) => item.toInsertable(),
    getId: (item) => item.id,
    getUpdatedAt: (item) => item.updatedAt,
  );

  SyncEngine<TestDatabase> engine({
    String? owner,
    TransportAdapter? transport,
    SyncConfig config = const SyncConfig(),
  }) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: transport ?? MockTransport(),
      tables: [table()],
      config: config,
      owner: owner,
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Future<void> queueAnEdit(String id) => db
      .syncWriter()
      .forTable(table())
      .insertAndEnqueue(
        TestItem(id: id, updatedAt: DateTime.utc(2026, 5), name: 'queued'),
      );

  final refused = isA<DatabaseOwnerException>()
      .having((e) => e.owner, 'owner', 'alice')
      .having((e) => e.requestedBy, 'requestedBy', 'bob');

  group('SyncDatabaseMixin.claimSyncOwner', () {
    test(
      'a database nobody claimed is claimed by the first owner, for good',
      () async {
        expect(await db.getSyncOwner(), isNull);

        await db.claimSyncOwner('alice');
        await db.claimSyncOwner('alice');

        expect(await db.getSyncOwner(), 'alice');
        await expectLater(db.claimSyncOwner('bob'), throwsA(refused));
        expect(
          await db.getSyncOwner(),
          'alice',
          reason: 'a refusal changes nothing',
        );
      },
    );

    test(
      'the refusal is a database error, named so, and not one to retry',
      () async {
        await db.claimSyncOwner('alice');
        final Object error;
        try {
          await db.claimSyncOwner('bob');
          fail('bob claimed alice\'s database');
        } on DatabaseOwnerException catch (e) {
          error = e;
        }

        expect(error, isA<DatabaseException>());
        final info = SyncErrorInfo.fromError(error);
        expect(info.category, SyncErrorCategory.database);
        expect(info.retryable, isFalse);
        expect(info.isEnvironmental, isFalse);
        expect(
          error.toString(),
          allOf(
            startsWith('DatabaseOwnerException: '),
            contains('"alice"'),
            contains('"bob"'),
          ),
        );
      },
    );

    test('an empty owner is refused', () async {
      await expectLater(db.claimSyncOwner(''), throwsArgumentError);
      expect(await db.getSyncOwner(), isNull);
    });
  });

  group('an engine with an owner', () {
    test('claims the database the first time it syncs', () async {
      final alice = engine(owner: 'alice');
      expect(alice.owner, 'alice');
      expect(await db.getSyncOwner(), isNull, reason: 'made, not used yet');

      await alice.sync();

      expect(await db.getSyncOwner(), 'alice');
    });

    test('of another user sends nothing and changes nothing', () async {
      await engine(owner: 'alice').sync();
      await queueAnEdit('a');
      final theirs = MockTransport()
        ..pullResponses.add({
          'id': 'b',
          'name': 'bob\'s row',
          'updated_at': '2026-05-01T12:00:00.000Z',
          'deleted_at': null,
        });
      final bob = engine(owner: 'bob', transport: theirs);
      final errors = <SyncErrorEvent>[];
      bob.events.listen((event) {
        if (event is SyncErrorEvent) errors.add(event);
      });

      await expectLater(bob.sync(), throwsA(refused));
      await expectLater(bob.syncRun(), throwsA(refused));
      await expectLater(bob.sync(pullKinds: const {}), throwsA(refused));
      await expectLater(bob.fullResync(), throwsA(refused));
      await expectLater(bob.fullResyncRun(clearData: true), throwsA(refused));
      await expectLater(bob.resumeConflicts(), throwsA(refused));
      await expectLater(bob.retryStuckOperations(), throwsA(refused));
      await expectLater(bob.dropStuckOperations(), throwsA(refused));

      expect(theirs.pushCallCount, 0, reason: 'alice\'s edit went nowhere');
      expect(theirs.pullCallCount, 0, reason: 'bob\'s rows came nowhere');
      expect((await db.takeOutbox()).map((op) => op.id), ['a']);
      expect((await db.select(db.testItems).get()).map((i) => i.id), ['a']);
      expect(await db.getSyncOwner(), 'alice');
      await pumpEventQueue();
      expect(errors, isNotEmpty, reason: 'said on events too');
      expect(errors.map((e) => e.error), everyElement(refused));
    });

    test('of another user does not push after a write either, and says why '
        'on its events', () async {
      await db.claimSyncOwner('alice');
      final theirs = MockTransport();
      final bob = engine(
        owner: 'bob',
        transport: theirs,
        config: const SyncConfig(
          pushOnEnqueue: true,
          enqueuePushDebounce: Duration(milliseconds: 10),
        ),
      );
      final errors = <SyncErrorEvent>[];
      bob.events.listen((event) {
        if (event is SyncErrorEvent) errors.add(event);
      });

      await queueAnEdit('a');
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(theirs.pushCallCount, 0);
      expect(errors.map((e) => e.error), [refused]);
      expect(errors.single.phase, SyncPhase.push);
      expect((await db.takeOutbox()).map((op) => op.id), ['a']);
    });

    test(
      'of the same owner syncs as before, on a database it claimed earlier',
      () async {
        await engine(owner: 'alice').sync();
        await queueAnEdit('a');
        final transport = MockTransport();

        final stats = await engine(owner: 'alice', transport: transport).sync();

        expect(stats.pushed, 1);
        expect(transport.pushedOps.map((op) => op.id), ['a']);
      },
    );

    test(
      'keeps the claim through a full resync that clears the data',
      () async {
        final alice = engine(owner: 'alice');
        await alice.sync();

        await alice.fullResync(clearData: true);

        expect(await db.getSyncOwner(), 'alice');
        await expectLater(engine(owner: 'bob').sync(), throwsA(refused));
      },
    );

    test('with an empty owner is refused when it is made', () {
      expect(
        () => SyncEngine<TestDatabase>(
          db: db,
          transport: MockTransport(),
          tables: [table()],
          owner: '',
        ),
        throwsArgumentError,
      );
    });

    test(
      'disposing while _checkOwner is awaiting prevents launching a sync',
      () async {
        final entered = Completer<void>();
        final release = Completer<void>();
        final gatedDb = TestDatabase(
          NativeDatabase.memory().interceptWith(
            _OwnerClaimGate(entered, release),
          ),
        );
        addTearDown(gatedDb.close);

        final transport = MockTransport();
        final gatedEngine = SyncEngine<TestDatabase>(
          db: gatedDb,
          transport: transport,
          tables: [
            SyncableTable<TestItem>(
              kind: _kind,
              table: gatedDb.testItems,
              fromJson: TestItem.fromJson,
              toJson: (item) => item.toJson(),
              toInsertable: (item) => item.toInsertable(),
              getId: (item) => item.id,
              getUpdatedAt: (item) => item.updatedAt,
            ),
          ],
          owner: 'user-1',
        );
        addTearDown(gatedEngine.dispose);

        final running = gatedEngine.sync();
        await entered.future;

        gatedEngine.dispose();
        release.complete();

        await expectLater(running, throwsStateError);
        expect((
          push: transport.pushCallCount,
          pull: transport.pullCallCount,
        ), equals((push: 0, pull: 0)));
      },
    );
  });

  test(
    'an engine without an owner is not checked, and claims nothing',
    () async {
      await engine().sync();
      expect(await db.getSyncOwner(), isNull);

      await db.claimSyncOwner('alice');
      await queueAnEdit('a');
      final transport = MockTransport();
      final stats = await engine(transport: transport).sync();

      expect(stats.pushed, 1, reason: 'an app that does not name owners');
      expect(await db.getSyncOwner(), 'alice');
    },
  );

  test('a database wiped for another user — its cursors with the rest — is '
      'claimed anew; a refusal is not remembered', () async {
    final bob = engine(owner: 'bob');
    await db.claimSyncOwner('alice');
    await expectLater(bob.sync(), throwsA(refused));

    // Handing a database to another user means wiping the first one's data,
    // and every cursor with it: they are where that user's pulls got to.
    // The claim is one of them.
    await db.customStatement('DELETE FROM sync_cursors');

    await bob.sync();
    expect(await db.getSyncOwner(), 'bob');
  });
}
