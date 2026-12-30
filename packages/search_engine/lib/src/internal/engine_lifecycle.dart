import 'dart:async';

import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/attachment.dart';
import 'package:search_engine/src/internal/engine_drain.dart';
import 'package:search_engine/src/internal/engine_services.dart';
import 'package:search_engine/src/internal/engine_state.dart';
import 'package:search_engine/src/internal/event_emitter.dart';
import 'package:search_engine/src/internal/user_follower.dart';
import 'package:search_engine/src/search_database.dart';
import 'package:search_engine/src/search_events.dart';

/// Attaches an engine to a user and detaches it again: the storage made
/// ready, the triggers installed, what was never indexed queued, the
/// wake-ups listening — and on the way out, no pass of the old user left
/// running, and none waited for longer than its current batch takes to
/// write what it has.
///
/// [start], [stop] and [clear] run under [EngineState.lifecycleLock], so a
/// sign-in and a sign-out that overlap are applied one after the other.
@internal
final class EngineLifecycle {
  EngineLifecycle({
    required this._state,
    required this._services,
    required this._db,
    required this._drain,
  });

  final EngineState _state;
  final SearchServices _services;
  final SearchDatabaseMixin _db;
  final EngineDrain _drain;

  late final UserFollower _follower = UserFollower(
    start: (userId) => start(userId: userId),
    stop: stop,
    onError: (error, stackTrace) =>
        _state.events.emit(IndexingErrorEvent(error, stackTrace)),
  );

  /// `SearchEngine.start`.
  Future<void> start({required String userId}) {
    _state.checkNotDisposed();
    return _state.lifecycleLock.synchronized(() async {
      _state.checkNotDisposed();
      await _detach();
      if (_state.isDisposed) return;
      if (_state.userId != null) _announce(null);
      await _prepareStorage(userId);
      if (_state.isDisposed) return;
      await _services.triggers.reconcile(_services.bindings.values);
      if (_state.isDisposed) return;
      await _services.backfill.ensureUpToDate(
        userId,
        stale: _state.staleKinds.toSet(),
        storageRebuilt: _state.storageRebuilt,
      );
      if (_state.isDisposed) return;
      _state.staleKinds.clear();
      _state.storageRebuilt = false;
      _announce(userId);
      _drain.wakeUps.listenTo(_db, [
        for (final binding in _services.bindings.values) ...[
          binding.table.actualTableName,
          // A child row that changed queues its parent, so a write to one of
          // them is a reason to look at the queue too.
          for (final dependency in binding.dependencies)
            dependency.table.actualTableName,
        ],
      ]);
      _drain.wakeUps.afterWrite();
    });
  }

  /// `SearchEngine.stop`.
  Future<void> stop() {
    _state.checkNotDisposed();
    return _state.lifecycleLock.synchronized(() async {
      _state.checkNotDisposed();
      await _detach();
      if (_state.isDisposed) return;
      _announce(null);
    });
  }

  /// `SearchEngine.clear`.
  Future<void> clear({required String userId}) {
    _state.checkNotDisposed();
    return _state.lifecycleLock.synchronized(() async {
      _state.checkNotDisposed();
      final wasAttached = _state.userId != null;
      if (_state.userId == userId) {
        await _detach();
        if (_state.isDisposed) return;
        _announce(null);
      }
      if (!wasAttached) {
        _state.storageRebuilt |= await _db.healSearchStorage();
        if (_state.isDisposed) return;
      }
      await _state.drainLock.synchronized(() async {
        if (_state.isDisposed) return;
        await _services.backfill.clear(userId);
      });
    });
  }

  /// `SearchEngine.followUser`.
  StreamSubscription<String?> followUser(Stream<String?> userIds) {
    _state.checkNotDisposed();
    return _follower.follow(userIds);
  }

  /// `SearchEngine.dispose`.
  void dispose() {
    if (_state.isDisposed) return;
    _state.isDisposed = true;
    // The pass under way stops waiting for its callbacks, and what follows
    // the user hears that there is none before its stream ends.
    _state.attachment.end();
    _announce(null);
    _drain.wakeUps.detach();
    _state.closeStreams();
  }

  /// The storage this engine works on, ready: its own tables repaired when a
  /// release of this package changed them, and one index table per kind.
  ///
  /// What it learns is kept in [EngineState.staleKinds] and
  /// [EngineState.storageRebuilt] until a backfill acts on it, so a [clear]
  /// that prepares the storage does not swallow what the next [start] has to
  /// know.
  Future<void> _prepareStorage(String userId) async {
    _state.storageRebuilt |= await _db.healSearchStorage();
    _state.staleKinds.addAll(
      await _services.transport.prepare(
        _services.bindings.keys.toSet(),
        userId: userId,
      ),
    );
  }

  Future<void> _detach() async {
    // Ended first: the pass that works for the user being left stops at its
    // next batch, and stops waiting for its `content` callbacks at once — a
    // callback that never answers must not keep a sign-out waiting.
    _state.attachment.end();
    _drain.wakeUps.detach();
    // Let the pass that is under way finish, so no document of the old user
    // is written after this returns.
    await _state.drainLock.synchronized(() async {});
  }

  /// Records the user and tells everything that follows them. Attaching to
  /// a user starts a new attachment, with nothing found damaged yet.
  void _announce(String? userId) {
    _state.userId = userId;
    if (userId != null) {
      _state.attachment = Attachment();
      _state.damagedKinds.clear();
      _state.repairsDue.clear();
    }
    if (!_state.userChanges.isClosed) _state.userChanges.add(userId);
  }
}
