// An entity id is what the engine keys a row's operations, its base and its
// version on. An empty one is what a server-assigned id looks like before the
// server assigned it (the REST transport sends such an upsert as a `POST` to
// the collection), and the engine cannot follow it: nothing puts the id the
// server chose into the local row, so the placeholder row stays beside the
// server's record and every later upsert of it is another `POST` — another
// record (REVIEW_FINDINGS R-6). `SyncableTable.idOf` refuses it, so the writer
// stops before it writes anything.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

void main() {
  late TestDatabase db;

  setUp(() => db = TestDatabase());
  tearDown(() => db.close());

  SyncableTable<TestItem> table({String Function(TestItem)? getId}) =>
      SyncableTable<TestItem>(
        kind: 'test_item',
        table: db.testItems,
        fromJson: TestItem.fromJson,
        toJson: (item) => item.toJson(),
        toInsertable: (item) => item.toInsertable(),
        getId: getId,
      );

  TestItem item(String id) =>
      TestItem(id: id, updatedAt: DateTime.utc(2026, 5), name: 'a name');

  test('idOf refuses an empty id from getId, and says why', () {
    expect(
      () => table(getId: (item) => item.id).idOf(item('')),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains('"test_item"'), contains('empty')),
        ),
      ),
    );
    expect(table(getId: (item) => item.id).idOf(item('a')), 'a');
  });

  test('without getId an empty id was never taken, and is not now', () {
    expect(() => table().idOf(item('')), throwsStateError);
    expect(table().idOf(item('a')), 'a');
  });

  test('the writer stops at an empty id before it writes anything', () async {
    final writer = db.syncWriter().forTable(table(getId: (item) => item.id));

    await expectLater(writer.insertAndEnqueue(item('')), throwsStateError);
    await expectLater(
      writer.replaceAndEnqueue(item(''), baseUpdatedAt: DateTime.utc(2026)),
      throwsStateError,
    );

    expect(await db.select(db.testItems).get(), isEmpty);
    expect(await db.outbox.take(), isEmpty);
  });
}
