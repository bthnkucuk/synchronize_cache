import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/logs/model/logs_message.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:flutter/material.dart';

/// `/logs/clear`: "Clear the log?" — a confirm as a dialog route, ire's
/// `WorkflowDiscardRoute`: pushed over the log and popped with `true` when
/// the log is emptied, `false` when it is kept.
///
/// The dialog empties the log itself once it is closed: its URL can be
/// opened by a link or a refresh, where nobody waits for the answer.
final class ClearLogsDialogRoute extends AppRoute
    with StackedRoute, RouteDialog {
  @override
  String get dialogName => 'ClearLogsDialog';

  @override
  AppRoute get parent => LogsRoute();

  @override
  Uri toUri() => appLocation(LogsRouteId.clear);

  /// Closes the dialog with `true`, then empties the log.
  Future<void> confirm(AppCoordinator coordinator) async {
    await coordinator.pop(true);
    try {
      LogsClearedMessage(await DI.logs.clear()).send();
    } on Object catch (error) {
      LogsFailedMessage('clear the log', error).send();
    }
  }

  /// Closes the dialog with `false`: the log stays.
  Future<void> cancel(AppCoordinator coordinator) => coordinator.pop(false);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      ClearLogsDialogView(route: this);
}

/// What clearing the log does, and the choice — the design's dialog: the way
/// back, then the danger.
final class ClearLogsDialogView extends StatelessWidget {
  const new({super.key, required this.route});

  final ClearLogsDialogRoute route;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Clear the log?'),
    content: const Text(
      'Every line kept on this device goes, and leaves the search index '
      'with it. What the app does from now on is written again.',
    ),
    actions: [
      TextButton(
        onPressed: () => unawaited(route.cancel(DI.coordinator)),
        child: const Text('Cancel'),
      ),
      FilledButton(
        style: AppButtonStyles.danger(context),
        onPressed: () => unawaited(route.confirm(DI.coordinator)),
        child: const Text('Clear'),
      ),
    ],
  );
}
