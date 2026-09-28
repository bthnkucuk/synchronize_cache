import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/force_to_todos_rule.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

/// The demo section of the site: its stack — the sign-in, or the demo's
/// window ([DemoTabsLayout]) with the sheets and dialogs over it — kept in
/// step with the session by [DemoView].
final class DemoLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.demoPath;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DemoView(body: buildPath(coordinator));
}

/// `/app`: the demo starts at its first tab — a redirect-only route, whose
/// own rule comes after the app-wide ones.
final class DemoIndexRoute extends AppRoute {
  @override
  Type? get layout => DemoLayout;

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

/// Keeps the demo's screens and the session in step.
///
/// The router's rules decide where a visitor may go; this decides what
/// happens when the session changes under a visitor who is already there.
///
/// - A session closes (a sign-out, a switch, "Forget"): its tabs and their
///   unsaved edits close with it — another user's items are not this one's.
/// - Nobody is signed in any more: the window gives way to the sign-in,
///   which will bring the reader back where they were (`?next=`).
/// - Somebody signed in while the sign-in was on screen: it gives way to
///   where they were going, opened the way its URL would be — a tab with
///   the window around it, a sheet over the tab it belongs to — in the
///   sign-in's place in the history.
final class DemoView extends StatelessWidget {
  const new({super.key, required this.body});

  /// The demo's navigator.
  final Widget body;

  @override
  Widget build(BuildContext context) =>
      BlocSignalListener<SessionCubit, SessionState>(
        bloc: DI.session,
        listenWhen: (previous, current) =>
            !identical(previous.session, current.session) ||
            previous.opening != current.opening,
        listener: (context, state) => unawaited(follow(state)),
        child: body,
      );

  /// What the demo does when the session becomes [state].
  static Future<void> follow(SessionState state) async {
    final coordinator = DI.coordinator;
    final module = coordinator.module;
    // Where the reader was: the sign-in brings them back there.
    final showing = showingIn(coordinator);
    if (!state.signedIn) {
      // The session that closed takes its tabs and drafts along.
      module.demoTabs.closeOpened();
      DI.drafts.clear();
    }
    if (state.signedIn) {
      if (showing is SignInRoute) {
        final destination = await showing.destination(coordinator);
        await coordinator.runNavigationTransaction(() async {
          module.demoPath.remove(showing);
          await coordinator.recover(destination);
        }, historyIntent: .replace);
      }
    } else if (state.opening == null && showing is RequiresSignIn) {
      final next = SignInRequiredRule.nextOf(showing);
      await coordinator.runNavigationTransaction(() async {
        module.demoPath.reset();
        await coordinator.navigate(SignInRoute(next: next));
      }, historyIntent: .replace);
    }
  }

  /// The demo's route on screen: the top of its stack, or the tab the
  /// window shows.
  static AppRoute? showingIn(AppCoordinator coordinator) {
    final top = coordinator.module.demoPath.activeRoute;
    return top is DemoTabsLayout
        ? coordinator.module.demoTabs.activeRoute
        : top;
  }
}
