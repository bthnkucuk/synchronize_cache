import 'package:meta/meta.dart';
import 'package:search_engine/src/models/search_results.dart';

/// What `highlight()` and `snippet()` put around a match.
///
/// Private-use characters, not markup: a document is somebody's text, and
/// `<b>` or `[[` in it would be indistinguishable from what SQLite added.
/// They are also stripped from every document that is written, so the two
/// can never be confused even if a document holds one.
@internal
const String matchStart = '';

/// See [matchStart].
@internal
const String matchEnd = '';

/// Takes the sentinels out of text that is about to be indexed.
@internal
String withoutSentinels(String text) =>
    text.contains(matchStart) || text.contains(matchEnd)
    ? text.replaceAll(matchStart, '').replaceAll(matchEnd, '')
    : text;

/// Splits what SQLite marked up into the segments a UI renders.
@internal
List<SearchSegment> segmentsOf(String? marked) {
  if (marked == null || marked.isEmpty) return const [];
  final segments = <SearchSegment>[];
  var index = 0;
  while (index < marked.length) {
    final start = marked.indexOf(matchStart, index);
    if (start < 0) break;
    final end = marked.indexOf(matchEnd, start);
    if (end < 0) break;
    if (start > index) {
      segments.add(SearchSegment(marked.substring(index, start)));
    }
    segments.add(
      SearchSegment(
        marked.substring(start + matchStart.length, end),
        isMatch: true,
      ),
    );
    index = end + matchEnd.length;
  }
  if (index < marked.length) {
    segments.add(SearchSegment(marked.substring(index)));
  }
  return segments;
}

/// Marks [variants] in [text] the way SQLite would have, for the fallback
/// that answers queries the index cannot match.
@internal
List<SearchSegment> markVariants(String text, Iterable<String> variants) {
  if (text.isEmpty) return const [];
  final lower = text.toLowerCase();
  final matched = List<bool>.filled(text.length, false);
  for (final variant in variants) {
    if (variant.isEmpty) continue;
    var from = 0;
    while (true) {
      final at = lower.indexOf(variant, from);
      if (at < 0) break;
      matched.fillRange(at, at + variant.length, true);
      from = at + variant.length;
    }
  }

  final segments = <SearchSegment>[];
  var start = 0;
  for (var index = 1; index <= text.length; index++) {
    if (index < text.length && matched[index] == matched[start]) continue;
    segments.add(
      SearchSegment(text.substring(start, index), isMatch: matched[start]),
    );
    start = index;
  }
  return segments;
}
