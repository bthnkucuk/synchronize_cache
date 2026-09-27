import 'package:docs_example/features/sync/data/notes_conflict_policy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// How notes settle a conflict by themselves, and what the sync log says
/// about it.
void main() {
  final now = DateTime.utc(2026, 9, 27, 12);

  Map<String, Object?> note({required String title, required String body}) => {
    'id': 'note-1',
    'user_id': 'alice',
    'title': title,
    'body': body,
    'pinned': false,
    'attachment_url': null,
    'updated_at': now.toIso8601String(),
    'deleted_at': null,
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
      ),
      log: logged.add,
    );

    expect(resolution, isA<AcceptServer>());
    expect(logged.single, startsWith('Note "Still wanted" was edited on '));
  });
}
