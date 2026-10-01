import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/session_sync.dart';
import 'package:docs_example/features/sync/failures/sync_message.dart';
import 'package:docs_example/features/sync/model/failure_reason.dart';
import 'package:flutter/foundation.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

/// The one word the app bar says about sync.
enum SyncHealth {
  /// Nothing is wrong: the last sync went through, the live feed is up (or
  /// switched off).
  online,

  /// The server cannot be reached: the last sync found no connection, or
  /// the live feed lost it and is retrying.
  offline,

  /// A sync is running.
  syncing,

  /// Nothing runs but a sync that waits for the user's decision on a
  /// conflict.
  decision,

  /// The last sync failed for a reason that is not the connection: the
  /// server refused, answered with an error, or sent something unreadable.
  error,
}

/// What the app bar shows: the [health], how many changes are [queued], and
/// a sentence for the tooltip.
@immutable
final class SyncStatus {
  const new({
    this.health = SyncHealth.online,
    this.queued = 0,
    this.detail = 'Live updates are off',
  });

  final SyncHealth health;

  /// Changes waiting in the outbox.
  final int queued;

  /// Why the status is what it is, in a sentence.
  final String detail;

  /// `Online`, `Syncing · 3 queued`, …
  String get label {
    final word = switch (health) {
      SyncHealth.online => 'Online',
      SyncHealth.offline => 'Offline',
      SyncHealth.syncing => 'Syncing',
      SyncHealth.decision => 'Needs you',
      SyncHealth.error => 'Error',
    };
    return queued == 0 ? word : '$word · $queued queued';
  }

  @override
  bool operator ==(Object other) =>
      other is SyncStatus &&
      other.health == health &&
      other.queued == queued &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(health, queued, detail);

  @override
  String toString() => 'SyncStatus($label, $detail)';
}

/// The app bar's sync status, over the core's events and the wake
/// package's connection status.
///
/// Four sources, one word: whether a sync runs — the session's
/// [SyncService] counts its own runs and the engine's
/// ([SyncServiceState.isSyncing]); how the last run of a kind ended
/// ([SyncCompleted], [SyncErrorEvent]); the live feed is connected,
/// reconnecting or refused ([WakeLinkStatus]); the outbox holds so many
/// changes. A run in progress says `Syncing` whatever else is true; a failed
/// run says why until the next run succeeds; otherwise the feed decides
/// between `Online` and `Offline`.
///
/// Without a service — a test's — the engine's events say when a run starts
/// and ends too; but the engine runs every kind on its own and reports each,
/// so with two kinds the first `SyncCompleted` would say `Online` while the
/// second still runs. The service's count does not.
///
/// [syncNow] runs a sync on request and says how it went — as a message
/// through the `MessageSink`, which `ToastChrome` shows: the cubit never
/// hands a failure to the screen.
final class SyncStatusCubit extends CubitSignal<SyncStatus> {
  new({
    required Stream<SyncEvent> events,
    required ValueListenable<WakeLinkStatus> link,
    required Stream<int> queued,
    required this._sync,
    CubitSignal<SyncServiceState>? service,
  }) : _link = link,
       _followsService = service != null,
       super(
         initialState: const SyncStatus(),
         options: const SignalOptions(name: 'SyncStatusCubit'),
       ) {
    _events = events.listen(_onEvent);
    _queuedCounts = queued.listen(_onQueued);
    link.addListener(_deriveAndEmit);
    _stopService = service?.state.subscribe((state) {
      _running = state.isSyncing;
      _waiting = state.activity == SyncActivity.waiting;
      _follower = state.follower;
      _pushOnChange = state.pushOnChange;
      _autoSync = state.autoSync.enabled;
      _deriveAndEmit();
    });
    _deriveAndEmit();
  }

  /// The status of [sync], a session's.
  factory of(SessionSync sync) => SyncStatusCubit(
    events: sync.events,
    link: sync.link,
    queued: sync.watchQueued(),
    sync: sync.syncNow,
    service: sync.service,
  );

  final ValueListenable<WakeLinkStatus> _link;
  final Future<SyncStats> Function() _sync;
  late final StreamSubscription<SyncEvent> _events;
  late final StreamSubscription<int> _queuedCounts;

  /// Whether a service says when a run is going, rather than the events.
  final bool _followsService;
  void Function()? _stopService;

  bool _running = false;

  /// Whether the only run under way waits for the user's decision.
  bool _waiting = false;

  /// Whether another tab of this device runs the sync (SD-1).
  bool _follower = false;

  /// What tries a failed send again: the engine by itself, with "send
  /// right after every change" on; the next automatic sync; or nothing —
  /// the reader's Send now.
  bool _pushOnChange = false;
  bool _autoSync = false;
  SyncErrorInfo? _failure;
  int _queued = 0;

  /// Why the last send of a change failed, when it found no connection —
  /// until a change goes through, or a run ends without an error.
  ///
  /// A push whose change could not be sent counts the failure and ends
  /// normally: no [SyncErrorEvent] says the connection is gone, and with
  /// live updates off (no socket to lose) the pill said "Online" while
  /// every send failed (QA 2026-09-28 F17). The socket is one signal of
  /// the connection; a send that found none is another.
  SyncErrorInfo? _sendFailure;

  void _onEvent(SyncEvent event) {
    switch (event) {
      case SyncStarted():
        if (!_followsService) _running = true;
      case SyncCompleted(:final stats):
        if (!_followsService) _running = false;
        _failure = null;
        if (stats != null && stats.errors == 0) _sendFailure = null;
      case SyncErrorEvent(:final errorInfo):
        if (!_followsService) _running = false;
        _failure = errorInfo;
      case OperationFailedEvent(:final errorInfo)
          when errorInfo.category == SyncErrorCategory.network:
        _sendFailure = errorInfo;
      case OperationPushedEvent():
        _sendFailure = null;
      default:
        return;
    }
    _deriveAndEmit();
  }

  void _onQueued(int count) {
    _queued = count;
    _deriveAndEmit();
  }

  void _deriveAndEmit() {
    if (isClosed) return;
    final link = _link.value;
    final failure = _failure;
    final (health, detail) = switch ((_running, failure, link.state)) {
      (true, _, _) => (SyncHealth.syncing, 'Syncing with the server…'),
      _ when _waiting => (
        SyncHealth.decision,
        'A todo changed here and on another device: the sync waits for your '
            'decision',
      ),
      (_, final failure?, _)
          when failure.category == SyncErrorCategory.network =>
        (SyncHealth.offline, describeFailure(failure).words),
      (_, final failure?, _) => (
        SyncHealth.error,
        'The last sync failed: ${describeFailure(failure).words}',
      ),
      // The last send found no connection: offline, whatever the socket
      // says — it may still look open, or be switched off — until a send
      // gets through. What sends it again is said as it is (QA round 3's
      // N15: "tried again by itself" with nothing that would).
      _ when _sendFailure != null => (
        SyncHealth.offline,
        '${describeFailure(_sendFailure!).words} — the last send did not '
            'get through; ${_retryWords()}',
      ),
      _ when _follower => (
        SyncHealth.online,
        'Another tab of this device runs the sync: this one asks it to send, '
            'and the conflicts are asked there',
      ),
      (_, _, WakeLinkState.reconnecting) => (
        SyncHealth.offline,
        'No connection to the server'
            '${link.retryIn == null ? '' : ' — trying again in '
                      '${link.retryIn!.inSeconds} s'}',
      ),
      // The sign-in of the live feed expired: the sync's requests renew
      // theirs, and the feed signs in again (QA 2026-09-28 F4).
      (_, _, WakeLinkState.unauthorized) => (
        SyncHealth.online,
        'Live updates are off for now: the sign-in expired — signing in '
            'again; other devices\' changes arrive at the next sync',
      ),
      (_, _, WakeLinkState.connecting) => (
        SyncHealth.online,
        'Connecting to the live feed…',
      ),
      (_, _, WakeLinkState.connected) => (
        SyncHealth.online,
        'Live updates on: other devices\' changes arrive in about a second',
      ),
      (_, _, WakeLinkState.off) => (
        SyncHealth.online,
        'Live updates are off: other devices\' changes arrive at the next '
            'sync',
      ),
    };
    emit(SyncStatus(health: health, queued: _queued, detail: detail));
  }

  /// What sends a change that found no connection again.
  String _retryWords() => _pushOnChange
      ? 'the engine tries it again by itself'
      : _autoSync
      ? 'it is tried again at the next automatic sync'
      : 'it stays queued until you press Send now, or the app catches up — '
            'back on screen, the network back';

  /// Syncs now — a tap on the status — and says how it went.
  Future<void> syncNow() async {
    try {
      final stats = await _sync();
      if (!isClosed) SyncedMessage(stats).send();
    } on Object catch (error) {
      // The engine has logged the failure; what is left is to say it.
      if (!isClosed) SyncFailedMessage(error).send();
    }
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _link.removeListener(_deriveAndEmit);
    _stopService?.call();
    await _events.cancel();
    await _queuedCounts.cancel();
    await super.close();
  }
}
