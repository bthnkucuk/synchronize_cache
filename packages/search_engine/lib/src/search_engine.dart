import 'dart:async';

import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/engine_queries.dart';
import 'package:search_engine/src/internal/engine_state.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/internal/user_follower.dart';
import 'package:search_engine/src/internal/wake_ups.dart';
import 'package:search_engine/src/models/index_state.dart';
import 'package:search_engine/src/models/index_stats.dart';
import 'package:search_engine/src/models/search_query.dart';
import 'package:search_engine/src/models/search_results.dart';
import 'package:search_engine/src/models/searchable.dart';
import 'package:search_engine/src/models/stuck_document.dart';
import 'package:search_engine/src/search_database.dart';
import 'package:search_engine/src/search_events.dart';
import 'package:search_engine/src/services/backfill_service.dart';
import 'package:search_engine/src/services/content_service.dart';
import 'package:search_engine/src/services/index_service.dart';
import 'package:search_engine/src/services/index_state_service.dart';
import 'package:search_engine/src/services/scopes_service.dart';
import 'package:search_engine/src/services/search_queue_service.dart';
import 'package:search_engine/src/services/search_trigger_service.dart';
import 'package:search_engine/src/transport/drift_fts_search_transport.dart';
import 'package:search_engine/src/transport/search_transport.dart';
import 'package:synchronized/synchronized.dart';

/// Keeps a full-text index of the app's own tables up to date — the search
/// side of `SyncEngine`, with the same shape. What it takes off an app's
/// hands is in the documentation of the library itself.
///
/// ```dart
/// final search = SearchEngine(
///   db: db,
///   config: const SearchConfig(foldings: {SearchFolding.turkish}),
///   tables: [
///     db.projectNotes,                              // columns say it all
///     SearchableTable.of(db.todos, kind: 'todo'),   // overrides
///   ],
/// );
///
/// search.followUser(auth.userIds);   // or start(userId:) / stop() by hand;
///                                    // start() in an app without accounts
///
/// final results = await search.search(const SearchQuery(text: 'rhubarb'));
/// for (final group in results.groups) {
///   print('${group.kind}: ${group.total}');
///   for (final hit in group.hits) print(hit.plainTitle);
/// }
///
/// search.dispose();
/// ```
class SearchEngine<DB extends SearchDatabaseMixin>({
  required final DB _db,

  /// The tables to index: `db.<table>` for tables that mix in [Searchable],
  /// `SearchableTable.of(db.<table>, …)` for everything else. Listed
  /// explicitly, like the tables of `SyncEngine`.
  required List<SearchSource> tables,
  final SearchConfig _config = const SearchConfig(),

  /// Where documents are written and searched. Defaults to the SQLite FTS5
  /// index in the same database.
  SearchTransport? transport,

  /// Where the engine reads the time: retry schedules, backoff, how often a
  /// pass counts what is left, the moment a backfill happened. Only tests
  /// pass it, to move time on instead of waiting for it.
  @visibleForTesting DateTime Function()? clock,
}) {
  this {
    _bindings = resolveBindings(tables);
  }

  final SearchTransport? _givenTransport = transport;
  final DateTime Function() _now = clock ?? DateTime.now;

  late final Map<String, SourceBinding> _bindings;
  late final SearchTransport _transport =
      _givenTransport ?? DriftFtsSearchTransport(_db, config: _config);

  final EngineState _state = EngineState();
  final Lock _lifecycleLock = Lock();
  final Lock _drainLock = Lock();
  final Set<String> _staleKinds = {};
  bool _storageRebuilt = false;
  RebuildStarted? _lastRebuild;

  late final SearchQueueService _queue = SearchQueueService(_db);
  late final SearchTriggerService _triggers = SearchTriggerService(_db);
  late final BackfillService _backfill = BackfillService(
    db: _db,
    queue: _queue,
    transport: _transport,
    config: _config,
    bindings: _bindings,
    emit: _state.emit,
    onRebuild: (event) => _lastRebuild = event,
    clock: _now,
  );
  late final IndexService _index = IndexService(
    db: _db,
    emit: _state.emit,
    queue: _queue,
    content: ContentService(
      queue: _queue,
      transport: _transport,
      config: _config,
      clock: _now,
    ),
    transport: _transport,
    config: _config,
    bindings: _bindings,
    clock: _now,
  );
  late final WakeUps _wakeUps = WakeUps(
    debounce: _config.indexDebounce,
    onWake: _runInBackground,
    shouldWake: () =>
        !_state.isDisposed &&
        _state.userId != null &&
        !_state.attachment.isOver &&
        !_state.isPaused,
  );
  late final UserFollower _follower = UserFollower(
    start: (userId) => start(userId: userId),
    stop: stop,
    onError: (error, stackTrace) =>
        _state.emit(IndexingErrorEvent(error, stackTrace)),
  );
  late final EngineQueries _queries = EngineQueries(
    state: _state,
    db: _db,
    transport: _transport,
    config: _config,
    bindings: _bindings,
    clock: _now,
    indexState: IndexStateService(_db, throttle: _config.watchThrottle),
    scopes: ScopesService(_db, throttle: _config.watchThrottle),
    onDamageFound: _wakeUps.afterWrite,
  );

  /// What the engine is doing, for progress, logging and error reporting.
  /// Broadcast: listen as often as you like, or not at all.
  ///
  /// It says nothing about what happened before anyone listened, which is a
  /// problem for exactly one event: an app that awaits [start] before its
  /// first frame can never hear the [RebuildStarted] of that start — and a
  /// rebuild the engine decided on by itself is the one it would want to
  /// show. [lastRebuild] is there for that.
  Stream<SearchEvent> get events => _state.events.stream;

  /// The last rebuild this engine started, `null` when it has started none.
  ///
  /// Kept because [events] cannot be listened to early enough: a repair of
  /// the package's own storage, or a bumped `indexVersion`, is decided
  /// inside [start]. `lastRebuild?.reason` is why the index is being filled
  /// again, `kinds` which ones, and `at` when it began.
  RebuildStarted? get lastRebuild => _lastRebuild;

  /// The signed-in user whose rows are being indexed, `null` while stopped.
  String? get userId => _state.userId;

  /// The index backend the engine writes to and searches: the one passed to
  /// the constructor, or the SQLite FTS5 index it built for [SearchEngine]'s
  /// database.
  SearchTransport get transport => _transport;

  /// The configuration this engine was built with.
  SearchConfig get config => _config;

  /// The kinds this engine indexes, in the order they were registered —
  /// which is the order results are grouped in.
  List<String> get kinds => _bindings.keys.toList();

  /// Whether indexing is paused.
  bool get isPaused => _state.isPaused;

  /// Attaches the engine to [userId] and starts indexing that user's rows.
  ///
  /// Installs the queue triggers (and removes stale ones), queues everything
  /// that was never indexed for this user, and wakes the drain up. It does
  /// not wait for the index to be complete — a fresh device would block
  /// sign-in for as long as its first backfill takes. Await [indexNow] when
  /// you need the index to be current.
  ///
  /// Calling it again for another user switches: the rows of the first user
  /// stay indexed and searchable when that user signs in again. The pass
  /// that works for the first user ends first, as it does for [stop].
  ///
  /// An app without accounts calls `start()`: [userId] defaults to `''`,
  /// the scope every row without an owner is indexed under — the rows of a
  /// table without a user column, and those whose user column is null or
  /// empty. There is no user id to invent.
  Future<void> start({String userId = ''}) {
    _state.checkNotDisposed();
    return _lifecycleLock.synchronized(() async {
      _state.checkNotDisposed();
      await _detach();
      if (_state.isDisposed) return;
      if (_state.userId != null) _announce(null);
      _storageRebuilt |= await _db.healSearchStorage();
      _staleKinds.addAll(
        await _transport.prepare(_bindings.keys.toSet(), userId: userId),
      );
      if (_state.isDisposed) return;
      await _triggers.reconcile(_bindings.values);
      if (_state.isDisposed) return;
      await _backfill.ensureUpToDate(
        userId,
        stale: _staleKinds.toSet(),
        storageRebuilt: _storageRebuilt,
      );
      if (_state.isDisposed) return;
      _staleKinds.clear();
      _storageRebuilt = false;
      _announce(userId);
      _wakeUps
        ..listenTo(_db, [
          for (final binding in _bindings.values) ...[
            binding.table.actualTableName,
            for (final dependency in binding.dependencies)
              dependency.table.actualTableName,
          ],
        ])
        ..afterWrite();
    });
  }

  /// Detaches from the current user. Queued rows stay queued and the
  /// triggers stay installed, so writes that happen while nobody is signed in
  /// are indexed at the next [start].
  ///
  /// A pass that is running for the user ends first: it writes what its
  /// batch has, and no document of theirs is written after this returns.
  /// Its `content` callbacks are not waited for — one may never answer, and
  /// a sign-out cannot wait for it: what they return later is not written,
  /// and their documents stay queued, owing their content, for the user's
  /// next start.
  Future<void> stop() {
    _state.checkNotDisposed();
    return _lifecycleLock.synchronized(() async {
      _state.checkNotDisposed();
      await _detach();
      if (_state.isDisposed) return;
      _announce(null);
    });
  }

  /// Indexes everything that is due right now and reports what it did.
  ///
  /// What tests and "the sync has finished" hooks call: it ignores
  /// [SearchConfig.indexDebounce] and takes batch after batch until nothing
  /// is left. Documents that failed wait for their backoff instead of being
  /// tried again here.
  Future<IndexStats> indexNow() {
    _state.requireUser('indexNow()');
    if (_state.isPaused) {
      throw StateError(
        'SearchEngine.indexNow() was called while indexing is paused. Call '
        'resume() first, or do the work inside withoutIndexing(…).',
      );
    }
    return _runDrain();
  }

  /// Runs one search for the signed-in user.
  ///
  /// Results come grouped per kind, in the order the tables were registered,
  /// each group with the number of matches of that kind — so a screen can
  /// show "Notes (37)" next to "Todos (4)" and page through one of them
  /// without touching the others: `SearchQuery.limit` is per kind.
  ///
  /// What ranks first is where the match is (`SearchConfig.weights`: title,
  /// then description, then content), and among equals the row that changed
  /// last.
  ///
  /// A query whose every word is shorter than `SearchConfig.minQueryLength`
  /// is not run: the results come back empty with `tooShort` set, and
  /// nothing reaches the database. Three characters is what the index holds;
  /// an app whose words are shorter — Chinese, Japanese — lowers it and gets
  /// the `LIKE` fallback for those queries.
  ///
  /// A kind whose index SQLite finds damaged does not fail the search: the
  /// other kinds answer, the damaged one is named in
  /// `SearchResults.failedKinds` and reported once as an
  /// [IndexingErrorEvent], and the next pass checks it and builds it again,
  /// as [verify] does.
  Future<SearchResults> search(SearchQuery query) => _queries.search(query);

  /// [search] as a stream: a fresh result whenever the index changes for one
  /// of the queried kinds.
  ///
  /// Re-runs at most once per `SearchConfig.watchThrottle` — a bulk drain
  /// writes hundreds of batches, and a list that re-ran for each of them
  /// would keep a device busy for nothing — and always ends on the state the
  /// index settles in.
  ///
  /// It follows the signed-in user, as [watchIndexState] does: after a
  /// switch it answers for the new user and never again for the one before,
  /// while nobody is signed in it answers with no hits, and it ends when the
  /// engine is disposed. It can therefore be built before [start].
  Stream<SearchResults> watch(SearchQuery query) => _queries.watch(query);

  /// Search as the user types: the whole search field, in one line.
  ///
  /// ```dart
  /// // Once — in initState or a field, not in build.
  /// late final results = search.results(controller.textStream);
  /// ```
  ///
  /// Waits [debounce] after the last keystroke, drops the answer of a query
  /// the user has already typed past (an older, slower one can never
  /// overwrite a newer result), and answers an empty field with empty
  /// results at once.
  ///
  /// The list of the last thing typed stays live: it follows the index like
  /// [watch] does, so a document that is written while the reader is looking
  /// at the results appears in them. During a bulk load that is the
  /// difference between a screen that fills up and one that looks frozen.
  ///
  /// The text is passed on exactly as it was typed, spaces and all — see
  /// [SearchQuery.text] for what a trailing one means. `#tags` in it are
  /// text too; `parseScopeTags` is how a field turns them into [scopes].
  ///
  /// It follows the signed-in user like [watch]: a field built before the
  /// first [start] answers with no hits until somebody signs in, and one
  /// that stays on screen across a sign-out never shows the previous
  /// account.
  Stream<SearchResults> results(
    Stream<String> input, {
    Set<String>? kinds,
    String? scope,
    Set<String>? scopes,
    SearchSort sort = SearchSort.relevance,
    int limit = 20,
    Duration debounce = const Duration(milliseconds: 250),
  }) => _queries.results(
    input,
    kinds: kinds,
    scope: scope,
    scopes: scopes,
    sort: sort,
    limit: limit,
    debounce: debounce,
  );

  /// The scopes the signed-in user's documents of [kind] are in — the
  /// distinct `SearchText.scope` values of their own rows and of the shared
  /// ones, sorted by code point: what a screen offers as chips, to narrow a
  /// search with [SearchQuery.scopes].
  ///
  /// Read from the index, so it lists what a search can find: a row that
  /// is not indexed yet is not in it, and neither is what a rebuild has
  /// written but not swapped in. A kind without a scope column has none.
  /// It costs a few index lookups per scope, however many documents the
  /// kind has.
  ///
  /// Throws an [ArgumentError] for a kind this engine does not index, and
  /// a [StateError] while no user is attached, like [search].
  Future<List<String>> scopesOf(String kind) => _queries.scopesOf(kind);

  /// [scopesOf] as a stream: the list as it is, then a new one whenever
  /// indexing changes it.
  ///
  /// Read again at most once per `SearchConfig.watchThrottle` while the
  /// index is being written and always once more after the last write, and
  /// a list equal to the one before is not emitted — a batch of another
  /// kind, or one that only added documents to scopes already listed, says
  /// nothing. Like [watch], it follows the signed-in user: no scopes while
  /// nobody is signed in.
  Stream<List<String>> watchScopesOf(String kind) =>
      _queries.watchScopesOf(kind);

  /// The rows behind [hits] — one query per kind, and a hit whose row is
  /// gone is simply not in the answer.
  ///
  /// [Row] is the data class of the tables you are asking about; hits of a
  /// kind whose rows are something else are left out.
  Future<Map<SearchHit, Row>> rowsOf<Row>(Iterable<SearchHit> hits) =>
      _queries.rowsOf<Row>(hits);

  /// The row behind one hit, or `null` when it is gone.
  Future<Row?> rowOf<Row>(SearchHit hit) => _queries.rowOf<Row>(hit);

  /// Throws away the documents of [kinds] — all of them when it is `null` —
  /// and builds them again from the rows of the signed-in user. For an index
  /// that has to be repaired without bumping [SearchConfig.indexVersion] for
  /// everybody. Emits [RebuildStarted].
  Future<IndexStats> rebuild({Set<String>? kinds}) {
    _state.requireUser('rebuild()');
    return _runDrain(
      beforeDrain: (userId) async {
        final targets = kinds ?? _bindings.keys.toSet();
        _state.repairsDue.removeAll(targets);
        await _backfill.rebuild(userId: userId, kinds: kinds);
        _forgetRebuiltInPlace(userId, targets);
      },
    );
  }

  /// Stops indexing until [resume]. Writes keep being queued — the triggers
  /// know nothing about this — so nothing is lost; a pass that is running
  /// ends at the next batch boundary.
  ///
  /// For bulk work: an import, a migration, a sync of a hundred thousand
  /// rows. Counted, so nested pauses behave.
  void pause() {
    _state
      ..checkNotDisposed()
      ..pause();
    _wakeUps.cancel();
  }

  /// Lets indexing go on again, and wakes a pass up when the last pause is
  /// lifted.
  void resume() {
    _state.checkNotDisposed();
    if (_state.resume()) _wakeUps.afterWrite();
  }

  /// Runs [body] with indexing paused, whatever [body] does.
  Future<T> withoutIndexing<T>(Future<T> Function() body) async {
    pause();
    try {
      return await body();
    } finally {
      resume();
    }
  }

  /// Merges each kind's index into one b-tree: the fastest searches, at the
  /// price of blocking writes while it runs. The engine does bounded merge
  /// steps by itself after a large pass; call this when the device is idle
  /// and the app knows it. A table SQLite finds damaged — anybody's — is
  /// passed over: its user's next search finds it, and a pass builds it
  /// again.
  Future<void> optimize({Set<String>? kinds}) {
    _state.checkNotDisposed();
    return _transport.optimize(kinds ?? _bindings.keys);
  }

  /// Checks the index tables and rebuilds the kinds SQLite reports as
  /// damaged, returning them. A search of a rebuilt kind keeps answering
  /// from the old table, with everything that was in it, until the new one
  /// takes over — unless the old table cannot be read at all, in which case
  /// searches leave the kind out until then (`SearchResults.failedKinds`).
  ///
  /// The engine does this by itself for a kind a search found damaged; see
  /// [search].
  ///
  /// Only the signed-in user's tables and the shared ones are checked:
  /// another user's damaged table waits for their next sign-in, and does
  /// not stand in the way of anybody's `start()`, `clear()`, pass or search.
  Future<Set<String>> verify({Set<String>? kinds}) async {
    final userId = _state.requireUser('verify()');
    final broken = await _transport.verify(
      kinds ?? _bindings.keys,
      userId: userId,
    );
    if (broken.isNotEmpty) await rebuild(kinds: broken);
    return broken;
  }

  /// Removes everything that belongs to [userId]: documents, queued rows and
  /// what the engine remembers about them — the sign-out that wipes an
  /// account, and the hand-off from an anonymous user to a real one.
  ///
  /// Other users are untouched, and so are the shared documents of tables
  /// without a user column: those are indexed under `''`, which belongs to
  /// everybody who uses the database. `clear(userId: '')` is what removes
  /// them — the whole database is being handed over or thrown away — and the
  /// next `start()` of any user indexes them again.
  ///
  /// Allowed at any time: while stopped (the attached user is detached
  /// first), and on an engine that was never started — a sign-out can be the
  /// first thing an app asks of it, so it prepares the storage it is about
  /// to clear itself.
  Future<void> clear({required String userId}) {
    _state.checkNotDisposed();
    return _lifecycleLock.synchronized(() async {
      _state.checkNotDisposed();
      final wasAttached = _state.userId != null;
      if (_state.userId == userId) {
        await _detach();
        if (_state.isDisposed) return;
        _announce(null);
      }
      if (!wasAttached) {
        _storageRebuilt |= await _db.healSearchStorage();
        if (_state.isDisposed) return;
      }
      await _drainLock.synchronized(() async {
        if (_state.isDisposed) return;
        await _backfill.clear(userId);
      });
    });
  }

  /// The documents that used up their retry budget, newest attempt last.
  Future<List<StuckDocument>> getStuckDocuments({Set<String>? kinds}) =>
      _queue.getStuck(
        userId: _state.requireUser('getStuckDocuments()'),
        maxTryCount: _config.maxTryCount,
        kinds: kinds,
      );

  /// Gives the stuck documents a fresh budget and makes them due now. Their
  /// last error is kept until an attempt succeeds.
  Future<void> retryStuckDocuments({Set<String>? kinds}) async {
    final userId = _state.requireUser('retryStuckDocuments()');
    final attachment = _state.attachment;
    await _queue.retryStuck(
      userId: userId,
      maxTryCount: _config.maxTryCount,
      kinds: kinds,
    );
    if (!attachment.isOver && !_state.isPaused) _wakeUps.afterWrite();
  }

  /// Gives up on the stuck documents: their queue rows go, and what is
  /// already in the index stays exactly as it is — a title indexed before
  /// the content started failing is still findable. Such a row is indexed
  /// again when it next changes, or after [rebuild].
  Future<void> dropStuckDocuments({Set<String>? kinds}) => _queue.dropStuck(
    userId: _state.requireUser('dropStuckDocuments()'),
    maxTryCount: _config.maxTryCount,
    kinds: kinds,
  );

  /// How far the index is, and whether it is moving — for a status line. It
  /// follows the signed-in user, reports zeroes while nobody is, and ends
  /// when the engine is disposed.
  ///
  /// Throttled like [watch]: while a pass writes batch after batch the
  /// numbers are read again at most once per `SearchConfig.watchThrottle`,
  /// and always once more after the last write, so the state the index
  /// settles in is the one that is shown. A pass starting or ending, and a
  /// pause, are shown at once. A state equal to the one before is not
  /// emitted again.
  Stream<IndexState> watchIndexState() => _queries.watchIndexState();

  /// Follows the signed-in user — the whole auth binding an app used to
  /// write by hand: a user id starts the engine for them, a `null` stops it.
  ///
  /// Requests are applied in order, the same user twice is one start, and
  /// two that arrive together start only the later one. A [start] that fails
  /// becomes an [IndexingErrorEvent] rather than an error nobody catches.
  /// Cancelling the subscription stops following and leaves the engine
  /// attached to whoever it was attached to.
  StreamSubscription<String?> followUser(Stream<String?> userIds) {
    _state.checkNotDisposed();
    return _follower.follow(userIds);
  }

  /// Releases the engine for good: after this every call throws, the pass
  /// that may still be running says nothing more and waits for none of its
  /// `content` callbacks, and the streams that follow the user end.
  void dispose() {
    if (_state.isDisposed) return;
    _state.isDisposed = true;
    _state.attachment.end();
    _announce(null);
    _wakeUps.detach();
    _state.closeStreams();
  }

  void _runInBackground() =>
      unawaited(_runDrain().catchError((Object _) => const IndexStats()));

  Future<IndexStats> _runDrain({
    Future<void> Function(String userId)? beforeDrain,
  }) => _drainLock.synchronized(() async {
    final userId = _state.userId;
    final attachment = _state.attachment;
    if (userId == null || attachment.isOver || _state.isDisposed) {
      return const IndexStats();
    }
    if (beforeDrain != null) {
      await beforeDrain(userId);
      if (attachment.isOver || _state.isDisposed) return const IndexStats();
    }
    if (_state.isPaused) return const IndexStats();
    _wakeUps.cancelAfterWrite();
    try {
      if (_state.repairsDue.isNotEmpty) {
        _setIndexing(indexing: true);
        final due = _state.repairsDue.toSet();
        _state.repairsDue.clear();
        final broken = await _transport.verify(due, userId: userId);
        if (broken.isNotEmpty) {
          await _backfill.rebuild(userId: userId, kinds: broken);
          _forgetRebuiltInPlace(userId, broken);
        }
      }
      final stats = await _index.drain(
        userId: userId,
        attachment: attachment,
        shouldContinue: () => !attachment.isOver && !_state.isPaused,
        onStart: () => _setIndexing(indexing: true),
      );
      final swapped = await _swapRebuiltKinds(userId);
      _state.damagedKinds.removeAll(swapped);
      if (stats.indexed > 0 ||
          stats.removed > 0 ||
          stats.contentResolved > 0 ||
          swapped.isNotEmpty) {
        await _transport.merge(_bindings.keys, userId: userId);
      }
      final due = await _queue.nextAttemptAt(
        userId: userId,
        kinds: _bindings.keys.toSet(),
        maxTryCount: _config.maxTryCount,
      );
      if (!attachment.isOver) {
        if (due == null) {
          _wakeUps.cancelAfterBackoff();
        } else {
          _wakeUps.afterBackoff(due.difference(_now()));
        }
      }
      return stats;
    } catch (error, stackTrace) {
      _state.emit(IndexingErrorEvent(error, stackTrace));
      rethrow;
    } finally {
      _setIndexing(indexing: false);
    }
  });

  void _setIndexing({required bool indexing}) {
    if (_state.isIndexing == indexing || _state.isDisposed) return;
    _state
      ..isIndexing = indexing
      ..stateChanged();
  }

  void _forgetRebuiltInPlace(String userId, Set<String> kinds) {
    for (final kind in kinds) {
      final binding = _bindings[kind];
      if (binding == null) continue;
      final rebuilding = binding
          .userScopes(userId)
          .any((scope) => _transport.isRebuilding(kind, userId: scope));
      if (!rebuilding) _state.damagedKinds.remove(kind);
    }
  }

  Future<Set<String>> _swapRebuiltKinds(String userId) async {
    final swapped = <String>{};
    for (final binding in _bindings.values) {
      var didSwap = false;
      var stillRebuilding = false;
      for (final scope in binding.userScopes(userId)) {
        if (!_transport.isRebuilding(binding.kind, userId: scope)) continue;
        final left = await _queue.countUnattempted(
          userId: scope,
          kind: binding.kind,
        );
        if (left == 0) {
          await _transport.finishRebuild(binding.kind, userId: scope);
          didSwap = true;
        } else {
          stillRebuilding = true;
        }
      }
      if (didSwap && !stillRebuilding) swapped.add(binding.kind);
    }
    return swapped;
  }

  Future<void> _detach() async {
    _state.attachment.end();
    _wakeUps.detach();
    await _drainLock.synchronized(() async {});
  }

  void _announce(String? userId) {
    _state.userId = userId;
    if (userId != null) {
      _state
        ..attachment = Attachment()
        ..damagedKinds.clear()
        ..repairsDue.clear();
    }
    if (!_state.userChanges.isClosed) _state.userChanges.add(userId);
  }
}
