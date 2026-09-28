/// How a page's description is made to fit where a search engine shows it.
///
/// Pure Dart, with no Flutter in it: `tool/docs_sync.dart` writes the docs'
/// descriptions into their manifest with it at build time, and a route
/// clips one it makes at run time — a search's, with what was typed — the
/// same way.
library;

/// How long a description is at most: about what a search engine shows
/// under a title before it cuts one off.
const maxDescriptionLength = 160;

/// [text] as a description: its white space collapsed to single spaces and,
/// when it is longer than [max] characters, cut — after its last whole
/// sentence that fits, when that says enough, or else at the end of a word,
/// with an ellipsis, the ellipsis counted.
String asDescription(String text, {int max = maxDescriptionLength}) {
  final collapsed = text.replaceAll(_space, ' ').trim();
  if (collapsed.length <= max) return collapsed;
  final sentences = [
    for (final end in _sentenceEnd.allMatches(collapsed))
      if (end.end <= max) end.end,
  ];
  if (sentences.isNotEmpty && sentences.last >= _enough) {
    return collapsed.substring(0, sentences.last);
  }
  final room = collapsed.substring(0, max - 1);
  final lastSpace = room.lastIndexOf(' ');
  // One word longer than the room is cut where the room ends.
  final cut = lastSpace <= 0 ? room : room.substring(0, lastSpace);
  return '${cut.replaceAll(_trailing, '')}…';
}

final _space = RegExp(r'\s+');

/// The end of a sentence: a full stop, a question or an exclamation mark
/// with a space after it.
final _sentenceEnd = RegExp(r'[.!?](?= )');

/// How long whole sentences must be to stand for the text without an
/// ellipsis.
const _enough = 60;

/// What a cut should not end with: a comma, a dash, an opening bracket.
final _trailing = RegExp(r'[\s,;:(\[{—–-]+$');
