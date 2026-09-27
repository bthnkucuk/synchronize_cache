import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/features/home/views/not_found_view.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

/// A coordinator for a route's own tests — routerz's `TestCoordinator`: no
/// modules, no observers, the redirect chain it is given, and a record of
/// what a route asks of it: the navigations, the rebuilds and their history
/// intents. [active] is the route the coordinator says is on screen.
final class TestCoordinator extends BaseCoordinator<AppRoute> {
  new({super.redirectRules});

  /// The route on screen, as `activePath.activeRoute` reports it.
  AppRoute? active;

  /// Every route `navigate` was asked for.
  final navigated = <AppRoute>[];

  /// The history intent of every `markNeedRebuild`.
  final rebuilds = <NavigationHistoryIntent>[];

  @override
  Iterable<RouteModule<AppRoute>> defineModules() => const [];

  @override
  AppRoute notFoundRoute(Uri uri) => NotFoundRoute(uri);

  @override
  List<NavigatorObserver> get observers => const [];

  @override
  StackPath<AppRoute> get activePath => _ActivePath(active);

  @override
  Future<void> navigate(AppRoute route) async => navigated.add(route);

  @override
  void markNeedRebuild({
    NavigationHistoryIntent historyIntent = NavigationHistoryIntent.automatic,
  }) => rebuilds.add(historyIntent);
}

/// A path whose top route is whatever the test says.
final class _ActivePath extends StackPath<AppRoute> with ChangeNotifier {
  new(this._active) : super([]);

  final AppRoute? _active;

  @override
  AppRoute? get activeRoute => _active;

  @override
  PathKey get pathKey => const PathKey('TestActivePath');

  @override
  void reset() {}

  @override
  Future<void> activateRoute(AppRoute route) async {}
}
