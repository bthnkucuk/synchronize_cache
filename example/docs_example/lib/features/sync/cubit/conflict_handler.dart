import 'dart:async';
import 'dart:collection';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/model/item_sync_state.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:flutter/foundation.dart' show immutable, setEquals;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// A conflict on a todo, as the dialog shows it.
@immutable
final class ConflictInfo {
  const new({
    required this.conflict,
    required this.localTodo,
    required this.serverTodo,
    this.isDelete = false,
  });

  final Conflict conflict;

  /// The version this device wanted to send.
  ///
  /// For a delete ([isDelete]) there is no local *version* — the user asked
  /// for the row to be gone — so this mirrors [serverTodo] and only its
  /// title means anything.
  final Todo localTodo;

  /// What the server holds: the `current` record of its `409`.
  final Todo serverTodo;

  /// Whether the queued operation was a delete rather than an edit.
  final bool isDelete;

  /// The row the conflict is about.
  ItemKey get key => (conflict.kind, conflict.entityId);

  /// The fields that differ between the two versions; none for a delete —
  /// nothing was edited here, the row was removed.
  List<String> get conflictingFields => isDelete
      ? const []
      : [
          if (localTodo.title != serverTodo.title) 'title',
          if (localTodo.description != serverTodo.description) 'description',
          if (localTodo.completed != serverTodo.completed) 'completed',
          if (localTodo.priority != serverTodo.priority) 'priority',
          if (localTodo.dueDate != serverTodo.dueDate) 'dueDate',
        ];

  @override
  String toString() =>
      'ConflictInfo(${conflict.kind}/${conflict.entityId}'
      '${isDelete ? ', delete' : ''})';
}

/// The conflicts waiting for the user: the one on screen, and how many wait
/// behind it.
@immutable
final class ConflictQueue {
  const new({this.current, this.waiting = 0, this.conflicted = const {}});

  static const empty = ConflictQueue();

  /// The conflict the dialog shows, if any.
  final ConflictInfo? current;

  /// How many wait behind [current].
  final int waiting;

  /// Every `(kind, id)` waiting for a decision, [current] included — what
  /// the chips on the cards read.
  final Set<ItemKey> conflicted;

  bool get hasConflicts => current != null || waiting > 0;

  /// [current] and the ones behind it.
  int get count => waiting + (current == null ? 0 : 1);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConflictQueue &&
          identical(other.current, current) &&
          other.waiting == waiting &&
          setEquals(other.conflicted, conflicted);

  @override
  int get hashCode => Object.hash(
    identityHashCode(current),
    waiting,
    Object.hashAllUnordered(conflicted),
  );

  @override
  String toString() => 'ConflictQueue($count)';
}

/// How todos settle a conflict: they ask the user, one conflict at a time.
///
/// [resolve] is the engine's resolver ([ConflictStrategy.manual]). A
/// conflict it is handed is queued and becomes [ConflictQueue.current] when
/// its turn comes; the sync that met it waits on a future that the user's
/// decision completes — [resolveWithLocal], [resolveWithServer],
/// [resolveWithMerged]. Nothing polls: a decision reaches the waiting sync at
/// once, and a conflict that waits behind another one gives up after the
/// resolution timeout, deferred to the next sync.
///
/// Notes take the automatic route (`resolveNoteConflict`) — the contrast is
/// the point.
final class ConflictHandler extends CubitSignal<ConflictQueue> {
  /// [resolutionTimeout] is how long a conflict queued behind the one on
  /// screen waits before its sync gives up and defers it.
  new({
    required this._log,
    this._resolutionTimeout = const Duration(minutes: 5),
  }) : super(
         initialState: ConflictQueue.empty,
         options: const SignalOptions(name: 'ConflictHandler'),
       );

  final SyncLog _log;
  final Duration _resolutionTimeout;

  /// The conflicts waiting for the dialog, oldest first. A deque: the head
  /// is taken for every conflict shown.
  final ListQueue<_OpenConflict> _pending = ListQueue();

  /// The conflict the dialog shows.
  _OpenConflict? _current;

  /// Set by [close]: every conflict is deferred from then on.
  bool _closing = false;

  /// The conflict on screen, if any.
  ConflictInfo? get currentConflict => value.current;

  bool get hasConflicts => value.hasConflicts;

  int get conflictCount => value.count;

  /// Every `(kind, id)` waiting for a decision.
  Set<ItemKey> get conflictedItems => value.conflicted;

  /// The resolver the engine calls for a todo that conflicts.
  Future<ConflictResolution> resolve(Conflict conflict) async {
    if (_closing) return const DeferResolution();

    // A queued *delete* carries no payload, so `localData` is empty — the
    // only way a resolver can tell a delete from an edit. The two need
    // different questions: an edit is "whose text wins", a delete is "does
    // it go or does it come back".
    final isDelete = conflict.localData.isEmpty;

    final Todo serverTodo;
    final Todo localTodo;
    try {
      serverTodo = Todo.fromJson(conflict.serverData.cast<String, dynamic>());
      localTodo = isDelete
          ? serverTodo
          : Todo.fromJson(conflict.localData.cast<String, dynamic>());
    } on Object catch (error) {
      _log.add(
        'Failed to parse conflict data: $error',
        level: SyncLogLevel.error,
      );
      // Deferred: the next sync asks again.
      return const DeferResolution();
    }

    final info = ConflictInfo(
      conflict: conflict,
      localTodo: localTodo,
      serverTodo: serverTodo,
      isDelete: isDelete,
    );
    _log.add(
      isDelete
          ? 'You deleted "${serverTodo.title}" while another device was '
                'still editing it'
          : 'Conflict detected for "${localTodo.title}"',
      level: SyncLogLevel.warning,
    );

    final open = _OpenConflict(info);
    _pending.add(open);

    // Nothing on screen: this one is shown now, and waits as long as the
    // user needs.
    if (_current == null) {
      _showNextAndEmit();
      return open.answer.future;
    }
    _emitQueue();

    // Queued behind another one. Its completer is completed when its turn
    // comes and the user decides; the sync that asked stops waiting after
    // the timeout.
    return open.answer.future.timeout(
      _resolutionTimeout,
      onTimeout: () {
        _log.add(
          'Conflict resolution timed out for "${info.localTodo.title}"',
          level: SyncLogLevel.warning,
        );
        return const DeferResolution();
      },
    );
  }

  /// Keeps what this device wants: force-pushes the local version, or — for
  /// a delete — force-deletes.
  void resolveWithLocal() {
    final current = _current;
    if (current == null) return;
    _log.add(
      current.info.isDelete
          ? 'Deleted anyway: "${current.info.serverTodo.title}"'
          : 'Resolved with local: "${current.info.localTodo.title}"',
    );
    _completeAndEmit(const AcceptClient());
  }

  /// Takes the other device's version. For a delete this brings the row
  /// back: the queued delete is dropped and the server's record is written.
  void resolveWithServer() {
    final current = _current;
    if (current == null) return;
    _log.add(
      current.info.isDelete
          ? "Kept the other device's version of "
                '"${current.info.serverTodo.title}"; the delete was dropped'
          : 'Resolved with server: "${current.info.serverTodo.title}"',
    );
    _completeAndEmit(const AcceptServer());
  }

  /// Settles the conflict on screen with [merged], what the user put
  /// together.
  void resolveWithMerged(Todo merged) {
    final current = _current;
    if (current == null) return;
    // A merged *delete* means nothing, and the engine force-pushes merged
    // data for upserts only: the other device's version is kept instead of
    // an operation that would sit in the outbox for ever.
    if (current.info.isDelete) {
      resolveWithServer();
      return;
    }
    _log.add('Resolved with merge: "${merged.title}"');
    _completeAndEmit(AcceptMerged(merged.toJson().cast<String, Object?>()));
  }

  /// Skips the conflict on screen: the server's version is kept.
  void skipConflict() => resolveWithServer();

  void _completeAndEmit(ConflictResolution resolution) {
    final done = _current!;
    _current = null;
    done.decide(resolution);
    _showNextAndEmit();
  }

  /// Puts the oldest waiting conflict on screen, if there is one.
  void _showNextAndEmit() {
    if (_current == null && _pending.isNotEmpty) {
      _current = _pending.removeFirst();
    }
    _emitQueue();
  }

  void _emitQueue() {
    if (isClosed) return;
    emit(
      ConflictQueue(
        current: _current?.info,
        waiting: _pending.length,
        conflicted: {
          for (final open in [?_current, ..._pending]) open.info.key,
        },
      ),
    );
  }

  /// Answers every open conflict with "not now", and every later one too,
  /// then closes.
  ///
  /// What happens when the user's session ends — a switch of user, a
  /// sign-out: nobody is there to decide, and nobody may decide for them.
  /// The operations stay in the outbox and ask again at the first sync after
  /// the user is back. A sync that is still running does not wait for a
  /// dialog nobody will see.
  @override
  Future<void> close() async {
    if (isClosed) return;
    _closing = true;
    final open = [?_current, ..._pending];
    _current = null;
    _pending.clear();
    for (final conflict in open) {
      // A deferral, never somebody's version: nobody decided for them.
      conflict.decide(const DeferResolution());
    }
    _emitQueue();
    await super.close();
  }
}

/// A conflict waiting for a decision, and what its sync awaits.
final class _OpenConflict {
  new(this.info);

  final ConflictInfo info;

  /// Completed once, with the decision or a deferral.
  final Completer<ConflictResolution> answer = Completer();

  void decide(ConflictResolution resolution) {
    if (!answer.isCompleted) answer.complete(resolution);
  }
}
