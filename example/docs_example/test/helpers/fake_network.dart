import 'dart:async';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:docs_example/core/demo_connectivity.dart';

/// The platform's network in a test — what connectivity_plus's plugin is in
/// the app (on the web `navigator.onLine` and the window's `online` /
/// `offline` events), which a VM test has none of: online until the test
/// says otherwise ([change]).
final class FakeNetworkPlatform extends ConnectivityPlatform {
  /// What [checkConnectivity] answers: the network now.
  List<ConnectivityResult> now = const [ConnectivityResult.wifi];

  final _changes = StreamController<List<ConnectivityResult>>.broadcast();

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => now;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => _changes.stream;

  /// The platform reports [results]: a real drop, or the network back.
  void change(List<ConnectivityResult> results) {
    now = results;
    _changes.add(results);
  }

  /// Whether anybody follows what it reports.
  bool get followed => _changes.hasListener;
}

/// What bootstrap does, over a [FakeNetworkPlatform] instead of the
/// plugin's: the demo's platform installed over it — a fresh one, also when
/// a test before installed one.
({DemoConnectivity demo, FakeNetworkPlatform platform}) installDemoNetwork() {
  final platform = FakeNetworkPlatform();
  ConnectivityPlatform.instance = platform;
  return (demo: DemoConnectivity.install(), platform: platform);
}
