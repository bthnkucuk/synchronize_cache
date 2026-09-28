import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/logs/data/log_file.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:docs_example/features/logs/model/logs_message.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// Where a copy of the log is saved: `saveLogFile` in the app, anything
/// that keeps what it is given in a test.
typedef LogFileSaver = Future<String> Function(
  String name,
  String content, {
  required String mimeType,
});

/// How a copy of the log is written.
enum LogsFormat {
  text('txt', 'text/plain'),
  json('json', 'application/json');

  const new(this.extension, this.mimeType);

  final String extension;
  final String mimeType;
}

/// A line of the log as the list shows it: the entry, and — when the log
/// is searched — where the search found it, marked.
@immutable
final class LogLine {
  const new(this.entry, {this.head, this.snippet = const []});

  final LogEntry entry;

  /// The head of the message, the words the search found marked; `null`
  /// when nothing is searched for.
  final List<SearchSegment>? head;

  /// A piece of the error or the stack trace around the first match, when
  /// the match is not in [head].
  final List<SearchSegment> snippet;

  @override
  bool operator ==(Object other) =>
      other is LogLine &&
      other.entry == entry &&
      listEquals(other.head, head) &&
      listEquals(other.snippet, snippet);

  @override
  int get hashCode => Object.hash(
    entry,
    head == null ? null : Object.hashAll(head!),
    Object.hashAll(snippet),
  );
}

/// What `/logs` shows.
@immutable
final class LogsState {
  const new({
    required this.query,
    this.lines = const [],
    this.total = 0,
    this.totalIsAtLeast = false,
    this.hasMore = false,
    this.paused = false,
    this.answered = false,
    this.tooShort = false,
    this.error,
  });

  /// What the URL asks for.
  final LogsQuery query;

  /// The lines, in [query]'s order.
  final List<LogLine> lines;

  /// How many lines match — at least that many when [totalIsAtLeast]: a
  /// search in a window of time that did not read to the window's start.
  final int total;
  final bool totalIsAtLeast;

  /// Whether a next page would show more.
  final bool hasMore;

  /// Whether the list stands still while the log goes on.
  final bool paused;

  /// Whether [lines] answer [query].
  final bool answered;

  /// Whether the search is too short to run: every word of it is shorter
  /// than three letters.
  final bool tooShort;

  final Object? error;

  LogsState copyWith({LogsQuery? query, bool? paused, bool? answered}) =>
      LogsState(
        query: query ?? this.query,
        lines: lines,
        total: total,
        totalIsAtLeast: totalIsAtLeast,
        hasMore: hasMore,
        paused: paused ?? this.paused,
        answered: answered ?? this.answered,
        tooShort: tooShort,
        error: error,
      );

  @override
  bool operator ==(Object other) =>
      other is LogsState &&
      other.query == query &&
      listEquals(other.lines, lines) &&
      other.total == total &&
      other.totalIsAtLeast == totalIsAtLeast &&
      other.hasMore == hasMore &&
      other.paused == paused &&
      other.answered == answered &&
      other.tooShort == tooShort &&
      other.error == error;

  @override
  int get hashCode => Object.hash(
    query,
    Object.hashAll(lines),
    total,
    totalIsAtLeast,
    hasMore,
    paused,
    answered,
    tooShort,
    error,
  );
}

/// The log on screen: the lines the URL asks for, live.
///
/// The route's query parameters are the one source of what is shown
/// ([LogsQuery]); the cubit follows them and never writes them. Without a
/// search the lines come from the table — the levels, the types and the
/// time as SQL, the newest first, [LogsQuery.limit] of them. With a search
/// they come from the device's search engine: the words through its FTS5
/// index, the levels and the types as its scopes (`#tags` in the search
/// name them too, through `parseScopeTags`), the time on the hits, which
/// come newest first. Either way the answer follows the log as it is
/// written — drift's `watch`, the engine's `watch` — until [pause]; a
/// window of time that slides with the clock is read again every [tick].
final class LogsCubit extends CubitSignal<LogsState> {
  new({
    required ValueListenable<Map<String, String>> queries,
    required this._store,
    this.debounce = const Duration(milliseconds: 150),
    this.tick = const Duration(seconds: 15),
    LogFileSaver? save,
    DateTime Function()? clock,
  }) : _queries = queries,
       _save = save ?? defaultSaver,
       _now = clock ?? DateTime.now,
       super(
         initialState: LogsState(query: LogsQuery.fromQueries(queries.value)),
         options: const SignalOptions(name: 'LogsCubit'),
       ) {
    queries.addListener(_urlChanged);
    _follow();
  }

  /// How long typing has to pause before a search runs.
  final Duration debounce;

  /// How often a window of time that slides with the clock is read again.
  final Duration tick;

  final ValueListenable<Map<String, String>> _queries;
  final LogStore _store;
  final LogFileSaver _save;

  /// Where [export] saves when no `save` is given: [saveLogFile] — a
  /// download in a browser, a file elsewhere — or what a test keeps.
  @visibleForTesting
  static LogFileSaver defaultSaver = saveLogFile;
  final DateTime Function() _now;

  StreamSubscription<LogsState>? _answers;
  Timer? _pending;
  Timer? _ticker;
  bool _paused = false;

  LogsQuery get _query => LogsQuery.fromQueries(_queries.value);

  SearchEngine<DeviceDatabase> get _engine => _store.search.engine;

  void _urlChanged() {
    if (isClosed) return;
    _pending?.cancel();
    if (_query.text != value.query.text) {
      _pending = Timer(debounce, _follow);
    } else {
      _follow();
    }
  }

  /// Answers what the URL asks for, from now on.
  void _follow() {
    if (isClosed) return;
    final query = _query;
    unawaited(_answers?.cancel());
    _answers = null;
    _ticker?.cancel();
    emit(value.copyWith(query: query, answered: false, paused: _paused));
    if (_paused) return;
    _answers = _answer(query).listen(_answered, onError: _failed);
    if (query.since.window != null) {
      _ticker = Timer.periodic(tick, (_) => _follow());
    }
  }

  void _answered(LogsState answer) {
    if (isClosed || _paused || answer.query != _query) return;
    emit(answer);
  }

  void _failed(Object error, StackTrace stackTrace) {
    if (isClosed) return;
    emit(LogsState(query: value.query, answered: true, error: error));
    emitError(error, stackTrace);
  }

  /// Stops following the log: the list stands as it is, and the log goes
  /// on being written.
  void pause() {
    if (_paused || isClosed) return;
    _paused = true;
    _pending?.cancel();
    unawaited(_answers?.cancel());
    _answers = null;
    _ticker?.cancel();
    emit(value.copyWith(paused: true));
  }

  /// Follows the log again, from what it is now.
  void resume() {
    if (!_paused || isClosed) return;
    _paused = false;
    _follow();
  }

  /// What [query] asks of the log — the table, or the search engine.
  Stream<LogsState> _answer(LogsQuery query) async* {
    if (query.text.trim().isEmpty) {
      yield* _fromTable(query, _filterOf(query));
      return;
    }
    final search = await _resolve(query);
    if (search == null) {
      yield LogsState(query: query, answered: true);
      return;
    }
    if (search.text.trim().isEmpty) {
      yield* _fromTable(query, search.filter);
      return;
    }
    yield* _engine
        .watch(search.toSearchQuery(limit: query.limit))
        .asyncMap((results) => _fromResults(query, search, results));
  }

  LogFilter _filterOf(
    LogsQuery query, {
    Set<String>? levels,
    Set<String>? types,
  }) => LogFilter(
    levels: levels ?? query.levels,
    types: types ?? query.types,
    from: query.since.from(now: _now(), sessionStart: _store.sessionStart),
  );

  /// The newest lines of [filter], with how many there are.
  Stream<LogsState> _fromTable(LogsQuery query, LogFilter filter) =>
      _store.watchLatest(filter, limit: query.limit).asyncMap((rows) async {
        final total = rows.length < query.limit
            ? rows.length
            : await _store.count(filter);
        return LogsState(
          query: query,
          lines: _ordered(query, [for (final row in rows) LogLine(row)]),
          total: total,
          hasMore: total > rows.length,
          answered: true,
        );
      });

  /// A search's hits as lines: the rows behind them, until the first one
  /// older than the window — the hits come newest first.
  Future<LogsState> _fromResults(
    LogsQuery query,
    _LogSearch search,
    SearchResults results,
  ) async {
    if (results.tooShort) {
      return LogsState(query: query, answered: true, tooShort: true);
    }
    final rows = await _engine.rowsOf<LogEntry>(results.hits);
    final from = search.filter.from;
    final lines = <LogLine>[];
    var pastTheWindow = false;
    for (final hit in results.hits) {
      final row = rows[hit];
      if (row == null) continue;
      if (from != null && row.time.isBefore(from)) {
        pastTheWindow = true;
        break;
      }
      final inHead = hit.description.any((segment) => segment.isMatch);
      lines.add(
        LogLine(
          row,
          head: hit.description,
          snippet: inHead ? const [] : hit.snippet,
        ),
      );
    }
    final more = results.total > results.hits.length;
    final exact = from == null || pastTheWindow || !more;
    return LogsState(
      query: query,
      lines: _ordered(query, lines),
      total: from == null ? results.total : lines.length,
      totalIsAtLeast: !exact,
      hasMore: from == null ? more : !pastTheWindow && more,
      answered: true,
    );
  }

  /// What the search of [query] is: its words, and the levels and the
  /// types — the chips' and the `#tags`' — as the index's scopes. `null`
  /// when they name no scope the index has: nothing can match.
  Future<_LogSearch?> _resolve(LogsQuery query) async {
    await _store.search.started;
    final known = await _engine.scopesOf(LogStore.kind);
    final parts = [for (final scope in known) scopeParts(scope)];
    final byLevel = parseScopeTags(query.text, {
      for (final (level, _) in parts) level,
    });
    final byType = parseScopeTags(byLevel.text, {
      for (final (_, type) in parts) type,
    });
    final filter = _filterOf(
      query,
      levels: {...query.levels, ...byLevel.scopes},
      types: {...query.types, ...byType.scopes},
    );
    Set<String>? scopes;
    if (filter.levels.isNotEmpty || filter.types.isNotEmpty) {
      scopes = {
        for (final scope in known)
          if (_accepts(filter, scope)) scope,
      };
      if (scopes.isEmpty) return null;
    }
    return _LogSearch(text: byType.text, filter: filter, scopes: scopes);
  }

  static bool _accepts(LogFilter filter, String scope) {
    final (level, type) = scopeParts(scope);
    return (filter.levels.isEmpty || filter.levels.contains(level)) &&
        (filter.types.isEmpty || filter.types.contains(type));
  }

  static List<LogLine> _ordered(LogsQuery query, List<LogLine> newestFirst) =>
      query.order == LogsOrder.oldest
      ? newestFirst.reversed.toList()
      : newestFirst;

  /// Every line the URL asks for — not a page: what copying and saving
  /// take, in the order the list shows them.
  Future<List<LogEntry>> everything() async {
    final query = _query;
    List<LogEntry> inOrder(List<LogEntry> newestFirst) =>
        query.order == LogsOrder.oldest
        ? newestFirst.reversed.toList()
        : newestFirst;
    if (query.text.trim().isEmpty) {
      return inOrder(await _store.latest(_filterOf(query)));
    }
    final search = await _resolve(query);
    if (search == null) return const [];
    if (search.text.trim().isEmpty) {
      return inOrder(await _store.latest(search.filter));
    }
    final results = await _engine.search(
      search.toSearchQuery(limit: _store.keep),
    );
    final state = await _fromResults(query, search, results);
    return [for (final line in state.lines) line.entry];
  }

  /// Copies every line the URL asks for to the clipboard, as text.
  Future<void> copyAll() async {
    try {
      final entries = await everything();
      await Clipboard.setData(ClipboardData(text: logsAsText(entries)));
      LogsCopiedMessage(entries.length).send();
    } on Object catch (error, stackTrace) {
      LogsFailedMessage('copy the log', error).send();
      if (!isClosed) emitError(error, stackTrace);
    }
  }

  /// Saves every line the URL asks for as a file in [format] — a download
  /// in a browser — and says where it went.
  Future<void> export(LogsFormat format) async {
    try {
      final entries = await everything();
      final content = switch (format) {
        LogsFormat.text => logsAsText(entries),
        LogsFormat.json => logsAsJson(entries),
      };
      final name = 'docs_example-log-${_stamp(_now())}.${format.extension}';
      final where = await _save(name, content, mimeType: format.mimeType);
      LogsSavedMessage(entries.length, file: name, where: where).send();
    } on Object catch (error, stackTrace) {
      LogsFailedMessage('save the log', error).send();
      if (!isClosed) emitError(error, stackTrace);
    }
  }

  static String _stamp(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}${two(time.month)}${two(time.day)}-'
        '${two(time.hour)}${two(time.minute)}${two(time.second)}';
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _queries.removeListener(_urlChanged);
    _pending?.cancel();
    _ticker?.cancel();
    await _answers?.cancel();
    await super.close();
  }
}

/// A search of the log, resolved: the words, the filter, and the scopes
/// the filter's levels and types are in the index.
final class _LogSearch {
  const new({required this.text, required this.filter, this.scopes});

  final String text;
  final LogFilter filter;
  final Set<String>? scopes;

  SearchQuery toSearchQuery({required int limit}) => SearchQuery(
    text: text,
    kinds: const {LogStore.kind},
    scopes: scopes,
    sort: SearchSort.recency,
    limit: limit,
  );
}
