import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What the conflict dialog of one todo shows: the conflict, when it is the
/// one waiting for a decision, and the merge being put together.
@immutable
final class ConflictViewState {
  const new({this.conflict, this.merged, this.merging = false});

  /// The todo's conflict, while it is the current one; `null` otherwise.
  final ConflictInfo? conflict;

  /// The merge as it stands: the local version, field by field replaced
  /// by the server's where the reader picked it.
  final Todo? merged;

  /// Whether the merge editor is open.
  final bool merging;

  @override
  bool operator ==(Object other) =>
      other is ConflictViewState &&
      identical(other.conflict, conflict) &&
      other.merged == merged &&
      other.merging == merging;

  @override
  int get hashCode => Object.hash(identityHashCode(conflict), merged, merging);
}

/// The conflict dialog's state for the todo [id]: follows the session's
/// [ConflictHandler] — the dialog shows the todo's conflict while it is
/// the current one — and keeps the merge the reader is putting together.
///
/// The decision itself is the dialog route's (`TodoConflictDialogRoute.
/// settle`).
final class ConflictCubit extends CubitSignal<ConflictViewState> {
  new(this._handler, {required this.id})
    : super(
        initialState: const ConflictViewState(),
        options: const SignalOptions(name: 'ConflictCubit'),
      ) {
    _stop = _handler.state.subscribe((queue) => _followAndEmit(queue.current));
  }

  final ConflictHandler _handler;

  /// The todo the dialog is about.
  final String id;
  late final void Function() _stop;

  void _followAndEmit(ConflictInfo? current) {
    if (isClosed) return;
    final mine = current != null && current.key == ('todos', id);
    if (!mine) {
      emit(const ConflictViewState());
      return;
    }
    if (identical(value.conflict, current)) return;
    emit(ConflictViewState(conflict: current, merged: current.localTodo));
  }

  /// Opens the merge editor, starting from the local version.
  void startMerge() {
    final conflict = value.conflict;
    if (conflict == null || isClosed) return;
    emit(
      ConflictViewState(
        conflict: conflict,
        merged: value.merged ?? conflict.localTodo,
        merging: true,
      ),
    );
  }

  /// The merge with a field picked: [merged].
  void pick(Todo merged) {
    final conflict = value.conflict;
    if (conflict == null || isClosed) return;
    emit(ConflictViewState(conflict: conflict, merged: merged, merging: true));
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _stop();
    await super.close();
  }
}
