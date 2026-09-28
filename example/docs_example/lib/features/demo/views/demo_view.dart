import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:flutter/widgets.dart';

// The demo's layouts and its index are in the main bundle — the site's
// sections name them — and the demo's screens name them from here.
export 'package:docs_example/features/demo/views/demo_layout.dart'
    show DemoIndexRoute, DemoLayout;

/// Keeps the demo's screens and the session in step — from beside the
/// demo's navigator, once the demo has started ([DemoLayout]).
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
  const new({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocSignalListener<SessionCubit, SessionState>(
        bloc: DI.session,
        listenWhen: (previous, current) =>
            !identical(previous.session, current.session) ||
            previous.opening != current.opening,
        listener: (context, state) => unawaited(follow(state)),
        child: const SizedBox.shrink(),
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
