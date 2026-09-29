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
    this.clockAhead = false,
    this.message,
  });

  /// What `GET /simulate/state` last said is armed — what the ARMED stamps
  /// show.
  final ArmedSimulations armed;

  /// Whether this device may reach the network (the lab's airplane mode).
  final bool online;

  /// Whether a button's work is under way.
  final bool busy;

  /// Whether the sync engine's clock is a week ahead of the device's.
  final bool clockAhead;

  /// How the last button went — shown once, then cleared.
  final Message? message;

  /// A copy with the given parts changed; the message stays.
  LabState copyWith({
    ArmedSimulations? armed,
    bool? online,
    bool? busy,
    bool? clockAhead,
  }) => LabState(
    armed: armed ?? this.armed,
    online: online ?? this.online,
    busy: busy ?? this.busy,
    clockAhead: clockAhead ?? this.clockAhead,
    message: message,
  );

  /// A copy saying [message] — or nothing.
  LabState withMessage(Message? message) => LabState(
    armed: armed,
    online: online,
    busy: busy,
    clockAhead: clockAhead,
    message: message,
  );

  @override
  bool operator ==(Object other) =>
      other is LabState &&
      other.armed == armed &&
      other.online == online &&
      other.busy == busy &&
      other.clockAhead == clockAhead &&
      other.message == message;

  @override
  int get hashCode => Object.hash(armed, online, busy, clockAhead, message);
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
  /// [switchUser] signs another user in on this device — experiment 15.
  new({
    required this._actions,
    required this._sync,
    required this._network,
    required this._todos,
    required this._notes,
    this._switchUser,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now,
       super(
         initialState: LabState(
           online: _network.online,
           clockAhead: _sync.clockSkew != Duration.zero,
         ),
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
  final Future<void> Function()? _switchUser;
  final DateTime Function() _now;

  /// How many todos another device writes for experiment 16.
  static const manyRows = 120;

  /// The ids of what [writeManyElsewhere] wrote, for [deleteManyElsewhere].
  final List<String> _writtenElsewhere = [];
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

  /// Makes the server forget this device's sign-in, and drops the live
  /// feed, which comes back with the stale token — experiment 2's second
  /// half: the feed is refused (`4401`), signs in again and is back at once;
  /// the next send is answered `401`, signs in again and goes.
  Future<void> expireSignIn() => _act(
    'Expiring the sign-in',
    () async {
      await _actions.forgetToken();
      _sync.live.dropConnection();
    },
    done: 'The server forgot this sign-in',
    next:
        'With live updates on, the sync panel says the sign-in expired, then '
        'connected again; press Send now: signed in again, sent.',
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

  /// The priority another device gives [todo]: one it does not have. The
  /// first todo is the top of the list — ordered by priority — so it is
  /// usually P1 already, and "priority 1" changed nothing: the question
  /// showed no change of the other device's (QA 2026-09-28 F14).
  static int otherPriority(Todo todo) => todo.priority == 1 ? 3 : 1;

  /// Another device changes [todo]'s priority to [otherPriority].
  Future<void> _prioritizeElsewhere(Todo todo) =>
      _actions.editTodoElsewhere(todo.id, priority: otherPriority(todo));

  /// Another device changes the first todo's priority — experiment 5.
  Future<void> editFirstTodoElsewhere() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act(
      'Editing the todo elsewhere',
      () => _prioritizeElsewhere(todo),
      done:
          'Another device set the priority of “${todo.title}” to '
          'P${otherPriority(todo)}',
      next: _liveUpdatesOffOr('Edit it here too, and press Send now.'),
    );
  }

  /// What to do next in a conflict experiment — [next] — or, while live
  /// updates are on, the step before it: they pull the other device's
  /// change within a second, and the edit here then meets no conflict
  /// (QA 2026-09-28 F15).
  String _liveUpdatesOffOr(String next) => _sync.live.enabled
      ? 'Live updates are on: they pull the change within a second, and no '
            'conflict follows. Switch them off in the sync panel first.'
      : next;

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
      next: _liveUpdatesOffOr('Change its title here, and press Send now.'),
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
  /// experiment 7. The outbox folds the second edit into the first, which
  /// waits: one change, one request, carrying the second. Its *base* is
  /// still the version the server last returned, which is why this is no
  /// conflict with yourself.
  Future<void> twoQuickEdits() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act('Editing twice', () async {
      final original = todo.title;
      final first = await _todos.update(todo, title: '$original (1)');
      await _todos.update(first, title: '$original (2)');
      await _sync.sendNow();
    }, done: 'Both edits sent, as one request');
  }

  /// Another device edits the first todo, then this device deletes it —
  /// experiment 9.
  Future<void> deleteWhatWasEdited() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act(
      'Editing elsewhere and deleting here',
      () async {
        await _prioritizeElsewhere(todo);
        await _todos.delete(todo);
      },
      done: 'Edited elsewhere, deleted here',
      next: _liveUpdatesOffOr('Press Send now.'),
    );
  }

  // --- The edge cases (app review 2026-09-28 #8).

  /// Switches this device's connection off, and makes, edits and deletes a
  /// todo — experiment 10. Returns its id, for its sheet: two operations
  /// wait, the creation with the edit folded into it, and the delete.
  Future<String?> createEditDeleteOffline() async {
    String? id;
    await _act(
      'Working offline',
      () async {
        _network.online = false;
        final made = await _todos.create(title: 'Made offline ${_clockTime()}');
        final edited = await _todos.update(
          made,
          title: '${made.title}, edited',
        );
        await _todos.delete(edited);
        id = made.id;
      },
      done: 'Offline: one todo made, edited and deleted',
      next:
          'Its sheet lists what waits. Switch the connection on and press '
          'Send now.',
    );
    return id;
  }

  /// Another device deletes the first todo, then this device edits it —
  /// experiment 11.
  Future<void> editWhatWasDeletedElsewhere() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act(
      'Deleting elsewhere and editing here',
      () async {
        await _actions.deleteElsewhere('todos', todo.id);
        await _todos.update(todo, title: '${todo.title} (edited here)');
      },
      done: 'Deleted elsewhere, edited here',
      next: _liveUpdatesOffOr('Press Send now.'),
    );
  }

  /// Another device deletes the first note, then this device edits it —
  /// experiment 11, for a note.
  Future<void> editNoteWhatWasDeletedElsewhere() async {
    final note = await _firstNote();
    if (note == null) return;
    await _act(
      'Deleting elsewhere and editing here',
      () async {
        await _actions.deleteElsewhere('notes', note.id);
        await _notes.update(note, title: '${note.title} (edited here)');
      },
      done: 'Deleted elsewhere, edited here',
      next: _liveUpdatesOffOr('Press Send now: the note settles it by itself.'),
    );
  }

  /// Another device changes the first todo's priority; this one its title
  /// — experiment 12.
  Future<void> differentFieldsOnTwoDevices() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act(
      'Editing on two devices',
      () async {
        await _prioritizeElsewhere(todo);
        await _todos.update(todo, title: '${todo.title} (renamed here)');
      },
      done:
          'The priority changed elsewhere (P${otherPriority(todo)}), the '
          'title here',
      next: _liveUpdatesOffOr('Press Send now.'),
    );
  }

  /// Switches "send right after every change" on and edits the first todo
  /// five times in a row — experiment 13.
  Future<void> burstOfEdits() async {
    final todo = await _firstTodo();
    if (todo == null) return;
    await _act(
      'Editing five times',
      () async {
        await _sync.setPushOnChange(enabled: true);
        final title = todo.title;
        var current = todo;
        for (var i = 1; i <= 5; i++) {
          current = await _todos.update(current, title: '$title $i');
        }
      },
      done: 'Five edits, in a burst',
      next: 'The sync log: one "upsert todos" for the five.',
    );
  }

  /// Slows the server down, sends an edit of the first todo — the push
  /// after a write — and has another device change the second one while
  /// that push is under way: the wake the server sends waits for the push
  /// and then pulls — experiment 14.
  Future<void> wakeDuringPush() async {
    final todos = await _todos.getAll();
    if (todos.length < 2) {
      _say(
        LabNeedsMessage(
          'Add two todos first',
          detail: 'and sync them: one is sent, the other changes elsewhere.',
        ),
      );
      return;
    }
    final (pushed, other) = (todos[0], todos[1]);
    await _act(
      'Pushing slowly',
      () async {
        await _actions.delayNextRequest(milliseconds: 3000);
        await _sync.setPushOnChange(enabled: true);
        await _todos.update(pushed, title: '${pushed.title} (sent slowly)');
        // The push goes after its debounce and waits on the server; then
        // the other device writes, and the server wakes this one.
        await Future<void>.delayed(const Duration(milliseconds: 800));
        await _prioritizeElsewhere(other);
      },
      done: '“${other.title}” changed elsewhere while a push was under way',
      next:
          'Its new priority arrives about 3 s from now, right after the '
          'push — with live updates on.',
    );
  }

  /// Slows the server down, starts a sync and switches to another user
  /// while it runs — experiment 15.
  Future<void> switchDuringSlowRun() async {
    final switchUser = _switchUser;
    if (switchUser == null) return;
    await _act('Switching during a slow sync', () async {
      await _actions.delayNextRequest();
      await _todos.create(title: 'On its way ${_clockTime()}');
      unawaited(_sync.sync().then<void>((_) {}, onError: (Object _) {}));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await switchUser();
    }, done: 'Switched while a sync was under way');
  }

  /// Another device writes [manyRows] todos — experiment 16.
  Future<void> writeManyElsewhere() => _act(
    'Writing $manyRows todos elsewhere',
    () async =>
        _writtenElsewhere.addAll(await _actions.writeTodosElsewhere(manyRows)),
    done: 'Another device wrote $manyRows todos',
    next: 'Press Get changes: pages of ${SyncService.pageSize}.',
  );

  /// Another device deletes what [writeManyElsewhere] wrote.
  Future<void> deleteManyElsewhere() => _act(
    'Deleting them elsewhere',
    () async {
      await _actions.deleteTodosElsewhere([..._writtenElsewhere]);
      _writtenElsewhere.clear();
    },
    done: 'Another device deleted them',
    next: 'Press Get changes.',
  );

  /// Whether this device's clock — as the sync engine reads it — is a week
  /// ahead: experiment 17.
  bool get clockAhead => _sync.clockSkew != Duration.zero;

  /// Puts the engine's clock a week ahead, or back — experiment 17.
  void setClockAhead({required bool ahead}) {
    _sync.setClockSkew(ahead ? const Duration(days: 8) : Duration.zero);
    if (!isClosed) emit(value.copyWith(clockAhead: ahead));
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
