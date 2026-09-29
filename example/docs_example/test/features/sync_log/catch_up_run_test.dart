import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/sync_harness.dart';

/// QA round 3's N4: one live-updates connect wrote two or three identical
/// "Live updates connected" runs, and nine summary lines. The listener
/// connects once and catches up once (package round C pinned it); the app
/// pulled every kind in a call of its own, each started when its kind was
/// free, a few milliseconds apart, and the run log groups what starts in
/// one turn. The catch-up is now one call of every kind.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('one connect is one "Live updates connected" run of every kind, and '
      'one line in the log', () async {
    final db = AppDatabase(NativeDatabase.memory());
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
    // Not the first sync of the database, which is a full resync.
    await harness.sync.sync();
    await harness.sync.start();
    sockets.single.emit(jsonEncode({'type': 'hello', 'clients': 1}));
    await until(
      () => harness.sync.value.lastSync?.what == 'Live updates connected',
    );
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    harness.runs!.flush();

    final connected = [
      for (final run in harness.runs!.value.runs)
        if (runTitle(run) == 'Live updates connected') run,
    ];
    expect(connected, hasLength(1));
    expect(connected.single.kinds, harness.sync.kinds);
    expect(
      harness.lines.where(
        (line) => line.startsWith('Live updates connected —'),
      ),
      hasLength(1),
    );
  });
}
