import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:flutter/foundation.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// Where a list of scenarios stands: the outcome of each one run so far,
/// the one running now, and the user the last run was made up as.
@immutable
final class ScenariosState {
  const new({this.outcomes = const {}, this.running, this.ranAs});

  /// Outcomes by scenario id.
  final Map<String, ScenarioOutcome> outcomes;

  /// The id of the scenario running now.
  final String? running;

  /// The made-up user the run under way — or the last one — ran as.
  final String? ranAs;

  /// Whether a scenario is running.
  bool get busy => running != null;

  int get passed => outcomes.values.where((outcome) => outcome.passed).length;

  int get failed => outcomes.length - passed;

  @override
  bool operator ==(Object other) =>
      other is ScenariosState &&
      mapEquals(other.outcomes, outcomes) &&
      other.running == running &&
      other.ranAs == ranAs;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in outcomes.entries)
        Object.hash(key, identityHashCode(value)),
    ]),
    running,
    ranAs,
  );
}

/// Runs a list of behaviour checks against the demo's backend — one at a
/// time — and keeps the evidence of each: todo_advanced's
/// `ScenariosScreen` state, as a cubit.
///
/// Scenarios use a scratch database of their own, and every run is a user
/// of its own ([ScenarioRunner]): the signed-in user's todos are never
/// touched — not on this device, and not on the server, from where a pull
/// would bring whatever a scenario wrote into the demo. The scratch
/// database is opened with the cubit and closed with it, after the run
/// under way.
final class ScenariosCubit extends CubitSignal<ScenariosState> {
  new({required this.scenarios, required this._runner, required this._db})
    : super(
        initialState: const ScenariosState(),
        options: const SignalOptions(name: 'ScenariosCubit'),
      );

  /// The runner for [scenarios] against [session]'s backend, on the
  /// scratch database [scratch] — `docs_example_scenarios_<scratch>` —
  /// opened the way [session]'s are: the platform's, or a test's in memory.
  /// One per list, so two runner pages open at once never share a file.
  /// [wipe] empties it before every run.
  factory of(
    Session session, {
    required String scratch,
    required List<Scenario> scenarios,
    required Future<void> Function(AppDatabase db) wipe,
  }) {
    final environment = session.environment;
    final db = environment.openDatabase('${scratchDatabase}_$scratch');
    return ScenariosCubit(
      scenarios: scenarios,
      runner: ScenarioRunner(
        db: db,
        backendUrl: environment.backendUrl.toString(),
        wipe: wipe,
        client: environment.client,
      ),
      db: db,
    );
  }

  /// What the scratch databases the scenarios run on are called.
  static const scratchDatabase = 'docs_example_scenarios';

  final List<Scenario> scenarios;
  final ScenarioRunner _runner;
  final AppDatabase _db;

  /// The run under way, for [close] to wait for.
  Future<void>? _current;

  /// Runs [scenario] as a user nobody has used before. Nothing while
  /// another one runs.
  Future<void> run(Scenario scenario) {
    if (isClosed || value.busy) return Future.value();
    return _current = _run(scenario).whenComplete(() => _current = null);
  }

  Future<void> _run(Scenario scenario) async {
    emit(
      ScenariosState(
        outcomes: {...value.outcomes}..remove(scenario.id),
        running: scenario.id,
        ranAs: value.ranAs,
      ),
    );
    // Whom it runs as is decided inside the run; say it once it is known.
    final outcome = _runner.run(scenario);
    await Future<void>.delayed(Duration.zero);
    if (!isClosed && _runner.user != value.ranAs) {
      emit(
        ScenariosState(
          outcomes: value.outcomes,
          running: value.running,
          ranAs: _runner.user,
        ),
      );
    }
    final result = await outcome;
    if (isClosed) return;
    emit(
      ScenariosState(
        outcomes: {...value.outcomes, scenario.id: result},
        ranAs: _runner.user,
      ),
    );
  }

  /// Runs every scenario, one after the other.
  Future<void> runAll() async {
    for (final scenario in scenarios) {
      if (isClosed) return;
      await run(scenario);
    }
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    await super.close();
    await _current;
    _runner.close();
    await _db.close();
  }
}
