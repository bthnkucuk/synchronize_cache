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

  /// `SearchEngine.watch`.
  Stream<SearchResults> watch(SearchQuery query) =>
      _services.transport.watchSearch(
        query,
        userId: _state.requireUser('watch()'),
        kinds: _kindsFor(query),
      );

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
