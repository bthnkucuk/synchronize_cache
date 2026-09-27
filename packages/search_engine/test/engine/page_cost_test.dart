// What a page of results costs on an index the size of a big app, for the
// worst kind of query: three letters that match half of everything. The
// assertions compare statement shapes and side-by-side timings, never a
// number of milliseconds.
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/internal/fts_query.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/internal/segments.dart';
import 'package:search_engine/src/internal/sql_statement.dart';
import 'package:test/test.dart';

import '../support/cost.dart';
import '../support/harness.dart';
import '../support/test_database.dart';

const _rows = 100000;

void main() {
  late TestDatabase db;

  setUp(() async {
    db = openDatabase();
    await fillIndex(db, rows: _rows);
  });

  FtsQuery plan({SearchSort sort = SearchSort.relevance}) => FtsQuery(
    query: SearchQuery(text: 'ısı', sort: sort),
    userId: 'u1',
    kind: 'notes',
    branches: const [
      (table: 'global_search__notes__u7531__g0', generation: 0, scope: 'u1'),
    ],
    terms: searchableTerms(
      const QueryFolding(foldings: {SearchFolding.turkish}),
      'ısı',
    ),
    config: const SearchConfig(foldings: {SearchFolding.turkish}),
  );

  /// The FTS5 subquery of [page]: everything between `FROM (` and `) m`.
  String matchOf(Statement page) => page.sql.substring(
    page.sql.indexOf('FROM (') + 'FROM ('.length,
    page.sql.indexOf(') m '),
  );

  /// [page] over a twin of the table that carries the `user_id UNINDEXED`
  /// column a single table for every user had, with the owner checked on it
  /// inside the match — what the page ran before there was one table per
  /// user, and why the document tables hold no such column now.
  Future<Statement> ownerInsideTheMatch(Statement page) async {
    final table = plan().branches.single.table;
    final twin = '${table}_with_owner';
    await db.customStatement(
      'CREATE VIRTUAL TABLE IF NOT EXISTS $twin USING fts5(user_id UNINDEXED, '
      "title, description, content, tokenize = 'trigram remove_diacritics 1')",
    );
    await db.customStatement(
      'INSERT INTO $twin (rowid, user_id, title, description, content) '
      "SELECT rowid, 'u1', title, description, content FROM $table",
    );
    return (
      sql: page.sql
          .replaceAll(table, twin)
          .replaceFirst('bm25($twin, ', 'bm25($twin, 0.0, ')
          .replaceFirst(
            'MATCH ?) m ',
            "MATCH ? AND (user_id = ? OR user_id = '')) m ",
          ),
      variables: [
        ...page.variables.sublist(0, 3), // the count's match; owner, match
        Variable.withString('u1'),
        ...page.variables.sublist(3),
      ],
    );
  }

  Future<(List<int> rowids, int total)> read(Statement page) async {
    final rows = await db
        .customSelect(page.sql, variables: page.variables)
        .get();
    return (
      [for (final row in rows) row.read<int>('fts_rowid')],
      rows.first.read<int>('total'),
    );
  }

  /// Both statements answer with the same rows, in the same order, and the
  /// same total.
  Future<void> expectSameAnswer(Statement a, Statement b) async {
    final (rowsA, totalA) = await read(a);
    final (rowsB, totalB) = await read(b);
    expect(rowsA, equals(rowsB));
    expect(totalA, equals(totalB));
  }

  test("the owner is the table's, and the lookup row is found by rowid — "
      'nothing is checked on an FTS5 column', () async {
    final page = plan().page();

    expect(
      matchOf(page),
      isNot(contains('user_id')),
      reason: 'a filter on an UNINDEXED column reads every matching row',
    );
    expect(page.sql, contains('l.id = m.rowid'));
  });

  test('at $_rows documents a page costs less than with the owner checked '
      'inside the match, and answers the same', () async {
    final page = plan().page();
    final before = await ownerInsideTheMatch(page);

    await expectSameAnswer(page, before);
    final (now, then) = await compareMedians(
      () => run(db, page),
      () => run(db, before),
    );

    expect(now, lessThan(then));
    // Information only.
    // ignore: avoid_print
    print(
      'a page of "ısı" at ${(await read(page)).$2} matches: owner on the '
      'lookup row ${now.inMicroseconds / 1000} ms, owner inside the match '
      '${then.inMicroseconds / 1000} ms',
    );
  });

  test('a page by recency computes no rank', () async {
    final page = plan(sort: SearchSort.recency).page();

    expect(matchOf(page), isNot(contains('bm25(')));
    expect(page.sql, contains('ORDER BY l.updated_at_ms DESC'));
  });

  test('at $_rows documents a page by recency costs less than one that '
      'ranks every match for a tiebreaker', () async {
    final page = plan(sort: SearchSort.recency).page();
    final ranked = plan().page();
    // What a recency page ran before: the ranked match, ordered by date
    // with the rank as the tiebreaker.
    final before = (
      sql: ranked.sql.replaceFirst(
        'ORDER BY m.rank, l.updated_at_ms DESC',
        'ORDER BY l.updated_at_ms DESC, m.rank',
      ),
      variables: ranked.variables,
    );
    expect(before.sql, isNot(equals(ranked.sql)));

    await expectSameAnswer(page, before);
    final (now, then) = await compareMedians(
      () => run(db, page),
      () => run(db, before),
    );

    expect(now, lessThan(then));
    // Information only.
    // ignore: avoid_print
    print(
      'a page by recency at ${(await read(page)).$2} matches: without a rank '
      '${now.inMicroseconds / 1000} ms, ranked for the tiebreaker '
      '${then.inMicroseconds / 1000} ms',
    );
  });

  /// FTS5's own marking of the page — what the package ran before it marked
  /// in Dart: `highlight()` and `snippet()` under the same MATCH, which walk
  /// the whole match again for every rowid they are asked about.
  Statement fts5Highlights(FtsQuery plan, List<int> rowids) => (
    sql:
        'SELECT rowid AS fts_rowid, '
        "highlight(${plan.branches.single.table}, 0, '<', '>') AS title, "
        "highlight(${plan.branches.single.table}, 1, '<', '>') AS description, "
        "snippet(${plan.branches.single.table}, 2, '<', '>', '…', 32) AS snippet "
        'FROM ${plan.branches.single.table} WHERE ${plan.branches.single.table} MATCH ? '
        'AND rowid IN (${List.filled(rowids.length, '?').join(', ')})',
    variables: [
      Variable.withString(plan.match),
      for (final rowid in rowids) Variable.withInt(rowid),
    ],
  );

  /// The marked words of a `<`/`>` marked-up string.
  List<String> markedIn(String marked) => [
    for (final m in RegExp('<([^>]*)>').allMatches(marked)) m.group(1)!,
  ];

  List<String> markedOf(List<SearchSegment> segments) => [
    for (final segment in segments)
      if (segment.isMatch) segment.text,
  ];

  test(
    'the page is marked from its text, read by rowid without a match',
    () async {
      final page = plan().page();
      final rows = await db
          .customSelect(page.sql, variables: page.variables)
          .get();
      final rowids = [for (final row in rows) row.read<int>('fts_rowid')];
      final texts = plan().texts(plan().branches.single, rowids);
      expect(texts.sql, isNot(contains('MATCH')));
      // FTS5 says how it reads a virtual table in its index string: `=` is a
      // lookup by rowid, `M` would be a match.
      final steps = (await planOf(db, texts)).join(' | ');
      expect(steps, contains('INDEX 0:='));
      expect(steps, isNot(contains(':M')));
    },
  );

  test('at $_rows documents marking a page in Dart costs a fraction of '
      "FTS5's highlight, and marks the same words", () async {
    final plan0 = plan();
    final page = plan0.page();
    final rows = await db
        .customSelect(page.sql, variables: page.variables)
        .get();
    final rowids = [for (final row in rows) row.read<int>('fts_rowid')];
    final variants = foldedVariants(plan0.terms);
    final theirs = fts5Highlights(plan0, rowids);
    final texts = plan0.texts(plan0.branches.single, rowids);

    // The same words marked, row by row.
    final marked = {
      for (final row
          in await db
              .customSelect(theirs.sql, variables: theirs.variables)
              .get())
        row.read<int>('fts_rowid'): row,
    };
    final text = {
      for (final row
          in await db.customSelect(texts.sql, variables: texts.variables).get())
        row.read<int>('fts_rowid'): row,
    };
    for (final rowid in rowids) {
      for (final column in ['title', 'description']) {
        expect(
          markedOf(markVariants(text[rowid]!.read<String>(column), variants)),
          equals(markedIn(marked[rowid]!.read<String>(column))),
          reason: '$column of rowid $rowid',
        );
      }
      // The snippet's window is chosen differently (the first match instead
      // of the busiest one); the words it marks are the query's either way.
      final theirsSnippet = markedIn(marked[rowid]!.read<String>('snippet'));
      final ours = markedOf(
        snippetOf(text[rowid]!.read<String>('content'), variants, tokens: 32),
      );
      expect(
        ours.isEmpty,
        equals(theirsSnippet.isEmpty),
        reason: 'rowid $rowid',
      );
      for (final word in ours) {
        expect(variants, contains(word.toLowerCase()), reason: 'rowid $rowid');
      }
    }

    final (now, then) = await compareMedians(() async {
      final rows = await db
          .customSelect(texts.sql, variables: texts.variables)
          .get();
      for (final row in rows) {
        markVariants(row.read<String>('title'), variants);
        markVariants(row.read<String>('description'), variants);
        snippetOf(row.read<String>('content'), variants, tokens: 32);
      }
    }, () => run(db, theirs));

    expect(now * 5, lessThan(then));
    // Information only.
    // ignore: avoid_print
    print(
      'marking a page of 20 at ${(await read(page)).$2} matches: in Dart '
      '${now.inMicroseconds / 1000} ms, FTS5 highlight() '
      '${then.inMicroseconds / 1000} ms',
    );
  });

  group('one table per user', () {
    test("a search reads the user's table and never another user's", () async {
      final page = plan().page();

      final steps = (await planOf(db, page)).join(' | ');
      expect(steps, contains('global_search__notes__u7531__g0'));
      expect(steps, isNot(contains('u7532')), reason: 'u2, had they a table');
      expect(page.sql, isNot(contains('user_id = ?')));
    });

    test("at $_rows documents another user's $_rows documents cost a search "
        'nothing', () async {
      // The same index in a second database, plus a second user with as many
      // documents of their own.
      final crowded = openDatabase();
      await fillIndex(crowded, rows: _rows);
      await fillIndex(crowded, rows: _rows, userId: 'u2');
      final page = plan().page();

      final (alone, together) = await compareMedians(
        () => run(db, page),
        () => crowded.customSelect(page.sql, variables: page.variables).get(),
      );

      // Within noise: the other user's documents are in a table the search
      // never opens. A filter on one shared table cost 17 ms of 65 here.
      expect(together, lessThan(alone * 1.25));
      // Information only.
      // ignore: avoid_print
      print(
        'a page of "ısı" for u1 at ${(await read(page)).$2} matches: alone '
        '${alone.inMicroseconds / 1000} ms, beside $_rows documents of u2 '
        '${together.inMicroseconds / 1000} ms',
      );
    });
  });
}
