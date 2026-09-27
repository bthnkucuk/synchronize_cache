import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:flutter/material.dart';

/// `/design/discard`: "Discard this change?" — a confirm as a dialog route
/// over the gallery, ire's `WorkflowDiscardRoute`. It pops `true` to
/// discard, `false` to keep the change, and nothing when it is dismissed.
final class DesignDiscardDialogRoute extends AppRoute
    with StackedRoute, RouteDialog {
  @override
  String get dialogName => 'DesignDiscardDialog';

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
