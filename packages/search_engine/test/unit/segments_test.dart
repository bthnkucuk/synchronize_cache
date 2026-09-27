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
  });
}
