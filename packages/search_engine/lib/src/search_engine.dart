import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/after_pass.dart';
import 'package:search_engine/src/internal/bindings.dart';
import 'package:search_engine/src/internal/engine_services.dart';
import 'package:search_engine/src/internal/event_emitter.dart';
import 'package:search_engine/src/internal/fts_query.dart';
import 'package:search_engine/src/internal/pause_switch.dart';
import 'package:search_engine/src/internal/row_reader.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/internal/user_follower.dart';
import 'package:search_engine/src/internal/wake_ups.dart';
import 'package:search_engine/src/models/index_state.dart';
import 'package:search_engine/src/models/index_stats.dart';
import 'package:search_engine/src/models/search_query.dart';
import 'package:search_engine/src/models/search_results.dart';
import 'package:search_engine/src/models/searchable.dart';
import 'package:search_engine/src/models/stuck_document.dart';
import 'package:search_engine/src/search_events.dart';
import 'package:search_engine/src/search_database.dart';
import 'package:search_engine/src/transport/drift_fts_search_transport.dart';
import 'package:search_engine/src/transport/search_transport.dart';
import 'package:rxdart/rxdart.dart';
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
class SearchEngine<DB extends GeneratedDatabase>({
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
    checkSearchDatabase(_db);
    _bindings = resolveBindings(tables);
  }

  final SearchTransport? _givenTransport = transport;
  final DateTime Function() _now = clock ?? DateTime.now;

  late final Map<String, SourceBinding> _bindings;

  // Built on first use: by then the constructor has checked the database.
  late final SearchDatabaseMixin _searchDb = _db as SearchDatabaseMixin;
  late final SearchTransport _transport =
      _givenTransport ?? DriftFtsSearchTransport(_searchDb, config: _config);
  late final SearchServices _services = SearchServices(
    db: _db,
    transport: _transport,
    config: _config,
    bindings: _bindings,
    events: _events,
    onRebuild: (event) => _lastRebuild = event,
    clock: _now,
  );
  late final WakeUps _wakeUps = WakeUps(
    debounce: _config.indexDebounce,
    onWake: _drainInBackground,
  );
  late final PauseSwitch _pause = PauseSwitch(onChanged: _stateChanged);
  late final AfterPass _afterPass = AfterPass(
    queue: _services.queue,
    transport: _transport,
    config: _config,
    bindings: _bindings,
  );
  late final RowReader _rows = RowReader(db: _db, bindings: _bindings);
  late final UserFollower _follower = UserFollower(
    start: (userId) => start(userId: userId),
    stop: stop,
    onError: (error, stackTrace) =>
        _events.emit(IndexingErrorEvent(error, stackTrace)),
  );

  /// Serializes [start] and [stop]: two sign-ins that overlap end with the
  /// user of the last one attached, not with half of each.
  final Lock _lifecycle = Lock();

  /// One indexing pass at a time, whoever asked for it.
  final Lock _drainLock = Lock();

  final StreamController<SearchEvent> _events =
      StreamController<SearchEvent>.broadcast();
  final StreamController<String?> _userChanges =
      StreamController<String?>.broadcast();

  /// "A pass started", "a pass is over", "paused", "resumed": engine state
  /// that no table holds, told to the streams that show it.
  final StreamController<void> _stateChanges =
      StreamController<void>.broadcast();

  String? _userId;
  bool _disposed = false;
  bool _isIndexing = false;
  RebuildStarted? _lastRebuild;

  /// What the last [_prepareStorage] found and the next backfill has to act
  /// on: kinds whose documents are of an older shape, and whether the
  /// package's own tables had to be built again.
  final Set<String> _staleKinds = {};
  bool _storageRebuilt = false;

  /// What the engine is doing, for progress, logging and error reporting.
  /// Broadcast: listen as often as you like, or not at all.
  ///
  /// It says nothing about what happened before anyone listened, which is a
  /// problem for exactly one event: an app that awaits [start] before its
  /// first frame can never hear the [RebuildStarted] of that start — and a
  /// rebuild the engine decided on by itself is the one it would want to
  /// show. [lastRebuild] is there for that.
  Stream<SearchEvent> get events => _events.stream;

  /// The last rebuild this engine started, `null` when it has started none.
  ///
  /// Kept because [events] cannot be listened to early enough: a repair of
  /// the package's own storage, or a bumped `indexVersion`, is decided
  /// inside [start]. `lastRebuild?.reason` is why the index is being filled
  /// again, `kinds` which ones, and `at` when it began.
  RebuildStarted? get lastRebuild => _lastRebuild;

  /// The signed-in user whose rows are being indexed, `null` while stopped.
  String? get userId => _userId;

  /// The index backend the engine writes to and searches: the one passed to
  /// the constructor, or the SQLite FTS5 index it built for [SearchEngine]'s
  /// database.
  SearchTransport get transport => _transport;

  /// The configuration this engine was built with.
  SearchConfig get config => _config;

  /// The kinds this engine indexes, in the order they were registered —
  /// which is the order results are grouped in.
  List<String> get kinds => _bindings.keys.toList();

  /// Attaches the engine to [userId] and starts indexing that user's rows.
  ///
  /// Installs the queue triggers (and removes stale ones), queues everything
  /// that was never indexed for this user, and wakes the drain up. It does
  /// not wait for the index to be complete — a fresh device would block
  /// sign-in for as long as its first backfill takes. Await [indexNow] when
  /// you need the index to be current.
  ///
  /// Calling it again for another user switches: the rows of the first user
  /// stay indexed and searchable when that user signs in again.
  ///
  /// An app without accounts calls `start()`: [userId] defaults to `''`,
  /// the scope every row without an owner is indexed under — the rows of a
  /// table without a user column, and those whose user column is null or
  /// empty. There is no user id to invent.
  Future<void> start({String userId = ''}) {
    _checkNotDisposed();
    return _lifecycle.synchronized(() async {
      _checkNotDisposed();
      await _detach();
      _announce(userId);
      await _prepareStorage();
      await _services.triggers.reconcile(_bindings.values);
      await _services.backfill.ensureUpToDate(
        userId,
        stale: _staleKinds.toSet(),
        storageRebuilt: _storageRebuilt,
      );
      _staleKinds.clear();
      _storageRebuilt = false;
      _wakeUps.listenTo(_db, [
        for (final binding in _bindings.values) ...[
          binding.table.actualTableName,
          // A child row that changed queues its parent, so a write to one of
          // them is a reason to look at the queue too.
          for (final dependency in binding.dependencies)
            dependency.table.actualTableName,
        ],
      ]);
      _wakeUps.afterWrite();
    });
  }

  /// Detaches from the current user. Queued rows stay queued and the
  /// triggers stay installed, so writes that happen while nobody is signed in
  /// are indexed at the next [start].
  Future<void> stop() {
    _checkNotDisposed();
    return _lifecycle.synchronized(() async {
      _checkNotDisposed();
      await _detach();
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
    _requireUser('indexNow()');
    if (isPaused) {
      throw StateError(
        'SearchEngine.indexNow() was called while indexing is paused. Call '
        'resume() first, or do the work inside withoutIndexing(…).',
      );
    }
    return _drain();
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
  Future<SearchResults> search(SearchQuery query) => _transport.search(
    query,
    userId: _requireUser('search()'),
    kinds: _kindsFor(query),
  );

  /// [search] as a stream: a fresh result whenever the index changes for one
  /// of the queried kinds.
  ///
  /// Re-runs at most once per `SearchConfig.watchThrottle` — a bulk drain
  /// writes hundreds of batches, and a list that re-ran for each of them
  /// would keep a device busy for nothing — and always ends on the state the
  /// index settles in.
  Stream<SearchResults> watch(SearchQuery query) => _transport.watchSearch(
    query,
    userId: _requireUser('watch()'),
    kinds: _kindsFor(query),
  );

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
  /// [SearchQuery.text] for what a trailing one means.
  Stream<SearchResults> results(
    Stream<String> input, {
    Set<String>? kinds,
    String? scope,
    SearchSort sort = SearchSort.relevance,
    int limit = 20,
    Duration debounce = const Duration(milliseconds: 250),
  }) {
    _requireUser('results()');
    return input.distinct().switchMap((text) {
      final query = SearchQuery(
        text: text,
        kinds: kinds,
        scope: scope,
        sort: sort,
        limit: limit,
      );
      // Nothing to search for, and nothing to wait for either.
      if (text.trim().isEmpty) {
        return Stream.value(
          SearchResults(query: query, groups: const [], took: Duration.zero),
        );
      }
      // A query the engine will not run is answered now: waiting out the
      // debounce first would only make the field feel slow.
      final asked = isTooShort(text, _config.minQueryLength)
          ? Stream.value(query)
          : TimerStream(query, debounce);
      return asked.switchMap(watch);
    });
  }

  /// The rows behind [hits] — one query per kind, and a hit whose row is
  /// gone is simply not in the answer.
  ///
  /// [Row] is the data class of the tables you are asking about; hits of a
  /// kind whose rows are something else are left out.
  Future<Map<SearchHit, Row>> rowsOf<Row>(Iterable<SearchHit> hits) {
    _checkNotDisposed();
    return _rows.rowsOf<Row>(hits);
  }

  /// The row behind one hit, or `null` when it is gone.
  Future<Row?> rowOf<Row>(SearchHit hit) async =>
      (await rowsOf<Row>([hit]))[hit];

  /// The kinds [query] asks for, in registration order.
  List<String> _kindsFor(SearchQuery query) => [
    for (final kind in _bindings.keys)
      if (query.kinds?.contains(kind) ?? true) kind,
  ];

  /// Throws away the documents of [kinds] — all of them when it is `null` —
  /// and builds them again from the rows of the signed-in user. For an index
  /// that has to be repaired without bumping [SearchConfig.indexVersion] for
  /// everybody. Emits [RebuildStarted].
  Future<IndexStats> rebuild({Set<String>? kinds}) async {
    await _services.backfill.rebuild(
      userId: _requireUser('rebuild()'),
      kinds: kinds,
    );
    return _drain();
  }

  /// Stops indexing until [resume]. Writes keep being queued — the triggers
  /// know nothing about this — so nothing is lost; a pass that is running
  /// ends at the next batch boundary.
  ///
  /// For bulk work: an import, a migration, a sync of a hundred thousand
  /// rows. Counted, so nested pauses behave.
  void pause() {
    _checkNotDisposed();
    _pause.pause();
  }

  /// Lets indexing go on again, and wakes a pass up when the last pause is
  /// lifted.
  void resume() {
    _checkNotDisposed();
    if (_pause.resume()) _wakeUps.afterWrite();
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

  /// Whether indexing is paused.
  bool get isPaused => _pause.isPaused;

  /// Merges each kind's index into one b-tree: the fastest searches, at the
  /// price of blocking writes while it runs. The engine does bounded merge
  /// steps by itself after a large pass; call this when the device is idle
  /// and the app knows it.
  Future<void> optimize({Set<String>? kinds}) =>
      _transport.optimize(kinds ?? _requireKinds());

  /// Checks the index tables and rebuilds the kinds SQLite reports as
  /// damaged, returning them. A search of a rebuilt kind keeps answering
  /// from the old table, with everything that was in it, until the new one
  /// takes over.
  Future<Set<String>> verify({Set<String>? kinds}) async {
    final broken = await _transport.verify(kinds ?? _requireKinds());
    if (broken.isNotEmpty && _userId != null) await rebuild(kinds: broken);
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
    _checkNotDisposed();
    return _lifecycle.synchronized(() async {
      _checkNotDisposed();
      if (_userId == userId) {
        await _detach();
        _announce(null);
      }
      await _prepareStorage();
      await _services.backfill.clear(userId);
    });
  }

  /// The documents that used up their retry budget, newest attempt last.
  Future<List<StuckDocument>> getStuckDocuments({Set<String>? kinds}) =>
      _services.stuck.getStuck(
        userId: _requireUser('getStuckDocuments()'),
        kinds: kinds,
      );

  /// Gives the stuck documents a fresh budget and makes them due now. Their
  /// last error is kept until an attempt succeeds.
  Future<void> retryStuckDocuments({Set<String>? kinds}) async {
    await _services.stuck.retry(
      userId: _requireUser('retryStuckDocuments()'),
      kinds: kinds,
    );
    _wakeUps.afterWrite();
  }

  /// Gives up on the stuck documents: their queue rows go, and what is
  /// already in the index stays exactly as it is — a title indexed before
  /// the content started failing is still findable. Such a row is indexed
  /// again when it next changes, or after [rebuild].
  Future<void> dropStuckDocuments({Set<String>? kinds}) => _services.stuck.drop(
    userId: _requireUser('dropStuckDocuments()'),
    kinds: kinds,
  );

  /// How far the index is, and whether it is moving — for a status line. It
  /// follows the signed-in user and reports zeroes while nobody is.
  ///
  /// Throttled like [watch]: while a pass writes batch after batch the
  /// numbers are read again at most once per `SearchConfig.watchThrottle`,
  /// and always once more after the last write, so the state the index
  /// settles in is the one that is shown. A pass starting or ending, and a
  /// pause, are shown at once. A state equal to the one before is not
  /// emitted again.
  Stream<IndexState> watchIndexState() => _userChanges.stream
      .startWith(_userId)
      .distinct()
      .switchMap(
        (userId) => userId == null
            ? Stream.value(const IndexState())
            : _services.indexState.watch(
                userId: userId,
                maxTryCount: _config.maxTryCount,
                sources: _watchedTables,
                engineChanges: _stateChanges.stream,
                isIndexing: () => _isIndexing,
                isPaused: () => isPaused,
              ),
      );

  /// The tables a write to which can put something in the queue.
  Set<ResultSetImplementation<Table, Object?>> get _watchedTables => {
    for (final binding in _bindings.values) ...[
      binding.table,
      for (final dependency in binding.dependencies) dependency.table,
    ],
  };

  /// Follows the signed-in user — the whole auth binding an app used to
  /// write by hand: a user id starts the engine for them, a `null` stops it.
  ///
  /// Requests are applied in order, the same user twice is one start, and
  /// two that arrive together start only the later one. A [start] that fails
  /// becomes an [IndexingErrorEvent] rather than an error nobody catches.
  /// Cancelling the subscription stops following and leaves the engine
  /// attached to whoever it was attached to.
  StreamSubscription<String?> followUser(Stream<String?> userIds) {
    _checkNotDisposed();
    return _follower.follow(userIds);
  }

  /// Releases the engine for good: after this every call throws, and the
  /// pass that may still be running says nothing more.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _userId = null;
    unawaited(_wakeUps.detach());
    unawaited(_userChanges.close());
    unawaited(_stateChanges.close());
    unawaited(_events.close());
  }

  /// The storage this engine works on, ready: its own tables repaired when a
  /// release of this package changed them, and one index table per kind.
  ///
  /// What it learns — kinds whose documents are of an older shape, and
  /// whether the tables had to be built again — is kept until a backfill
  /// acts on it, so a [clear] that prepares the storage does not swallow
  /// what the next [start] has to know.
  Future<void> _prepareStorage() async {
    _storageRebuilt |= await _searchDb.healSearchStorage();
    _staleKinds.addAll(await _transport.prepare(_bindings.keys.toSet()));
  }

  Future<void> _detach() async {
    await _wakeUps.detach();
    // Let an indexing pass that is under way finish, so no document of the
    // old user is written after this returns.
    await _drainLock.synchronized(() async {});
  }

  /// Records the user and tells everything that follows them.
  void _announce(String? userId) {
    _userId = userId;
    if (!_userChanges.isClosed) _userChanges.add(userId);
  }

  /// The registered kinds, with the disposed check every entry point does.
  Iterable<String> _requireKinds() {
    _checkNotDisposed();
    return _bindings.keys;
  }

  String _requireUser(String call) {
    _checkNotDisposed();
    final userId = _userId;
    if (userId == null) {
      throw StateError(
        'SearchEngine.$call has no user to work for. Call '
        'start(userId: …) first — or start() in an app without accounts.',
      );
    }
    return userId;
  }

  // A wake-up has nobody to report to: what went wrong is on the queue row,
  // or was announced as an [IndexingErrorEvent] by the pass itself.
  void _drainInBackground() =>
      unawaited(_drain().catchError((Object _) => const IndexStats()));

  Future<IndexStats> _drain() => _drainLock.synchronized(() async {
    final userId = _userId;
    if (userId == null || _disposed || isPaused) return const IndexStats();
    _setIndexing(indexing: true);
    try {
      final stats = await _services.index.drain(
        userId: userId,
        // [dispose] cannot wait for a pass that is running; this is how the
        // pass notices, at the next batch, that nobody is listening any more.
        shouldContinue: () => !_disposed && !isPaused && _userId == userId,
      );
      await _afterPass.swapRebuiltKinds(userId);
      await _afterPass.maintain(stats);
      await _armRetry(userId);
      return stats;
    } catch (error, stackTrace) {
      _events.emit(IndexingErrorEvent(error, stackTrace));
      rethrow;
    } finally {
      _setIndexing(indexing: false);
    }
  });

  /// "A pass is running" is engine state, not a row anywhere, so the streams
  /// that show it have to be told.
  void _setIndexing({required bool indexing}) {
    if (_isIndexing == indexing || _disposed) return;
    _isIndexing = indexing;
    _stateChanged();
  }

  void _stateChanged() {
    if (!_stateChanges.isClosed) _stateChanges.add(null);
  }

  /// Schedules the next pass for the earliest document that is waiting out a
  /// backoff.
  Future<void> _armRetry(String userId) async {
    final due = await _afterPass.nextWakeUp(userId);
    if (due == null || _disposed || _userId != userId) return;
    _wakeUps.afterBackoff(due.difference(_now()));
  }

  void _checkNotDisposed() {
    if (_disposed) {
      throw StateError(
        'This SearchEngine was disposed; create a new one to keep indexing.',
      );
    }
  }
}
