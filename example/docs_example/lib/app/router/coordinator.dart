import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';
import 'package:zenrouter_devtools/zenrouter_devtools.dart';

import 'package:docs_example/app/app_services.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/app/router/app_route.dart';
import 'package:docs_example/app/router/demo_routes.dart';
import 'package:docs_example/app/router/docs_routes.dart';
import 'package:docs_example/app/router/home_routes.dart';
import 'package:docs_example/app/router/logs_routes.dart';
import 'package:docs_example/app/router/not_found.dart';
import 'package:docs_example/app/router/route_id.dart';
import 'package:docs_example/app/router/sheet_route.dart';
import 'package:docs_example/app/router/shell.dart';

/// The app's router: one validated manifest composed of the features'
/// fragments, the bindings that turn a match into a route, and the stacks
/// the site's sections and the demo's tabs keep.
///
/// Every screen is a URL. The browser's back and forward, a refresh and a
/// link from outside all come in through the manifest — the same patterns
/// [AppLocations] builds URLs from — so a URL the app writes is always one
/// it can read back.
///
/// zenrouter's devtools ([CoordinatorDebug]) come with a debug build that
/// asks for them — `--dart-define=ZENROUTER_DEVTOOLS=true`, or Alt+Shift+Z
/// ([toggleDevtools]): the declared graph with the matched path
/// highlighted, the live stacks, a URI field to try a deep link with, and a
/// quick action per section.
class AppCoordinator extends Coordinator<AppRoute>
    with RouteModuleBinding<AppRoute, RouteId>, CoordinatorDebug<AppRoute> {
  AppCoordinator({required this.services}) {
    addListener(_logNavigation);
  }

  /// What the routes' guards and screens need from the app.
  final AppServices services;

  /// The whole graph. Composition checks it across the features' fragments
  /// — duplicate ids, ambiguous patterns, parents that are not layouts,
  /// tabs that are not direct children of their layout — before the first
  /// frame, instead of on the first unlucky URL.
  static final manifest = RouteManifest<RouteId>.fromFragments(
    name: 'docs_example',
    fragments: [
      shellManifestFragment,
      homeManifestFragment,
      docsManifestFragment,
      demoManifestFragment,
      logsManifestFragment,
    ],
  );

  /// Typed URLs of the app, without building a route.
  static const location = AppLocations();

  @override
  late final routeBindings = manifest.bind<AppRoute>(
    bindings: [
      ...homeRouteBindings,
      ...docsRouteBindings,
      ...demoRouteBindings,
      ...logsRouteBindings,
    ],
    notFound: NotFoundRoute.new,
  );

  /// The landing page, the design gallery and a URL nobody knows.
  late final homePath = NavigationPath<AppRoute>.createWith(
    coordinator: this,
    label: 'home',
  )..bindLayout(HomeLayout.new);

  /// The documentation: its index, its pages, their contents sheets and the
  /// search.
  late final docsPath = NavigationPath<AppRoute>.createWith(
    coordinator: this,
    label: 'docs',
  )..bindLayout(DocsLayout.new);

  /// The demo app: the sign-in, or its tabs with whatever is pushed over
  /// them — a todo, a note, a lab experiment, a sheet.
  late final demoPath = NavigationPath<AppRoute>.createWith(
    coordinator: this,
    label: 'demo',
  )..bindLayout(DemoLayout.new);

  /// The demo's tabs. Each keeps its state — its scroll position, a
  /// half-typed search — while another is on screen.
  late final demoTabs = IndexedStackPath<AppRoute>.createWith(
    [TodosRoute(), NotesRoute(), DemoSearchRoute(), LabRoute(), SyncLogRoute()],
    coordinator: this,
    label: 'demo-tabs',
  )..bindLayout(AppShellLayout.new);

  /// The log.
  late final logsPath = NavigationPath<AppRoute>.createWith(
    coordinator: this,
    label: 'logs',
  )..bindLayout(LogsLayout.new);

  /// The site's sections, in the order the navigation shows them. Each
  /// keeps its own stack: leaving the docs for the demo and coming back
  /// finds the page where it was.
  late final sections = BranchedStackPath<AppRoute>.createWith(
    [HomeLayout(), DocsLayout(), DemoLayout(), LogsLayout()],
    coordinator: this,
    label: 'sections',
  )..bindLayout(SiteShellLayout.new);

  @override
  List<StackPath> get paths => [
    ...super.paths,
    sections,
    homePath,
    docsPath,
    demoPath,
    demoTabs,
    logsPath,
  ];

  /// A website changes pages without animating them; sheets bring their
  /// own motion.
  @override
  DefaultTransitionStrategy get transitionStrategy =>
      DefaultTransitionStrategy.none;

  /// Goes to [route] the way a website does:
  ///
  /// - back to it, when it is on its stack — zenrouter's navigate. The
  ///   browser's back and forward come through here too, which is how back
  ///   from a sheet's URL closes the sheet: its parent is below it;
  /// - for a [StackedRoute] that is not open yet, to its parent first: a
  ///   detail or a sheet opened by a link or a refresh finds the screen it
  ///   belongs over beneath it, whatever was on screen before;
  /// - from a sheet to another place of its section, in the sheet's stead:
  ///   the sheet was about the page being left, and back skips it;
  /// - from a page pushed over the demo's tabs to a tab, with that page
  ///   closed: the tabs are on top again, not moved above the page.
  @override
  Future<void> navigate(AppRoute route) => runNavigationTransaction(() async {
    final target = await RouteRedirect.resolve<AppRoute>(route, this);
    if (target == null) return;
    final section = sectionPathOf(target);
    if (target.layout == AppShellLayout) {
      // A tab is always on the tabs' stack; what matters is what lies over
      // the tabs.
      if (section.stack.any((route) => route is AppShellLayout)) {
        while (section.activeRoute is! AppShellLayout) {
          if (await section.pop() != true) return;
        }
      }
      return super.navigate(target);
    }
    if (pathOf(target).stack.contains(target)) return super.navigate(target);
    if (target is StackedRoute) {
      final fresh = section.stack.isEmpty;
      await navigate((target as StackedRoute).parent);
      // Over a page already on screen, the parent is laid out before the
      // route over it comes: a sheet that arrives with its page in one
      // frame leaves that page's text measured before it was ever laid
      // out, once the sheet goes. A section opened by this URL builds both
      // at once, and the sheet is simply there.
      if (!fresh) await WidgetsBinding.instance.endOfFrame;
      return pushSilently(target);
    }
    if (section.activeRoute is SheetRoute) {
      return withHistoryIntent(NavigationHistoryIntent.replace, () async {
        await section.pop();
        await super.navigate(target);
      });
    }
    return super.navigate(target);
  });

  /// Replaces everything with [route] — and for a [StackedRoute], with its
  /// parent chain and the route over it, so a sheet recovered from a URL
  /// is never alone on its stack.
  @override
  Future<void> replace(AppRoute route) {
    if (route is! StackedRoute) return super.replace(route);
    return runNavigationTransaction(() async {
      final target = await RouteRedirect.resolve<AppRoute>(route, this);
      if (target == null) return;
      if (target is! StackedRoute) return super.replace(target);
      await replace((target as StackedRoute).parent);
      await pushSilently(target);
    }, historyIntent: NavigationHistoryIntent.replace);
  }

  /// The stack a route lives on, by its layout.
  StackPath<AppRoute> pathOf(AppRoute route) => switch (route.layout) {
    const (AppShellLayout) => demoTabs,
    _ => sectionPathOf(route),
  };

  /// The stack of the section a route belongs to — the demo's for its tabs
  /// as well.
  NavigationPath<AppRoute> sectionPathOf(AppRoute route) =>
      switch (route.layout) {
        const (DocsLayout) => docsPath,
        const (DemoLayout) || const (AppShellLayout) => demoPath,
        const (LogsLayout) => logsPath,
        _ => homePath,
      };

  /// The section the navigation shows as selected.
  AppSection get section => AppSection.values[sections.activeIndex];

  /// Opens [section] where it was left — or at its start, when it is the
  /// section on screen already, the way a second tap on a tab does.
  ///
  /// A new browser history entry either way, so back returns to where the
  /// reader came from.
  Future<void> openSection(AppSection section) {
    final path = switch (section) {
      AppSection.home => homePath,
      AppSection.docs => docsPath,
      AppSection.demo => demoPath,
      AppSection.logs => logsPath,
    };
    final showing = sections.activeIndex == section.index;
    final target = showing ? null : _deepestActive(path);
    return withHistoryIntent(
      NavigationHistoryIntent.push,
      () => navigate(target ?? section.start()),
    );
  }

  /// What [path] shows: its top route, or — when that is a layout, like the
  /// demo's tabs — the route the layout shows.
  AppRoute? _deepestActive(StackPath<AppRoute> path) {
    var route = path.activeRoute;
    while (route is RouteLayout) {
      route = (route as RouteLayout).resolvePath(this).activeRoute as AppRoute?;
    }
    return route;
  }

  bool _devtoolsShown = const bool.fromEnvironment('ZENROUTER_DEVTOOLS');

  /// Off unless asked for: the devtools' launcher sits bottom right, over
  /// the phone's last destination and the desktop's content, where a tap
  /// meant for the app would open the panel. Once it is shown, only its own
  /// button opens the panel.
  @override
  bool get debugEnabled => kDebugMode && _devtoolsShown;

  /// Shows or hides the devtools' launcher — Alt+Shift+Z anywhere in the
  /// app. Hiding it closes the panel as well. A release build has no
  /// devtools to show.
  void toggleDevtools() {
    if (!kDebugMode) return;
    if (_devtoolsShown && debugOverlayOpen) toggleDebugOverlay();
    _devtoolsShown = !_devtoolsShown;
    log(LogTopic.route, 'Devtools ${_devtoolsShown ? 'shown' : 'hidden'}');
    notifyListeners();
  }

  /// One route per section and per kind of route: a tab, a page pushed over
  /// a tab, a sheet over a page, a search with its query in the URL.
  @override
  List<AppRoute> get debugRoutes => [
    LandingRoute(),
    DesignRoute(),
    DocsIndexRoute(),
    DocsPageRoute(slug: 'sync-engine', anchor: 'users'),
    DocsContentsRoute(slug: 'quick-start'),
    DocsSearchRoute(text: 'cursor'),
    TodosRoute(),
    TodoRoute(id: '1'),
    NotesRoute(),
    LabRoute(),
    SyncLabRoute(),
    SignInRoute(next: '/app/notes'),
    LogsRoute(),
  ];

  @override
  String debugLabel(StackPath path) =>
      path.debugLabel ?? super.debugLabel(path);

  int? _loggedRevision;

  /// Logs each navigation once — the coordinator also notifies for what
  /// is not one, like the devtools opening.
  void _logNavigation() {
    final commit = lastNavigationCommit;
    if (commit == null || commit.revision == _loggedRevision) return;
    _loggedRevision = commit.revision;
    if (commit.uriChanged) logNavigation(commit);
  }

  @override
  void dispose() {
    removeListener(_logNavigation);
    super.dispose();
  }
}

/// The URLs of the app, built from the manifest.
final class AppLocations {
  const AppLocations();

  Uri get landing => appLocation(HomeRouteId.landing);

  Uri get design => appLocation(HomeRouteId.design);

  Uri get docs => appLocation(DocsRouteId.overview);

  Uri docsPage(String slug, {String? anchor}) => appLocation(
    DocsRouteId.page,
    pathParameters: {'slug': slug},
    anchor: anchor,
  );

  Uri docsContents(String slug) =>
      appLocation(DocsRouteId.contents, pathParameters: {'slug': slug});

  Uri docsSearch(String query) => appLocation(
    DocsRouteId.search,
    query: {if (query.isNotEmpty) 'q': query},
  );

  Uri get demo => appLocation(DemoRouteId.root);

  Uri signIn({String? next}) =>
      appLocation(DemoRouteId.signIn, query: {'next': ?next});

  Uri get todos => appLocation(DemoRouteId.todos);

  Uri todo(String id) =>
      appLocation(DemoRouteId.todo, pathParameters: {'id': id});

  Uri get notes => appLocation(DemoRouteId.notes);

  Uri note(String id) =>
      appLocation(DemoRouteId.note, pathParameters: {'id': id});

  Uri get search => appLocation(DemoRouteId.search);

  Uri get lab => appLocation(DemoRouteId.lab);

  Uri get syncLab => appLocation(DemoRouteId.syncLab);

  Uri get searchLab => appLocation(DemoRouteId.searchLab);

  Uri get usersLab => appLocation(DemoRouteId.usersLab);

  Uri get syncLog => appLocation(DemoRouteId.syncLog);

  Uri get logs => appLocation(LogsRouteId.logs);
}

/// Reverse routing on the instance too, the way the routes' builds reach it.
extension AppCoordinatorLocation on AppCoordinator {
  AppLocations get location => AppCoordinator.location;
}
