import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

/// What a search field holds once its `#tags` are taken out: the text to
/// search for, and the scopes the tags named. See [parseScopeTags].
@immutable
final class const ScopeTags({
  /// What is left to search for — what was typed, without the tags that
  /// named a known scope.
  required final String text,

  /// The known scopes the tags named, spelled the way they are known.
  required final Set<String> scopes,
}) {
  static const _setEq = SetEquality<String>();

  @override
  bool operator ==(Object other) =>
      other is ScopeTags &&
      text == other.text &&
      _setEq.equals(scopes, other.scopes);

  @override
  int get hashCode => Object.hash(text, Object.hashAllUnordered(scopes));

  @override
  String toString() => 'ScopeTags("$text", scopes: $scopes)';
}

/// Takes the tags that name one of the [known] scopes out of what a reader
/// typed — so a search field can say `#duyurular sunucu` and mean the word
/// `sunucu` in the channel `duyurular`:
///
/// ```dart
/// final channels = await search.scopesOf('messages');
/// final typed = parseScopeTags(controller.text, channels);
/// final results = await search.search(
///   SearchQuery(text: typed.text, scopes: {...picked, ...typed.scopes}),
/// );
/// ```
///
/// - A tag is a word — a run of anything but whitespace — that starts with
///   [prefix]. The punctuation that closes a sentence or a bracket after it
///   (`,.;:!?)`) is not part of its name: `#random,` names `random`.
/// - A name matches a known scope whatever its case, and the scope comes
///   back spelled the way it is known: `#Destek` names `destek`. Two known
///   scopes that differ in case alone are both named.
/// - A tag that names a known scope leaves the text with the whitespace in
///   front of it — with none in front, with the whitespace after it — so
///   the words on either side keep one separator between them. The rest is
///   left as it was typed, a trailing space included.
/// - A tag that names nothing known is text, exactly as it was typed:
///   `#nosuch` is searched for. So is a `#` on its own.
/// - A scope named twice is one scope, and both tags leave the text.
///
/// Case is folded with `toLowerCase()`, which knows no language, and
/// Turkish is where that shows: `I` lowers to `i` and never to `ı`, so
/// `#ILIK` does not name `ılık`; and `İ` lowers to `i` on the Dart VM but to
/// `i` and a combining dot in a browser. A scope with whitespace in it
/// cannot be named by a tag, and neither can the empty one.
ScopeTags parseScopeTags(
  String text,
  Iterable<String> known, {
  String prefix = '#',
}) {
  if (prefix.isEmpty) {
    throw ArgumentError.value(
      prefix,
      'prefix',
      'must not be empty: every word would be a tag',
    );
  }
  final byName = <String, Set<String>>{};
  for (final scope in known) {
    byName.putIfAbsent(scope.toLowerCase(), () => {}).add(scope);
  }

  final scopes = <String>{};
  final kept = StringBuffer();
  // Where the part of the text that is not copied to [kept] yet begins.
  var from = 0;
  for (final word in _word.allMatches(text)) {
    final named = byName[_nameOf(word[0]!, prefix)?.toLowerCase()];
    if (named == null) continue;
    scopes.addAll(named);
    // The tag goes with the whitespace in front of it, back to the last word
    // that stays — or, with none in front, with the whitespace after it: the
    // words around it keep one separator either way.
    var start = word.start;
    while (start > from && _isSpace(text[start - 1])) {
      start--;
    }
    var end = word.end;
    if (start == word.start) {
      while (end < text.length && _isSpace(text[end])) {
        end++;
      }
    }
    kept.write(text.substring(from, start));
    from = end;
  }
  if (scopes.isEmpty) return ScopeTags(text: text, scopes: const {});
  kept.write(text.substring(from));
  return ScopeTags(text: kept.toString(), scopes: scopes);
}

/// The name [word] gives when it is a tag — what follows [prefix], without
/// the punctuation that closes it — or `null` when it is no tag, or a tag
/// with no name.
String? _nameOf(String word, String prefix) {
  if (!word.startsWith(prefix)) return null;
  var end = word.length;
  while (end > prefix.length && _closing.contains(word[end - 1])) {
    end--;
  }
  return end == prefix.length ? null : word.substring(prefix.length, end);
}

/// What may follow a tag without being part of its name.
const Set<String> _closing = {',', '.', ';', ':', '!', '?', ')'};

final RegExp _word = RegExp(r'\S+');

final RegExp _space = RegExp(r'\s');

bool _isSpace(String character) => _space.hasMatch(character);
