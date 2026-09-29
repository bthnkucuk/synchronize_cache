import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app` is not a screen of its own: it goes on to the first tab. A
/// route-local rule — `DemoIndexRoute` appends it to the app-wide chain, the
/// way ire's index routes do.
///
/// The first tab is the demo's, in the demo's part: it is made from its URL,
/// which downloads that part on the web the first time. A part that does
/// not arrive gives the page that says so instead — its binding's own.
final class ForceToTodosRule extends RedirectRule<AppRoute> {
  const new();

  @override
  Future<RedirectResult<AppRoute>> redirectResult(
    CoordinatorCore coordinator,
    AppRoute route,
  ) async => RedirectResult.redirectTo(
    (await coordinator.parseRouteFromUri(appLocation(DemoRouteId.todos)))!
        as AppRoute,
  );
}
