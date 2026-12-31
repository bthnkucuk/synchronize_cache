import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/search_schema.dart';

const _setEq = SetEquality<String>();

/// Whether the search tables of [db] are what this version of the package
/// declares. See [searchStorageMismatches] for what is compared, and
/// `SearchDatabaseMixin.healSearchStorage` for what happens when they are
/// not.
@internal
Future<bool> isSearchStorageCurrent(GeneratedDatabase db) async =>
    (await searchStorageMismatches(db)).isEmpty;

/// How the search tables of [db] differ from what this version declares, in
/// words — empty when they are exactly it.
///
/// Columns and the primary key are compared because they decide whether a
/// statement runs at all; the declared indexes only have to be there, since
/// an index is a matter of speed and its name is this package's own.
/// Anything this misses costs the first document write, which is where it
/// would have been caught anyway.
@internal
Future<List<String>> searchStorageMismatches(GeneratedDatabase db) async {
  final problems = <String>[];

  for (final table in searchSchemaTables(db)) {
    final name = table.actualTableName;
    final columns = await db
        .customSelect('PRAGMA table_info(${quoteIdentifier(name)})')
        .get();
    if (columns.isEmpty) {
      problems.add('$name is missing');
      continue;
    }

    final found = {for (final row in columns) row.read<String>('name')};
    final declared = {for (final column in table.$columns) column.name};
    if (!_setEq.equals(found, declared)) {
      problems.add(
        '$name has the columns ${_list(found)} '
        'instead of ${_list(declared)}',
      );
    }

    final key = {
      for (final row in columns)
        if (row.read<int>('pk') > 0) row.read<String>('name'),
    };
    final declaredKey = {for (final column in table.$primaryKey) column.name};
    if (!_setEq.equals(key, declaredKey)) {
      problems.add(
        '$name is keyed by ${_list(key)} '
        'instead of ${_list(declaredKey)}',
      );
    }
  }

  final indexes = {
    for (final row
        in await db
            .customSelect("SELECT name FROM sqlite_master WHERE type = 'index'")
            .get())
      row.read<String>('name'),
  };
  for (final index in searchSchemaEntities(db).whereType<Index>()) {
    if (!indexes.contains(index.entityName)) {
      problems.add('the index ${index.entityName} is missing');
    }
  }

  return problems;
}

String _list(Set<String> names) => (names.toList()..sort()).join(', ');
