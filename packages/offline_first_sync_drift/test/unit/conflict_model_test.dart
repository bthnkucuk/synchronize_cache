// What a conflict says about itself — which operation ran into it, whether
// the server's row is a tombstone — and what a preserving merge says about
// where each field came from.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _kind = 'test_item';

/// Answers every push with a conflict against [serverRow].
class _ConflictingTransport implements TransportAdapter {
  _ConflictingTransport(this.serverRow);

  final Map<String, Object?> serverRow;

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: [
      for (final op in ops)
        OpPushResult(
          opId: op.opId,
          result: PushConflict(
            serverData: serverRow,
            serverTimestamp: DateTime.utc(2026, 5, 2),
          ),
        ),
    ],
  );

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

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

void main() {
  group('Conflict', () {
    late TestDatabase db;

    setUp(() => db = TestDatabase());
    tearDown(() => db.close());

    Future<Conflict> conflictOf(Op op, Map<String, Object?> serverRow) async {
      Conflict? seen;
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: _ConflictingTransport(serverRow),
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
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (conflict) async {
            seen = conflict;
            return const DeferResolution();
          },
        ),
      );
      addTearDown(engine.dispose);
      await db.enqueue(op);
      await engine.sync(pullKinds: const {});
      return seen!;
    }

    test('of a delete says it is one', () async {
      final conflict = await conflictOf(
        DeleteOp.create(
          kind: _kind,
          id: 'a',
          baseUpdatedAt: DateTime.utc(2026, 5, 1),
        ),
        {'id': 'a', 'name': 'theirs', 'updated_at': '2026-05-02T00:00:00Z'},
      );

      expect(conflict.operationType, OpType.delete);
      expect(conflict.isDelete, isTrue);
      expect(conflict.localData, isEmpty);
      expect(conflict.isServerDeleted, isFalse);
      expect(conflict.serverDeletedAt, isNull);
    });

    test('of an edit against a row the server deleted says both', () async {
      final conflict = await conflictOf(
        UpsertOp.create(
          kind: _kind,
          id: 'a',
          payloadJson: const {'id': 'a', 'name': 'mine'},
          baseUpdatedAt: DateTime.utc(2026, 5, 1),
          changedFields: const {'name'},
        ),
        {
          'id': 'a',
          'name': 'created',
          'updated_at': '2026-05-02T00:00:00Z',
          'deleted_at': '2026-05-02T00:00:00Z',
        },
      );

      expect(conflict.operationType, OpType.upsert);
      expect(conflict.isDelete, isFalse);
      expect(conflict.isServerDeleted, isTrue);
      expect(conflict.serverDeletedAt, DateTime.utc(2026, 5, 2));
    });

    test('made by hand is an upsert against a live row unless it says '
        'otherwise', () {
      final base = Conflict(
        kind: _kind,
        entityId: 'a',
        opId: 'op',
        localData: const {'name': 'mine'},
        serverData: const {'name': 'theirs', 'deletedAt': 'not a date'},
        localTimestamp: DateTime.utc(2026),
        serverTimestamp: DateTime.utc(2026),
      );

      expect(base.operationType, OpType.upsert);
      expect(base.isDelete, isFalse);
      expect(
        base.isServerDeleted,
        isTrue,
        reason: 'the server row says it is deleted, in a form not read',
      );
      expect(base.serverDeletedAt, isNull);
    });
  });

  group('ConflictUtils.preservingMerge', () {
    test('an edit against a tombstone keeps the deletion and says so', () {
      final result = ConflictUtils.preservingMerge(
        {'id': 'a', 'title': 'mine', 'updated_at': '2026-05-01T00:00:00Z'},
        {
          'id': 'a',
          'title': 'created',
          'updated_at': '2026-05-02T00:00:00Z',
          'deleted_at': '2026-05-02T00:00:00Z',
        },
        changedFields: {'title'},
      );

      expect(result.data['deleted_at'], '2026-05-02T00:00:00Z');
      expect(result.data['title'], 'mine');
      expect(result.localFields, {'title'});
      expect(result.serverFields, {
        'deleted_at',
        'updated_at',
      }, reason: 'system fields taken from the server are named, not hidden');
    });

    test('names only the server fields that differ from the local ones', () {
      final result = ConflictUtils.preservingMerge(
        {'id': 'a', 'title': 'mine', 'body': 'same', 'tag': null},
        {
          'id': 'a',
          'title': 'theirs',
          'body': 'same',
          'tag': null,
          'extra': 'theirs only',
        },
        changedFields: {'title'},
      );

      expect(result.serverFields, {'extra'});
      expect(result.localFields, {'title'});
    });

    test('a server field taken over a different local value is named', () {
      final result = ConflictUtils.preservingMerge(
        {'id': 'a', 'title': 'mine', 'body': 'my body'},
        {'id': 'a', 'title': 'theirs', 'body': 'their body'},
        changedFields: {'title'},
      );

      expect(result.data['body'], 'their body');
      expect(result.serverFields, {'body'});
    });

    test('a version written two ways is the same version', () {
      final result = ConflictUtils.preservingMerge(
        {'id': 'a', 'title': 'mine', 'updated_at': '2026-05-01T12:00:00Z'},
        {
          'id': 'a',
          'title': 'theirs',
          'updated_at': '2026-05-01T12:00:00.000Z',
        },
        changedFields: {'title'},
      );

      expect(result.serverFields, isEmpty);
    });

    test('an autoPreserve merge reports the same fields', () async {
      final db = TestDatabase();
      addTearDown(db.close);
      MergeInfo? info;
      DataMergedEvent? merged;
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: _ConflictingTransport({
          'id': 'a',
          'name': 'created',
          'updated_at': '2026-05-02T00:00:00Z',
          'deleted_at': '2026-05-02T00:00:00Z',
        }),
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
      );
      addTearDown(engine.dispose);
      final sub = engine.events.listen((event) {
        if (event is DataMergedEvent) merged = event;
        if (event case ConflictResolvedEvent(
          resolution: AcceptMerged(:final mergeInfo),
        )) {
          info = mergeInfo;
        }
      });
      addTearDown(sub.cancel);
      await db.enqueue(
        UpsertOp.create(
          kind: _kind,
          id: 'a',
          payloadJson: const {
            'id': 'a',
            'name': 'mine',
            'updated_at': '2026-05-01T00:00:00Z',
          },
          baseUpdatedAt: DateTime.utc(2026, 5, 1),
          changedFields: const {'name'},
        ),
      );

      await engine.sync(pullKinds: const {});

      expect(merged!.serverFields, {'deleted_at', 'updated_at'});
      expect(info!.serverFields, {'deleted_at', 'updated_at'});
      expect(info!.localFields, {'name'});
    });
  });
}
