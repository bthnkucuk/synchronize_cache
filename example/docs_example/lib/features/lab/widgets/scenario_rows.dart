import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/lab/cubit/scenarios_cubit.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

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

/// How many passed, failed and are not run yet, whom the run under way is
/// made up as, and "Run all".
class _Summary extends StatelessWidget {
  const new({required this.state, required this.total});

  final ScenariosState state;
  final int total;

  @override
  Widget build(BuildContext context) {
    final runner = context.read<ScenariosCubit>();
    final data = AppTypography.of(context).data;
    final running = state.running;
    return Wrap(
      spacing: AppTokens.spaceMd,
      runSpacing: AppTokens.spaceSm,
      crossAxisAlignment: .center,
      children: [
        FilledButton.icon(
          onPressed: state.busy ? null : () => unawaited(runner.runAll()),
          icon: const Icon(LucideIcons.listChecks),
          label: const Text('Run all scenarios'),
        ),
        Text(
          'Summary: ${state.passed} passed, ${state.failed} failed, '
          '${total - state.outcomes.length} not run',
          style: data,
        ),
        if (running != null)
          Text(
            'Running $running as ${state.ranAs ?? 'a made-up user'}…',
            style: data,
          ),
      ],
    );
  }
}
