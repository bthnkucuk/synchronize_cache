import 'dart:async';

import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:zenrouter/zenrouter.dart';

/// A screen of the demo that needs somebody signed in — a marker the
/// [SignInRequiredRule] reads, as ire's connection rule reads its
/// `RequiresInternet`.
mixin RequiresSignIn on AppRoute {}

/// Sends a visitor of a [RequiresSignIn] screen who is not signed in to
/// `/app/sign-in`, with the URL they asked for as `?next=` — where the
/// sign-in takes them back.
///
/// Whoever was signed in when the app last ran is being signed in again at
/// startup; the rule waits for that first, so a refresh of `/app/todos` does
/// not flash the sign-in at a user who never left.
///
/// The session and the sign-in are the demo's, in the demo's part, which
/// the web build downloads the first time the demo opens: a screen of the
/// demo exists only once that part is loaded, so the rule starts the demo
/// — nothing to do by then — and the demo answers
/// (`AppRouteModule.signInRequired`).
final class SignInRequiredRule extends RedirectRule<AppRoute> {
  const new();

  @override
  FutureOr<RedirectResult<AppRoute>> redirectResult(
    covariant AppCoordinator coordinator,
    AppRoute route,
  ) {
    if (route is! RequiresSignIn) {
      return const RedirectResult.continueRedirect();
    }
    return coordinator.module.signInRequired(route);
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
