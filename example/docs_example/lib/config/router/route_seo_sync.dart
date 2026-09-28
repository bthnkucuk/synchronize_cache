import 'dart:async';

import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/seo/meta_sink.dart';
import 'package:docs_example/design/design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:zenrouter/zenrouter.dart';

/// Sets the document's title.
typedef TitleWriter = void Function(String title);

/// Keeps the document's title and head in step with the page on screen
/// ([pageOnScreen]): what that page says of itself ([RouteSeo]).
///
/// It listens to the coordinator — every navigation is one notification,
/// a commit — and to what the page says changes its meta
/// ([RouteSeo.seoUpdates]: a query typed into, the docs' list of pages
/// arriving). A notification that leaves the meta as it was — a sheet
/// opened over the page, the anchor of a docs page moving as it is read,
/// the devtools shown — writes nothing: the meta is written once per
/// change.
///
/// The title goes through Flutter's `SystemChrome` ([setDocumentTitle]),
/// which sets `document.title` on the web with any sink; the tags go
/// through [sink]. Off the web there is no document, and nothing is set by
/// default: `MaterialApp.title` names the app in the task switcher.
///
/// In a browser the write of a navigation waits for the frame that reports
/// the page's URL, and one task more ([afterFrame]): Flutter's router
/// reports a URL after its frame, and the engine pushes its history entry
/// from a queue of futures. A title set before that entry exists would name
/// the entry the reader is leaving — what the back button's list shows for
/// it. The first page — the entry the browser loaded — and a change without
/// a navigation — the docs' list of pages arriving — are written at once: a
/// tab opened in the background draws no frame until it is shown, and its
/// title is read before that.
final class RouteSeoSync {
  new({
    required this.coordinator,
    required this.sink,
    TitleWriter? writeTitle,
    bool? afterFrame,
  }) : writeTitle = writeTitle ?? (kIsWeb ? setDocumentTitle : null),
       afterFrame = afterFrame ?? kIsWeb;

  /// Whose page on screen is followed.
  final Coordinator<AppRoute> coordinator;

  /// Where the tags go.
  final MetaSink sink;

  /// Where the title goes; nowhere when `null`.
  final TitleWriter? writeTitle;

  /// Whether a navigation's write waits for the end of the frame and one
  /// more task, as a browser's history needs, or happens at once.
  final bool afterFrame;

  AppRoute? _page;
  Listenable? _updates;
  SeoMeta? _wanted;
  SeoMeta? _written;
  int? _revision;
  bool _scheduled = false;
  bool _disposed = false;

  /// What was written last; `null` before anything was.
  SeoMeta? get written => _written;

  /// Starts following the coordinator. Nothing is on screen before the
  /// router's first navigation; the document then keeps what
  /// `web/index.html` says.
  void start() {
    coordinator.addListener(_update);
    _update();
  }

  /// Stops following — safe after the coordinator is disposed.
  void dispose() {
    _disposed = true;
    coordinator.removeListener(_update);
    _updates?.removeListener(_update);
    _updates = null;
  }

  void _update() {
    if (_disposed) return;
    final page = pageOnScreen(coordinator);
    // Nothing on screen yet — the first route of the app, or of a part on
    // its way: the document keeps what it has.
    if (page == null) return;
    _follow(page);
    // A navigation: a commit published since the last notification, or one
    // on its way — the route on screen is already at a URL the last commit
    // did not publish: a route that takes a new query (zenrouter's
    // `onUpdate`, `updateQueries`) tells before its navigation commits.
    // (Not `isInNavigationTransaction`: its zone reaches every future a
    // transaction started — the docs' list of pages arriving later is not a
    // navigation.)
    final commit = coordinator.lastNavigationCommit;
    final navigating =
        commit?.revision != _revision ||
        coordinator.currentUri != commit?.currentUri;
    _revision = commit?.revision;
    final meta = page is RouteSeo ? page.seo : Site.meta;
    if (meta == _wanted) return;
    _wanted = meta;
    // A write on its way writes the latest meta.
    if (_scheduled) return;
    if (!afterFrame || !navigating || _written == null) {
      _write();
      return;
    }
    _scheduled = true;
    unawaited(
      SchedulerBinding.instance.endOfFrame.then((_) => Timer.run(_write)),
    );
  }

  /// Listens to what [page] says changes its meta, instead of what the page
  /// before said. A query route's notifier is disposed with its route:
  /// removing a listener from it afterwards is allowed.
  void _follow(AppRoute page) {
    if (identical(page, _page)) return;
    _page = page;
    final updates = page is RouteSeo ? page.seoUpdates : null;
    if (identical(updates, _updates)) return;
    _updates?.removeListener(_update);
    _updates = updates?..addListener(_update);
  }

  void _write() {
    _scheduled = false;
    final meta = _wanted;
    if (_disposed || meta == null || meta == _written) return;
    _written = meta;
    writeTitle?.call(meta.title);
    sink.write(meta);
  }
}

/// The page on screen: the root stack's top route, followed down through
/// each layout's active route — the section, the demo's active tab — with
/// the sheets and dialogs on a stack passed over: they lie over the page
/// below them, whose title stays. The search palette (`RouteOverlay`) is a
/// page of its own. `null` while a stack on the way down is empty.
AppRoute? pageOnScreen(Coordinator<AppRoute> coordinator) {
  StackPath<RouteTarget> path = coordinator.root;
  while (true) {
    var route = path.activeRoute;
    if (_liesOver(route)) {
      final stack = path.stack;
      var below = stack.length - 1;
      while (below >= 0 && _liesOver(stack[below])) {
        below--;
      }
      route = below < 0 ? null : stack[below];
    }
    switch (route) {
      case final RouteLayoutParent layout:
        path = layout.resolvePath(coordinator);
      case final AppRoute page:
        return page;
      default:
        return null;
    }
  }
}

/// Whether [route] lies over a page instead of being one.
bool _liesOver(RouteTarget? route) =>
    route is RouteSheet || route is RouteDialog;

/// The browser tab's title: `document.title`, set the way Flutter's `Title`
/// widget sets it — `SystemChrome.setApplicationSwitcherDescription`. On
/// the web the engine also writes [ApplicationSwitcherDescription.primaryColor]
/// into a `theme-color` tag of its own, which the browser reads after
/// `web/index.html`'s: the same paper color, so the two never disagree.
void setDocumentTitle(String title) => unawaited(
  SystemChrome.setApplicationSwitcherDescription(
    ApplicationSwitcherDescription(
      label: title,
      primaryColor: AppColors.light.paper.toARGB32(),
    ),
  ),
);
