import 'package:bloc_signals/bloc_signals.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// Something that is read once and shown: still loading, there, or failed.
@immutable
sealed class const Loadable<T>();

final class const Loading<T>() extends Loadable<T> {
  @override
  bool operator ==(Object other) => other is Loading<T>;

  @override
  int get hashCode => (Loading<T>).hashCode;
}

final class const Loaded<T>(final T value) extends Loadable<T> {
  @override
  bool operator ==(Object other) => other is Loaded<T> && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

final class const LoadFailed<T>(final Object error) extends Loadable<T> {
  @override
  bool operator ==(Object other) =>
      other is LoadFailed<T> && other.error == error;

  @override
  int get hashCode => error.hashCode;
}

/// Reads one value with [load], and again when asked to.
///
/// The screens' readers — a page, the list of pages — are this, with the
/// read as their only knowledge of where the value comes from.
class LoadCubit<T> extends CubitSignal<Loadable<T>> {
  /// [name] is its name in the log: say what it reads.
  new(this._read, {String name = 'LoadCubit'})
    : super(
        initialState: Loading<T>(),
        options: SignalOptions(name: name),
      );

  final Future<T> Function() _read;

  /// Reads the value, showing [Loading] again unless it is the first read.
  Future<void> load() async {
    if (value is! Loading<T>) emit(Loading<T>());
    try {
      final loaded = await _read();
      if (!isClosed) emit(Loaded(loaded));
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      emit(LoadFailed(error));
      emitError(error, stackTrace);
    }
  }
}
