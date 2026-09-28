import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:zenrouter/zenrouter.dart';

/// The log section's stack: the log, a line of it as a sheet, the confirm
/// that empties it.
///
/// In the main bundle — the site's sections and the manifest name it —
/// while the log's screens are a part of their own on the web (module.dart's
/// `logs_part`), downloaded the first time `/logs` is opened.
final class LogsLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.logsPath;
}
