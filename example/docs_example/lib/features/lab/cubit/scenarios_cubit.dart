import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario_scratch.dart';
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
/// time — and keeps the evidence of each: the earlier demo's
/// `ScenariosScreen` state, as a cubit.
///
/// Every outcome is also written to the log ([log]) — `[scenario] P3 FAIL
/// in 131 ms — …` — and a run of the whole list ends with a summary line:
/// the logs page keeps them, and a browser's console shows them, so a
/// result can be read without the screen. `?run=` in the page's URL
/// ([queries]) starts a run the same way a click does.
///
/// Scenarios use a scratch database of their own, and every run is a user
/// of its own ([ScenarioRunner]): the signed-in user's todos are never
/// touched — not on this device, and not on the server, from where a pull
/// would bring whatever a scenario wrote into the demo. The scratch
/// database is the session's ([ScenarioScratch]), which the dialog that
/// resets it uses too: a run takes it through [_exclusive], so a reset
/// waits for the scenario under way. A cubit given its own [_db] — a
/// test's — closes it, after the run under way.
final class ScenariosCubit extends CubitSignal<ScenariosState> {
  new({
    required this.scenarios,
    required this._runner,
    this._db,
    this.name = 'scenarios',
    this._queries,
    this._onRunTaken,
    this._exclusive,
    void Function(String line)? log,
  }) : _log = log ?? _keepQuiet,
       super(
         initialState: const ScenariosState(),
         options: const SignalOptions(name: 'ScenariosCubit'),
       ) {
    _queries?.addListener(_queryChanged);
    if (_queries?.value['run'] != null) _queryChanged();
  }

  static void _keepQuiet(String line) {}

  /// The runner for [scenarios] against [session]'s backend, on the
  /// session's scratch database [scratch] — `docs_example_scenarios_<scratch>`
  /// ([ScenarioScratch]), opened the way [session]'s are: the platform's, or
  /// a test's in memory. One per list, so two runner pages open at once
  /// never share a file. [wipe] empties it before every run. [queries] is
  /// the page's URL, for `?run=`; [onRunTaken] takes `run` out of it once
  /// the run has started; [log] takes the outcomes.
  factory of(
    Session session, {
    required String scratch,
    required List<Scenario> scenarios,
    required Future<void> Function(AppDatabase db) wipe,
    ValueListenable<Map<String, String>>? queries,
    void Function()? onRunTaken,
    void Function(String line)? log,
  }) {
    final environment = session.environment;
    final list = session.scratch.of(scratch);
    return ScenariosCubit(
      scenarios: scenarios,
      runner: ScenarioRunner(
        db: list.db,
        backendUrl: environment.backendUrl.toString(),
        wipe: wipe,
        client: environment.client,
      ),
      name: scratch,
      queries: queries,
      onRunTaken: onRunTaken,
      exclusive: list.exclusive,
      log: log,
    );
  }

  final List<Scenario> scenarios;
  final ScenarioRunner _runner;

  /// The scratch database, when the cubit was given one of its own to close.
  final AppDatabase? _db;

  /// How a run takes the scratch database; `null`: it just runs.
  final ScratchExclusive? _exclusive;

  /// What the list is called in the log: its scratch database's suffix —
  /// `sync`, `search`, `users`.
  final String name;

  final ValueListenable<Map<String, String>>? _queries;
  final void Function()? _onRunTaken;
  final void Function(String line) _log;

  /// The run under way, for [close] to wait for.
  Future<void>? _current;

  /// Runs [scenario] as a user nobody has used before — after the one
  /// running now, when there is one.
  Future<void> run(Scenario scenario) {
    if (isClosed) return Future.value();
    final current = _current;
    if (current != null) return current.then((_) => run(scenario));
    return _current = _run(scenario).whenComplete(() => _current = null);
  }

  /// Runs what `?run=` names: `all`, or ids with commas between them, in
  /// the list's order. An id the list has not is said in the log.
  Future<void> runNamed(String what) async {
    if (what == 'all') return runAll();
    final ids = {
      for (final id in what.split(','))
        if (id.trim().isNotEmpty) id.trim(),
    };
    final known = {for (final scenario in scenarios) scenario.id};
    for (final id in ids.difference(known)) {
      _log('[scenarios] $name: no scenario "$id"');
    }
    for (final scenario in scenarios) {
      if (isClosed) return;
      if (ids.contains(scenario.id)) await run(scenario);
    }
  }

  /// `?run=` arrived — with the page, or while it is open. The run starts
  /// once the frame under way is over, and the URL drops it.
  void _queryChanged() {
    final what = _queries?.value['run'];
    if (what == null || isClosed) return;
    scheduleMicrotask(() {
      if (isClosed) return;
      _onRunTaken?.call();
      unawaited(runNamed(what));
    });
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
    final exclusive = _exclusive;
    final outcome = exclusive == null
        ? _runner.run(scenario)
        : exclusive(() => _runner.run(scenario));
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
    final watch = Stopwatch()..start();
    final result = await outcome;
    watch.stop();
    _log(
      '[scenario] ${scenario.id} ${result.passed ? 'PASS' : 'FAIL'} in '
      '${watch.elapsedMilliseconds} ms — ${result.details}',
    );
    if (isClosed) return;
    emit(
      ScenariosState(
        outcomes: {...value.outcomes, scenario.id: result},
        ranAs: _runner.user,
      ),
    );
  }

  /// Runs every scenario, one after the other, and sums it up in the log.
  Future<void> runAll() async {
    for (final scenario in scenarios) {
      if (isClosed) return;
      await run(scenario);
    }
    final failed = [
      for (final scenario in scenarios)
        if (value.outcomes[scenario.id]?.passed == false) scenario.id,
    ];
    _log(
      '[scenarios] $name: ${value.passed} passed, ${failed.length} failed '
      'of ${scenarios.length}'
      '${failed.isEmpty ? '' : ' — failed: ${failed.join(', ')}'}',
    );
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _queries?.removeListener(_queryChanged);
    await super.close();
    await _current;
    _runner.close();
    await _db?.close();
  }
}
