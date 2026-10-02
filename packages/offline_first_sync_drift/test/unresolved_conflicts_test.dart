// A conflict that waits for a decision is written down with the operation,
// so that an app that was closed — or crashed with the dialog open — knows
// after the restart which rows wait for the user, and can ask again.
import 'dart:async';

import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

const _kind = 'test_item';

/// Answers pushes with a conflict against [serverRow] while it is set, and
/// accepts everything once it is null.
class _Server implements TransportAdapter {
  Map<String, Object?>? serverRow = {
    'id': 'a',
    'name': 'theirs',
    'updated_at': '2026-05-02T00:00:00.000111Z',
  };

  /// When true, forced pushes fail.
  bool forceFails = false;

  int pushes = 0;

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushes++;
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(
            opId: op.opId,
            result: switch (serverRow) {
              final Map<String, Object?> row => PushConflict(
                serverData: row,
                serverTimestamp: DateTime.utc(2026, 5, 2, 0, 0, 0, 0, 111),
                serverVersion: 'v2',
              ),
              null => const PushSuccess(),
            },
          ),
      ],
    );
  }

  @override
  Future<PushResult> forcePush(Op op) async => forceFails
      ? PushError(TransportException.httpError(500))
      : PushSuccess(
          serverData: {
            ...(op as UpsertOp).payloadJson,
            'updated_at': '2026-05-03T00:00:00Z',
          },
        );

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
  late TestDatabase db;
  late _Server server;

  setUp(() {
    db = TestDatabase();
    server = _Server();
  });
  tearDown(() => db.close());

  SyncEngine<TestDatabase> engine({
    ConflictStrategy strategy = ConflictStrategy.manual,
    ConflictResolver? resolver,
  }) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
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
      ),
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Future<void> edit() => db.enqueue(
    UpsertOp.create(
      kind: _kind,
      id: 'a',
      opId: 'edit',
      payloadJson: const {
        'id': 'a',
        'name': 'mine',
        'updated_at': '2026-05-01T00:00:00Z',
      },
      baseUpdatedAt: DateTime.utc(2026, 5, 1),
      changedFields: const {'name'},
      localTimestamp: DateTime.utc(2026, 5, 1, 9),
    ),
  );

  test('a deferred conflict is still known to an engine started '
      'afterwards', () async {
    await edit();
    await engine(resolver: (_) async => const DeferResolution())
        .sync(pullKinds: const {});

    // The app starts again: a new engine on the same database.
    final restarted = engine();
    final conflict = (await restarted.getUnresolvedConflicts()).single;

    expect(conflict.opId, 'edit');
    expect(conflict.kind, _kind);
    expect(conflict.entityId, 'a');
    expect(conflict.operationType, OpType.upsert);
    expect(conflict.localData['name'], 'mine');
    expect(conflict.changedFields, {'name'});
    expect(conflict.localTimestamp, DateTime.utc(2026, 5, 1, 9));
    expect(conflict.serverData['name'], 'theirs');
    expect(conflict.serverTimestamp, DateTime.utc(2026, 5, 2, 0, 0, 0, 0, 111));
    expect(conflict.serverVersion, 'v2');

    final entry = (await restarted.getOutboxEntries()).single;
    expect(entry.hasUnresolvedConflict, isTrue);
    expect(entry.lastError, isNull, reason: 'a conflict is not an error');
  });

  test('a conflict whose dialog never answered is known after a '
      'restart', () async {
    await edit();
    final asked = Completer<void>();
    // The resolver waits for a user who closes the app instead.
    unawaited(
      engine(
        resolver: (_) {
          asked.complete();
          return Completer<ConflictResolution>().future;
        },
      ).sync(pullKinds: const {}),
    );
    await asked.future;

    final conflicts = await engine().getUnresolvedConflicts();

    expect(conflicts.map((c) => c.opId), ['edit']);
  });

  test('resuming asks again, against what the server has now', () async {
    await edit();
    await engine(resolver: (_) async => const DeferResolution())
        .sync(pullKinds: const {});

    final seen = <Conflict>[];
    final restarted = engine(
      resolver: (conflict) async {
        seen.add(conflict);
        return const AcceptClient();
      },
    );
    server.serverRow = {
      'id': 'a',
      'name': 'theirs, later',
      'updated_at': '2026-05-02T12:00:00Z',
    };
    final result = await restarted.resumeConflicts();

    expect(seen.single.serverData['name'], 'theirs, later');
    expect(result.stats.conflictsResolved, 1);
    expect(await restarted.getUnresolvedConflicts(), isEmpty);
    expect(await db.takeOutbox(), isEmpty);
  });

  test('resuming with nothing to resume sends nothing', () async {
    final result = await engine().resumeConflicts();

    expect(server.pushes, 0);
    expect(result.stats.pushed, 0);
  });

  test('a conflict the strategy resolved leaves nothing behind', () async {
    await edit();
    await engine(strategy: ConflictStrategy.autoPreserve)
        .sync(pullKinds: const {});

    expect(await engine().getUnresolvedConflicts(), isEmpty);
    expect(await db.select(db.syncOutboxMeta).get(), isEmpty);
  });

  test('a resolution whose forced push failed is a failure to retry, not a '
      'decision to wait for', () async {
    await edit();
    server.forceFails = true;
    await engine(strategy: ConflictStrategy.clientWins)
        .sync(pullKinds: const {});

    final e = engine();
    expect(await e.getUnresolvedConflicts(), isEmpty);
    final entry = (await e.getOutboxEntries()).single;
    expect(entry.hasUnresolvedConflict, isFalse);
    expect(entry.lastError, contains('push of the resolution'));
    expect(entry.tryCount, 0, reason: 'not the operation\'s fault');
  });
}
