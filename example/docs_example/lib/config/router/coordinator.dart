import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/env/env.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/already_signed_in_rule.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/logging/talker_route_observer.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/design/views/design_sort_sheet_view.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:docs_example/features/docs/views/docs_contents_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/home/views/not_found_view.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/search/model/docs_search_query.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';
import 'package:zenrouter_devtools/zenrouter_devtools.dart';

/// The sections of the site, in the order the navigation shows them.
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

/// The app's router — ire's `AppCoordinator`: the app-wide redirect chain
/// listed in one place, the route module, one talker route observer, and
/// zenrouter's devtools on request.
///
/// Every screen is a URL. The browser's back and forward, a refresh and a
/// link from outside all come in through the manifest — the same patterns
/// the routes build their URLs from ([appLocation]) — so a URL the app
/// writes is always one it can read back.
///
/// zenrouter's devtools ([CoordinatorDebug]) come with a debug build that
/// asks for them — `--dart-define=ZENROUTER_DEVTOOLS=true`, or Alt+Shift+Z
/// ([toggleDevtools]): the declared graph with the matched path highlighted,
/// the live stacks, a URI field to try a deep link with, and a quick action
/// per section.
final class AppCoordinator extends BaseCoordinator<AppRoute> {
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
    addListener(_logNavigation);
  }

  /// Typed URLs of the app, without building a route.
  static const location = AppLocations();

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

  /// A URL read back by state restoration, which cannot wait: the module's
  /// bindings answer at once — none of them loads a deferred library —
  /// where [parseRouteFromUri], composed over modules, is always a future
  /// (zenrouter's default casts that future to a route, and a restored
  /// stack of this app would throw).
  @override
  RouteUriParserSync<AppRoute> get parseRouteFromUriSync =>
      (uri) =>
          (module.routeBindings.resolve(uri) as AppRoute?) ??
          notFoundRoute(uri);

  /// ire's one route observer: sheets opening and closing. Screens are
  /// logged by their URL instead ([_logNavigation]).
  @override
  List<NavigatorObserver> get observers => [
    TalkerRouterObserverX(talker: DI.talker),
  ];

  /// A website changes pages without animating them; sheets bring their
  /// own motion.
  @override
  DefaultTransitionStrategy get transitionStrategy =>
      DefaultTransitionStrategy.none;

  /// What a link to [route] does in the app: what its URL does
  /// (`recover`), as one navigation with a history entry of its own. A tab
  /// closes what lies over the tabs, a route shown over another brings its
  /// parent, any other route is navigated to.
  Future<void> openLink(AppRoute route) =>
      runNavigationTransaction(() => recover(route), historyIntent: .push);

  /// The section the navigation shows as selected.
  AppSection get section => AppSection.values[module.sections.activeIndex];

  AppSection _beforeDemo = AppSection.home;

  /// The section of the site the reader was in before the demo — where the
  /// demo window's close button goes back to. Home when the demo was the
  /// first thing they opened.
  AppSection get sectionBeforeDemo => _beforeDemo;

  /// Opens [section] where it was left — or at its start, when it is the
  /// section on screen already, the way a second tap on a tab does, or when
  /// it was left on a URL nobody knew (a 404 is not a place to come back
  /// to).
  ///
  /// As a link to the route does ([openLink]): the demo's start is its
  /// first tab, which closes a todo left over the tabs. A new browser
  /// history entry either way, so back returns to where the reader came
  /// from.
  Future<void> openSection(AppSection section) {
    final path = switch (section) {
      AppSection.home => module.homePath,
      AppSection.docs => module.docsPath,
      AppSection.demo => module.demoPath,
      AppSection.logs => module.logsPath,
    };
    final showing = module.sections.activeIndex == section.index;
    final target = showing ? null : _deepestActive(path);
    return openLink(
      target == null || target is RouteNotFound ? section.start() : target,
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

  bool _devtoolsShown = Env.devtools;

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

  /// Screens for the graph of the devtools' Observed tab are captured —
  /// the whole app rendered to an image, then encoded — only while their
  /// panel is open, not at every navigation while their launcher waits.
  @override
  bool get debugCaptureRouteScreenshots => debugOverlayOpen;

  /// One route per section and per kind of route: a tab, a page pushed over
  /// a tab, a sheet over a page, a picker, the search palette with its query
  /// in the URL.
  ///
  /// Fresh routes on every read while the panel is open, where ire caches
  /// the list: the devtools push the instance they are given, and a route
  /// with query parameters disposes its notifier when it is popped — a
  /// cached one could not be opened twice. While the panel is closed only
  /// the launcher reads them, counting the routes whose URL cannot be built
  /// at every rebuild — every navigation — so it gets a list built once.
  @override
  List<AppRoute> get debugRoutes => debugOverlayOpen
      ? _quickActions()
      : _closedQuickActions ??= List.unmodifiable(_quickActions());

  List<AppRoute>? _closedQuickActions;

  static List<AppRoute> _quickActions() => [
    LandingRoute(),
    DesignRoute(),
    DesignSortSheetRoute(),
    DocsIndexRoute(),
    DocsPageRoute(slug: 'sync-engine', anchor: 'users'),
    DocsContentsSheetRoute(slug: 'quick-start'),
    SearchRoute.withSearch(const DocsSearchQuery(text: 'cursor')),
    TodosTab(),
    TodoDetailRoute(id: '1'),
    NotesTab(),
    LabTab(),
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
  ///
  /// A URL that changes in place — the same path, the entry replaced — is
  /// typing in a search field or reading down a page, not a navigation: a
  /// line per keystroke would bury the log, and the log's own search would
  /// find the URL of every search typed into it.
  void _logNavigation() {
    final commit = lastNavigationCommit;
    if (commit == null || commit.revision == _loggedRevision) return;
    _loggedRevision = commit.revision;
    if (section != AppSection.demo) _beforeDemo = section;
    if (!commit.uriChanged) return;
    final inPlace =
        commit.historyIntent == NavigationHistoryIntent.replace &&
        commit.previousUri.path == commit.currentUri.path;
    if (!inPlace) logNavigation(commit);
  }

  @override
  void dispose() {
    removeListener(_logNavigation);
    super.dispose();
  }
}
