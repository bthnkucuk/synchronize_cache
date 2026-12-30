import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/tables/data/feature_repository.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/tables/views/tables_view.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/tables/purge`: "Give up on the label edits never sent?" — the
/// confirm before the label edits that waited longer than a minute leave
/// the outbox, as a dialog route over the Tables page. It names every one
/// of them, and pops how many went.
///
/// It gives them up itself: opened by its URL, nobody waits for the answer.
final class TablesPurgeDialogRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteDialog {
  @override
  String get dialogName => 'TablesPurgeDialog';

  /// Opened by its URL, over the Tables page at the labels.
  @override
  AppRoute get parent =>
      TablesTab(queries: const {TablesTab.tableKey: FeatureKinds.labels});

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.tablesPurge);

  /// Gives the edits up, then closes the dialog with how many went — the
  /// page that asked says so.
  Future<void> confirm(AppCoordinator coordinator, Session session) async {
    final gone = await _repository(session).purgeLabelEdits();
    await coordinator.pop(gone);
  }

  /// Closes the dialog: the edits stay queued.
  Future<void> cancel(AppCoordinator coordinator) => coordinator.pop(0);

  static FeatureRepository _repository(Session session) => FeatureRepository(
    session.db,
    userId: session.userId,
    deviceId: session.environment.device.id,
  );

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final session = DI.session.value.session;
    if (session == null) return const SizedBox.shrink();
    return TablesPurgeDialogView(route: this, session: session);
  }
}

/// What giving up does, every edit it would drop, and the choice: the way
/// back, then the danger.
final class TablesPurgeDialogView extends StatelessWidget {
  const new({super.key, required this.route, required this.session});

  final TablesPurgeDialogRoute route;
  final Session session;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<StaleEdit>>(
    future: TablesPurgeDialogRoute._repository(session).staleLabelEdits(),
    builder: (context, snapshot) {
      final stale = snapshot.data ?? const <StaleEdit>[];
      final none = snapshot.hasData && stale.isEmpty;
      final theme = Theme.of(context);
      return AlertDialog(
        title: Text(
          none
              ? 'No label edit has waited a minute'
              : 'Give up on the label edits never sent?',
        ),
        content: AppPending(
          pending: !snapshot.hasData,
          label: 'Reading the outbox',
          builder: (context) => Column(
            mainAxisSize: .min,
            crossAxisAlignment: .stretch,
            children: [
              Text(
                none
                    ? 'Every label edit that waits was queued less than a '
                          'minute ago: nothing to give up.'
                    : 'These waited unsent for a minute or more. They leave '
                          'the outbox; the labels here keep what was typed, '
                          'and the server never gets it — until the server\'s '
                          'version changes, or a full resync.',
                style: theme.textTheme.bodyMedium,
              ),
              for (final (:entry, :name) in stale) ...[
                const SizedBox(height: AppTokens.spaceSm),
                Text(
                  '“$name” — ${entry.isCreate
                      ? 'created'
                      : entry.changedFields == null
                      ? 'every field'
                      : entry.changedFields!.join(', ')} · queued '
                  '${clockTime(entry.queuedAt)}',
                  style: AppTypography.of(context).data,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => unawaited(route.cancel(DI.coordinator)),
            child: Text(none ? 'Close' : 'Keep them queued'),
          ),
          if (!none)
            FilledButton(
              style: AppButtonStyles.danger(context),
              onPressed: snapshot.hasData
                  ? () => unawaited(route.confirm(DI.coordinator, session))
                  : null,
              child: const Text('Give them up'),
            ),
        ],
      );
    },
  );
}
