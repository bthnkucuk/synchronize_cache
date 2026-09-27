import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app` is not a screen of its own: it goes on to the first tab. A
/// route-local rule — `DemoIndexRoute` appends it to the app-wide chain, the
/// way ire's index routes do.
final class ForceToTodosRule extends RedirectRule<AppRoute> {
  const new();

  @override
  RedirectResult<AppRoute> redirectResult(
    CoordinatorCore coordinator,
    AppRoute route,
  ) => RedirectResult.redirectTo(TodosTab());
}
