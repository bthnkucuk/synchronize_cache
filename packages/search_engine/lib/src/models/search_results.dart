import 'package:meta/meta.dart';
import 'package:search_engine/src/models/search_query.dart';

/// A piece of a hit's text, and whether the search found it there.
///
/// Segments instead of markup: the UI decides what a match looks like, and
/// nothing has to be escaped, parsed or trusted on the way.
///
/// ```dart
/// Text.rich(TextSpan(children: [
///   for (final segment in hit.title)
///     TextSpan(
///       text: segment.text,
///       style: segment.isMatch ? bold : null,
///     ),
/// ]));
/// ```
@immutable
final class const SearchSegment(
  final String text, {
  final bool isMatch = false,
}) {
  @override
  bool operator ==(Object other) =>
      other is SearchSegment && text == other.text && isMatch == other.isMatch;

  @override
  int get hashCode => Object.hash(text, isMatch);

  @override
  String toString() => isMatch ? '[$text]' : text;
}

/// One row the search found.
@immutable
final class const SearchHit({
  /// The kind it belongs to, and the id of the row behind it.
  required final String kind,
  required final String id,

  /// Its owner, `''` for the shared rows of a table without a user column.
  required final String userId,

  /// Where it belongs — the `SearchText.scope` of the row.
  required final String? scope,

  /// When the row last changed, `null` when the table has no such column.
  required final DateTime? updatedAt,

  /// The title, with the parts that matched marked.
  required final List<SearchSegment> title,

  /// The description, likewise.
  required final List<SearchSegment> description,

  /// A piece of the content around a match, empty when the match was not in
  /// the content (or the kind has none).
  required final List<SearchSegment> snippet,
}) {
  /// The title without the marks.
  String get plainTitle => _plain(title);

  /// The description without the marks.
  String get plainDescription => _plain(description);

  /// The snippet without the marks.
  String get plainSnippet => _plain(snippet);

  static String _plain(List<SearchSegment> segments) =>
      segments.map((segment) => segment.text).join();

  @override
  String toString() => 'SearchHit($kind/$id, "$plainTitle")';
}

/// The hits of one kind, and how many there are in total.
@immutable
final class const SearchGroup({
  required final String kind,

  /// Matches of this kind, not the size of this page.
  required final int total,
  required final List<SearchHit> hits,
}) {
  /// Whether [total] is more than this page shows.
  bool get hasMore => total > hits.length;

  @override
  String toString() => 'SearchGroup($kind, ${hits.length}/$total)';
}

/// What a search answered.
@immutable
// Not `const`: its views are `late`, which a const constructor cannot have.
// ignore: prefer_const_constructors_in_immutables
final class SearchResults({
  /// The query these are the results of.
  required final SearchQuery query,

  /// One group per searched kind, in the order the kinds were registered.
  /// A kind with no match is left out.
  required final List<SearchGroup> groups,

  /// How long the search took, for a "42 results in 3 ms" line and for
  /// finding out which query is the slow one.
  required final Duration took,

  /// Whether this was answered by the fallback for queries the index cannot
  /// match — terms shorter than three characters, which an app asks for with
  /// `SearchConfig.minQueryLength`. Such results come from the titles and
  /// descriptions only; see `SearchEngine.search`.
  final bool usedFallback = false,

  /// Whether the query was never run because every word in it is shorter
  /// than `SearchConfig.minQueryLength`.
  ///
  /// The groups are empty and nothing was read from the database. It is not
  /// "no results": a search field shows what it showed, or a hint, rather
  /// than "nothing found" for a reader who is still typing.
  final bool tooShort = false,

  /// The kinds this search could not read, each with the error SQLite gave
  /// — a kind whose index table it found damaged. They have no group and
  /// [total] does not count them; every other kind answered as usual.
  ///
  /// Empty unless something is wrong with the index. The engine reports
  /// such a kind once, as an `IndexingErrorEvent`, and its next pass checks
  /// the kind and builds it again; until the rebuilt table takes over,
  /// searches keep leaving the kind out and naming it here.
  final Map<String, Object> failedKinds = const {},
}) {
  /// Every hit, grouped kind by kind for [SearchSort.relevance] and newest
  /// first across kinds for [SearchSort.recency].
  ///
  /// The same list on every read, so reading it in `build` costs nothing. It
  /// cannot be changed: copy it (`[...results.hits]`) to order it your way.
  late final List<SearchHit> hits = _hitsOf(groups, query.sort);

  /// How many matches each kind has. Cannot be changed, like [hits].
  late final Map<String, int> totalsByKind = Map.unmodifiable({
    for (final group in groups) group.kind: group.total,
  });

  /// How many matches there are over all kinds.
  late final int total = groups.fold(0, (sum, group) => sum + group.total);

  /// Whether nothing was found.
  bool get isEmpty => groups.isEmpty;

  static List<SearchHit> _hitsOf(List<SearchGroup> groups, SearchSort sort) {
    final all = [for (final group in groups) ...group.hits];
    if (sort == SearchSort.recency) {
      all.sort((a, b) => _byRecency(a.updatedAt, b.updatedAt));
    }
    return List.unmodifiable(all);
  }

  static int _byRecency(DateTime? a, DateTime? b) => switch ((a, b)) {
    (null, null) => 0,
    (null, _) => 1,
    (_, null) => -1,
    (final first?, final second?) => second.compareTo(first),
  };

  @override
  String toString() =>
      'SearchResults(${groups.length} kinds, $total hits, '
      '${took.inMilliseconds}ms${usedFallback ? ', fallback' : ''}'
      '${tooShort ? ', too short' : ''}'
      '${failedKinds.isEmpty ? '' : ', failed: ${failedKinds.keys.join(', ')}'})';
}
