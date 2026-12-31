import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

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
      ),
    ],
    config: SyncConfig(conflictStrategy: strategy, conflictResolver: resolver),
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
  await db.outbox.enqueue(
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
    queued: (await db.outbox.take()).length,
    listed: (await engine.getUnresolvedConflicts()).length,
    row: (await db.select(db.testItems).getSingle()).name,
    unresolved: unresolved,
  );
}

void main() {
  // Unresolved conflicts stay queued for the next sync or manual decision.
  group('unresolved conflicts stay queued —', () {
    test('a resolution whose write did not go through stays queued: an '
        'autoPreserve merge on a network blip', () async {
      final r = await _push(strategy: ConflictStrategy.autoPreserve);

      expect(r.queued, 1);
      expect(r.row, 'My edit');
      expect(r.unresolved.single, contains('did not go through'));
    });

    test("a resolver's DeferResolution stays queued", () async {
      final r = await _push(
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

    test('the manual strategy without a resolver waits, as a deferred conflict '
        'does', () async {
      final r = await _push(strategy: ConflictStrategy.manual);

      expect(r.queued, 1);
      expect(r.listed, 1);
      expect(r.row, 'My edit');
      expect(r.unresolved, [
        'No conflict resolver provided for manual strategy',
        'Resolution deferred',
      ]);
    });
  });
}
