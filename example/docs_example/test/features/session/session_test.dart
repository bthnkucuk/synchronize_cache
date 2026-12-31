import 'package:docs_example/core/device.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:search_engine/search_engine.dart';

import '../../helpers/fake_backend.dart';

/// One user's session: what it opens, what its requests carry, and what
/// closing it leaves behind.
void main() {
  // The live feed, off here, still follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late SessionEnvironment environment;
  Session? session;

  setUp(() {
    backend = FakeBackend();
    environment = SessionEnvironment(
      backendUrl: Uri.parse('http://backend.test'),
      device: const Device('B'),
      auth: AuthClient(
        backendUrl: Uri.parse('http://backend.test'),
        client: backend.client,
      ),
      openDatabase: (_) => AppDatabase(NativeDatabase.memory()),
      client: backend.client,
      liveUpdates: false,
    );
  });

  tearDown(() async => session?.close());

  Future<Session> open(String userId) async =>
      session = await Session.open(environment, userId: userId);

  test("its sync carries the user's token, and nobody else's", () async {
    final alice = await open('alice');
    await alice.todos.create(title: 'Hers');

    await alice.sync.service.sync();

    final callers = backend.callersOf('/todos');
    expect(callers, isNotEmpty);
    expect(callers, everyElement('alice'));
  });

  test('what is written in it belongs to its user', () async {
    final alice = await open('alice');

    final todo = await alice.todos.create(title: 'Hers');
    final note = await alice.notes.create(title: 'Hers too');

    expect((await alice.todos.getById(todo.id))?.userId, 'alice');
    expect((await alice.notes.getById(note.id))?.userId, 'alice');
  });

  // The transport renews the token inside the request that was refused
  // (`RestTransport.refreshToken`): the sync goes through in the same run.
  test('a token the server refuses is renewed inside the request, and the '
      'same sync goes through with the new one', () async {
    final alice = await open('alice');
    await alice.todos.create(title: 'Queued before the token expired');
    final expired = alice.credentials.token!;
    backend.tokens.remove(expired);

    final stats = await alice.sync.service.sync();

    expect(alice.credentials.token, isNot(expired));
    expect(stats.pushed, 1);
    expect(await alice.db.outbox.take(), isEmpty);
    // Refused once, sent again with the new token.
    expect(backend.callersOf('/todos'), contains('alice'));
  });

  test('without a connection the data still opens, and the first request '
      'after it signs in and goes through', () async {
    backend.reachable = false;
    final alice = await open('alice');
    expect(alice.credentials.token, isNull);
    await alice.todos.create(title: 'Written offline');

    backend.reachable = true;
    final stats = await alice.sync.service.sync();

    expect(alice.credentials.token, isNotNull);
    expect(stats.pushed, 1);
    expect(await alice.db.outbox.take(), isEmpty);
  });

  test("an attachment is downloaded with the user's token", () async {
    final alice = await open('alice');
    await alice.db
        .into(alice.db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n1',
            userId: const Value('alice'),
            title: 'Interview',
            attachmentUrl: const Value('http://backend.test/attachments/n1'),
            updatedAt: DateTime.utc(2026),
          ),
        );

    await alice.search.indexNow();

    expect(backend.callersOf('/attachments'), ['alice']);
    final found = await alice.search.search(
      const SearchQuery(text: 'kestanelik'),
    );
    expect(found.hits.map((hit) => hit.id), ['n1']);
  });

  // The lab's airplane mode is the device's: everything the device sends
  // goes through it, not only the sync.
  test('with the connection switched off, neither a sign-in nor an '
      'attachment download leaves the device', () async {
    // The app's own environment: its sign-ins go through the switch too.
    environment = SessionEnvironment(
      backendUrl: Uri.parse('http://backend.test'),
      device: const Device('B'),
      openDatabase: (_) => AppDatabase(NativeDatabase.memory()),
      client: backend.client,
      liveUpdates: false,
    );
    addTearDown(environment.network.close);
    final alice = await open('alice');
    final attachment = Uri.parse('http://backend.test/attachments/n1');

    environment.network.online = false;
    final before = backend.requests.length;

    expect(await alice.credentials.renew(), isFalse);
    await expectLater(
      alice.downloads.get(attachment),
      throwsA(isA<http.ClientException>()),
    );
    expect(backend.requests, hasLength(before));

    environment.network.online = true;
    expect(await alice.credentials.renew(), isTrue);
    expect((await alice.downloads.get(attachment)).statusCode, 200);
  });

  test('closing defers a conflict nobody answered, and closes the '
      'database', () async {
    final alice = await open('alice');
    final now = DateTime.now().toUtc();
    final waiting = alice.sync.conflicts.resolve(
      Conflict(
        kind: 'todos',
        entityId: 't1',
        opId: 'op-1',
        localData: {
          'id': 't1',
          'title': 'Mine',
          'updated_at': now.toIso8601String(),
        },
        serverData: {
          'id': 't1',
          'title': 'Theirs',
          'updated_at': now.toIso8601String(),
        },
        localTimestamp: now,
        serverTimestamp: now,
      ),
    );

    await alice.close();
    session = null;

    expect(await waiting, isA<DeferResolution>());
    await expectLater(
      alice.db.customSelect('SELECT 1').get(),
      throwsA(anything),
    );
  });

  test('the scope it opens: the kinds it syncs and indexes', () async {
    final alice = await open('alice');

    // The todos, the notes, the kinds of the conflict-strategy cases and
    // of the feature tables — one engine, one table each (the readings have
    // an engine of their own, `ReadingsSync`).
    expect(alice.sync.kinds, {
      'todos',
      'notes',
      'tags',
      'preferences',
      'progress',
      'counters',
      'labels',
      'checklists',
      'checklist_items',
    });
    expect(alice.sync.todoTable.kind, 'todos');
    expect(alice.sync.noteTable.kind, 'notes');
    expect(
      [for (final table in alice.sync.caseTables) table.kind],
      [
        'tags',
        'preferences',
        'progress',
        'counters',
        'labels',
        'checklists',
        'checklist_items',
      ],
    );
    expect(alice.sync.device, 'B');
    expect(alice.sync.userId, 'alice');
    expect(alice.databaseName, 'docs_example_b_alice');
  });

  // The library's owner check (core 0.3.0): a database is synced for the
  // user it was first opened for. The app keeps one database per (device,
  // user) and never meets it; here bob is handed the database alice used —
  // her unsent change in it — as a mistake in that would.
  test("a database first opened for another user does not open, and none of "
      'it is sent', () async {
    final hers = AppDatabase(NativeDatabase.memory());
    await hers.claimSyncOwner('alice');
    await TodoRepository(
      hers,
      todoSyncTable(hers),
      userId: 'alice',
    ).create(title: 'Hers, not sent yet');
    environment = SessionEnvironment(
      backendUrl: Uri.parse('http://backend.test'),
      device: const Device('B'),
      auth: AuthClient(
        backendUrl: Uri.parse('http://backend.test'),
        client: backend.client,
      ),
      openDatabase: (_) => hers,
      client: backend.client,
      liveUpdates: false,
    );

    await expectLater(
      open('bob'),
      throwsA(
        isA<DatabaseOwnerException>()
            .having((e) => e.owner, 'owner', 'alice')
            .having((e) => e.requestedBy, 'requestedBy', 'bob'),
      ),
    );

    expect(backend.callersOf('/todos'), isEmpty);
    await expectLater(
      hers.customSelect('SELECT 1').get(),
      throwsA(anything),
      reason: 'closed by the open that refused it',
    );
  });
}
