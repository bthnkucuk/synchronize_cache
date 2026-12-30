import 'dart:async';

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
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/sync/discard`: "Discard the stuck changes?" — the confirm before
/// the changes that ran out of retries are thrown away, as a dialog route
/// over the window. It pops `true` when they were discarded.
///
/// It discards them itself: opened by its URL, nobody waits for the
/// answer.
final class SyncDiscardDialogRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteDialog {
  @override
  String get dialogName => 'SyncDiscardDialog';

  /// Opened by its URL, over the sync panel.
  @override
  AppRoute get parent => SyncPanelSheetRoute();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.syncDiscard);

  /// Closes the dialog, then throws the stuck changes away: their items go
  /// back to what the server has.
  Future<void> confirm(AppCoordinator coordinator, DemoWindow window) async {
    final sync = window.session.value.session?.sync.service;
    await coordinator.module.windows.run(window, () => coordinator.pop(true));
    await sync?.discardStuck();
  }

  /// Closes the dialog: the changes stay stuck, and can be retried.
  Future<void> cancel(AppCoordinator coordinator) => coordinator.pop(false);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      SyncDiscardDialogView(route: this);
}

/// What discarding does, and the choice: the way back, then the danger.
final class SyncDiscardDialogView extends StatelessWidget {
  const new({super.key, required this.route});

  final SyncDiscardDialogRoute route;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Discard the stuck changes?'),
    content: const Text(
      'They are thrown away for good, and their items go back to what the '
      'server has — what was changed here is undone. While the server '
      'cannot be reached, nothing is thrown away.',
    ),
    actions: [
      TextButton(
        onPressed: () => unawaited(route.cancel(DI.coordinator)),
        child: const Text('Keep them queued'),
      ),
      FilledButton(
        style: AppButtonStyles.danger(context),
        onPressed: () =>
            unawaited(route.confirm(DI.coordinator, DeviceScope.read(context))),
        child: const Text('Discard'),
      ),
    ],
  );
}
