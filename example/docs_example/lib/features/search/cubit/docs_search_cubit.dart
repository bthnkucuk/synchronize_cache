import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/features/docs/data/docs_library.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/search/model/docs_search_query.dart';
import 'package:flutter/foundation.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// One hit, and where in its page it is.
@immutable
final class DocsSearchHit {
  const new({required this.hit, this.anchor, this.section});

  final SearchHit hit;

  /// The heading the snippet is under, when it could be found: the hit
  /// links to `/docs/<slug>#<anchor>`.
  final String? anchor;

  /// That heading's text.
  final String? section;

  /// The page.
  String get slug => hit.id;

  @override
  bool operator ==(Object other) =>
      other is DocsSearchHit &&
      identical(other.hit, hit) &&
      other.anchor == anchor &&
      other.section == section;

  @override
  int get hashCode => Object.hash(identityHashCode(hit), anchor, section);
}

/// What the search palette shows.
@immutable
final class DocsSearchState {
  const new({
    required this.query,
    this.results,
    this.hits = const [],
    this.error,
  });

  /// The search the URL describes.
  final SearchQuery query;

  /// The engine's answer to [query]; `null` until it came.
  final SearchResults? results;

  /// [results]' hits, each with its section.
  final List<DocsSearchHit> hits;

  final Object? error;

  /// Whether the answer to [query] is still to come.
  bool get searching =>
      query.text.trim().isNotEmpty && results?.query != query && error == null;

  @override
  bool operator ==(Object other) =>
      other is DocsSearchState &&
      other.query == query &&
      identical(other.results, results) &&
      listEquals(other.hits, hits) &&
      other.error == error;

  @override
  int get hashCode => Object.hash(
    query,
    identityHashCode(results),
    Object.hashAll(hits),
    error,
  );
}

/// The docs search on screen: the answer to the search the URL describes.
///
/// The route's query parameters are the one source of the search — the
/// cubit keeps no text or sort of its own, and never writes them back
/// (ire's one-way query → cubit). It follows the route's [queries]: when
/// they change (typing, an order chip, back and forward), it waits
/// [debounce], then follows the engine's live answer to the new search,
/// dropping the old one; each hit gets the heading its snippet is under,
/// from the parsed page.
///
/// The search palette debounces the typing itself before it writes the
/// URL, and gives this cubit no wait of its own: a search then runs the
/// moment the URL says what it is.
final class DocsSearchCubit extends CubitSignal<DocsSearchState> {
  new({
    required ValueListenable<Map<String, String>> queries,
    required this._index,
    required this._library,
    this.debounce = const Duration(milliseconds: 200),
  }) : _queries = queries,
       super(
         initialState: DocsSearchState(
           query: DocsSearchQuery.fromQueries(queries.value).toSearchQuery(),
         ),
         options: const SignalOptions(name: 'DocsSearchCubit'),
       ) {
    queries.addListener(_urlChanged);
    _follow(_searchQuery, at: Duration.zero);
  }

  /// How long typing has to pause before a search runs.
  final Duration debounce;

  /// The search route's query parameters.
  final ValueListenable<Map<String, String>> _queries;
  final DocsIndex _index;
  final DocsLibrary _library;
  Timer? _pending;
  StreamSubscription<DocsSearchState>? _answers;

  /// The search the route's parameters describe, as the engine takes it.
  SearchQuery get _searchQuery =>
      DocsSearchQuery.fromQueries(_queries.value).toSearchQuery();

  void _urlChanged() => _follow(_searchQuery, at: debounce);

  void _follow(SearchQuery query, {required Duration at}) {
    if (isClosed) return;
    _pending?.cancel();
    if (query.text.trim().isEmpty) {
      unawaited(_answers?.cancel());
      _answers = null;
      emit(DocsSearchState(query: query));
      return;
    }
    emit(
      DocsSearchState(query: query, results: value.results, hits: value.hits),
    );
    _pending = Timer(at, () {
      unawaited(_answers?.cancel());
      _answers = _index
          .watch(query)
          .asyncMap(_withSections)
          .listen(_answered, onError: _failed);
    });
  }

  Future<DocsSearchState> _withSections(SearchResults results) async {
    final hits = <DocsSearchHit>[];
    for (final hit in results.hits) {
      DocPage? page;
      try {
        page = await _library.page(hit.id);
      } on Object {
        page = null;
      }
      final anchor = page?.anchorOfSnippet(hit.plainSnippet);
      hits.add(
        DocsSearchHit(
          hit: hit,
          anchor: anchor,
          section: anchor == null
              ? null
              : page!.headings.firstWhere((h) => h.anchor == anchor).text,
        ),
      );
    }
    return DocsSearchState(query: results.query, results: results, hits: hits);
  }

  void _answered(DocsSearchState answer) {
    if (isClosed || answer.query != _searchQuery) return;
    emit(answer);
  }

  void _failed(Object error, StackTrace stackTrace) {
    if (isClosed) return;
    emit(DocsSearchState(query: value.query, error: error));
    emitError(error, stackTrace);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _queries.removeListener(_urlChanged);
    _pending?.cancel();
    await _answers?.cancel();
    await super.close();
  }
}
