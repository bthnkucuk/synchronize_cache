import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:docs_example/features/search/model/app_search_query.dart';
import 'package:docs_example/features/search/model/paged_results.dart';
import 'package:flutter/foundation.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What the search tab shows: the search the URL describes, the engine's
/// answer with the pages asked for, and the channels the chips offer.
@immutable
final class AppSearchState {
  const new({
    required this.query,
    this.results,
    this.channels = const [],
    this.loadingMore = false,
    this.error,
  });

  /// The search the URL describes.
  final AppSearchQuery query;

  /// The answer, page after page; `null` until the first one came.
  final PagedResults? results;

  /// The channels the messages are in, as the index has them: what the
  /// chips offer, and what a typed `#tag` may name.
  final List<String> channels;

  /// Whether a page after the first is being fetched.
  final bool loadingMore;

  /// Why the search failed, when it did.
  final Object? error;

  /// Whether the answer on screen is not yet the one to what was typed.
  bool get searching =>
      error == null &&
      query.text.trim().isNotEmpty &&
      (results == null || results!.query.text != query.text);

  AppSearchState copyWith({
    AppSearchQuery? query,
    PagedResults? results,
    bool dropResults = false,
    List<String>? channels,
    bool? loadingMore,
    Object? error,
  }) => AppSearchState(
    query: query ?? this.query,
    results: dropResults ? null : results ?? this.results,
    channels: channels ?? this.channels,
    loadingMore: loadingMore ?? this.loadingMore,
    error: error,
  );

  @override
  bool operator ==(Object other) =>
      other is AppSearchState &&
      other.query == query &&
      identical(other.results, results) &&
      listEquals(other.channels, channels) &&
      other.loadingMore == loadingMore &&
      other.error == error;

  @override
  int get hashCode => Object.hash(
    query,
    identityHashCode(results),
    Object.hashAll(channels),
    loadingMore,
    error,
  );
}

/// The demo's search on screen: the engine's answer to the search the URL
/// describes.
///
/// The route's query parameters are the one source of the search — the
/// cubit reads them and never writes them (ire's one-way query → cubit).
/// What is typed goes through the engine's `results`, which waits for the
/// typing to pause, drops the answers of queries typed past and answers
/// again when the index changes; a change of kinds, channels or order asks
/// again at once. `page` in the URL is how many pages are on screen: a
/// refresh at `page=3` shows three again, and "Show more" asks for one
/// more. The channels are the index's (`watchScopesOf('messages')`): the
/// data is the list.
final class SearchCubit extends CubitSignal<AppSearchState> {
  new({required this._queries, required this._search})
    : super(
        initialState: AppSearchState(
          query: AppSearchQuery.fromQueries(_queries.value),
        ),
        options: const SignalOptions(name: 'SearchCubit'),
      ) {
    _queries.addListener(_urlChanged);
    _channels = _search
        .watchScopesOf(AppSearchQuery.scopedKind)
        .listen(_channelsChanged, onError: (Object _) {});
    _listenAndEmit();
  }

  /// The search tab's query parameters.
  final ValueListenable<Map<String, String>> _queries;
  final AppSearch _search;
  late final StreamSubscription<List<String>> _channels;

  /// What is typed, as the engine's `results` takes it.
  final _typed = StreamController<String>.broadcast();
  StreamSubscription<SearchResults>? _answers;

  void _urlChanged() {
    if (isClosed) return;
    final next = AppSearchQuery.fromQueries(_queries.value);
    final previous = value.query;
    if (next == previous) return;
    emit(value.copyWith(query: next));
    if (!setEquals(next.kinds, previous.kinds) ||
        !setEquals(_scopesOf(next), _scopesOf(previous)) ||
        next.sort != previous.sort) {
      _listenAndEmit();
    } else if (next.text != previous.text) {
      _typed.add(next.text);
    } else {
      _pagesChanged();
    }
  }

  /// The channels that narrow [query]: none while the messages — the one
  /// kind with channels — cannot answer.
  static Set<String> _scopesOf(AppSearchQuery query) =>
      query.reachesScopes ? query.scopes : const {};

  void _channelsChanged(List<String> channels) {
    if (!isClosed) emit(value.copyWith(channels: channels));
  }

  /// Follows the engine's answers for the search as it stands; the pages
  /// on screen start again from the first.
  void _listenAndEmit() {
    unawaited(_answers?.cancel());
    final query = value.query;
    emit(value.copyWith(dropResults: true, loadingMore: false));
    _answers = _search
        .results(
          _typed.stream.startingWith(query.text),
          kinds: query.kinds,
          scopes: _scopesOf(query),
          sort: query.sort,
        )
        .listen(
          (results) {
            if (isClosed) return;
            emit(
              value.copyWith(
                results: PagedResults(first: results),
                loadingMore: false,
              ),
            );
            _pagesChanged();
          },
          onError: (Object error, StackTrace stackTrace) {
            if (isClosed) return;
            emit(value.copyWith(error: error, loadingMore: false));
            emitError(error, stackTrace);
          },
        );
  }

  /// The URL asks for another number of pages: fewer are dropped, more are
  /// fetched.
  void _pagesChanged() {
    final paged = value.results;
    if (paged == null) return;
    final wanted = value.query.page;
    if (wanted < paged.pages) {
      emit(
        value.copyWith(
          results: PagedResults(
            first: paged.first,
            more: paged.more.sublist(0, wanted - 1),
          ),
        ),
      );
    } else if (wanted > paged.pages) {
      unawaited(_loadPagesAndEmit());
    }
  }

  /// Fetches the pages the URL asks for that are not on screen yet.
  Future<void> _loadPagesAndEmit() async {
    var paged = value.results;
    if (paged == null || value.loadingMore) return;
    emit(value.copyWith(loadingMore: true));
    try {
      while (paged != null && paged.pages < value.query.page && paged.hasMore) {
        final next = await _search.search(paged.nextQuery);
        // Only if nothing newer has arrived meanwhile.
        if (isClosed || !identical(value.results, paged)) return;
        paged = paged.followedBy(next);
        emit(value.copyWith(results: paged, loadingMore: true));
      }
      if (!isClosed) emit(value.copyWith(loadingMore: false));
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      emit(value.copyWith(error: error, loadingMore: false));
      emitError(error, stackTrace);
    }
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _queries.removeListener(_urlChanged);
    unawaited(_answers?.cancel());
    unawaited(_channels.cancel());
    unawaited(_typed.close());
    await super.close();
  }
}

extension on Stream<String> {
  /// The same stream with [first] in front of it, so a subscriber sees what
  /// is already typed.
  Stream<String> startingWith(String first) async* {
    yield first;
    yield* this;
  }
}
