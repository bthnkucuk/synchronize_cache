// What a page of results costs on an index the size of a big app, for the
// worst kind of query: three letters that match half of everything. The
// assertions compare statement shapes and side-by-side timings, never a
// number of milliseconds.
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/internal/fts_query.dart';
import 'package:search_engine/src/internal/query_folding.dart';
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
    table: 'global_search__notes__g0',
    kind: 'notes',
    generation: 0,
    folding: const QueryFolding(foldings: {SearchFolding.turkish}),
    config: const SearchConfig(foldings: {SearchFolding.turkish}),
  );

  /// The FTS5 subquery of [page]: everything between `FROM (` and `) m`.
  String matchOf(Statement page) => page.sql.substring(
    page.sql.indexOf('FROM (') + 'FROM ('.length,
    page.sql.indexOf(') m '),
  );

  /// [page] as it was: the owner checked on the FTS5 `user_id` column inside
  /// the match, not on the lookup row.
  Statement ownerInsideTheMatch(Statement page) => (
    sql: page.sql
        .replaceFirst(
          'MATCH ?) m ',
          "MATCH ? AND (user_id = ? OR user_id = '')) m ",
        )
        .replaceFirst(" AND l.user_id IN (?, '')", ''),
    variables: [
      page.variables.first,
      page.variables[3], // the user, moved up next to the match
      page.variables[1],
      page.variables[2],
      ...page.variables.sublist(4),
    ],
  );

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

  test(
    'the owner is checked on the lookup row, not on the FTS5 column',
    () async {
      final page = plan().page();

      expect(
        matchOf(page),
        isNot(contains('user_id')),
        reason: 'a filter on an UNINDEXED column reads every matching row',
      );
      expect(page.sql, contains("l.user_id IN (?, '')"));
    },
  );

  test('at $_rows documents a page costs less than with the owner checked '
      'inside the match, and answers the same', () async {
    final page = plan().page();
    final before = ownerInsideTheMatch(page);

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
}
