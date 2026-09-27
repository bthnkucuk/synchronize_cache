import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:rxdart/rxdart.dart';
import 'package:search_engine/src/internal/engine_services.dart';
import 'package:search_engine/src/internal/engine_state.dart';
import 'package:search_engine/src/internal/fts_query.dart';
import 'package:search_engine/src/models/index_state.dart';
import 'package:search_engine/src/models/search_query.dart';
import 'package:search_engine/src/models/search_results.dart';

/// What an engine answers: searches for the signed-in user — once, as a
/// stream, or as the user types — the rows behind their hits, and how far
/// the index is.
@internal
final class EngineQueries {
  const EngineQueries({required this._state, required this._services});

  final EngineState _state;
  final SearchServices _services;

  /// `SearchEngine.search`.
  Future<SearchResults> search(SearchQuery query) => _services.transport.search(
    query,
    userId: _state.requireUser('search()'),
    kinds: _kindsFor(query),
  );

  /// `SearchEngine.watch`: a fresh result whenever the index of the queried
  /// kinds changes, throttled — and, while a pass is writing, no more than
  /// once per `SearchConfig.watchThrottleWhileIndexing`, then once more the
  /// moment the pass is over. A search during a pass is slow (the pass has
  /// the database) and the pass is slower for every search, so a list that
  /// re-ran a few times a second for a minute would serve nobody.
  Stream<SearchResults> watch(SearchQuery query) {
    final userId = _state.requireUser('watch()');
    final kinds = _kindsFor(query);
    final config = _services.config;
    Future<SearchResults> run() =>
        _services.transport.search(query, userId: userId, kinds: kinds);
    if (isTooShort(query.text, config.minQueryLength)) {
      return Stream.fromFuture(run());
    }
    return Rx.defer(() {
      final changed = _services.transport
          .changes(kinds)
          .throttleTime(config.watchThrottle, trailing: true, leading: false)
          .map((_) => _Trigger.change);
      // The end of a pass, whether this watch started before it or during
      // it — but only when a change of these kinds was held back during
      // the pass: a pass over other kinds is nothing to this watch.
      var wasIndexing = _state.isIndexing;
      final passEnded = _state.stateChanges.stream
          .where((_) {
            final ended = wasIndexing && !_state.isIndexing;
            wasIndexing = _state.isIndexing;
            return ended;
          })
          .map((_) => _Trigger.passEnd);
      var heldBack = false;
      var lastRun = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      return Rx.merge<_Trigger>([
            Stream<_Trigger>.value(_Trigger.first),
            changed,
            passEnded,
          ])
          .where((trigger) {
            switch (trigger) {
              case _Trigger.first:
                return true;
              case _Trigger.passEnd:
                final run = heldBack;
                heldBack = false;
                return run;
              case _Trigger.change:
                if (!_state.isIndexing) return true;
                final since = _services.clock().difference(lastRun);
                if (since >= config.watchThrottleWhileIndexing) return true;
                heldBack = true;
                return false;
            }
          })
          .asyncMap((_) {
            lastRun = _services.clock();
            heldBack = false;
            return run();
          });
    });
  }

  /// `SearchEngine.results`, whose defaults are the ones that count.
  Stream<SearchResults> results(
    Stream<String> input, {
    required Set<String>? kinds,
    required String? scope,
    required SearchSort sort,
    required int limit,
    required Duration debounce,
  }) {
    _state.requireUser('results()');
    return input.distinct().switchMap((text) {
      final query = SearchQuery(
        text: text,
        kinds: kinds,
        scope: scope,
        sort: sort,
        limit: limit,
      );
      // Nothing to search for, and nothing to wait for either.
      if (text.trim().isEmpty) {
        return Stream.value(
          SearchResults(query: query, groups: const [], took: Duration.zero),
        );
      }
      // A query the engine will not run is answered now: waiting out the
      // debounce first would only make the field feel slow.
      final asked = isTooShort(text, _services.config.minQueryLength)
          ? Stream.value(query)
          : TimerStream(query, debounce);
      return asked.switchMap(watch);
    });
  }

  /// `SearchEngine.rowsOf`.
  Future<Map<SearchHit, Row>> rowsOf<Row>(Iterable<SearchHit> hits) {
    _state.checkNotDisposed();
    return _services.rows.rowsOf<Row>(hits);
  }

  /// `SearchEngine.rowOf`.
  Future<Row?> rowOf<Row>(SearchHit hit) async =>
      (await rowsOf<Row>([hit]))[hit];

  /// `SearchEngine.watchIndexState`.
  Stream<IndexState> watchIndexState() => _state.userChanges.stream
      .startWith(_state.userId)
      .distinct()
      .switchMap(
        (userId) => userId == null
            ? Stream.value(const IndexState())
            : _services.indexState.watch(
                userId: userId,
                maxTryCount: _services.config.maxTryCount,
                sources: _watchedTables,
                engineChanges: _state.stateChanges.stream,
                isIndexing: () => _state.isIndexing,
                isPaused: () => _state.pause.isPaused,
              ),
      );

  /// The kinds [query] asks for, in registration order.
  List<String> _kindsFor(SearchQuery query) => [
    for (final kind in _services.bindings.keys)
      if (query.kinds?.contains(kind) ?? true) kind,
  ];

  /// The tables a write to which can put something in the queue.
  Set<ResultSetImplementation<Table, Object?>> get _watchedTables => {
    for (final binding in _services.bindings.values) ...[
      binding.table,
      for (final dependency in binding.dependencies) dependency.table,
    ],
  };
}

/// Why a watched search runs again.
enum _Trigger { first, change, passEnd }
