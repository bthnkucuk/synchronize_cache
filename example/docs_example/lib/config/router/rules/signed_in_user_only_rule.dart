import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:zenrouter/zenrouter.dart';

/// A route about one user that only that user may open — the destructive
/// `/app/users/:id/forget`: a link naming anybody else goes to the first
/// tab instead. A route-local rule, after the app-wide ones: whoever gets
/// here is signed in.
///
/// Without it, bob signed in could be sent `/app/users/alice/forget`, and
/// one tap on the confirm would delete alice's database on this device —
/// with whatever of hers was never sent. The user sheet only ever offers
/// the signed-in user; the URL now agrees.
final class SignedInUserOnlyRule extends RedirectRule<AppRoute> {
  const new({required this.userOf});

  /// The user [route] is about.
  final String Function(AppRoute route) userOf;

  @override
  RedirectResult<AppRoute> redirectResult(
    CoordinatorCore coordinator,
    AppRoute route,
  ) => userOf(route) == DI.session.value.userId
      ? const RedirectResult.continueRedirect()
      : RedirectResult.redirectTo(TodosTab());
}
