import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/fts_tables.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/internal/segments.dart';
import 'package:search_engine/src/models/search_document.dart';
import 'package:search_engine/src/search_database.dart';
import 'package:search_engine/src/tables/search_index.dart';
import 'package:search_engine/src/tables/search_index.drift.dart';
import 'package:search_engine/src/tables/search_lookup.dart';
import 'package:search_engine/src/tables/search_lookup.drift.dart';
import 'package:search_engine/src/tables/search_state.dart';
import 'package:search_engine/src/tables/search_state.drift.dart';

/// What a document is made of in SQLite, in this order. `original_id` and
/// `user_id` are stored but not tokenized: they are what a hit carries back,
/// never what is searched.
const List<String> _columns = [
  'original_id',
  'user_id',
  'title',
  'description',
  'content',
];

/// The layout and tokenizer of the FTS5 tables — and of the lookup rows that
/// point into them. A package that changes either bumps this, and every kind
/// is written again from the rows.
///
/// 2: `generation` is part of the `search_lookup` key, so the two generations
/// of a rebuild coexist. A database of an earlier version is repaired by
/// `SearchEngine.start()` itself.
@internal
const int searchStorageVersion = 2;

/// The FTS5 tables — one per kind, generation by generation.
///
/// One table per kind is the difference between reading one kind's postings
/// and reading the whole corpus before filtering it: 0.4 ms against 15 ms on
/// 20k documents, and worse than that on the web. The tables are runtime
/// objects like the triggers, so [reconcile] creates what the registration
/// needs and drops what it does not.
///
/// A kind is rebuilt beside its live table, in the next generation, and the
/// two are swapped in one transaction once every row has had its turn. A
/// search therefore never falls into a hole while a rebuild runs, and never
/// into half an index either: the lookup rows of the two generations are
/// rows of their own, so what the live one answers until the swap is exactly
/// what it answered before, writes of the meantime included.
@internal
final class FtsIndex {
  FtsIndex(this._db)
    : _tables = FtsTables(_db),
      _lookup = _db.searchLookupTable,
      _index = searchIndexTable(_db),
      _state = searchStateTable(_db);

  final SearchDatabaseMixin _db;
  final FtsTables _tables;
  final TableInfo<SearchLookup, SearchLookupData> _lookup;
  final TableInfo<SearchIndex, SearchIndexRow> _index;
  final TableInfo<SearchState, SearchStateRow> _state;

  final Map<String, ({int live, int? building})> _generations = {};

  /// The table name of one generation of [kind].
  static String tableOf(String kind, int generation) =>
      'global_search__${kind}__g$generation';

  /// What a watch of [kind] listens to.
  ///
  /// Not a table: a name drift passes through its update stream, so a search
  /// of one kind is not woken by a hundred thousand documents of another.
  /// `search_lookup` is announced as well, for the counts that are about all
  /// of them.
  static String channelOf(String kind) => 'search_kind__$kind';

  /// Says that something of [kind] changed.
  void announce(String kind) =>
      _db.notifyUpdates({TableUpdate(channelOf(kind))});

  /// Whether [kind] is being rebuilt right now.
  bool isRebuilding(String kind) => _generations[kind]?.building != null;

  /// Every kind that has an index table.
  Iterable<String> get kinds => _generations.keys;

  /// The table a search reads for [kind].
  String? readTable(String kind) => switch (_generations[kind]) {
    final state? => tableOf(kind, state.live),
    null => null,
  };

  /// The generation a search of [kind] reads, for the lookup rows that
  /// belong to it.
  int? liveGeneration(String kind) => _generations[kind]?.live;

  /// The table and generation a search of [kind] has to read, as the
  /// database has them at this moment — `null` when the kind has no index.
  ///
  /// Read from the row the swap flips, not from the map in this object: the
  /// map is updated after the swap's transaction has committed, so a search
  /// that took a generation from it can be left holding the name of a table
  /// that is already dropped. Called inside the transaction that then runs
  /// the search, which is what keeps the answer true until it commits.
  Future<({String table, int generation})?> liveOf(String kind) async {
    final row = await (_db.select(
      _index,
    )..where((t) => t.kind.equals(kind))).getSingleOrNull();
    return switch (row) {
      final row? => (
        table: tableOf(kind, row.liveGeneration),
        generation: row.liveGeneration,
      ),
      null => null,
    };
  }

  /// The table the engine writes [kind] into: the one being built while a
  /// rebuild runs, the live one otherwise.
  String? writeTable(String kind) => switch (_generations[kind]) {
    final state? => tableOf(kind, state.building ?? state.live),
    null => null,
  };

  int? _writeGeneration(String kind) => switch (_generations[kind]) {
    final state? => state.building ?? state.live,
    null => null,
  };

  /// Makes the database hold exactly the tables [kinds] need, and says which
  /// of them have to be filled again: a rebuild that was interrupted, and a
  /// kind whose tables were written by another [searchStorageVersion].
  ///
  /// Everything else of this package's tables goes: the kinds an app no
  /// longer registers, the generations a swap did not get to drop, and the
  /// lookup rows that belonged to them.
  Future<Set<String>> reconcile(Set<String> kinds) async {
    _generations.clear();
    final rows = {
      for (final row in await _db.select(_index).get()) row.kind: row,
    };
    final stale = <String>{};

    for (final kind in kinds) {
      final row = rows[kind];
      if (row == null) {
        // No table yet, so there is nothing to keep answering while one is
        // filled: this is a first start, not a rebuild. What any user had
        // indexed of this kind went with the table that is missing, so what
        // the engine remembers about it goes too.
        await _tables.create(tableOf(kind, 0));
        await _db
            .into(_index)
            .insertOnConflictUpdate(
              SearchIndexCompanion.insert(
                kind: kind,
                liveGeneration: 0,
                storageVersion: searchStorageVersion,
              ),
            );
        await _db.customStatement(
          'DELETE FROM ${_state.actualTableName} WHERE kind = ?',
          [kind],
        );
        _generations[kind] = (live: 0, building: null);
        continue;
      }

      _generations[kind] = (live: row.liveGeneration, building: null);
      // A table a migration dropped, or one that was never created.
      await _tables.create(tableOf(kind, row.liveGeneration));
      if (row.buildingGeneration != null) {
        // A rebuild that did not finish. The live table still answers; throw
        // the half-written one away and start over.
        await _tables.drop(tableOf(kind, row.buildingGeneration!));
        await _clearBuilding(kind);
        stale.add(kind);
      }
      if (row.storageVersion != searchStorageVersion) stale.add(kind);
    }

    await _tables.dropUnexpected({
      for (final kind in kinds)
        for (final generation in _bothGenerations(kind))
          tableOf(kind, generation),
    });
    for (final kind in rows.keys.where((kind) => !kinds.contains(kind))) {
      await (_db.delete(_index)..where((t) => t.kind.equals(kind))).go();
      await (_db.delete(_lookup)..where((t) => t.kind.equals(kind))).go();
    }

    return stale;
  }

  /// Starts a rebuild of [kind]: an empty table beside the live one, which
  /// keeps answering until [finishRebuild] swaps them.
  Future<void> beginRebuild(String kind) async {
    final state = _generations[kind];
    if (state == null || state.building != null) return;
    final building = state.live + 1;
    await _tables.create(tableOf(kind, building));
    await (_db.update(_index)..where((t) => t.kind.equals(kind))).write(
      SearchIndexCompanion(buildingGeneration: Value(building)),
    );
    _generations[kind] = (live: state.live, building: building);
  }

  /// Swaps the new table in — in one transaction, so a search sees either
  /// all of the old documents or all of the new ones.
  Future<void> finishRebuild(String kind) async {
    announce(kind);
    final state = _generations[kind];
    final building = state?.building;
    if (state == null || building == null) return;
    await _db.transaction(() async {
      await _tables.drop(tableOf(kind, state.live));
      await (_db.delete(_lookup)..where(
            (t) => t.kind.equals(kind) & t.generation.isNotValue(building),
          ))
          .go();
      await (_db.update(_index)..where((t) => t.kind.equals(kind))).write(
        SearchIndexCompanion(
          liveGeneration: Value(building),
          buildingGeneration: const Value(null),
          storageVersion: const Value(searchStorageVersion),
        ),
      );
    });
    _generations[kind] = (live: building, building: null);
  }

  /// Writes [document]. With [keepContent] the text the content pass found
  /// earlier is carried over, inside SQLite — reading it into Dart first
  /// would cost a round trip per document.
  Future<void> write(
    SearchDocument document, {
    required bool keepContent,
  }) async {
    final table = writeTable(document.kind);
    final generation = _writeGeneration(document.kind);
    if (table == null || generation == null) return;
    final key = [
      Variable.withString(document.originalId),
      Variable.withString(document.kind),
      Variable.withString(document.userId),
      Variable.withInt(generation),
    ];
    final previous = _rowidOf(table);

    final rowid = await _db.customInsert(
      'INSERT INTO $table (${_columns.join(', ')}) VALUES (?, ?, ?, ?, '
      '${keepContent ? 'COALESCE((SELECT content FROM $table WHERE rowid IN ($previous)), ?)' : '?'})',
      variables: [
        Variable.withString(document.originalId),
        Variable.withString(document.userId),
        Variable.withString(withoutSentinels(document.title)),
        Variable.withString(withoutSentinels(document.description)),
        if (keepContent) ...key,
        Variable.withString(
          keepContent ? '' : withoutSentinels(document.content),
        ),
      ],
    );
    await _db.customStatement('DELETE FROM $table WHERE rowid IN ($previous)', [
      document.originalId,
      document.kind,
      document.userId,
      generation,
    ]);
    announce(document.kind);
    await _db
        .into(_lookup)
        .insertOnConflictUpdate(
          SearchLookupCompanion.insert(
            originalId: document.originalId,
            kind: document.kind,
            userId: document.userId,
            ftsRowid: rowid,
            generation: Value(generation),
            scope: Value(document.scope),
            updatedAtMs: Value(
              document.updatedAt?.toUtc().millisecondsSinceEpoch,
            ),
          ),
        );
  }

  /// Replaces the content of a document and nothing else.
  ///
  /// [ifQueuedSeq] makes the write conditional on the queue row that asked
  /// for it still being the one that was read: a callback that comes back
  /// after its row changed again must not write yesterday's text over
  /// today's.
  Future<void> writeContent({
    required String originalId,
    required String kind,
    required String userId,
    required String content,
    int? ifQueuedSeq,
  }) async {
    final table = writeTable(kind);
    final generation = _writeGeneration(kind);
    if (table == null || generation == null) return;
    announce(kind);
    await _db.customUpdate(
      'UPDATE $table SET content = ? WHERE rowid IN (${_rowidOf(table)})'
      '${ifQueuedSeq == null ? '' : ' AND EXISTS ($_queuedWithSeq)'}',
      variables: [
        Variable.withString(withoutSentinels(content)),
        Variable.withString(originalId),
        Variable.withString(kind),
        Variable.withString(userId),
        Variable.withInt(generation),
        if (ifQueuedSeq != null) ...[
          Variable.withInt(ifQueuedSeq),
          Variable.withString(kind),
          Variable.withString(originalId),
          Variable.withString(userId),
        ],
      ],
      // FTS5 tables cannot be watched, so every write is announced through
      // `search_lookup`, which is what the streams read from.
      updates: {_lookup},
      updateKind: UpdateKind.update,
    );
  }

  /// Removes one document — from the generation that is being written.
  ///
  /// While a rebuild runs that is the new table, so a row deleted in the
  /// meantime disappears at the swap, exactly like a row that was edited:
  /// what a search answers until then is the state the live generation was
  /// left in.
  Future<void> remove({
    required String originalId,
    required String kind,
    required String userId,
  }) async {
    announce(kind);
    final table = writeTable(kind);
    final generation = _writeGeneration(kind);
    if (table == null || generation == null) return;
    await _db.customStatement(
      'DELETE FROM $table WHERE rowid IN (${_rowidOf(table)})',
      [originalId, kind, userId, generation],
    );
    await (_db.delete(_lookup)..where(
          (t) =>
              t.originalId.equals(originalId) &
              t.kind.equals(kind) &
              t.userId.equals(userId) &
              t.generation.equals(generation),
        ))
        .go();
  }

  /// Removes every document of [userId] that belongs to [kind].
  Future<void> removeKind({required String userId, required String kind}) {
    announce(kind);
    return _removeWhere(
      kind: kind,
      filter: (t) => t.kind.equals(kind) & t.userId.equals(userId),
      sql: 'user_id = ? AND kind = ?',
      variables: [Variable.withString(userId), Variable.withString(kind)],
    );
  }

  /// Removes every document of [userId], of every kind.
  Future<void> removeUser({required String userId}) async {
    for (final kind in _generations.keys.toList()) {
      await removeKind(userId: userId, kind: kind);
    }
    await (_db.delete(_lookup)..where((t) => t.userId.equals(userId))).go();
  }

  Future<void> _removeWhere({
    required String kind,
    required Expression<bool> Function(SearchLookup) filter,
    required String sql,
    required List<Variable<Object>> variables,
  }) async {
    for (final generation in _bothGenerations(kind)) {
      await _db.customStatement(
        'DELETE FROM ${tableOf(kind, generation)} WHERE rowid IN ('
        'SELECT fts_rowid FROM ${_lookup.actualTableName} '
        'WHERE $sql AND generation = ?)',
        [...variables.map((v) => v.value), generation],
      );
    }
    await (_db.delete(_lookup)..where(filter)).go();
  }

  List<int> _bothGenerations(String kind) => switch (_generations[kind]) {
    final state? => [state.live, ?state.building],
    null => const [],
  };

  /// Bounded merge steps on the tables of [kinds] — never the blocking
  /// `optimize`, which holds the write lock while it runs.
  Future<void> merge(Iterable<String> kinds) =>
      _tables.merge([for (final kind in kinds) ?writeTable(kind)]);

  /// Merges everything of [kinds] into one b-tree: the fastest searches, at
  /// the price of blocking writes while it runs.
  Future<void> optimize(Iterable<String> kinds) =>
      _tables.optimize([for (final kind in kinds) ?writeTable(kind)]);

  /// Asks SQLite whether the tables of [kinds] are sound, and returns those
  /// that are not.
  Future<Set<String>> verify(Iterable<String> kinds) =>
      _tables.verify({for (final kind in kinds) kind: ?readTable(kind)});

  Future<void> _clearBuilding(String kind) =>
      (_db.update(_index)..where((t) => t.kind.equals(kind))).write(
        const SearchIndexCompanion(buildingGeneration: Value(null)),
      );

  String _rowidOf(String table) =>
      'SELECT fts_rowid FROM ${_lookup.actualTableName} '
      'WHERE original_id = ? AND kind = ? AND user_id = ? AND generation = ?';

  static const String _queuedWithSeq =
      'SELECT 1 FROM search_queue '
      'WHERE seq = ? AND kind = ? AND entity_id = ? AND user_id = ?';
}
