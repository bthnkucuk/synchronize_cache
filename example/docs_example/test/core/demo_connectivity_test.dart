import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:docs_example/core/demo_connectivity.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_network.dart';

/// The network as the demo's sessions hear it: the platform's, with what
/// case L5 pretends merged in — installed at bootstrap over the platform
/// that was there, and read through the plugin's own `Connectivity`, as a
/// session's `NetworkSyncHandler` reads it.
void main() {
  late DemoConnectivity network;
  late FakeNetworkPlatform platform;

  setUp(() {
    final installed = installDemoNetwork();
    network = installed.demo;
    platform = installed.platform;
  });

  test('installed over the platform that was there, once: the plugin reads '
      'it, and a second install is the same', () {
    expect(ConnectivityPlatform.instance, same(network));
    expect(DemoConnectivity.installed, same(network));
    expect(DemoConnectivity.install(), same(network));
  });

  test("it says what the platform says — the network now, and a real drop's "
      'changes — through the plugin', () async {
    final heard = <List<ConnectivityResult>>[];
    final following = Connectivity().onConnectivityChanged.listen(heard.add);
    addTearDown(following.cancel);
    platform.now = const [ConnectivityResult.ethernet];

    expect(await Connectivity().checkConnectivity(), [
      ConnectivityResult.ethernet,
    ]);
    platform
      ..change(const [ConnectivityResult.none])
      ..change(const [ConnectivityResult.wifi]);
    await pumpEventQueue();

    expect(heard, [
      [ConnectivityResult.none],
      [ConnectivityResult.wifi],
    ]);
  });

  test('what the demo pretends is heard with it: offline, then the network '
      'as the platform has it now', () async {
    final heard = <List<ConnectivityResult>>[];
    final following = Connectivity().onConnectivityChanged.listen(heard.add);
    addTearDown(following.cancel);
    platform.now = const [ConnectivityResult.mobile];

    network.pretendOffline();
    await network.pretendBack();
    await pumpEventQueue();

    expect(heard, [
      [ConnectivityResult.none],
      [ConnectivityResult.mobile],
    ]);
    // Pretending tells the handlers, and changes nothing of the platform's.
    expect(await Connectivity().checkConnectivity(), [
      ConnectivityResult.mobile,
    ]);
  });

  test(
    "it follows the platform's changes only while somebody listens",
    () async {
      expect(platform.followed, isFalse);
      final following = Connectivity().onConnectivityChanged.listen((_) {});
      expect(platform.followed, isTrue);

      await following.cancel();
      expect(platform.followed, isFalse);
    },
  );

  test('whileOffline brings the network back a moment later — also when '
      'what it did meanwhile failed', () async {
    final heard = <List<ConnectivityResult>>[];
    final following = Connectivity().onConnectivityChanged.listen(heard.add);
    addTearDown(following.cancel);

    await expectLater(
      network.whileOffline<void>(() async => throw StateError('nope')),
      throwsStateError,
    );
    await pumpEventQueue();

    expect(heard, [
      [ConnectivityResult.none],
      [ConnectivityResult.wifi],
    ]);
  });
}
