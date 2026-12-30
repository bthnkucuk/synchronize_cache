// `SyncConfig.skipConflictingOps` gives an operation up only when nobody can
// decide its conflict: the `manual` strategy without a resolver. It used to
// give up every conflict the run left unresolved — a resolver's
// `DeferResolution`, a resolution whose write met a network error (an
// `autoPreserve` merge on a flaky connection), a record that kept changing
// under every round — acknowledging the operation and writing the 409's
// record over the row, while the event said the operation stayed queued
// (decisions review, 2026-10-03, §18).
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';
import 'fixtures/versioned_server.dart';

const _kind = 'test_item';
final _v1 = DateTime.utc(2026, 10, 3, 9);
final _v2 = _v1.add(const Duration(minutes: 1));

Map<String, Object?> _record(DateTime at, String name) => {
  'id': 'a',
  'name': name,
  'updated_at': at.toIso8601String(),
  'deleted_at': null,
};

PushResult _offline(int round) =>
    const PushError(NetworkException('the network went away'));

/// Answers the operation with a `409` over the server's "Server", and the
/// write of a resolution (`…:resolve:…`) with what [resolution] says for its
/// round.
class _Server implements TransportAdapter {
  _Server(this.resolution);

  final PushResult Function(int round) resolution;
  int _rounds = 0;

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: [
      for (final op in ops)
        OpPushResult(
          opId: op.opId,
          result: op.opId.contains(':resolve:')
              ? resolution(++_rounds)
              : PushConflict(
                  serverData: _record(_v2, 'Server'),
                  serverTimestamp: _v2,
                ),
        ),
    ],
  );

  @override
  Future<PushResult> forcePush(Op op) async => resolution(++_rounds);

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
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

/// One push of an edit of row `a` ("My edit", based on v1) that meets a
/// conflict with the server's "Server" (v2): what is left queued, how many
/// conflicts wait for a decision (`getUnresolvedConflicts` — a resolution
/// made and not pushed waits for none: the next sync resolves it again),
/// what the row reads, and the reasons of the conflict's
/// [ConflictUnresolvedEvent]s.
Future<({int queued, int listed, String row, List<String> unresolved})> _push({
  required bool skip,
  required ConflictStrategy strategy,
  ConflictResolver? resolver,
  PushResult Function(int round) resolution = _offline,
}) async {
  final db = TestDatabase();
  addTearDown(db.close);
  final engine = SyncEngine<TestDatabase>(
    db: db,
    transport: _Server(resolution),
    tables: [
      SyncableTable<TestItem>(
        kind: _kind,
        table: db.testItems,
        fromJson: TestItem.fromJson,
        toJson: (item) => item.toJson(),
        toInsertable: (item) => item.toInsertable(),
        getId: (item) => item.id,
        getUpdatedAt: (item) => item.updatedAt,
      ),
    ],
    config: SyncConfig(
      conflictStrategy: strategy,
      conflictResolver: resolver,
      skipConflictingOps: skip,
    ),
  );
  addTearDown(engine.dispose);
  final unresolved = <String>[];
  final sub = engine.events.listen((event) {
    if (event is ConflictUnresolvedEvent) unresolved.add(event.reason);
  });
  addTearDown(sub.cancel);

  await db
      .into(db.testItems)
      .insert(
        TestItem(id: 'a', updatedAt: _v1, name: 'My edit').toInsertable(),
      );
  await db.enqueue(
    UpsertOp(
      opId: 'op-1',
      kind: _kind,
      id: 'a',
      localTimestamp: _v2.add(const Duration(seconds: 1)),
      payloadJson: {
        'id': 'a',
        'name': 'My edit',
        'updated_at': _v1.toIso8601String(),
      },
      baseUpdatedAt: _v1,
      changedFields: const {'name'},
    ),
  );

  await engine.sync(pullKinds: const {});
  await pumpEventQueue();

  return (
    queued: (await db.takeOutbox()).length,
    listed: (await engine.getUnresolvedConflicts()).length,
    row: (await db.select(db.testItems).getSingle()).name,
    unresolved: unresolved,
  );
}

void main() {
  // What the flag no longer gives up: each of these is a decision made, or
  // one somebody is to make, and the next sync takes it up again.
  for (final skip in [false, true]) {
    group('skipConflictingOps: $skip —', () {
      test('a resolution whose write did not go through stays queued: an '
          'autoPreserve merge on a network blip', () async {
        final r = await _push(
          skip: skip,
          strategy: ConflictStrategy.autoPreserve,
        );

        expect(r.queued, 1);
        expect(r.row, 'My edit');
        expect(r.unresolved.single, contains('did not go through'));
      });

      test("a resolver's DeferResolution stays queued", () async {
        final r = await _push(
          skip: skip,
          strategy: ConflictStrategy.manual,
          resolver: (_) async => const DeferResolution(),
        );

        expect(r.queued, 1);
        expect(r.listed, 1);
        expect(r.row, 'My edit');
        expect(r.unresolved, ['Resolution deferred']);
      });

      test('a conflict the record kept changing under for every round stays '
          'queued: the user keeps theirs, another device writes three '
          'times', () async {
        final r = await _push(
          skip: skip,
          strategy: ConflictStrategy.manual,
          resolver: (_) async => const AcceptClient(),
          resolution: (round) => PushConflict(
            serverData: _record(
              _v2.add(Duration(minutes: round)),
              'Third device #$round',
            ),
            serverTimestamp: _v2.add(Duration(minutes: round)),
          ),
        );

        expect(r.queued, 1);
        expect(r.row, 'My edit');
        expect(r.unresolved.single, contains('3 time(s) in a row'));
      });
    });
  }

  group('the manual strategy without a resolver: nobody can decide', () {
    test('skipConflictingOps: false — it waits, as a deferred conflict '
        'does', () async {
      final r = await _push(skip: false, strategy: ConflictStrategy.manual);

      expect(r.queued, 1);
      expect(r.listed, 1);
      expect(r.row, 'My edit');
      expect(r.unresolved, [
        'No conflict resolver provided for manual strategy',
        'Resolution deferred',
      ]);
    });

    test('skipConflictingOps: true — it is given up, the row becomes the '
        "server's version, and the one event says so", () async {
      final r = await _push(skip: true, strategy: ConflictStrategy.manual);

      expect(r.queued, 0);
      expect(r.listed, 0);
      expect(r.row, 'Server');
      expect(
        r.unresolved.single,
        allOf(
          contains('No conflict resolver'),
          contains('given up'),
          isNot(contains('stays queued')),
          isNot(contains('deferred')),
        ),
      );
    });

    test('skipConflictingOps: true — giving up op1 rebases queued op2 onto '
        'the server row so op2 succeeds without carrying op1', () async {
      final db = TestDatabase();
      addTearDown(db.close);
      final server = VersionedServer();
      final table = SyncableTable<Card>(
        kind: 'card',
        table: db.cards,
        fromJson: Card.fromJson,
        toJson: (c) => c.toJson(),
        toInsertable: (c) => c.toInsertable(),
        getId: (c) => c.id,
        getUpdatedAt: (c) => c.updatedAt,
      );
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: server,
        tables: [table],
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          skipConflictingOps: true,
        ),
      );
      addTearDown(engine.dispose);

      server.writeAsAnotherDevice('c1', {
        'title': 'v0 title',
        'body': 'v0 body',
      });
      await engine.sync();
      final v1 = server.versionOf('c1');

      server.writeAsAnotherDevice('c1', {'title': 'Server v2 title'});

      final writer = SyncWriter<TestDatabase>(
        db,
        coalesce: false,
      ).forTable(table);
      final t1 = DateTime.utc(2026, 5, 1, 13);
      await writer.replaceAndEnqueue(
        Card(id: 'c1', updatedAt: t1, title: 'Given-up title', body: 'v0 body'),
        baseUpdatedAt: v1,
        changedFields: const {'title'},
        localTimestamp: t1,
      );
      final t2 = DateTime.utc(2026, 5, 1, 13, 1);
      await writer.replaceAndEnqueue(
        Card(
          id: 'c1',
          updatedAt: t2,
          title: 'Given-up title',
          body: 'Follow-up body',
        ),
        baseUpdatedAt: v1,
        changedFields: const {'body'},
        localTimestamp: t2,
      );

      await engine.sync(pushKinds: const {'card'}, pullKinds: const {});

      expect(server.rows['c1']!['title'], 'Server v2 title');
      expect(server.rows['c1']!['body'], 'Follow-up body');
    });

    test('skipConflictingOps: true — an incomplete conflict serverData '
        'fragment does not strip required fields from queued op2', () async {
      final db = TestDatabase();
      addTearDown(db.close);
      final server = VersionedServer();
      final table = SyncableTable<Card>(
        kind: 'card',
        table: db.cards,
        fromJson: Card.fromJson,
        toJson: (c) => c.toJson(),
        toInsertable: (c) => c.toInsertable(),
        getId: (c) => c.id,
        getUpdatedAt: (c) => c.updatedAt,
      );
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: server,
        tables: [table],
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          skipConflictingOps: true,
        ),
      );
      addTearDown(engine.dispose);

      server.writeAsAnotherDevice('c1', {
        'title': 'v0 title',
        'body': 'v0 body',
      });
      await engine.sync();
      final v1 = server.versionOf('c1');

      server.writeAsAnotherDevice('c1', {'title': 'Server v2 title'});
      final v2 = server.versionOf('c1');

      // Conflict answer for op1 returns an incomplete fragment missing `title`
      // and `body`; op2's subsequent push sees the normal server.
      var returnedFragment = false;
      server.answer = (op) {
        if (!returnedFragment &&
            op is UpsertOp &&
            op.changedFields!.contains('title')) {
          returnedFragment = true;
          return PushConflict(
            serverData: {'id': 'c1', 'updated_at': v2.toIso8601String()},
            serverTimestamp: v2,
          );
        }
        return null;
      };

      final writer = SyncWriter<TestDatabase>(
        db,
        coalesce: false,
      ).forTable(table);
      final t1 = DateTime.utc(2026, 5, 1, 13);
      await writer.replaceAndEnqueue(
        Card(id: 'c1', updatedAt: t1, title: 'Given-up title', body: 'v0 body'),
        baseUpdatedAt: v1,
        changedFields: const {'title'},
        localTimestamp: t1,
      );
      final t2 = DateTime.utc(2026, 5, 1, 13, 1);
      await writer.replaceAndEnqueue(
        Card(
          id: 'c1',
          updatedAt: t2,
          title: 'Given-up title',
          body: 'Follow-up body',
        ),
        baseUpdatedAt: v1,
        changedFields: const {'body'},
        localTimestamp: t2,
      );

      await engine.sync(pushKinds: const {'card'}, pullKinds: const {});

      expect(server.rows['c1']!['title'], isNotNull);
      expect(server.rows['c1']!['body'], 'Follow-up body');
      expect(await db.takeOutbox(), isEmpty);
    });
  });
}
