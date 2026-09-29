// A run that fails ends with a SyncErrorEvent instead of a SyncCompleted; it
// names the run (`runId`) and the kind, so that an app can close the run it
// opened on SyncRunStarted. The docs app ran its own automatic-sync timer
// because an engine-started run that failed could not be matched (package
// gap of 2026-09-28).
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';
import 'fixtures/versioned_server.dart';

const _kind = 'test_item';
const _cardKind = 'card';

/// A server of `test_item` rows (it has no cards) whose pulls of [failing]
/// kinds fail like a dropped connection.
class _Server extends VersionedServer {
  final Set<String> failing = {};

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    if (failing.contains(kind)) {
      throw const NetworkException('connection lost');
    }
    if (kind != _kind) return const PullPage(items: []);
    return super.pull(
      kind: kind,
      updatedSince: updatedSince,
      pageSize: pageSize,
      pageToken: pageToken,
      afterId: afterId,
      includeDeleted: includeDeleted,
    );
  }
}

void main() {
  late TestDatabase db;
  late _Server server;
  late List<SyncEvent> events;

  setUp(() {
    db = TestDatabase();
    server = _Server();
    events = [];
  });

  tearDown(() => db.close());

  SyncEngine<TestDatabase> engine() {
    final e = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [
        SyncableTable<TestItem>(
          kind: _kind,
          table: db.testItems,
          fromJson: TestItem.fromJson,
          toJson: (e) => e.toJson(),
          toInsertable: (e) => e.toInsertable(),
          getId: (e) => e.id,
          getUpdatedAt: (e) => e.updatedAt,
        ),
        SyncableTable<Card>(
          kind: _cardKind,
          table: db.cards,
          fromJson: Card.fromJson,
          toJson: (c) => c.toJson(),
          toInsertable: (c) => c.toInsertable(),
          getId: (c) => c.id,
          getUpdatedAt: (c) => c.updatedAt,
        ),
      ],
    );
    final sub = e.events.listen(events.add);
    addTearDown(() async {
      await sub.cancel();
      e.dispose();
    });
    return e;
  }

  List<SyncRunStarted> started() => events.whereType<SyncRunStarted>().toList();
  List<SyncErrorEvent> errors() => events.whereType<SyncErrorEvent>().toList();

  test(
    'the failure of a run of one kind names that run and that kind',
    () async {
      final e = engine();
      await e.sync(); // the full resync of a new database
      server.failing.add(_cardKind);

      await expectLater(e.sync(), throwsA(isA<SyncException>()));
      await pumpEventQueue();

      final cardRun = started().lastWhere(
        (run) => run.kinds.contains(_cardKind),
      );
      final error = errors().single;
      expect(error.runId, cardRun.runId);
      expect(error.kind, _cardKind);
      expect(error.phase, SyncPhase.pull);
      expect(
        events.whereType<SyncCompleted>().where(
          (c) => c.runId == cardRun.runId,
        ),
        isEmpty,
        reason: 'the error ends that run',
      );
      // The other kind's run of the same sync() completed.
      final itemRun = started().lastWhere((run) => run.kinds.contains(_kind));
      expect(
        events.whereType<SyncCompleted>().map((c) => c.runId),
        contains(itemRun.runId),
      );
    },
  );

  test('the failure of a full resync names its run, and the kind it was '
      'pulling', () async {
    final e = engine();
    server.failing.add(_cardKind);

    await expectLater(e.fullResync(), throwsA(isA<SyncException>()));
    await pumpEventQueue();

    final run = started().single;
    expect(run.kinds, {_kind, _cardKind});
    final error = errors().single;
    expect(error.runId, run.runId);
    expect(error.kind, _cardKind);
  });

  test('a pulled row that cannot be stored is reported with its kind and '
      'the run it arrived in', () async {
    server
      ..writeAsAnotherDevice('good', {'name': 'fine'})
      ..writeAsAnotherDevice('bad', {'name': null});
    final e = engine();

    await e.sync(pushKinds: const {}, pullKinds: {_kind});
    await pumpEventQueue();

    final error = errors().single;
    expect(error.error, isA<ParseException>());
    expect(error.kind, _kind);
    // A new database: its first sync that pulls is a full resync, one run.
    expect(error.runId, started().single.runId);
  });

  test('a SyncErrorEvent made by hand names neither', () {
    final event = SyncErrorEvent(SyncPhase.push, 'boom');
    expect(event.runId, isNull);
    expect(event.kind, isNull);
  });
}
