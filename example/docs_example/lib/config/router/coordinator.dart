import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/env/env.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/already_signed_in_rule.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/core/deferred_part.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/logging/talker_route_observer.dart';
import 'package:docs_example/features/home/views/not_found_view.dart';
import 'package:docs_example/features/shell/views/part_failed_view.dart';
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

  /// Where a section starts: a URL, because the demo's and the log's
  /// routes are made from their URLs — they are parts the web build
  /// downloads the first time they open ([AppCoordinator.openUri]).
  Uri get start => switch (this) {
    AppSection.home => AppCoordinator.location.landing,
    AppSection.docs => AppCoordinator.location.docs,
    AppSection.demo => AppCoordinator.location.demo,
    AppSection.logs => AppCoordinator.location.logs,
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

  /// What the router makes of a URL — a link from outside, a refresh, the
  /// browser's back and forward. A URL whose part of the app does not
  /// arrive opens the page that says so ([PartFailedRoute]), at that URL,
  /// instead of a navigation that fails with nothing on screen.
  @override
  Future<RouteResolution<AppRoute>> resolveRoute(RouteRequest request) async {
    final resolution = await super.resolveRoute(request);
    if (resolution case ErrorRouteResolution(
      error: final PartLoadFailure failure,
    )) {
      return MatchedRouteResolution(
        request: request,
        route: PartFailedRoute(uri: request.uri, failure: failure),
        statusCode: 503,
      );
    }
    return resolution;
  }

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

  /// What a link to [uri] does ([openLink]), the route made from the URL —
  /// which loads the part of the app it lives in, on the web the first
  /// time. A part that does not arrive opens the page that says so
  /// ([PartFailedRoute]) at [uri].
  ///
  /// [instead] is that page, trying again: it gives way to the route — in
  /// its own place in the history when it is the page on screen — or is
  /// shown again, when the part does not arrive this time either.
  Future<void> openUri(Uri uri, {PartFailedRoute? instead}) {
    final again = instead != null && identical(activePath.activeRoute, instead);
    return runNavigationTransaction(() async {
      final AppRoute route;
      try {
        route = (await parseRouteFromUri(uri))!;
      } on PartLoadFailure catch (failure) {
        await recover(instead ?? PartFailedRoute(uri: uri, failure: failure));
        return;
      }
      if (instead?.stackPath case final NavigationPath<AppRoute> path) {
        path.remove(instead!);
      }
      await recover(route);
    }, historyIntent: again ? .replace : .push);
  }

  /// The section the navigation shows as selected.
  AppSection get section => AppSection.values[module.sections.activeIndex];

  /// The section the site's navigation marks as the one on screen: the
  /// active branch — or none while it shows a URL nobody knew, which is no
  /// section's page (QA 2026-09-28 #5: the 404 marked Home).
  AppSection? get selectedSection {
    final section = this.section;
    return _deepestActive(_pathOf(section)) is RouteNotFound ? null : section;
  }

  StackPath<AppRoute> _pathOf(AppSection section) => switch (section) {
    AppSection.home => module.homePath,
    AppSection.docs => module.docsPath,
    AppSection.demo => module.demoPath,
    AppSection.logs => module.logsPath,
  };

  AppSection _beforeDemo = AppSection.home;

  /// The section of the site the reader was in before the demo — where the
  /// demo window's close button goes back to. Home when the demo was the
  /// first thing they opened.
  AppSection get sectionBeforeDemo => _beforeDemo;

  /// Opens [section] where it was left — or at its start, when it is the
  /// section on screen already, the way a second tap on a tab does, or when
  /// it was left on a URL nobody knew (a 404 is not a place to come back
  /// to). Left on a page whose part did not arrive, it tries that page's
  /// URL again ([openUri]).
  ///
  /// As a link to the route does ([openLink], [openUri]): the demo's start
  /// is its first tab, which closes a todo left over the tabs. A new
  /// browser history entry either way, so back returns to where the reader
  /// came from.
  Future<void> openSection(AppSection section) {
    final path = _pathOf(section);
    final showing = module.sections.activeIndex == section.index;
    final target = showing ? null : _deepestActive(path);
    return switch (target) {
      null || RouteNotFound() => openUri(section.start),
      final PartFailedRoute failed => openUri(failed.uri, instead: failed),
      final route => openLink(route),
    };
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
  /// at every rebuild — every navigation — so it gets a list built once,
  /// and again when a part of the app arrives.
  ///
  /// They are made from their URLs, as the router makes them: a route of a
  /// part the web build loads on demand — the demo, the log, the design
  /// gallery — is on the list once its part is there. Opening the panel
  /// loads them all ([toggleDebugOverlay]).
  @override
  List<AppRoute> get debugRoutes {
    if (debugOverlayOpen) return _quickActions();
    final loaded = AppRouteModule.parts.where((part) => part.isLoaded).length;
    if (_closedQuickActions == null || _closedFor != loaded) {
      _closedFor = loaded;
      _closedQuickActions = List.unmodifiable(_quickActions());
    }
    return _closedQuickActions!;
  }

  List<AppRoute>? _closedQuickActions;
  int? _closedFor;

  List<AppRoute> _quickActions() => [
    for (final uri in [
      location.landing,
      location.design,
      location.designSort,
      location.docs,
      location.docsPage('sync-engine', anchor: 'users'),
      location.docsContents('quick-start'),
      location.siteSearch(text: 'cursor'),
      location.todos,
      location.todo('1'),
      location.notes,
      location.lab,
      location.syncLab,
      location.signIn(next: '/app/notes'),
      location.logs,
    ])
      ?module.routeNow(uri),
  ];

  /// Opening the panel loads the parts of the app the web build loads on
  /// demand — their libraries, nothing started — so that their quick
  /// actions are there.
  @override
  void toggleDebugOverlay() {
    super.toggleDebugOverlay();
    if (debugOverlayOpen) unawaited(_loadPartsForDevtools());
  }

  Future<void> _loadPartsForDevtools() async {
    try {
      await Future.wait([for (final part in AppRouteModule.parts) part.load()]);
    } on PartLoadFailure {
      return;
    }
    if (!_disposed && debugOverlayOpen) notifyListeners();
  }

  bool _disposed = false;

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
    _disposed = true;
    removeListener(_logNavigation);
    super.dispose();
  }
}
