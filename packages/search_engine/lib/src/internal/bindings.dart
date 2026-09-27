import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/models/searchable.dart';
import 'package:search_engine/src/search_database.dart';

/// Everything that can be wrong with the way an engine is put together,
/// found while it is being built — not on the first write of a user who has
/// been using the app for a week.
///
/// Every message says what to do about it, the way `SyncEngine`'s do.
@internal
Map<String, SourceBinding> resolveBindings(List<SearchSource> tables) {
  final bindings = <String, SourceBinding>{};
  final kindByTable = <String, String>{};

  for (final source in tables) {
    final binding = SourceBinding.resolve(source);
    if (!_kindPattern.hasMatch(binding.kind)) {
      throw ArgumentError.value(
        binding.kind,
        'tables',
        'a kind becomes part of the name of its index table, so it may only '
            'contain letters, digits and underscores. Override searchKind '
            'with such a name',
      );
    }
    if (bindings.containsKey(binding.kind)) {
      throw ArgumentError.value(
        binding.kind,
        'tables',
        'two tables are registered as kind "${binding.kind}". A kind names '
            'one table: give one of them another searchKind',
      );
    }
    final table = binding.table.actualTableName;
    if (kindByTable[table] case final kind?) {
      throw ArgumentError.value(
        table,
        'tables',
        'table "$table" is registered twice, as "$kind" and as '
            '"${binding.kind}". One table is indexed as one kind',
      );
    }
    bindings[binding.kind] = binding;
    kindByTable[table] = binding.kind;
  }

  return bindings;
}

/// The database has to carry the search schema, or there is nothing to write
/// documents into.
@internal
void checkSearchDatabase(GeneratedDatabase db) {
  if (db is SearchDatabaseMixin) return;
  throw ArgumentError(
    'Database must implement SearchDatabaseMixin. '
    'Add "with SearchDatabaseMixin" to your database class.',
  );
}

/// A kind ends up in an SQL identifier (`global_search__<kind>__<user>__g0`).
final RegExp _kindPattern = RegExp(r'^[A-Za-z0-9_]+$');
