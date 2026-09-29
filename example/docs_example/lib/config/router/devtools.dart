import 'package:docs_example/config/env/env.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';
import 'package:zenrouter_devtools/zenrouter_devtools.dart';

/// zenrouter's devtools ([CoordinatorDebug]) on request: a debug build that
/// asks for them — `--dart-define=ZENROUTER_DEVTOOLS=true`, or Alt+Shift+Z
/// ([DevtoolsShortcut]) — gets the declared graph with the matched path
/// highlighted, the live stacks, a URI field to try a deep link with, and a
/// quick action per section.
mixin AppDevtools on CoordinatorDebug<AppRoute> {
  bool _shown = Env.devtools;

  /// Off unless asked for: the launcher sits bottom right, over the phone's
  /// last destination and the desktop's content, where a tap meant for the
  /// app would open the panel. Once it is shown, only its own button opens
  /// the panel. A release build has no devtools to show.
  @override
  bool get debugEnabled => kDebugMode && _shown;

  /// Shows or hides the launcher; hiding it closes the panel as well.
  void toggleDevtools() {
    if (!kDebugMode) return;
    if (_shown && debugOverlayOpen) toggleDebugOverlay();
    _shown = !_shown;
    log(LogTopic.route, 'Devtools ${_shown ? 'shown' : 'hidden'}');
    notifyListeners();
  }

  /// The screens of the Observed tab — the whole app rendered to an image,
  /// then encoded — are captured only while the panel is open, not at every
  /// navigation while the launcher waits.
  @override
  bool get debugCaptureRouteScreenshots => debugOverlayOpen;

  /// One URL per section and per kind of route: a tab, a page pushed over a
  /// tab, a sheet over a page, a picker, the search palette with its query.
  static const quickActions = [
    '/',
    '/design',
    '/design/sort',
    '/docs',
    '/docs/sync-engine#users',
    '/docs/quick-start/contents',
    '/search?q=cursor',
    '/app/todos',
    '/app/todos/1',
    '/app/notes',
    '/app/lab',
    '/app/lab/sync',
    '/app/sign-in?next=%2Fapp%2Fnotes',
    '/logs',
  ];

  /// The [quickActions], made from their URLs as the router makes them, and
  /// fresh at every read, as zenrouter's own examples make them: the panel
  /// pushes the instance it is given, and a route with a query disposes its
  /// notifier when it is popped. A route of a part the web build has not
  /// downloaded yet — the demo, the log, the gallery — is listed once it is
  /// there; the URI field reaches it either way.
  @override
  List<AppRoute> get debugRoutes => [
    for (final uri in quickActions)
      if (parseRouteFromUriSync(Uri.parse(uri)) case final route
          when route is! RouteNotFound)
        route,
  ];
}

/// Alt+Shift+Z shows or hides zenrouter's devtools launcher, wherever the
/// focus is: the key comes up through every focused widget of the app to
/// here. Browsers keep no shortcut on it.
final class DevtoolsShortcut extends StatelessWidget {
  const new({super.key, required this.coordinator, required this.child});

  static const activator = SingleActivator(
    LogicalKeyboardKey.keyZ,
    alt: true,
    shift: true,
  );

  final AppDevtools coordinator;
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {activator: ToggleDevtoolsIntent()},
    child: Actions(
      actions: {
        ToggleDevtoolsIntent: CallbackAction<ToggleDevtoolsIntent>(
          onInvoke: (_) => coordinator.toggleDevtools(),
        ),
      },
      child: child,
    ),
  );
}

/// What Alt+Shift+Z asks for.
final class const ToggleDevtoolsIntent() extends Intent {}
