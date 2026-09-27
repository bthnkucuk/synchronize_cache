import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

import 'package:docs_example/design/design.dart';
import 'package:docs_example/app/router/app_route.dart';
import 'package:docs_example/app/router/coordinator.dart';

/// A route that is only ever shown over another one — a detail over the
/// tab it belongs to, a sheet over its page.
///
/// Opened by a link or a refresh, it finds its [parent] beneath it:
/// [AppCoordinator.navigate] goes to the parent first — and to the parent's
/// parent, when that is stacked too — so `/app/todos/42/edit` restores the
/// todo tab, the todo over it, and the edit sheet over that. Back from it
/// goes to the parent, which is on the stack below.
abstract interface class StackedRoute {
  /// The route beneath this one.
  AppRoute get parent;
}

/// A route shown as a sheet over its [parent].
///
/// A sheet with content of its own is a place, so it has a URL like any
/// screen (`/docs/:slug/contents`, `/app/todos/:id/edit`): a link opens it,
/// the browser's back button closes it, a refresh brings it back over its
/// parent. It sits on its parent's stack, so `pop` closes the sheet and
/// nothing else.
///
/// The sheet itself is the design system's ([AppSheet.page]); a subclass
/// only builds what is inside it.
abstract class SheetRoute extends AppRoute
    with RouteTransition
    implements StackedRoute {
  /// Whether a tap outside the sheet, or a swipe, closes it.
  bool get dismissible => true;

  /// What the sheet shows.
  Widget buildSheet(AppCoordinator coordinator, BuildContext context);

  /// On its parent's stack.
  @override
  Type? get layout => parent.layout;

  @override
  StackTransition<T> transition<T extends RouteUnique>(
    covariant AppCoordinator coordinator,
  ) => StackTransition<T>.custom(
    builder: (context) => buildSheet(coordinator, context),
    pageBuilder: (context, key, child) =>
        AppSheet.page<void>(key: key, child: child, dismissible: dismissible),
  );

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      buildSheet(coordinator, context);

  /// A sheet swiped away or closed from inside leaves its parent's URL in
  /// place of its own: the history entry is replaced, so back does not open
  /// the sheet again.
  @override
  void onDidPop(Object? result, covariant CoordinatorCore? coordinator) {
    coordinator?.recordHistoryIntent(NavigationHistoryIntent.replace);
    super.onDidPop(result, coordinator);
  }
}
