import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/force_to_todos_rule.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/views/demo_windows_view.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

// The demo's layouts and its index, in the main bundle: the site's sections
// and the manifest name them, and a route of the demo resolves its layout
// by type. Everything they show is the demo's part — module.dart's
// `demo_part` — which the web build downloads the first time a URL of
// `/app` is opened; they reach it through the demo's host (`DemoHost`).

/// The demo section of the site: every window of the demo on the page,
/// one device each ([DemoWindowsView]). Its path is the stack of the window
/// the router drives — the focused one: the sign-in, or the demo's window
/// ([DemoTabsLayout]) with the sheets and dialogs over it — kept in step
/// with the device's session by the demo's `DemoView` once the demo has
/// started.
final class DemoLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.demoPath;

  /// Every window's navigator, side by side, each with what keeps its
  /// screens and its session in step beside it.
  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DemoWindowsView(coordinator: coordinator);
}

/// A window of the demo — the layout route of its tabs: the page of the
/// window's stack that draws the app in a window (the demo's
/// `DemoTabsView`), with the window's tabs (a `TabsPath`) as its content.
///
/// It is the bottom of its window's stack while somebody is signed in; the
/// sheets and dialogs of that window are pushed on the same stack, over it.
///
/// It belongs to one window for good: the one it is made for ([window]),
/// else the one whose stack it lies on, else — made by the router for a
/// navigation — the window the router drives, the first time it resolves.
/// A layout that is popped resets its own window's tabs, never another's.
final class DemoTabsLayout extends AppRoute with RouteLayout<AppRoute> {
  new({this._window});

  DemoWindow? _window;

  /// The window this is the layout of.
  DemoWindow windowIn(AppCoordinator coordinator) {
    final windows = coordinator.module.windows;
    return _window ??= windows.ofPath(stackPath) ?? windows.target;
  }

  @override
  Type? get layout => DemoLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      windowIn(coordinator).tabs;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      coordinator.module.demo.window(
        windowIn(coordinator),
        buildPath(coordinator),
      );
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
