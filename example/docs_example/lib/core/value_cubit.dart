import 'package:bloc_signals/bloc_signals.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// One value a widget keeps for itself — which file of a code sample is
/// shown — owned by the widget tree through a `BlocSignalProvider`, which
/// creates it once and closes it with the tree.
///
/// What ire keeps in `signal(context, …)` with oref, so the widget stays a
/// `StatelessWidget`; here it is a state container like every other one.
final class ValueCubit<T> extends CubitSignal<T> {
  /// [name] is its name in the log: say what it holds.
  new(T initial, {String name = 'ValueCubit'})
    : super(
        initialState: initial,
        options: SignalOptions(name: name),
      );

  /// Shows [value] instead.
  void set(T value) => emit(value);
}
