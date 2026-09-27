import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/overlay_route.dart';
import 'package:zenrouter/zenrouter.dart';

/// The site's shell comes back to the top of the root stack: whatever lies
/// over it — the search palette ([RouteOverlay]) — closes first.
///
/// A route-local rule of `SiteShellLayout`, the one layout on the root
/// stack. zenrouter runs it whenever a navigation reaches a page through
/// the shell: a link, a tap on a search result, the browser's back from
/// `/search` to the page it was opened on. Without it, zenrouter's
/// `pushOrMoveToTop` would move the shell above the overlay and leave the
/// overlay buried under it, still on the stack.
///
/// The overlays are popped, as a tap on the scrim pops them, inside the
/// navigation that asked: the browser gets one history entry — the
/// navigation's own — for the two changes.
final class CloseOverlaysRule extends RedirectRule<AppRoute> {
  const new();

  @override
  Future<RedirectResult<AppRoute>> redirectResult(
    covariant BaseCoordinator<AppRoute> coordinator,
    AppRoute route,
  ) async {
    final root = coordinator.root;
    while (root.activeRoute is RouteOverlay) {
      if (await root.pop() != true) break;
    }
    return const RedirectResult.continueRedirect();
  }
}
