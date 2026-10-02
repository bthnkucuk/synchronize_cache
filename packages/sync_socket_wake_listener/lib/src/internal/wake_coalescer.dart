import 'dart:async';

/// Turns wakes into runs.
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
final class WakeCoalescer {
  WakeCoalescer({
    required this.window,
    required this._runKind,
    required this._runAll,
    required this._onError,
  });

  /// How long wakes are collected before a run starts.
  final Duration window;

  /// The most kinds that wait for a run of their own; past that, every kind
  /// waits for one catch-up. No app syncs anywhere near this many.
  static const maxKinds = 256;

  final Future<void> Function(String kind) _runKind;
  final Future<void> Function() _runAll;
  final void Function(Object error, StackTrace stackTrace) _onError;

  final _pending = <String>{};
  bool _pendingAll = false;
  final _running = <String>{};
  bool _runningAll = false;
  final _dirty = <String>{};
  bool _dirtyAll = false;
  Timer? _timer;

  /// The server said [kind] changed.
  void wake(String kind) {
    // A catch-up that has not started yet pulls this kind as well.
    if (_pendingAll || _dirtyAll) return;
    if (_runningAll || _running.contains(kind)) {
      _dirty.add(kind);
      if (_dirty.length > maxKinds) {
        _dirty.clear();
        _dirtyAll = true;
      }
      return;
    }
    _pending.add(kind);
    if (_pending.length > maxKinds) {
      _pending.clear();
      wakeAll();
      return;
    }
    _timer ??= Timer(window, _flush);
  }

  /// Whether every kind waits for a catch-up, which [wake] adds nothing to.
  bool get catchingUp => _pendingAll || _dirtyAll;

  /// Pull every kind: the connection was down, anything may have changed.
  void wakeAll() {
    if (_runningAll || _running.isNotEmpty) {
      _dirtyAll = true;
      return;
    }
    _pendingAll = true;
    _timer ??= Timer(window, _flush);
  }

  /// Forgets every wake that has not started a run yet. Runs under way
  /// finish, and nothing follows them.
  void cancelPending() {
    _timer?.cancel();
    _timer = null;
    _pending.clear();
    _pendingAll = false;
    _dirty.clear();
    _dirtyAll = false;
  }

  void _flush() {
    _timer = null;
    if (_pendingAll) {
      _pendingAll = false;
      _pending.clear();
      _start(null);
      return;
    }
    final kinds = _pending.toList();
    _pending.clear();
    for (final kind in kinds) {
      _start(kind);
    }
  }

  /// Runs [kind], or everything when it is `null`.
  void _start(String? kind) {
    if (kind == null) {
      _runningAll = true;
    } else {
      _running.add(kind);
    }
    unawaited(_run(kind));
  }

  Future<void> _run(String? kind) async {
    try {
      await (kind == null ? _runAll() : _runKind(kind));
    } on Object catch (error, stackTrace) {
      _onError(error, stackTrace);
    } finally {
      if (kind == null) {
        _runningAll = false;
      } else {
        _running.remove(kind);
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
    for (final kind in _dirty.toList()) {
      if (_runningAll || _running.contains(kind)) continue;
      _dirty.remove(kind);
      wake(kind);
    }
  }
}
