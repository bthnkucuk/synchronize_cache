import 'dart:async';

/// Cooperative cancellation signal owned by `SyncEngine` or transport runners
/// and cancelled on disposal/close.
///
/// Active backoff sleeps and listeners register a cancel callback while waiting
/// and remove it once done, so long-lived instances retain zero callbacks
/// across cycles.
final class SyncCancellationToken {
  bool _cancelled = false;
  final Set<void Function()> _cancelCallbacks = {};

  /// Whether [cancel] has been called.
  bool get isCancelled => _cancelled;

  /// Registers [callback] to run when [cancel] is invoked (or immediately if
  /// already cancelled). Returns a disposer that removes [callback].
  void Function() addListener(void Function() callback) {
    if (_cancelled) {
      callback();
      return () {};
    }
    _cancelCallbacks.add(callback);
    return () => _cancelCallbacks.remove(callback);
  }

  /// Waits for [duration] and resolves to `true`, or resolves to `false` when
  /// already cancelled or if [cancel] is called before [duration] elapses.
  ///
  /// Allocates zero timers when already cancelled or when
  /// `duration <= Duration.zero`.
  Future<bool> delay(Duration duration) {
    if (_cancelled) return Future<bool>.value(false);
    if (duration <= Duration.zero) return Future<bool>.value(true);

    final completer = Completer<bool>();
    late final Timer timer;
    void onCancel() {
      timer.cancel();
      if (!completer.isCompleted) completer.complete(false);
    }

    _cancelCallbacks.add(onCancel);
    timer = Timer(duration, () {
      _cancelCallbacks.remove(onCancel);
      if (!completer.isCompleted) completer.complete(true);
    });
    return completer.future;
  }

  /// Cancels every active [delay] timer / listener and marks this token as
  /// cancelled.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final callbacks = _cancelCallbacks.toList(growable: false);
    _cancelCallbacks.clear();
    for (final callback in callbacks) {
      callback();
    }
  }
}

/// Sleeps for [duration], returning `false` if [cancellation] cancels first.
Future<bool> delayWithCancellation(
  SyncCancellationToken? cancellation,
  Duration duration,
) {
  if (cancellation != null) return cancellation.delay(duration);
  if (duration <= Duration.zero) return Future<bool>.value(true);
  return Future<void>.delayed(duration).then((_) => true);
}
