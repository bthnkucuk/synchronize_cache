import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import '../models/todo.dart';
import 'item_sync_state.dart' show ItemKey;

/// Handles conflict resolution for sync operations.
///
/// When a conflict is detected:
/// 1. Stores the conflict for later resolution
/// 2. Notifies listeners (UI shows conflict dialog)
/// 3. User chooses resolution: local, server, or merged
/// 4. Resolution is applied and sync continues
///
/// This is the *manual* strategy, which todos use. Notes take the automatic
/// route in `notes_conflict_policy.dart` — the contrast is the point.
class ConflictHandler extends ChangeNotifier {
  /// [resolutionTimeout] is how long a conflict that is queued behind the
  /// one on screen waits before its sync gives up and defers it.
  ConflictHandler({this._resolutionTimeout = const Duration(minutes: 5)});

  final Duration _resolutionTimeout;

  /// Conflicts waiting for the dialog, oldest first. A deque: the head is
  /// taken for every conflict shown, which a list does by moving the rest.
  final ListQueue<_OpenConflict> _pending = ListQueue();

  /// The conflict the dialog shows, if any.
  _OpenConflict? _current;

  /// Currently displayed conflict (if any).
  ConflictInfo? get currentConflict => _current?.info;

  /// Whether there are pending conflicts.
  bool get hasConflicts => _pending.isNotEmpty || _current != null;

  /// Number of pending conflicts.
  int get conflictCount => _pending.length + (_current != null ? 1 : 0);

  /// Every `(kind, id)` waiting for a decision, for the per-item chips.
  Set<ItemKey> get conflictedItems => {
    for (final open in [..._pending, ?_current])
      (open.info.conflict.kind, open.info.conflict.entityId),
  };

  /// Sync event log for debugging, newest last. A deque for the same reason
  /// as [_pending]: the oldest entry is dropped for every one added.
  final ListQueue<SyncLogEntry> _log = ListQueue();
  List<SyncLogEntry> get log => List.unmodifiable(_log);

  /// Clears the sync log.
  void clearLog() {
    _log.clear();
    notifyListeners();
  }

  /// Maximum log entries to keep in memory.
  static const _maxLogEntries = 100;

  /// Logs a sync event.
  void logEvent(String message, {SyncLogLevel level = SyncLogLevel.info}) {
    _log.add(
      SyncLogEntry(timestamp: DateTime.now(), message: message, level: level),
    );
    // Prevent unbounded memory growth
    while (_log.length > _maxLogEntries) {
      _log.removeFirst();
    }
    notifyListeners();
  }

  /// Set by [close]: every conflict is deferred from then on.
  bool _closed = false;

  /// The conflict resolver function to pass to SyncConfig.
  ///
  /// This is called by the sync engine when a conflict is detected.
  Future<ConflictResolution> resolve(Conflict conflict) async {
    if (_closed) return const DeferResolution();

    // A queued *delete* carries no payload, so `localData` is empty — that is
    // the only way a resolver can tell a delete from an edit (`Conflict` has
    // no operation type). The two need different questions: an edit is "whose
    // text wins", a delete is "does it go or does it come back".
    final isDelete = conflict.localData.isEmpty;

    final Todo serverTodo;
    final Todo localTodo;
    try {
      serverTodo = Todo.fromJson(conflict.serverData.cast<String, dynamic>());
      localTodo = isDelete
          ? serverTodo
          : Todo.fromJson(conflict.localData.cast<String, dynamic>());
    } on Object catch (e) {
      logEvent('Failed to parse conflict data: $e', level: SyncLogLevel.error);
      // Defer resolution on parse error - will retry on next sync
      return const DeferResolution();
    }

    final info = ConflictInfo(
      conflict: conflict,
      localTodo: localTodo,
      serverTodo: serverTodo,
      isDelete: isDelete,
    );

    logEvent(
      isDelete
          ? 'You deleted "${serverTodo.title}" while another device was '
                'still editing it'
          : 'Conflict detected for "${info.localTodo.title}"',
      level: SyncLogLevel.warning,
    );

    final open = _OpenConflict(info);
    _pending.add(open);
    notifyListeners();

    // Nothing on screen: this one is shown now and waits as long as the
    // user needs.
    if (_current == null) {
      _showNext();
      return open.answer.future;
    }

    // Queued behind another one. Its own completer is completed when its
    // turn comes and the user decides — nothing polls for that — and the
    // sync that asked stops waiting after [_resolutionTimeout].
    return open.answer.future.timeout(
      _resolutionTimeout,
      onTimeout: () {
        logEvent(
          'Conflict resolution timed out for "${info.localTodo.title}"',
          level: SyncLogLevel.warning,
        );
        // Auto-defer on timeout - will retry on next sync
        return const DeferResolution();
      },
    );
  }

  /// Puts the oldest waiting conflict on screen.
  void _showNext() {
    if (_pending.isEmpty) return;
    _current = _pending.removeFirst();
    notifyListeners();
  }

  /// Keeps what this device wants.
  ///
  /// For an edit that force-pushes the local version; for a delete it
  /// force-deletes, which is why the library's force path has to accept a
  /// `DeleteOp` — and it does.
  void resolveWithLocal() {
    final current = _current;
    if (current == null) return;

    logEvent(
      current.info.isDelete
          ? 'Deleted anyway: "${current.info.serverTodo.title}"'
          : 'Resolved with local: "${current.info.localTodo.title}"',
    );

    _completeResolution(const AcceptClient());
  }

  /// Takes the other device's version.
  ///
  /// For a delete this brings the row back: the queued delete is dropped and
  /// the server's record is written locally.
  void resolveWithServer() {
    final current = _current;
    if (current == null) return;

    logEvent(
      current.info.isDelete
          ? 'Kept the other device\'s version of '
                '"${current.info.serverTodo.title}"; the delete was dropped'
          : 'Resolved with server: "${current.info.serverTodo.title}"',
    );

    _completeResolution(const AcceptServer());
  }

  /// Resolves the current conflict with a merged version.
  void resolveWithMerged(Todo mergedTodo) {
    final current = _current;
    if (current == null) return;

    // A merged *delete* is meaningless, and the engine cannot push one: it
    // only force-pushes merged data for upserts. Fall back to keeping the
    // other device's version rather than producing an operation that would
    // sit in the outbox forever.
    if (current.info.isDelete) {
      resolveWithServer();
      return;
    }

    final mergedData = mergedTodo.toJson();
    logEvent('Resolved with merge: "${mergedTodo.title}"');

    _completeResolution(AcceptMerged(mergedData.cast<String, Object?>()));
  }

  void _completeResolution(ConflictResolution result) {
    final done = _current!;
    _current = null;
    done.info.resolution = result;
    done.decide(result);
    notifyListeners();

    // Process next conflict if any
    _showNext();
  }

  /// Skips the current conflict (uses server version).
  void skipConflict() {
    resolveWithServer();
  }

  /// Answers every open conflict with "not now", and every one that comes
  /// later too.
  ///
  /// What happens when this user's session ends — a switch to another user,
  /// a sign-out: nobody is there to decide, and nobody may decide for them.
  /// The operations stay in the outbox and ask again at the first sync after
  /// the user is back. A sync that is still running when this is called
  /// does not wait for a dialog nobody will see.
  void close() {
    _closed = true;
    if (_deferEverything()) notifyListeners();
  }

  /// Completes every open conflict with [DeferResolution]; whether there was
  /// one.
  bool _deferEverything() {
    final open = [?_current, ..._pending];
    _current = null;
    _pending.clear();
    for (final conflict in open) {
      conflict.decide(const DeferResolution());
    }
    return open.isNotEmpty;
  }

  @override
  void dispose() {
    // Complete every pending resolution to prevent hanging futures — with a
    // deferral, never with somebody's version: a disposed handler decided
    // nothing.
    _closed = true;
    _deferEverything();
    super.dispose();
  }
}

/// A conflict waiting for a decision, and what its sync awaits.
final class _OpenConflict {
  _OpenConflict(this.info);

  final ConflictInfo info;

  /// Completed once, with the decision or a deferral.
  final Completer<ConflictResolution> answer = Completer();

  void decide(ConflictResolution resolution) {
    if (!answer.isCompleted) answer.complete(resolution);
  }
}

/// Information about a sync conflict.
class ConflictInfo {
  ConflictInfo({
    required this.conflict,
    required this.localTodo,
    required this.serverTodo,
    this.isDelete = false,
  });

  final Conflict conflict;

  /// The version this device wanted to send.
  ///
  /// For a delete ([isDelete]) there is no local *version* — the user asked
  /// for the row to be gone — so this mirrors [serverTodo] and only the
  /// title is meaningful.
  final Todo localTodo;

  /// What the server holds, from the `current` record in its `409`.
  final Todo serverTodo;

  /// Whether the queued operation was a delete rather than an edit.
  final bool isDelete;

  ConflictResolution? resolution;

  /// Gets the fields that differ between local and server.
  ///
  /// Empty for a delete: nothing was edited here, the row was removed.
  List<String> get conflictingFields {
    if (isDelete) return const [];
    final fields = <String>[];

    if (localTodo.title != serverTodo.title) fields.add('title');
    if (localTodo.description != serverTodo.description) {
      fields.add('description');
    }
    if (localTodo.completed != serverTodo.completed) fields.add('completed');
    if (localTodo.priority != serverTodo.priority) fields.add('priority');
    if (localTodo.dueDate != serverTodo.dueDate) fields.add('dueDate');

    return fields;
  }
}

/// Log entry for sync events.
class SyncLogEntry {
  SyncLogEntry({
    required this.timestamp,
    required this.message,
    required this.level,
  });

  final DateTime timestamp;
  final String message;
  final SyncLogLevel level;
}

/// Log level for sync events.
enum SyncLogLevel { info, warning, error }
