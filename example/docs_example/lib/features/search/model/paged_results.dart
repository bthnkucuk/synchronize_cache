import 'package:flutter/foundation.dart';
import 'package:search_engine/search_engine.dart';

/// A search, plus the pages the user asked for after the first one.
///
/// `SearchQuery.limit` counts per kind, so one page of a query that matches
/// fifty thousand rows is twenty hits of each kind. Everything a list needs
/// to show more of them — which kinds have more, what to ask for next, and
/// how much is on screen — is here rather than in the screen.
@immutable
// Not `const`: [groups] and [hits] are `late final`, built on first read.
// ignore: prefer_const_constructors_in_immutables
final class PagedResults({
  /// The page the results stream produced, which is also what the counts and
  /// the timing come from.
  required final SearchResults first,

  /// The pages fetched since, oldest first.
  final List<SearchResults> more = const [],
}) {
  /// The query the first page answered.
  SearchQuery get query => first.query;

  /// Matches over every kind, not the number on screen.
  int get total => first.total;

  /// Matches per kind.
  Map<String, int> get totalsByKind => first.totalsByKind;

  /// How long the first page took.
  Duration get took => first.took;

  /// Whether every word of the query was too short for the index to match,
  /// so nothing was searched at all.
  bool get tooShort => first.tooShort;

  /// The kinds the search could not read — a kind whose index table is
  /// damaged, which the engine builds again at its next pass. They are
  /// left out of the results, and not counted.
  Iterable<String> get failedKinds => first.failedKinds.keys;

  /// How many pages are on screen.
  int get pages => 1 + more.length;

  /// Hits on screen, kind by kind for relevance and newest first across
  /// kinds for recency — the same rule one page follows.
  ///
  /// Built on first read and kept: a list reads it on every frame, and
  /// merging and sorting a few thousand hits again each time is work nobody
  /// asked for. Unmodifiable, because every reader shares it.
  late final List<SearchHit> hits = List.unmodifiable(_hitsInOrder());

  /// How many hits are on screen.
  late final int shown = hits.length;

  /// One group per kind, with the hits of every page appended in order and
  /// the totals of the first page — those do not change while paging.
  ///
  /// Built on first read and kept, like [hits].
  late final List<SearchGroup> groups = List.unmodifiable(_mergePages());

  List<SearchHit> _hitsInOrder() {
    final all = [for (final group in groups) ...group.hits];
    if (query.sort == SearchSort.recency) all.sort(_newestFirst);
    return all;
  }

  List<SearchGroup> _mergePages() {
    final byKind = <String, List<SearchHit>>{};
    final totals = <String, int>{};
    for (final page in [first, ...more]) {
      for (final group in page.groups) {
        byKind.putIfAbsent(group.kind, () => []).addAll(group.hits);
        totals.putIfAbsent(group.kind, () => group.total);
      }
    }
    return [
      for (final MapEntry(key: kind, value: hits) in byKind.entries)
        SearchGroup(kind: kind, total: totals[kind] ?? hits.length, hits: hits),
    ];
  }

  /// Whether any kind has matches this does not show yet.
  bool get hasMore => groups.any((group) => group.hasMore);

  /// Whether nothing was found at all.
  bool get isEmpty => first.isEmpty;

  /// What to ask for to get the next page.
  SearchQuery get nextQuery =>
      (more.isEmpty ? first : more.last).query.nextPage();

  /// The same search with [page] appended.
  PagedResults followedBy(SearchResults page) =>
      PagedResults(first: first, more: [...more, page]);

  static int _newestFirst(SearchHit a, SearchHit b) =>
      switch ((a.updatedAt, b.updatedAt)) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final first?, final second?) => second.compareTo(first),
      };
}
