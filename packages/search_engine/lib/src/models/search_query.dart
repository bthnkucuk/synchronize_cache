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
  /// What the user typed: words, each of which has to be in a hit —
  /// anywhere inside its text. `*`, `AND` and `NEAR(` are text, never
  /// syntax; three things are read the way a reader means them:
  /// - text between double quotes is one phrase, found only as it stands:
  ///   `"new york"` finds "New York city", not "York is new";
  /// - the punctuation that closes a word (`,.;:!?()"` at either end of it)
  ///   is not part of it: `york,` is `york`;
  /// - an apostrophe finds its typographic spellings: `don't` finds the
  ///   `don’t` a phone types, and the other way round.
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
  /// notebook a screen is about. The one-value form of [scopes]; given both,
  /// a row may be in any of them.
  final String? scope,

  /// Only rows whose `SearchText.scope` is one of these — the channels a
  /// reader picked. `null` or empty narrows nothing.
  ///
  /// A kind without a scope column has no document in any scope, so a
  /// search narrowed to scopes finds none of its documents.
  final Set<String>? scopes,
  final SearchSort sort = SearchSort.relevance,

  /// How many hits per kind, and where in that kind's matches to start.
  final int limit = 20,
  final int offset = 0,
}) {
  /// Every scope the search is narrowed to — [scope] and [scopes] together.
  /// Empty when nothing narrows it.
  Set<String> get scopeFilter => {?scope, ...?scopes};

  /// The same search, one page further into every kind.
  SearchQuery nextPage() => SearchQuery(
    text: text,
    kinds: kinds,
    scope: scope,
    scopes: scopes,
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
      _sameSet(scopes, other.scopes) &&
      _sameSet(kinds, other.kinds);

  @override
  int get hashCode => Object.hash(
    text,
    sort,
    limit,
    offset,
    scope,
    scopes == null ? null : Object.hashAllUnordered(scopes!),
    kinds == null ? null : Object.hashAllUnordered(kinds!),
  );

  @override
  String toString() =>
      'SearchQuery("$text", kinds: $kinds, scope: $scope, scopes: $scopes, '
      'sort: $sort, limit: $limit, offset: $offset)';

  static bool _sameSet(Set<String>? a, Set<String>? b) => a == null || b == null
      ? a == b
      : a.length == b.length && a.containsAll(b);
}
