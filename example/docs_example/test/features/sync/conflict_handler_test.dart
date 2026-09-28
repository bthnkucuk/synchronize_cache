import 'dart:async';

import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// How a todo that conflicts waits for the user: one conflict on screen,
/// the rest queued behind it, and a decision that reaches the waiting sync
/// at once.
void main() {
  late SyncLog log;
  late ConflictHandler handler;

  setUp(() {
    log = SyncLog();
    handler = ConflictHandler(log: log);
  });

  tearDown(() async {
    await handler.close();
    await log.close();
  });

  Conflict conflict({
    String id = 'test-id',
    String localTitle = 'Local Title',
    String serverTitle = 'Server Title',
    bool delete = false,
    bool deletedThere = false,
  }) {
    final now = DateTime.now().toUtc();
    return Conflict(
      kind: 'todos',
      entityId: id,
      opId: 'op-$id',
      localData: delete
          ? const {}
          : {
              'id': id,
              'title': localTitle,
              'completed': false,
              'priority': 3,
              'updated_at': now.toIso8601String(),
            },
      serverData: {
        'id': id,
        'title': serverTitle,
        'completed': true,
        'priority': 1,
        'updated_at': now.toIso8601String(),
        if (deletedThere) 'deleted_at': now.toIso8601String(),
      },
      localTimestamp: now,
      serverTimestamp: now,
      operationType: delete ? OpType.delete : OpType.upsert,
    );
  }

  Iterable<String> lines() => log.value.map((entry) => entry.message);

  test('starts with no conflicts', () {
    expect(handler.hasConflicts, isFalse);
    expect(handler.conflictCount, 0);
    expect(handler.currentConflict, isNull);
    expect(handler.value, ConflictQueue.empty);
  });

  test('a conflict is on screen at once, with both versions, and is in '
      'the log', () async {
    final answer = handler.resolve(conflict());

    expect(handler.hasConflicts, isTrue);
    expect(handler.conflictCount, 1);
    expect(handler.currentConflict!.localTodo.title, 'Local Title');
    expect(handler.currentConflict!.serverTodo.title, 'Server Title');
    expect(handler.conflictedItems, {('todos', 'test-id')});
    expect(lines(), contains('Conflict detected for "Local Title"'));
    expect(log.value.last.level, SyncLogLevel.warning);

    handler.resolveWithServer();
    await answer;
  });

  test('the fields that differ are named', () async {
    final answer = handler.resolve(
      conflict(localTitle: 'Local', serverTitle: 'Server'),
    );

    expect(handler.currentConflict!.conflictingFields, [
      'title',
      'completed',
      'priority',
    ]);

    handler.resolveWithServer();
    await answer;
  });

  group('the decision', () {
    test('local force-pushes this device\'s version', () async {
      final answer = handler.resolve(conflict());

      handler.resolveWithLocal();

      expect(await answer, isA<AcceptClient>());
      expect(handler.currentConflict, isNull);
      expect(handler.hasConflicts, isFalse);
      expect(lines(), contains('Resolved with local: "Local Title"'));
    });

    test('server keeps the other device\'s version', () async {
      final answer = handler.resolve(conflict());

      handler.resolveWithServer();

      expect(await answer, isA<AcceptServer>());
      expect(lines(), contains('Resolved with server: "Server Title"'));
    });

    test('merged pushes what the user put together', () async {
      final answer = handler.resolve(conflict());

      handler.resolveWithMerged(
        Todo(
          id: 'test-id',
          title: 'Merged Title',
          completed: true,
          priority: 2,
          updatedAt: DateTime.now().toUtc(),
        ),
      );

      final merged = await answer as AcceptMerged;
      expect(merged.mergedData['title'], 'Merged Title');
      expect(lines(), contains('Resolved with merge: "Merged Title"'));
    });

    test('skipping keeps the server\'s version', () async {
      final answer = handler.resolve(conflict());

      handler.skipConflict();

      expect(await answer, isA<AcceptServer>());
    });
  });

  group('a delete that meets an edit', () {
    test('is told apart — the conflict says it is a delete — and asks '
        'whether it goes or comes back', () async {
      final answer = handler.resolve(conflict(delete: true));

      expect(handler.currentConflict!.isDelete, isTrue);
      expect(handler.currentConflict!.conflictingFields, isEmpty);
      expect(
        lines(),
        contains(
          'You deleted "Server Title" while another device was still '
          'editing it',
        ),
      );

      handler.resolveWithLocal();
      expect(await answer, isA<AcceptClient>());
      expect(lines(), contains('Deleted anyway: "Server Title"'));
    });

    test('merged means keeping the other device\'s version: a merged '
        'delete is nothing the engine can push', () async {
      final answer = handler.resolve(conflict(delete: true));

      handler.resolveWithMerged(
        Todo(id: 'test-id', title: 'x', updatedAt: DateTime.now().toUtc()),
      );

      expect(await answer, isA<AcceptServer>());
    });
  });

  // App review 2026-09-28 #3: an edit that met a deletion on the other
  // device was asked as a plain "changed here and elsewhere", and "Use
  // server" made the todo vanish while "Use local" or a merge brought it
  // back without a word.
  group('an edit that meets a deletion on the other device', () {
    test('is told apart — the server holds a tombstone — and says so in '
        'the log', () async {
      final answer = handler.resolve(conflict(deletedThere: true));

      final info = handler.currentConflict!;
      expect(info.isDelete, isFalse);
      expect(info.isServerDeleted, isTrue);
      expect(info.serverTodo.deletedAt, isNotNull);
      expect(
        lines(),
        contains('You edited "Local Title" while another device deleted it'),
      );

      handler.resolveWithServer();
      expect(await answer, isA<AcceptServer>());
    });

    test("keeping this device's version brings the todo back", () async {
      final answer = handler.resolve(conflict(deletedThere: true));

      handler.resolveWithLocal();

      expect(await answer, isA<AcceptClient>());
      expect(
        lines(),
        contains('Brought back: "Local Title", with this device\'s version'),
      );
    });

    test('taking the other device\'s side lets the deletion stand, and the '
        'edit goes', () async {
      final answer = handler.resolve(conflict(deletedThere: true));

      handler.resolveWithServer();

      expect(await answer, isA<AcceptServer>());
      expect(
        lines(),
        contains('Let "Local Title" go: deleted, as the other device did'),
      );
    });

    test('a merge brings it back too: what goes out is not deleted', () async {
      final answer = handler.resolve(conflict(deletedThere: true));
      final info = handler.currentConflict!;

      handler.resolveWithMerged(
        info.localTodo.copyWith(priority: info.serverTodo.priority),
      );

      final merged = await answer as AcceptMerged;
      expect(merged.mergedData['deleted_at'], isNull);
      expect(merged.mergedData['priority'], 1);
      expect(lines(), contains('Brought back with a merge: "Local Title"'));
    });
  });

  test('data the app cannot read is deferred to the next sync', () async {
    final unreadable = Conflict(
      kind: 'todos',
      entityId: 'bad',
      opId: 'op-bad',
      localData: const {'id': 'bad'},
      serverData: const {'id': 'bad'},
      localTimestamp: DateTime.utc(2026),
      serverTimestamp: DateTime.utc(2026),
    );

    expect(await handler.resolve(unreadable), isA<DeferResolution>());
    expect(handler.hasConflicts, isFalse);
    expect(log.value.last.level, SyncLogLevel.error);
  });

  group('several conflicts', () {
    test('are shown in order, one at a time', () async {
      final first = handler.resolve(conflict(id: 'id-1', localTitle: 'First'));
      final second = handler.resolve(
        conflict(id: 'id-2', localTitle: 'Second'),
      );

      expect(handler.currentConflict!.localTodo.title, 'First');
      expect(handler.conflictCount, 2);
      expect(handler.conflictedItems, {('todos', 'id-1'), ('todos', 'id-2')});

      handler.resolveWithServer();
      await first;
      expect(handler.currentConflict!.localTodo.title, 'Second');
      expect(handler.conflictCount, 1);

      handler.resolveWithServer();
      await second;
      expect(handler.hasConflicts, isFalse);
    });

    test('one that waits is answered the moment it is decided, not at the '
        'next poll', () async {
      final first = handler.resolve(conflict(id: 'id-1'));
      final second = handler.resolve(
        conflict(id: 'id-2', localTitle: 'Second'),
      );
      ConflictResolution? answer;
      unawaited(second.then((resolution) => answer = resolution));

      handler.resolveWithServer();
      await first;
      handler.resolveWithLocal();
      // A zero-length timer runs after every microtask: the answer has to be
      // there by then, with no timer of its own to wait for.
      await Future<void>.delayed(Duration.zero);

      expect(answer, isA<AcceptClient>());
    });

    test('one that waits is deferred after the timeout, and the log says '
        'so', () async {
      final handler = ConflictHandler(
        log: log,
        resolutionTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(handler.close);
      final first = handler.resolve(conflict(id: 'id-1'));
      final second = handler.resolve(
        conflict(id: 'id-2', localTitle: 'Second'),
      );

      expect(await second, isA<DeferResolution>());
      expect(lines().last, 'Conflict resolution timed out for "Second"');
      expect(log.value.last.level, SyncLogLevel.warning);

      handler.resolveWithServer();
      expect(await first, isA<AcceptServer>());
    });

    test('the one on screen never times out', () async {
      final handler = ConflictHandler(
        log: log,
        resolutionTimeout: const Duration(milliseconds: 10),
      );
      addTearDown(handler.close);
      ConflictResolution? answer;
      final shown = handler.resolve(conflict(id: 'id-1'));
      unawaited(shown.then((resolution) => answer = resolution));

      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(answer, isNull);

      handler.resolveWithLocal();
      expect(await shown, isA<AcceptClient>());
    });
  });

  group('closing', () {
    test('answers every open conflict with "not now" and forgets '
        'them', () async {
      final shown = handler.resolve(conflict(id: 'id-1'));
      final waiting = handler.resolve(conflict(id: 'id-2'));

      await handler.close();

      expect(await shown, isA<DeferResolution>());
      expect(await waiting, isA<DeferResolution>());
      expect(handler.hasConflicts, isFalse);
      expect(handler.conflictedItems, isEmpty);
    });

    test('defers a conflict that arrives afterwards at once, instead of '
        'waiting for a dialog nobody will see', () async {
      await handler.close();

      expect(
        await handler.resolve(conflict(id: 'id-3')),
        isA<DeferResolution>(),
      );
      expect(handler.hasConflicts, isFalse);
    });
  });
}
