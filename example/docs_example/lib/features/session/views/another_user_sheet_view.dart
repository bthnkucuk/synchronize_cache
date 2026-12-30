import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/cubit/user_name_field_cubit.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/users/new`: "Another user…" from the user sheet — any name, in a
/// sheet over the demo. ire's sheet route with a typed result: it pops the
/// name it signs in, or `null` when it was closed.
///
/// The sheet signs the name in itself, once it is closed: its URL can be
/// opened by a link or a refresh, where nobody waits for the result. Opened
/// by the user sheet's "Another user…", it lies over that sheet, and a name
/// signed in closes both.
final class AnotherUserSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  @override
  String get sheetName => 'AnotherUserSheet';

  @override
  AppRoute get parent => TodosTab();

  /// Over the tabs, on the demo's stack — the tab below it is on the tabs'
  /// own path, where nothing can be pushed.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.anotherUser);

  /// Closes the sheet with [name] — and the user sheet it was opened over —
  /// then signs it in: the demo's screens change under no sheet.
  Future<void> signIn(
    AppCoordinator coordinator,
    DemoWindow window,
    String name,
  ) async {
    final sessions = window.session;
    await coordinator.module.windows.run(
      window,
      () => closeWith(
        coordinator,
        result: name,
        alsoClose: (below) => below is UserSheetRoute,
      ),
    );
    await sessions.signIn(name);
  }

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      AnotherUserSheetView(route: this);
}

/// "Sign in as": any name, checked the way the backend checks it.
final class AnotherUserSheetView extends StatelessWidget {
  const new({super.key, required this.route});

  final AnotherUserSheetRoute route;

  @override
  Widget build(BuildContext context) => BlocSignalProvider<UserNameFieldCubit>(
    create: (_) => UserNameFieldCubit(),
    child: Builder(
      builder: (context) {
        final field = context.read<UserNameFieldCubit>();
        void submit() {
          final name = field.controller.text;
          if (field.check(name)) {
            unawaited(
              route.signIn(DI.coordinator, DeviceScope.read(context), name),
            );
          }
        }

        return AppSheetLayout(
          title: 'Sign in as',
          body: BlocSignalBuilder<UserNameFieldCubit, String?>(
            builder: (context, problem) => TextField(
              autofillHints: null,
              controller: field.controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Name',
                errorText: problem,
              ),
              onSubmitted: (_) => submit(),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => unawaited(DI.coordinator.pop()),
              child: const Text('Cancel'),
            ),
            FilledButton(onPressed: submit, child: const Text('Sign in')),
          ],
        );
      },
    ),
  );
}
