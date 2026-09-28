import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/force_to_todos_rule.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

// The demo's layouts and its index, in the main bundle: the site's sections
// and the manifest name them, and a route of the demo resolves its layout
// by type. Everything they show is the demo's part — module.dart's
// `demo_part` — which the web build downloads the first time a URL of
// `/app` is opened; they reach it through the route module.

/// The demo section of the site: its stack — the sign-in, or the demo's
/// window ([DemoTabsLayout]) with the sheets and dialogs over it — kept in
/// step with the session by the demo's `DemoView` once the demo has started.
final class DemoLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.demoPath;

  /// The demo's navigator, and beside it — not around it, so the navigator
  /// stays where it is when the demo starts — what keeps the screens and
  /// the session in step. Before the demo starts its stack is empty and
  /// there is nothing to keep in step.
  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final module = coordinator.module;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        buildPath(coordinator),
        ListenableBuilder(
          listenable: module.demoStarted,
          builder: (context, _) => module.demoFollower(),
        ),
      ],
    );
  }
}

/// The demo's window — the layout route of its tabs: the page of the demo's
/// stack that draws the app in a window (the demo's `DemoTabsView`), with
/// the tabs' path (a `TabsPath`) as its content.
///
/// It is the bottom of the demo's stack while somebody is signed in; the
/// sheets and dialogs of the demo are pushed on the same stack, over it.
final class DemoTabsLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => DemoLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.demoTabs;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      coordinator.module.demoWindow(buildPath(coordinator));
}

/// `/app`: the demo starts at its first tab — a redirect-only route, whose
/// own rule comes after the app-wide ones. The first tab is made from its
/// URL, which loads the demo's part ([ForceToTodosRule]).
final class DemoIndexRoute extends AppRoute with RouteSeo {
  @override
  Type? get layout => DemoLayout;

  @override
  String get title => 'Demo';

  @override
  String get description =>
      'The demo app of ${Site.name}: todos and notes kept on the device, '
      'synced with a server, and searched offline.';

  @override
  List<RedirectRule> get redirectRules => [
    ...super.redirectRules,
    const ForceToTodosRule(),
  ];

  @override
  Uri toUri() => appLocation(DemoRouteId.root);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const SizedBox.shrink();
}
