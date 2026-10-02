// A row the server sends is written whole — its nulls too — whatever
// Insertable the table hands out. Drift's own data classes (a table without
// `@UseRowClass`, the entity drift generates) leave a null field out when an
// upsert asks for them (`toColumns(nullToAbsent: true)`), and every write of
// a server row is an upsert: a column the server set to null kept its old
// value on the device, and a row the server brought back stayed deleted —
// silently, for good (soak round, 2026-10-02: a todo deleted on one device
// and edited on another was live on the server and on the editor, deleted on
// the two others, through three convergence checks).
import 'package:drift/drift.dart' show Expression, Insertable, Value, Variable;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

const _kind = 'test_item';

/// What drift generates for a table's own data class: a null field is left
/// out when [toColumns] is asked with `nullToAbsent` — the way drift's
/// upsert asks.
final class _DataClassRow implements Insertable<TestItem> {
  _DataClassRow(this.item);

  final TestItem item;

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) => {
    'updated_at': Variable<DateTime>(item.updatedAt),
    if (!nullToAbsent || item.deletedAt != null)
      'deleted_at': Variable<DateTime>(item.deletedAt),
    if (!nullToAbsent || item.deletedAtLocal != null)
      'deleted_at_local': Variable<DateTime>(item.deletedAtLocal),
    'id': Variable<String>(item.id),
    'name': Variable<String>(item.name),
  };
}

void main() {
  late TestDatabase db;
  late MockTransport transport;
  late SyncEngine<TestDatabase> engine;
  final v1 = DateTime.utc(2026, 10, 2, 9);
  final v2 = v1.add(const Duration(minutes: 1));
  final v3 = v2.add(const Duration(minutes: 1));

  Map<String, Object?> row(DateTime at, {DateTime? deletedAt}) => {
    'id': 'a',
    'name': 'the row',
    'updated_at': at.toIso8601String(),
    'deleted_at': deletedAt?.toIso8601String(),
  };

  Future<TestItem> local() =>
      (db.select(db.testItems)..where((t) => t.id.equals('a'))).getSingle();

  setUp(() {
    db = TestDatabase();
    transport = MockTransport();
    engine = SyncEngine<TestDatabase>(
      db: db,
      transport: transport,
      tables: [
        SyncableTable<TestItem>(
          kind: _kind,
          table: db.testItems,
          fromJson: TestItem.fromJson,
          toJson: (item) => item.toJson(),
          // A drift data class as the row: what an app whose table has no
          // `@UseRowClass` hands the engine (or leaves out — the entity is
          // its own Insertable then).
          toInsertable: _DataClassRow.new,
          getId: (item) => item.id,
          getUpdatedAt: (item) => item.updatedAt,
        ),
      ],
    );
  });

  tearDown(() async {
    engine.dispose();
    await db.close();
  });

  Future<void> pull(Map<String, Object?> page) async {
    transport.pullResponses
      ..clear()
      ..add(page);
    await engine.sync();
  }

  test('a row the server brought back is not deleted here any more', () async {
    await pull(row(v1));
    await pull(row(v2, deletedAt: v2));
    expect((await local()).deletedAt, isNotNull, reason: 'the tombstone');

    // Another device edited the row against the delete and won: the server
    // has it live again, and says so with `deleted_at: null`.
    await pull(row(v3));

    final now = await local();
    expect(now.updatedAt, v3);
    expect(now.deletedAt, isNull);
  });

  test('a server row clears what this device marked deleted', () async {
    await pull(row(v1));
    await (db.update(db.testItems)..where((t) => t.id.equals('a'))).write(
      TestItemsCompanion(deletedAtLocal: Value(v2)),
    );

    // Nothing of this device's is queued for the row: the server's version
    // is the row, and it is not deleted.
    await pull(row(v3));

    final now = await local();
    expect(now.updatedAt, v3);
    expect(now.deletedAtLocal, isNull);
  });
}
