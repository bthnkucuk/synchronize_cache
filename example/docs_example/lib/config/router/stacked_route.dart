import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

/// A route that is only ever shown over another one: a page over the tab it
/// belongs to, a sheet or a dialog over its page.
///
/// In the app it is opened with zenrouter's stock `coordinator.push`, over
/// whatever is on screen — the page below stays what it was. Nothing here
/// takes part in that.
///
/// Opened from its URL instead — a link, a refresh, the browser's back or
/// forward — nothing may be below it yet: a sheet alone on its stack has no
/// page to cover, a todo alone has no tab to go back to. The router hands
/// such a route to its [deeplinkHandler] ([RouteDeepLink],
/// [DeeplinkStrategy.custom]), which opens [parent] the way its own URL
/// would, then pushes the route over it: `/app/todos/42` restores the todos
/// tab with the todo over it, `/docs/quick-start/contents` the page under
/// its sheet.
mixin StackedRoute on AppRoute implements RouteDeepLink {
  /// The route beneath this one when it is opened from its URL.
  AppRoute get parent;

  bool _openedFromUrl = false;

  /// Whether it was opened from its URL — a link, a refresh — rather than
  /// pushed by the app: then nobody waits for what it pops, and a route
  /// whose answer is worth saying says it itself.
  bool get openedFromUrl => _openedFromUrl;

  @override
  DeeplinkStrategy get deeplinkStrategy => .custom;

  @override
  Future<void> deeplinkHandler(
    covariant BaseCoordinator<AppRoute> coordinator,
    Uri uri,
  ) async {
    final path =
        resolveParentLayout(coordinator)?.resolvePath(coordinator) ??
        coordinator.root;
    // Open already — the browser's back from a page pushed over it: back
    // to it, zenrouter's navigate.
    if (path.stack.contains(this)) return coordinator.navigate(this);
    final fresh = path.stack.isEmpty;
    await coordinator.recover(parent);
    // Over a page already on screen, the parent gets one frame of its own
    // before the route over it comes: a sheet that arrives together with
    // its page leaves that page's text measured before it was ever laid
    // out, once the sheet goes. A stack opened by this URL builds both at
    // once, and the route is simply there.
    if (!fresh) await WidgetsBinding.instance.endOfFrame;
    _openedFromUrl = true;
    await coordinator.pushSilently(this);
  }

  /// Closes this route — the one on top — with [result], and then the route
  /// it lies over when [alsoClose] says that one goes with it: the sheet
  /// whose question this dialog answered, the sheet whose "Another user…"
  /// this sheet signed in.
  ///
  /// A route opened over another is pushed over it (`coordinator.push`),
  /// never in its place: a replaced route is kept by the navigator until
  /// the new one has come in, and then dropped in one frame, under it — the
  /// sheet the user came from vanished a moment after the next one opened.
  /// Closing the two is one step of the history, and they go a frame
  /// apart, so each slides or fades away on its own; taken off in one
  /// frame, the one below would be dropped at once, under the one still
  /// closing.
  Future<void> closeWith(
    BaseCoordinator<AppRoute> coordinator, {
    required bool Function(AppRoute below) alsoClose,
    Object? result,
  }) => coordinator.runNavigationTransaction(() async {
    await coordinator.pop(result);
    final below = coordinator.activePath.activeRoute;
    if (below is! AppRoute || !alsoClose(below)) return;
    await WidgetsBinding.instance.endOfFrame;
    await coordinator.pop();
  }, historyIntent: .replace);
}

/// A route shown as a sheet — ire's `XSheetRoute extends AppRoute with
/// RouteTransition`, with what every sheet of this app shares.
///
/// Every sheet is a place: it has a path like any screen
/// (`/docs/:slug/contents`), a push opens it over the page on screen, back
/// closes it, a refresh brings it back ([StackedRoute]). It sits on the
/// stack of the page it is over — the section's navigator — so closing it
/// closes the sheet and nothing else, and the browser's back to the page
/// is zenrouter's navigate popping back to it. It is presented as the
/// design's sheet ([AppSheet.page]) under [sheetName], which the route
/// observer logs it by.
mixin RouteSheet on StackedRoute implements RouteTransition {
  /// The sheet's page name, for the log.
  String get sheetName;

  /// Whether a tap outside the sheet, a swipe or the back gesture closes
  /// it; a sheet that is not offers the way out itself.
  bool get dismissible => true;

  /// On the stack of the page it is over.
  @override
  Type? get layout => parent.layout;

  @override
  StackTransition<T> transition<T extends RouteUnique>(
    covariant BaseCoordinator<AppRoute> coordinator,
  ) => StackTransition<T>.custom(
    builder: (context) => build(coordinator, context),
    pageBuilder: (context, key, child) => AppSheet.page<Object?>(
      key: key,
      name: sheetName,
      dismissible: dismissible,
      child: child,
    ),
  );

  /// A sheet swiped away, or closed by a tap outside it, leaves its
  /// parent's URL in place of its own: the history entry is replaced, so
  /// back does not open the sheet again. (A `coordinator.pop` replaces the
  /// entry already.)
  @override
  void onDidPop(Object? result, covariant CoordinatorCore? coordinator) {
    coordinator?.recordHistoryIntent(.replace);
    super.onDidPop(result, coordinator);
  }
}

/// A route shown as a dialog — ire's `WorkflowDiscardRoute`: a decision
/// with a path of its own, pushed over the page that asks and popped with a
/// typed result.
///
/// Like a sheet, it sits on the stack of the page it is over and replaces
/// its history entry when it closes. It is presented as the design's dialog
/// ([AppDialog.page]) under [dialogName].
mixin RouteDialog on StackedRoute implements RouteTransition {
  /// The dialog's page name, for the log.
  String get dialogName;

  /// Whether a tap on the barrier or the back gesture closes it.
  bool get dismissible => true;

  /// On the stack of the page it is over.
  @override
  Type? get layout => parent.layout;

  @override
  StackTransition<T> transition<T extends RouteUnique>(
    covariant BaseCoordinator<AppRoute> coordinator,
  ) => StackTransition<T>.custom(
    builder: (context) => build(coordinator, context),
    pageBuilder: (context, key, child) => AppDialog.page<Object?>(
      key: key,
      name: dialogName,
      dismissible: dismissible,
      child: child,
    ),
  );

  /// Closed by a tap on the barrier, it leaves the URL of the page below in
  /// place of its own.
  @override
  void onDidPop(Object? result, covariant CoordinatorCore? coordinator) {
    coordinator?.recordHistoryIntent(.replace);
    super.onDidPop(result, coordinator);
  }
}
