import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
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
final class SignInRequiredRule extends RedirectRule<AppRoute> {
  const new();

  @override
  FutureOr<RedirectResult<AppRoute>> redirectResult(
    CoordinatorCore coordinator,
    AppRoute route,
  ) {
    if (route is! RequiresSignIn) {
      return const RedirectResult.continueRedirect();
    }
    return _signedIn(route);
  }

  Future<RedirectResult<AppRoute>> _signedIn(AppRoute route) async {
    final session = DI.session;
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
