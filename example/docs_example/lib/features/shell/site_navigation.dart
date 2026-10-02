import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:zenrouter/zenrouter.dart';

/// The sections of the site, in the order its navigation shows them: the
/// branches of the route module's `sections`.
enum AppSection {
  home,
  docs,
  demo,
  logs;

  /// Where a section starts: a URL — the log's page is a part of the app
  /// the web build downloads the first time it opens, made from its URL,
  /// and the demo's start goes on to its first tab, another.
  Uri get start => switch (this) {
    AppSection.home => appLocation(HomeRouteId.landing),
    AppSection.docs => appLocation(DocsRouteId.overview),
    AppSection.demo => appLocation(DemoRouteId.root),
    AppSection.logs => appLocation(LogsRouteId.logs),
  };
}

/// How the site's own navigation opens things — the rail and the bottom
/// bar, the demo window's way back to the site, a link on a page: what the
/// URL would do (zenrouter's `recover`), as a step of the browser's history.
///
/// One per app (`DI.site`), following the sections' branches: the shell
/// reads the selected section from it.
final class SiteNavigation {
  new(this.coordinator) : _sections = coordinator.module.sections {
    _sections.addListener(_remember);
  }

  final AppCoordinator coordinator;
  final BranchedStackPath<AppRoute> _sections;

  /// The section on screen: the active branch.
  AppSection get section => AppSection.values[_sections.activeIndex];

  /// The section the navigation marks as the one on screen — none while it
  /// shows a URL nobody knew, which is no section's page (QA 2026-09-28 #5).
  AppSection? get selectedSection =>
      _shownIn(section) is RouteNotFound ? null : section;

  /// The section the reader was in before the demo — where the demo
  /// window's close goes back to. Home when the demo came first.
  AppSection get beforeDemo => _beforeDemo;
  AppSection _beforeDemo = AppSection.home;

  /// What a link to [route] does: what its URL does — a tab closes what
  /// lies over the tabs, a route shown over another brings its parent, any
  /// other is navigated to — with a history entry of its own.
  Future<void> openLink(AppRoute route) =>
      _asLink(() => coordinator.recover(route));

  /// Opens [section] where it was left — or at its start: tapped again, as
  /// a tab bar does; when it holds nothing yet; when it was left on a URL
  /// nobody knew. A page whose part did not arrive tries again when it is
  /// opened (`PartFailedRoute`).
  Future<void> openSection(AppSection section) {
    final left = section == this.section ? null : _shownIn(section);
    return switch (left) {
      null ||
      RouteNotFound() => _asLink(() => coordinator.recoverUri(section.start)),
      final route => openLink(route),
    };
  }

  /// Whether back — Android's key or gesture — is the site's to answer
  /// once the section on screen has nothing of its own left to pop (a
  /// sheet, a page over its first): everywhere but Home ([back]). At Home
  /// there is nowhere to go back to, and the system takes the app away, as
  /// it does at any app's start.
  bool get takesBack => section != AppSection.home;

  /// Back where the section on screen has nothing of its own left to pop:
  /// the site's own way back. In the demo an item tab goes to its section
  /// first, as its head's arrow does; then the window goes where its close
  /// goes ("Back to the site": the section the demo was opened from, the
  /// window in the page again). The docs and the log go to Home, the
  /// site's start.
  ///
  /// The sections are branches, and each one's first page is the bottom of
  /// its own stack: nothing pops there, and without this Android's back
  /// left the app from the demo and from a docs page (the Android round's
  /// A2) — on a phone, where the window's close is the only other way back.
  Future<void> back() async {
    switch (section) {
      case AppSection.home:
        return;
      case AppSection.demo:
        final window = coordinator.module.windows.focused;
        if (await coordinator.module.demo.back(window)) return;
        window.chrome.setMaximized(false);
        await openSection(beforeDemo);
      case AppSection.docs || AppSection.logs:
        await openSection(AppSection.home);
    }
  }

  /// What [section] shows: its branch, followed down through each layout's
  /// active route — the demo's window to its tab.
  AppRoute? _shownIn(AppSection section) {
    RouteTarget? route = _sections.stack[section.index];
    while (route is RouteLayout) {
      route = route.resolvePath(coordinator).activeRoute;
    }
    return route as AppRoute?;
  }

  Future<void> _asLink(Future<void> Function() navigation) =>
      coordinator.runNavigationTransaction(navigation, historyIntent: .push);

  void _remember() {
    if (section != AppSection.demo) _beforeDemo = section;
  }
}
