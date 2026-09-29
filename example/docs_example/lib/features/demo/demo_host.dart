import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

/// What the demo's part does for the site once it is there: the other side
/// of [DemoHost]. `demo_part.dart` — the library the web build downloads
/// the first time a URL of `/app` opens — implements it, and the route
/// module, the one file that imports that library, hands it over.
abstract interface class DemoEntry {
  /// Pins the demo's sections in [tabs], its window's tab strip.
  void pin(TabsPath<AppRoute> tabs);

  /// What keeps the demo's screens and the session in step, beside the
  /// demo's navigator.
  Widget follower();

  /// The demo's window around [tabs].
  Widget window(Widget tabs);

  /// `SignInRequiredRule`'s answer for [route], a screen of the demo.
  Future<RedirectResult<AppRoute>> signInRequired(AppRoute route);

  /// `AlreadySignedInRule`'s answer for [route], the demo's sign-in.
  Future<RedirectResult<AppRoute>> alreadySignedIn(
    AppCoordinator coordinator,
    AppRoute route,
  );

  /// Ends the demo's session: the app is going away.
  Future<void> close();
}

/// The demo — everything under `/app` — as the rest of the site sees it: a
/// part of the app that starts once in this app ([start]) and then answers
/// what the site asks of it — its window, what follows the session beside
/// its navigator, the sign-in rules of the app-wide chain.
///
/// The route module makes one, and every binding of the demo starts it
/// before its route is made: a link to `/app/todos` downloads the demo, the
/// landing page never does.
final class DemoHost extends ChangeNotifier {
  new(this._tabs, this._load);

  final TabsPath<AppRoute> _tabs;
  final Future<DemoEntry> Function() _load;

  /// The part's side, once it has been loaded in this run of the app.
  static DemoEntry? _part;

  bool _started = false;

  /// Whether the demo has started in this app: its part is there and its
  /// window has its sections.
  bool get started => _started;

  /// Loads the demo's part and starts the demo in this app — once: what
  /// every URL of `/app` and every screen of the demo waits for. Throws a
  /// `PartLoadFailure` when the part does not arrive; the next call tries
  /// again.
  Future<void> start() async {
    final part = _part = await _load();
    if (_started) return;
    part.pin(_tabs);
    _started = true;
    notifyListeners();
  }

  /// Beside the demo's navigator: what keeps the demo's screens and the
  /// session in step, once the demo has started.
  Widget follower() => _started ? _part!.follower() : const SizedBox.shrink();

  /// The demo's window around [tabs]. It is built for a tab of the demo,
  /// and a route of the demo is only made once the demo has started.
  Widget window(Widget tabs) {
    assert(_started, 'The demo window is built before the demo started.');
    return _started ? _part!.window(tabs) : const SizedBox.shrink();
  }

  /// `SignInRequiredRule`'s answer for [route], a screen of the demo: the
  /// demo's session gives it, once the demo has started.
  Future<RedirectResult<AppRoute>> signInRequired(AppRoute route) async {
    await start();
    return _part!.signInRequired(route);
  }

  /// `AlreadySignedInRule`'s answer for [route], the demo's sign-in.
  Future<RedirectResult<AppRoute>> alreadySignedIn(
    AppCoordinator coordinator,
    AppRoute route,
  ) async {
    await start();
    return _part!.alreadySignedIn(coordinator, route);
  }

  /// Ends the demo's session — the app is going away. Nothing to end when
  /// the demo was never loaded.
  static Future<void> close() async {
    if (_part case final part?) await part.close();
  }
}
