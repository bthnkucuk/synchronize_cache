import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/fold.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/models/search_results.dart';

/// Marks what a search matched in the text it came from — in Dart, on the
/// folded text, never through FTS5's `highlight()` and `snippet()`.
///
/// Those two are auxiliary functions of a `MATCH`: asked for the twenty rows
/// of a page, FTS5 walks the whole match again for every one of them, which
/// on a three-letter query over a hundred thousand documents cost as much as
/// the page itself. The page's text is read by rowid instead, and the
/// spellings of the query are looked for in its [fold] — the same folding
/// the tokenizer applied when it indexed the text, so what is marked is what
/// matched, with the glyphs it was written with.
///
/// Segments instead of markup: the UI decides what a match looks like, and
/// nothing has to be escaped, parsed or trusted on the way.

/// The spellings of [terms] as the index folds them: what [markVariants] and
/// [snippetOf] look for. Worked out once per search.
@internal
List<String> foldedVariants(List<TermVariants> terms) => {
  for (final term in terms)
    for (final variant in term.variants)
      if (variant.isNotEmpty) fold(variant),
}.toList();

/// [text] cut into segments, every occurrence of any of [variants] marked.
///
/// A trigram index matches inside words and across spaces, so an occurrence
/// is any substring of the folded text; overlapping ones merge into one
/// mark, as FTS5 merges the tokens they share.
///
/// A mark never cuts a character outside the Basic Multilingual Plane — an
/// emoji — in two: it begins and ends where a spelling does, a spelling is
/// text (it neither begins with the second half of a pair nor ends with the
/// first), and [fold] leaves every half of a pair where it was.
@internal
List<SearchSegment> markVariants(String text, List<String> variants) {
  if (text.isEmpty) return const [];
  final matched = _matches(fold(text), variants);
  if (matched == null) return [SearchSegment(text)];
  return _segments(text, matched, 0, text.length);
}

/// A piece of [content] around its first match — about [tokens] trigrams
/// of it, which is about as many characters — cut with an ellipsis at the
/// ends that are not the content's own. Empty when nothing in the content
/// matched: the start of a document says nothing about why it is a hit.
@internal
List<SearchSegment> snippetOf(
  String content,
  List<String> variants, {
  required int tokens,
}) {
  if (content.isEmpty) return const [];
  final matched = _matches(fold(content), variants);
  if (matched == null) return const [];
  // A trigram covers three characters, so n tokens span n + 2 of them.
  final width = tokens + 2;
  if (content.length <= width) {
    return _segments(content, matched, 0, content.length);
  }
  // The match a third of the way into the window, with what led up to it.
  var start = matched.indexOf(true) - width ~/ 3;
  if (start < 0) start = 0;
  var end = start + width;
  if (end > content.length) {
    end = content.length;
    start = end - width;
  }
  // Never between the two halves of a character outside the Basic
  // Multilingual Plane: half an emoji is no text, and a UI given one draws
  // a replacement character or throws. The window grows to take the whole
  // character, so the ellipsis rule below still says what was cut.
  if (_splitsPair(content, start)) start--;
  if (_splitsPair(content, end)) end++;
  return [
    if (start > 0) const SearchSegment('…'),
    ..._segments(content, matched, start, end),
    if (end < content.length) const SearchSegment('…'),
  ];
}

/// Which code units of [folded] any of [variants] covers, or `null` when
/// none does — the common case for a field, and not worth a list.
List<bool>? _matches(String folded, List<String> variants) {
  List<bool>? matched;
  for (final variant in variants) {
    var from = 0;
    while (true) {
      final at = folded.indexOf(variant, from);
      if (at < 0) break;
      (matched ??= List<bool>.filled(
        folded.length,
        false,
      )).fillRange(at, at + variant.length, true);
      from = at + 1;
    }
  }
  return matched;
}

/// Whether [index] falls between the two code units of a surrogate pair.
bool _splitsPair(String text, int index) =>
    index > 0 &&
    index < text.length &&
    _isLeading(text.codeUnitAt(index - 1)) &&
    _isTrailing(text.codeUnitAt(index));

bool _isLeading(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

bool _isTrailing(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

/// [text] between [start] and [end], cut wherever [matched] changes.
List<SearchSegment> _segments(
  String text,
  List<bool> matched,
  int start,
  int end,
) {
  final segments = <SearchSegment>[];
  var from = start;
  for (var i = start + 1; i <= end; i++) {
    if (i < end && matched[i] == matched[from]) continue;
    segments.add(
      SearchSegment(text.substring(from, i), isMatch: matched[from]),
    );
    from = i;
  }
  return segments;
}
