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
import 'package:docs_example/features/session/model/user_names.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// `/app/user`: who is signed in on this device, and the way to somebody
/// else — a sheet over the demo's window: the user pill's menu on a phone
/// (on a tablet or a desktop the pill opens the same entries next to
/// itself, [menu]), and the URL that names them anywhere.
///
/// It offers the other users by name — the demo's and whoever signed in on
/// this device before — "Another user…" (a sheet of its own), "Sign out",
/// and "Forget … on this device" (a confirm dialog). The sheet and the
/// dialog open over this one, which stays under them: back from them — or
/// their Cancel — comes back here, and what they do closes both
/// ([StackedRoute.closeWith]).
final class UserSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  @override
  String get sheetName => 'UserSheet';

  /// Opened by its URL, over the first tab.
  @override
  AppRoute get parent => TodosTab();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.user);

  /// Opens the sheet over the window the reader is in — the user pill's
  /// menu on a phone. (Not in a navigation transaction: a push completes
  /// when its route is closed, and a transaction that waited for it would
  /// hold every navigation after it.)
  static Future<void> open(AppCoordinator coordinator) =>
      coordinator.push(UserSheetRoute());

  /// The users of [window]'s device as the pill's menu has them — the
  /// entries of the sheet, in its order: the signed-in user marked, the
  /// others to switch to, "Another user…", "Sign out" and "Forget …". A
  /// pick has closed the menu already; what it opens is a route over the
  /// window the reader is in — [window], whose pill they tapped.
  static List<AppMenuEntry> menu(
    AppCoordinator coordinator,
    DemoWindow window,
  ) {
    final state = window.session.value;
    final userId = state.userId ?? state.opening ?? '';
    return [
      AppMenuHeading('Users on ${window.device.label}'),
      AppMenuItem(
        label: userId,
        icon: LucideIcons.userRoundCheck,
        selected: true,
        hint: 'signed in',
        // Already the one on screen: the pick only closes the menu.
        onSelected: () {},
      ),
      for (final user in othersOf(state))
        AppMenuItem(
          label: user,
          icon: LucideIcons.arrowLeftRight,
          hint: state.knownUsers.contains(user) ? 'data here' : 'new here',
          onSelected: () => unawaited(window.session.signIn(user)),
        ),
      const AppMenuDivider(),
      AppMenuItem(
        label: 'Another user…',
        icon: LucideIcons.userRoundPlus,
        onSelected: () => unawaited(coordinator.push(AnotherUserSheetRoute())),
      ),
      const AppMenuDivider(),
      AppMenuItem(
        label: 'Sign out',
        icon: LucideIcons.logOut,
        onSelected: () => unawaited(window.session.signOut()),
      ),
      AppMenuItem(
        label: 'Forget $userId…',
        icon: LucideIcons.userRoundX,
        destructive: true,
        onSelected: () =>
            unawaited(coordinator.push(ForgetUserDialogRoute(userId: userId))),
      ),
    ];
  }

  /// The users [state]'s device can switch to: whoever signed in on it
  /// before, and the demo's own — but the one signed in.
  static List<String> othersOf(SessionState state) {
    final userId = state.userId ?? state.opening ?? '';
    return [
      for (final user in {...state.knownUsers, ...demoUsers})
        if (user != userId) user,
    ];
  }

  /// Closes the sheet, then signs [user] in on [window]'s device: the
  /// window is built again for them.
  Future<void> switchTo(
    AppCoordinator coordinator,
    DemoWindow window,
    String user,
  ) async {
    final sessions = window.session;
    await coordinator.module.windows.run(window, coordinator.pop);
    await sessions.signIn(user);
  }

  /// "Another user…": the sheet that asks for any name, over this one.
  /// It never takes this one's place: a replaced sheet is dropped by the
  /// navigator in one frame, a moment after the next one came in.
  Future<void> anotherUser(AppCoordinator coordinator) =>
      coordinator.push(AnotherUserSheetRoute());

  /// Closes the sheet, then signs out of [window]'s device: the window
  /// shows its sign-in.
  Future<void> signOut(AppCoordinator coordinator, DemoWindow window) async {
    final sessions = window.session;
    await coordinator.module.windows.run(window, coordinator.pop);
    await sessions.signOut();
  }

  /// "Forget … on this device": the confirm, over this sheet.
  Future<void> forget(AppCoordinator coordinator, String userId) =>
      coordinator.push(ForgetUserDialogRoute(userId: userId));

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      UserSheetView(route: this);
}

/// The signed-in user, marked, then the other users and what can be done —
/// the design's list rows, each with its icon.
final class UserSheetView extends StatelessWidget {
  const new({super.key, required this.route});

  final UserSheetRoute route;

  @override
  Widget build(BuildContext context) {
    final window = DeviceScope.of(context);
    return BlocSignalBuilder<SessionCubit, SessionState>(
      bloc: window.session,
      builder: (context, state) {
        final userId = state.userId ?? state.opening ?? '';
        final others = UserSheetRoute.othersOf(state);
        final coordinator = DI.coordinator;
        return AppSheetLayout(
          title: 'Signed in as $userId',
          subtitle:
              'On ${window.device.label}, every user has a database of their '
              'own.',
          body: Column(
            crossAxisAlignment: .stretch,
            children: [
              AppListRow(
                key: const ValueKey('signed-in'),
                selected: true,
                leading: const Icon(LucideIcons.userRoundCheck),
                title: Text(userId),
                subtitle: const Text('Signed in — the data on screen'),
              ),
              for (final user in others)
                AppListRow(
                  key: ValueKey(user),
                  leading: const Icon(LucideIcons.arrowLeftRight),
                  title: Text('Switch to $user'),
                  subtitle: Text(
                    state.knownUsers.contains(user)
                        ? 'Their data is on this device'
                        : 'New on this device',
                  ),
                  onTap: () =>
                      unawaited(route.switchTo(coordinator, window, user)),
                ),
              AppListRow(
                leading: const Icon(LucideIcons.userRoundPlus),
                title: const Text('Another user…'),
                subtitle: const Text('Any name: $userNameRule.'),
                onTap: () => unawaited(route.anotherUser(coordinator)),
              ),
              AppListRow(
                leading: const Icon(LucideIcons.logOut),
                title: const Text('Sign out'),
                subtitle: const Text(
                  'Your data stays on this device, unsent changes too.',
                ),
                onTap: () => unawaited(route.signOut(coordinator, window)),
              ),
              AppListRow(
                showDivider: false,
                leading: const Icon(LucideIcons.userRoundX),
                title: Text('Forget $userId on this device'),
                subtitle: const Text(
                  'Deletes your database here — it asks first.',
                ),
                onTap: () => unawaited(route.forget(coordinator, userId)),
              ),
            ],
          ),
        );
      },
    );
  }
}
