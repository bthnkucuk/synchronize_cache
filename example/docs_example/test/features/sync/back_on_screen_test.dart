import 'dart:async';
import 'dart:convert';

import 'package:docs_example/core/app_away.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/sync_leadership.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncTrigger;

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/fake_leadership.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// Case L4: the wake listener's `AppLifecycleSyncHandler` in the demo's
/// sync, as a session builds it. Back on screen, one sync of the service's
/// own catches up — named for its cause, so the sync log's run says "Back on
/// screen"; hidden, the service's own automatic sync waits (the handler has
/// no interval: the timer is the service's), and the catch-up starts it
/// again; a glance away (inactive) costs nothing. Through the real binding,
/// as a browser tab hidden and shown again reports it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late AppDatabase db;
  late String authorization;

  setUp(() async {
    backend = FakeBackend();
    // Closed last: after every sync over it.
    db = createTestDatabase();
    addTearDown(db.close);
    authorization = await signIn(backend, 'alice');
  });

  /// A session's sync on device A that follows the lifecycle — started,
  /// after the first sync of its database (a full resync).
  Future<TestSync> open({
    bool followLifecycle = true,
    SyncLeadership? leadership,
  }) async {
    final harness = TestSync(
      db,
      backend,
      authorization: authorization,
      device: 'A',
      followLifecycle: followLifecycle,
      leadership: leadership,
    );
    addTearDown(harness.close);
    await harness.sync.sync();
    await harness.sync.start();
    return harness;
  }

  /// The calls [sync] makes from now on, by name, as they start.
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
    'title': 'Written while the app was away',
    'completed': false,
    'priority': 3,
  }, userId: 'alice');

  Future<Todo?> rowOf(String id) =>
      (db.select(db.todos)..where((t) => t.id.equals(id))).getSingleOrNull();

  test(
    'back on screen: one sync named "Back on screen" brings what another '
    'device wrote while the app was away, and the sync log says why',
    () async {
      final harness = await open();
      final calls = callsOf(harness.sync);

      await whileAway(() async => writeElsewhere('away-1'));
      await until(
        () => harness.sync.value.lastSync?.what == SyncService.backOnScreenRun,
      );

      expect(calls, [SyncService.backOnScreenRun]);
      expect(await rowOf('away-1'), isNotNull);
      harness.runs!.flush();
      final run = harness.runs!.value.runs.first;
      expect(runTitle(run), 'Back on screen');
      expect(run.trigger, SyncTrigger.auto);
      expect((run.push, run.pull), (true, true));
      expect(run.counts.news, 1);
      expect(
        runCause(run),
        startsWith('The app came back on screen, and caught up'),
      );
      expect(
        harness.sync.value.lastSync!.headline,
        startsWith('Back on screen — 0 sent, 1 received'),
      );
    },
  );

  // The app's default: live updates on. The feed's listener closes its
  // socket while the app is hidden and catches up when it is back — a run
  // of its own after the handler's.
  test('with live updates on, back on screen: "Back on screen" brings the '
      "change, and the feed's own catch-up after it reconnects finds nothing "
      'left', () async {
    final sockets = <FakeFeedChannel>[];
    final harness = TestSync(
      db,
      backend,
      authorization: authorization,
      device: 'A',
      followLifecycle: true,
      connectLiveFeed: (_) {
        final socket = FakeFeedChannel();
        sockets.add(socket);
        scheduleMicrotask(
          () => socket.emit(jsonEncode({'type': 'hello', 'clients': 1})),
        );
        return socket;
      },
    );
    addTearDown(harness.close);
    await harness.sync.sync();
    await harness.sync.start();
    await until(
      () => harness.sync.value.lastSync?.what == SyncService.catchUpRun,
    );
    final calls = callsOf(harness.sync);

    await whileAway(() async => writeElsewhere('away-live'));
    await until(() => calls.contains(SyncService.catchUpRun));
    await until(() => !harness.sync.value.isSyncing);

    expect(sockets, hasLength(2), reason: 'closed while away, opened again');
    expect(sockets.first.closed, isTrue);
    expect(calls, [SyncService.backOnScreenRun, SyncService.catchUpRun]);
    expect(await rowOf('away-live'), isNotNull);
    harness.runs!.flush();
    final runs = harness.runs!.value.runs;
    final back = runs.firstWhere(
      (run) => run.what == SyncService.backOnScreenRun,
    );
    final reconnected = runs.firstWhere(
      (run) => run.what == SyncService.catchUpRun,
    );
    expect(back.counts.news, 1);
    expect(reconnected.counts.news, 0);
    expect(reconnected.startedAt.isAfter(back.startedAt), isTrue);
  });

  test('hidden, the automatic sync waits — no run while away, no countdown — '
      'and the catch-up starts it again', () async {
    final harness = await open();
    await harness.sync.setAutoSync(
      const AutoSyncSettings(
        enabled: true,
        interval: Duration(milliseconds: 200),
      ),
    );
    final calls = callsOf(harness.sync);
    DateTime? startedWhileAway = DateTime(0);

    await whileAway(() async {
      startedWhileAway = harness.sync.value.autoSyncStartedAt;
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    // The catch-up is called as the app comes back, before anything else.
    final back = calls.indexOf(SyncService.backOnScreenRun);
    await until(() => harness.sync.value.autoSyncStartedAt != null);
    await until(() => calls.skip(back + 1).contains(SyncService.autoSyncRun));

    expect(startedWhileAway, isNull, reason: 'no countdown while away');
    expect(back, isNonNegative);
    expect(
      calls.take(back),
      isEmpty,
      reason: '1.1 s away at 200 ms: today five automatic syncs',
    );
  });

  test('a session that starts off screen — a tab opened in the background — '
      'starts no automatic sync until it is shown, and then catches up '
      'first', () async {
    await SyncSettings(db).setAutoSync(
      const AutoSyncSettings(
        enabled: true,
        interval: Duration(milliseconds: 200),
      ),
    );
    final binding = WidgetsBinding.instance
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    final harness = TestSync(
      db,
      backend,
      authorization: authorization,
      device: 'A',
      settings: true,
      followLifecycle: true,
    );
    addTearDown(harness.close);
    final calls = callsOf(harness.sync);

    await harness.sync.start();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(harness.sync.value.autoSync.enabled, isTrue);
    expect(harness.sync.value.autoSyncStartedAt, isNull);
    expect(calls, isNot(contains(SyncService.autoSyncRun)));

    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final back = calls.indexOf(SyncService.backOnScreenRun);
    await until(() => calls.skip(back + 1).contains(SyncService.autoSyncRun));
    expect(back, isNonNegative);
  });

  test('a glance away — inactive, and back — is on screen: no sync, and the '
      'automatic sync keeps its timer', () async {
    final harness = await open();
    await harness.sync.setAutoSync(
      const AutoSyncSettings(enabled: true, interval: Duration(minutes: 1)),
    );
    final started = harness.sync.value.autoSyncStartedAt;
    final calls = callsOf(harness.sync);

    await glanceAway();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(calls, isEmpty);
    expect(harness.sync.value.autoSyncStartedAt, started);
  });

  test("a catch-up that fails goes where the service's other failures go: "
      "the log's error line, the pill, the run", () async {
    final harness = await open();
    backend.reachable = false;

    await whileAway(() async {});
    await until(() => harness.sync.value.activity == SyncActivity.failed);

    expect(harness.lines, contains(startsWith('Back on screen failed:')));
    harness.runs!.flush();
    final run = harness.runs!.value.runs.first;
    expect(runTitle(run), 'Back on screen');
    expect(run.failed, isTrue);
  });

  test("a session that does not follow the lifecycle — a test's, unless it "
      'says — is not woken by it', () async {
    final harness = await open(followLifecycle: false);
    final calls = callsOf(harness.sync);

    await whileAway(() async => writeElsewhere('away-2'));
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(calls, isEmpty);
    expect(await rowOf('away-2'), isNull);
  });

  test('closed, the session lets go of the binding: away and back after it '
      'closed wakes nothing', () async {
    final harness = await open();
    final calls = callsOf(harness.sync);
    await harness.close();

    await whileAway(() async {});
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(calls, isEmpty);
  });

  test('in a tab that follows, back on screen asks the tab that runs the '
      'sync, which catches up: the shared database has the change', () async {
    final tabs = FakeLeadershipGroup();
    // Only the follower hears the binding here: in a browser the two tabs
    // each have their own, and only the one shown again comes back.
    final lead = await open(followLifecycle: false, leadership: tabs.member());
    final follows = await open(leadership: tabs.member());
    final leadCalls = callsOf(lead.sync);
    final followCalls = callsOf(follows.sync);
    expect(follows.sync.value.follower, isTrue);

    await whileAway(() async => writeElsewhere('away-3'));
    await until(
      () => lead.sync.value.lastSync?.what == SyncService.backOnScreenRun,
    );

    expect(followCalls, isEmpty, reason: 'a tab that follows sends nothing');
    expect(leadCalls, [SyncService.backOnScreenRun]);
    expect(await rowOf('away-3'), isNotNull);
  });
}
