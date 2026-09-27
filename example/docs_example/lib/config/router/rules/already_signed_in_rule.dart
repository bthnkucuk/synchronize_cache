import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:zenrouter/zenrouter.dart';

/// Sends somebody who is signed in on from the sign-in to where it leads:
/// its `?next=`, or the first tab.
///
/// Like the sign-in-required rule, it waits for the startup sign-in, so a
/// refresh of the sign-in's URL by somebody who never left goes on at once.
final class AlreadySignedInRule extends RedirectRule<AppRoute> {
  const new();

  @override
  FutureOr<RedirectResult<AppRoute>> redirectResult(
    covariant AppCoordinator coordinator,
    AppRoute route,
  ) {
    if (route is! SignInRoute) return const RedirectResult.continueRedirect();
    return _goOn(coordinator, route);
  }

  Future<RedirectResult<AppRoute>> _goOn(
    AppCoordinator coordinator,
    SignInRoute route,
  ) async {
    final session = DI.session;
    if (!session.isReady) await session.ready;
    if (!session.value.signedIn) {
      return const RedirectResult.continueRedirect();
    }
    return RedirectResult.redirectTo(await route.destination(coordinator));
  }
}
