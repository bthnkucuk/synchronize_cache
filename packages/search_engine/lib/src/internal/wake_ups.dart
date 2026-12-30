import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';

/// When the engine looks at its queue without being asked.
///
/// Two reasons to wake up: something was written to a table it indexes
/// (debounced, so a burst of writes costs one pass), and a document whose
/// backoff has run out. Both end in the same callback, and neither fires
/// more often than the debounce — a queue the engine cannot empty must not
/// keep a device busy.
@internal
final class WakeUps {
  WakeUps({required this.debounce, required this.onWake, this.shouldWake});

  /// How long a write is given to be followed by more writes.
  final Duration debounce;

  /// Run one pass, on whatever schedule brought us here.
  final void Function() onWake;

  /// When provided, gates arming timers so paused, stopped, or disposed
  /// engines never allocate wake-up timers.
  final bool Function()? shouldWake;

  // Cancelled by [detach] and [cancel]; this is as long as it must live.
  // ignore: cancel_subscriptions
  StreamSubscription<Set<TableUpdate>>? _sources;
  Timer? _afterWrite;
  Timer? _afterBackoff;

  /// Wakes up whenever drift reports a write to one of [tables].
  void listenTo(GeneratedDatabase db, Iterable<String> tables) {
    final previous = _sources;
    if (previous != null) unawaited(previous.cancel());
    _sources = db
        .tableUpdates(
          TableUpdateQuery.allOf([
            for (final table in tables) TableUpdateQuery.onTableName(table),
          ]),
        )
        .listen((_) => afterWrite());
  }

  /// Schedules a pass one debounce from now, replacing the one that was
  /// scheduled before.
  void afterWrite() {
    cancelAfterWrite();
    if (shouldWake != null && !shouldWake!()) return;
    _afterWrite = Timer(debounce, onWake);
  }

  /// Schedules a pass in [delay], or after the debounce when that is longer.
  void afterBackoff(Duration delay) {
    cancelAfterBackoff();
    if (shouldWake != null && !shouldWake!()) return;
    _afterBackoff = Timer(delay < debounce ? debounce : delay, onWake);
  }

  /// Cancels any pending post-write debounce timer.
  void cancelAfterWrite() {
    _afterWrite?.cancel();
    _afterWrite = null;
  }

  /// Cancels any pending backoff retry timer.
  void cancelAfterBackoff() {
    _afterBackoff?.cancel();
    _afterBackoff = null;
  }

  /// Stops listening and forgets what was scheduled.
  ///
  /// The subscription's cancel is not awaited: after `cancel()` no write is
  /// delivered any more, and the future drift returns for it completes in the
  /// root zone — never run in a fake-async test, where `stop()` used to hang
  /// on it.
  void detach() {
    cancel();
    final sources = _sources;
    _sources = null;
    if (sources != null) unawaited(sources.cancel());
  }

  /// Forgets what was scheduled, without giving up the subscription.
  void cancel() {
    cancelAfterWrite();
    cancelAfterBackoff();
  }
}
