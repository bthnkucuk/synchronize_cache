// What a reader types and what the index holds are not the same string.
// `trigram remove_diacritics 1` folds accents (é, ş, ğ, ő, ά's vowel) by
// itself; letters that stand on their own (ı, ł, ø, ß, ά, ё) it does not,
// and those are what the query side carries. The stored text never changes,
// which is why every test here also looks at the highlight.
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/internal/fts_query.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/models/search_document.dart';
import 'package:search_engine/src/models/search_write.dart';
import 'package:test/test.dart';

import 'support/harness.dart';
import 'support/test_database.dart';

void main() {
  group('the typed text as a match expression', () {
    String matchOf(String text) => FtsQuery(
      query: SearchQuery(text: text),
      userId: 'u1',
      kind: 'notes',
      branches: const [
        (table: 'global_search__notes__u7531__g0', generation: 0, scope: 'u1'),
      ],
      terms: searchableTerms(const QueryFolding(), text),
      config: const SearchConfig(),
    ).match;

    test('a word is a prefix, and a trailing space asks for the word', () {
      expect(matchOf('meet'), equals('("meet"*)'));
      expect(matchOf('meet '), equals('("meet")'));
    });

    test('a quoted phrase is one term, and the punctuation that closes a '
        'word is none of it', () {
      expect(matchOf('"new york"'), equals('("new york"*)'));
      expect(matchOf('(york), city!'), equals('("york"*) AND ("city"*)'));
    });
  });

  group('the words of a query', () {
    test('a phrase in quotes is one word, its spaces one space', () {
      expect(
        queryWords('say "new  york" now'),
        equals(['say', 'new york', 'now']),
      );
      expect(queryWords('“new york”'), equals(['new york']));
      expect(queryWords('„new york“'), equals(['new york']));
      expect(
        queryWords('"york,"'),
        equals(['york,']),
        reason: 'inside quotes, what was typed is what is searched for',
      );
    });

    test('punctuation that closes a word is not part of it', () {
      expect(queryWords('york, (city)! new-york?'), [
        'york',
        'city',
        'new-york',
      ]);
      expect(
        queryWords('"new york'),
        equals(['new', 'york']),
        reason: 'a quote without its pair goes',
      );
      expect(queryWords('node.js e.g. a:b'), equals(['node.js', 'e.g', 'a:b']));
      expect(queryWords('... !!! "'), isEmpty);
    });

    test('a NUL is dropped, and a byte order mark separates words', () {
      expect(queryWords('mi\u0000nus'), equals(['minus']));
      expect(queryWords('"new\u0000 york"'), equals(['new york']));
      expect(queryWords('\u0000 "\u0000"'), isEmpty);
      expect(queryWords('\uFEFFnew\uFEFFyork'), equals(['new', 'york']));
      expect(isTooShort('a\u0000b\u0000', 3), isTrue, reason: 'as short as ab');
    });

    test('is what decides whether a query is too short', () {
      expect(isTooShort('ab,', 3), isTrue, reason: 'as short as "ab"');
      expect(isTooShort('"ab"', 3), isTrue);
      expect(isTooShort('"a b"', 3), isFalse, reason: 'three characters');
    });
  });

  group('QueryFolding', () {
    test('a query with nothing special is one spelling', () {
      const folding = QueryFolding();

      expect(folding.terms('meeting').single.variants, equals(['meeting']));
    });

    test('a special letter always tries its plain form, configured or '
        'not', () {
      const folding = QueryFolding();

      expect(
        folding.terms('straße').single.variants,
        equals(['straße', 'strasse']),
      );
      // `ğ` is left to the tokenizer, which folds it at match time.
      expect(folding.terms('ığdır').single.variants, contains('iğdir'));
    });

    test('plain letters only turn into special ones where an app asked', () {
      expect(
        const QueryFolding().terms('igdir').single.variants,
        equals(['igdir']),
      );
      expect(
        const QueryFolding(foldings: {SearchFolding.turkish})
            .terms('igdir')
            .single
            .variants,
        contains('igdır'),
      );
    });

    test('expansion is per term, so two short words stay cheap', () {
      final terms = const QueryFolding(foldings: {SearchFolding.turkish})
          .terms('sinif kisim');

      expect(terms.map((t) => t.term), equals(['sinif', 'kisim']));
      // Two i's per term: four spellings each, not sixteen for the pair.
      expect(terms.first.variants, hasLength(4));
      expect(terms.first.variants, contains('sınıf'));
      expect(terms.last.variants, contains('kısım'));
    });

    test('a long word cannot explode: the cap stops the expansion', () {
      final variants = const QueryFolding(foldings: {SearchFolding.turkish})
          .terms('iiiiiiii')
          .single
          .variants;

      expect(variants, hasLength(lessThanOrEqualTo(16)));
      expect(
        variants,
        contains('ııııiiii'),
        reason: 'the leftmost positions are the ones that are expanded',
      );
    });

    test('a plain letter that stands for several special ones branches into '
        'all of them', () {
      final variants = const QueryFolding(
        foldings: {SearchFolding.southSlavic, SearchFolding.icelandic},
      ).terms('dan').single.variants;

      expect(variants, containsAll(<String>['dan', 'đan', 'ðan']));
    });

    test('an app can add spellings of its own', () {
      final folding = QueryFolding(extra: (term) => ['${term}s', term]);

      final variants = folding.terms('meeting').single.variants;
      expect(variants, containsAll(<String>['meeting', 'meetings']));
      expect(
        variants,
        hasLength(2),
        reason: 'a variant equal to the term adds nothing',
      );
    });

    test('an apostrophe tries its typographic spellings, whichever one was '
        'typed', () {
      const folding = QueryFolding();

      expect(
        folding.terms("don't").single.variants,
        unorderedEquals(["don't", 'don’t', 'don‘t']),
      );
      expect(
        folding.terms('don’t').single.variants,
        containsAll(<String>["don't", 'don’t']),
      );
    });

    test('case is folded the way the tokenizer folds it', () {
      expect(QueryFolding.foldCase('İSTANBUL'), equals('istanbul'));
      expect(QueryFolding.foldCase('IĞDIR'), equals('iğdir'));
    });
  });

  group('what the index finds', () {
    late TestDatabase db;

    Future<DriftFtsSearchTransport> indexOf(
      Map<String, String> titles, {
      SearchConfig config = const SearchConfig(),
    }) async {
      final index = DriftFtsSearchTransport(db, config: config);
      await index.prepare({'notes'}, userId: 'u1');
      await index.writeAll([
        for (final MapEntry(key: id, value: title) in titles.entries)
          SearchUpsert(
            SearchDocument(
              originalId: id,
              userId: 'u1',
              kind: 'notes',
              title: title,
              description: '',
              content: '',
            ),
            keepContent: false,
          ),
      ]);
      return index;
    }

    setUp(() {
      db = openDatabase();
    });

    Future<List<String>> found(
      DriftFtsSearchTransport index,
      String query,
    ) async {
      final results = await index.search(
        SearchQuery(text: query),
        userId: 'u1',
        kinds: const ['notes'],
      );
      return [for (final hit in results.hits) hit.id];
    }

    test('accents are folded by the tokenizer, both ways', () async {
      final index = await indexOf({
        'sehir': 'şehir',
        'cagri': 'ÇAĞRI',
        'ogrenci': 'Öğrenci',
        'istanbul': 'İstanbul',
      });

      for (final (query, id) in [
        ('sehir', 'sehir'),
        ('şehir', 'sehir'),
        ('cagri', 'cagri'),
        ('çağrı', 'cagri'),
        ('ogrenci', 'ogrenci'),
        ('öğrenci', 'ogrenci'),
        ('istanbul', 'istanbul'),
        ('İstanbul', 'istanbul'),
      ]) {
        expect(await found(index, query), equals([id]), reason: query);
      }
    });

    test('a hit keeps the glyphs it was written with', () async {
      final index = await indexOf({'sehir': 'büyük şehir'});

      final results = await index.search(
        const SearchQuery(text: 'sehir'),
        userId: 'u1',
        kinds: const ['notes'],
      );

      final hit = results.hits.single;
      expect(hit.plainTitle, equals('büyük şehir'));
      expect(
        hit.title.where((segment) => segment.isMatch).map((s) => s.text),
        equals(['şehir']),
        reason: 'the match keeps the glyphs it was written with',
      );
    });

    test('Turkish dotless ı, which no tokenizer folds', () async {
      final index = await indexOf({
        'igdir': 'Iğdır',
        'sinif': 'Sınıf kısım',
      }, config: const SearchConfig(foldings: {SearchFolding.turkish}));

      expect(await found(index, 'igdir'), equals(['igdir']));
      expect(await found(index, 'ığdır'), equals(['igdir']));
      expect(await found(index, 'IĞDIR'), equals(['igdir']));
      expect(await found(index, 'sinif kisim'), equals(['sinif']));
    });

    test('German ß', () async {
      final index = await indexOf({
        'strasse': 'Straße',
        'grosser': 'größer',
      }, config: const SearchConfig(foldings: {SearchFolding.german}));

      expect(await found(index, 'strasse'), equals(['strasse']));
      expect(await found(index, 'straße'), equals(['strasse']));
      expect(await found(index, 'grosser'), equals(['grosser']));
      expect(await found(index, 'größer'), equals(['grosser']));
    });

    test('Polish ł', () async {
      final index = await indexOf({
        'lodz': 'Łódź',
      }, config: const SearchConfig(foldings: {SearchFolding.polish}));

      expect(await found(index, 'lodz'), equals(['lodz']));
      expect(await found(index, 'łódź'), equals(['lodz']));
    });

    test('Nordic ø and æ', () async {
      final index = await indexOf({
        'smorrebrod': 'smørrebrød',
        'aero': 'Ærø',
      }, config: const SearchConfig(foldings: {SearchFolding.nordic}));

      expect(await found(index, 'smorrebrod'), equals(['smorrebrod']));
      expect(await found(index, 'smørrebrød'), equals(['smorrebrod']));
      expect(await found(index, 'aero'), equals(['aero']));
      expect(await found(index, 'ærø'), equals(['aero']));
    });

    test('Greek tonos', () async {
      final index = await indexOf({
        'ellada': 'Ελλάδα',
      }, config: const SearchConfig(foldings: {SearchFolding.greek}));

      expect(await found(index, 'ελλαδα'), equals(['ellada']));
      expect(await found(index, 'Ελλάδα'), equals(['ellada']));
    });

    test('Russian ё', () async {
      final index = await indexOf({
        'elka': 'ёлка',
      }, config: const SearchConfig(foldings: {SearchFolding.cyrillic}));

      expect(await found(index, 'елка'), equals(['elka']));
      expect(await found(index, 'ёлка'), equals(['elka']));
    });

    test('a phrase in quotes finds the words together, and only '
        'together', () async {
      final index = await indexOf({
        'together': 'New York city',
        'apart': 'York is new',
        'comma': 'new, york',
      });

      expect(await found(index, '"new york"'), equals(['together']));
      expect(
        await found(index, '“new york”'),
        equals(['together']),
        reason: 'what a phone types for quotes',
      );
      expect(
        await found(index, 'new york'),
        unorderedEquals(['together', 'apart', 'comma']),
        reason: 'without quotes every word is on its own',
      );
    });

    test('punctuation that closes a word is not searched for', () async {
      final index = await indexOf({'york': 'New York', 'paris': 'Paris'});

      for (final query in ['york,', 'york.', '(york)', 'york!?', '"york']) {
        expect(await found(index, query), equals(['york']), reason: query);
      }
    });

    test('an apostrophe finds its typographic twin, and marks it', () async {
      final index = await indexOf({
        'straight': "I don't know",
        'curly': 'I don’t know',
      });

      expect(
        await found(index, "don't"),
        unorderedEquals(['straight', 'curly']),
      );
      expect(
        await found(index, 'don’t'),
        unorderedEquals(['straight', 'curly']),
        reason: 'what iOS types for an apostrophe',
      );
      final results = await index.search(
        const SearchQuery(text: "don't"),
        userId: 'u1',
        kinds: const ['notes'],
      );
      final curly = results.hits.firstWhere((hit) => hit.id == 'curly');
      expect(
        curly.title.where((segment) => segment.isMatch).map((s) => s.text),
        equals(['don’t']),
      );
    });

    test('a special letter finds the plain text with nothing '
        'configured', () async {
      final index = await indexOf({'strasse': 'Strasse'});

      expect(await found(index, 'straße'), equals(['strasse']));
    });

    test('spellings an app supplies are used as well', () async {
      final index = await indexOf(
        {'sondag': 'Søndag'},
        // What an app's own folding table gives, next to the built-in ones.
        config: SearchConfig(
          queryVariants: (term) => [term.replaceAll('o', 'ø')],
        ),
      );

      expect(await found(index, 'sondag'), equals(['sondag']));
    });
  });
}
