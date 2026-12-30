import 'dart:async';

import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/attachment.dart';
import 'package:search_engine/src/internal/engine_services.dart';
import 'package:search_engine/src/internal/engine_state.dart';
import 'package:search_engine/src/internal/event_emitter.dart';
import 'package:search_engine/src/internal/wake_ups.dart';
import 'package:search_engine/src/models/index_stats.dart';
import 'package:search_engine/src/search_events.dart';

/// Runs the indexing passes of an engine, one at a time: when an app asks
/// for one, when a rebuild needs one, and when the wake-ups say a write or a
/// backoff that ran out calls for one.
///
/// A pass works for the user that is attached when it starts, and ends at
/// the next batch once that stops being true — a sign-out, a switch to
/// another user, a pause, a dispose. All but the pause end it sooner still
/// when it is waiting for `content` callbacks: those are not waited for.
@internal
final class EngineDrain {
  EngineDrain({required this._state, required this._services});

  final EngineState _state;
  final SearchServices _services;

  /// When a pass runs without being asked for: after a write to an indexed
  /// table, and when a backoff runs out. The lifecycle says what they
  /// listen to, and for how long.
  late final WakeUps wakeUps = WakeUps(
    debounce: _services.config.indexDebounce,
    onWake: runInBackground,
    shouldWake: () =>
        !_state.isDisposed &&
        _state.userId != null &&
        !_state.attachment.isOver &&
        !_state.pause.isPaused,
  );

  /// `SearchEngine.indexNow`: a pass right now, for a caller who wants to
  /// know what it did.
  Future<IndexStats> indexNow() {
    _state.requireUser('indexNow()');
    if (_state.pause.isPaused) {
      throw StateError(
        'SearchEngine.indexNow() was called while indexing is paused. Call '
        'resume() first, or do the work inside withoutIndexing(…).',
      );
    }
    return run();
  }

  /// A pass for a wake-up, which has nobody to report to: what went wrong
  /// is on the queue row, or was announced as an [IndexingErrorEvent] by
  /// the pass itself.
  void runInBackground() =>
      unawaited(run().catchError((Object _) => const IndexStats()));

  /// One pass, after the one that is running, if any.
  Future<IndexStats> run() => _run();

  /// Rebuilds [kinds] (all registered kinds when `null`) inside
  /// [EngineState.drainLock], then drains them in the same lock acquisition.
  ///
  /// Clears any pending damage/simulation bookkeeping for the rebuilt kinds so
  /// the subsequent `_repairDamaged` step does not trigger a duplicate rebuild.
  Future<IndexStats> rebuild({Set<String>? kinds}) => _run(
    beforeDrain: (userId) async {
      final targets = kinds ?? _services.bindings.keys.toSet();
      _state.repairsDue.removeAll(targets);
      _state.takeSimulatedDamage(userId, targets);
      await _services.backfill.rebuild(userId: userId, kinds: kinds);
      _forgetRebuiltInPlace(userId, targets);
    },
  );

  Future<IndexStats> _run({
    Future<void> Function(String userId)? beforeDrain,
  }) => _state.drainLock.synchronized(() async {
    final userId = _state.userId;
    final attachment = _state.attachment;
    if (userId == null || attachment.isOver || _state.isDisposed) {
      return const IndexStats();
    }
    if (beforeDrain != null) {
      await beforeDrain(userId);
      if (attachment.isOver || _state.isDisposed) {
        return const IndexStats();
      }
    }
    if (_state.pause.isPaused) return const IndexStats();
    // This pass is about to drain everything currently queued, so any
    // already-armed post-write debounce timer is obsolete; writes arriving
    // after this point will re-arm it.
    wakeUps.cancelAfterWrite();
    try {
      if (_state.repairsDue.isNotEmpty) {
        _setIndexing(indexing: true);
        await _repairDamaged(userId);
      }
      final stats = await _services.index.drain(
        userId: userId,
        attachment: attachment,
        // `dispose` cannot wait for a pass that is running, and a sign-out
        // or a switch must not wait for more than its batch: the attachment
        // ending is how the pass notices — at the next batch, and at once
        // while it waits for `content` callbacks.
        shouldContinue: () => !attachment.isOver && !_state.pause.isPaused,
        onStart: () => _setIndexing(indexing: true),
      );
      final swapped = await _services.afterPass.swapRebuiltKinds(userId);
      // A kind built again is sound: found damaged once more, that is news
      // again — reported, and repaired by the pass after.
      _state.damagedKinds.removeAll(swapped);
      if (stats.indexed > 0 ||
          stats.removed > 0 ||
          stats.contentResolved > 0 ||
          swapped.isNotEmpty) {
        await _services.afterPass.maintain(userId);
      }
      await _armRetry(userId, attachment);
      return stats;
    } catch (error, stackTrace) {
      _state.events.emit(IndexingErrorEvent(error, stackTrace));
      rethrow;
    } finally {
      _setIndexing(indexing: false);
    }
  });

  /// "A pass is running" is engine state, not a row anywhere, so the streams
  /// that show it have to be told.
  void _setIndexing({required bool indexing}) {
    if (_state.isIndexing == indexing || _state.isDisposed) return;
    _state.isIndexing = indexing;
    _state.stateChanged();
  }

  /// The kinds a search found damaged since the last pass: checked the way
  /// `verify()` checks them, and built again when SQLite agrees — beside
  /// the damaged table, which searches leave out until the swap. The pass
  /// then writes them like any other rebuild.
  ///
  /// Taken off the list before the check, so a check that cannot run is not
  /// tried again by every pass; a search that runs into the kind again says
  /// so in its results, and `verify()` is there for the app.
  ///
  /// A kind `simulateDamage` made look damaged is damaged to this check; its
  /// simulation ends here, and it is built again like the others.
  Future<void> _repairDamaged(String userId) async {
    if (_state.repairsDue.isEmpty) return;
    final due = _state.repairsDue.toSet();
    _state.repairsDue.clear();
    final simulated = _state.takeSimulatedDamage(userId, due);
    final broken = {
      ...await _services.transport.verify(due, userId: userId),
      ...simulated,
    };
    if (broken.isNotEmpty) {
      await _services.backfill.rebuild(userId: userId, kinds: broken);
      _forgetRebuiltInPlace(userId, broken);
    }
  }

  /// [kinds] that were built again without a new table beside the old one —
  /// they had none — are sound already: nothing will swap them in.
  void _forgetRebuiltInPlace(String userId, Set<String> kinds) {
    for (final kind in kinds) {
      final binding = _services.bindings[kind];
      if (binding == null) continue;
      final rebuilding = binding
          .userScopes(userId)
          .any(
            (scope) => _services.transport.isRebuilding(kind, userId: scope),
          );
      if (!rebuilding) _state.damagedKinds.remove(kind);
    }
  }

  /// Schedules the next pass for the earliest document that is waiting out a
  /// backoff — unless the user was left while this pass ran. Cancels any stale
  /// backoff timer once nothing is waiting.
  Future<void> _armRetry(String userId, Attachment attachment) async {
    final due = await _services.afterPass.nextWakeUp(userId);
    if (attachment.isOver) return;
    if (due == null) {
      wakeUps.cancelAfterBackoff();
      return;
    }
    wakeUps.afterBackoff(due.difference(_services.clock()));
  }
}
