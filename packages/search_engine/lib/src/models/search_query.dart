import 'package:meta/meta.dart';

/// What a result list is ordered by.
enum SearchSort {
  /// Where the match is, then how recent the row is: a hit in a title comes
  /// before one in a description, and among equals the newest row wins.
  relevance,

  /// Newest row first, whatever matched.
  recency,
}

/// One search, as an app asks for it.
///
/// [limit] and [offset] are per kind: "search everything" gives the first
/// twenty notes *and* the first twenty todos, each with the total number of
/// matches of that kind, so a UI can show a section per kind and say how
/// much more there is.
@immutable
final class const SearchQuery({
  /// What the user typed. Whatever is in it is text, never syntax: quotes,
  /// `*` and `AND` are searched for, not interpreted.
  ///
  /// The spaces are part of it, which is why `SearchEngine.results` passes
  /// the text on untrimmed: a trailing one is a reader saying "this word,
  /// not words that begin with it". The trigram index answers both the same
  /// way — a match may sit anywhere inside a word however the query ends —
  /// so it takes a transport that tokenizes by word to tell them apart.
  required final String text,

  /// The kinds to search, or `null` for all of them.
  final Set<String>? kinds,

  /// Only rows whose `SearchText.scope` is this — the project, folder or
  /// notebook a screen is about.
  final String? scope,
  final SearchSort sort = SearchSort.relevance,

  /// How many hits per kind, and where in that kind's matches to start.
  final int limit = 20,
  final int offset = 0,
}) {
  /// The same search, one page further into every kind.
  SearchQuery nextPage() => SearchQuery(
    text: text,
    kinds: kinds,
    scope: scope,
    sort: sort,
    limit: limit,
    offset: offset + limit,
  );

  @override
  bool operator ==(Object other) =>
      other is SearchQuery &&
      text == other.text &&
      sort == other.sort &&
      limit == other.limit &&
      offset == other.offset &&
      scope == other.scope &&
      _sameKinds(kinds, other.kinds);

  @override
  int get hashCode => Object.hash(
    text,
    sort,
    limit,
    offset,
    scope,
    kinds == null ? null : Object.hashAllUnordered(kinds!),
  );

  @override
  String toString() =>
      'SearchQuery("$text", kinds: $kinds, scope: $scope, sort: $sort, '
      'limit: $limit, offset: $offset)';

  static bool _sameKinds(Set<String>? a, Set<String>? b) =>
      a == null || b == null
      ? a == b
      : a.length == b.length && a.containsAll(b);
}
