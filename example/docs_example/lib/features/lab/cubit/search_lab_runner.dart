import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/design/design.dart' show nounOf;
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:flutter/foundation.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What a run of the Search lab does — the button that started it shows
/// its progress.
enum SearchLabTask { generate, wipe, rebuild, optimize, verify }

/// Where the Search lab's generator is: running or not, how far, and what
/// the last run did.
@immutable
final class SearchLabRun {
  const new({
    this.running = false,
    this.task,
    this.stopping = false,
    this.written = 0,
    this.target = 0,
    this.report,
    this.totals = const {},
    this.indexWhileWriting = false,
  });

  /// Whether a run is going on right now.
  final bool running;

  /// What the run going on does; `null` while none is.
  final SearchLabTask? task;

  /// Whether a run of [task] is going on — of [target] items, for a
  /// generator run.
  bool runs(SearchLabTask task, {int? target}) =>
      running && this.task == task && (target == null || this.target == target);

  /// Whether Stop was pressed and the run is finishing its batch.
  final bool stopping;

  /// Items written so far by the run that is going on.
  final int written;

  /// Items the run is writing in all, `0` when nothing is running.
  final int target;

  /// What the last run reported, in words.
  final String? report;

  /// How many lab rows exist per kind, as of the last run.
  final Map<String, int> totals;

  /// Whether the engine indexes while the rows go in, or waits until they
  /// are all there.
  ///
  /// Both are real ways to do a bulk import, and they feel different: with
  /// indexing on, every batch sets off a pass and the search box keeps up
  /// as the rows arrive; with it off, `withoutIndexing` holds the engine
  /// back and the whole lot is indexed once at the end, which is faster and
  /// leaves the index empty until it finishes.
  final bool indexWhileWriting;

  /// How far the run is, between 0 and 1, or null when nothing is running.
  double? get progress => running && target > 0 ? written / target : null;

  SearchLabRun copyWith({
    bool? running,
    SearchLabTask? task,
    bool dropTask = false,
    bool? stopping,
    int? written,
    int? target,
    String? report,
    bool dropReport = false,
    Map<String, int>? totals,
    bool? indexWhileWriting,
  }) => SearchLabRun(
    running: running ?? this.running,
    task: dropTask ? null : task ?? this.task,
    stopping: stopping ?? this.stopping,
    written: written ?? this.written,
    target: target ?? this.target,
    report: dropReport ? null : report ?? this.report,
    totals: totals ?? this.totals,
    indexWhileWriting: indexWhileWriting ?? this.indexWhileWriting,
  );

  @override
  bool operator ==(Object other) =>
      other is SearchLabRun &&
      other.running == running &&
      other.task == task &&
      other.stopping == stopping &&
      other.written == written &&
      other.target == target &&
      other.report == report &&
      mapEquals(other.totals, totals) &&
      other.indexWhileWriting == indexWhileWriting;

  @override
  int get hashCode => Object.hash(
    running,
    task,
    stopping,
    written,
    target,
    report,
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in totals.entries) '$key=$value',
    ]),
    indexWhileWriting,
  );
}

/// Runs the Search lab's generator, and is the only thing that does —
/// the earlier demo's `SearchLabRunner`, as a cubit.
///
/// The search tab offers the sizes in a bar above the results and the
/// Search lab offers them with their explanation; both drive this one
/// runner, so a run started on either is the same run, with the same
/// progress and the same report. It belongs to the session, so leaving the
/// page does not stop a hundred thousand rows halfway; a switch of user
/// stops it after its batch ([close]) before the database closes.
final class SearchLabRunner extends CubitSignal<SearchLabRun> {
  new({required this._data, required this._search})
    : super(
        initialState: const SearchLabRun(),
        options: const SignalOptions(name: 'SearchLabRunner'),
      );

  /// The generator, which is the only thing that writes the lab's rows.
  final SearchLabData _data;

  /// The engine, asked to finish indexing so the report can say how long
  /// that took.
  final AppSearch _search;

  /// The run that is going on, for [close] to wait for.
  Future<void>? _current;

  /// Reads the totals without changing anything — for a page that has just
  /// been opened.
  Future<void> refresh() async {
    final totals = await _data.countsByKind();
    if (!isClosed) emit(value.copyWith(totals: totals));
  }

  /// See [SearchLabRun.indexWhileWriting]; not while a run is going on.
  void setIndexWhileWriting({required bool enabled}) {
    if (isClosed || value.running) return;
    emit(value.copyWith(indexWhileWriting: enabled));
  }

  /// Writes [count] items and then indexes them.
  ///
  /// The two halves are timed apart on purpose: the insert is what the app
  /// pays for, the indexing is what the engine pays for, and the engine
  /// would have done it on its own a debounce later. `indexNow()` only
  /// means "and tell me when you are finished".
  Future<void> generate(
    int count,
  ) => _run(SearchLabTask.generate, target: count, () async {
    final indexWhileWriting = value.indexWhileWriting;
    Future<LabInsertReport> write() => _data.generate(
      count: count,
      onProgress: (items) {
        if (!isClosed) emit(value.copyWith(written: items));
      },
      isCancelled: () => isClosed || value.stopping,
    );

    // With indexing paused the triggers still queue every row — nothing is
    // lost, it is only indexed later, in one pass instead of a few hundred.
    final inserted = indexWhileWriting
        ? await write()
        : await _search.withoutIndexing(write);
    final indexing = Stopwatch()..start();
    final stats = await _search.indexNow();

    return '${inserted.cancelled ? 'Stopped after' : 'Wrote'} '
        '${inserted.items} ${nounOf(inserted.items, 'item')} '
        '(${inserted.rows} ${nounOf(inserted.rows, 'row')}) in '
        '${_ms(inserted.elapsed)}, ${inserted.rowsPerSecond.round()} rows/s, '
        '${indexWhileWriting ? 'indexing as they went' : 'with indexing paused'}. '
        'Indexing finished ${stats.indexed} '
        '${nounOf(stats.indexed, 'document')} in '
        '${_ms(indexing.elapsed)}, '
        '${_perSecond(stats.indexed, indexing.elapsed)} documents/s. '
        '${inserted.markers} of the new items contain "$markerWord".';
  });

  /// Deletes every generated row and lets the engine notice.
  Future<void> wipe() => _run(SearchLabTask.wipe, () async {
    final deleted = await _data.wipe();
    final stats = await _search.indexNow();
    return 'Lab rows deleted in ${_ms(deleted)}; the DELETE triggers queued '
        'their documents and the engine removed ${stats.removed} of them.';
  });

  /// Throws the documents away and builds them again from the rows, beside
  /// the live index.
  Future<void> rebuild() => _run(SearchLabTask.rebuild, () async {
    final stats = await _search.rebuild();
    return 'Every document built again beside the live one and swapped in: '
        '${stats.indexed} written, ${stats.failed} failed. Searching kept '
        'answering the whole time.';
  });

  /// Merges each kind's index into one b-tree.
  Future<void> optimize() => _run(SearchLabTask.optimize, () async {
    final watch = Stopwatch()..start();
    await _search.optimize();
    return 'Index merged in ${_ms(watch.elapsed)}. Searches are as fast as '
        'they get until the next write.';
  });

  /// Asks SQLite whether the index tables are sound.
  Future<void> verify() => _run(SearchLabTask.verify, () async {
    final damaged = await _search.verify();
    return damaged.isEmpty
        ? 'Every kind checked out sound.'
        : 'Damaged and rebuilt: ${damaged.join(', ')}.';
  });

  /// Asks the run to stop after the batch it is writing.
  void stop() {
    if (isClosed || !value.running || value.stopping) return;
    emit(value.copyWith(stopping: true));
  }

  /// [target] is how many items the run will write, so the progress is
  /// already 0 of that many at the first report rather than unknown.
  Future<void> _run(
    SearchLabTask task,
    Future<String> Function() action, {
    int target = 0,
  }) {
    if (isClosed || value.running) return Future.value();
    return _current = _runNow(
      task,
      action,
      target: target,
    ).whenComplete(() => _current = null);
  }

  Future<void> _runNow(
    SearchLabTask task,
    Future<String> Function() action, {
    required int target,
  }) async {
    emit(
      value.copyWith(
        running: true,
        task: task,
        stopping: false,
        written: 0,
        target: target,
        dropReport: true,
      ),
    );

    String report;
    try {
      report = await action();
    } on Object catch (error) {
      report = 'That did not work: $error';
    }

    if (isClosed) return;
    Map<String, int>? totals;
    try {
      totals = await _data.countsByKind();
    } on Object {
      totals = null;
    }
    if (isClosed) return;
    emit(
      value.copyWith(
        running: false,
        dropTask: true,
        stopping: false,
        target: 0,
        report: report,
        totals: totals,
      ),
    );
  }

  /// Stops the run that is going on after its batch and waits until it has
  /// — what a switch of user does before the database closes.
  @override
  Future<void> close() async {
    if (isClosed) return;
    stop();
    await _current;
    await super.close();
  }

  static String _ms(Duration duration) =>
      '${(duration.inMicroseconds / 1000).round()} ms';

  static String _perSecond(int count, Duration duration) =>
      duration.inMicroseconds == 0
      ? '—'
      : (count * 1e6 / duration.inMicroseconds).round().toString();
}
