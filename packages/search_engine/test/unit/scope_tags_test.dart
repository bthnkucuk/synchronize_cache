import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

/// The channels of the example's messages.
const _channels = ['duyurular', 'destek', 'random', 'genel'];

ScopeTags _parse(String text) => parseScopeTags(text, _channels);

ScopeTags _tags(String text, [Set<String> scopes = const {}]) =>
    ScopeTags(text: text, scopes: scopes);

void main() {
  group('a tag', () {
    test('that names a known scope leaves the text and names the scope', () {
      expect(_parse('#duyurular sunucu'), _tags('sunucu', {'duyurular'}));
    });

    test('is a word that starts with the prefix, wherever it stands', () {
      expect(_parse('sunucu #random çöktü'), _tags('sunucu çöktü', {'random'}));
      expect(
        _parse('sunucu#random'),
        _tags('sunucu#random'),
        reason: 'inside a word it is no tag',
      );
    });

    test('is named without the punctuation that closes it', () {
      expect(_parse('#random, sunucu'), _tags('sunucu', {'random'}));
      expect(
        _parse('sunucu (bkz. #destek)'),
        _tags('sunucu (bkz.', {'destek'}),
      );
      expect(_parse('#genel!? #random:'), _tags('', {'genel', 'random'}));
    });

    test('matches whatever its case, and gives the scope as it is known', () {
      expect(_parse('#Destek sunucu'), _tags('sunucu', {'destek'}));
      expect(_parse('#DUYURULAR'), _tags('', {'duyurular'}));
      expect(
        parseScopeTags('#duyurular', ['Duyurular']),
        _tags('', {'Duyurular'}),
      );
    });

    test('with Turkish letters matches through their lower case', () {
      expect(
        parseScopeTags('#Çağrı merkezi', ['çağrı']),
        _tags('merkezi', {'çağrı'}),
      );
      expect(
        parseScopeTags('#ŞUBE sorunu', ['şube']),
        _tags('sorunu', {'şube'}),
      );
    });

    test('in capitals cannot reach a dotless ı: I lowers to i — the limit of '
        'toLowerCase', () {
      expect(parseScopeTags('#ILIK', ['ılık']), _tags('#ILIK'));
      expect(parseScopeTags('#ılık', ['ılık']), _tags('', {'ılık'}));
    });

    test('that names nothing known is text, exactly as it was typed', () {
      expect(_parse('#nosuch sunucu'), _tags('#nosuch sunucu'));
      expect(_parse('sunucu  #Nosuch, '), _tags('sunucu  #Nosuch, '));
    });

    test('of nothing but the prefix is text', () {
      expect(_parse('# sunucu'), _tags('# sunucu'));
      expect(_parse('sunucu #'), _tags('sunucu #'));
      expect(_parse('#, sunucu'), _tags('#, sunucu'));
    });

    test('named twice is one scope, and both leave the text', () {
      expect(_parse('#random sunucu #Random'), _tags('sunucu', {'random'}));
    });

    test('names both of two known scopes that differ in case alone', () {
      expect(
        parseScopeTags('#random', ['Random', 'random']),
        _tags('', {'Random', 'random'}),
      );
    });
  });

  group('the text left behind', () {
    test('keeps one run of whitespace where a tag stood between two words', () {
      expect(
        _parse('sunucu   #random  çöktü'),
        _tags('sunucu  çöktü', {'random'}),
      );
      expect(
        _parse('sunucu #random #destek çöktü'),
        _tags('sunucu çöktü', {'random', 'destek'}),
      );
    });

    test('keeps a trailing space, which says the word before it is whole', () {
      expect(_parse('sunucu #random '), _tags('sunucu ', {'random'}));
      expect(_parse('sunucu #random'), _tags('sunucu', {'random'}));
    });

    test('is empty when there was nothing but tags', () {
      expect(_parse('#random #destek '), _tags('', {'random', 'destek'}));
    });

    test('is what was typed when no tag named anything', () {
      expect(_parse('  sunucu  çöktü '), _tags('  sunucu  çöktü '));
      expect(_parse(''), _tags(''));
    });
  });

  test('a prefix of its own is a tag of its own', () {
    expect(
      parseScopeTags('in:random sunucu', _channels, prefix: 'in:'),
      _tags('sunucu', {'random'}),
    );
    expect(
      parseScopeTags('#random sunucu', _channels, prefix: 'in:'),
      _tags('#random sunucu'),
    );
  });

  test('an empty prefix is refused: every word would be a tag', () {
    expect(
      () => parseScopeTags('random', _channels, prefix: ''),
      throwsArgumentError,
    );
  });

  test('ScopeTags are equal whatever order their scopes came in', () {
    expect(_tags('x', {'a', 'b'}), _tags('x', {'b', 'a'}));
    expect(_tags('x', {'a', 'b'}).hashCode, _tags('x', {'b', 'a'}).hashCode);
    expect(_tags('x', {'a'}), isNot(_tags('x', {'a', 'b'})));
    expect(_tags('x'), isNot(_tags('y')));
  });
}
