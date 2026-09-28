import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/model/failure_reason.dart';
import 'package:docs_example/features/sync/model/item_sync_state.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show VoidCallback, mapEquals;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// Where each item on screen stands between this device and the server —
/// the live version of [deriveItemSyncStates], for the items on screen and
/// only for them. Its state is every tracked item that is not plainly
/// synced, by `(kind, id)`.
///
/// A card [track]s its item while it is shown. The store watches the outbox
/// rows of exactly those items (`WHERE kind = ? AND entity_id IN …`, read
/// through the outbox's `(kind, entity_id)` index), so what it holds and
/// what a write to the outbox costs are bounded by the screen, not by the
/// queue: a device with fifty thousand queued operations shows a dozen cards
/// and reads a dozen items' rows. One query for every card on screen.
final class ItemSyncStateStore
    extends CubitSignal<Map<ItemKey, ItemSyncState>> {
  /// [conflicts] marks the items waiting for a decision; [events] — the
  /// sync's — brings the precise reason of a failed operation while it is
  /// still in memory.
  new({
    required this.db,
    required this.maxTryCount,
    ConflictHandler? conflicts,
    Stream<SyncEvent>? events,
  }) : super(
         initialState: const {},
         options: const SignalOptions(name: 'ItemSyncStateStore'),
       ) {
    if (conflicts != null) {
      _stopFollowingConflicts = conflicts.state.subscribe((queue) {
        _conflicted = queue.conflicted;
        _recomputeAndEmit();
      });
    }
    _failures = events?.listen((event) {
      if (event is OperationFailedEvent) {
        recordFailure(event.opId, event.errorInfo);
      }
    });
  }

  final AppDatabase db;

  /// The retry budget after which an operation is stuck.
  final int maxTryCount;

  void Function()? _stopFollowingConflicts;
  StreamSubscription<SyncEvent>? _failures;
  Set<ItemKey> _conflicted = const {};

  /// How many cards show each item: two cards of one item share one
  /// registration.
  final Map<ItemKey, int> _tracked = {};

  StreamSubscription<List<QueuedOperation>>? _subscription;
  bool _started = false;
  bool _resubscribeScheduled = false;

  List<QueuedOperation> _operations = const [];

  /// The precise reason the engine reported for a failed operation, by op
  /// id, for the operations that are read. An item that is not on screen has
  /// its reason dropped at the next read; when it comes into view it shows
  /// what the outbox stored about its last attempt instead.
  final Map<String, FailureReason> _liveFailures = {};

  /// Every tracked item that is not plainly synced.
  Map<ItemKey, ItemSyncState> get states => value;

  /// The items some card shows right now.
  Set<ItemKey> get trackedKeys => Set.unmodifiable(_tracked.keys);

  /// The state of one item: [ItemSyncState.synced] when nothing is queued
  /// for it — or when nobody [track]s it, because then it is not read.
  ItemSyncState stateFor(String kind, String id) =>
      value[(kind, id)] ?? ItemSyncState.synced;

  @override
  bool equals(
    Map<ItemKey, ItemSyncState> previous,
    Map<ItemKey, ItemSyncState> current,
  ) => mapEquals(previous, current);

  /// Starts reading the outbox rows of the tracked items.
  ///
  /// Not done in the constructor: a live drift query is real asynchronous
  /// work, which a widget test's fake clock would have to drive for every
  /// screen that builds a card. Items tracked before this are read the
  /// moment it runs.
  void start() {
    if (_started || isClosed) return;
    _started = true;
    _resubscribe();
  }

  /// Answers for [key] from now on, and returns what stops it — a card calls
  /// this when it is built and the returned function when it goes away,
  /// which a lazily built list does as it scrolls. Registrations made in one
  /// turn of the event loop are applied together: one new query, not one
  /// per card.
  VoidCallback track(ItemKey key) {
    final count = _tracked[key] ?? 0;
    _tracked[key] = count + 1;
    if (count == 0) _scheduleResubscribe();

    var released = false;
    return () {
      if (released) return;
      released = true;
      final remaining = (_tracked[key] ?? 1) - 1;
      if (remaining > 0) {
        _tracked[key] = remaining;
      } else {
        _tracked.remove(key);
        _scheduleResubscribe();
      }
    };
  }

  /// Records the precise reason the engine reported for a failed operation.
  void recordFailure(String opId, SyncErrorInfo info) {
    _liveFailures[opId] = describeFailure(info);
    _recomputeAndEmit();
  }

  /// Forgets the reason of an operation that left the outbox.
  void forgetFailure(String opId) {
    if (_liveFailures.remove(opId) != null) _recomputeAndEmit();
  }

  void _scheduleResubscribe() {
    if (!_started || _resubscribeScheduled || isClosed) return;
    _resubscribeScheduled = true;
    scheduleMicrotask(_resubscribe);
  }

  void _resubscribe() {
    _resubscribeScheduled = false;
    if (isClosed) return;
    unawaited(_subscription?.cancel());
    _subscription = null;

    final keys = _tracked.keys.toList();
    if (keys.isEmpty) {
      _operations = const [];
      _recomputeAndEmit();
      return;
    }
    _subscription = _watchOperations(keys).listen((operations) {
      _operations = operations;
      _recomputeAndEmit();
    });
  }

  /// The queued operations of [keys], with what the outbox remembers about
  /// their last attempt.
  ///
  /// One `(kind = ? AND entity_id IN (…))` term per kind: SQLite answers
  /// each from the `(kind, entity_id)` index, so the read costs what the
  /// screen shows and does not grow with the queue.
  Stream<List<QueuedOperation>> _watchOperations(List<ItemKey> keys) {
    final idsByKind = <String, List<String>>{};
    for (final (kind, id) in keys) {
      idsByKind.putIfAbsent(kind, () => []).add(id);
    }

    final outbox = db.syncOutbox;
    final query =
        db.select(outbox).join([
          leftOuterJoin(
            db.syncOutboxMeta,
            db.syncOutboxMeta.opId.equalsExp(outbox.opId),
          ),
        ])..where(
          Expression.or([
            for (final MapEntry(key: kind, value: ids) in idsByKind.entries)
              outbox.kind.equals(kind) & outbox.entityId.isIn(ids),
          ]),
        );

    return query.watch().map(
      (rows) => [
        for (final row in rows)
          queuedOperationFrom(
            row.readTable(outbox),
            row.readTableOrNull(db.syncOutboxMeta),
          ),
      ],
    );
  }

  void _recomputeAndEmit() {
    if (isClosed) return;
    final queued = {for (final op in _operations) op.opId};
    _liveFailures.removeWhere((opId, _) => !queued.contains(opId));
    emit(
      Map.unmodifiable(
        deriveItemSyncStates(
          operations: _operations,
          conflicted: {
            for (final key in _conflicted)
              if (_tracked.containsKey(key)) key,
          },
          liveFailures: _liveFailures,
          maxTryCount: maxTryCount,
        ),
      ),
    );
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _stopFollowingConflicts?.call();
    // Stopped at once; what the futures wait for is the streams cleaning
    // up, which a widget test's fake clock may never get to.
    unawaited(_failures?.cancel());
    unawaited(_subscription?.cancel());
    await super.close();
  }
}
