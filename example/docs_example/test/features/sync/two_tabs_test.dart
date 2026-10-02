import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/fake_leadership.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// Two tabs of one device share its databases (lab experiment 18): the tab
/// that leads runs the sync and asks the conflicts; the other follows,
/// sends nothing itself and asks the lead tab to (QA 2026-09-28 SD-1: both
/// sent the same change, both met its conflict, both asked — two forced
/// PUTs).
void main() {
  // The feed, off here, still follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late AppDatabase db;
  late FakeLeadershipGroup tabs;
  late TestSync lead;
  late TestSync follows;
  late TodoRepository leadTodos;
  late TodoRepository followTodos;

  setUp(() async {
    backend = FakeBackend();
    db = createTestDatabase();
    tabs = FakeLeadershipGroup();
    final authorization = await signIn(backend, 'alice');
    lead = TestSync(
      db,
      backend,
      authorization: authorization,
      settings: true,
      leadership: tabs.member(),
    );
    follows = TestSync(
      db,
      backend,
      authorization: authorization,
      settings: true,
      leadership: tabs.member(),
    );
    leadTodos = TodoRepository(db, lead.sync.todoTable, userId: 'alice');
    followTodos = TodoRepository(db, follows.sync.todoTable, userId: 'alice');
    // Live updates off: the tests say when a pull runs.
    await SyncSettings(db).setLiveUpdates(value: false);
    await lead.sync.start();
    await follows.sync.start();
    await until(() => !lead.sync.value.isSyncing);
  });

  tearDown(() async {
    await follows.close();
    await lead.close();
    await db.close();
  });

  Iterable<String> puts() => [
    for (final request in backend.requests)
      if (request.method == 'PUT') request.url.path,
  ];

  test('the tab that follows says so, and sends nothing itself', () async {
    expect(lead.sync.value.follower, isFalse);
    expect(follows.sync.value.follower, isTrue);
  });

  test('a change made in the tab that follows, with "send right after every '
      'change" on, is sent once — by the lead tab, asked to', () async {
    await lead.sync.setPushOnChange(enabled: true);
    await follows.sync.setPushOnChange(enabled: true);
    backend.requests.clear();

    final todo = await followTodos.create(title: 'Made in tab 2');
    await until(() => puts().isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 600));

    expect(puts(), ['/todos/${todo.id}']);
    expect(lead.sync.value.lastSync?.what, 'Sent for another tab');
  });

  test('a conflict is asked in the lead tab only: one question, one PUT of '
      'its answer', () async {
    final todo = await leadTodos.create(title: 'Contested');
    await lead.sync.sync();
    backend.write('todos', {
      ...backend.records['todos/${todo.id}']!,
      'title': 'Changed elsewhere',
      'device_id': 'B',
    }, userId: 'alice');
    await followTodos.update(
      (await followTodos.getById(todo.id))!,
      title: 'Changed in tab 2',
    );
    backend.requests.clear();

    // Send now, pressed in the tab that follows: it asks the lead tab.
    await follows.sync.sendNow();
    await until(() => lead.conflicts.hasConflicts);
    expect(follows.conflicts.hasConflicts, isFalse);

    lead.conflicts.resolveWithLocal();
    await until(
      () => !lead.sync.value.isSyncing && !lead.conflicts.hasConflicts,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));

    // The answer is written based on the version the dialog showed, under
    // a key of its own.
    final resolutions = [
      for (final request in backend.requests)
        if (request.method == 'PUT' &&
            (request.headers['X-Idempotency-Key'] ?? '').contains(':resolve:'))
          request.url.path,
    ];
    expect(resolutions, ['/todos/${todo.id}']);
    expect(backend.records['todos/${todo.id}']!['title'], 'Changed in tab 2');
  });

  // QA round 3's N20: a follower's panel said "No sync yet on this
  // device" while the lead tab had run 250 runs of the sync.
  test('the tab that follows hears how the lead tab\'s last run went — '
      'also one it joins late', () async {
    await lead.sync.sendNow();
    await until(() => follows.sync.value.lead?.lastSync?.what == 'Send now');
    expect(
      follows.sync.value.lead!.lastSync!.headline,
      lead.sync.value.lastSync!.headline,
    );
    expect(follows.sync.value.lastSync, isNull, reason: 'it ran nothing');

    // A third tab, opened now, asks and hears it at once.
    final third = TestSync(
      db,
      backend,
      authorization: await signIn(backend, 'alice'),
      settings: true,
      leadership: tabs.member(),
    );
    addTearDown(third.close);
    await third.sync.start();
    await until(() => third.sync.value.lead?.lastSync?.what == 'Send now');
  });

  test(
    'when the lead tab goes, the other one leads: it sends by itself',
    () async {
      await followTodos.create(title: 'Waits in tab 2');
      await lead.close();
      await until(() => !follows.sync.value.follower);
      backend.requests.clear();

      await follows.sync.sendNow();
      expect(puts(), hasLength(1));
      expect(follows.sync.value.lastSync?.what, 'Send now');
    },
  );

  // QA round 3's N21: a follower's panel said "Live updates: off" with the
  // switch off, while the user's setting was on and the lead tab's feed
  // was connected.
  group('with live updates on in the lead tab', () {
    late FakeBackend backend;
    late AppDatabase db;
    late FakeLeadershipGroup tabs;
    late TestSync lead;
    late TestSync follows;
    final sockets = <FakeFeedChannel>[];

    setUp(() async {
      backend = FakeBackend();
      db = createTestDatabase();
      tabs = FakeLeadershipGroup();
      final authorization = await signIn(backend, 'alice');
      TestSync tab() => TestSync(
        db,
        backend,
        authorization: authorization,
        settings: true,
        leadership: tabs.member(),
        connectLiveFeed: (_) {
          final socket = FakeFeedChannel();
          sockets.add(socket);
          return socket;
        },
      );
      lead = tab();
      follows = tab();
      await lead.sync.start();
      await follows.sync.start();
      await until(() => sockets.isNotEmpty);
      sockets.single.emit(jsonEncode({'type': 'hello', 'clients': 1}));
      await until(
        () => lead.sync.live.value.state == LiveUpdatesState.connected,
      );
    });

    tearDown(() async {
      await follows.close();
      await lead.close();
      await db.close();
      sockets.clear();
    });

    test('the tab that follows opens no feed, and hears the lead tab\'s: on, '
        'connected', () async {
      await until(
        () =>
            follows.sync.value.lead?.live?.state == LiveUpdatesState.connected,
      );
      expect(sockets, hasLength(1), reason: 'the lead tab\'s feed only');
      expect(follows.sync.live.value.enabled, isFalse);
      expect(follows.sync.value.lead!.live!.enabled, isTrue);

      // Switched off in the tab that follows: the lead tab follows the
      // setting, and says so.
      await follows.sync.setLiveUpdates(enabled: false);
      await until(
        () =>
            lead.sync.live.value.state == LiveUpdatesState.off &&
            follows.sync.value.lead?.live?.enabled == false,
      );
    });
  });
}
