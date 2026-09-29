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
final class EnqueuePushScheduler {
  EnqueuePushScheduler({
    required this._db,
    required this._config,
    required this._push,
    required Set<String> kinds,
  }) : _kinds = Set.unmodifiable(kinds);

  final SyncDatabaseMixin _db;
  final SyncConfig _config;

  /// The kinds a write of which schedules a push: the engine's tables'.
  final Set<String> _kinds;

  /// Starts a push of one kind; fire-and-forget.
  final void Function(String kind) _push;

  final Map<String, Timer> _timers = {};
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
    _timers[kind]?.cancel();
    // The hook fires inside whatever zone the enqueue ran in — the caller's
    // own drift transaction, when the writer's transaction was nested in it
    // (read, edit, write in one). A timer made there would run the push in
    // that zone once the transaction is over, and every statement of the
    // push would fail against the closed transaction. The timer is made in
    // the zone the engine was built in instead: outside any transaction,
    // and — in a widget test — the test's own, so its fake clock still
    // drives the debounce.
    _timers[kind] = _zone.createTimer(_config.enqueuePushDebounce, () {
      _timers.remove(kind);
      if (_disposed) return;
      _push(kind);
    });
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
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }
}
