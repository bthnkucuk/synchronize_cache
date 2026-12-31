import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The counts the window's navigation shows next to its sections: changes
/// waiting to be sent, by kind, and the conflicts waiting for a decision.
@immutable
final class DemoCounts {
  const new({this.todosPending = 0, this.notesPending = 0, this.conflicts = 0});

  final int todosPending;
  final int notesPending;

  /// Todos that changed here and elsewhere; notes settle their own.
  final int conflicts;

  /// The changes of [section] waiting in the outbox.
  int pendingOf(DemoSection section) => switch (section) {
    DemoSection.todos => todosPending,
    DemoSection.notes => notesPending,
    _ => 0,
  };

  /// The conflicts of [section] waiting for a decision.
  int conflictsOf(DemoSection section) =>
      section == DemoSection.todos ? conflicts : 0;

  DemoCounts copyWith({int? todosPending, int? notesPending, int? conflicts}) =>
      DemoCounts(
        todosPending: todosPending ?? this.todosPending,
        notesPending: notesPending ?? this.notesPending,
        conflicts: conflicts ?? this.conflicts,
      );

  @override
  bool operator ==(Object other) =>
      other is DemoCounts &&
      other.todosPending == todosPending &&
      other.notesPending == notesPending &&
      other.conflicts == conflicts;

  @override
  int get hashCode => Object.hash(todosPending, notesPending, conflicts);

  @override
  String toString() =>
      'DemoCounts(todos $todosPending, notes $notesPending, '
      'conflicts $conflicts)';
}

/// The session's counts for the window's navigation: the outbox per kind,
/// as it changes, and the conflict queue.
final class DemoCountsCubit extends CubitSignal<DemoCounts> {
  new(Session session)
    : super(
        initialState: const DemoCounts(),
        options: const SignalOptions(name: 'DemoCountsCubit'),
      ) {
    _todos = session.db.outbox
        .watchPendingCount(kinds: const {'todos'})
        .listen((count) => _emitCounts(value.copyWith(todosPending: count)));
    _notes = session.db.outbox
        .watchPendingCount(kinds: const {'notes'})
        .listen((count) => _emitCounts(value.copyWith(notesPending: count)));
    _stopConflicts = session.sync.conflicts.state.subscribe(
      (queue) => _emitCounts(value.copyWith(conflicts: queue.count)),
    );
  }

  late final StreamSubscription<int> _todos;
  late final StreamSubscription<int> _notes;
  late final void Function() _stopConflicts;

  void _emitCounts(DemoCounts counts) {
    if (!isClosed) emit(counts);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _stopConflicts();
    unawaited(_todos.cancel());
    unawaited(_notes.cancel());
    await super.close();
  }
}
