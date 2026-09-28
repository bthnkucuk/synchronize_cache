import 'package:docs_example/features/sync/data/notes_conflict_policy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// How notes settle a conflict by themselves, and what the sync log says
/// about it.
void main() {
  final now = DateTime.utc(2026, 9, 27, 12);

  Map<String, Object?> note({
    required String title,
    required String body,
    DateTime? deletedAt,
  }) => {
    'id': 'note-1',
    'user_id': 'alice',
    'title': title,
    'body': body,
    'pinned': false,
    'attachment_url': null,
    'updated_at': now.toIso8601String(),
    'deleted_at': deletedAt?.toIso8601String(),
  };

  test('the title from here and the body from there are both kept, and the '
      'log names those two — not the fields both devices hold the '
      'same', () async {
    final logged = <String>[];

    final resolution = await resolveNoteConflict(
      Conflict(
        kind: 'notes',
        entityId: 'note-1',
        opId: 'op-1',
        localData: note(title: 'Title from here', body: 'Old body'),
        serverData: note(title: 'Old title', body: 'Body from there'),
        localTimestamp: now,
        serverTimestamp: now,
        changedFields: {'title'},
      ),
      log: logged.add,
    );

    final merged = (resolution as AcceptMerged).mergedData;
    expect(merged['title'], 'Title from here');
    expect(merged['body'], 'Body from there');
    expect(logged, [
      'Note "Title from here" merged automatically — title from this '
          'device, body from the other device.',
    ]);
  });

  test('an edit on another device beats a delete here: the note comes '
      'back', () async {
    final logged = <String>[];

    final resolution = await resolveNoteConflict(
      Conflict(
        kind: 'notes',
        entityId: 'note-1',
        opId: 'op-1',
        localData: const {},
        serverData: note(title: 'Still wanted', body: 'Edited there'),
        localTimestamp: now,
        serverTimestamp: now,
        operationType: OpType.delete,
      ),
      log: logged.add,
    );

    expect(resolution, isA<AcceptServer>());
    expect(logged.single, startsWith('Note "Still wanted" was edited on '));
  });

  // App review 2026-09-28 #3: an edit here that met a deletion there was
  // merged into the tombstone — the note was gone with the edit inside it,
  // and the log said "nothing from the other device".
  test('an edit here beats a delete on another device too: the note comes '
      'back with the edit, and the log says it was deleted there', () async {
    final logged = <String>[];

    final resolution = await resolveNoteConflict(
      Conflict(
        kind: 'notes',
        entityId: 'note-1',
        opId: 'op-1',
        localData: note(title: 'Edited here', body: 'Old body'),
        serverData: note(
          title: 'Old title',
          body: 'Old body',
          deletedAt: now.add(const Duration(minutes: 1)),
        ),
        localTimestamp: now,
        serverTimestamp: now.add(const Duration(minutes: 1)),
        changedFields: {'title'},
      ),
      log: logged.add,
    );

    final merged = (resolution as AcceptMerged).mergedData;
    expect(merged['deleted_at'], isNull, reason: 'it comes back');
    expect(merged['title'], 'Edited here');
    expect(merged['body'], 'Old body');
    expect(logged, [
      'Note "Edited here" was deleted on another device while you edited it '
          'here — the edit wins and the note comes back. Delete it again if '
          'you still want it gone.',
    ]);
  });

  test('the log names the fields a user would call theirs — never the '
      "server's version stamps", () async {
    final logged = <String>[];

    await resolveNoteConflict(
      Conflict(
        kind: 'notes',
        entityId: 'note-1',
        opId: 'op-1',
        localData: note(title: 'Here', body: 'Same'),
        serverData: {
          ...note(title: 'There', body: 'Same'),
          'updated_at': now.add(const Duration(seconds: 5)).toIso8601String(),
        },
        localTimestamp: now,
        serverTimestamp: now.add(const Duration(seconds: 5)),
        changedFields: {'title'},
      ),
      log: logged.add,
    );

    expect(logged, [
      'Note "Here" merged automatically — title from this device, nothing '
          'from the other device.',
    ]);
  });
}
