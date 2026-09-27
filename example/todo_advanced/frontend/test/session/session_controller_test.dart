import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:search_engine/search_engine.dart';
import 'package:todo_advanced_frontend/app/device.dart';
import 'package:todo_advanced_frontend/auth/auth_client.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/database/device_database.dart';
import 'package:todo_advanced_frontend/session/device_settings.dart';
import 'package:todo_advanced_frontend/session/session.dart';
import 'package:todo_advanced_frontend/session/session_controller.dart';

import '../helpers/fake_backend.dart';

/// The switch from one user to another, against the real [Session] — real
/// databases, both engines — and a backend that is just big enough.
void main() {
  late FakeBackend backend;
  late DeviceDatabase deviceDb;
  late Directory files;
  late List<String> events;
  late List<String> deleted;
  late SessionController controller;

  /// Database files, so a user's database is still there when they come
  /// back.
  AppDatabase openFile(String name) {
    events.add('open $name');
    return AppDatabase(NativeDatabase(File('${files.path}/$name.sqlite')));
  }

  SessionController newController({
    Future<Session> Function(String userId)? openSession,
  }) {
    final environment = SessionEnvironment(
      backendUrl: Uri.parse('http://backend.test'),
      device: const Device('A'),
      auth: AuthClient(
        backendUrl: Uri.parse('http://backend.test'),
        client: backend.client,
      ),
      openDatabase: openFile,
      client: backend.client,
      liveUpdates: false,
    );
    return SessionController(
      device: const Device('A'),
      settings: DeviceSettings(deviceDb),
      openSession:
          openSession ?? (userId) => Session.open(environment, userId: userId),
      deleteDatabase: (name) async => deleted.add(name),
      releaseScreens: () async => events.add('screens released'),
    );
  }

  setUp(() {
    backend = FakeBackend();
    deviceDb = DeviceDatabase(NativeDatabase.memory());
    files = Directory.systemTemp.createTempSync('sessions');
    events = [];
    deleted = [];
    controller = newController();
  });

  tearDown(() async {
    await controller.signOut();
    controller.dispose();
    await deviceDb.close();
    files.deleteSync(recursive: true);
  });

  test('signing in opens the user\'s own database, named after the device '
      'and the user', () async {
    await controller.signIn('Alice');

    final session = controller.session!;
    expect(session.userId, 'alice');
    expect(session.databaseName, 'todo_advanced_a_alice');
    expect(events, ['open todo_advanced_a_alice']);
    expect(session.credentials.token, isNotNull);
  });

  test('a switch takes the screens away, closes the old session, and only '
      'then opens the new one', () async {
    await controller.signIn('alice');
    final alice = controller.session!;
    events.clear();

    await controller.signIn('bob');

    expect(events, ['screens released', 'open todo_advanced_a_bob']);
    // Alice's database is closed: nothing of hers can be read or written by
    // bob's session, or by anything left over from hers.
    await expectLater(
      alice.db.customSelect('SELECT 1').get(),
      throwsA(anything),
    );
    expect(controller.session!.userId, 'bob');
  });

  test('switching back finds her rows and her index where she left them, '
      'without a pull', () async {
    await controller.signIn('alice');
    var session = controller.session!;
    final todo = await session.todos.create(title: 'Lighthouse repairs');
    await session.search.indexNow();
    await controller.signIn('bob');
    final requestsBefore = backend.requests.length;

    await controller.signIn('alice');
    session = controller.session!;

    expect((await session.todos.getById(todo.id))?.title, 'Lighthouse repairs');
    final found = await session.search.search(
      const SearchQuery(text: 'lighthouse'),
    );
    expect(found.hits.map((hit) => hit.id), [todo.id]);
    // Bob's token revoked, hers issued — and nothing pulled.
    expect(backend.requests.skip(requestsBefore).map((r) => r.url.path), [
      '/auth/logout',
      '/auth/login',
    ]);
  });

  test('a switch signs the user who leaves out on the server', () async {
    await controller.signIn('alice');
    final hers = controller.session!.credentials.token;

    await controller.signIn('bob');

    expect(backend.tokens, isNot(contains(hers)));
    expect(backend.tokens.values, ['bob']);
  });

  test('a change queued for alice is not sent by bob\'s sync, and is by '
      'hers', () async {
    await controller.signIn('alice');
    final todo = await controller.session!.todos.create(title: 'Hers');
    await controller.signIn('bob');

    await controller.session!.sync.sync();
    expect(backend.records, isEmpty);

    await controller.signIn('alice');
    await controller.session!.sync.sync();
    expect(backend.records['todos/${todo.id}']?['user_id'], 'alice');
  });

  test('signing in remembers the user as the last one, and as known on this '
      'device', () async {
    await controller.signIn('bob');
    await controller.signIn('carol');

    final settings = DeviceSettings(deviceDb);
    expect(await settings.lastUser(), 'carol');
    expect(controller.knownUsers, ['bob', 'carol']);
  });

  test('startup signs the remembered user in again', () async {
    await DeviceSettings(deviceDb).rememberSignIn('carol');

    await controller.restore();

    expect(controller.session?.userId, 'carol');
    expect(controller.knownUsers, ['carol']);
  });

  test('without a remembered user, startup leaves nobody signed in', () async {
    await controller.restore();

    expect(controller.session, isNull);
    expect(events, isEmpty);
  });

  test('signing out closes the session and tells the server, and keeps the '
      'data for next time', () async {
    await controller.signIn('alice');
    final token = controller.session!.credentials.token;

    await controller.signOut();

    expect(controller.session, isNull);
    expect(backend.tokens, isNot(contains(token)));
    expect(deleted, isEmpty);
    expect(await DeviceSettings(deviceDb).lastUser(), isNull);
    expect(controller.knownUsers, ['alice']);
  });

  test('forgetting the signed-in user signs them out and deletes their '
      'database on this device', () async {
    await controller.signIn('alice');

    await controller.forget('alice');

    expect(controller.session, isNull);
    expect(deleted, ['todo_advanced_a_alice']);
    expect(controller.knownUsers, isEmpty);
  });

  test('a name the backend would refuse opens nothing', () async {
    await expectLater(
      controller.signIn('not a name'),
      throwsA(isA<InvalidUserName>()),
    );

    expect(events, isEmpty);
    expect(controller.session, isNull);
  });

  test('signing in the user who already is changes nothing', () async {
    await controller.signIn('alice');
    final session = controller.session;

    await controller.signIn('alice');

    expect(controller.session, same(session));
    expect(events, ['open todo_advanced_a_alice']);
  });

  test(
    'two quick sign-ins end with the second user, each opened once',
    () async {
      await Future.wait([controller.signIn('alice'), controller.signIn('bob')]);

      expect(controller.session!.userId, 'bob');
      expect(events.where((event) => event.startsWith('open')), [
        'open todo_advanced_a_alice',
        'open todo_advanced_a_bob',
      ]);
    },
  );

  test('a session that cannot be opened is reported, and nobody is signed '
      'in', () async {
    final failing = newController(
      openSession: (_) => Future.error(StateError('disk full')),
    );
    addTearDown(failing.dispose);

    await failing.signIn('alice');

    expect(failing.session, isNull);
    expect(failing.error, isA<StateError>());
    expect(failing.opening, isNull);
  });

  test('while a session opens, the controller says for whom', () async {
    final opened = Completer<Session>();
    final slow = newController(openSession: (_) => opened.future);
    addTearDown(slow.dispose);

    final signingIn = slow.signIn('alice');
    await Future<void>.delayed(Duration.zero);
    expect(slow.opening, 'alice');

    opened.completeError(StateError('stopped by the test'));
    await signingIn;
    expect(slow.opening, isNull);
  });
}
