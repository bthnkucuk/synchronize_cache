// What reading the scopes of a kind costs on an index the size of a big
// app: a few seeks per scope, against reading every lookup row of the kind
// for its distinct scopes. The assertions compare plans and side-by-side
// timings, never a number of milliseconds.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:search_engine/src/internal/sql_statement.dart';
import 'package:search_engine/src/services/scopes_service.dart';
import 'package:test/test.dart';

import '../support/cost.dart';
import '../support/harness.dart';
import '../support/test_database.dart';

const _rows = 100000;

/// The same answer from every lookup row of the kind: the live generation
/// joined in, the distinct scopes kept — what reading the scopes costs
/// without the walk.
final Statement _everyRow = (
  sql:
      'SELECT DISTINCT l.scope AS scope FROM search_lookup l '
      'JOIN search_index i ON i.kind = l.kind AND i.user_id = l.user_id '
      'AND i.live_generation = l.generation '
      "WHERE l.kind = ? AND l.user_id IN (?, '') AND l.scope IS NOT NULL "
      'ORDER BY l.scope',
  variables: [Variable.withString('messages'), Variable.withString('u1')],
);

void main() {
  late TestDatabase db;

  setUp(() async {
    db = openDatabase();
    await db.customStatement(
      'INSERT INTO search_index (kind, user_id, live_generation, '
      'building_generation, storage_version) VALUES '
      "('messages', 'u1', 0, 1, 4), ('messages', '', 0, NULL, 4)",
    );
    // Messages in four channels and some in none; a third of them shared.
    await db.customStatement(
      'WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n '
      'WHERE i < ?) '
      'INSERT INTO search_lookup (original_id, kind, user_id, generation, '
      'scope, updated_at_ms) '
      "SELECT 'm' || i, 'messages', "
      "CASE WHEN i % 3 = 0 THEN '' ELSE 'u1' END, 0, "
      "CASE i % 5 WHEN 0 THEN NULL WHEN 1 THEN 'duyurular' "
      "WHEN 2 THEN 'destek' WHEN 3 THEN 'random' ELSE 'genel' END, i FROM n",
      [_rows],
    );
    // What nobody may list: a scope only a rebuild has written so far, and
    // another user's.
    await db.customStatement(
      'INSERT INTO search_lookup (original_id, kind, user_id, generation, '
      "scope) VALUES ('m1', 'messages', 'u1', 1, 'half-built'), "
      "('x1', 'messages', 'u2', 0, 'theirs')",
    );
  });

  Statement scopes() => ScopesService(
    db,
    throttle: Duration.zero,
  ).scopesStatement('messages', userId: 'u1');

  Future<List<String>> answer(Statement statement) async => [
    for (final row
        in await db
            .customSelect(statement.sql, variables: statement.variables)
            .get())
      row.read<String>('scope'),
  ];

  test('every read of search_lookup is a seek into '
      'idx_search_lookup_user_kind_scope, and none is a scan', () async {
    final steps = await planOf(db, scopes());
    final lookups = [
      for (final step in steps)
        if (RegExp(r'^(SCAN|SEARCH) (l|search_lookup)\b').hasMatch(step)) step,
    ];

    expect(lookups, hasLength(2), reason: 'the first scope, and the next');
    for (final step in lookups) {
      expect(
        step,
        startsWith('SEARCH l USING INDEX idx_search_lookup_user_kind_scope '),
        reason: steps.join('\n'),
      );
    }
  });

  test('at $_rows documents the scopes cost a fraction of reading every '
      'lookup row, and are the same', () async {
    expect(await answer(scopes()), await answer(_everyRow));
    expect(await answer(scopes()), ['destek', 'duyurular', 'genel', 'random']);

    final (now, then) = await compareMedians(
      () => run(db, scopes()),
      () => run(db, _everyRow),
    );

    expect(now * 10, lessThan(then));
    // Information only.
    // ignore: avoid_print
    print(
      'the scopes of $_rows documents: a walk over the index '
      '${now.inMicroseconds / 1000} ms, every lookup row read '
      '${then.inMicroseconds / 1000} ms',
    );
  });
}
