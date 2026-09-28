import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The time, every second — for a countdown on screen ("next automatic
/// sync in 0:42"), which is derived, never stored. Owned by the view that
/// counts down, and stopped with it.
final class ClockCubit extends CubitSignal<DateTime> {
  new({DateTime Function()? now, Duration every = const Duration(seconds: 1)})
    : _now = now ?? DateTime.now,
      super(
        initialState: (now ?? DateTime.now)(),
        options: const SignalOptions(name: 'ClockCubit'),
      ) {
    _timer = Timer.periodic(every, (_) {
      if (!isClosed) emit(_now());
    });
  }

  final DateTime Function() _now;
  late final Timer _timer;

  @override
  Future<void> close() async {
    if (isClosed) return;
    _timer.cancel();
    await super.close();
  }
}
