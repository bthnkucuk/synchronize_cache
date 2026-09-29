import 'dart:convert';
import 'dart:io';

import 'package:docs_example/features/sync_log/cubit/sync_run_log.dart';
import 'package:docs_example/features/sync_log/data/sync_run_store.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/browser_storage_model.dart';
import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/sync_harness.dart';

/// QA round 3's N3 and its proposal LG-1: every finished run survives a
/// reload. The case L2's burst — five changes of another device, five
/// frames on `/ws`, one pull — was listed in the sync log, and after a
/// reload its own URL said "This run is no longer in the log" (3 of 3); so
/// did one of the two "Live updates connected" runs of a connect. Each was
/// the last run its page saved: the store wrote it in a transaction, and a
/// browser's IndexedDB storage keeps a transaction's writes only once a
/// later statement outside a transaction flushes them
/// ([BrowserStorageModel]).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory files;
  setUp(() => files = Directory.systemTemp.createTempSync('lg1'));
  tearDown(() => files.deleteSync(recursive: true));

  test('LG-1: the runs a log shows are the runs a reload reads back — the '
      'burst of L2, the catch-up after connecting, every other', () async {
    final (:db, :storage) = BrowserStorageModel.open(files);
    addTearDown(db.close);
    final backend = FakeBackend();
    final authorization = await signIn(backend, 'alice');
    final sockets = <FakeFeedChannel>[];
    final harness = TestSync(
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
    addTearDown(harness.close);
    final runs = harness.runs!;

    // Not the first sync of the database, which is a full resync.
    await harness.sync.sync();
    await harness.sync.start();
    sockets.single.emit(jsonEncode({'type': 'hello', 'clients': 2}));
    await until(
      () => harness.sync.value.lastSync?.what == 'Live updates connected',
    );

    // L2: another device makes five changes at once — five frames, one
    // pull; the last thing the page does before the reload.
    await backend.client.post(
      backendUrl.replace(path: '/simulate/seed'),
      headers: {'Authorization': authorization, 'X-Device-Id': 'LAB'},
      body: jsonEncode({'kind': 'tags', 'count': 5, 'prefix': 'burst'}),
    );
    final before = runs.value.runs.length;
    for (var i = 1; i <= 5; i++) {
      sockets.single.emit(
        jsonEncode({
          'type': 'changed',
          'kind': 'tags',
          'userId': 'alice',
          'id': 'burst-$i',
          'at': backend.records['tags/burst-$i']!['updated_at'],
        }),
      );
    }
    await until(
      () =>
          runs.value.runs.length > before &&
          runs.value.runs.first.endedAt != null &&
          runTitle(runs.value.runs.first) == 'Live update',
    );
    expect(runs.value.runs.first.counts.received, 5);
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    runs.flush();
    final shown = [
      for (final run in runs.value.runs)
        if (run.endedAt != null) '${runTitle(run)} ${run.id}',
    ];
    expect(shown.first, startsWith('Live update '));

    // A reload: the page goes — nothing is closed first — and the next one
    // reads what the browser's storage kept.
    final reloaded = storage.reload();
    addTearDown(reloaded.close);
    final again = SyncRunLog(device: 'A', store: SyncRunStore(reloaded));
    addTearDown(again.close);
    await again.load();

    expect([
      for (final run in again.value.runs) '${runTitle(run)} ${run.id}',
    ], shown);
  });
}
