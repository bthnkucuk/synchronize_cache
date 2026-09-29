import 'dart:io';

import 'package:docs_example/core/device.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/database/durable_commits.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/session/failures/session_failure.dart';
import 'package:drift/drift.dart'
    show
        ApplyInterceptor,
        GeneratedDatabase,
        Migrator,
        QueryExecutor,
        QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/browser_storage_model.dart';
import '../helpers/fake_backend.dart';

/// QA round 5's N36: a device first opened as a second window (the demo's
/// "New device", a `?devices=` link) and not signed in there before the
/// page was reloaded kept a database that never opened again —
/// `SqliteException(1): … index idx_logs_time already exists` — its search
/// engine, docs index, log and "who signed in" dead, and a sign-in there
/// refused after the server accepted it.
///
/// In a browser (drift's IndexedDB storage, [IndexedDbModel]) the schema's
/// `CREATE`s are flushed one by one, the schema version is not: a window
/// only reads its device's database (who signed in last), so nothing
/// flushed it, and the reload found every table and no version. drift ran
/// `onCreate` again, and `createAll()` failed on the one statement of the
/// device's schema that was not `IF NOT EXISTS` — on every open after.
void main() {
  late Directory files;
  setUp(() => files = Directory.systemTemp.createTempSync('n36'));
  tearDown(() => files.deleteSync(recursive: true));

  /// The device's database as a browser opens it: the app's web connection
  /// (`openDatabaseConnection`: [DurableCommits]) on IndexedDB.
  DeviceDatabase inBrowser(IndexedDbModel idb) =>
      DeviceDatabase(idb.open().interceptWith(DurableCommits()));

  test('a window reads who signed in and the page reloads: IndexedDB holds '
      'the schema and its version', () async {
    final idb = IndexedDbModel(files);
    final window = inBrowser(idb);
    expect(await DeviceSettings(window).lastUser(), isNull);

    await idb.reload();
    expect(
      await idb.persistedSchema(),
      containsAll(['app_settings', 'docs', 'logs', 'idx_logs_time']),
    );
    expect(
      idb.persistedVersion,
      2,
      reason: 'flushed right after the open, before anything is written',
    );
  });

  test("QA's steps with the app's session: a window, a reload before "
      'anybody signs in there, the device on its own — restored, and a '
      'sign-in works', () async {
    const device = Device('E');
    final backend = FakeBackend();
    final backendUrl = Uri.parse('http://backend.test');
    SessionCubit sessionOf(DeviceDatabase deviceDb) {
      final environment = SessionEnvironment(
        backendUrl: backendUrl,
        device: device,
        auth: AuthClient(backendUrl: backendUrl, client: backend.client),
        openDatabase: (_) => AppDatabase(NativeDatabase.memory()),
        client: backend.client,
        liveUpdates: false,
      );
      return SessionCubit(
        device: device,
        settings: DeviceSettings(deviceDb),
        openSession: (userId) => Session.open(environment, userId: userId),
        releaseScreens: () async {},
      );
    }

    final idb = IndexedDbModel(files);
    // `?devices=E`: the window's session reads who was signed in there.
    final window = sessionOf(inBrowser(idb));
    await window.restore();
    expect(window.value.message, isNull);
    expect(window.value.signedIn, isFalse);

    // The page is reloaded before anybody signs in on E.
    await idb.reload();
    await window.close();

    // `/app/sign-in?device=E`: E is the page's own device now.
    final deviceDb = inBrowser(idb);
    addTearDown(deviceDb.close);
    final alone = sessionOf(deviceDb);
    addTearDown(alone.close);
    await alone.restore();
    expect(
      alone.value.message,
      isNull,
      reason: 'QA: “Who was signed in could not be read”',
    );
    await alone.signIn('qa-a');
    expect(
      alone.value.message,
      isNull,
      reason: 'QA: “qa-a could not be signed in”',
    );
    expect(alone.value.session?.userId, 'qa-a');
    expect(await DeviceSettings(deviceDb).lastUser(), 'qa-a');
  });

  test('a database the old build left broken — every table, no version — '
      'opens again, and what is written in it stays', () async {
    final idb = IndexedDbModel(files);
    // The old build's window: no flush after the open.
    final old = DeviceDatabase(idb.open());
    expect(await DeviceSettings(old).lastUser(), isNull);
    await idb.reload();
    expect(idb.persistedVersion, 0);
    expect(await idb.persistedSchema(), contains('idx_logs_time'));

    final healed = inBrowser(idb);
    final settings = DeviceSettings(healed);
    expect(await settings.lastUser(), isNull);
    await settings.rememberSignIn('qa-a');
    await healed
        .into(healed.logs)
        .insert(
          LogsCompanion.insert(
            id: 'line-1',
            time: DateTime.utc(2026, 9, 30),
            level: 'info',
            type: 'session',
            message: 'qa-a signed in',
            scope: 'info/session',
          ),
        );
    expect(idb.persistedVersion, 2);

    await idb.reload();
    final after = inBrowser(idb);
    addTearDown(after.close);
    expect(await DeviceSettings(after).lastUser(), 'qa-a');
    expect(await after.select(after.logs).get(), hasLength(1));
  });

  test('a sign-in the device cannot remember closes the session it opened '
      '(QA: “qa-a has docs_example_b_qa-a open”, then “could not be signed '
      'in” — and the session stayed open, unseen)', () async {
    const device = Device('B');
    final backend = FakeBackend();
    final backendUrl = Uri.parse('http://backend.test');
    final opened = <AppDatabase>[];
    final environment = SessionEnvironment(
      backendUrl: backendUrl,
      device: device,
      auth: AuthClient(backendUrl: backendUrl, client: backend.client),
      openDatabase: (_) {
        final db = AppDatabase(NativeDatabase.memory());
        opened.add(db);
        return db;
      },
      client: backend.client,
      liveUpdates: false,
    );
    // The device's database takes no write: N36's before this round.
    final deviceDb = DeviceDatabase(
      NativeDatabase.memory().interceptWith(_RefuseWrites()),
    );
    addTearDown(deviceDb.close);
    final sessions = SessionCubit(
      device: device,
      settings: DeviceSettings(deviceDb),
      openSession: (userId) => Session.open(environment, userId: userId),
      releaseScreens: () async {},
    );
    addTearDown(sessions.close);

    await sessions.signIn('qa-a');
    expect(sessions.value.message, isA<SignInFailure>());
    expect(sessions.value.session, isNull);
    expect(opened, hasLength(1));
    await expectLater(
      opened.single.customSelect('SELECT 1').get(),
      throwsStateError,
      reason: 'the database of the session nobody holds is closed',
    );
  });

  test("every statement of both schemas runs twice: a creation that meets a "
      'schema already there completes it', () async {
    for (final db in <GeneratedDatabase>[
      DeviceDatabase(NativeDatabase.memory()),
      AppDatabase(NativeDatabase.memory()),
    ]) {
      addTearDown(db.close);
      // Opened: `onCreate` made the schema once.
      await db.customSelect('SELECT 1').get();
      await expectLater(
        Migrator(db).createAll(),
        completes,
        reason: '${db.runtimeType}: created again over itself',
      );
    }
  });
}

/// A device database that refuses every write, as N36's did.
final class _RefuseWrites extends QueryInterceptor {
  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => Future.error(StateError('index idx_logs_time already exists'));
}
