import 'package:connectivity_plus/connectivity_plus.dart' show Connectivity;
import 'package:docs_example/core/device.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signals_core/signals_core.dart';

import '../../helpers/fake_backend.dart';

/// Who is signed in on a device: sign-in, the switch from one user to
/// another, sign-out and "forget" — each user with a database of their own.
void main() {
  const device = Device('B');
  late FakeBackend backend;
  late DeviceDatabase deviceDb;
  late DeviceSettings settings;
  late List<String> opened;
  late List<String> deleted;
  late List<SessionState> states;
  late SessionCubit sessions;
  void Function()? stopWatching;

  SessionCubit build() {
    final backendUrl = Uri.parse('http://backend.test');
    final environment = SessionEnvironment(
      backendUrl: backendUrl,
      device: device,
      auth: AuthClient(backendUrl: backendUrl, client: backend.client),
      openDatabase: (name) {
        opened.add(name);
        return AppDatabase(NativeDatabase.memory());
      },
      client: backend.client,
      liveUpdates: false,
    );
    final cubit = SessionCubit(
      device: device,
      settings: settings,
      openSession: (userId) => Session.open(environment, userId: userId),
      deleteDatabase: (name) async => deleted.add(name),
      releaseScreens: () async {},
    );
    stopWatching = effect(() {
      states.add(cubit.state.value);
    });
    return cubit;
  }

  setUp(() {
    backend = FakeBackend();
    deviceDb = DeviceDatabase(NativeDatabase.memory());
    settings = DeviceSettings(deviceDb);
    opened = [];
    deleted = [];
    states = [];
    sessions = build();
  });

  tearDown(() async {
    stopWatching?.call();
    await sessions.close();
    await deviceDb.close();
  });

  test('a first start finds nobody signed in, and is ready', () async {
    expect(sessions.isReady, isFalse);
    await sessions.restore();
    expect(sessions.isReady, isTrue);
    expect(sessions.value.signedIn, isFalse);
    expect(sessions.value.knownUsers, isEmpty);
  });

  test("signing in opens the user's own database on this device", () async {
    await sessions.signIn('  Alice ');

    final session = sessions.value.session!;
    expect(session.userId, 'alice');
    expect(opened, ['docs_example_b_alice']);
    expect(session.databaseName, device.databaseNameFor('alice'));
    expect(backend.requests.map((r) => r.url.path), ['/auth/login']);
    expect(await settings.lastUser(), 'alice');
    expect(sessions.value.knownUsers, ['alice']);
  });

  test('a name the backend would refuse is refused here', () async {
    await expectLater(sessions.signIn('a b!'), throwsA(isA<InvalidUserName>()));
    expect(sessions.value.signedIn, isFalse);
  });

  test('a switch takes the old session away in one state, then opens the '
      "new user's", () async {
    await sessions.signIn('alice');
    final alice = sessions.value.session!;
    states.clear();

    await sessions.signIn('bob');

    expect(states.map((s) => (s.userId, s.opening)), [
      (null, 'bob'),
      ('bob', null),
    ]);
    expect(opened, ['docs_example_b_alice', 'docs_example_b_bob']);
    expect(sessions.value.session, isNot(same(alice)));
    expect(sessions.value.knownUsers, containsAll(['alice', 'bob']));
  });

  test("a switch closes the old user's sync scope before the new one "
      'opens: conflicts deferred, the engine, the chips and the log '
      'closed', () async {
    await sessions.signIn('alice');
    final alice = sessions.value.session!.sync;

    await sessions.signIn('bob');

    expect(alice.conflicts.isClosed, isTrue);
    expect(alice.service.isClosed, isTrue);
    expect(alice.itemStates.isClosed, isTrue);
    expect(alice.log.isClosed, isTrue);
    final bob = sessions.value.session!.sync;
    expect(bob.userId, 'bob');
    expect(bob.service.isClosed, isFalse);
  });

  test('signing out closes the sync scope too', () async {
    await sessions.signIn('alice');
    final alice = sessions.value.session!.sync;

    await sessions.signOut();

    expect(alice.service.isClosed, isTrue);
    expect(alice.conflicts.isClosed, isTrue);
  });

  test('taps in quick succession are applied one after the other', () async {
    await Future.wait([
      sessions.signIn('bob'),
      sessions.signIn('bob'),
      sessions.signIn('carol'),
    ]);
    expect(opened, ['docs_example_b_bob', 'docs_example_b_carol']);
    expect(sessions.value.userId, 'carol');
  });

  test("signing out keeps the user's data; the next start signs nobody "
      'in', () async {
    await sessions.signIn('alice');
    await sessions.signOut();

    expect(sessions.value.signedIn, isFalse);
    expect(backend.requests.map((r) => r.url.path), [
      '/auth/login',
      '/auth/logout',
    ]);
    expect(await settings.lastUser(), isNull);
    expect(await settings.knownUsers(), ['alice']);
    expect(deleted, isEmpty);
  });

  test('forgetting the signed-in user signs them out and deletes their '
      'database here', () async {
    await sessions.signIn('alice');
    await sessions.forget('alice');

    expect(sessions.value.signedIn, isFalse);
    expect(deleted, ['docs_example_b_alice']);
    expect(sessions.value.knownUsers, isEmpty);
  });

  test('the next start signs in whoever was signed in', () async {
    await sessions.signIn('carol');
    stopWatching?.call();
    await sessions.close();

    sessions = build();
    await sessions.restore();

    expect(sessions.value.userId, 'carol');
    expect(opened, ['docs_example_b_carol', 'docs_example_b_carol']);
  });

  test(
    'a sign-in the server cannot answer still opens the local data',
    () async {
      backend.reachable = false;
      await sessions.signIn('alice');
      expect(sessions.value.userId, 'alice');
      expect(opened, ['docs_example_b_alice']);
    },
  );

  // Round H, cases L4 and L5: the app's sessions — not a test's, which say
  // so themselves — catch up when the app is back on screen and when the
  // network is back.
  test("the platform's sessions follow the app's lifecycle and the "
      "device's network, through the plugin", () {
    final environment = DeviceSessions.platformEnvironment(device);
    addTearDown(environment.auth.close);

    expect(environment.followLifecycle, isTrue);
    expect(environment.connectivity, same(Connectivity()));
  });

  // The socket.io round, case L6: the readings' wakes over socket.io.
  test("the platform's sessions follow the backend's socket.io feed for the "
      'readings, beside /ws', () {
    final environment = DeviceSessions.platformEnvironment(device);
    addTearDown(environment.auth.close);

    expect(environment.liveUpdates, isTrue);
    expect(environment.socketIoUpdates, isTrue);
  });
}
