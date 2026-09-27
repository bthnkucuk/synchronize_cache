import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:flutter/material.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:zenrouter/zenrouter.dart';

/// The log section's stack.
final class LogsLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.logsPath;
}

/// `/logs`: everything the app wrote to its log.
final class LogsRoute extends AppRoute {
  @override
  Type? get layout => LogsLayout;

  @override
  Uri toUri() => appLocation(LogsRouteId.logs);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const LogsView();
}

/// `/logs`: routes, the docs index, searches, the session and the sync —
/// the app's `Talker` on talker's own screen, in the design's colors (ire's
/// log view, as a page of the site rather than a sheet).
final class const LogsView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return TalkerScreen(
      talker: DI.talker,
      appBarTitle: 'Log',
      theme: TalkerScreenTheme(
        backgroundColor: colors.paper,
        textColor: colors.ink,
        cardColor: colors.sheet,
        logColors: {
          LogTopic.route.key: colors.text(AppTone.conflict),
          LogTopic.docs.key: colors.text(AppTone.info),
          LogTopic.search.key: colors.text(AppTone.accent),
          LogTopic.session.key: colors.text(AppTone.positive),
          LogTopic.sync.key: colors.text(AppTone.info),
          LogTopic.state.key: colors.inkMuted,
        },
      ),
    );
  }
}
