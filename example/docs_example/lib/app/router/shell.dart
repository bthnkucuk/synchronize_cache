import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

import 'package:docs_example/app/shell_view.dart';
import 'package:docs_example/app/router/app_route.dart';
import 'package:docs_example/app/router/coordinator.dart';
import 'package:docs_example/app/router/demo_routes.dart';
import 'package:docs_example/app/router/docs_routes.dart';
import 'package:docs_example/app/router/home_routes.dart';
import 'package:docs_example/app/router/logs_routes.dart';
import 'package:docs_example/app/router/route_id.dart';

/// The shell's own id: the layout every section hangs from.
enum ShellRouteId implements RouteId { shell }

/// The shell: one branch per section, each declared by the feature that owns
/// it.
final shellManifestFragment = RouteManifestFragment<RouteId>(
  name: 'shell',
  idCodec: routeIdCodec(ShellRouteId.values),
  layouts: [
    RouteManifestLayout<RouteId>.branched(
      id: ShellRouteId.shell,
      path: '/',
      childIds: [
        HomeRouteId.layout,
        DocsRouteId.layout,
        DemoRouteId.layout,
        LogsRouteId.layout,
      ],
    ),
  ],
);

/// The sections of the app, in the order the navigation shows them.
enum AppSection {
  home,
  docs,
  demo,
  logs;

  /// Where a section starts.
  AppRoute start() => switch (this) {
    AppSection.home => LandingRoute(),
    AppSection.docs => DocsIndexRoute(),
    AppSection.demo => DemoIndexRoute(),
    AppSection.logs => LogsRoute(),
  };
}

/// The frame around every section: `AppShell`, with the sections as its
/// destinations.
class SiteShellLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.sections;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      SiteShellView(coordinator: coordinator, body: buildPath(coordinator));
}
