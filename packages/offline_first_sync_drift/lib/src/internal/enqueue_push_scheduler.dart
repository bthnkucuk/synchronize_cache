import 'dart:async';

import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';

/// Debounced per-kind pushes after local writes
/// ([SyncConfig.pushOnEnqueue]).
///
/// Listens to the database's post-commit outbox notifications
/// ([SyncDatabaseMixin.addOutboxCommittedListener]), so every successful
/// enqueue made through `SyncEntityWriter` of one of [_kinds] — the engine's
/// own — schedules a push of that kind. Another engine's kinds on the same
/// database are that engine's to push. Rapid successive writes of one kind
/// reset its timer (they coalesce); different kinds debounce independently.
/// With [SyncConfig.enqueuePushMaxWait] the first write of a burst also
/// sets a deadline the writes after it do not move: the push goes out at the
/// debounce or at the deadline, whichever comes first.
final class EnqueuePushScheduler {
  EnqueuePushScheduler({
    required this._db,
    required this._config,
    required this._push,
    required Set<String> kinds,
  }) : _kinds = Set.unmodifiable(kinds);

  final SyncDatabaseMixin _db;
  final SyncConfig _config;

  /// The kinds a write of which schedules a push: the engine's own kinds.
  final Set<String> _kinds;

  /// Starts a push of one or more kinds; fire-and-forget.
  final void Function(Set<String> kinds) _push;

  final Map<String, Timer> _timers = {};

  /// The deadline of each kind's burst ([SyncConfig.enqueuePushMaxWait]),
  /// set by its first write.
  final Map<String, Timer> _deadlines = {};

  /// Shared burst state used when [SyncConfig.batchMultiKindSync] is true.
  final Set<String> _pendingKinds = {};
  Timer? _coalescedTimer;
  Timer? _coalescedDeadline;
  bool _disposed = false;

  /// Whether a write schedules a push: [SyncConfig.pushOnEnqueue] until the
  /// engine sets it.
  late bool _enabled = _config.pushOnEnqueue;

  /// See [_enabled].
  bool get enabled => _enabled;

  /// Turning it off also cancels the pushes that were waiting for their
  /// debounce: a switch that says "off" must not be followed by a push.
  set enabled(bool value) {
    _enabled = value;
    if (!value) _cancelTimers();
  }

  /// The zone the engine was built in — where the debounce timers are made,
  /// whatever zone an enqueue happens to run in.
  final Zone _zone = Zone.current;

  /// Stable closure registered as the listener, so that [dispose] removes
  /// exactly this scheduler's.
  late final OnOutboxCommittedCallback _hook = _schedule;

  /// Starts listening. With pushes turned off ([enabled]) it does nothing,
  /// but it stays listening, so that turning them on needs nothing else.
  void attach() => _db.addOutboxCommittedListener(_hook);

  void _schedule(String kind) {
    if (!_enabled || _disposed || !_kinds.contains(kind)) return;
    // The hook fires inside whatever zone the enqueue ran in — the caller's
    // own drift transaction, when the writer's transaction was nested in it
    // (read, edit, write in one). A timer made there would run the push in
    // that zone once the transaction is over, and every statement of the
    // push would fail against the closed transaction. The timer is made in
    // the zone the engine was built in instead: outside any transaction,
    // and — in a widget test — the test's own, so its fake clock still
    // drives the debounce.
    final maxWait = _config.enqueuePushMaxWait;
    if (_config.batchMultiKindSync) {
      _pendingKinds.add(kind);
      if (maxWait != null && maxWait <= _config.enqueuePushDebounce) {
        _coalescedDeadline ??= _zone.createTimer(maxWait, _fireCoalesced);
        return;
      }
      _coalescedTimer?.cancel();
      _coalescedTimer = _zone.createTimer(
        _config.enqueuePushDebounce,
        _fireCoalesced,
      );
      if (maxWait != null && _coalescedDeadline == null) {
        _coalescedDeadline = _zone.createTimer(maxWait, _fireCoalesced);
      }
      return;
    }
    if (maxWait != null && maxWait <= _config.enqueuePushDebounce) {
      // The burst deadline always fires at or before any debounce timer, so
      // allocating and cancelling a debounce timer on every write is pure waste.
      _deadlines[kind] ??= _zone.createTimer(maxWait, () => _fire(kind));
      return;
    }
    _timers[kind]?.cancel();
    _timers[kind] = _zone.createTimer(
      _config.enqueuePushDebounce,
      () => _fire(kind),
    );
    // Writes that keep coming less than a debounce apart used to hold the
    // push back for as long as they came (edge-cases round, SP6): the first
    // of them waited the whole burst and a debounce more. The deadline is
    // set once per burst and the writes after it do not move it.
    if (maxWait != null && !_deadlines.containsKey(kind)) {
      _deadlines[kind] = _zone.createTimer(maxWait, () => _fire(kind));
    }
  }

  /// The debounce of [kind] ran out, or its burst's deadline came: one push,
  /// and the next write starts a burst of its own.
  void _fire(String kind) {
    _timers.remove(kind)?.cancel();
    _deadlines.remove(kind)?.cancel();
    if (_disposed) return;
    _push({kind});
  }

  /// The shared debounce or deadline ran out: push every accumulated kind in
  /// one coordinated batch.
  void _fireCoalesced() {
    _coalescedTimer?.cancel();
    _coalescedTimer = null;
    _coalescedDeadline?.cancel();
    _coalescedDeadline = null;
    final batch = Set<String>.of(_pendingKinds);
    _pendingKinds.clear();
    if (_disposed || batch.isEmpty) return;
    _push(batch);
  }

  /// Cancels every pending push and stops listening, so that a database
  /// which outlives the engine does not keep a reference to it. The other
  /// listeners of the database — another engine's — are left as they are.
  void dispose() {
    _disposed = true;
    _cancelTimers();
    _db.removeOutboxCommittedListener(_hook);
  }

  void _cancelTimers() {
    for (final timer in [..._timers.values, ..._deadlines.values]) {
      timer.cancel();
    }
    _timers.clear();
    _deadlines.clear();
    _coalescedTimer?.cancel();
    _coalescedTimer = null;
    _coalescedDeadline?.cancel();
    _coalescedDeadline = null;
    _pendingKinds.clear();
  }
}
