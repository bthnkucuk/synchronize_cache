import 'dart:async';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';

/// The network as the demo's sessions hear it — the `NetworkSyncHandler` of
/// each, through connectivity_plus's `Connectivity`: the platform's (on the
/// web `navigator.onLine` and the window's `online` / `offline` events),
/// with what the demo pretends merged in, so case L5 and its scenario can
/// drop the network and bring it back without touching the machine's.
///
/// Installed once, at bootstrap, over the platform that was there — the web
/// plugin registers itself before `main` — and before any session is built:
/// a handler subscribes to the platform's stream when it starts. A real drop
/// (Wi-Fi off and on, DevTools → Network → Offline) goes through it as it
/// is.
///
/// The browser's network is every window's: every session on the page
/// hears what this says, as each hears a real drop. It is not the Lab's
/// airplane switch (`NetworkSwitch`), which is one device's and stops its
/// requests; pretending stops nothing — it only tells the handlers.
final class DemoConnectivity extends ConnectivityPlatform {
  new _(this._platform);

  /// Installs the demo's platform over the one there is now — once — and
  /// returns it.
  static DemoConnectivity install() {
    final current = ConnectivityPlatform.instance;
    if (current is DemoConnectivity) return current;
    return ConnectivityPlatform.instance = DemoConnectivity._(current);
  }

  /// The demo's platform, once it was installed; `null` before — a test
  /// that did not install it.
  static DemoConnectivity? get installed =>
      switch (ConnectivityPlatform.instance) {
        final DemoConnectivity demo => demo,
        _ => null,
      };

  /// How long the network stays away in [whileOffline] after what was done
  /// meanwhile: a moment.
  static const away = Duration(milliseconds: 500);

  /// The platform that was there.
  final ConnectivityPlatform _platform;

  StreamSubscription<List<ConnectivityResult>>? _following;

  /// What the platform says and what the demo pretends, as one stream — the
  /// platform's followed while anybody listens.
  late final StreamController<List<ConnectivityResult>> _changes =
      StreamController.broadcast(
        onListen: () => _following = _platform.onConnectivityChanged.listen(
          _changes.add,
          onError: _changes.addError,
        ),
        onCancel: () {
          unawaited(_following?.cancel());
          _following = null;
        },
      );

  @override
  Future<List<ConnectivityResult>> checkConnectivity() =>
      _platform.checkConnectivity();

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => _changes.stream;

  /// Says [results] as if the platform had.
  void pretend(List<ConnectivityResult> results) => _changes.add(results);

  /// The network dropped — as far as the handlers can tell.
  void pretendOffline() => pretend(const [ConnectivityResult.none]);

  /// The network is back: what the platform says now.
  Future<void> pretendBack() async =>
      pretend(await _platform.checkConnectivity());

  /// Drops the network, does [meanwhile], and brings it back a moment
  /// ([away]) later — also when [meanwhile] failed.
  Future<T> whileOffline<T>(Future<T> Function() meanwhile) async {
    pretendOffline();
    try {
      final result = await meanwhile();
      await Future<void>.delayed(away);
      return result;
    } finally {
      await pretendBack();
    }
  }
}
