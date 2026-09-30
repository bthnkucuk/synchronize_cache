import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_repository.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/sync/model/lead_news.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/sync_harness.dart';

/// QA round 5's CT-2 (a P4 of round 4's CT-1 rule): after L2's burst was
/// in, the full resync said "5 received" of five tags of the Lab's device
/// it read again unchanged — its own records said "Already as the server
/// has it" — and a catch-up after a conflict settled with the server's
/// version said "1 received" of the row it had just taken. A count a reader
/// can act on says what changed: "0 received, 5 read again".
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

  Future<void> simulate(String hook, Map<String, Object?> body) =>
      backend.client.post(
        backendUrl.replace(path: '/simulate/$hook'),
        headers: {'Authorization': authorization, 'X-Device-Id': 'LAB'},
        body: jsonEncode(body),
      );

  /// L2: the Lab's other device writes [count] tags at once.
  Future<void> burst(int count) => simulate('seed', {
    'kind': CaseKinds.tags,
    'count': count,
    'prefix': 'burst',
    'fields': {'color': 'yellow'},
  });

  test('CT-2: a full resync that reads again the rows of another device '
      'already here receives none of them — "0 received · 5 read '
      'again"', () async {
    await harness.sync.sync();
    await settle();
    await burst(5);
    await harness.sync.getChanges();
    expect(
      runCounts(await latest()),
      '0 sent · 5 received · 0 conflicts · no errors',
      reason: 'they arrived: news',
    );

    await harness.sync.fullResync();
    final run = await latest();
    expect(run.counts.received, 5, reason: 'every row the pulls read');
    expect(run.counts.readAgain, 5);
    expect(run.counts.news, 0);
    expect(
      runCounts(run),
      '0 sent · 0 received · 5 read again · 0 conflicts · no errors',
    );
    for (final op in run.operations) {
      expect(storyOf(op, run).headline, 'Already as the server has it');
    }
    final summary = harness.sync.value.lastSync!;
    expect(
      summary.headline,
      'Full resync — 0 sent, 0 received, 5 read again, 0 conflicts, '
      '0 errors',
    );
    expect(summary.received, 0);
    expect(summary.readAgain, 5);
    expect(harness.lines, contains(summary.headline));

    // Stored with the run, and told to the other tabs, read back.
    final again = SyncRunCounts.fromJson(
      (jsonDecode(jsonEncode(run.counts.toJson())) as Map)
          .cast<String, Object?>(),
    );
    expect(again, run.counts);
    final news = LeadNews.decode(LeadNews(lastSync: summary).encode());
    expect(news?.lastSync?.headline, summary.headline);
  });

  // QA round 6, N41 (CT-3): each of the full resync's rows read again said
  // "A newer version arrived, and nothing this device shows changed — a
  // change that was undone, or only the version moved" — nothing had
  // arrived: the server's version was the one this device had.
  test('CT-3: a row read again as it was says so; only a newer version with '
      'the same content says a newer version arrived', () async {
    await harness.sync.sync();
    await settle();
    await burst(2);
    await harness.sync.getChanges();
    await settle();

    // The Lab writes one of its tags again as it was: a newer version, the
    // same content.
    await simulate('edit', {
      'kind': CaseKinds.tags,
      'id': 'burst-1',
      'fields': {'name': 'burst 1'},
    });
    await harness.sync.fullResync();
    final run = await latest();
    expect(run.counts.readAgain, 2, reason: 'neither changed anything here');
    OperationStory story(String id) =>
        storyOf(run.operations.singleWhere((op) => op.entityId == id), run);

    expect(story('burst-2').headline, 'Already as the server has it');
    expect(story('burst-2').sentences, [
      'Read again as it was: the server has not changed it since this '
          'device last had it.',
    ]);
    expect(story('burst-1').headline, 'Already as the server has it');
    expect(story('burst-1').sentences, [
      'A newer version arrived, and nothing this device shows changed — a '
          'change that was undone, or only the version moved.',
    ]);
  });

  test('CT-2: in one pull, a row changed elsewhere is received and one '
      'that is not is read again; this device\'s own are its own changes '
      'back', () async {
    await harness.sync.sync();
    await settle();
    await cases.addTag('home');
    await harness.sync.sendNow();
    await burst(2);
    await harness.sync.getChanges();
    await settle();

    // The Lab renames one of its two tags.
    await simulate('edit', {
      'kind': CaseKinds.tags,
      'id': 'burst-1',
      'fields': {'name': 'renamed'},
    });
    await harness.sync.fullResync();
    final run = await latest();
    expect(
      runCounts(run),
      '0 sent · 1 received · 1 read again · 1 own change back · '
      '0 conflicts · no errors',
    );
    expect(
      harness.sync.value.lastSync!.headline,
      'Full resync — 0 sent, 1 received, 1 read again, 1 own change back, '
      '0 conflicts, 0 errors',
    );
  });
}
