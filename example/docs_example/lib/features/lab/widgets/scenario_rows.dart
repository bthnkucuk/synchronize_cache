import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/lab/cubit/scenarios_cubit.dart';
import 'package:docs_example/features/lab/views/scenario_reset_dialog_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// The rows of a scenario runner — DESIGN.md's "a summary line, a Run all
/// button, then `AppResultRow`s" — for a page's list to splice in: the
/// runner's [ScenariosCubit] is read from the context.
abstract final class ScenarioRows {
  static List<Widget> of(BuildContext context, ScenariosState state) {
    final runner = context.read<ScenariosCubit>();
    return [
      _Summary(state: state, total: runner.scenarios.length),
      for (final scenario in runner.scenarios)
        AppResultRow(
          key: ValueKey('scenario ${scenario.id}'),
          id: scenario.id,
          title: scenario.title,
          expectation: scenario.expectation,
          state: switch (state.outcomes[scenario.id]) {
            _ when state.running == scenario.id => AppResultState.running,
            null => AppResultState.notRun,
            final outcome when outcome.passed => AppResultState.pass,
            _ => AppResultState.fail,
          },
          details: state.outcomes[scenario.id]?.details,
          onRun: state.busy ? null : () => unawaited(runner.run(scenario)),
        ),
    ];
  }
}

/// How many passed, failed and are not run yet, "Run all", the way to
/// reset the list's scratch database (a dialog route: "Reset the scratch
/// database…", off while a scenario runs), and whom the run under way is
/// made up as — or the last one was.
///
/// A run is a transient state: "Run all" shows its own work in place
/// ([AppBusyButton]), and the line under the summary is always there,
/// saying "Running …" only for a run that lasts the design's delay
/// ([AppSettled]) — nothing comes and goes beside the button.
class _Summary extends StatelessWidget {
  const new({required this.state, required this.total});

  final ScenariosState state;
  final int total;

  static bool _busy(ScenariosState state) => state.busy;

  @override
  Widget build(BuildContext context) {
    final runner = context.read<ScenariosCubit>();
    final data = AppTypography.of(context).data;
    return Column(
      crossAxisAlignment: .start,
      children: [
        Wrap(
          spacing: AppTokens.spaceMd,
          runSpacing: AppTokens.spaceSm,
          crossAxisAlignment: .center,
          children: [
            AppBusyButton(
              onPressed: runner.runAll,
              blocked: state.busy,
              builder: (context, onPressed, busy) => FilledButton.icon(
                onPressed: onPressed,
                icon: AppButtonProgress(
                  busy: busy,
                  child: const Icon(LucideIcons.listChecks),
                ),
                label: const Text('Run all scenarios'),
              ),
            ),
            if (ScenarioList.named(runner.name) case final list?)
              OutlinedButton.icon(
                onPressed: state.busy
                    ? null
                    : () => unawaited(
                        DI.coordinator.push(
                          ScenarioResetDialogRoute(list: list),
                        ),
                      ),
                icon: const Icon(LucideIcons.eraser),
                label: const Text('Reset the scratch database…'),
              ),
            Text(
              'Summary: ${state.passed} passed, ${state.failed} failed, '
              '${total - state.outcomes.length} not run',
              style: data,
            ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceSm),
        AppSettled<ScenariosState>(
          value: state,
          isPending: _busy,
          builder: (context, shown) =>
              Text(switch ((shown.running, shown.ranAs)) {
                (final running?, final user) =>
                  'Running $running as ${user ?? 'a made-up user'}…',
                (null, final user?) => 'The last run was made up as $user.',
                (null, null) => 'Each run is a user made up for it.',
              }, style: data),
        ),
      ],
    );
  }
}
