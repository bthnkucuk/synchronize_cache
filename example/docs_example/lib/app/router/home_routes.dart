import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

import 'package:docs_example/home/design_page.dart';
import 'package:docs_example/home/landing_page.dart';
import 'package:docs_example/app/router/app_route.dart';
import 'package:docs_example/app/router/coordinator.dart';
import 'package:docs_example/app/router/route_id.dart';
import 'package:docs_example/app/router/shell.dart';

/// The ids of the home section.
enum HomeRouteId implements RouteId { layout, landing, design }

/// `/` and `/design`, under the shell's first section.
final homeManifestFragment = RouteManifestFragment<RouteId>(
  name: 'home',
  idCodec: routeIdCodec(HomeRouteId.values),
  layouts: [
    RouteManifestLayout<RouteId>.stack(
      id: HomeRouteId.layout,
      path: '/',
      parentId: ShellRouteId.shell,
    ),
  ],
  routes: [
    RouteManifestRoute<RouteId>(
      id: HomeRouteId.landing,
      path: '/',
      parentId: HomeRouteId.layout,
    ),
    RouteManifestRoute<RouteId>(
      id: HomeRouteId.design,
      path: '/design',
      parentId: HomeRouteId.layout,
    ),
  ],
);

final homeRouteBindings = <RouteBinding<RouteId, AppRoute>>[
  RouteBinding(id: HomeRouteId.landing, create: (_) => LandingRoute()),
  RouteBinding(id: HomeRouteId.design, create: (_) => DesignRoute()),
];

/// The home section's stack. It has no frame of its own.
class HomeLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.homePath;
}

/// `/`: what the family of packages does.
class LandingRoute extends AppRoute {
  @override
  Type? get layout => HomeLayout;

  @override
  Uri toUri() => appLocation(HomeRouteId.landing);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      LandingPage(coordinator: coordinator);
}

/// `/design`: every component and token of the design system.
class DesignRoute extends AppRoute {
  @override
  Type? get layout => HomeLayout;

  @override
  Uri toUri() => appLocation(HomeRouteId.design);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const DesignPage();
}
