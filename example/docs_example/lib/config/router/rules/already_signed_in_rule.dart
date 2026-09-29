import 'dart:async';

import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:zenrouter/zenrouter.dart';

/// The demo's sign-in, as the app-wide chain knows it: the page itself is
/// the demo's `SignInRoute`, in the demo's part, which the main bundle
/// never names.
mixin SignInPage on AppRoute {}

/// Sends somebody who is signed in on from the sign-in to where it leads:
/// its `?next=`, or the first tab.
///
/// Like the sign-in-required rule, it waits for the startup sign-in, so a
/// refresh of the sign-in's URL by somebody who never left goes on at once.
/// The session is the demo's: the rule starts the demo and the demo answers
/// (`DemoHost.alreadySignedIn`).
final class AlreadySignedInRule extends RedirectRule<AppRoute> {
  const new();

  @override
  FutureOr<RedirectResult<AppRoute>> redirectResult(
    covariant AppCoordinator coordinator,
    AppRoute route,
  ) {
    if (route is! SignInPage) return const RedirectResult.continueRedirect();
    return coordinator.module.demo.alreadySignedIn(coordinator, route);
  }
}
