import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import '../database/database.dart';
import 'item_sync_state.dart';
import 'sync_failure.dart';

/// The live, watchable version of [deriveItemSyncStates] — for the items on
/// screen, and only for them.
///
/// Every card [track]s its item while it is shown. The store watches the
/// outbox rows of exactly those items (`WHERE (kind, entity_id) IN …`, read
/// through the outbox's `(kind, entity_id)` index) and hands each card its
/// state. What it holds and what a write to the outbox costs are therefore
/// bounded by the screen, not by the queue: a device with fifty thousand
/// queued operations shows a dozen cards and reads a dozen items' rows.
///
/// One subscription for all visible cards, so a list of a hundred todos
/// still does not run a hundred queries.
class ItemSyncStateStore extends ChangeNotifier {
  ItemSyncStateStore({
    required this.db,
    required this.maxTryCount,
    Set<ItemKey> Function()? conflictedItems,
  }) : _conflictedItems = conflictedItems ?? (() => const {});

  final AppDatabase db;
  final int maxTryCount;
  final Set<ItemKey> Function() _conflictedItems;

  /// How many cards show each item — two cards of one item share one
  /// registration.
  final Map<ItemKey, int> _tracked = {};

  StreamSubscription<List<QueuedOperation>>? _subscription;
  bool _started = false;
  bool _resubscribeScheduled = false;
  bool _disposed = false;

  List<QueuedOperation> _operations = const [];

  /// The precise reason the engine reported for a failed operation, by op
  /// id, for the operations that are read. An item that is not on screen
  /// has its reason dropped at the next read; when it comes into view it
  /// shows what the outbox stored about its last attempt instead — the same
  /// classification, in the outbox's words.
  final Map<String, FailureReason> _liveFailures = {};

  Map<ItemKey, ItemSyncState> _states = const {};

  /// Every tracked item that is not plainly synced, keyed by `(kind, id)`.
  Map<ItemKey, ItemSyncState> get states => _states;

  /// The items some card is showing right now.
  Set<ItemKey> get trackedKeys => Set.unmodifiable(_tracked.keys);

  /// Begins watching the outbox rows of the tracked items.
  ///
  /// Deliberately not done in the constructor: a live drift subscription is
  /// real asynchronous work, and a widget test that builds this service would
  /// then deadlock inside `pumpAndSettle`, which runs in a fake-async zone
  /// that never completes real I/O. Starting explicitly also makes the app's
  /// startup order visible in `main`. Items tracked before this are read the
  /// moment it runs.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _resubscribe();
  }

  /// Answers for [key] from now on, and returns the function that stops it.
  ///
  /// A card calls this when it is built and the returned function when it
  /// goes away — which a lazily built list does as it scrolls. Registrations
  /// made in one frame are applied together: one new query, not one per
  /// card.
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

  /// The state of one item; [ItemSyncState.synced] when nothing is queued
  /// for it — or when nobody [track]s it, because then it is not read.
  ItemSyncState stateFor(String kind, String id) =>
      _states[(kind, id)] ?? ItemSyncState.synced;

  /// Records the precise reason the engine reported for a failed operation.
  void recordFailure(String opId, SyncErrorInfo info) {
    _liveFailures[opId] = describeFailure(info);
    _recompute();
  }

  /// Forgets a reason once its operation left the outbox.
  void forgetFailure(String opId) {
    if (_liveFailures.remove(opId) != null) _recompute();
  }

  /// Re-reads the conflict set, which lives in `ConflictHandler`.
  void conflictsChanged() => _recompute();

  void _scheduleResubscribe() {
    if (!_started || _resubscribeScheduled || _disposed) return;
    _resubscribeScheduled = true;
    scheduleMicrotask(_resubscribe);
  }

  void _resubscribe() {
    _resubscribeScheduled = false;
    if (_disposed) return;
    unawaited(_subscription?.cancel());
    _subscription = null;

    final keys = _tracked.keys.toList();
    if (keys.isEmpty) {
      _operations = const [];
      _recompute();
      return;
    }
    _subscription = _watchOperations(keys).listen((operations) {
      _operations = operations;
      _recompute();
    });
  }

  /// The queued operations of [keys], with what the outbox remembers about
  /// their last attempt.
  ///
  /// One `(kind = ? AND entity_id IN (…))` term per kind: SQLite answers
  /// each term from the `(kind, entity_id)` index, so the read costs what
  /// the screen shows and does not grow with the queue.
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

  void _recompute() {
    if (_disposed) return;
    final queuedOpIds = {for (final op in _operations) op.opId};
    _liveFailures.removeWhere((opId, _) => !queuedOpIds.contains(opId));

    _states = deriveItemSyncStates(
      operations: _operations,
      conflicted: _conflictedItems(),
      liveFailures: _liveFailures,
      maxTryCount: maxTryCount,
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
