import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_conflict_dialog_view.dart';
import 'package:flutter/scheduler.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The conflict a window should ask about now: its session's current one,
/// while that window is the one the reader is in, on screen, nothing but
/// the sync panel lies over it, and it is not asking already — `null`
/// otherwise.
///
/// A conflict found by a sync in the background waits while the reader is
/// in the docs — the Todos section counts it — or in another device's
/// window — its sync pill says "Needs you" — and is asked about when they
/// come back to this window, instead of pulling them out of what they are
/// doing. It waits the same way while a sheet or a dialog of theirs is
/// open over the window. The sync panel is the exception: it is where a
/// run was asked for, the run waits for the answer, and the question opens
/// over the panel ([openQuestion]), which stays under it; the answer closes
/// both (`TodoConflictDialogRoute.settle`) — the panel used to come back
/// after it (QA 2026-09-28 #6). It never takes the panel's place: a
/// replaced sheet is dropped by the navigator in one frame, a moment after
/// the dialog came in.
final class DemoConflictCubit extends CubitSignal<ConflictInfo?> {
  new(this._window, this._conflicts, this._coordinator)
    : super(
        initialState: null,
        options: const SignalOptions(name: 'DemoConflictCubit'),
      ) {
    _stop = _conflicts.state.subscribe((_) => _decideAndEmit());
    _coordinator.addListener(_decideAndEmit);
  }

  final DemoWindow _window;
  final ConflictHandler _conflicts;
  final AppCoordinator _coordinator;
  late final void Function() _stop;

  void _decideAndEmit() {
    if (isClosed) return;
    final current = _conflicts.value.current;
    final demo = _window.stack.stack;
    final onScreen =
        _coordinator.module.sections.activeRoute is DemoLayout &&
        identical(_coordinator.module.windows.focused, _window) &&
        demo.any((route) => route is DemoTabsLayout);
    final asking = demo.any((route) => route is TodoConflictDialogRoute);
    final free = switch (demo.lastOrNull) {
      DemoTabsLayout() || SyncPanelSheetRoute() => true,
      _ => false,
    };
    // The switcher marks a window that waits for an answer.
    _markNeedsYou(current != null);
    emit(current != null && onScreen && free && !asking ? current : null);
  }

  /// Opens the dialog that asks about [conflict], over the window — or over
  /// the sync panel, when it is open.
  Future<void> openQuestion(ConflictInfo conflict) => _coordinator.push(
    TodoConflictDialogRoute(id: conflict.conflict.entityId),
  );

  @override
  Future<void> close() async {
    if (isClosed) return;
    _coordinator.removeListener(_decideAndEmit);
    _stop();
    _markNeedsYou(false);
    await super.close();
  }

  /// Says on the window whether a conflict of its waits — after the frame
  /// when a navigation is being built: the switcher rebuilds from it.
  void _markNeedsYou(bool waits) {
    if (!_window.isOpen || _window.needsYou.value == waits) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      _window.needsYou.value = waits;
      return;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_window.isOpen) _window.needsYou.value = waits;
    });
  }
}
