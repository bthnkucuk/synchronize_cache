import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:rxdart/rxdart.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/engine_state.dart';
import 'package:search_engine/src/internal/fts_query.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/models/index_state.dart';
import 'package:search_engine/src/models/search_query.dart';
import 'package:search_engine/src/models/search_results.dart';
import 'package:search_engine/src/search_events.dart';
import 'package:search_engine/src/services/index_state_service.dart';
import 'package:search_engine/src/services/scopes_service.dart';
import 'package:search_engine/src/transport/search_transport.dart';

/// What an engine answers: searches for the signed-in user — once, as a
/// stream, or as the user types — the rows behind their hits, and how far
/// the index is.
///
/// A search asked once answers for the user attached at that moment, and
/// needs one. A stream follows whoever is attached, the way `followUser`
/// makes the engine follow sign-in: it answers again for the next user,
/// with nothing while there is none, and ends with the engine — a list on
/// a screen that outlives a sign-out never shows the previous account.
@internal
final class const EngineQueries({
  required final EngineState _state,
  required final GeneratedDatabase _db,
  required final SearchTransport _transport,
  required final SearchConfig _config,
  required final Map<String, SourceBinding> _bindings,
  required final DateTime Function() _clock,
  required final IndexStateService _indexState,
  required final ScopesService _scopes,

  /// Woken when a search finds a kind damaged: the next pass repairs it.
  required final void Function() _onDamageFound,
}) {
  /// `SearchEngine.search`.
  Future<SearchResults> search(SearchQuery query) {
    final userId = _state.requireUser('search()');
    return _transport
        .search(query, userId: userId, kinds: _kindsFor(query))
        .then(_noticeDamage);
  }

  /// `SearchEngine.watch`.
  Stream<SearchResults> watch(SearchQuery query) {
    _state.checkNotDisposed();
    return _watching(query);
  }

  /// [query] watched for the user the engine is attached to, and again for
  /// every one it attaches to after that.
  Stream<SearchResults> _watching(SearchQuery query) {
    final kinds = _kindsFor(query);
    return _followingUser(
      (userId) => _watchFor(query, userId: userId, kinds: kinds),
      // What an empty index would answer: nothing — or, to a query too
      // short to run, that it is too short.
      nobody: SearchResults(
        query: query,
        groups: const [],
        took: Duration.zero,
        tooShort: isTooShort(query.text, _config.minQueryLength),
      ),
    );
  }

  /// [query] for [userId]: a fresh result whenever the index of the queried
  /// kinds changes, throttled — and, while a pass is writing, no more than
  /// once per `SearchConfig.watchThrottleWhileIndexing`, then once more the
  /// moment the pass is over. A search during a pass is slow (the pass has
  /// the database) and the pass is slower for every search, so a list that
  /// re-ran a few times a second for a minute would serve nobody.
  Stream<SearchResults> _watchFor(
    SearchQuery query, {
    required String userId,
    required List<String> kinds,
  }) {
    Future<SearchResults> run() => _transport
        .search(query, userId: userId, kinds: kinds)
        .then(_noticeDamage);
    if (isTooShort(query.text, _config.minQueryLength)) {
      return Stream.fromFuture(run());
    }
    return Rx.defer(() {
      var heldBack = false;
      var lastRun = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      // A change is judged the moment it happens, before the throttle: one
      // held back during a pass must not come out of the throttle's trailing
      // edge a moment after the pass is over, as a second answer to what the
      // end of the pass has just answered.
      final changed = _transport
          .changes(kinds)
          .where((_) {
            if (!_state.isIndexing) return true;
            if (_clock().difference(lastRun) >=
                _config.watchThrottleWhileIndexing) {
              return true;
            }
            heldBack = true;
            return false;
          })
          .throttleTime(_config.watchThrottle, trailing: true, leading: false)
          .map((_) => _Trigger.change);
      // The end of a pass, whether this watch started before it or during
      // it — but only when a change of these kinds was held back during
      // the pass: a pass over other kinds is nothing to this watch.
      var wasIndexing = _state.isIndexing;
      final passEnded = _state.stateChanges.stream
          .where((_) {
            final ended = wasIndexing && !_state.isIndexing;
            wasIndexing = _state.isIndexing;
            return ended;
          })
          .map((_) => _Trigger.passEnd);
      return Rx.merge<_Trigger>([
            Stream<_Trigger>.value(_Trigger.first),
            changed,
            passEnded,
          ])
          .where((trigger) {
            switch (trigger) {
              case _Trigger.first || _Trigger.change:
                return true;
              case _Trigger.passEnd:
                final shouldRun = heldBack;
                heldBack = false;
                return shouldRun;
            }
          })
          .asyncMap((_) {
            lastRun = _clock();
            heldBack = false;
            return run();
          });
    });
  }

  /// `SearchEngine.results`, whose defaults are the ones that count.
  Stream<SearchResults> results(
    Stream<String> input, {
    required Set<String>? kinds,
    required String? scope,
    required Set<String>? scopes,
    required SearchSort sort,
    required int limit,
    required Duration debounce,
  }) {
    _state.checkNotDisposed();
    return input
        .distinct()
        .switchMap((text) {
          final query = SearchQuery(
            text: text,
            kinds: kinds,
            scope: scope,
            scopes: scopes,
            sort: sort,
            limit: limit,
          );
          // Nothing to search for, and nothing to wait for either.
          if (text.trim().isEmpty) {
            return Stream.value(
              SearchResults(
                query: query,
                groups: const [],
                took: Duration.zero,
              ),
            );
          }
          // A query the engine will not run is answered now: waiting out
          // the debounce first would only make the field feel slow.
          final asked = isTooShort(text, _config.minQueryLength)
              ? Stream.value(query)
              : TimerStream(query, debounce);
          return asked.switchMap(_watching);
        })
        // A field typed into after `dispose` has nobody left to answer it.
        // Uses a cancellable broadcast stream (not `Future.then` on
        // `userChanges.done`) so cancelled subscriptions release caller Zones.
        .takeUntil(
          Rx.defer(
            () => _state.isDisposed
                ? Stream<void>.value(null)
                : _state.disposed.stream,
            reusable: true,
          ),
        );
  }

  /// `SearchEngine.scopesOf`.
  Future<List<String>> scopesOf(String kind) {
    final userId = _state.requireUser('scopesOf()');
    return _scopes.read(_registered(kind), userId: userId);
  }

  /// `SearchEngine.watchScopesOf`: for the user the engine is attached to,
  /// like [watch] — and no scopes while it is attached to nobody.
  Stream<List<String>> watchScopesOf(String kind) {
    _state.checkNotDisposed();
    final registered = _registered(kind);
    return _followingUser(
      (userId) => _scopes.watch(registered, userId: userId),
      nobody: const [],
    );
  }

  /// [kind], once it is known to be one the engine indexes: a kind it does
  /// not index has no scopes, and a list that stays empty because of a typo
  /// is a bug nobody would find.
  String _registered(String kind) {
    if (_bindings.containsKey(kind)) return kind;
    throw ArgumentError.value(
      kind,
      'kind',
      'is not a kind this engine indexes; it indexes '
          '${_bindings.keys.join(', ')}',
    );
  }

  /// `SearchEngine.rowsOf`: resolves rows behind [hits] in one query per
  /// `(kind, userId)` group.
  Future<Map<SearchHit, Row>> rowsOf<Row>(Iterable<SearchHit> hits) async {
    _state.checkNotDisposed();
    final byOwner = <(String kind, String userId), List<SearchHit>>{};
    for (final hit in hits) {
      byOwner.putIfAbsent((hit.kind, hit.userId), () => []).add(hit);
    }
    final rows = <SearchHit, Row>{};
    for (final MapEntry(key: (kind, userId), value: group) in byOwner.entries) {
      final binding = _bindings[kind];
      if (binding == null) continue;
      final byId = await binding.rowsById(
        _db,
        ids: [for (final hit in group) hit.id],
        userId: userId,
      );
      for (final hit in group) {
        if (byId[hit.id] case final Row row) rows[hit] = row;
      }
    }
    return rows;
  }

  /// `SearchEngine.rowOf`.
  Future<Row?> rowOf<Row>(SearchHit hit) async =>
      (await rowsOf<Row>([hit]))[hit];

  /// `SearchEngine.watchIndexState`.
  Stream<IndexState> watchIndexState() => _followingUser(
    (userId) => _indexState.watch(
      userId: userId,
      maxTryCount: _config.maxTryCount,
      sources: _watchedTables,
      engineChanges: _state.stateChanges.stream,
      isIndexing: () => _state.isIndexing,
      isPaused: () => _state.isPaused,
    ),
    nobody: const IndexState(),
  );

  /// [forUser] for the user the engine is attached to, again for every user
  /// it attaches to after that, and [nobody] while it is attached to none.
  ///
  /// The user is read when the stream is listened to, not when it is built:
  /// a stream built before a sign-in answers for whoever is signed in by
  /// the time a screen listens to it. Nothing it says is about a user the
  /// engine has left — an answer for the one it is leaving that arrives
  /// after the switch is dropped — and it ends, on [nobody], when the
  /// engine is disposed.
  Stream<T> _followingUser<T>(
    Stream<T> Function(String userId) forUser, {
    required T nobody,
  }) => Rx.defer(
    () => _state.userChanges.stream
        .startWith(_state.userId)
        .distinct()
        .switchMap(
          (userId) => userId == null
              ? Stream.value(nobody)
              : forUser(userId).where((_) => _state.userId == userId),
        ),
    reusable: true,
  );

  /// Reports the kinds [results] could not read — once each, however many
  /// searches run into them — and wakes a pass up, which checks them and
  /// builds them again. Until the rebuilt table takes over, a search keeps
  /// leaving such a kind out and saying so in `SearchResults.failedKinds`.
  SearchResults _noticeDamage(SearchResults results) {
    var found = false;
    for (final MapEntry(key: kind, value: error)
        in results.failedKinds.entries) {
      if (!_state.damagedKinds.add(kind)) continue;
      _state.repairsDue.add(kind);
      _state.emit(IndexingErrorEvent(error, StackTrace.current, kind: kind));
      found = true;
    }
    if (found && !_state.attachment.isOver) _onDamageFound();
    return results;
  }

  /// The kinds [query] asks for, in registration order.
  List<String> _kindsFor(SearchQuery query) => [
    for (final kind in _bindings.keys)
      if (query.kinds?.contains(kind) ?? true) kind,
  ];

  /// The tables a write to which can put something in the queue.
  Set<ResultSetImplementation<Table, Object?>> get _watchedTables => {
    for (final binding in _bindings.values) ...[
      binding.table,
      for (final dependency in binding.dependencies) dependency.table,
    ],
  };
}

/// Why a watched search runs again.
enum _Trigger { first, change, passEnd }
