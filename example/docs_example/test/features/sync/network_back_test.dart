import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:docs_example/core/demo_connectivity.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncTrigger;

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_network.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// Case L5: the wake listener's `NetworkSyncHandler` in the demo's sync, as
/// a session builds it, through the plugin's `Connectivity` over the demo's
/// platform (`DemoConnectivity` — installed here over a platform of the
/// test's, as bootstrap installs it over the plugin's). The network back
/// after a loss: one sync of the service's own, named "The network is
/// back"; a change of network with no loss before it costs nothing; a real
/// drop — the platform's own `none`, then `wifi` — goes through the same
/// handler; and every session on the page hears it.
void main() {
  late FakeBackend backend;
  late AppDatabase db;
  late String authorization;
  late DemoConnectivity network;
  late FakeNetworkPlatform platform;

  setUp(() async {
    final installed = installDemoNetwork();
    network = installed.demo;
    platform = installed.platform;
    backend = FakeBackend();
    // Closed last: after every sync over it.
    db = createTestDatabase();
    addTearDown(db.close);
    authorization = await signIn(backend, 'alice');
  });

  /// A session's sync on [device] that follows the network — started, after
  /// the first sync of its database (a full resync).
  Future<TestSync> open({
    AppDatabase? database,
    String device = 'A',
    bool followNetwork = true,
  }) async {
    final harness = TestSync(
      database ?? db,
      backend,
      authorization: authorization,
      device: device,
      connectivity: followNetwork ? Connectivity() : null,
    );
    addTearDown(harness.close);
    await harness.sync.sync();
    await harness.sync.start();
    return harness;
  }

  List<String> callsOf(SyncService sync) {
    final calls = <String>[];
    final following = sync.calls.listen((note) {
      if (!note.ended) calls.add(note.what);
    });
    addTearDown(following.cancel);
    return calls;
  }

  void writeElsewhere(String id) => backend.write('todos', {
    'id': id,
    'title': 'Written while the network was down',
    'completed': false,
    'priority': 3,
  }, userId: 'alice');

  Future<Todo?> rowOf(String id, [AppDatabase? database]) {
    final on = database ?? db;
    return (on.select(
      on.todos,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  bool caughtUp(TestSync harness) =>
      harness.sync.value.lastSync?.what == SyncService.networkBackRun;

  test('the network back after a loss: one sync named "The network is back" '
      'brings what another device wrote meanwhile, and the sync log says '
      'why', () async {
    final harness = await open();
    final calls = callsOf(harness.sync);

    await network.whileOffline(() async => writeElsewhere('offline-1'));
    await until(() => caughtUp(harness));

    expect(calls, [SyncService.networkBackRun]);
    expect(await rowOf('offline-1'), isNotNull);
    harness.runs!.flush();
    final run = harness.runs!.value.runs.first;
    expect(runTitle(run), 'The network is back');
    expect(run.trigger, SyncTrigger.auto);
    expect((run.push, run.pull), (true, true));
    expect(run.counts.news, 1);
    expect(
      runCause(run),
      startsWith('The network came back after it was lost'),
    );
    expect(
      harness.sync.value.lastSync!.headline,
      startsWith('The network is back — 0 sent, 1 received'),
    );
  });

  test("a real drop goes through the same handler: the platform's own "
      'offline, then online', () async {
    final harness = await open();
    final calls = callsOf(harness.sync);

    platform.change(const [ConnectivityResult.none]);
    writeElsewhere('offline-2');
    platform.change(const [ConnectivityResult.wifi]);
    await until(() => caughtUp(harness));

    expect(calls, [SyncService.networkBackRun]);
    expect(await rowOf('offline-2'), isNotNull);
  });

  test('a change of network with no loss before it costs nothing: Wi-Fi to '
      'mobile data, and back', () async {
    final harness = await open();
    final calls = callsOf(harness.sync);

    network.pretend(const [ConnectivityResult.mobile]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await network.pretendBack();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(calls, isEmpty);
  });

  test('every session on the page hears the network: two devices each catch '
      'up', () async {
    final other = createTestDatabase();
    addTearDown(other.close);
    final a = await open();
    final b = await open(database: other, device: 'B');

    await network.whileOffline(() async => writeElsewhere('offline-3'));
    await until(() => caughtUp(a) && caughtUp(b));

    expect(await rowOf('offline-3'), isNotNull);
    expect(await rowOf('offline-3', other), isNotNull);
  });

  test("a catch-up that fails goes where the service's other failures go: "
      "the log's error line, the pill, the run", () async {
    final harness = await open();
    backend.reachable = false;

    await network.whileOffline(() async {});
    await until(() => harness.sync.value.activity == SyncActivity.failed);

    expect(harness.lines, contains(startsWith('The network is back failed:')));
    harness.runs!.flush();
    final run = harness.runs!.value.runs.first;
    expect(runTitle(run), 'The network is back');
    expect(run.failed, isTrue);
  });

  test('a session that starts without a network catches up when the first '
      'connection comes', () async {
    platform.now = const [ConnectivityResult.none];
    final harness = await open();
    final calls = callsOf(harness.sync);
    writeElsewhere('offline-4');

    platform.change(const [ConnectivityResult.wifi]);
    await until(() => caughtUp(harness));

    expect(calls, [SyncService.networkBackRun]);
    expect(await rowOf('offline-4'), isNotNull);
  });

  test("a session that does not follow the network — a test's, unless it "
      'says — is not woken by it', () async {
    final harness = await open(followNetwork: false);
    final calls = callsOf(harness.sync);

    await network.whileOffline(() async => writeElsewhere('offline-5'));
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(calls, isEmpty);
    expect(platform.followed, isFalse);
  });

  test("closed, the session stops following the network — and the demo's "
      "platform the plugin's, with nobody listening", () async {
    final harness = await open();
    expect(platform.followed, isTrue);
    final calls = callsOf(harness.sync);

    await harness.close();
    await network.whileOffline(() async {});
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(calls, isEmpty);
    expect(platform.followed, isFalse);
  });
}
