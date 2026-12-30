import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/fts_tables.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/models/search_document.dart';
import 'package:search_engine/src/models/search_write.dart';
import 'package:search_engine/src/search_database.dart';
import 'package:search_engine/src/tables/search_index.dart';
import 'package:search_engine/src/tables/search_index.drift.dart';
import 'package:search_engine/src/tables/search_lookup.dart';
import 'package:search_engine/src/tables/search_lookup.drift.dart';

/// What a document table holds, in this order: the text, and nothing else.
/// Where a hit came from — the id of its row, its owner, its scope, its
/// date — is in `search_lookup`, whose `id` is the document's rowid.
const List<String> _columns = ['title', 'description', 'content'];

/// SQLite builds before 3.32 accept at most 999 variables per statement.
const int _maxIdsPerQuery = 500;

/// The layout and tokenizer of the FTS5 tables — and of the lookup rows that
/// point into them. A package that changes either bumps this, and every kind
/// is written again from the rows.
///
/// 2: `generation` is part of the `search_lookup` key, so the two generations
/// of a rebuild coexist.
/// 3: one table per kind *and user*, and `search_index` keyed by `(kind,
/// user_id)`.
/// 4: `search_lookup.id` is the document's rowid in its FTS5 table, which
/// holds the text and nothing else, and a batch is written as one statement
/// batch in rowid order. A database of an earlier version is repaired by
/// `SearchEngine.start()` itself.
@internal
const int searchStorageVersion = 4;

/// One FTS5 table a search reads: its name, the generation its lookup rows
/// carry, and whose documents it holds — a user id, or `''` for the shared
/// ones.
@internal
typedef IndexTable = ({String table, int generation, String scope});

/// A kind and whose documents: what one FTS5 table (per generation) holds.
typedef _Slot = ({String kind, String scope});

/// A write and the table it goes into.
typedef _Planned = ({SearchWrite write, String table, int generation});

/// The FTS5 tables — one per kind and user, generation by generation.
///
/// One table per kind is the difference between reading one kind's postings
/// and reading the whole corpus before filtering it: 0.4 ms against 15 ms on
/// 20k documents, and worse than that on the web. One table per user on top
/// of that is what makes the owner filter disappear: an `UNINDEXED` column
/// is read from the content row, so a filter on it loaded the text of every
/// matching document. The tables are runtime objects like the triggers, so
/// [reconcile] creates what the rows of `search_index` say and drops what
/// they do not, and a table is created the moment the first document of a
/// kind and user is written.
///
/// A kind is rebuilt beside its live table, in the next generation, and the
/// two are swapped in one transaction once every row has had its turn. A
/// search therefore never falls into a hole while a rebuild runs, and never
/// into half an index either: the lookup rows of the two generations are
/// rows of their own, so what the live one answers until the swap is exactly
/// what it answered before, writes of the meantime included. A rebuild is
/// one user's: nobody else's table is touched.
@internal
final class FtsIndex {
  FtsIndex(this._db)
    : _tables = FtsTables(_db),
      _lookup = _db.searchLookupTable,
      _index = searchIndexTable(_db);

  final SearchDatabaseMixin _db;
  final FtsTables _tables;
  final TableInfo<SearchLookup, SearchLookupData> _lookup;
  final TableInfo<SearchIndex, SearchIndexRow> _index;

  final Map<_Slot, ({int live, int? building})> _generations = {};

  /// The table name of one generation of [kind] for [scope].
  static String tableOf(String kind, String scope, int generation) =>
      'global_search__${kind}__${scopeKey(scope)}__g$generation';

  /// The user in a table name: `shared` for `''`, otherwise the bytes of the
  /// id in hex — an id may hold anything, an identifier may not.
  static String scopeKey(String scope) => scope.isEmpty
      ? 'shared'
      : 'u${utf8.encode(scope).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';

  /// What a watch of [kind] listens to.
  ///
  /// Not a table: a name drift passes through its update stream, so a search
  /// of one kind is not woken by a hundred thousand documents of another.
  /// `search_lookup` is announced as well, for the counts that are about all
  /// of them.
  static String channelOf(String kind) => 'search_kind__$kind';

  /// Says that something of [kind] changed — and that `search_lookup` did,
  /// which every stream over the lookup rows (the index state, the scopes
  /// of a kind) listens to: a statement batch writes the rows with raw
  /// statements drift cannot attribute to a table, so nothing else would
  /// say so.
  void announce(String kind) => _db.notifyUpdates({
    TableUpdate(channelOf(kind)),
    TableUpdate(_lookup.actualTableName),
  });

  /// Whether [kind] is being rebuilt for [userId] right now.
  bool isRebuilding(String kind, {required String userId}) =>
      _generations[(kind: kind, scope: userId)]?.building != null;

  /// Every kind that has an index table, for anybody.
  Iterable<String> get kinds => {
    for (final slot in _generations.keys) slot.kind,
  };

  /// The tables a search of [kind] reads for [userId] — the user's own and
  /// the shared one, those that exist — as the database has them at this
  /// moment. The user's own comes first.
  ///
  /// Read from the rows the swap flips, not from the map in this object: the
  /// map is updated after the swap's transaction has committed, so a search
  /// that took a generation from it can be left holding the name of a table
  /// that is already dropped. Called inside the transaction that then runs
  /// the search, which is what keeps the answer true until it commits.
  Future<List<IndexTable>> liveOf(String kind, {required String userId}) async {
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

  /// Makes the database hold the tables its `search_index` rows describe, of
  /// [kinds] and nothing else, and says which kinds [userId] has to write
  /// again: a rebuild of theirs — or of the shared documents — that was
  /// interrupted, and tables written by another [searchStorageVersion].
  ///
  /// Everything else of this package's tables goes: the kinds an app no
  /// longer registers, the generations a swap did not get to drop, and the
  /// lookup rows that belonged to them. Another user's interrupted rebuild is
  /// abandoned — their live table answers on — and their tables of an older
  /// version wait for their next start.
  Future<Set<String>> reconcile(
    Set<String> kinds, {
    required String userId,
  }) async {
    _generations.clear();
    final stale = <String>{};
    final expected = <String>{};

    for (final row in await _db.select(_index).get()) {
      if (!kinds.contains(row.kind)) {
        await _dropRow(row);
        continue;
      }
      final slot = (kind: row.kind, scope: row.userId);
      _generations[slot] = (live: row.liveGeneration, building: null);
      // A table a migration dropped, or one that was never created.
      final live = tableOf(row.kind, row.userId, row.liveGeneration);
      await _tables.create(live);
      expected.add(live);

      final mine = row.userId == userId || row.userId.isEmpty;
      if (row.buildingGeneration case final building?) {
        // A rebuild that did not finish. The live table still answers; throw
        // the half-written one away and, for the user it belonged to, start
        // over.
        await _tables.drop(tableOf(row.kind, row.userId, building));
        await _clearBuilding(slot);
        if (mine) stale.add(row.kind);
      }
      if (mine && row.storageVersion != searchStorageVersion) {
        stale.add(row.kind);
      }
    }

    await _tables.dropUnexpected(expected);
    return stale;
  }

  /// Reads the generations again from `search_index` — after a transaction
  /// was rolled back. A write creates the table of a kind and user with its
  /// first document, inside the transaction of its batch, and remembers it
  /// here; when that transaction is rolled back the table and its row go
  /// with it, and what is remembered would say otherwise.
  Future<void> reload() async {
    _generations.clear();
    for (final row in await _db.select(_index).get()) {
      _generations[(kind: row.kind, scope: row.userId)] = (
        live: row.liveGeneration,
        building: row.buildingGeneration,
      );
    }
  }

  /// Starts a rebuild of [kind] for [userId]: an empty table beside the live
  /// one, which keeps answering until [finishRebuild] swaps them. Nothing to
  /// do while the user has no table of the kind — there is no hole to avoid.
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

  /// Swaps the new table in — in one transaction, so a search sees either
  /// all of the old documents or all of the new ones.
  Future<void> finishRebuild(String kind, {required String userId}) async {
    announce(kind);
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

  /// Writes [document]. With [keepContent] the text the content pass found
  /// earlier is carried over, inside SQLite — reading it into Dart first
  /// would cost a round trip per document.
  Future<void> write(SearchDocument document, {required bool keepContent}) =>
      writeAll([SearchUpsert(document, keepContent: keepContent)]);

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
  }) => writeAll([
    SearchContentWrite(
      originalId: originalId,
      kind: kind,
      userId: userId,
      content: content,
      ifQueuedSeq: ifQueuedSeq,
    ),
  ]);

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
  }) => writeAll([
    SearchDelete(originalId: originalId, kind: kind, userId: userId),
  ]);

  /// Writes [writes] — the writes of one batch of a pass — as one statement
  /// batch, in rowid order.
  ///
  /// Two things decide the shape. The round trips: on a device every
  /// statement is a message to the isolate or worker that runs SQLite —
  /// some 20 µs natively, far more on the web — and a document used to cost
  /// four of them, 400,000 for a first index of 100,000. And the order: FTS5
  /// keeps the terms of a transaction in memory and writes them out as one
  /// segment when it commits, unless a rowid arrives that is smaller than
  /// the one before it, which makes it write out what it has first. A batch
  /// in rowid order leaves one segment behind; the same batch in queue order
  /// left one per document, and a table in hundreds of pieces answers slowly
  /// until it is merged.
  ///
  /// So the documents that already have a rowid go first, ascending, and the
  /// new ones after them in the order they came: SQLite hands their rowids
  /// out in that order, above every existing one. The table of a kind and
  /// user is created before the batch when this is its first document.
  /// Throws when any statement failed, with nothing of the batch written;
  /// the engine then writes the documents one at a time to find the one it
  /// was.
  Future<void> writeAll(List<SearchWrite> writes) async {
    if (writes.isEmpty) return;

    // 1. The table of every write. A content write or a delete of a kind
    //    and user without a table has nothing to write into, and creating
    //    an empty table for it would only leave one behind.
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

    // 2. The rowids the documents already have — one read per kind and user.
    final ids = await _idsOf(planned);

    // 3. What has a rowid first, ascending; then what gets one, in order.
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
      announce(kind);
    }
  }

  /// Adds the statements of [item] to [batch], for the document with the
  /// rowid [id] — or, when it has none yet, for a new one. Returns whether
  /// anything is written at all.
  bool _statements(Batch batch, _Planned item, {required int? id}) {
    final lookup = _lookup.actualTableName;
    final table = item.table;
    switch (item.write) {
      case SearchUpsert(:final document, :final keepContent):
        final scope = document.scope;
        final updatedAtMs = document.updatedAt?.toUtc().millisecondsSinceEpoch;
        if (id == null) {
          // The FTS5 row takes the rowid SQLite just handed out to the
          // lookup row, read on the same connection before the insert of
          // its own takes its place.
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
              'INSERT INTO $table (rowid, ${_columns.join(', ')}) '
              'VALUES (last_insert_rowid(), ?, ?, ?)',
              [
                document.title,
                document.description,
                keepContent ? '' : document.content,
              ],
            );
        } else {
          // REPLACE on the same rowid: FTS5 removes the old row and writes
          // the new one without breaking the segment it is filling. The
          // content it keeps is read before the old row goes.
          batch
            ..customStatement(
              'UPDATE $lookup SET scope = ?, updated_at_ms = ? WHERE id = ?',
              [scope, updatedAtMs, id],
            )
            ..customStatement(
              'INSERT OR REPLACE INTO $table (rowid, ${_columns.join(', ')}) '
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

  /// The rowids of the documents of [planned] that are indexed already, by
  /// `(kind, user, original id)` — one read per kind and user, in chunks
  /// that stay under the variable limit of older SQLite builds.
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
      final all = originalIds.toList();
      for (var from = 0; from < all.length; from += _maxIdsPerQuery) {
        final chunk = all.sublist(
          from,
          math.min(from + _maxIdsPerQuery, all.length),
        );
        final rows = await _db
            .customSelect(
              'SELECT id, original_id FROM ${_lookup.actualTableName} '
              'WHERE kind = ? AND user_id = ? AND generation = ? '
              'AND original_id IN (${List.filled(chunk.length, '?').join(', ')})',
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

  /// Removes every document of [userId] that belongs to [kind]: the tables
  /// go, which costs nothing however many documents they held.
  Future<void> removeKind({
    required String userId,
    required String kind,
  }) async {
    announce(kind);
    final slot = (kind: kind, scope: userId);
    for (final generation in _bothGenerations(slot)) {
      await _tables.drop(tableOf(kind, userId, generation));
    }
    _generations.remove(slot);
    await (_db.delete(
      _lookup,
    )..where((t) => t.kind.equals(kind) & t.userId.equals(userId))).go();
    await (_db.delete(_index)..where((t) => _isSlot(t, slot))).go();
  }

  /// Removes every document of [userId], of every kind.
  Future<void> removeUser({required String userId}) async {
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
        await removeKind(userId: userId, kind: slot.kind);
      }
    }
    // Rows of tables this object never saw — another engine's, an older
    // release's — go with them.
    await (_db.delete(_lookup)..where((t) => t.userId.equals(userId))).go();
    await (_db.delete(_index)..where((t) => t.userId.equals(userId))).go();
  }

  /// Tidies the tables [userId] searches of [kinds] — their own and the
  /// shared ones — when they are in more than [maxSegments] pieces; the
  /// others are left alone. Called after every pass, so a table that was
  /// written in a hurry (a first index, a repair, a rebuild) is put back
  /// into shape as soon as the pass is over, and a table in shape costs
  /// one small read.
  Future<void> merge(
    Iterable<String> kinds, {
    required String userId,
    required int maxSegments,
  }) async {
    final wanted = kinds.toSet();
    for (final MapEntry(key: slot, value: state) in _generations.entries) {
      if (!wanted.contains(slot.kind)) continue;
      if (slot.scope != userId && slot.scope.isNotEmpty) continue;
      final table = tableOf(
        slot.kind,
        slot.scope,
        state.building ?? state.live,
      );
      if (await _tables.segmentsOf(table) > maxSegments) {
        await _tables.tidy(table);
      }
    }
  }

  /// Merges everything of [kinds] into one b-tree: the fastest searches, at
  /// the price of blocking writes while it runs. A table SQLite finds
  /// damaged is passed over (see [FtsTables.optimize]).
  Future<void> optimize(Iterable<String> kinds) async {
    await _tables.optimize(_writeTables(kinds));
  }

  /// Asks SQLite whether the tables [userId] searches for [kinds] — their
  /// own and the shared ones — are sound, and returns the kinds that are
  /// not.
  Future<Set<String>> verify(Iterable<String> kinds, {required String userId}) {
    final wanted = kinds.toSet();
    return _tables.verify([
      for (final MapEntry(key: slot, value: state) in _generations.entries)
        if (wanted.contains(slot.kind) &&
            (slot.scope == userId || slot.scope.isEmpty))
          (kind: slot.kind, table: tableOf(slot.kind, slot.scope, state.live)),
    ]);
  }

  /// The table a document of [slot] is written into — the one being built
  /// while a rebuild runs, the live one otherwise. With [create], the table
  /// and its `search_index` row are made when this is the first document of
  /// a kind and user; without it, a kind and user that have no table get
  /// `null`.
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

  List<String> _writeTables(Iterable<String> kinds) {
    final wanted = kinds.toSet();
    return [
      for (final MapEntry(key: slot, value: state) in _generations.entries)
        if (wanted.contains(slot.kind))
          tableOf(slot.kind, slot.scope, state.building ?? state.live),
    ];
  }

  /// Drops what [row] describes: its tables, its lookup rows, the row.
  Future<void> _dropRow(SearchIndexRow row) async {
    for (final generation in [row.liveGeneration, ?row.buildingGeneration]) {
      await _tables.drop(tableOf(row.kind, row.userId, generation));
    }
    await (_db.delete(_lookup)
          ..where((t) => t.kind.equals(row.kind) & t.userId.equals(row.userId)))
        .go();
    await (_db.delete(_index)
          ..where((t) => t.kind.equals(row.kind) & t.userId.equals(row.userId)))
        .go();
  }

  List<int> _bothGenerations(_Slot slot) => switch (_generations[slot]) {
    final state? => [state.live, ?state.building],
    null => const [],
  };

  Future<void> _clearBuilding(_Slot slot) =>
      (_db.update(_index)..where((t) => _isSlot(t, slot))).write(
        const SearchIndexCompanion(buildingGeneration: Value(null)),
      );

  static Expression<bool> _isSlot(SearchIndex t, _Slot slot) =>
      t.kind.equals(slot.kind) & t.userId.equals(slot.scope);

  static const String _queuedWithSeq =
      'SELECT 1 FROM search_queue '
      'WHERE seq = ? AND kind = ? AND entity_id = ? AND user_id = ?';
}
