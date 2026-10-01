import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/socket_io_test_server.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// Case L6: the readings' live updates over socket.io in the demo's sync, as
/// a session builds it — the session's `SyncService` follows the backend's
/// `/socket_io/` (here: its `SocketIoFeed` over the backend in memory) for
/// the readings, which an engine of their own pulls. A wake pulls them as a
/// call named "Live update (socket.io)", and the sync log tells that run;
/// the pull never stands in for the database's full resync; the airplane
/// switch and the panel's switch cut the connection.
void main() {
  // The listener follows the app's lifecycle through the binding.
  TestWidgetsFlutterBinding.ensureInitialized();
  SocketIoTestServer.realHttp();

  late FakeBackend backend;
  late SocketIoTestServer server;
  late AppDatabase db;
  late String authorization;

  setUp(() async {
    backend = FakeBackend();
    server = await SocketIoTestServer.start(backend);
    addTearDown(server.close);
    // Closed last: after every sync over it.
    db = createTestDatabase();
    addTearDown(db.close);
    authorization = await signIn(backend, 'alice');
  });

  /// A session's sync on device A whose readings are woken over socket.io,
  /// with `/ws` off — started; [firstSync] runs the first sync of its
  /// database (a full resync) before it starts.
  Future<TestSync> open({bool firstSync = true}) async {
    final harness = TestSync(
      db,
      backend,
      authorization: authorization,
      device: 'A',
      backendUrl: server.url,
      socketIo: true,
    );
    addTearDown(harness.close);
    if (firstSync) await harness.sync.sync();
    await harness.sync.start();
    return harness;
  }

  List<SyncCallNote> callsOf(SyncService sync) {
    final calls = <SyncCallNote>[];
    final following = sync.calls.listen(calls.add);
    addTearDown(following.cancel);
    return calls;
  }

  void readingElsewhere(String id, {String device = 'LAB'}) =>
      backend.write('readings', {
        'id': id,
        'sensor': 'thermometer',
        'value': 21.5,
        'taken_at': '2026-10-01T12:00:00.000Z',
        'device_id': device,
      }, userId: 'alice');

  Future<Reading?> readingOf(String id) =>
      (db.select(db.readings)..where((r) => r.id.equals(id))).getSingleOrNull();

  bool connected(TestSync harness) =>
      harness.sync.socketIo?.link.value.state == WakeLinkState.connected;

  /// The finished run of the sync log named [what].
  Future<SyncRun> runOf(TestSync harness, String what) async {
    SyncRun? found;
    await until(() {
      harness.runs!.flush();
      found = harness.runs!.value.runs
          .where((run) => run.what == what && !run.running)
          .firstOrNull;
      return found != null;
    });
    return found!;
  }

  test('another device writes a reading: socket.io wakes the readings, and '
      'a call of the service\'s own, "Live update (socket.io)", pulls it '
      'into this user\'s database — a run of the sync log by that name, 1 '
      'received', () async {
    final harness = await open();
    final calls = callsOf(harness.sync);
    await until(() => connected(harness));
    await until(
      () => calls.any(
        (note) => note.what == SyncService.socketIoCatchUpRun && note.ended,
      ),
    );

    readingElsewhere('r1');
    await until(
      () => calls.any(
        (note) => note.what == SyncService.socketIoUpdateRun && note.ended,
      ),
    );

    final note = calls.firstWhere(
      (note) => note.what == SyncService.socketIoUpdateRun,
    );
    expect(note.trigger, SyncTrigger.wake);
    expect(note.kinds, {'readings'});
    expect((await readingOf('r1'))?.deviceId, 'LAB');
    final run = await runOf(harness, SyncService.socketIoUpdateRun);
    expect(run.kinds, {'readings'});
    expect((run.push, run.pull), (false, true));
    expect(run.counts.received, 1);
    expect(run.failed, isFalse);
    expect(runTitle(run), 'Live update (socket.io)');
    expect(runCause(run), startsWith('The server said, over socket.io,'));
    expect(
      [for (final op in run.operations) '${op.kind}/${op.entityId}'],
      ['readings/r1'],
    );
    expect(harness.sync.value.lastSync?.what, SyncService.socketIoUpdateRun);
    // The readings are not the session's engine's: it still syncs its own.
    expect(harness.sync.kinds, isNot(contains('readings')));
    expect(harness.sync.socketIoKinds, {'readings'});
  });

  test("a wake of this device's own reading pulls nothing", () async {
    final harness = await open();
    final calls = callsOf(harness.sync);
    await until(
      () => calls.any(
        (note) => note.what == SyncService.socketIoCatchUpRun && note.ended,
      ),
    );

    readingElsewhere('mine', device: 'A');
    await until(
      () => harness.lines.any(
        (line) => line.startsWith("Woken by this device's own change"),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(
      calls.where((note) => note.what == SyncService.socketIoUpdateRun),
      isEmpty,
    );
  });

  test('on a database that never finished a full sync, the readings wait '
      "for the session's: their catch-up runs after it, and their engine "
      'runs no full resync of its own — the gate\'s markers are the '
      "database's", () async {
    readingElsewhere('before');
    final harness = await open(firstSync: false);
    final calls = callsOf(harness.sync);
    final events = <SyncEvent>[];
    final following = harness.sync.events.listen(events.add);
    addTearDown(following.cancel);
    await until(() => connected(harness));
    await until(
      () => harness.lines.any(
        (line) => line.contains('waits for this device\'s first full sync'),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(
      calls.where((note) => note.what == SyncService.socketIoCatchUpRun),
      isEmpty,
    );
    expect(await CursorService(db).getLastFullResync(), isNull);

    // The session's first sync: its full resync, then the readings.
    await harness.sync.sync();
    await until(
      () => calls.any(
        (note) => note.what == SyncService.socketIoCatchUpRun && note.ended,
      ),
    );

    expect(await readingOf('before'), isNotNull);
    expect(await CursorService(db).getLastFullResync(), isNotNull);
    final started = events.whereType<SyncRunStarted>().toList();
    final readingsRuns = started.where((run) => run.kinds.contains('readings'));
    expect(readingsRuns, isNotEmpty);
    expect(
      readingsRuns.every((run) => run.kinds.length == 1 && !run.push),
      isTrue,
      reason: 'a pull of the readings, never a full resync',
    );
    expect(
      started.where((run) => run.kinds.length > 1),
      everyElement(
        predicate<SyncRunStarted>((run) => !run.kinds.contains('readings')),
      ),
      reason: "the full resync is the session's engine's",
    );
  });

  test('two devices of the user — two windows on the page — each have a '
      'feed of their own: a reading device A sent reaches device B over '
      "socket.io, and A pulls nothing for its own", () async {
    final a = await open();
    final dbOfB = createTestDatabase();
    addTearDown(dbOfB.close);
    final b = TestSync(
      dbOfB,
      backend,
      authorization: await signIn(backend, 'alice'),
      device: 'B',
      backendUrl: server.url,
      socketIo: true,
    );
    addTearDown(b.close);
    await b.sync.sync();
    await b.sync.start();
    final callsOfA = callsOf(a.sync);
    final callsOfB = callsOf(b.sync);
    await until(() => connected(a) && connected(b));
    expect(server.feed.clientCountOf('alice'), 2);
    await until(
      () => [callsOfA, callsOfB].every(
        (calls) => calls.any(
          (note) => note.what == SyncService.socketIoCatchUpRun && note.ended,
        ),
      ),
    );

    // What device A's batch send stores on the server.
    readingElsewhere('sent-by-a', device: 'A');
    await until(
      () => callsOfB.any(
        (note) => note.what == SyncService.socketIoUpdateRun && note.ended,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final onB = await (dbOfB.select(
      dbOfB.readings,
    )..where((r) => r.id.equals('sent-by-a'))).getSingleOrNull();
    expect(onB?.deviceId, 'A');
    expect(
      callsOfA.where((note) => note.what == SyncService.socketIoUpdateRun),
      isEmpty,
    );
  });

  test('the airplane switch cuts it: off, the server loses the app and no '
      'handshake gets through; on, it connects again', () async {
    final harness = await open();
    await until(() => connected(harness));
    final upgrades = server.upgrades;

    harness.sync.network.online = false;
    await until(() => server.feed.clientCountOf('alice') == 0);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(server.upgrades, upgrades);
    expect(connected(harness), isFalse);

    harness.sync.network.online = true;
    await until(() => connected(harness), timeout: const Duration(seconds: 8));
    expect(server.feed.clientCountOf('alice'), 1);
  });

  test("the panel's live updates switch is this feed's too: off, it lets "
      'go of the socket; on, it connects again', () async {
    final harness = await open();
    await until(() => connected(harness));

    await harness.sync.setLiveUpdates(enabled: false);
    await until(() => server.feed.clientCountOf('alice') == 0);
    expect(harness.sync.socketIo!.enabled, isFalse);

    await harness.sync.setLiveUpdates(enabled: true);
    await until(() => connected(harness));
  });
}
