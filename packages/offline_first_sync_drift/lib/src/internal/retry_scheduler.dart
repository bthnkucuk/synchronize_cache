import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart' show ListEquality;
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/outbox_entry.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';

/// A retry scheduled for one kind: attempt number and target time.
final class _Retry {
  _Retry({required this.attempts, required this.at});

  final int attempts;
  final DateTime at;
  bool dispatched = false;
}

/// Manages push backoff retries, the shared next-deadline timer, and
/// retry-time overlays on [OutboxEntry] streams for `SyncEngine`.
@internal
final class PushRetryScheduler {
  PushRetryScheduler({
    required this._db,
    required this._config,
    required this._dispatchRetry,
  });

  final SyncDatabaseMixin _db;
  final SyncConfig _config;
  final Future<void> Function(Set<String> kinds) _dispatchRetry;

  /// The longest a server's `Retry-After` holds an automatic retry back
  /// (web timers use 32-bit milliseconds ~24.8 days).
  static const _longestServerWait = Duration(days: 1);

  static const _entryListEquals = ListEquality<OutboxEntry>();

  final Map<String, _Retry> _retries = {};
  Timer? _retryTimer;
  DateTime? _retryTimerTarget;

  /// Broadcasts the set of kinds whose retry schedule changed, so watchers
  /// skip unrelated updates and close cleanly on [dispose].
  final _retryChanges = StreamController<Set<String>>.broadcast();
  final Zone _zone = Zone.current;
  bool _disposed = false;

  /// Schedules or clears retries for [kinds] after a push run.
  void scheduleRetries(
    Set<String> kinds,
    Set<String> retryKinds, {
    required bool enabled,
    Map<String, Duration> notBefore = const {},
  }) {
    if (_disposed || !enabled) return;
    final changedKinds = <String>{};
    final now = _config.now().toUtc();
    for (final kind in kinds) {
      if (retryKinds.contains(kind)) {
        final attempts = (_retries[kind]?.attempts ?? 0) + 1;
        final backoff = _retryDelay(attempts);
        final rawNotBefore = notBefore[kind];
        final asked = rawNotBefore != null && rawNotBefore > _longestServerWait
            ? _longestServerWait
            : rawNotBefore;
        final delay = asked != null && asked > backoff ? asked : backoff;
        _retries[kind] = _Retry(attempts: attempts, at: now.add(delay));
        changedKinds.add(kind);
      } else if (_retries.remove(kind) != null) {
        changedKinds.add(kind);
      }
    }
    if (changedKinds.isEmpty) return;
    _armNextRetryTimer();
    if (!_retryChanges.isClosed) _retryChanges.add(changedKinds);
  }

  /// Drops scheduled retries for [kinds] (or all kinds when omitted).
  void dropRetries([Iterable<String>? kinds]) {
    final targets = kinds ?? _retries.keys.toList(growable: false);
    final dropped = <String>{};
    for (final kind in targets) {
      if (_retries.remove(kind) != null) dropped.add(kind);
    }
    if (dropped.isEmpty) return;
    _armNextRetryTimer();
    if (!_retryChanges.isClosed) _retryChanges.add(dropped);
  }

  /// Overlays scheduled retry times onto [entries]; stuck operations are not
  /// automatically retried.
  List<OutboxEntry> withRetryTimes(List<OutboxEntry> entries) =>
      _retries.isEmpty
      ? entries
      : [
          for (final entry in entries)
            switch (_retries[entry.kind]) {
              final retry? when !entry.stuck => entry.copyWith(
                nextAttemptAt: retry.at,
              ),
              _ => entry,
            },
        ];

  /// Reactive stream of outbox entries overlaid with scheduled retry times.
  ///
  /// Deduplicates identical consecutive snapshots, ignores retry updates for
  /// unrelated kinds or empty snapshots, and closes cleanly when [dispose]
  /// runs (cancelling Drift's underlying query subscription).
  Stream<List<OutboxEntry>> watchOutboxEntries({
    Set<String>? kinds,
    Set<String>? ids,
  }) {
    if (_disposed) return const Stream<List<OutboxEntry>>.empty();
    if ((kinds != null && kinds.isEmpty) || (ids != null && ids.isEmpty)) {
      return Stream<List<OutboxEntry>>.value(const <OutboxEntry>[]);
    }

    final rows = _db.watchOutboxEntries(
      kinds: kinds,
      ids: ids,
      stuckAt: _config.maxOutboxTryCount,
    );
    StreamSubscription<List<OutboxEntry>>? rowsSub;
    StreamSubscription<Set<String>>? retriesSub;
    List<OutboxEntry>? latest;
    List<OutboxEntry>? lastEmitted;
    late final StreamController<List<OutboxEntry>> controller;

    void cancelSubscriptions() {
      // Not awaited: Drift query stream cancellation may complete in the root
      // zone, which a fake-async test never drains.
      for (final cancel in [rowsSub?.cancel(), retriesSub?.cancel()]) {
        if (cancel != null) unawaited(cancel);
      }
      rowsSub = null;
      retriesSub = null;
      latest = null;
      lastEmitted = null;
    }

    void emit() {
      if (controller.isClosed) return;
      final entries = latest;
      if (entries == null) return;
      final next = withRetryTimes(entries);
      if (lastEmitted != null && _entryListEquals.equals(lastEmitted, next)) {
        return;
      }
      lastEmitted = next;
      controller.add(next);
    }

    controller = StreamController<List<OutboxEntry>>(
      onListen: () {
        if (_disposed) {
          unawaited(controller.close());
          return;
        }
        rowsSub = rows.listen(
          (entries) {
            latest = entries;
            emit();
          },
          onError: controller.addError,
          onDone: () {
            cancelSubscriptions();
            if (!controller.isClosed) unawaited(controller.close());
          },
        );
        retriesSub = _retryChanges.stream.listen(
          (changedKinds) {
            final current = latest;
            if (current == null || current.isEmpty) return;
            if (kinds != null && !changedKinds.any(kinds.contains)) return;
            if (!current.any((entry) => changedKinds.contains(entry.kind))) {
              return;
            }
            emit();
          },
          onDone: () {
            cancelSubscriptions();
            if (!controller.isClosed) unawaited(controller.close());
          },
        );
      },
      onPause: () {
        rowsSub?.pause();
        retriesSub?.pause();
      },
      onResume: () {
        rowsSub?.resume();
        retriesSub?.resume();
      },
      onCancel: cancelSubscriptions,
    );
    return controller.stream;
  }

  void _armNextRetryTimer() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryTimerTarget = null;
    if (_disposed) return;

    DateTime? earliest;
    for (final retry in _retries.values) {
      if (retry.dispatched) continue;
      if (earliest == null || retry.at.isBefore(earliest)) {
        earliest = retry.at;
      }
    }
    if (earliest == null) return;

    final delay = earliest.difference(_config.now().toUtc());
    _retryTimerTarget = earliest;
    _retryTimer = _zone.createTimer(
      delay.isNegative ? Duration.zero : delay,
      _fireDueRetries,
    );
  }

  void _fireDueRetries() {
    final target = _retryTimerTarget;
    _retryTimer = null;
    _retryTimerTarget = null;
    if (_disposed) return;

    final now = _config.now().toUtc();
    final cutoff = target != null && target.isAfter(now) ? target : now;
    final due = <(String, _Retry)>[];
    for (final MapEntry(key: kind, value: retry) in _retries.entries) {
      if (retry.dispatched) continue;
      if (!retry.at.isAfter(cutoff)) {
        retry.dispatched = true;
        due.add((kind, retry));
      }
    }
    _armNextRetryTimer();

    if (_config.batchMultiKindSync && due.length > 1) {
      final batchKinds = {for (final (kind, _) in due) kind};
      unawaited(
        _dispatchRetry(batchKinds).whenComplete(() {
          final cleared = <String>{};
          for (final (kind, retry) in due) {
            if (identical(_retries[kind], retry)) {
              _retries.remove(kind);
              cleared.add(kind);
            }
          }
          if (cleared.isNotEmpty && !_disposed && !_retryChanges.isClosed) {
            _retryChanges.add(cleared);
          }
        }),
      );
      return;
    }

    for (final (kind, retry) in due) {
      unawaited(
        _dispatchRetry({kind}).whenComplete(() {
          if (identical(_retries[kind], retry)) {
            _retries.remove(kind);
            if (!_disposed && !_retryChanges.isClosed) {
              _retryChanges.add({kind});
            }
          }
        }),
      );
    }
  }

  Duration _retryDelay(int attempts) {
    final max = _config.backoffMax;
    var delay = _config.backoffMin;
    for (var i = 1; i < math.min(attempts, 64) && delay < max; i++) {
      delay *= _config.backoffMultiplier;
    }
    return delay > max ? max : delay;
  }

  /// Cancels pending timers and closes the retry change stream.
  void dispose() {
    _disposed = true;
    dropRetries();
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryTimerTarget = null;
    _retryChanges.close();
  }
}
