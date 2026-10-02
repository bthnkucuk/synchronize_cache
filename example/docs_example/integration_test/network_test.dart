/// The device's network on an iPhone simulator or an Android emulator:
/// connectivity_plus over the platform's `NWPathMonitor` or
/// `ConnectivityManager`, the demo's platform over it (`DemoConnectivity`,
/// as bootstrap installs it), and a session's `NetworkSyncHandler` hearing
/// both.
///
/// On a simulator a real drop cannot be made: the path is the Mac's, and
/// only switching the Mac's own network off would drop it. What can be
/// driven there is the demo's pretend path — case L5 — and what the
/// platform says by itself: that there is a network, and no loss where
/// there was none, also when the app comes back from the background (with
/// the Mac's side, as in `lifecycle_test.dart`). On an emulator the Mac's
/// side drops it for real — airplane mode, the app in front — which is
/// case L5's own path: the platform says the network went, and that it
/// came back.
library;

import 'dart:io' show Platform;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:docs_example/core/demo_connectivity.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/on_device.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // What was there before bootstrap: the plugin's platform.
  final plugin = ConnectivityPlatform.instance;
  final demo = DemoConnectivity.install();

  testWidgets(
    "the platform's network: connectivity_plus answers on the device, and "
    "the demo's platform sits over it",
    (tester) async {
      final now = await Connectivity().checkConnectivity();
      final first = await Connectivity().onConnectivityChanged.first.timeout(
        const Duration(seconds: 5),
      );
      say(
        'The platform: ${plugin.runtimeType} under '
        '${ConnectivityPlatform.instance.runtimeType}; checkConnectivity '
        '${now.map((r) => r.name).join(', ')}; the first word of its stream '
        '${first.map((r) => r.name).join(', ')}.',
      );

      expect(plugin, isNot(isA<DemoConnectivity>()));
      expect(ConnectivityPlatform.instance, same(demo));
      expect(now, isNot(contains(ConnectivityResult.none)));
      expect(now, isNotEmpty);
      expect(first, isNot(contains(ConnectivityResult.none)));
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  testWidgets('no loss, no catch-up: a session hears the platform and syncs nothing '
      'for a network that never went', (tester) async {
    final user = testUser('ios-c');
    final session = await openSession(user);
    addTearDown(session.close);
    await session.sync.live.setEnabled(enabled: false);
    final calls = CallTape(session);
    addTearDown(calls.close);
    final lifecycle = LifecycleTape();
    addTearDown(lifecycle.close);

    await Future<void>.delayed(const Duration(seconds: 3));
    final mac = MacSide.configured;
    var trip = 'no trip (no Mac side)';
    if (mac != null) {
      final left = DateTime.now();
      final id = await mac.trip(away: const Duration(seconds: 6));
      final resumed = await lifecycle.reached(
        AppLifecycleState.resumed,
        after: left,
      );
      await mac.steps(id);
      await Future<void>.delayed(const Duration(seconds: 3));
      trip =
          'a trip behind $otherApp (${lifecycle.since(left).join(' → ')}), '
          '${resumed == null ? 'never back' : 'back'}';
    }

    say(
      'On the platform\'s network for 3 s, then $trip: calls '
      '${calls.calls.isEmpty ? 'none' : calls.calls.map((c) => c.$1).join(', ')}.',
    );
    expect(calls.count(SyncService.networkBackRun), 0);
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets(
    "case L5 on the device: the demo's network drops, the other device "
    'writes, back — one "The network is back" brings it',
    (tester) async {
      final user = testUser('ios-c');
      final session = await openSession(user);
      addTearDown(session.close);
      // Only the catch-up may bring the other device's change.
      await session.sync.live.setEnabled(enabled: false);
      final calls = CallTape(session);
      addTearDown(calls.close);
      final other = await OtherDevice.of(user);

      demo.pretend(const [ConnectivityResult.mobile]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await demo.pretendBack();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // What the switch cost: no "The network is back". (The readings'
      // socket.io feed may connect in the same moment — on the emulator it
      // came after the session's first pull: its own catch-up, not the
      // network's.)
      final switched = [for (final (what, _) in calls.calls) what];
      final noLoss = calls.count(SyncService.networkBackRun);

      final id = 'net-${runStamp()}';
      final dropped = DateTime.now();
      await demo.whileOffline(
        () => other.putTodo(id, 'Written while the network was down'),
      );
      final run = await runOf(
        session,
        SyncService.networkBackRun,
        after: dropped,
      );
      final todo = await (session.db.select(
        session.db.todos,
      )..where((t) => t.id.equals(id))).getSingleOrNull();

      say(
        'Wi-Fi to mobile data and back, no loss: $noLoss "The network is '
        'back" (calls: ${switched.isEmpty ? 'none' : switched.join(', ')}). '
        'Dropped, '
        'the other device wrote a todo; back: '
        '${described(run, SyncService.networkBackRun)}; the todo is '
        '${todo == null ? 'not here' : 'here'}.',
      );
      expect(noLoss, 0);
      expect(run, isNotNull);
      expect(run!.failed, isFalse, reason: '${run.error}');
      expect(run.counts.news, greaterThanOrEqualTo(1));
      expect(todo, isNotNull);
      expect(calls.count(SyncService.networkBackRun), 1);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  testWidgets(
    "a real drop — the emulator's airplane mode, the app in front — is case "
    "L5's own path: the platform says the network went and came back, and "
    'one "The network is back" brings what the other device wrote meanwhile',
    (tester) async {
      final mac = MacSide.configured!;
      final user = testUser('ios-c');
      final session = await openSession(user);
      addTearDown(session.close);
      // Only the catch-up may bring the other device's change.
      await session.sync.live.setEnabled(enabled: false);
      final calls = CallTape(session);
      addTearDown(calls.close);
      final heard = <(List<ConnectivityResult>, DateTime)>[];
      final following = Connectivity().onConnectivityChanged.listen(
        (results) => heard.add((results, DateTime.now())),
      );
      addTearDown(following.cancel);
      final other = await OtherDevice.of(user);
      final prefix = 'drop-${runStamp()}';

      final dropped = DateTime.now();
      final drop = await mac.drop(
        away: const Duration(seconds: 8),
        writeAfter: const Duration(seconds: 3),
        write: other.seedTagsRequest(prefix, 1),
      );
      bool offline((List<ConnectivityResult>, DateTime) word) =>
          word.$1.every((result) => result == ConnectivityResult.none);
      final went = await eventually(
        () => heard.any(offline),
        timeout: const Duration(seconds: 15),
      );
      final wentAt = heard.where(offline).firstOrNull?.$2;
      final cameBack = await eventually(
        () =>
            wentAt != null &&
            heard.any((w) => !offline(w) && w.$2.isAfter(wentAt)),
        timeout: const Duration(seconds: 40),
      );
      final run = await runOf(
        session,
        SyncService.networkBackRun,
        after: dropped,
        timeout: const Duration(seconds: 40),
      );
      final steps = await mac.steps(drop);
      final wrote = steps
          .where((step) => step.step == 'the other device wrote')
          .firstOrNull;
      final tag = await (session.db.select(
        session.db.tags,
      )..where((t) => t.id.equals('$prefix-1'))).getSingleOrNull();
      final words = [
        for (final (results, at) in heard)
          '${results.map((r) => r.name).join('+')} at '
              '${at.toIso8601String().substring(11, 23)}',
      ];

      say('The drop: ${steps.join('; ')}.');
      say(
        'connectivity_plus said: ${words.join(' → ')}; calls since the drop: '
        '${calls.calls.map((c) => c.$1).join(', ')}; '
        '${described(run, SyncService.networkBackRun)}'
        '${run == null || wentAt == null ? '' : ', started ${run.startedAt.difference(heard.lastWhere((w) => !offline(w) && w.$2.isAfter(wentAt)).$2).inMilliseconds.abs()} ms from the first word of a network'}; '
        'the tag written while the network was down is '
        '${tag == null ? 'not here' : 'here'}.',
      );
      expect(went, isTrue, reason: 'the platform says the network went');
      expect(cameBack, isTrue, reason: 'and that it came back');
      expect(wrote?.ok, isTrue, reason: 'the other device wrote: $wrote');
      expect(run, isNotNull, reason: 'a run named "The network is back"');
      expect(run!.failed, isFalse, reason: '${run.error}');
      expect(run.counts.news, greaterThanOrEqualTo(1));
      expect(tag, isNotNull);
      expect(calls.count(SyncService.networkBackRun), 1);
    },
    skip: !Platform.isAndroid || MacSide.configured == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
