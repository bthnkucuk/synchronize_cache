import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/fts_query.dart';
import 'package:search_engine/src/internal/fts_tables.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/models/search_query.dart';
import 'package:search_engine/src/models/search_results.dart';
import 'package:search_engine/src/models/search_write.dart';
import 'package:search_engine/src/search_database.dart';
import 'package:search_engine/src/tables/search_index.dart';
import 'package:search_engine/src/tables/search_index.drift.dart';
import 'package:search_engine/src/tables/search_lookup.dart';
import 'package:search_engine/src/tables/search_lookup.drift.dart';
import 'package:search_engine/src/transport/search_transport.dart';

const List<String> _ftsColumns = ['title', 'description', 'content'];

typedef _Slot = ({String kind, String scope});
typedef _Planned = ({SearchWrite write, String table, int generation});

/// The default [SearchTransport]: SQLite FTS5 in the app's own database, one
/// table per kind and user, with dual-generation atomic rebuilds and
/// rowid-ordered batch writes.
///
/// Diacritics are the tokenizer's business here
/// (`trigram remove_diacritics 1`), so `sehir` finds `şehir` and the
/// highlight still reads `şehir`. What the tokenizer does not fold — `ı`,
/// `ß`, `ø`, `ά` — is handled on the query side; see `SearchFolding`.
final class DriftFtsSearchTransport implements SearchTransport {
  /// Indexes into, and searches, the FTS5 tables of [db].
  ///
  /// The engine builds one of these when no other transport is passed. One
  /// built by hand — to wrap it — has to be built on the engine's own
  /// database: a `content` text is written only while the engine's queue
  /// row for it is still the one that asked, checked in the same statement
  /// against the `search_queue` of [db]. On another database that row is
  /// never there, so every content text would be dropped without a word,
  /// while titles and descriptions were indexed as usual.
  DriftFtsSearchTransport(
    SearchDatabaseMixin db, {
    SearchConfig config = const SearchConfig(),
  }) : _db = db,
       _tables = FtsTables(db),
       _lookup = db.searchLookupTable,
       _index = searchIndexTable(db),
       _config = config,
       _folding = QueryFolding(
         foldings: config.foldings,
         extra: config.queryVariants,
       );

  final SearchDatabaseMixin _db;
  final FtsTables _tables;
  final TableInfo<SearchLookup, SearchLookupData> _lookup;
  final TableInfo<SearchIndex, SearchIndexRow> _index;
  final QueryFolding _folding;
  final SearchConfig _config;

  final Map<_Slot, ({int live, int? building})> _generations = {};

  /// The table name of one generation of [kind] for [scope].
  @internal
  static String tableOf(String kind, String scope, int generation) =>
      'global_search__${kind}__${scopeKey(scope)}__g$generation';

  /// The user in a table name: `shared` for `''`, otherwise the UTF-8 bytes
  /// in hex so arbitrary user ids produce safe SQL identifiers.
  @internal
  static String scopeKey(String scope) => scope.isEmpty
      ? 'shared'
      : 'u${utf8.encode(scope).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';

  /// Drift update channel name for a single [kind] so watches on one kind
  /// ignore writes to other kinds.
  @internal
  static String channelOf(String kind) => 'search_kind__$kind';

  void _announce(String kind) => _db.notifyUpdates({
    TableUpdate(channelOf(kind)),
    TableUpdate(_lookup.actualTableName),
  });

  @override
  bool isRebuilding(String kind, {required String userId}) =>
      _generations[(kind: kind, scope: userId)]?.building != null;

  @override
  Future<Set<String>> prepare(
    Set<String> kinds, {
    required String userId,
  }) async {
    _generations.clear();
    final stale = <String>{};
    final expected = <String>{};

    for (final row in await _db.select(_index).get()) {
      if (!kinds.contains(row.kind)) {
        await _dropSlot(row.kind, row.userId, [
          row.liveGeneration,
          ?row.buildingGeneration,
        ]);
        continue;
      }
      final slot = (kind: row.kind, scope: row.userId);
      _generations[slot] = (live: row.liveGeneration, building: null);
      final live = tableOf(row.kind, row.userId, row.liveGeneration);
      await _tables.create(live);
      expected.add(live);

      final mine = row.userId == userId || row.userId.isEmpty;
      if (row.buildingGeneration case final building?) {
        // Interrupted rebuild: live table still answers; drop the partial
        // generation and re-queue for the owning user.
        await _tables.drop(tableOf(row.kind, row.userId, building));
        await (_db.update(_index)..where((t) => _isSlot(t, slot))).write(
          const SearchIndexCompanion(buildingGeneration: Value(null)),
        );
        if (mine) stale.add(row.kind);
      }
      if (mine && row.storageVersion != searchStorageVersion) {
        stale.add(row.kind);
      }
    }

    await _tables.dropUnexpected(expected);
    return stale;
  }

  @override
  Future<void> writeBatch(Future<void> Function() writes) async {
    try {
      await _db.runSearchBatch(writes);
    } catch (_) {
      // Rolled back — and with it any table a first document of a kind and
      // user made the batch create: what the index remembers is read again.
      await _reload();
      rethrow;
    }
  }

  @override
  Future<void> writeAll(List<SearchWrite> writes) =>
      _write(() => _writeAll(writes));

  @override
  Future<void> deleteKind({required String userId, required String kind}) =>
      _write(() => _removeKind(userId: userId, kind: kind));

  @override
  Future<void> deleteUser({required String userId}) =>
      _write(() => _removeUser(userId: userId));

  @override
  Future<void> beginRebuild(String kind, {required String userId}) async {
    final slot = (kind: kind, scope: userId);
    final state = _generations[slot];
    if (state == null || state.building != null) return;
    final building = state.live + 1;
    await _tables.create(tableOf(kind, userId, building));
    await (_db.update(_index)..where((t) => _isSlot(t, slot))).write(
      SearchIndexCompanion(buildingGeneration: Value(building)),
    );
    _generations[slot] = (live: state.live, building: building);
  }

  @override
  Future<void> finishRebuild(String kind, {required String userId}) async {
    _announce(kind);
    final slot = (kind: kind, scope: userId);
    final state = _generations[slot];
    final building = state?.building;
    if (state == null || building == null) return;
    await _db.transaction(() async {
      await _tables.drop(tableOf(kind, userId, state.live));
      await (_db.delete(_lookup)..where(
            (t) =>
                t.kind.equals(kind) &
                t.userId.equals(userId) &
                t.generation.isNotValue(building),
          ))
          .go();
      await (_db.update(_index)..where((t) => _isSlot(t, slot))).write(
        SearchIndexCompanion(
          liveGeneration: Value(building),
          buildingGeneration: const Value(null),
          storageVersion: const Value(searchStorageVersion),
        ),
      );
    });
    _generations[slot] = (live: building, building: null);
  }

  @override
  Future<void> merge(Iterable<String> kinds, {required String userId}) async {
    final wanted = kinds.toSet();
    for (final MapEntry(key: slot, value: state) in _generations.entries) {
      if (!wanted.contains(slot.kind)) continue;
      if (slot.scope != userId && slot.scope.isNotEmpty) continue;
      final table = tableOf(
        slot.kind,
        slot.scope,
        state.building ?? state.live,
      );
      if (await _tables.segmentsOf(table) > _config.maxSegments) {
        await _tables.tidy(table);
      }
    }
  }

  @override
  Stream<void> changes(List<String> kinds) => _db.tableUpdates(
    TableUpdateQuery.allOf([
      for (final kind in kinds) TableUpdateQuery.onTableName(channelOf(kind)),
    ]),
  );

  @override
  Future<void> optimize(Iterable<String> kinds) async {
    final wanted = kinds.toSet();
    await _tables.optimize([
      for (final MapEntry(key: slot, value: state) in _generations.entries)
        if (wanted.contains(slot.kind))
          tableOf(slot.kind, slot.scope, state.building ?? state.live),
    ]);
  }

  @override
  Future<Set<String>> verify(Iterable<String> kinds, {required String userId}) {
    final wanted = kinds.toSet();
    return _tables.verify([
      for (final MapEntry(key: slot, value: state) in _generations.entries)
        if (wanted.contains(slot.kind) &&
            (slot.scope == userId || slot.scope.isEmpty))
          (kind: slot.kind, table: tableOf(slot.kind, slot.scope, state.live)),
    ]);
  }

  @override
  Future<SearchResults> search(
    SearchQuery query, {
    required String userId,
    required List<String> kinds,
  }) => executeFtsSearch(
    db: _db,
    folding: _folding,
    config: _config,
    query: query,
    userId: userId,
    kinds: kinds,
    liveOf: _liveOf,
  );

  /// One write in a transaction of its own, unless a batch already opened
  /// one; and, when the transaction is this write's and fails, the index
  /// told that it was rolled back (a batch's is told in [writeBatch]).
  Future<void> _write(Future<void> Function() body) async {
    try {
      await _db.writeSearch(body);
    } catch (_) {
      if (Zone.current[#searchEngineBatch] != true) await _reload();
      rethrow;
    }
  }

  Future<void> _reload() async {
    _generations.clear();
    for (final row in await _db.select(_index).get()) {
      _generations[(kind: row.kind, scope: row.userId)] = (
        live: row.liveGeneration,
        building: row.buildingGeneration,
      );
    }
  }

  /// Resolves live generation tables inside the caller's transaction so a
  /// concurrent rebuild swap cannot drop a table mid-search.
  Future<List<IndexTable>> _liveOf(
    String kind, {
    required String userId,
  }) async {
    final rows = await (_db.select(
      _index,
    )..where((t) => t.kind.equals(kind) & t.userId.isIn({userId, ''}))).get();
    rows.sort(
      (a, b) =>
          (a.userId == userId ? 0 : 1).compareTo(b.userId == userId ? 0 : 1),
    );
    return [
      for (final row in rows)
        (
          table: tableOf(kind, row.userId, row.liveGeneration),
          generation: row.liveGeneration,
          scope: row.userId,
        ),
    ];
  }

  /// Writes [writes] as one statement batch in rowid order: existing rowids
  /// ascending first, then new inserts, so FTS5 flushes one segment per commit.
  Future<void> _writeAll(List<SearchWrite> writes) async {
    if (writes.isEmpty) return;

    final targets = <_Slot, ({String table, int generation})?>{};
    final planned = <_Planned>[];
    for (final write in writes) {
      final slot = (kind: write.kind, scope: write.userId);
      var target = targets[slot];
      if (target == null &&
          (write is SearchUpsert || !targets.containsKey(slot))) {
        final resolved = _targetOf(slot, create: write is SearchUpsert);
        target = resolved is Future<({String table, int generation})?>
            ? await resolved
            : resolved;
        targets[slot] = target;
      }
      if (target == null) continue;
      planned.add((
        write: write,
        table: target.table,
        generation: target.generation,
      ));
    }

    final ids = await _idsOf(planned);
    final known = <(int id, int order, _Planned item)>[];
    final fresh = <_Planned>[];
    for (final (order, item) in planned.indexed) {
      final id =
          ids[(item.write.kind, item.write.userId, item.write.originalId)];
      if (id == null) {
        fresh.add(item);
      } else {
        known.add((id, order, item));
      }
    }
    known.sort((a, b) {
      final byId = a.$1.compareTo(b.$1);
      return byId != 0 ? byId : a.$2.compareTo(b.$2);
    });

    final changed = <String>{};
    await _db.batch((batch) {
      for (final (id, _, item) in known) {
        if (_statements(batch, item, id: id)) changed.add(item.write.kind);
      }
      for (final item in fresh) {
        if (_statements(batch, item, id: null)) changed.add(item.write.kind);
      }
    });
    for (final kind in changed) {
      _announce(kind);
    }
  }

  bool _statements(Batch batch, _Planned item, {required int? id}) {
    final lookup = _lookup.actualTableName;
    final table = item.table;
    switch (item.write) {
      case SearchUpsert(:final document, :final keepContent):
        final scope = document.scope;
        final updatedAtMs = document.updatedAt?.toUtc().millisecondsSinceEpoch;
        if (id == null) {
          batch
            ..customStatement(
              'INSERT INTO $lookup (original_id, kind, user_id, generation, '
              'scope, updated_at_ms) VALUES (?, ?, ?, ?, ?, ?)',
              [
                document.originalId,
                document.kind,
                document.userId,
                item.generation,
                scope,
                updatedAtMs,
              ],
            )
            ..customStatement(
              'INSERT INTO $table (rowid, ${_ftsColumns.join(', ')}) '
              'VALUES (last_insert_rowid(), ?, ?, ?)',
              [
                document.title,
                document.description,
                keepContent ? '' : document.content,
              ],
            );
        } else {
          batch
            ..customStatement(
              'UPDATE $lookup SET scope = ?, updated_at_ms = ? WHERE id = ?',
              [scope, updatedAtMs, id],
            )
            ..customStatement(
              'INSERT OR REPLACE INTO $table (rowid, ${_ftsColumns.join(', ')}) '
              'VALUES (?, ?, ?, '
              '${keepContent ? "COALESCE((SELECT content FROM $table WHERE rowid = ?), '')" : '?'})',
              [
                id,
                document.title,
                document.description,
                keepContent ? id : document.content,
              ],
            );
        }
        return true;
      case SearchContentWrite(:final content, :final ifQueuedSeq):
        if (id == null) return false;
        batch.customStatement(
          'UPDATE $table SET content = ? WHERE rowid = ?'
          '${ifQueuedSeq == null ? '' : ' AND EXISTS ($_queuedWithSeq)'}',
          [
            content,
            id,
            if (ifQueuedSeq != null) ...[
              ifQueuedSeq,
              item.write.kind,
              item.write.originalId,
              item.write.userId,
            ],
          ],
        );
        return true;
      case SearchDelete():
        if (id == null) return false;
        batch
          ..customStatement('DELETE FROM $table WHERE rowid = ?', [id])
          ..customStatement('DELETE FROM $lookup WHERE id = ?', [id]);
        return true;
    }
  }

  Future<Map<(String, String, String), int>> _idsOf(
    List<_Planned> planned,
  ) async {
    final bySlot = <(_Slot, int), Set<String>>{};
    for (final item in planned) {
      bySlot
          .putIfAbsent((
            (kind: item.write.kind, scope: item.write.userId),
            item.generation,
          ), () => {})
          .add(item.write.originalId);
    }
    final ids = <(String, String, String), int>{};
    for (final MapEntry(key: (slot, generation), value: originalIds)
        in bySlot.entries) {
      for (final chunk in originalIds.slices(maxSqlVariables)) {
        final rows = await _db
            .customSelect(
              'SELECT id, original_id FROM ${_lookup.actualTableName} '
              'WHERE kind = ? AND user_id = ? AND generation = ? '
              'AND original_id IN (${sqlPlaceholders(chunk.length)})',
              variables: [
                Variable.withString(slot.kind),
                Variable.withString(slot.scope),
                Variable.withInt(generation),
                for (final originalId in chunk) Variable.withString(originalId),
              ],
            )
            .get();
        for (final row in rows) {
          ids[(slot.kind, slot.scope, row.read<String>('original_id'))] = row
              .read<int>('id');
        }
      }
    }
    return ids;
  }

  Future<void> _removeKind({
    required String userId,
    required String kind,
  }) async {
    _announce(kind);
    final state = _generations.remove((kind: kind, scope: userId));
    await _dropSlot(
      kind,
      userId,
      state == null ? const [] : [state.live, ?state.building],
    );
  }

  Future<void> _removeUser({required String userId}) async {
    final rows = await (_db.select(
      _index,
    )..where((t) => t.userId.equals(userId))).get();
    for (final row in rows) {
      final slot = (kind: row.kind, scope: userId);
      if (_generations[slot] case final known?) {
        for (final gen in [known.live, ?known.building]) {
          if (gen != row.liveGeneration && gen != row.buildingGeneration) {
            await _tables.drop(tableOf(row.kind, userId, gen));
          }
        }
      }
      _generations[slot] = (
        live: row.liveGeneration,
        building: row.buildingGeneration,
      );
    }
    for (final slot in _generations.keys.toList()) {
      if (slot.scope == userId) {
        await _removeKind(userId: userId, kind: slot.kind);
      }
    }
    await (_db.delete(_lookup)..where((t) => t.userId.equals(userId))).go();
    await (_db.delete(_index)..where((t) => t.userId.equals(userId))).go();
  }

  FutureOr<({String table, int generation})?> _targetOf(
    _Slot slot, {
    required bool create,
  }) {
    if (_generations[slot] case final state?) {
      final generation = state.building ?? state.live;
      return (
        table: tableOf(slot.kind, slot.scope, generation),
        generation: generation,
      );
    }
    return _loadOrCreateTarget(slot, create: create);
  }

  Future<({String table, int generation})?> _loadOrCreateTarget(
    _Slot slot, {
    required bool create,
  }) async {
    final ({int live, int? building}) state;
    final row = await (_db.select(
      _index,
    )..where((t) => _isSlot(t, slot))).getSingleOrNull();
    if (row != null) {
      state = (live: row.liveGeneration, building: row.buildingGeneration);
    } else if (create) {
      await _tables.create(tableOf(slot.kind, slot.scope, 0));
      await _db
          .into(_index)
          .insert(
            SearchIndexCompanion.insert(
              kind: slot.kind,
              userId: slot.scope,
              liveGeneration: 0,
              storageVersion: searchStorageVersion,
            ),
          );
      state = (live: 0, building: null);
    } else {
      return null;
    }
    _generations[slot] = state;
    final generation = state.building ?? state.live;
    return (
      table: tableOf(slot.kind, slot.scope, generation),
      generation: generation,
    );
  }

  Future<void> _dropSlot(
    String kind,
    String userId,
    List<int> generations,
  ) async {
    for (final generation in generations) {
      await _tables.drop(tableOf(kind, userId, generation));
    }
    await (_db.delete(
      _lookup,
    )..where((t) => t.kind.equals(kind) & t.userId.equals(userId))).go();
    await (_db.delete(
      _index,
    )..where((t) => _isSlot(t, (kind: kind, scope: userId)))).go();
  }

  static Expression<bool> _isSlot(SearchIndex t, _Slot slot) =>
      t.kind.equals(slot.kind) & t.userId.equals(slot.scope);

  static const String _queuedWithSeq =
      'SELECT 1 FROM search_queue '
      'WHERE seq = ? AND kind = ? AND entity_id = ? AND user_id = ?';
}
