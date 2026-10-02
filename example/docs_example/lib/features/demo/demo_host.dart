import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

/// What the demo's part does for the site once it is there: the other side
/// of [DemoHost]. `demo_part.dart` — the library the web build downloads
/// the first time a URL of `/app` opens — implements it, and the route
/// module, the one file that imports that library, hands it over.
abstract interface class DemoEntry {
  /// Pins the demo's sections in [tabs], a window's tab strip.
  void pin(TabsPath<AppRoute> tabs);

  /// What keeps [window]'s screens and its device's session in step,
  /// beside the window's navigator.
  Widget follower(DemoWindow window);

  /// The demo's window [window] around [tabs].
  Widget window(DemoWindow window, Widget tabs);

  /// `SignInRequiredRule`'s answer for [route], a screen of the demo in
  /// the window the router drives.
  Future<RedirectResult<AppRoute>> signInRequired(AppRoute route);

  /// `AlreadySignedInRule`'s answer for [route], the demo's sign-in.
  Future<RedirectResult<AppRoute>> alreadySignedIn(
    AppCoordinator coordinator,
    AppRoute route,
  );

  /// [window] was closed: its device's session ends.
  Future<void> closeWindow(DemoWindow window);

  /// Back — Android's key or gesture — where nothing lies over [window]:
  /// an item tab goes to its section, as its head's arrow does
  /// (`DemoPageHeader`), and says so; anywhere else `false`, and the site's
  /// way back is next.
  Future<bool> back(DemoWindow window);

  /// Ends every device's session: the app is going away.
  Future<void> close();
}

/// The demo — everything under `/app` — as the rest of the site sees it: a
/// part of the app that starts once in this app ([start]) and then answers
/// what the site asks of it — each window, what follows each device's
/// session beside its navigator, the sign-in rules of the app-wide chain.
///
/// The route module makes one, and every binding of the demo starts it
/// before its route is made: a link to `/app/todos` downloads the demo, the
/// landing page never does.
final class DemoHost extends ChangeNotifier {
  new(this._windows, this._load) {
    // A window opened after the demo started gets its sections at once; a
    // window closed ends its device's session.
    _windows
      ..whenOpened((window) {
        if (_started) _part!.pin(window.tabs);
      })
      ..whenClosed((window) async {
        if (_part case final part?) await part.closeWindow(window);
      });
  }

  final DemoWindows _windows;
  final Future<DemoEntry> Function() _load;

  /// The part's side, once it has been loaded in this run of the app.
  static DemoEntry? _part;

  bool _started = false;

  /// Whether the demo has started in this app: its part is there and every
  /// window has its sections.
  bool get started => _started;

  /// Loads the demo's part and starts the demo in this app — once: what
  /// every URL of `/app` and every screen of the demo waits for. Throws a
  /// `PartLoadFailure` when the part does not arrive; the next call tries
  /// again.
  Future<void> start() async {
    final part = _part = await _load();
    if (_started) return;
    for (final window in _windows.all) {
      part.pin(window.tabs);
    }
    _started = true;
    notifyListeners();
  }

  /// Beside [window]'s navigator: what keeps its screens and its device's
  /// session in step, once the demo has started.
  Widget follower(DemoWindow window) =>
      _started ? _part!.follower(window) : const SizedBox.shrink();

  /// The demo's window [window] around [tabs]. It is built for a tab of the
  /// demo, and a route of the demo is only made once the demo has started.
  Widget window(DemoWindow window, Widget tabs) {
    assert(_started, 'The demo window is built before the demo started.');
    return _started ? _part!.window(window, tabs) : const SizedBox.shrink();
  }

  /// Back where nothing lies over [window]: the demo's own way back, where
  /// it has one ([DemoEntry.back]) — `false` before the demo started.
  Future<bool> back(DemoWindow window) async =>
      _started && await _part!.back(window);

  /// `SignInRequiredRule`'s answer for [route], a screen of the demo: the
  /// session of the window the router drives gives it, once the demo has
  /// started.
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

  /// Ends every device's session — the app is going away. Nothing to end
  /// when the demo was never loaded.
  static Future<void> close() async {
    if (_part case final part?) await part.close();
  }
}
