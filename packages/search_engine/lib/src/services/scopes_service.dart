import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:rxdart/rxdart.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/tables/search_index.dart';
import 'package:search_engine/src/tables/search_lookup.dart';

/// The scopes of a kind — `SearchEngine.scopesOf()` and `watchScopesOf()`,
/// what a screen builds the chips from that narrow a search.
///
/// Read from the engine's own tables rather than through the transport:
/// the lookup rows of the live generations, which is what a search can
/// find. A kind being rebuilt holds a second generation of them beside the
/// live one, and what only that one holds is not findable until the swap.
///
/// A list of chips is read while the engine works hardest — a first sync
/// announces `search_lookup` once per batch — so it is read without
/// reading the documents: `(user_id, kind, scope)` is an index, and each
/// step of the statement asks it for the first scope after the last one it
/// found. At 100,000 documents in four scopes that is 0.16 ms, where
/// reading every lookup row of the kind for its distinct scopes took 23.
@internal
final class const ScopesService(
  final GeneratedDatabase _db, {
  required final Duration _throttle,
}) {
  /// The distinct scopes of [kind] that [userId] can search — those of
  /// their own documents and of the shared ones — sorted by code point.
  Future<List<String>> read(String kind, {required String userId}) async {
    final statement = scopesStatement(kind, userId: userId);
    final rows = await _db
        .customSelect(statement.sql, variables: statement.variables)
        .get();
    return [for (final row in rows) row.read<String>('scope')];
  }

  /// [read], now and whenever the index changes.
  ///
  /// Every batch a pass writes announces `search_lookup`, whichever kind it
  /// was of, and a swap changes `search_index`; the list is read again at
  /// most once per throttle window and always once more after the last
  /// write. A list equal to the one before is not emitted, which is what
  /// keeps a batch of another kind from reaching the screen.
  Stream<List<String>> watch(String kind, {required String userId}) {
    final writes = _db
        .tableUpdates(
          TableUpdateQuery.onAllTables({
            lookupTableOf(_db),
            searchIndexTable(_db),
          }),
        )
        .throttleTime(_throttle, trailing: true, leading: false);
    return Rx.merge<void>([Stream<void>.value(null), writes])
        .asyncMap((_) => read(kind, userId: userId))
        .distinct(const ListEquality<String>().equals);
  }

  /// The one statement behind [read]. Visible to the tests that check its
  /// plan and its answers.
  ///
  /// A recursive walk per table the user searches — their own and the
  /// shared one, each in its live generation: the first scope, then the
  /// first one after it, until there is none. Each step is one seek into
  /// `idx_search_lookup_user_kind_scope`; the unary `+` keeps `generation`
  /// away from `idx_search_lookup_document`, whose three equal columns
  /// would otherwise look narrower to a planner without statistics — and
  /// read every row of the kind to sort them. A lookup row of another
  /// generation is only stepped over, and `scope >= ''` starts the walk
  /// past the rows without a scope, which a kind without a scope column is
  /// made of.
  @visibleForTesting
  Statement scopesStatement(String kind, {required String userId}) {
    final lookup = lookupTableOf(_db);
    final index = searchIndexTable(_db);
    final SearchLookup l = lookup.asDslTable;
    final SearchIndex i = index.asDslTable;
    final scope = 'l.${quoteColumn(l.scope)}';
    final user = 'i.${quoteColumn(i.userId)}';
    final live = 'i.${quoteColumn(i.liveGeneration)}';

    // The first scope of one table's documents that [after] lets through.
    String firstScope(String owner, String generation, String after) =>
        'SELECT $scope FROM ${quoteIdentifier(lookup.actualTableName)} l '
        'WHERE l.${quoteColumn(l.userId)} = $owner '
        'AND l.${quoteColumn(l.kind)} = ?1 '
        'AND +l.${quoteColumn(l.generation)} = $generation AND $scope $after '
        'ORDER BY $scope LIMIT 1';

    final first = firstScope(user, live, ">= ''");
    final next = firstScope('found.owner', 'found.generation', '> found.scope');
    return (
      sql:
          'WITH RECURSIVE found(owner, generation, scope) AS ('
          'SELECT $user, $live, ($first) '
          'FROM ${quoteIdentifier(index.actualTableName)} i '
          'WHERE i.${quoteColumn(i.kind)} = ?1 AND $user IN (?2, ?3) '
          'UNION ALL '
          'SELECT owner, generation, ($next) FROM found '
          'WHERE scope IS NOT NULL) '
          'SELECT DISTINCT scope FROM found WHERE scope IS NOT NULL '
          'ORDER BY scope',
      variables: [
        Variable.withString(kind),
        Variable.withString(userId),
        Variable.withString(''),
      ],
    );
  }
}
