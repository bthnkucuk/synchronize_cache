import 'dart:async';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/scratch_reset.dart';

/// Runs [body] when nothing else holds the scratch database it is about, and
/// holds it until [body] is done.
typedef ScratchExclusive = Future<T> Function<T>(Future<T> Function() body);

/// The scratch databases of the scenario lists on a session's device — one
/// per list, `docs_example_scenarios_<list>` — opened the first time a list
/// asks for its own, and closed with the session.
///
/// The session keeps them, not the page, because two things use a list's
/// database: the page's runs, and the dialog that resets it
/// (`/app/lab/search/reset`), which can be opened by its URL. Both go
/// through [ScenarioScratchList.exclusive], so a reset waits for the
/// scenario under way instead of emptying the database under it.
final class ScenarioScratch {
  new(this._open);

  final AppDatabase Function(String name) _open;
  final Map<String, ScenarioScratchList> _lists = {};
  bool _closed = false;

  /// What the scratch databases are called: `docs_example_scenarios_search`
  /// for the search list.
  static const prefix = 'docs_example_scenarios';

  /// The scratch database of [list] — `sync`, `search`, `users`, `tables`.
  ScenarioScratchList of(String list) {
    if (_closed) throw StateError('The session is closed');
    return _lists.putIfAbsent(
      list,
      () => ScenarioScratchList._(list, _open('${prefix}_$list')),
    );
  }

  /// Closes every scratch database, each after what holds it now.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final list in _lists.values) {
      await list._close();
    }
    _lists.clear();
  }
}

/// One list's scratch database, and its turn: runs and resets one after the
/// other.
final class ScenarioScratchList {
  new _(this.name, this.db);

  /// The list: `search`.
  final String name;

  final AppDatabase db;

  Future<void> _last = Future.value();

  /// Runs [body] once whatever holds the database now is done.
  Future<T> exclusive<T>(Future<T> Function() body) {
    final turn = _last.then((_) => body());
    _last = turn.then<void>((_) {}, onError: (Object _) {});
    return turn;
  }

  /// Empties the database — every row, and every index table a run left —
  /// once the run under way, if any, is over ([resetScratchDatabase]).
  Future<ScratchReset> reset() => exclusive(() => resetScratchDatabase(db));

  Future<void> _close() async {
    await _last;
    await db.close();
  }
}
