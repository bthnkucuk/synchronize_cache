import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:rxdart/rxdart.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/fts_index.dart';
import 'package:search_engine/src/internal/fts_query.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/internal/segments.dart';
import 'package:search_engine/src/internal/sql_statement.dart';
import 'package:search_engine/src/models/search_document.dart';
import 'package:search_engine/src/models/search_query.dart';
import 'package:search_engine/src/models/search_results.dart';
import 'package:search_engine/src/models/search_write.dart';
import 'package:search_engine/src/search_database.dart';
import 'package:search_engine/src/transport/search_transport.dart';

/// The default [SearchTransport]: SQLite FTS5 in the app's own database, one
/// table per kind and user.
///
/// Diacritics are the tokenizer's business here
/// (`trigram remove_diacritics 1`), so `sehir` finds `şehir` and the
/// highlight still reads `şehir`. What the tokenizer does not fold — `ı`,
/// `ß`, `ø`, `ά` — is handled on the query side; see [SearchFolding].
@immutable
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
  }) : _index = FtsIndex(db),
       _db = db,
       _config = config,
       _folding = QueryFolding(
         foldings: config.foldings,
         extra: config.queryVariants,
       );

  final SearchDatabaseMixin _db;
  final FtsIndex _index;
  final QueryFolding _folding;
  final SearchConfig _config;

  @override
  Future<Set<String>> prepare(Set<String> kinds, {required String userId}) =>
      _index.reconcile(kinds, userId: userId);

  @override
  Future<void> upsert(SearchDocument document) =>
      _write(() => _index.write(document, keepContent: false));

  @override
  Future<void> upsertText(SearchDocument document) =>
      _write(() => _index.write(document, keepContent: true));

  @override
  Future<void> upsertContent({
    required String originalId,
    required String kind,
    required String userId,
    required String content,
    int? ifQueuedSeq,
  }) => _write(
    () => _index.writeContent(
      originalId: originalId,
      kind: kind,
      userId: userId,
      content: content,
      ifQueuedSeq: ifQueuedSeq,
    ),
  );

  @override
  Future<void> delete({
    required String originalId,
    required String kind,
    required String userId,
  }) => _write(
    () => _index.remove(originalId: originalId, kind: kind, userId: userId),
  );

  @override
  Future<void> writeAll(List<SearchWrite> writes) =>
      _write(() => _index.writeAll(writes));

  @override
  Future<void> deleteKind({required String userId, required String kind}) =>
      _write(() => _index.removeKind(userId: userId, kind: kind));

  @override
  Future<void> deleteUser({required String userId}) =>
      _write(() => _index.removeUser(userId: userId));

  @override
  Future<void> beginRebuild(String kind, {required String userId}) =>
      _index.beginRebuild(kind, userId: userId);

  @override
  Future<void> finishRebuild(String kind, {required String userId}) =>
      _index.finishRebuild(kind, userId: userId);

  @override
  bool isRebuilding(String kind, {required String userId}) =>
      _index.isRebuilding(kind, userId: userId);

  @override
  Future<void> writeBatch(Future<void> Function() writes) async {
    try {
      await _db.runSearchBatch(writes);
    } catch (_) {
      // Rolled back — and with it any table a first document of a kind and
      // user made the batch create: what the index remembers is read again.
      await _index.reload();
      rethrow;
    }
  }

  /// One write in a transaction of its own, unless a batch already opened
  /// one; and, when the transaction is this write's and fails, the index
  /// told that it was rolled back (a batch's is told in [writeBatch]).
  Future<void> _write(Future<void> Function() body) async {
    try {
      await _db.writeSearch(body);
    } catch (_) {
      if (Zone.current[#searchEngineBatch] != true) await _index.reload();
      rethrow;
    }
  }

  @override
  Future<void> merge(Iterable<String> kinds, {required String userId}) =>
      _index.merge(kinds, userId: userId, maxSegments: _config.maxSegments);

  @override
  Stream<void> changes(List<String> kinds) => _db.tableUpdates(
    TableUpdateQuery.allOf([
      for (final kind in kinds)
        TableUpdateQuery.onTableName(FtsIndex.channelOf(kind)),
    ]),
  );

  @override
  Future<void> optimize(Iterable<String> kinds) => _index.optimize(kinds);

  @override
  Future<Set<String>> verify(
    Iterable<String> kinds, {
    required String userId,
  }) => _index.verify(kinds, userId: userId);

  @override
  Future<SearchResults> search(
    SearchQuery query, {
    required String userId,
    required List<String> kinds,
  }) async {
    final took = Stopwatch()..start();
    // Nothing long enough to look up: the answer is "too short", and no
    // statement is worth running for it.
    if (isTooShort(query.text, _config.minQueryLength)) return _tooShort(query);
    // The query's words and their spellings, once for every kind.
    final terms = searchableTerms(_folding, query.text);
    if (terms.isEmpty) {
      return SearchResults(query: query, groups: const [], took: took.elapsed);
    }
    // What the hits are marked with, folded like the text once per search.
    final variants = foldedVariants(terms);
    final groups = <SearchGroup>[];
    final failedKinds = <String, Object>{};
    var usedFallback = false;
    for (final kind in kinds) {
      // One transaction per kind, and the live generation resolved inside
      // it: a rebuild's swap is a transaction too, so it is either entirely
      // before this one or entirely after it. Without that, a search can
      // resolve a generation and then run its statements against the table
      // the swap has just dropped — `no such table: global_search__…__g0`,
      // out of a search the app did nothing wrong to ask for.
      final ({bool fallback, SearchGroup? group})? found;
      try {
        found = await _db.transaction(() async {
          final branches = await _index.liveOf(kind, userId: userId);
          if (branches.isEmpty) return null;
          final plan = FtsQuery(
            query: query,
            userId: userId,
            kind: kind,
            branches: branches,
            terms: terms,
            config: _config,
          );
          return (
            fallback: plan.needsFallback,
            group: plan.needsFallback
                ? await _fallbackGroup(plan, variants)
                : await _group(plan, variants),
          );
        });
      } catch (error) {
        // One damaged table must not take the answers of every other kind
        // with it: the kind is left out and named, and the engine repairs
        // it. Anything else — a database that is gone, a statement that is
        // wrong — fails the search, as it always did.
        if (!_isDamage(error)) rethrow;
        failedKinds[kind] = error;
        continue;
      }
      if (found == null) continue;
      usedFallback |= found.fallback;
      if (found.group case final group?) groups.add(group);
    }
    return SearchResults(
      query: query,
      groups: groups,
      took: took.elapsed,
      usedFallback: usedFallback,
      failedKinds: failedKinds,
    );
  }

  @override
  Stream<SearchResults> watchSearch(
    SearchQuery query, {
    required String userId,
    required List<String> kinds,
  }) {
    if (isTooShort(query.text, _config.minQueryLength)) {
      return Stream.value(_tooShort(query));
    }
    // FTS5 tables cannot be watched, so every write says which kind it
    // changed and a search listens to the kinds it asked about: a hundred
    // thousand documents of another kind cost a notes search nothing, which
    // is the whole point of one table per kind. The throttle says how often
    // a change is worth acting on, and its trailing edge makes sure the
    // state everything settles in is delivered.
    final changed = changes(kinds)
        .throttleTime(_config.watchThrottle, trailing: true, leading: false);
    return Rx.merge([Stream<void>.value(null), changed])
        .asyncMap((_) => search(query, userId: userId, kinds: kinds));
  }

  /// A query nobody typed enough of, answered without reading anything.
  SearchResults _tooShort(SearchQuery query) => SearchResults(
    query: query,
    groups: const [],
    took: Duration.zero,
    tooShort: true,
  );

  /// Two statements: the page, which carries the total, and the text of
  /// what is on it — marked here, not by FTS5 (see `markVariants`).
  Future<SearchGroup?> _group(FtsQuery plan, List<String> variants) async {
    final page = await _rows(plan.page());
    if (page.isEmpty) return null;
    // The page's rowids, table by table: rowids of different tables collide,
    // and every table's text is read with one statement of its own.
    final rowidsByOwner = <String, List<int>>{};
    for (final row in page) {
      rowidsByOwner
          .putIfAbsent(row.read<String>('owner'), () => [])
          .add(row.read<int>('fts_rowid'));
    }
    final texts = <(String, int), QueryRow>{};
    for (final branch in plan.branches) {
      final rowids = rowidsByOwner[branch.scope];
      if (rowids == null) continue;
      for (final row in await _rows(plan.texts(branch, rowids))) {
        texts[(branch.scope, row.read<int>('fts_rowid'))] = row;
      }
    }
    return SearchGroup(
      kind: plan.kind,
      total: page.first.read<int>('total'),
      hits: [
        for (final row in page)
          _hitOf(
            plan.kind,
            row,
            text:
                texts[(row.read<String>('owner'), row.read<int>('fts_rowid'))],
            variants: variants,
          ),
      ],
    );
  }

  /// The fallback reads the titles and descriptions it matched on along
  /// with the page; it never looks at the content, so there is no snippet.
  Future<SearchGroup?> _fallbackGroup(
    FtsQuery plan,
    List<String> variants,
  ) async {
    final page = await _rows(plan.fallbackPage());
    if (page.isEmpty) return null;
    return SearchGroup(
      kind: plan.kind,
      total: page.first.read<int>('total'),
      hits: [
        for (final row in page)
          _hitOf(plan.kind, row, text: row, variants: variants, content: false),
      ],
    );
  }

  /// A hit from a page row and the text it was built from. A row whose text
  /// is gone — deleted between the two statements — is a hit without marks.
  SearchHit _hitOf(
    String kind,
    QueryRow row, {
    required QueryRow? text,
    required List<String> variants,
    bool content = true,
  }) => SearchHit(
    kind: kind,
    id: row.read<String>('original_id'),
    userId: row.read<String>('user_id'),
    scope: row.readNullable<String>('scope'),
    updatedAt: switch (row.readNullable<int>('updated_at_ms')) {
      final ms? => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
      null => null,
    },
    title: markVariants(text?.read<String>('title') ?? '', variants),
    description: markVariants(
      text?.read<String>('description') ?? '',
      variants,
    ),
    snippet: content
        ? snippetOf(
            text?.read<String>('content') ?? '',
            variants,
            tokens: _config.snippetTokens,
          )
        : const [],
  );

  Future<List<QueryRow>> _rows(Statement statement) =>
      _db.customSelect(statement.sql, variables: statement.variables).get();

  /// Whether [error] is SQLite saying that what it read is damaged — the
  /// `SQLITE_CORRUPT` family, FTS5's `corruption found reading blob`
  /// included.
  ///
  /// Told by SQLite's own words for it, which every build uses and which
  /// survive whatever carried the error here: through an isolate or a web
  /// worker it comes as the remote error's text, and this package does not
  /// depend on `sqlite3` to name its exception type.
  static bool _isDamage(Object error) =>
      '$error'.contains('database disk image is malformed');
}
