import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario_scratch.dart';
import 'package:docs_example/features/lab/data/scenarios/scratch_reset.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/tables/views/tables_view.dart';
import 'package:material_ui/material_ui.dart';

/// A list of the lab's scenarios: what it is called, where it lives, and
/// the URL of the dialog that resets its scratch database.
enum ScenarioList {
  sync(
    'sync scenarios',
    DemoRouteId.syncLabReset,
    'Every sync scenario empties the todos, the notes, the outbox and the '
        'cursors before it runs. A reset empties every other table as well — '
        'whatever a probe or an edge case left there.',
  ),
  search(
    'search scenarios',
    DemoRouteId.searchLabReset,
    'Every run leaves a search index behind, one table per user it made '
        'up. Each run now drops them before it starts — a damaged one used '
        'to break every run after it — and a reset drops them at once.',
  ),
  users(
    'user scenarios',
    DemoRouteId.usersLabReset,
    'The user scenarios switch users on devices of their own — SCENARIO '
        'and SCENARIO2 — and forget them when a run ends: this database '
        'stays empty, and a reset empties it again.',
  ),
  tables(
    'table scenarios',
    DemoRouteId.tablesReset,
    'Every table scenario empties the tables it writes before it runs. A '
        'reset empties every other table as well.',
  );

  const new(this.label, this.resetId, this.why);

  /// What the list is called in a sentence: "the search scenarios".
  final String label;

  /// The id of the dialog that resets its scratch database.
  final DemoRouteId resetId;

  /// What its runs leave behind, and what a reset adds to that.
  final String why;

  /// The list [name] names — a scenario page's `ScenariosCubit.name` —
  /// or `null`.
  static ScenarioList? named(String name) => values.asNameMap()[name];

  /// The scratch database's file on the device.
  String get database => '${ScenarioScratch.prefix}_$name';

  /// The page the list is on.
  AppRoute get page => switch (this) {
    sync => SyncLabRoute(),
    search => SearchLabRoute(),
    users => UsersLabRoute(),
    tables => TablesTab(),
  };
}

/// `/app/lab/search/reset` (and `sync`, `users`, `/app/tables/reset`):
/// "Reset the scratch database of the search scenarios?" — a dialog route
/// over the page of the list. Every run wipes what its scenarios write;
/// this empties everything, at once: every row, and every table the search
/// index made — the way back when a run fails on what an earlier one left
/// (QA round 3's N1: an index damaged by one run broke every run after it,
/// in that browser, for good).
///
/// It resets the database itself, once it is closed: opened by its URL,
/// nobody waits for the answer. The window says what went. A reset waits
/// for the scenario under way, if one is ([ScenarioScratchList.exclusive]).
final class ScenarioResetDialogRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteDialog {
  new({required this.list});

  /// The dialog of the list named [list] (`ScenarioList.name`) — what the
  /// router's bindings build, with a name rather than the enum: the
  /// bindings are in the main unit, and a use of the enum's `values` there
  /// took the whole demo into `main.dart.js` (+1.1 MB, the demo's part
  /// gone).
  factory named(String list) =>
      ScenarioResetDialogRoute(list: ScenarioList.values.byName(list));

  final ScenarioList list;

  @override
  List<Object?> get props => [list];

  @override
  String get dialogName => 'ScenarioResetDialog';

  /// Opened by its URL, over the list's page.
  @override
  AppRoute get parent => list.page;

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(list.resetId);

  /// Closes the dialog, then empties the list's scratch database on
  /// [window]'s device.
  Future<void> confirm(AppCoordinator coordinator, DemoWindow window) async {
    final session = window.session.value.session;
    await coordinator.module.windows.run(window, () => coordinator.pop(true));
    if (session == null) return;
    try {
      final done = await session.scratch.of(list.name).reset();
      window.messages.send(ScratchResetMessage(list, done));
    } on Object catch (error) {
      window.messages.send(ScratchResetFailedMessage(list, error));
    }
  }

  /// Closes the dialog: the database stays as it is.
  Future<void> cancel(AppCoordinator coordinator) => coordinator.pop(false);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      ScenarioResetDialogView(route: this);
}

/// What a reset empties, what it leaves alone, and the choice: the way back,
/// then the danger.
final class ScenarioResetDialogView extends StatelessWidget {
  const new({super.key, required this.route});

  final ScenarioResetDialogRoute route;

  @override
  Widget build(BuildContext context) {
    final list = route.list;
    final user = DeviceScope.of(context).session.value.session?.userId;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('Reset the scratch database of the ${list.label}?'),
      content: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .stretch,
        children: [
          Text(
            'The ${list.label} run on a database of their own on this '
            'device. A reset empties all of it now: every row, the outbox, '
            'and every table of the search index, of every user a run made '
            'up. Nothing of ${user ?? 'the signed-in user'}\'s — here or on '
            'the server — and the results on the page stay until the next '
            'run.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppTokens.spaceSm),
          Text(list.why, style: theme.textTheme.bodyMedium),
          const SizedBox(height: AppTokens.spaceSm),
          Text(list.database, style: AppTypography.of(context).data),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => unawaited(route.cancel(DI.coordinator)),
          child: const Text('Keep it'),
        ),
        FilledButton(
          style: AppButtonStyles.danger(context),
          onPressed: () => unawaited(
            route.confirm(DI.coordinator, DeviceScope.read(context)),
          ),
          child: const Text('Reset it'),
        ),
      ],
    );
  }
}

/// "The scratch database of the search scenarios is empty".
final class ScratchResetMessage extends Message with HasToastDetail {
  new(ScenarioList list, this.done)
    : super(
        'The scratch database of the ${list.label} is empty',
        importance: MessageImportance.success,
        code: 'scratch-reset',
      );

  /// What went.
  final ScratchReset done;

  @override
  String get detail =>
      '${done.tables} tables emptied'
      '${done.indexTables == 0 ? '' : ', ${done.indexTables} search index '
                '${done.indexTables == 1 ? 'table' : 'tables'} dropped'}. The '
      'next run starts from nothing.';
}

/// A reset that did not get through — the database is as it was, or partly
/// emptied.
final class ScratchResetFailedMessage extends Message with HasToastDetail {
  new(ScenarioList list, Object error)
    : detail = '$error',
      super(
        'Resetting the scratch database of the ${list.label} did not work',
        message: '$error',
        code: 'scratch-reset-failed',
      );

  @override
  final String detail;
}
