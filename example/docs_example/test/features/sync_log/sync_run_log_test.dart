import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_repository.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/sync_log/cubit/sync_run_log.dart';
import 'package:docs_example/features/sync_log/data/sync_run_store.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/sync_harness.dart';

/// The sync log records runs, not lines: every run of the sync — what
/// started it, what it sent and received — with every record it touched,
/// which device each piece came from, and how each conflict's strategy
/// settled it, field by field. Recorded from the engine's events and from
/// the sync's traffic against the fake backend, the way a session records
/// it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeBackend backend;
  late String authorization;
  late TestSync harness;
  late TodoRepository todos;
  late NoteRepository notes;
  late CaseRepository cases;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    backend = FakeBackend();
    authorization = await signIn(backend, 'alice');
    harness = TestSync(db, backend, authorization: authorization, device: 'A');
    todos = TodoRepository(
      db,
      todoSyncTable(db),
      userId: 'alice',
      deviceId: 'A',
    );
    notes = NoteRepository(
      db,
      noteSyncTable(db),
      userId: 'alice',
      deviceId: 'A',
    );
    cases = CaseRepository(db, userId: 'alice', deviceId: 'A');
  });

  tearDown(() async {
    await harness.close();
    await db.close();
  });

  SyncRunLog runs() => harness.runs!;

  /// The events and the traffic of what just ran, told.
  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    runs().flush();
  }

  Future<SyncRun> latest() async {
    await settle();
    return runs().value.runs.first;
  }

  /// Another device of Alice's — the Lab's — changes [fields] of a record.
  Future<Map<String, Object?>> elsewhere(
    String kind,
    String id,
    Map<String, Object?> fields,
  ) async {
    final response = await backend.client.post(
      backendUrl.replace(path: '/simulate/edit'),
      headers: {'Authorization': authorization, 'X-Device-Id': 'LAB'},
      body: jsonEncode({'kind': kind, 'id': id, 'fields': fields}),
    );
    return (jsonDecode(response.body) as Map).cast<String, Object?>();
  }

  /// The first sync of a database is a full resync: done, so a test's own
  /// run is an ordinary one.
  Future<void> firstSync() async {
    await harness.sync.sync();
    await settle();
  }

  test('the first sync is one run of every kind — a scheduled full resync — '
      'and says what it sent, from this device', () async {
    await todos.create(title: 'Buy milk');

    await harness.sync.sync();
    final run = await latest();

    expect(runs().value.runs, hasLength(1));
    expect(runTitle(run), 'Sync · full resync');
    expect(run.fullResync, FullResyncReason.scheduled);
    expect(run.kinds, harness.sync.kinds);
    expect(run.running, isFalse);
    final sent = run.operations.singleWhere(
      (op) => op.direction == SyncOpDirection.push,
    );
    expect(sent.title, 'Buy milk');
    expect(sent.outcome, SyncOpOutcome.sent);
    expect(storyOf(sent, run).headline, 'Created on the server');
    expect(run.counts.sent, 1);
    // Every request of the sync says which device it comes from, and the
    // server keeps it on the record.
    expect(
      backend.requests
          .where((request) => request.url.path.startsWith('/todos'))
          .map((request) => request.headers['X-Device-Id']),
      everyElement('A'),
    );
    expect(backend.records.values.single['device_id'], 'A');
  });

  test('a Sync is one run: the engine runs every kind on its own, started '
      'together — the log groups them', () async {
    await firstSync();
    await todos.create(title: 'Buy milk');

    await harness.sync.sync();
    final run = await latest();

    expect(runs().value.runs, hasLength(2));
    expect(runTitle(run), 'Sync');
    expect(run.kinds, harness.sync.kinds);
    expect(run.push && run.pull, isTrue);
    expect(run.fullResync, isNull);
    // What it sent comes back with the pull: the server's version of it —
    // this device's own change, no news (QA round 4, N29).
    expect(
      runCounts(run),
      '1 sent · 0 received · 1 own change back · 0 conflicts · no errors',
    );
    expect(run.counts.received, 1);
    expect(run.counts.echoes, 1);
    final back = run.operations.singleWhere(
      (op) => op.direction == SyncOpDirection.pull,
    );
    expect(storyOf(back, run).headline, 'Already as the server has it');
    expect(
      storyOf(back, run).sentences.first,
      startsWith("This is this device's own change coming back"),
    );
  });

  test('a row another device changed arrives with its device and the fields '
      'that changed', () async {
    final todo = await todos.create(title: 'Buy milk');
    await firstSync();
    backend.write('todos', {
      ...backend.records['todos/${todo.id}']!,
      'title': 'Buy oat milk',
      'priority': 1,
      'device_id': 'B',
    }, userId: 'alice');

    await harness.sync.getChanges();
    final run = await latest();

    expect(runTitle(run), 'Get changes');
    final pulled = run.operations.single;
    expect(pulled.direction, SyncOpDirection.pull);
    expect(pulled.fromDevice, 'B');
    final story = storyOf(pulled, run);
    expect(story.headline, 'Changed by device B');
    expect(story.verdict, 'Changed');
    expect(
      [for (final field in story.fields) field.name],
      ['title', 'priority'],
    );
    expect(story.fields.first.here, '“Buy milk”');
    expect(story.fields.first.server, '“Buy oat milk”');
    expect(story.fields.first.why, 'changed by device B');
  });

  test('a tombstone says who deleted the row', () async {
    final todo = await todos.create(title: 'Doomed');
    await firstSync();
    await backend.client.delete(
      backendUrl.replace(path: '/todos/${todo.id}'),
      headers: {
        'Authorization': authorization,
        'X-Force-Delete': 'true',
        'X-Device-Id': 'LAB',
      },
    );

    await harness.sync.getChanges();
    final run = await latest();

    final pulled = run.operations.single;
    expect(pulled.tombstone, isTrue);
    final story = storyOf(pulled, run);
    expect(story.headline, "Deleted by the Lab's other device");
    expect(story.verdict, 'Deleted');
    expect(run.counts.deletions, 1);
  });

  test(
    'case P6: a row with a change queued here keeps it — the pull does not '
    "store the other device's version over it, and the story says so",
    () async {
      final todo = await todos.create(title: 'Buy milk');
      await firstSync();
      await todos.update(todo, title: 'Buy bread'); // queued, not sent
      backend.write('todos', {
        ...backend.records['todos/${todo.id}']!,
        'title': 'Buy oat milk',
        'device_id': 'B',
      }, userId: 'alice');

      await harness.sync.getChanges();
      final run = await latest();

      final pulled = run.operations.singleWhere(
        (op) => op.direction == SyncOpDirection.pull,
      );
      expect(pulled.queuedHere, isTrue);
      final story = storyOf(pulled, run);
      expect(
        story.headline,
        'Changed by device B — not stored over a change here',
      );
      expect(story.verdict, 'Waiting');
      expect(
        story.sentences.last,
        startsWith(
          'This device still had a change of it queued, so the pull did not '
          "store device B's version over it",
        ),
      );
      final title = story.fields.single;
      expect(title.name, 'title');
      expect(title.here, '“Buy bread”');
      expect(title.server, '“Buy oat milk”');
      expect(title.result, '“Buy bread”');
      expect(title.winner, FieldWinner.yours);
      // What the story says is what the database holds.
      expect((await todos.getById(todo.id))!.title, 'Buy bread');
    },
  );

  test('case P6, a delete: the tombstone of a row with a change queued here '
      'is not stored over it either, and the story says so', () async {
    final todo = await todos.create(title: 'Buy milk');
    await firstSync();
    await todos.update(todo, title: 'Buy bread'); // queued, not sent
    await backend.client.delete(
      backendUrl.replace(path: '/todos/${todo.id}'),
      headers: {
        'Authorization': authorization,
        'X-Force-Delete': 'true',
        'X-Device-Id': 'LAB',
      },
    );

    await harness.sync.getChanges();
    final run = await latest();

    final pulled = run.operations.singleWhere(
      (op) => op.direction == SyncOpDirection.pull,
    );
    expect(pulled.tombstone, isTrue);
    expect(pulled.queuedHere, isTrue);
    final story = storyOf(pulled, run);
    expect(
      story.headline,
      "Deleted by the Lab's other device — not stored over a change here",
    );
    expect(story.verdict, 'Waiting');
    final deleted = story.fields.single;
    expect([deleted.here, deleted.server, deleted.result], ['no', 'yes', 'no']);
    final row = (await todos.getById(todo.id))!;
    expect(row.deletedAt, isNull);
    expect(row.title, 'Buy bread');
  });

  test(
    'a pulled row this device cannot store is skipped as that — not as '
    'one it cannot read — and counts as an error of the run (core 0.3)',
    () async {
      final stored = await todos.create(title: 'Buy milk');
      final read = await todos.create(title: 'Buy bread');
      await firstSync();
      backend
        ..write('todos', {
          ...backend.records['todos/${stored.id}']!,
          'title': 'x' * 300, // the column holds 255
          'device_id': 'B',
        }, userId: 'alice')
        ..write('todos', {
          ...backend.records['todos/${read.id}']!,
          'title': null, // the app's model needs one
          'device_id': 'B',
        }, userId: 'alice');

      await harness.sync.getChanges();
      final run = await latest();

      SyncRunOperation skipped(String id) =>
          run.operations.singleWhere((op) => op.entityId == id);
      expect(skipped(stored.id).outcome, SyncOpOutcome.skipped);
      expect(skipped(read.id).outcome, SyncOpOutcome.skipped);
      final refused = storyOf(skipped(stored.id), run);
      expect(refused.headline, 'Skipped: this device could not store it');
      expect(
        refused.sentences.first,
        startsWith("The server sent a todo this device's database refused"),
      );
      final unreadable = storyOf(skipped(read.id), run);
      expect(unreadable.headline, 'Skipped: this app cannot read it');
      expect(run.counts.skipped, 2);
      expect(run.counts.errors, 2, reason: 'SyncStats.errors counts them');
      // Both rows here are as they were.
      expect((await todos.getById(stored.id))!.title, 'Buy milk');
      expect((await todos.getById(read.id))!.title, 'Buy bread');
    },
  );

  group('a conflict tells its strategy and who won each field', () {
    test('serverWins (tags): the server keeps its version, every field — '
        'the rename here is dropped', () async {
      final tag = await cases.addTag('work');
      await firstSync();
      await elsewhere('tags', tag.id, {'name': 'team'});
      await cases.renameTag(tag, 'office');

      await harness.sync.sendNow();
      final run = await latest();

      final op = run.operations.single;
      expect(op.strategy, ConflictStrategy.serverWins);
      expect(op.resolution, 'server');
      expect(op.fromDevice, 'LAB');
      final story = storyOf(op, run);
      expect(
        story.headline,
        "Conflict — the Lab's other device's version kept",
      );
      final name = story.fields.singleWhere((field) => field.name == 'name');
      expect(name.winner, FieldWinner.theirs);
      expect(name.here, '“office”');
      expect(name.server, '“team”');
      expect(
        name.why,
        "you changed it here, but serverWins keeps the server's",
      );
      expect((await db.select(db.tags).getSingle()).name, 'team');
    });

    test(
      'clientWins (preferences): this device\'s version is forced onto '
      'the server, and the other device\'s changes are overwritten',
      () async {
        await cases.ensurePreferences();
        await firstSync();
        await elsewhere('preferences', Preference.idFor('alice', 'A'), {
          'theme': 'dark',
          'notifications': false,
        });
        await cases.setPreferences(compact: true);

        await harness.sync.sendNow();
        final run = await latest();

        final op = run.operations.single;
        expect(op.strategy, ConflictStrategy.clientWins);
        expect(op.resolution, 'client');
        expect(op.forced, isTrue);
        expect(op.forceKey, contains(':force:'));
        final story = storyOf(op, run);
        expect(
          story.sentences,
          contains(
            "The Lab's other device's change to theme and notifications is "
            'overwritten — the price of this strategy.',
          ),
        );
        final byName = {for (final field in story.fields) field.name: field};
        expect(byName['compact']!.winner, FieldWinner.yours);
        expect(
          byName['compact']!.why,
          'you changed it here — clientWins keeps it',
        );
        expect(byName['theme']!.winner, FieldWinner.yours);
        expect(
          byName['theme']!.why,
          "not changed here, but clientWins takes this device's whole version: "
          "the Lab's other device's value is overwritten",
        );
        final stored =
            backend.records['preferences/${Preference.idFor('alice', 'A')}']!;
        expect(stored['theme'], 'system');
        expect(stored['compact'], isTrue);
        expect(stored['device_id'], 'A');
      },
    );

    Future<SyncRun> lastWriteWins({
      required Duration offByAgainstServer,
    }) async {
      await cases.ensureProgress();
      await firstSync();
      final other = await elsewhere('progress', cases.bookId, {'page': 50});
      final serverTime = DateTime.parse(other['updated_at']! as String);
      // This device's clock, set against the server's time of its version.
      cases.clockSkew =
          serverTime.difference(DateTime.now().toUtc()) + offByAgainstServer;
      await cases.setPage(60);
      await harness.sync.sendNow();
      return latest();
    }

    test('lastWriteWins (progress): an edit dated before the server\'s '
        'version loses, whole — the clock decides', () async {
      final run = await lastWriteWins(
        offByAgainstServer: const Duration(hours: -2),
      );

      final op = run.operations.single;
      expect(op.strategy, ConflictStrategy.lastWriteWins);
      expect(op.resolution, 'server');
      expect(op.localTime!.isBefore(op.serverTime!), isTrue);
      final story = storyOf(op, run);
      expect(
        story.sentences.join(' '),
        contains("The server's is later, so its version wins, whole"),
      );
      expect(
        story.fields.singleWhere((field) => field.name == 'page').winner,
        FieldWinner.theirs,
      );
      expect(backend.records['progress/${cases.bookId}']!['page'], 50);
    });

    test('lastWriteWins (progress): an edit dated after it wins, whole, and '
        'is written onto the server based on the version it met', () async {
      final run = await lastWriteWins(
        offByAgainstServer: const Duration(hours: 2),
      );

      final op = run.operations.single;
      expect(op.resolution, 'client');
      expect(op.forced, isFalse);
      expect(op.resolveKey, contains(':resolve:'));
      expect(
        storyOf(op, run).sentences.join(' '),
        contains(
          "This device's is later, so its version wins, whole: written onto "
          'the server, based on the version it was decided against',
        ),
      );
      expect(backend.records['progress/${cases.bookId}']!['page'], 60);
    });

    test('merge (counters): the merge function keeps every device\'s count, '
        'and the result is written onto the server', () async {
      await cases.ensureCounter();
      await firstSync();
      await elsewhere('counters', cases.tallyId, {
        'counts': {'A': 0, 'LAB': 2},
      });
      await cases.increment();

      await harness.sync.sendNow();
      final run = await latest();

      final op = run.operations.single;
      expect(op.strategy, ConflictStrategy.merge);
      expect(op.resolution, 'merged');
      expect(op.resolveKey, contains(':resolve:'));
      expect(backend.records['counters/${cases.tallyId}']!['counts'], {
        'A': 1,
        'LAB': 2,
      });
      final counts = storyOf(
        op,
        run,
      ).fields.singleWhere((field) => field.name == 'counts');
      expect(counts.winner, FieldWinner.merged);
      expect(counts.here, 'A 1');
      expect(counts.server, 'A 0 · LAB 2');
      expect(counts.result, 'A 1 · LAB 2');
      expect((await db.select(db.counters).getSingle()).total, 3);
    });

    test('manual (todos): the dialog\'s answer — this device\'s version, '
        'written on the version the dialog showed — and every field it '
        'took', () async {
      final todo = await todos.create(title: 'Buy milk');
      await firstSync();
      await backend.client.post(
        backendUrl.replace(path: '/simulate/prioritize'),
        headers: {'Authorization': authorization, 'X-Device-Id': 'LAB'},
        body: jsonEncode({'id': todo.id, 'priority': 1}),
      );
      await todos.update((await todos.getById(todo.id))!, title: 'Oat milk');

      final pushing = harness.sync.sendNow();
      await until(() => harness.conflicts.value.current != null);
      await settle();
      final waiting = runs().value.runs.first;
      expect(waiting.running, isTrue);
      expect(
        storyOf(waiting.operations.single, waiting).headline,
        'Conflict — waiting for a decision',
      );
      harness.conflicts.resolveWithLocal();
      await pushing;
      final run = await latest();

      final op = run.operations.single;
      expect(op.strategy, ConflictStrategy.manual);
      expect(op.resolution, 'client');
      final story = storyOf(op, run);
      expect(
        story.sentences.last,
        startsWith(
          "You kept this device's version: it was written onto the server, "
          'based on the version it was decided against (key ',
        ),
      );
      final byName = {for (final field in story.fields) field.name: field};
      expect(byName['title']!.winner, FieldWinner.yours);
      expect(byName['priority']!.winner, FieldWinner.yours);
      expect(byName['priority']!.why, startsWith('not changed here, but'));
    });

    // QA round 3's N22: two windows made the same edit, and the conflict
    // was told as one — "the other device's version kept" — though nothing
    // differed. The engine settles it by itself now and says so
    // (`ConflictResolvedEvent.alreadyOnServer`, package round C).
    test('the same edit made on both sides settles itself, and is told as '
        'already on the server: nothing was sent, nobody was asked', () async {
      final todo = await todos.create(title: 'Buy milk');
      await firstSync();
      await backend.client.post(
        backendUrl.replace(path: '/simulate/prioritize'),
        headers: {'Authorization': authorization, 'X-Device-Id': 'LAB'},
        body: jsonEncode({'id': todo.id, 'priority': 1}),
      );
      await todos.update((await todos.getById(todo.id))!, priority: 1);

      await harness.sync.sendNow();
      final run = await latest();

      expect(harness.conflicts.value.current, isNull, reason: 'no question');
      final op = run.operations.single;
      expect(op.alreadyOnServer, isTrue);
      expect(op.forced, isFalse);
      final story = storyOf(op, run);
      expect(story.headline, 'Already on the server');
      expect(story.verdict, 'Same');
      expect(
        story.sentences.join(' '),
        contains('The server already had this change; nothing was sent'),
      );
      expect(story.sentences.join(' '), isNot(contains('version kept')));
      final priority = story.fields.singleWhere(
        (field) => field.name == 'priority',
      );
      expect(priority.winner, FieldWinner.same);
      expect(run.counts.sent, 0);

      // Kept in the log as it was told.
      final again = SyncRunLog(device: 'A', store: SyncRunStore(db));
      addTearDown(again.close);
      await again.load();
      expect(again.value.runs.first.operations.single.alreadyOnServer, isTrue);
    });

    test('the notes merge by themselves: the title from here, the body from '
        'the other device', () async {
      final note = await notes.create(title: 'Groceries', body: 'Milk');
      await firstSync();
      await backend.client.post(
        backendUrl.replace(path: '/simulate/edit_note'),
        headers: {'Authorization': authorization, 'X-Device-Id': 'LAB'},
        body: jsonEncode({'id': note.id, 'body': 'Milk, eggs'}),
      );
      await notes.update((await notes.getById(note.id))!, title: 'Shopping');

      await harness.sync.sendNow();
      final run = await latest();

      final op = run.operations.single;
      expect(op.resolution, 'merged');
      expect(op.mergedLocal, contains('title'));
      expect(op.mergedServer, contains('body'));
      final byName = {
        for (final field in storyOf(op, run).fields) field.name: field,
      };
      expect(byName['title']!.winner, FieldWinner.yours);
      expect(byName['body']!.winner, FieldWinner.theirs);
      expect(
        byName['body']!.why,
        "changed by the Lab's other device, not here — the server's value",
      );
      // QA 2026-09-28 F16: written onto the server, so sent.
      expect(op.forced, isFalse);
      expect(op.resolveKey, contains(':resolve:'));
      expect(run.counts.sent, 1);
      expect(runCounts(run), startsWith('1 sent'));
      // QA round 3's N16: and so say the panel's "Last:", the toast and the
      // log's line of the same run — they said "0 sent".
      final last = harness.sync.value.lastSync!;
      expect(last.headline, startsWith('Send now — 1 sent,'));
      expect(harness.lines, contains(startsWith('Send now — 1 sent,')));
    });
  });

  test('a change the server keeps refusing counts its attempts, and the last '
      'one says it is stuck', () async {
    final todo = await todos.create(title: 'Poisoned');
    await firstSync();
    await backend.client.post(
      backendUrl.replace(path: '/simulate/fail_writes'),
      headers: {'Authorization': authorization},
      body: jsonEncode({'status': 422, 'requests': 100, 'id': todo.id}),
    );
    await todos.update((await todos.getById(todo.id))!, title: 'Poisoned (2)');

    for (var i = 0; i < 5; i++) {
      await harness.sync.sendNow();
    }
    final run = await latest();

    final op = run.operations.single;
    expect(op.outcome, SyncOpOutcome.stuck);
    expect(op.attempt, 5);
    final story = storyOf(op, run);
    expect(story.headline, 'Stuck: out of attempts');
    expect(
      story.sentences.last,
      startsWith('That was attempt 5 of 5 — its last'),
    );
    final before = storyOf(runs().value.runs[1].operations.single, run);
    expect(before.verdict, 'Failed');
  });

  // QA 2026-09-28 F8: the pull a session starts with was "Get changes —
  // You asked for it"; the sync panel called it "Pull at start".
  test('the pull at start is a run of its own name, and says why it '
      'ran', () async {
    await harness.close();
    harness = TestSync(
      db,
      backend,
      authorization: authorization,
      device: 'A',
      settings: true,
    );
    await SyncSettings(db).setLiveUpdates(value: false);
    await harness.sync.start();
    await until(() => harness.sync.value.lastSync?.what == 'Pull at start');
    final run = await latest();

    expect(run.what, 'Pull at start');
    expect(runTitle(run), startsWith('Pull at start'));
    expect(
      runCause(run),
      startsWith('The app started, and live updates are off: it pulled once'),
    );

    await harness.sync.getChanges();
    final asked = await latest();
    expect(runTitle(asked), 'Get changes');
    expect(runCause(asked), startsWith('You asked for it'));
  });

  // QA 2026-09-28 F19: the debounced push after a change found the queue
  // taken by Send now, and still said "Sent after a change — it sent what
  // was queued".
  test('a push of the engine\'s own that finds nothing queued is no run of '
      'the log', () async {
    await firstSync();
    final before = runs().value.runs.length;
    await harness.sync.setPushOnChange(enabled: true);
    await todos.create(title: 'Sent by the button');
    // The button takes the queue before the push after the change fires.
    await harness.sync.sendNow();
    await Future<void>.delayed(
      harness.sync.pushDebounce + const Duration(milliseconds: 300),
    );
    await settle();

    final added = runs().value.runs.take(runs().value.runs.length - before);
    expect([for (final run in added) runTitle(run)], ['Send now']);
    expect(
      runs().value.runs.where((run) => runTitle(run) == 'Sent after a change'),
      isEmpty,
    );
  });

  // QA 2026-09-28 F9: a full resync told an old delete of this device as
  // news, and a new device counted tombstones of rows it never had.
  test('a tombstone of a row deleted here already, or never here, is no '
      'news: told so, and not counted as a deletion', () async {
    final todo = await todos.create(title: 'Gone already');
    await firstSync();
    await todos.delete((await todos.getById(todo.id))!);
    await harness.sync.sendNow();
    backend.write('todos', {
      'id': 'never-here',
      'title': 'Never here',
      'deleted_at': '2026-09-28T10:00:00.000Z',
      'device_id': 'LAB',
    }, userId: 'alice');

    await harness.sync.fullResync();
    final run = await latest();

    expect(run.counts.deletions, 0);
    expect(run.counts.alreadyGone, 2);
    expect(runCounts(run), contains('2 deleted before they reached'));
    final stories = {
      for (final op in run.operations.where((op) => op.tombstone))
        op.entityId: storyOf(op, run),
    };
    expect(stories[todo.id]!.headline, 'Already deleted here');
    expect(
      stories['never-here']!.headline,
      'Deleted before it reached this device',
    );
    expect(
      stories.values.expand((story) => story.sentences),
      isNot(contains(contains('disappears from this device too'))),
    );
  });

  test('connecting catches up in a run of its own — "Live updates '
      'connected", which may bring nothing — and a change announced on /ws '
      'is a live update', () async {
    await harness.close();
    final sockets = <FakeFeedChannel>[];
    harness = TestSync(
      db,
      backend,
      authorization: authorization,
      device: 'A',
      connectLiveFeed: (_) {
        final socket = FakeFeedChannel();
        sockets.add(socket);
        return socket;
      },
    );
    // Not the first sync of the database, which would be a full resync.
    await harness.sync.sync();
    await harness.sync.start();
    sockets.single.emit(jsonEncode({'type': 'hello', 'clients': 2}));
    await until(
      () => harness.sync.value.lastSync?.what == 'Live updates connected',
    );
    final connected = await latest();
    expect(connected.trigger, SyncTrigger.wake);
    expect(runTitle(connected), 'Live updates connected');
    expect(runCause(connected), startsWith('Live updates connected: what may'));

    final todo = await todos.create(title: 'Elsewhere');
    await harness.sync.sendNow();
    await elsewhere('todos', todo.id, {'title': 'Changed elsewhere'});
    sockets.single.emit(
      jsonEncode({
        'type': 'changed',
        'kind': 'todos',
        'userId': 'alice',
        'id': todo.id,
        'at': backend.records['todos/${todo.id}']!['updated_at'],
      }),
    );
    await until(() => harness.sync.value.lastSync?.what == 'Live update');
    final run = await latest();
    expect(runTitle(run), 'Live update');
    expect(runCause(run), startsWith('The server said something changed'));
  });

  test('a live update is its own run, named after the wake that started '
      'it', () async {
    await harness.close();
    final sockets = <FakeFeedChannel>[];
    harness = TestSync(
      db,
      backend,
      authorization: authorization,
      device: 'A',
      connectLiveFeed: (_) {
        final socket = FakeFeedChannel();
        sockets.add(socket);
        return socket;
      },
    );
    // Not the first sync of the database, which would be a full resync.
    await harness.sync.sync();
    await harness.sync.start();
    sockets.single.emit(jsonEncode({'type': 'hello', 'clients': 2}));
    await until(
      () => harness.sync.value.lastSync?.what == 'Live updates connected',
    );
    final todo = await todos.create(title: 'Woken');
    await harness.sync.sendNow();
    await elsewhere('todos', todo.id, {'title': 'Woken elsewhere'});
    sockets.single.emit(
      jsonEncode({'type': 'changed', 'kind': 'todos', 'id': todo.id}),
    );
    await until(() => harness.sync.value.lastSync?.what == 'Live update');
    await settle();

    final run = runs().value.runs.first;
    expect(run.trigger, SyncTrigger.wake);
    expect(runTitle(run), 'Live update');
    expect(runCause(run), startsWith('The server said something changed'));
  });

  test('the runs outlive the session: kept in the database, read back by the '
      'next one — and Clear forgets them there too', () async {
    await todos.create(title: 'Kept');
    await harness.sync.sync();
    final run = await latest();
    await harness.close();

    final again = SyncRunLog(device: 'A', store: SyncRunStore(db));
    addTearDown(again.close);
    await again.load();
    expect(again.value.loaded, isTrue);
    expect(again.value.runs, [run]);

    await again.clear();
    expect(again.value.runs, isEmpty);
    expect(await db.select(db.syncLogRuns).get(), isEmpty);
    // A harness closed twice closes once.
    harness = TestSync(db, backend, authorization: authorization);
  });
}
