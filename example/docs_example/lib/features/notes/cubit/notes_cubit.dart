import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/todos/failures/todo_message.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The note list: the user's notes as they change — pinned first, then the
/// newest — and what the last action on one came to.
@immutable
final class NotesState {
  const new({this.notes = const Loading(), this.message});

  final Loadable<List<Note>> notes;

  /// How the last action went, when it needs saying — shown once, then
  /// cleared.
  final Message? message;

  NotesState copyWith({Loadable<List<Note>>? notes, Message? message}) =>
      NotesState(notes: notes ?? this.notes, message: message);

  @override
  bool operator ==(Object other) =>
      other is NotesState && other.notes == notes && other.message == message;

  @override
  int get hashCode => Object.hash(notes, message);
}

/// The note list on screen: follows the user's notes — a change pulled from
/// another device, or merged by itself after a conflict, shows at once —
/// and pins or unpins one.
final class NotesCubit extends CubitSignal<NotesState> {
  new(this._notes)
    : super(
        initialState: const NotesState(),
        options: const SignalOptions(name: 'NotesCubit'),
      ) {
    _watch = _notes.watchAll().listen(
      (notes) => _emitNotes(Loaded(notes)),
      onError: (Object error) => _emitNotes(LoadFailed(error)),
    );
  }

  final NoteRepository _notes;
  late final StreamSubscription<List<Note>> _watch;

  void _emitNotes(Loadable<List<Note>> notes) {
    if (!isClosed) emit(NotesState(notes: notes, message: value.message));
  }

  /// Pins [note], or unpins it: only that field changes.
  Future<void> togglePinned(Note note) async {
    try {
      await _notes.togglePinned(note);
    } on Object catch (error) {
      if (isClosed) return;
      emit(
        value.copyWith(
          message: ItemFailedMessage(
            '${note.pinned ? 'Unpinning' : 'Pinning'} “${note.title}”',
            error,
          ),
        ),
      );
    }
  }

  /// The list showed the message.
  void clearMessage() {
    if (value.message != null) emit(value.copyWith());
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    unawaited(_watch.cancel());
    await super.close();
  }
}
