/// The device's network on an iPhone simulator: connectivity_plus over the
/// platform's `NWPathMonitor`, the demo's platform over it
/// (`DemoConnectivity`, as bootstrap installs it), and a session's
/// `NetworkSyncHandler` hearing both.
///
/// A real drop cannot be made from here: on a simulator the path is the
/// Mac's, and only switching the Mac's own network off would drop it (on a
/// phone: airplane mode, Wi-Fi off). What can be driven is the demo's
/// pretend path — case L5 — and what the platform says by itself: that
/// there is a network, and no loss where there was none, also when the app
/// comes back from the background (with the Mac's side, as in
/// `lifecycle_test.dart`).
library;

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
  // What was there before bootstrap: the plugin's platform on iOS.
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
    const user = 'ios-c';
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
          'a trip behind Safari (${lifecycle.since(left).join(' → ')}), '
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
      const user = 'ios-c';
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
      final noLoss = calls.calls.length;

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
        'Wi-Fi to mobile data and back, no loss: $noLoss calls. Dropped, '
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
}
