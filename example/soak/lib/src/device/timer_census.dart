import 'dart:async';

/// Counts the timers made in a zone: how many are alive (waiting to fire,
/// periodic ones until cancelled), how many were made, by their kind.
///
/// A device runs inside [zone]: the engine's retries, the debounce of a
/// push after a write, the transport's watchdogs, the wake listener's
/// backoff and the HTTP client's idle timers are all made there — so a
/// count that keeps growing over hours is a schedule that accumulates.
final class TimerCensus {
  int _alive = 0;
  int _alivePeriodic = 0;
  int created = 0;
  int createdPeriodic = 0;
  int maxAlive = 0;

  int get alive => _alive;
  int get alivePeriodic => _alivePeriodic;

  /// The zone specification that counts.
  late final ZoneSpecification specification = ZoneSpecification(
    createTimer: (self, parent, zone, duration, callback) {
      created++;
      _born();
      var counted = true;
      void release() {
        if (!counted) return;
        counted = false;
        _alive--;
      }

      final timer = parent.createTimer(zone, duration, () {
        release();
        callback();
      });
      return _CountedTimer(timer, release);
    },
    createPeriodicTimer: (self, parent, zone, period, callback) {
      createdPeriodic++;
      _born();
      _alivePeriodic++;
      var counted = true;
      void release() {
        if (!counted) return;
        counted = false;
        _alive--;
        _alivePeriodic--;
      }

      final timer = parent.createPeriodicTimer(zone, period, callback);
      return _CountedTimer(timer, release);
    },
  );

  void _born() {
    _alive++;
    if (_alive > maxAlive) maxAlive = _alive;
  }

  Map<String, Object?> toJson() => {
    'alive': _alive,
    'alivePeriodic': _alivePeriodic,
    'created': created,
    'createdPeriodic': createdPeriodic,
    'maxAlive': maxAlive,
  };
}

/// A timer that tells its census when it is cancelled.
final class _CountedTimer implements Timer {
  new(this._timer, this._release);

  final Timer _timer;
  final void Function() _release;

  @override
  void cancel() {
    _timer.cancel();
    _release();
  }

  @override
  bool get isActive => _timer.isActive;

  @override
  int get tick => _timer.tick;
}
