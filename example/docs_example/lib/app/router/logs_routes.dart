import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

import 'package:docs_example/logs/logs_page.dart';
import 'package:docs_example/app/router/app_route.dart';
import 'package:docs_example/app/router/coordinator.dart';
import 'package:docs_example/app/router/route_id.dart';
import 'package:docs_example/app/router/shell.dart';

/// The ids of the log section.
enum LogsRouteId implements RouteId { layout, logs }

/// `/logs`.
final logsManifestFragment = RouteManifestFragment<RouteId>(
  name: 'logs',
  idCodec: routeIdCodec(LogsRouteId.values),
  layouts: [
    RouteManifestLayout<RouteId>.stack(
      id: LogsRouteId.layout,
      path: '/logs',
      parentId: ShellRouteId.shell,
    ),
  ],
  routes: [
    RouteManifestRoute<RouteId>(
      id: LogsRouteId.logs,
      path: '/logs',
      parentId: LogsRouteId.layout,
    ),
  ],
);

final logsRouteBindings = <RouteBinding<RouteId, AppRoute>>[
  RouteBinding(id: LogsRouteId.logs, create: (_) => LogsRoute()),
];

/// The log section's stack.
class LogsLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.logsPath;
}

/// `/logs`: everything the app wrote to its log.
class LogsRoute extends AppRoute {
  @override
  Type? get layout => LogsLayout;

  @override
  Uri toUri() => appLocation(LogsRouteId.logs);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const LogsPage();
}
