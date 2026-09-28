import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/lab/failures/lab_message.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/model/last_sync.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What the lab's experiments stand on: what the server has armed for this
/// user, whether this device may reach the network, whether a button is
/// under way, and what the last one came to.
@immutable
final class LabState {
  const new({
    this.armed = ArmedSimulations.none,
    this.online = true,
    this.busy = false,
    this.message,
  });

  /// What `GET /simulate/state` last said is armed — what the ARMED stamps
  /// show.
  final ArmedSimulations armed;

  /// Whether this device may reach the network (the lab's airplane mode).
  final bool online;

  /// Whether a button's work is under way.
  final bool busy;

  /// How the last button went — shown once, then cleared.
  final Message? message;

  /// A copy with the given parts changed; the message stays.
  LabState copyWith({ArmedSimulations? armed, bool? online, bool? busy}) =>
      LabState(
        armed: armed ?? this.armed,
        online: online ?? this.online,
        busy: busy ?? this.busy,
        message: message,
      );

  /// A copy saying [message] — or nothing.
  LabState withMessage(Message? message) =>
      LabState(armed: armed, online: online, busy: busy, message: message);

  @override
  bool operator ==(Object other) =>
      other is LabState &&
      other.armed == armed &&
      other.online == online &&
      other.busy == busy &&
      other.message == message;

  @override
  int get hashCode => Object.hash(armed, online, busy, message);
}

/// The lab's buttons: what they do to the server, as another device of the
/// signed-in user ([LabActions]), and to this device — todo_advanced's
/// `LabScreen` state, as a cubit.
///
/// The ARMED stamps show what the server says it has armed for the user,
/// not what a page remembers having asked for: syncs use the slots up,
/// another tab of the same user may arm or disarm them, and a reload
/// forgets whatever a page knew. So the state is read again after every
/// button and after every sync that finished.
final class LabCubit extends CubitSignal<LabState> {
  new({
    required this._actions,
    required this._sync,
    required this._network,
    required this._todos,
    required this._notes,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now,
       super(
         initialState: LabState(online: _network.online),
         options: const SignalOptions(name: 'LabCubit'),
       ) {
    _seenSync = _sync.value.lastSync;
    _stopSync = _sync.state.subscribe((state) {
      // A sync that finished may have used an armed slot up.
      if (identical(state.lastSync, _seenSync)) return;
      _seenSync = state.lastSync;
      unawaited(refresh());
    });
    _stopNetwork = _network.state.subscribe((online) {
      if (!isClosed) emit(value.copyWith(online: online));
    });
    unawaited(refresh());
  }

  final LabActions _actions;
  final SyncService _sync;
  final NetworkSwitch _network;
  final TodoRepository _todos;
  final NoteRepository _notes;
  final DateTime Function() _now;
  late final void Function() _stopSync;
  late final void Function() _stopNetwork;
  LastSyncSummary? _seenSync;

  /// Reads what the server has armed; a server that cannot be asked leaves
  /// the stamps as they were.
  Future<void> refresh() async {
    try {
      final armed = await _actions.armed();
      if (!isClosed) emit(value.copyWith(armed: armed));
    } on Object {
      // The stamps keep what they last knew.
    }
  }

  /// Switches this device's network on or off — experiment 1. Only this
  /// device: the lab's own buttons still reach the server.
  void setOnline({required bool online}) => _network.online = online;

  // --- The server's failures, armed and disarmed.

  /// Makes the next six writes fail with [status] — experiments 2 and 3.
  Future<void> failWrites(int status) => _act(
    'Arming the failures',
    () => _actions.failWrites(status: status),
    done: 'Armed: the next 6 writes fail with $status',
    next: 'Edit something and press Send now.',
  );

  /// Disarms [failWrites] and [poisonFirstTodo].
  Future<void> stopFailingWrites() => _act(
    'Disarming',
    _actions.stopFailingWrites,
    done: 'Disarmed: writes go through again',
  );

  /// Makes the next request take six seconds — experiment 8.
  Future<void> delayNextRequest() => _act(
    'Arming the slow server',
    _actions.delayNextRequest,
    done: 'Armed: the next request takes 6 s',
    next: 'Press Sync now, and keep using the app.',
  );

  /// Disarms [delayNextRequest] — the delay, not the failing writes.
  Future<void> stopDelaying() => _act(
    'Disarming',
    _actions.stopDelaying,
    done: 'Disarmed: the server answers at once again',
  );

  /// Makes the server reject the first todo, and only it — experiment 4.
  Future<void> poisonFirstTodo() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act(
      'Poisoning the todo',
      () => _actions.failWrites(status: 422, requests: 100, entityId: todo.id),
      done: 'The server will now reject “${todo.title}”',
      next: 'Edit it and press Send now five times.',
    );
  }

  // --- The other device.

  /// Another device changes the first todo's priority — experiment 5.
  Future<void> editFirstTodoElsewhere() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act(
      'Editing the todo elsewhere',
      () => _actions.editTodoElsewhere(todo.id),
      done: 'Another device changed the priority of “${todo.title}”',
      next: 'Edit it here too, and press Send now.',
    );
  }

  /// Another device edits the first note's body — experiment 5.
  Future<void> editFirstNoteElsewhere() async {
    final note = await _firstNote();
    if (note == null) return;
    await _act(
      'Editing the note elsewhere',
      () => _actions.editNoteElsewhere(
        note.id,
        body: 'Added by another device at ${_clockTime()}',
      ),
      done: 'Another device changed the body of “${note.title}”',
      next: 'Change its title here, and press Send now.',
    );
  }

  /// Another device deletes the first todo — experiment 6.
  Future<void> deleteFirstTodoElsewhere() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act(
      'Deleting the todo elsewhere',
      () => _actions.deleteElsewhere('todos', todo.id),
      done: 'Another device deleted “${todo.title}”',
      next: 'Press Get changes.',
    );
  }

  /// Edits the first todo twice without a sync in between, then sends —
  /// experiment 7. The second edit is based on the first one's local row,
  /// but the *base* sent to the server is still the version it last
  /// returned, which is why this is no conflict with yourself.
  Future<void> twoQuickEdits() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act('Editing twice', () async {
      final original = todo.title;
      final first = await _todos.update(todo, title: '$original (1)');
      await _todos.update(first, title: '$original (2)');
      await _sync.sendNow();
    }, done: 'Both edits sent');
  }

  /// Another device edits the first todo, then this device deletes it —
  /// experiment 9.
  Future<void> deleteWhatWasEdited() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act(
      'Editing elsewhere and deleting here',
      () async {
        await _actions.editTodoElsewhere(todo.id);
        await _todos.delete(todo);
      },
      done: 'Edited elsewhere, deleted here',
      next: 'Press Send now.',
    );
  }

  // --- The attachments (the Search lab's card).

  /// Another device attaches a text to the newest note.
  Future<void> attachToNewestNote() async {
    final note = await _firstNote(newest: true);
    if (note == null) return;
    await _act(
      'Attaching the text',
      () => _actions.attachToNote(
        note.id,
        text:
            'Transcript for ${note.title}. This text never travelled with '
            'the note: the sync only carried its address, and the search '
            'engine downloaded it. Search for "transcript" to find it.',
      ),
      done: 'Attached to “${note.title}”',
      next:
          'Press Get changes, or wait for the live update, then search for '
          '"transcript".',
    );
  }

  /// Makes the next two attachment downloads fail with 503.
  Future<void> failAttachments() => _act(
    'Breaking the downloads',
    () => _actions.failAttachments(requests: 2),
    done: 'The next 2 downloads will fail with 503',
  );

  /// Makes the next attachment download take six seconds.
  Future<void> delayAttachments() => _act(
    'Slowing the downloads',
    _actions.delayAttachments,
    done: 'The next download will take 6 s',
  );

  /// Disarms [failAttachments] and [delayAttachments].
  Future<void> stopBreakingAttachments() => _act('Disarming', () async {
    await _actions.stopFailingAttachments();
    if (value.armed.slots['delay']?['target'] == 'attachments') {
      await _actions.stopDelaying();
    }
  }, done: 'Downloads work again');

  /// The page showed the message.
  void clearMessage() {
    if (!isClosed && value.message != null) emit(value.withMessage(null));
  }

  /// Runs [action] — [what] it does, in words — says how it went, and reads
  /// what is armed again.
  Future<void> _act(
    String what,
    Future<void> Function() action, {
    required String done,
    String next = '',
  }) async {
    if (isClosed || value.busy) return;
    emit(value.copyWith(busy: true));
    Message message;
    try {
      await action();
      message = LabDoneMessage(done, next: next);
    } on Object catch (error) {
      message = LabFailedMessage(what, error);
    }
    if (isClosed) return;
    emit(value.copyWith(busy: false).withMessage(message));
    await refresh();
  }

  Future<Todo?> _firstTodo() async {
    final todos = await _todos.getAll();
    if (todos.isNotEmpty) return todos.first;
    _say(
      LabNeedsMessage(
        'Add a todo first',
        detail:
            'and sync it: the other device can only change what the '
            'server has.',
      ),
    );
    return null;
  }

  /// The first note of the list — pinned first — or the one changed last.
  Future<Note?> _firstNote({bool newest = false}) async {
    final notes = await _notes.getAll();
    if (notes.isNotEmpty) {
      if (!newest) return notes.first;
      return notes.reduce((a, b) => b.updatedAt.isAfter(a.updatedAt) ? b : a);
    }
    _say(
      LabNeedsMessage(
        'Add a note first',
        detail:
            'and sync it: the server cannot touch a note it has never '
            'seen.',
      ),
    );
    return null;
  }

  void _say(Message message) {
    if (!isClosed) emit(value.withMessage(message));
  }

  String _clockTime() {
    final now = _now().toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(now.hour)}:${two(now.minute)}';
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _stopSync();
    _stopNetwork();
    await super.close();
  }
}
