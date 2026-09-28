import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/core/deferred_part.dart';
import 'package:docs_example/features/shell/views/part_failed_view.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app` is not a screen of its own: it goes on to the first tab. A
/// route-local rule — `DemoIndexRoute` appends it to the app-wide chain, the
/// way ire's index routes do.
///
/// The first tab is the demo's, in the demo's part: it is made from its URL,
/// which downloads that part on the web the first time. A part that does
/// not arrive leaves the reader on the page that says so, at `/app`.
final class ForceToTodosRule extends RedirectRule<AppRoute> {
  const new();

  @override
  Future<RedirectResult<AppRoute>> redirectResult(
    CoordinatorCore coordinator,
    AppRoute route,
  ) async {
    try {
      final todos = await coordinator.parseRouteFromUri(
        AppCoordinator.location.todos,
      );
      return RedirectResult.redirectTo(todos! as AppRoute);
    } on PartLoadFailure catch (failure) {
      return RedirectResult.redirectTo(
        PartFailedRoute(uri: route.toUri(), failure: failure),
      );
    }
  }
}
