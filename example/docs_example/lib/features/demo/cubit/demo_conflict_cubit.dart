import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/todos/views/todo_conflict_dialog_view.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The conflict the demo should ask about now: the session's current one,
/// while the demo's window is on screen and not asking already — `null`
/// otherwise.
///
/// A conflict found by a sync in the background waits while the reader is
/// in the docs — the Todos section counts it — and is asked about when they
/// come back to the demo, instead of pulling them out of the page they are
/// reading.
final class DemoConflictCubit extends CubitSignal<ConflictInfo?> {
  new(this._conflicts, this._coordinator)
    : super(
        initialState: null,
        options: const SignalOptions(name: 'DemoConflictCubit'),
      ) {
    _stop = _conflicts.state.subscribe((_) => _decideAndEmit());
    _coordinator.addListener(_decideAndEmit);
  }

  final ConflictHandler _conflicts;
  final AppCoordinator _coordinator;
  late final void Function() _stop;

  void _decideAndEmit() {
    if (isClosed) return;
    final current = _conflicts.value.current;
    final demo = _coordinator.module.demoPath.stack;
    final onScreen =
        _coordinator.section == AppSection.demo &&
        demo.any((route) => route is DemoTabsLayout);
    final asking = demo.any((route) => route is TodoConflictDialogRoute);
    emit(current != null && onScreen && !asking ? current : null);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _coordinator.removeListener(_decideAndEmit);
    _stop();
    await super.close();
  }
}
