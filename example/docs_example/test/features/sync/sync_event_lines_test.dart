import 'package:docs_example/config/di.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/talker.dart' show TalkerSettings;

import '../../helpers/fake_backend.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// What the sync writes to the app's log about the engine's events: words,
/// never a type's name — `'$event'` of an event without a `toString` of its
/// own printed `Instance of 'minified:vo'` after every push in a release
/// build on the web (QA 2026-09-28 F10).
void main() {
  // The live feed, off here, still follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Talker talker;
  setUp(() {
    talker = Talker(
      settings: TalkerSettings(useHistory: true, useConsoleLogs: false),
    );
    DI.registerSingleton<Talker>(talker);
  });
  tearDown(() => DI.unregister<Talker>());

  test('a push and a failed push: each event a line in words', () async {
    final backend = FakeBackend();
    final db = createTestDatabase();
    final harness = TestSync(
      db,
      backend,
      authorization: await signIn(backend, 'alice'),
    );
    addTearDown(() async {
      await harness.close();
      await db.close();
    });
    final todos = TodoRepository(db, harness.sync.todoTable, userId: 'alice');
    await harness.sync.start();

    await todos.create(title: 'Words');
    await harness.sync.sendNow();
    // A failed send too: the other path that printed an instance.
    harness.sync.network.online = false;
    await todos.create(title: 'Offline');
    try {
      await harness.sync.sendNow();
    } on Object {
      // Said in the log.
    }

    final lines = [
      for (final entry in talker.history) entry.message ?? '',
      ...harness.lines,
    ];
    expect(lines.where((line) => line.contains('Instance of')), isEmpty);
    expect(lines, contains('Pushed a batch of 1: 1 ok'));
  });
}
