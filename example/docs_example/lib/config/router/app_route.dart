import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';
import 'package:zenrouter_devtools/zenrouter_devtools.dart';

/// Every screen of the app: a URL, what it builds, and the app-wide redirect
/// chain — ire's routerz `AppRoute`.
///
/// Every route runs the coordinator's rules ([BaseCoordinator.redirectRules],
/// set once by its constructor) before it is shown. A route that needs one
/// more appends it — `[...super.redirectRules, MyRule()]` — and never
/// overrides `redirectWith`, which is what runs the chain.
///
/// The page title and description of a route (a later round) belong here,
/// next to [toUri]: a getter pair with the site's defaults, overridden by the
/// routes that have a title of their own.
abstract class AppRoute extends RouteTarget
    with RouteUnique, RouteRedirect<AppRoute>, RouteRedirectRule<AppRoute> {
  @override
  List<RedirectRule> get redirectRules => _redirectRules;

  @override
  Widget build(
    covariant BaseCoordinator<AppRoute> coordinator,
    BuildContext context,
  );
}

// Set once by [BaseCoordinator]'s constructor and read by every [AppRoute]:
// a plain list, as in routerz — it never changes after the coordinator is
// built, so it needs no reactivity.
List<RedirectRule> _redirectRules = const [];

/// The coordinator every app coordinator extends — ire's routerz
/// `BaseCoordinator`: modules ([CoordinatorModular]), zenrouter's devtools
/// ([CoordinatorDebug]), the navigator observers
/// ([CoordinatorNavigatorObserver]) and the redirect chain every [AppRoute]
/// runs.
///
/// Of routerz's version, `addRedirectRule` (for coordinator mixins that bring
/// a rule of their own), `registerLayoutPath` (for layouts that build their
/// path lazily) and `isCurrentRoute` / `containsRoute` (which look at the
/// root stack) are left out: nothing here needs them — every path is fixed,
/// and the root stack only ever holds the site's shell.
abstract class BaseCoordinator<T extends RouteUnique> extends Coordinator<T>
    with
        CoordinatorModular<T>,
        CoordinatorDebug<T>,
        CoordinatorNavigatorObserver<T> {
  new({this.redirectRules = const []})
    : super(initialRoutePath: Uri(path: '/')) {
    _redirectRules = redirectRules;
  }

  /// The chain every [AppRoute] runs before it is shown, in order: the
  /// first rule that does not continue decides.
  final List<RedirectRule> redirectRules;
}
