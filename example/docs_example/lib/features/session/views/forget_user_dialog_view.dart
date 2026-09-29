import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/rules/signed_in_user_only_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/material.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app/users/:id/forget`: "Forget … on this device?" — a confirm as a
/// dialog route, ire's `WorkflowDiscardRoute`: pushed over the screen on
/// view and popped with `true` when the user is forgotten, `false` when
/// kept.
///
/// The dialog forgets the user itself, once it is closed: its URL can be
/// opened by a link or a refresh, where nobody waits for the answer. Only
/// for the signed-in user: a URL naming anybody else goes to the first tab
/// ([SignedInUserOnlyRule]). Asked from the user sheet, it lies over that
/// sheet: "Cancel" comes back to it, "Forget" closes both.
final class ForgetUserDialogRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteDialog {
  new({required this.userId});

  /// Whose database on this device goes.
  final String userId;

  @override
  String get dialogName => 'ForgetUserDialog';

  @override
  List<Object?> get props => [userId];

  @override
  List<RedirectRule> get redirectRules => [
    ...super.redirectRules,
    SignedInUserOnlyRule(
      userOf: (route) => (route as ForgetUserDialogRoute).userId,
    ),
  ];

  /// Over the first tab, when it is opened from its URL.
  @override
  AppRoute get parent => TodosTab();

  /// Over the tabs, on the demo's stack — the tab below it is on the tabs'
  /// own path, where nothing can be pushed.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() =>
      appLocation(DemoRouteId.forgetUser, pathParameters: {'id': userId});

  /// Closes the dialog with `true` — and the user sheet it was asked from —
  /// then forgets the user.
  Future<void> confirm(AppCoordinator coordinator, DemoWindow window) async {
    final sessions = window.session;
    await coordinator.module.windows.run(
      window,
      () => closeWith(
        coordinator,
        result: true,
        alsoClose: (below) => below is UserSheetRoute,
      ),
    );
    await sessions.forget(userId);
  }

  /// Closes the dialog with `false`: the user stays, and the sheet it was
  /// asked from, if any, is back.
  Future<void> cancel(AppCoordinator coordinator) => coordinator.pop(false);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      ForgetUserDialogView(route: this);
}

/// What forgetting a user on this device does, and the choice — the
/// design's dialog: the way back, then the danger.
final class ForgetUserDialogView extends StatelessWidget {
  const new({super.key, required this.route});

  final ForgetUserDialogRoute route;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Forget ${route.userId} on this device?'),
    content: const Text(
      'Their database on this device is deleted. What reached the server '
      'comes back at their next sign-in; what was never sent is lost.',
    ),
    actions: [
      TextButton(
        onPressed: () => unawaited(route.cancel(DI.coordinator)),
        child: const Text('Cancel'),
      ),
      FilledButton(
        style: AppButtonStyles.danger(context),
        onPressed: () =>
            unawaited(route.confirm(DI.coordinator, DeviceScope.read(context))),
        child: const Text('Forget'),
      ),
    ],
  );
}
