// What a reader types is text, not syntax — the security pass of 2026-10-02
// went through the shapes FTS5 and LIKE read as syntax, the characters a
// string cannot carry everywhere, and a query far longer than any reader
// types: none is an error, and none is slow.
import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';

void main() {
  late TestDatabase db;
  late SearchEngine<TestDatabase> search;

  setUp(() async {
    db = openDatabase();
    search = engineFor(db, tables: [db.notes]);
    await search.start(userId: 'u1');
    await putNote(
      db,
      id: 'n1',
      title: 'minus-sign caret^ colon: 100% under_score',
    );
    await putNote(db, id: 'n2', title: 'quote " and NUL \u0000 inside');
    await search.indexNow();
  });

  for (final query in [
    '-minus',
    'NOT minus',
    '^caret',
    'title:minus',
    '{title}: minus',
    'title : minus',
    '* minus',
    '"',
    '""',
    '"""',
    '(',
    ')',
    'NEAR(minus caret, 2)',
    'minus AND',
    "' OR 1=1 --",
    '%',
    '_',
    '\\',
    'NUL \u0000 inside',
    '\u0000',
    'mi\u0000nus',
    'minus\u0000',
    '"NUL \u0000 inside"',
    '"\u0000\u0000\u0000"',
    '\uFEFFminus',
    'min\uFEFFus',
    '"\uFEFFminus"',
    '\uD800',
  ]) {
    test(
      '${Uri.encodeComponent(query)} is searched for, not interpreted',
      () async {
        await expectLater(
          search.search(SearchQuery(text: query)),
          completion(isA<SearchResults>()),
        );
      },
    );
  }

  test(
    'a percent sign is a percent sign: it does not match everything',
    () async {
      final results = await search.search(const SearchQuery(text: '100%'));

      expect([for (final hit in results.hits) hit.id], ['n1']);
    },
  );

  test('a NUL in a word ends nothing a reader meant: it is dropped', () async {
    for (final query in ['mi\u0000nus', 'minus\u0000', '"minus\u0000-sign"']) {
      final results = await search.search(SearchQuery(text: query));

      expect(
        [for (final hit in results.hits) hit.id],
        ['n1'],
        reason: Uri.encodeComponent(query),
      );
    }
  });

  test('a byte order mark is whitespace, at the start of a query and inside '
      'it', () async {
    for (final query in ['\uFEFFminus', 'minus\uFEFFcaret']) {
      final results = await search.search(SearchQuery(text: query));

      expect(
        [for (final hit in results.hits) hit.id],
        ['n1'],
        reason: Uri.encodeComponent(query),
      );
    }
  });

  test('ten thousand characters are answered, and quickly — one word '
      'repeated, or two thousand different ones', () async {
    for (final words in [
      List.filled(2000, 'minus'),
      [for (var i = 0; i < 2000; i++) 'w${i.toRadixString(36)}x'],
    ]) {
      final clock = Stopwatch()..start();
      final results = await search.search(SearchQuery(text: words.join(' ')));

      expect(results, isA<SearchResults>());
      expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    }
  });
}
