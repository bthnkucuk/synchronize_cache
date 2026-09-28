import 'package:docs_example/core/seo/description.dart';
import 'package:flutter_test/flutter_test.dart';

/// `asDescription`: what a description is cut to — at build time for the
/// docs' manifest, at run time for a search's.
void main() {
  test('a short text is only collapsed: one space between words, none '
      'around', () {
    expect(
      asDescription('  Read   locally.\n Sync\twhen ready. '),
      'Read locally. Sync when ready.',
    );
  });

  test('a text of exactly the limit is kept whole', () {
    final text = 'a' * maxDescriptionLength;
    expect(asDescription(text), text);
  });

  test('a long text is cut after its last whole sentence that fits, when '
      'that says enough', () {
    const text =
        'Conflicts are inevitable in offline-first systems. Two devices edit '
        'the same record, both go online, and the server has to figure out '
        'whose version wins. This library handles conflicts on the client.';
    expect(
      asDescription(text),
      'Conflicts are inevitable in offline-first systems. Two devices edit '
      'the same record, both go online, and the server has to figure out '
      'whose version wins.',
    );
  });

  test('without such a sentence it is cut at the end of a word, with an '
      'ellipsis counted in the limit', () {
    final text = '${'word ' * 40}end';
    final description = asDescription(text);
    expect(description.length, lessThanOrEqualTo(maxDescriptionLength));
    expect(description, endsWith('word…'));
    expect(description, isNot(contains('  ')));
  });

  test('a cut never ends on a comma, a colon or a dash', () {
    final description = asDescription(
      'one, two, three — ${'four, ' * 30}five',
      max: 40,
    );
    expect(description, endsWith('four…'));
  });

  test('one word longer than the limit is cut where the limit ends', () {
    expect(asDescription('x' * 200, max: 10), '${'x' * 9}…');
  });

  test('a short first sentence is not enough: the cut goes on to a word', () {
    final description = asDescription(
      'Short one. ${'and then a much longer tail of words ' * 6}',
    );
    expect(description, startsWith('Short one. and then'));
    expect(description, endsWith('…'));
  });
}
