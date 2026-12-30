// Marking in Dart what the index matched: on the folded text, with the
// glyphs of the original, the way FTS5's highlight() marked it before.
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/internal/segments.dart';
import 'package:test/test.dart';

List<String> marked(List<SearchSegment> segments) => [
  for (final segment in segments)
    if (segment.isMatch) segment.text,
];

String plain(List<SearchSegment> segments) =>
    segments.map((segment) => segment.text).join();

/// Whether no segment holds half a character: every leading surrogate
/// followed by a trailing one, every trailing one preceded by a leading one.
bool wholeCharacters(List<SearchSegment> segments) => segments.every((segment) {
  final text = segment.text;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    final leading = unit >= 0xD800 && unit <= 0xDBFF;
    final trailing = unit >= 0xDC00 && unit <= 0xDFFF;
    if (leading) {
      if (i + 1 == text.length) return false;
      final next = text.codeUnitAt(++i);
      if (next < 0xDC00 || next > 0xDFFF) return false;
    } else if (trailing) {
      return false;
    }
  }
  return true;
});

void main() {
  const turkish = QueryFolding(foldings: {SearchFolding.turkish});

  group('foldedVariants', () {
    test('folds every spelling once, like the index', () {
      final variants = foldedVariants(turkish.terms('Şehir ışık'));

      expect(variants, containsAll(['sehir', 'isik', 'ısık', 'ısik', 'isık']));
      expect(variants.toSet(), hasLength(variants.length));
    });
  });

  group('markVariants', () {
    test('marks an accented word for its plain spelling, glyphs kept', () {
      final segments = markVariants('büyük Şehir', ['sehir']);

      expect(plain(segments), equals('büyük Şehir'));
      expect(marked(segments), equals(['Şehir']));
    });

    test('marks every occurrence, inside words and across a space', () {
      final segments = markVariants('foxes and more foxes; fox', ['fox']);

      expect(marked(segments), equals(['fox', 'fox', 'fox']));
      expect(markVariants('an ox', ['n o']).map((s) => s.isMatch), [
        false,
        true,
        false,
      ]);
    });

    test('overlapping spellings merge into one mark', () {
      final segments = markVariants('isısı', ['isı', 'ısı']);

      expect(marked(segments), equals(['isısı']));
    });

    test('text without a match is one unmarked segment', () {
      expect(markVariants('nothing here', ['fox']), [
        const SearchSegment('nothing here'),
      ]);
      expect(markVariants('', ['fox']), isEmpty);
    });
  });

  group('snippetOf', () {
    final content = '${'padding ' * 60}rhubarb${' padding' * 60}';

    test('is empty when the content does not match', () {
      expect(snippetOf(content, ['fox'], tokens: 32), isEmpty);
      expect(snippetOf('', ['rhubarb'], tokens: 32), isEmpty);
    });

    test('shows about as many characters as tokens around the first match, '
        'with ellipses where it was cut', () {
      final snippet = snippetOf(content, ['rhubarb'], tokens: 32);

      expect(marked(snippet), equals(['rhubarb']));
      expect(snippet.first, equals(const SearchSegment('…')));
      expect(snippet.last, equals(const SearchSegment('…')));
      // The window: the tokens plus the two characters a trigram overlaps.
      expect(plain(snippet).length, equals(34 + 2));
    });

    test('a short content is shown whole, without ellipses', () {
      final snippet = snippetOf('a rhubarb pie', ['rhubarb'], tokens: 32);

      expect(plain(snippet), equals('a rhubarb pie'));
      expect(marked(snippet), equals(['rhubarb']));
    });

    test('a match at the end keeps the window inside the content', () {
      final snippet = snippetOf('${'x' * 100}rhubarb', ['rhubarb'], tokens: 32);

      expect(plain(snippet), equals('…${'x' * 27}rhubarb'));
      expect(marked(snippet), equals(['rhubarb']));
    });

    group('never cuts an emoji in two', () {
      test('at the start of the window: it takes the whole emoji', () {
        // 60 code units of emoji: the window would start at the 49th, the
        // second half of one.
        final snippet = snippetOf('${'😀' * 30}rhubarb${'y' * 100}', [
          'rhubarb',
        ], tokens: 32);

        expect(wholeCharacters(snippet), isTrue);
        expect(plain(snippet), startsWith('…😀'));
        expect(marked(snippet), equals(['rhubarb']));
      });

      test('at the end of the window: it takes the whole emoji', () {
        final snippet = snippetOf('${'x' * 100}rhubarb ${'😀' * 30}', [
          'rhubarb',
        ], tokens: 32);

        expect(wholeCharacters(snippet), isTrue);
        expect(plain(snippet), endsWith('😀…'));
      });

      test('and says nothing was cut where the whole emoji reaches the '
          'start of the content', () {
        // The window would start at the second half of the first emoji.
        final snippet = snippetOf('😀${'x' * 10}rhubarb${'y' * 100}', [
          'rhubarb',
        ], tokens: 32);

        expect(plain(snippet), startsWith('😀x'));
        expect(snippet.first.text, isNot(equals('…')));
      });

      test('wherever the window falls among them', () {
        for (var lead = 0; lead < 40; lead++) {
          for (final content in [
            '${'😀' * 40}${'x' * lead}rhubarb${'😀' * 40}',
            '${'x' * lead}${'😀' * 40}rhubarb ${'👍🏽' * 40}',
          ]) {
            final snippet = snippetOf(content, ['rhubarb'], tokens: 32);
            expect(wholeCharacters(snippet), isTrue, reason: content);
            expect(marked(snippet), equals(['rhubarb']), reason: content);
          }
        }
      });

      test('nor does a mark, which begins and ends where a spelling '
          'does', () {
        final segments = markVariants('fox 😀🦊 fox', ['😀🦊', 'fox']);

        expect(wholeCharacters(segments), isTrue);
        expect(marked(segments), equals(['fox', '😀🦊', 'fox']));
        expect(
          wholeCharacters(snippetOf('😀 fox 😀', ['fox'], tokens: 1)),
          isTrue,
        );
      });
    });

    test('finds the earliest match across 4096-unit chunk boundaries', () {
      // Place a longer match starting at 4093 (straddling 4096) and a shorter
      // variant at 4094 inside the overlap so the earlier start must win.
      final content = '${'a' * 4093}rhubarb${'b' * 5000}';
      final snippet = snippetOf(content, ['hub', 'rhubarb'], tokens: 32);

      expect(marked(snippet), equals(['rhubarb']));
      expect(snippet.first, equals(const SearchSegment('…')));
      expect(snippet.last, equals(const SearchSegment('…')));
    });

    test('marks variants straddling the window start and end boundaries', () {
      // Window of 34 chars around 'target'; place 'abcdef' straddling both
      // window edges so partial matches inside the window are still marked.
      final content =
          '${'x' * 50}abcdef${'y' * 8}target${'z' * 14}abcdef${'w' * 50}';
      final snippet = snippetOf(content, ['target', 'abcdef'], tokens: 32);
      final joined = plain(snippet);

      expect(joined, startsWith('…'));
      expect(joined, endsWith('…'));
      expect(marked(snippet), contains('target'));
      // Partial leading/trailing overlap of 'abcdef' is highlighted inside the
      // window just as a full-document mark scan would highlight it.
      expect(snippet.where((s) => s.isMatch).length, greaterThanOrEqualTo(2));
    });

    test('handles large documents with Turkish diacritics accurately', () {
      final large = '${'dolgu metni ' * 15000}Büyük Şehir Işığı${' son' * 200}';
      final variants = foldedVariants(turkish.terms('sehir'));
      final snippet = snippetOf(large, variants, tokens: 32);

      expect(marked(snippet), equals(['Şehir']));
      expect(plain(snippet), contains('Büyük Şehir Işığı'));
    });
  });
}
