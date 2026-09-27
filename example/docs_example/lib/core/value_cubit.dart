import 'package:bloc_signals/bloc_signals.dart';

/// One value a widget keeps for itself — which file of a code sample is
/// shown — owned by the widget tree through a `BlocSignalProvider`, which
/// creates it once and closes it with the tree.
///
/// What ire keeps in `signal(context, …)` with oref, so the widget stays a
/// `StatelessWidget`; here it is a state container like every other one.
final class ValueCubit<T> extends CubitSignal<T> {
  new(T initial) : super(initialState: initial);

  /// Shows [value] instead.
  void set(T value) => emit(value);
}
