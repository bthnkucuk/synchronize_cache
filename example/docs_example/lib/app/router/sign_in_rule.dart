import 'dart:async';

import 'package:zenrouter/zenrouter.dart';

import 'package:docs_example/app/router/app_route.dart';
import 'package:docs_example/app/router/coordinator.dart';
import 'package:docs_example/app/router/demo_routes.dart';

/// Sends a visitor of the demo who is not signed in to `/app/sign-in`, with
/// the URL they asked for as `?next=` — where the sign-in takes them back.
///
/// Whoever was signed in when the app last ran is being signed in again at
/// startup; the rule waits for that first, so a refresh of `/app/todos` does
/// not flash the sign-in screen at a user who never left.
final class SignInRequiredRule extends RedirectRule<AppRoute> {
  const SignInRequiredRule();

  @override
  Future<RedirectResult<AppRoute>> redirectResult(
    covariant AppCoordinator coordinator,
    AppRoute route,
  ) async {
    final session = coordinator.services.session;
    if (!session.isReady) await session.ready;
    if (session.value.signedIn) return const RedirectResult.continueRedirect();
    return RedirectResult.redirectTo(SignInRoute(next: nextOf(route)));
  }

  /// Where the sign-in should lead back to: [route]'s URL without the
  /// sticky query, which the sign-in's own URL carries anyway.
  static String nextOf(AppRoute route) {
    final uri = route.toUri();
    final query = StickyQuery.strip(uri.queryParameters);
    return Uri(
      path: uri.path,
      queryParameters: query.isEmpty ? null : query,
    ).toString();
  }
}
