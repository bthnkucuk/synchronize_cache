import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// A row the server holds and this device cannot store: the pull skips it
/// and keeps the rest, and the app has to say so — which row, and why —
/// instead of reporting a sync with "0 errors".
void main() {
  // The live feed, off here, still follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late AppDatabase db;
  late TestSync harness;

  Map<String, Object?> todo(String id, String title) => {
    'id': id,
    'user_id': 'alice',
    'title': title,
    'description': null,
    'completed': false,
    'priority': 3,
    'due_date': null,
    'updated_at': '2026-09-27T12:00:00.000Z',
    'deleted_at': null,
  };

  setUp(() async {
    backend = FakeBackend();
    db = createTestDatabase();
    // One the local table takes, and one it refuses: 300 characters of
    // title, from a server that took them before it knew better.
    backend.records
      ..['todos/fine'] = todo('fine', 'Buy milk')
      ..['todos/too-long'] = todo('too-long', 'x' * 300);
    harness = TestSync(
      db,
      backend,
      authorization: await signIn(backend, 'alice'),
    );
    await harness.sync.start();
  });

  tearDown(() async {
    await harness.close();
    await db.close();
  });

  test('a pulled row this device cannot store is in the sync log, named by '
      'its id, with the reason', () async {
    await harness.sync.getChanges();

    final errors = [
      for (final entry in harness.log.value)
        if (entry.level == SyncLogLevel.error) entry.message,
    ];
    expect(
      errors,
      contains(
        allOf(
          startsWith('Pull error: '),
          contains('(id too-long)'),
          contains('Must at most be 255 characters long'),
        ),
      ),
    );
    // Everything around it arrived.
    expect(await db.select(db.todos).get(), hasLength(1));
  });

  test('Full resync says why it did not bring everything', () async {
    await harness.sync.fullResync();

    final last = harness.sync.value.lastSync!;
    expect(last.what, 'Full resync');
    expect(last.firstError, isNotNull);
    expect(harness.lines, contains(contains('(id too-long)')));
  });
}
