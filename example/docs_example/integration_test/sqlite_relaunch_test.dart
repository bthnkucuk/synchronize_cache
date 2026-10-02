/// After the kill: the app relaunched, in a new process, finds what
/// `sqlite_test.dart` left when it was stopped (`xcrun simctl terminate` on
/// iOS; on Android `am force-stop` while the app was away, behind the
/// launcher — with its session and its database open) — the rows it
/// pulled, the change it had not sent yet, in its outbox, and the search
/// index — and sends the change.
///
/// Run right after `sqlite_test.dart`, with the app kept installed:
///
///     fvm flutter test integration_test/sqlite_test.dart \
///       integration_test/sqlite_relaunch_test.dart --no-uninstall -d <udid>
///
/// On its own, or after an uninstall, there is nothing to find, and it says
/// so as a skip.
library;

import 'dart:convert';

import 'package:docs_example/core/demo_connectivity.dart';
import 'package:docs_example/database/database.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:search_engine/search_engine.dart';

import 'support/kill_marker.dart';
import 'support/on_device.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  DemoConnectivity.install();

  testWidgets('relaunched after the kill: the rows, the queued change and the index '
      'are there, and the change goes out', (tester) async {
    final marker = await KillMarker.read();
    if (marker == null) {
      say(
        'Nothing left by sqlite_test.dart: run it first, in the same '
        'command, with --no-uninstall.',
      );
      markTestSkipped('nothing left by sqlite_test.dart to find');
      return;
    }
    addTearDown(KillMarker.clear);

    // The file as the kill left it, before anything syncs.
    final db = AppDatabase.open(name: testDevice.databaseNameFor(marker.user));
    final integrity =
        (await db.customSelect('PRAGMA integrity_check').getSingle())
            .read<String>('integrity_check');
    final tags =
        (await db
                .customSelect(
                  'SELECT COUNT(*) AS n FROM tags WHERE id LIKE ?',
                  variables: [Variable.withString('${marker.tagPrefix}%')],
                )
                .getSingle())
            .read<int>('n');
    final todo = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(marker.queuedTodo))).getSingleOrNull();
    final outbox =
        (await db
                .customSelect(
                  'SELECT COUNT(*) AS n FROM sync_outbox WHERE entity_id = ?',
                  variables: [Variable.withString(marker.queuedTodo)],
                )
                .getSingle())
            .read<int>('n');
    await db.close();

    // The app's way back in: the user's session, as a relaunch opens it.
    final session = await openSession(marker.user);
    addTearDown(session.close);
    // The search engine's queue is a table too: the change queued before
    // the kill is indexed by the engine's first pass after the restart —
    // nobody asks it to.
    Future<int> hits() async =>
        (await session.search.search(
          SearchQuery(text: marker.queuedTitle, kinds: const {'todos'}),
        )).totalsByKind['todos'] ??
        0;
    final atOnce = await hits();
    final opened = DateTime.now();
    final indexed = await eventually(
      () async => await hits() == 1,
      timeout: const Duration(seconds: 10),
    );
    final indexedAfter = DateTime.now().difference(opened);
    final sent = await session.sync.service.sendNow();
    final other = await OtherDevice.of(marker.user);
    final onServer = await http.get(
      backend.resolve('/todos/${marker.queuedTodo}'),
      headers: other.headers,
    );
    final serverTitle = onServer.statusCode == 200
        ? (jsonDecode(onServer.body) as Map)['title']
        : null;

    say(
      'Relaunched: integrity $integrity; $tags of ${marker.tags} tags '
      '${marker.tagPrefix}*; the todo "${marker.queuedTitle}" '
      '${todo == null ? 'is GONE' : 'is here'}, $outbox queued; the index '
      'finds it $atOnce time(s) as the session opens, '
      '${indexed ? 'once ${indexedAfter.inMilliseconds} ms later' : 'and not within 10 s'} '
      "(the engine's queue drained by its first pass); Send now sent "
      '${sent.pushed}; the server has it: ${onServer.statusCode} '
      '"$serverTitle".',
    );
    expect(integrity, 'ok');
    expect(tags, marker.tags);
    expect(todo, isNotNull);
    expect(outbox, 1);
    expect(indexed, isTrue, reason: 'the queue left by the kill drained');
    expect(sent.pushed, greaterThanOrEqualTo(1));
    expect(serverTitle, marker.queuedTitle);
  }, timeout: const Timeout(Duration(minutes: 1)));
}
