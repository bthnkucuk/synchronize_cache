import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/internal/storage_health.dart';
import 'package:search_engine/src/tables/search_lookup.dart';
import 'package:search_engine/src/tables/search_lookup.drift.dart';

/// Adds the search-engine schema to a host drift database: `search_lookup`
/// next to the documents, and the engine's own `search_queue`,
/// `search_state` and `search_index` tables.
///
/// ```dart
/// @DriftDatabase(
///   include: {'package:search_engine/src/tables/search_tables.drift'},
///   tables: [/* your own tables */],
/// )
/// class MyDatabase extends $MyDatabase with SearchDatabaseMixin {
///   @override
///   MigrationStrategy get migration => MigrationStrategy(
///     onUpgrade: (m, from, to) async {
///       if (from < 4) await resetSearchSchema(m);
///     },
///   );
/// }
/// ```
///
/// The documents themselves live in one FTS5 table per kind, which the
/// engine creates and drops at runtime — drift never sees them.
///
/// Apps talk to `SearchEngine`, not to this mixin: what is here is the
/// schema and the transaction scope its storage is built on.
mixin SearchDatabaseMixin on GeneratedDatabase {
  TableInfo<SearchLookup, SearchLookupData>? _lookupTable;

  /// The table that maps a document to its row in the index — and the one
  /// drift's streams watch, because an FTS5 table cannot be watched.
  @internal
  TableInfo<SearchLookup, SearchLookupData> get searchLookupTable =>
      _lookupTable ??= lookupTableOf(this);

  /// Makes the package's own tables be what this version declares, and
  /// rebuilds them when they are not. Returns whether it had to.
  ///
  /// These four tables are derived data: everything in them can be built
  /// again from the app's own rows, which is what lets a layout change inside
  /// this package stay inside it. Without this, a database created by an
  /// earlier release would keep its old columns and its old key while the
  /// generated code writes the new ones — and the symptom is not a warning
  /// but SQLite rejecting every document write, in an app that did nothing
  /// wrong except upgrade a dependency.
  ///
  /// The app's own tables are not touched, and neither is anything else:
  /// what goes is the index, which the next pass fills again.
  @internal
  Future<bool> healSearchStorage() async {
    if (await isSearchStorageCurrent(this)) return false;
    // One transaction: a database interrupted here comes back with either
    // the old schema or the new one, never with half of each.
    await transaction(() => resetSearchStorage(this, createMigrator()));
    _lookupTable = null;
    return true;
  }

  /// Runs [writes] — the writes of one whole batch — as a single
  /// transaction.
  ///
  /// The document writes normally open one transaction each, which is right
  /// for a single document and ruinous for a first sync: a savepoint around
  /// every one of fifty thousand documents costs more than the writes do,
  /// and on the web it is the difference between seconds and minutes. Inside
  /// [runSearchBatch] they join the transaction it opened instead.
  Future<void> runSearchBatch(Future<void> Function() writes) => transaction(
    () => runZoned(writes, zoneValues: {#searchEngineBatch: true}),
  );

  /// One document write: its own transaction, unless a batch already opened
  /// one.
  @internal
  Future<void> writeSearch(Future<void> Function() body) =>
      Zone.current[#searchEngineBatch] == true ? body() : transaction(body);

  /// Drops every search table of this and of earlier versions of the package
  /// — the per-kind FTS5 tables and every `search_engine__…` trigger
  /// included — and creates the current schema.
  ///
  /// The whole index is derived from the app's own tables, so throwing it
  /// away costs nothing but the first `SearchEngine.start()` after it, which
  /// fills it again. That makes upgrading a host database one line in
  /// `onUpgrade`, whatever the old schema looked like.
  ///
  /// Optional since 0.3.0: `SearchEngine.start()` checks the package's own
  /// tables against what this version declares and rebuilds them itself when
  /// they differ. Coming from 0.2.x it is still the right call, because there
  /// the host's own drift schema changes with it; and it is the way to do the
  /// work at a moment the app chooses rather than at the next sign-in.
  Future<void> resetSearchSchema(Migrator m) async {
    await resetSearchStorage(this, m);
    _lookupTable = null;
  }
}
