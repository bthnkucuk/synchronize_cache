import 'package:flutter/foundation.dart';

import 'app_search.dart';
import 'search_lab_data.dart';

/// Runs the Search lab's generator, and is the only thing that does.
///
/// The Search tab offers the sizes in a bar above the results and the Search
/// lab offers them with their explanation; both drive this one object, so a
/// run started on either is the same run, with the same progress and the same
/// report. It lives as long as the app, so leaving the screen does not stop a
/// hundred thousand rows halfway.
final class SearchLabRunner extends ChangeNotifier {
  SearchLabRunner({required this._data, required this._search});

  /// The generator, which is the only thing that writes the lab's rows.
  final SearchLabData _data;

  /// The engine, asked to finish indexing so the report can say how long
  /// that took.
  final AppSearch _search;

  bool _running = false;
  bool _stopping = false;

  /// The run that is going on, for [close] to wait for.
  Future<void>? _current;
  bool _indexWhileWriting = false;
  int _written = 0;
  int _target = 0;
  String? _report;
  Map<String, int> _totals = const {};

  /// Whether the engine indexes while the rows go in, or waits until they
  /// are all there.
  ///
  /// Both are real ways to do a bulk import, and they feel different: with
  /// indexing on, every batch of rows sets off a pass and the search box
  /// keeps up as the rows arrive; with it off, `withoutIndexing` holds the
  /// engine back and the whole lot is indexed once at the end, which is
  /// faster and leaves the index empty until it finishes.
  bool get indexWhileWriting => _indexWhileWriting;

  set indexWhileWriting(bool value) {
    if (_running || _indexWhileWriting == value) return;
    _indexWhileWriting = value;
    notifyListeners();
  }

  /// Whether a run is going on right now.
  bool get isRunning => _running;

  /// Whether [stop] was pressed and the run is finishing its batch.
  bool get isStopping => _stopping;

  /// Items written so far by the run that is going on.
  int get written => _written;

  /// Items the run is writing in all, `0` when nothing is running.
  int get target => _target;

  /// How far the run is, between 0 and 1, or null when nothing is running.
  double? get progress => _running && _target > 0 ? _written / _target : null;

  /// What the last run reported, in words.
  String? get report => _report;

  /// How many lab rows exist per kind, as of the last run.
  Map<String, int> get totals => _totals;

  /// Reads the totals without changing anything — for a screen that has just
  /// been opened.
  Future<void> refresh() async {
    _totals = await _data.countsByKind();
    notifyListeners();
  }

  /// Writes [count] items and then indexes them.
  ///
  /// The two halves are timed apart on purpose: the insert is what the app
  /// pays for, the indexing is what the engine pays for, and the engine would
  /// have done it on its own a debounce later. `indexNow()` only means "and
  /// tell me when you are finished".
  Future<void> generate(int count) => _run(target: count, () async {
    Future<LabInsertReport> write() => _data.generate(
      count: count,
      onProgress: (items) {
        _written = items;
        notifyListeners();
      },
      isCancelled: () => _stopping,
    );

    // With indexing paused the triggers still queue every row — nothing is
    // lost, it is only indexed later, in one pass instead of a few hundred.
    final inserted = _indexWhileWriting
        ? await write()
        : await _search.withoutIndexing(write);
    final indexing = Stopwatch()..start();
    final stats = await _search.indexNow();

    return '${inserted.cancelled ? 'Stopped after' : 'Wrote'} '
        '${inserted.items} items (${inserted.rows} rows) in '
        '${_ms(inserted.elapsed)}, ${inserted.rowsPerSecond.round()} rows/s, '
        '${_indexWhileWriting ? 'indexing as they went' : 'with indexing paused'}. '
        'Indexing finished ${stats.indexed} documents in '
        '${_ms(indexing.elapsed)}, '
        '${_perSecond(stats.indexed, indexing.elapsed)} documents/s. '
        '${inserted.markers} of the new items contain "$markerWord".';
  });

  /// Deletes every generated row and lets the engine notice.
  Future<void> wipe() => _run(() async {
    final deleted = await _data.wipe();
    final stats = await _search.indexNow();
    return 'Lab rows deleted in ${_ms(deleted)}; the DELETE triggers queued '
        'their documents and the engine removed ${stats.removed} of them.';
  });

  /// Throws the documents away and builds them again from the rows, beside
  /// the live index.
  Future<void> rebuild() => _run(() async {
    final stats = await _search.rebuild();
    return 'Every document built again beside the live one and swapped in: '
        '${stats.indexed} written, ${stats.failed} failed. Searching kept '
        'answering the whole time.';
  });

  /// Merges each kind's index into one b-tree.
  Future<void> optimize() => _run(() async {
    final watch = Stopwatch()..start();
    await _search.optimize();
    return 'Index merged in ${_ms(watch.elapsed)}. Searches are as fast as '
        'they get until the next write.';
  });

  /// Asks SQLite whether the index tables are sound.
  Future<void> verify() => _run(() async {
    final damaged = await _search.verify();
    return damaged.isEmpty
        ? 'Every kind checked out sound.'
        : 'Damaged and rebuilt: ${damaged.join(', ')}.';
  });

  /// Asks the run to stop after the batch it is writing.
  void stop() {
    if (!_running || _stopping) return;
    _stopping = true;
    notifyListeners();
  }

  /// Stops the run that is going on after its batch and waits until it has
  /// — what a switch of user does before the database closes.
  Future<void> close() async {
    stop();
    await _current;
  }

  /// [target] is how many items the run will write, so the progress is
  /// already 0 of that many at the first notification rather than unknown.
  Future<void> _run(Future<String> Function() action, {int target = 0}) {
    if (_running) return Future.value();
    return _current = _runNow(
      action,
      target: target,
    ).whenComplete(() => _current = null);
  }

  Future<void> _runNow(
    Future<String> Function() action, {
    required int target,
  }) async {
    _running = true;
    _stopping = false;
    _written = 0;
    _target = target;
    _report = null;
    notifyListeners();

    String report;
    try {
      report = await action();
    } on Object catch (error) {
      report = 'That did not work: $error';
    }

    _totals = await _data.countsByKind();
    _running = false;
    _stopping = false;
    _target = 0;
    _report = report;
    notifyListeners();
  }

  static String _ms(Duration duration) =>
      '${(duration.inMicroseconds / 1000).round()} ms';

  static String _perSecond(int count, Duration duration) =>
      duration.inMicroseconds == 0
      ? '—'
      : (count * 1e6 / duration.inMicroseconds).round().toString();
}
