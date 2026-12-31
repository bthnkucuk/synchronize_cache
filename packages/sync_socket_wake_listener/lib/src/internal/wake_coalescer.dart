import 'dart:async';

import 'package:sync_socket_wake_listener/src/wake_channel.dart';

/// Turns wakes into runs while buffering the [WakeMessage]s of each pending
/// burst.
///
/// - A burst becomes one run per kind: the first wake opens a [window], every
///   wake inside it joins, and the window is not stretched by later ones — a
///   server that never stops talking still gets pulled.
/// - A kind never runs twice at once. A wake for a kind whose run is under
///   way marks it, and one more run follows when that one ends. The engine
///   joins a caller to a run of the same kind that is already going; that
///   run may have pulled before the change the wake is about, so without the
///   second run the change waits for the next sync.
/// - A catch-up ([wakeAll]) covers every kind. It waits until no run is
///   going, and a wake that arrives before it starts is part of it.
/// - More than [maxKinds] kinds waiting at once are one catch-up: a server
///   that names ten thousand kinds in a burst set off ten thousand runs at
///   once (security pass, 2026-10-02).
/// - More than [maxWakesKept] messages per kind collapse behind an anonymous
///   marker so memory stays bounded under a wake flood.
final class WakeCoalescer({
  /// How long wakes are collected before a run starts.
  required final Duration window,
  required final Future<void> Function(WakeEvent event) _runKind,
  required final Future<void> Function() _runAll,
  required final void Function(Object error, StackTrace stackTrace) _onError,
}) {
  /// The most kinds that wait for a run of their own; past that, every kind
  /// waits for one catch-up. No app syncs anywhere near this many.
  static const maxKinds = 256;

  /// The most wakes of a kind kept for its next run. Past that, one wake
  /// that names neither a record nor a device stands for the rest: what was
  /// not kept may be anybody's. A feed that woke a kind a hundred thousand
  /// times during a run handed the next one a hundred thousand wakes, all
  /// kept in memory meanwhile (security pass, 2026-10-02).
  static const maxWakesKept = 1000;

  final _pending = <String, List<WakeMessage>>{};
  final _dirty = <String, List<WakeMessage>>{};
  final _running = <String>{};
  bool _pendingAll = false;
  bool _runningAll = false;
  bool _dirtyAll = false;
  Timer? _timer;

  /// Records a wake for [kind] (with [message] when received over a channel,
  /// or `null` for an external signal).
  void wake(String kind, [WakeMessage? message]) {
    // A catch-up that has not started yet pulls this kind as well.
    if (_pendingAll || _dirtyAll) return;
    if (_runningAll || _running.contains(kind)) {
      _record(_dirty, kind, message);
      if (_dirty.length > maxKinds) {
        _dirty.clear();
        _dirtyAll = true;
      }
      return;
    }
    _record(_pending, kind, message);
    _armOrCollapsePending();
  }

  /// Pull every kind: the connection was down, anything may have changed.
  void wakeAll() {
    if (_runningAll || _running.isNotEmpty) {
      _dirtyAll = true;
      _dirty.clear();
      return;
    }
    _pendingAll = true;
    _pending.clear();
    _timer ??= Timer(window, _flush);
  }

  /// Forgets every wake that has not started a run yet. Runs under way finish,
  /// and nothing follows them.
  void cancelPending() {
    _timer?.cancel();
    _timer = null;
    _pending.clear();
    _pendingAll = false;
    _dirty.clear();
    _dirtyAll = false;
  }

  void _armOrCollapsePending() {
    if (_pending.length > maxKinds) {
      _pending.clear();
      wakeAll();
      return;
    }
    _timer ??= Timer(window, _flush);
  }

  void _record(
    Map<String, List<WakeMessage>> bucket,
    String kind,
    WakeMessage? message,
  ) {
    final kept = bucket[kind];
    if (kept == null) {
      bucket[kind] = message == null ? <WakeMessage>[] : <WakeMessage>[message];
    } else if (message == null) {
      if (kept.isNotEmpty && kept.length <= maxWakesKept) {
        kept.add(WakeMessage(kind));
      }
    } else if (kept.isEmpty) {
      // A prior external wake(kind) left an empty marker; keep an anonymous
      // wake alongside the channel wake so onlyFrom(self) stays false.
      kept
        ..add(WakeMessage(kind))
        ..add(message);
    } else if (kept.length < maxWakesKept) {
      kept.add(message);
    } else if (kept.length == maxWakesKept) {
      kept.add(WakeMessage(kind));
    }
  }

  void _flush() {
    _timer = null;
    if (_pendingAll) {
      _pendingAll = false;
      _pending.clear();
      _start(null);
      return;
    }
    final entries = _pending.entries.toList();
    _pending.clear();
    for (final MapEntry(:key, :value) in entries) {
      _start(WakeEvent(key, List.unmodifiable(value)));
    }
  }

  /// Runs [event], or a catch-up of everything when it is `null`.
  void _start(WakeEvent? event) {
    if (event == null) {
      _runningAll = true;
    } else {
      _running.add(event.kind);
    }
    unawaited(_run(event));
  }

  Future<void> _run(WakeEvent? event) async {
    try {
      await (event == null ? _runAll() : _runKind(event));
    } on Object catch (error, stackTrace) {
      _onError(error, stackTrace);
    } finally {
      if (event == null) {
        _runningAll = false;
      } else {
        _running.remove(event.kind);
      }
      _release();
    }
  }

  /// Schedules what woke while its run was going, once that run is over.
  void _release() {
    if (_dirtyAll) {
      if (_runningAll || _running.isNotEmpty) return;
      _dirtyAll = false;
      _dirty.clear();
      wakeAll();
      return;
    }
    for (final kind in _dirty.keys.toList()) {
      if (_pendingAll || _dirtyAll) return;
      if (_runningAll || _running.contains(kind)) continue;
      final messages = _dirty.remove(kind);
      if (messages == null) continue;
      _pending[kind] = messages;
      _armOrCollapsePending();
      if (_pendingAll) return;
    }
  }
}
