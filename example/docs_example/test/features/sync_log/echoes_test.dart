import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_repository.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:docs_example/features/tables/model/row_words.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/sync_harness.dart';

/// QA round 4's N29 (proposal CT-1) and N33 (RR-1): counts a reader can act
/// on, and no change told of a re-read that changed nothing.
///
/// N29: the feed's wake for this device's own write pulls nothing (F11),
/// so the kind's cursor stays before this device's rows, and the next pull
/// brings them back: the Cases lab's burst of five tags from the Lab's
/// other device said "8 received", three of them the set-up's own tags.
///
/// N33: every burst tag read "Changed by the Lab's other device — color:
/// yellow → (empty)" after a full resync that changed nothing: the burst
/// seeded tags without a colour, the app's model fills a missing one with
/// yellow, and the story compared the model's row with the server's raw.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeBackend backend;
  late String authorization;
  late TestSync harness;
  late CaseRepository cases;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    backend = FakeBackend();
    authorization = await signIn(backend, 'alice');
    harness = TestSync(db, backend, authorization: authorization, device: 'A');
    cases = CaseRepository(db, userId: 'alice', deviceId: 'A');
  });

  tearDown(() async {
    await harness.close();
    await db.close();
  });

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    harness.runs!.flush();
  }

  Future<SyncRun> latest() async {
    await settle();
    return harness.runs!.value.runs.first;
  }

  /// The Lab's other device writes [count] tags at once, as the Cases
  /// lab's burst does — [fields] on each.
  Future<void> seedElsewhere(int count, {Map<String, Object?>? fields}) async {
    await backend.client.post(
      backendUrl.replace(path: '/simulate/seed'),
      headers: {'Authorization': authorization, 'X-Device-Id': 'LAB'},
      body: jsonEncode({
        'kind': CaseKinds.tags,
        'count': count,
        'prefix': 'burst',
        'fields': ?fields,
      }),
    );
  }

  test('N29: a pull that brings this device\'s own changes back counts '
      'them apart — "5 received, 3 own changes back"', () async {
    await harness.sync.sync();
    await settle();
    // The Cases set-up: three tags of this device's, sent (a push alone).
    for (final name in ['home', 'work', 'errands']) {
      await cases.addTag(name);
    }
    await harness.sync.sendNow();
    // The burst: five tags of the Lab's other device.
    await seedElsewhere(5, fields: const {'color': 'yellow'});

    await harness.sync.getChanges();
    final run = await latest();

    expect(run.counts.received, 8, reason: 'every row the pull read');
    expect(run.counts.echoes, 3, reason: 'three were this device\'s own');
    expect(run.counts.news, 5);
    expect(
      runCounts(run),
      '0 sent · 5 received · 3 own changes back · 0 conflicts · no errors',
    );
    final summary = harness.sync.value.lastSync!;
    expect(
      summary.headline,
      'Get changes — 0 sent, 5 received, 3 own changes back, 0 conflicts, '
      '0 errors',
    );
    expect(summary.received, 5);
    expect(summary.echoes, 3);
    expect(harness.lines, contains(summary.headline));

    // Stored, and read back.
    final again = SyncRunCounts.fromJson(
      (jsonDecode(jsonEncode(run.counts.toJson())) as Map)
          .cast<String, Object?>(),
    );
    expect(again, run.counts);
  });

  test('N29: a pull of nothing but this device\'s own changes received '
      'nothing', () async {
    await harness.sync.sync();
    await settle();
    await cases.addTag('home');
    await harness.sync.sendNow();

    await harness.sync.getChanges();
    final run = await latest();
    expect(
      runCounts(run),
      '0 sent · 0 received · 1 own change back · 0 conflicts · no errors',
    );
    expect(
      harness.sync.value.lastSync!.headline,
      'Get changes — 0 sent, 0 received, 1 own change back, 0 conflicts, '
      '0 errors',
    );
  });

  test('N33: a row the other device wrote without a field the app fills '
      'in reads, read again, as what it was — no change told', () async {
    await harness.sync.sync();
    await settle();
    // Seeded as the burst was: no colour on the server.
    await seedElsewhere(1);
    await harness.sync.getChanges();
    await settle();

    await harness.sync.fullResync();
    final run = await latest();
    final op = run.operations.singleWhere(
      (op) => op.direction == SyncOpDirection.pull && op.entityId == 'burst-1',
    );
    final story = storyOf(op, run);
    expect(story.headline, 'Already as the server has it');
    expect(story.mood, StoryMood.quiet);
    expect(story.fields, isEmpty, reason: 'no "color: yellow → (empty)"');

    // Nor does "Ask the server" call it different.
    final here = (await cases.watchTags().first).single.toJson();
    expect(differingFields(here, backend.records['tags/burst-1']!), isEmpty);
  });
}
