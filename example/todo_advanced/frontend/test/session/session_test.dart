import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:search_engine/search_engine.dart';
import 'package:todo_advanced_frontend/app/device.dart';
import 'package:todo_advanced_frontend/auth/auth_client.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/session/session.dart';

import '../helpers/fake_backend.dart';

/// One user's session: what it opens, what its requests carry, and what
/// closing it leaves behind.
void main() {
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

  test('its sync carries the user\'s token, and nobody else\'s', () async {
    final alice = await open('alice');
    await alice.todos.create(title: 'Hers');

    await alice.sync.sync();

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

  test('a token the server refuses is renewed, and the next sync carries '
      'the new one', () async {
    final alice = await open('alice');
    await alice.todos.create(title: 'Queued before the token expired');
    final expired = alice.credentials.token!;
    backend.tokens.remove(expired);

    await expectLater(alice.sync.sync(), throwsA(anything));
    await pumpEventQueue();

    expect(alice.credentials.token, isNot(expired));
    final stats = await alice.sync.sync();
    expect(stats.pushed, 1);
    expect(await alice.db.takeOutbox(), isEmpty);
  });

  test('without a connection the data still opens, and the first 401 after '
      'it signs in', () async {
    backend.reachable = false;
    final alice = await open('alice');
    expect(alice.credentials.token, isNull);
    await alice.todos.create(title: 'Written offline');

    backend.reachable = true;
    await expectLater(alice.sync.sync(), throwsA(anything));
    await pumpEventQueue();

    expect(alice.credentials.token, isNotNull);
    expect((await alice.sync.sync()).pushed, 1);
  });

  test('an attachment is downloaded with the user\'s token', () async {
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
    final waiting = alice.conflicts.resolve(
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
}
