// `SyncConfig(eventsCarryRows: true)`: the push and pull events carry the rows
// they are about, so that a log needs no tap on the transport (the docs app
// read the outbox per pushed op and the table per pulled page for its log).
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';
import 'fixtures/versioned_server.dart';

const _kind = 'test_item';

void main() {
  late TestDatabase db;
  late VersionedServer server;

  setUp(() {
    db = TestDatabase();
    server = VersionedServer();
  });

  tearDown(() => db.close());

  Future<List<SyncEvent>> run({required bool carry}) async {
    final table = SyncableTable<TestItem>(
      kind: _kind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (e) => e.toJson(),
      toInsertable: (e) => e.toInsertable(),
      getId: (e) => e.id,
      getUpdatedAt: (e) => e.updatedAt,
    );
    final e = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [table],
      config: SyncConfig(eventsCarryRows: carry),
    );
    addTearDown(e.dispose);
    final events = <SyncEvent>[];
    final sub = e.events.listen(events.add);
    addTearDown(sub.cancel);

    server.writeAsAnotherDevice('theirs', {'name': 'pulled'});
    final at = DateTime.utc(2026, 5, 1, 13);
    await SyncWriter<TestDatabase>(db)
        .forTable(table)
        .insertAndEnqueue(
          TestItem(id: 'mine', updatedAt: at, name: 'pushed'),
          localTimestamp: at,
        );
    await e.sync();
    await pumpEventQueue();
    return events;
  }

  test('on: the pushed op\'s payload and the server\'s answer, the pulled '
      'page\'s rows', () async {
    final events = await run(carry: true);

    final pushed = events.whereType<OperationPushedEvent>().single;
    expect(pushed.payload, containsPair('name', 'pushed'));
    expect(pushed.baseUpdatedAt, isNull, reason: 'a creation');
    expect(pushed.serverData, containsPair('id', 'mine'));
    expect(pushed.serverData!['updated_at'], isNotNull);

    final pages = events.whereType<PullPageProcessedEvent>().toList();
    final ids = [
      for (final page in pages)
        for (final row in page.rows!) row['id'],
    ];
    expect(ids, containsAll(['theirs', 'mine']));
  });

  test('off (the default): the events carry no rows', () async {
    final events = await run(carry: false);

    final pushed = events.whereType<OperationPushedEvent>().single;
    expect(pushed.payload, isNull);
    expect(pushed.serverData, isNull);
    expect(
      events.whereType<PullPageProcessedEvent>().map((p) => p.rows),
      everyElement(isNull),
    );
  });
}
