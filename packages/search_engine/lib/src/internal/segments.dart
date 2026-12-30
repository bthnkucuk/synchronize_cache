import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/fold.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/models/search_results.dart';

/// Chunk size (in UTF-16 code units) for scanning long documents in [snippetOf]
/// without folding or allocating a mark array over the full document.
const int _scanChunkUnits = 4096;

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
  if (variants.isEmpty) return [SearchSegment(text)];
  final matched = _matchesInWindow(fold(text), variants, 0, 0, text.length);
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
  if (content.isEmpty || variants.isEmpty) return const [];
  var maxVariantLength = 0;
  for (final variant in variants) {
    if (variant.length > maxVariantLength) maxVariantLength = variant.length;
  }
  if (maxVariantLength == 0) return const [];

  // A trigram covers three characters, so n tokens span n + 2 of them.
  final width = tokens + 2;
  if (content.length <= width) {
    final matched = _matchesInWindow(
      fold(content),
      variants,
      0,
      0,
      content.length,
    );
    if (matched == null) return const [];
    return _segments(content, matched, 0, content.length);
  }

  final earliest = _firstMatch(content, variants, maxVariantLength);
  if (earliest < 0) return const [];

  // The match a third of the way into the window, with what led up to it.
  var start = earliest - width ~/ 3;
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

  // Fold and mark only the window (plus maxVariantLength - 1 context on each
  // side so matches straddling [start, end) are marked identically to a full
  // scan).
  final foldStart = math.max(0, start - maxVariantLength + 1);
  final foldEnd = math.min(content.length, end + maxVariantLength - 1);
  final foldedWindow = fold(content, foldStart, foldEnd);
  final matched = _matchesInWindow(
    foldedWindow,
    variants,
    foldStart,
    start,
    end,
  )!;
  return [
    if (start > 0) const SearchSegment('…'),
    ..._segments(content, matched, start, end),
    if (end < content.length) const SearchSegment('…'),
  ];
}

/// Earliest code-unit offset in [content] where any of [variants] matches,
/// or `-1` when none matches. Scans in bounded chunks so peak memory stays
/// O(1) regardless of document size and early matches return immediately.
int _firstMatch(String content, List<String> variants, int maxVariantLength) {
  final chunkSize = math.max(_scanChunkUnits, maxVariantLength * 2);
  final step = chunkSize - maxVariantLength + 1;
  for (var offset = 0; offset < content.length; offset += step) {
    final chunkEnd = math.min(content.length, offset + chunkSize);
    final foldedChunk = fold(content, offset, chunkEnd);
    var best = -1;
    for (final variant in variants) {
      if (variant.isEmpty) continue;
      final at = foldedChunk.indexOf(variant);
      if (at >= 0 && (best < 0 || at < best)) {
        best = at;
        if (best == 0) break;
      }
    }
    // Every match starting before [step] fits completely inside this chunk;
    // any match starting at or after [step] falls inside the next chunk's
    // overlap and is checked there so a longer variant starting slightly
    // earlier in the overlap cannot be missed.
    if (best >= 0 && (best < step || chunkEnd == content.length)) {
      return offset + best;
    }
    if (chunkEnd == content.length) break;
  }
  return -1;
}

/// Marks code units in `[windowStart, windowEnd)` covered by any of [variants]
/// inside [folded] (which starts at [foldedOffset] in the original text),
/// returning `null` when nothing in the window matched.
Uint8List? _matchesInWindow(
  String folded,
  List<String> variants,
  int foldedOffset,
  int windowStart,
  int windowEnd,
) {
  Uint8List? matched;
  final windowLength = windowEnd - windowStart;
  final localEnd = windowEnd - foldedOffset;
  for (final variant in variants) {
    if (variant.isEmpty) continue;
    var from = math.max(0, windowStart - variant.length + 1 - foldedOffset);
    while (from < localEnd) {
      final at = folded.indexOf(variant, from);
      if (at < 0 || at >= localEnd) break;
      final globalStart = foldedOffset + at;
      final globalEnd = globalStart + variant.length;
      final lo = globalStart < windowStart ? windowStart : globalStart;
      final hi = globalEnd > windowEnd ? windowEnd : globalEnd;
      if (lo < hi) {
        (matched ??= Uint8List(
          windowLength,
        )).fillRange(lo - windowStart, hi - windowStart, 1);
      }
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

/// [text] between [start] and [end], cut wherever [matched] (indexed relative
/// to [start]) changes.
List<SearchSegment> _segments(
  String text,
  Uint8List matched,
  int start,
  int end,
) {
  final segments = <SearchSegment>[];
  var from = start;
  var isMatch = matched[0] != 0;
  for (var i = start + 1; i <= end; i++) {
    if (i < end && (matched[i - start] != 0) == isMatch) continue;
    segments.add(SearchSegment(text.substring(from, i), isMatch: isMatch));
    from = i;
    if (i < end) isMatch = matched[i - start] != 0;
  }
  return segments;
}
