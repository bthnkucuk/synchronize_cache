import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/design/discard`: "Discard this change?" — a confirm as a dialog route
/// over the gallery, ire's `WorkflowDiscardRoute`. It pops `true` to
/// discard, `false` to keep the change, and nothing when it is dismissed;
/// the gallery says what came back ([decided]). Opened from its URL, where
/// nobody waits for the answer, it says it itself.
final class DesignDiscardDialogRoute extends AppRoute
    with StackedRoute, RouteDialog {
  @override
  String get dialogName => 'DesignDiscardDialog';

  /// What the answer [discard] says.
  static Message decided({required bool discard}) => discard
      ? const Message('Change discarded', importance: MessageImportance.warning)
      : const Message(
          'Change kept in the queue',
          importance: MessageImportance.info,
        );

  bool _said = false;

  @override
  void onDidPop(Object? result, covariant CoordinatorCore? coordinator) {
    super.onDidPop(result, coordinator);
    // Once — the path's pop and the navigator's both call this — and after
    // the navigator's update, which the second comes from.
    if (_said || !openedFromUrl || result is! bool) return;
    _said = true;
    scheduleMicrotask(decided(discard: result).send);
  }

  @override
  AppRoute get parent => DesignRoute();

  @override
  Uri toUri() => appLocation(DesignRouteId.discard);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const DesignDiscardDialogView();
}

/// The design's dialog: the way back, then the danger.
final class const DesignDiscardDialogView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Discard this change?'),
    content: const Text(
      'The queued change is thrown away. What you see here stays, but the '
      'server never learns about it.',
    ),
    actions: [
      TextButton(
        onPressed: () => unawaited(DI.coordinator.pop(false)),
        child: const Text('Keep it queued'),
      ),
      FilledButton(
        style: AppButtonStyles.danger(context),
        onPressed: () => unawaited(DI.coordinator.pop(true)),
        child: const Text('Discard'),
      ),
    ],
  );
}
