import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync_log/cubit/sync_run_log.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../helpers/fake_backend.dart';
import '../../helpers/sync_harness.dart';

/// Cases P1 and P2 (`docs/cases.md`) against the backend's contract: many
/// rows arrive page by page, 50 at a time (the demo's
/// `SyncService.pageSize`, QA F20), and a pull cut after one page — the
/// cut scoped to the tags and failing as often as the transport tries (QA
/// F21 / RT-1) — fails that run; the next run goes on from the cursor and
/// stores the rest once.
void main() {
  // The live feed, off here, still follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late AppDatabase db;
  late TestSync harness;
  late SyncService sync;
  late SyncRunLog runs;
  late LabActions lab;

  setUp(() async {
    backend = FakeBackend();
    db = AppDatabase(NativeDatabase.memory());
    final authorization = await signIn(backend, 'alice');
    harness = TestSync(db, backend, authorization: authorization, device: 'A');
    sync = harness.sync;
    runs = harness.runs!;
    await sync.start();
    lab = LabActions(
      backendUrl: backendUrl,
      user: 'alice',
      client: _Authorized(backend.client, authorization),
    );
  });

  tearDown(() async {
    await harness.close();
    await db.close();
  });

  /// The finished runs, newest first.
  Future<List<SyncRun>> finished(int count) async {
    await until(() {
      runs.flush();
      return runs.value.runs.where((run) => !run.running).length >= count;
    });
    return [
      for (final run in runs.value.runs)
        if (!run.running) run,
    ];
  }

  Future<int> storedTags() async => (await db.select(db.tags).get()).length;

  /// The list requests of the tags, in order: their status is not kept by
  /// the fake, so the query says which page each asked for.
  Iterable<Map<String, String>> tagLists() => [
    for (final request in backend.requests)
      if (request.method == 'GET' && request.url.path == '/tags')
        request.url.queryParameters,
  ];

  test('P1: 120 tags from another device arrive 50 a page, and the run '
      'says so', () async {
    await lab.seed(CaseKinds.tags, 120, prefix: 'bulk');
    await sync.getChanges();

    final [run] = await finished(1);
    expect(run.failed, isFalse);
    expect(run.counts.received, 120);
    expect(runPages(run), 'tags: 50 · 50 · 20');
    expect(await storedTags(), 120);
    expect(SyncService.pageSize, 50);
  });

  test('P2: the cut lands on the tags\' second page — not on another kind — '
      'fails the run after one page stored; the next Get changes goes on '
      'from its cursor and stores the rest once', () async {
    await lab.seed(CaseKinds.tags, 120, prefix: 'bulk');
    await lab.failListsAfter(
      kind: CaseKinds.tags,
      requests: SyncService.requestAttempts,
    );
    backend.requests.clear();

    try {
      await sync.getChanges();
    } on Object {
      // The run failed; the log says how.
    }
    final [first] = await finished(1);
    expect(first.failed, isTrue, reason: 'the cut ended the run');
    expect(runPages(first), 'tags: 50');
    expect(await storedTags(), 50);
    // The kinds before it were pulled, untouched by the cut.
    for (final kind in ['todos', 'notes']) {
      expect(
        backend.requests.where(
          (r) => r.method == 'GET' && r.url.path == '/$kind',
        ),
        isNotEmpty,
        reason: kind,
      );
    }
    // Page 1, then the failing page 2 as often as the transport tries.
    expect(tagLists(), hasLength(1 + SyncService.requestAttempts));
    final lastOfPage1 = tagLists().last;

    backend.requests.clear();
    await sync.getChanges();
    final [second, _] = await finished(2);
    expect(second.failed, isFalse);
    expect(runPages(second), 'tags: 50 · 20');
    expect(second.counts.received, 70);
    expect(await storedTags(), 120);
    // It asked for what follows the first page — from the cursor the cut
    // left (the last row stored: bulk-50), not from the start.
    expect(tagLists().first['afterId'], 'bulk-50');
    expect(tagLists().first['updatedSince'], lastOfPage1['updatedSince']);
    expect(armedLists(backend), isNull, reason: 'the cut is used up');
  });
}

/// What is left armed of `fail_lists` for alice.
Object? armedLists(FakeBackend backend) =>
    backend.armed['alice']?['fail_lists'];

/// The lab's client, with alice's token: it arms hooks as her app does.
final class _Authorized extends http.BaseClient {
  new(this._inner, this._authorization);

  final http.Client _inner;
  final String _authorization;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['Authorization'] = _authorization;
    return _inner.send(request);
  }
}
