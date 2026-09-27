import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:zenrouter/zenrouter.dart';

/// A route shown over the whole site — the search palette: a URL of its
/// own, on the root stack above the site's shell, presented as the
/// design's palette ([AppPalettePage]) over whatever page was on screen.
///
/// The page beneath stays mounted and painted under the scrim; back, Esc
/// and a tap on the scrim close the overlay and leave that page as it was.
///
/// Three things make it work with zenrouter's stock navigation:
/// - **Its layout is none** (`layout => null`): it lies on the root stack
///   next to the shell, so it covers the masthead and the navigation too,
///   whichever section is on screen.
/// - **Anything that brings the shell back to the top closes it first**:
///   the shell's own rule, `CloseOverlaysRule`. zenrouter's navigate
///   reaches a page through its layouts and moves the shell to the top of
///   the root stack (`pushOrMoveToTop`); without the rule the browser's
///   back from `/search` would bury the palette under the shell instead of
///   closing it.
/// - **Opened from its URL** ([RouteDeepLink], [DeeplinkStrategy.custom])
///   it goes over what is on screen; a cold link, with nothing on screen
///   yet, first opens [underneath] the way that route's own URL would.
mixin RouteOverlay on AppRoute implements RouteTransition, RouteDeepLink {
  /// The overlay's page name, for the log.
  String get overlayName;

  /// What a link opens beneath the overlay when the app starts at its URL.
  AppRoute get underneath;

  /// On the root stack, over the shell.
  @override
  Type? get layout => null;

  @override
  StackTransition<T> transition<T extends RouteUnique>(
    covariant BaseCoordinator<AppRoute> coordinator,
  ) => StackTransition<T>.custom(
    builder: (context) => build(coordinator, context),
    pageBuilder: (context, key, child) =>
        AppPalettePage<Object?>(key: key, name: overlayName, child: child),
  );

  @override
  DeeplinkStrategy get deeplinkStrategy => .custom;

  @override
  Future<void> deeplinkHandler(
    covariant BaseCoordinator<AppRoute> coordinator,
    Uri uri,
  ) async {
    final root = coordinator.root;
    // Open already — a link to the overlay while it is on screen: the one
    // on screen takes this one's state (zenrouter's navigate merges it).
    if (root.activeRoute case final RouteOverlay open
        when open.runtimeType == runtimeType) {
      return coordinator.navigate(this);
    }
    // Nothing on screen yet: the site first, the overlay over it.
    if (root.stack.isEmpty) await coordinator.recover(underneath);
    await coordinator.pushSilently(this);
  }

  /// Closed by a tap on the scrim, Esc or the back button, it leaves the
  /// URL of the page beneath in place of its own: the history entry is
  /// replaced, so back does not open it again. (A `coordinator.pop`
  /// replaces the entry already.)
  @override
  void onDidPop(Object? result, covariant CoordinatorCore? coordinator) {
    coordinator?.recordHistoryIntent(.replace);
    super.onDidPop(result, coordinator);
  }
}
