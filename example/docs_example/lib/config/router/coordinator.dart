import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/devtools.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/already_signed_in_rule.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/core/logging/talker_route_observer.dart';
import 'package:docs_example/features/home/views/not_found_view.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

/// The app's router — ire's `AppCoordinator`: the app-wide redirect chain
/// listed in one place, the route module, one talker route observer, and
/// zenrouter's devtools on request ([AppDevtools]).
///
/// Every screen is a URL. The browser's back and forward, a refresh and a
/// link from outside all come in through the manifest — the same patterns
/// the routes build their URLs from ([appLocation]) — so a URL the app
/// writes is always one it can read back. Such a URL also names the demo's
/// windows (`?device=`, `&devices=`), which the navigation that shows it
/// opens and focuses first ([resolveRoute]).
final class AppCoordinator extends BaseCoordinator<AppRoute> with AppDevtools {
  new()
    : super(
        redirectRules: const [
          // A screen of the demo needs somebody signed in: a visitor goes to
          // the sign-in, with the way back in `?next=`. Waits for whoever was
          // signed in last to be signed in again, so a refresh does not flash
          // the sign-in.
          SignInRequiredRule(),
          // The sign-in sends somebody who is signed in on to where it leads.
          // After the rule above: where it sends them is checked by it again.
          AlreadySignedInRule(),
          // Route-local rules come after these, added by their route:
          // `/app` (DemoIndexRoute) goes on to the first tab
          // (ForceToTodosRule).
        ],
      ) {
    // What `recover` does with a route that has no deep-link strategy of
    // its own: zenrouter's navigate — what the router itself does with the
    // URL of such a route (`setNewRoutePath`) — instead of replacing every
    // stack, which would close the sections the reader left. A route that
    // needs more when opened from its URL says so itself: a route shown
    // over another ([StackedRoute]) brings its parent, a demo tab
    // ([DemoTab]) closes what lies over the tabs.
    defineDeeplinkHandler(
      .replace,
      (coordinator, route) => coordinator.navigate(route),
    );
  }

  /// The demo's window has a path of its own kind, its tabs
  /// ([TabsPath]); zenrouter finds the builder of a path by its key.
  @override
  void init() {
    super.init();
    defineLayoutBuilder(TabsPath.key, TabsPathView.builder);
  }

  @override
  Iterable<RouteModule<AppRoute>> defineModules() => [AppRouteModule(this)];

  /// The app's route module: its URL table, and the paths of the sections
  /// and the demo's tabs.
  AppRouteModule get module => getModule<AppRouteModule>();

  /// A URL no pattern of the manifest matches.
  @override
  AppRoute notFoundRoute(Uri uri) => NotFoundRoute(uri);

  /// The URL the browser brought a route with — a link, a refresh, the
  /// back button — until the navigation that shows it has begun.
  static final _broughtAt = Expando<Uri>('brought at');

  /// A URL the browser brings names the demo's windows as well as a route:
  /// `?device=A&devices=B,C`. The route remembers it, and the navigation
  /// that shows it — [recover] or [navigate], inside the router's
  /// transaction — opens every window it names and focuses the `device=`
  /// one first (`DemoWindows.follow`), so the redirect rules ask that
  /// device's session and the route lands in its window.
  @override
  Future<RouteResolution<AppRoute>> resolveRoute(RouteRequest request) async {
    final resolution = await super.resolveRoute(request);
    final route = switch (resolution) {
      MatchedRouteResolution(:final route) => route,
      NotFoundRouteResolution(:final route) => route,
      _ => null,
    };
    if (route != null) _broughtAt[route] = request.uri;
    return resolution;
  }

  void _followWindows(AppRoute route) {
    final uri = _broughtAt[route];
    if (uri == null) return;
    _broughtAt[route] = null;
    module.windows.follow(uri);
  }

  @override
  Future<void> recover(AppRoute route) {
    _followWindows(route);
    return super.recover(route);
  }

  @override
  Future<void> navigate(AppRoute route) {
    _followWindows(route);
    return super.navigate(route);
  }

  /// A URL read back by state restoration, which cannot wait: the module
  /// makes the route at once ([AppRouteModule.routeNow]), where
  /// [parseRouteFromUri], composed over modules — and loading the part of
  /// the app a route lives in — is always a future (zenrouter's default
  /// casts that future to a route, and a restored stack of this app would
  /// throw). A native build, the one that restores, has every part loaded
  /// before its first frame.
  @override
  RouteUriParserSync<AppRoute> get parseRouteFromUriSync =>
      (uri) => module.routeNow(uri) ?? notFoundRoute(uri);

  /// ire's one route observer: sheets opening and closing. Screens are
  /// logged by their URL instead, from each navigation's commit.
  @override
  List<NavigatorObserver> get observers => [
    TalkerRouterObserverX(talker: DI.talker),
  ];

  /// A website changes pages without animating them; sheets bring their
  /// own motion.
  @override
  DefaultTransitionStrategy get transitionStrategy =>
      DefaultTransitionStrategy.none;

  /// zenrouter's, but for a report made before the first page is shown
  /// ([AppRouteInformationProvider]).
  @override
  RouteInformationProvider get routeInformationProvider =>
      _routeInformationProvider;
  late final _routeInformationProvider = AppRouteInformationProvider(
    coordinator: this,
  );

  /// The demo's windows stop following the router, then the router goes —
  /// with every window's paths, which it lists.
  @override
  void dispose() {
    module.windows.dispose();
    super.dispose();
  }
}

/// zenrouter's route information provider — the address bar and the
/// browser's history — which does not report a page that is not there yet.
///
/// The router reports the coordinator's URL after each of its
/// notifications, and the coordinator notifies while it starts, before the
/// first page — the one the browser's URL names — is on screen. Its URL is
/// `/` then, which is no page, and Flutter pushed it as a history entry of
/// its own, since it differs from the address bar's: every load — a link,
/// a typed URL, a refresh — added one entry, the page's own replaced it a
/// moment later, and the first Back stayed on the page (QA 2026-09-28 F3).
/// A report made while nothing is on screen is dropped; the first page's —
/// a traverse to the URL the browser has already — takes the load's entry.
final class AppRouteInformationProvider
    extends CoordinatorRouteInformationProvider {
  new({required super.coordinator});

  /// Whether a page is on screen: the coordinator has committed a
  /// navigation, or has a route on its root stack.
  bool get _showsAPage =>
      coordinator.lastNavigationCommit != null ||
      coordinator.root.stack.isNotEmpty;

  @override
  void routerReportsNewRouteInformation(
    RouteInformation routeInformation, {
    RouteInformationReportingType type = RouteInformationReportingType.none,
  }) {
    if (!_showsAPage) return;
    super.routerReportsNewRouteInformation(routeInformation, type: type);
  }
}
