// A column only the device fills — a draft, the path of a cached file — in a
// table with drift's own data class. A server row is written whole, nulls
// included (soak round, F8), and the entity `fromJson` makes of a server row
// has nothing in such a column: every pull, every push's answer and the
// weekly full resync write it back to null. The recipe of
// `docs/database-tables.md`, "A Column Only the Device Fills": leave it out of
// `toInsertable` (decisions review, 2026-10-03, §9).
import 'package:drift/drift.dart' show Insertable, Value;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/local_column_database.dart';
import 'fixtures/test_database.dart' show MockTransport;

void main() {
  late LocalColumnDatabase db;
  late MockTransport transport;
  final v1 = DateTime.utc(2026, 10, 3, 9);
  final v2 = v1.add(const Duration(minutes: 1));
  final v3 = v2.add(const Duration(minutes: 1));

  setUp(() {
    db = LocalColumnDatabase();
    transport = MockTransport();
  });

  tearDown(() => db.close());

  /// The server's row of note `a`: it never sends `localNote` or `pinned`.
  Map<String, Object?> row(
    DateTime at, {
    String title = 'the note',
    DateTime? deletedAt,
  }) => {
    'id': 'a',
    'title': title,
    'updatedAt': at.toIso8601String(),
    'deletedAt': deletedAt?.toIso8601String(),
  };

  SyncableTable<Note> notes({Insertable<Note> Function(Note)? toInsertable}) =>
      SyncableTable<Note>(
        kind: 'notes',
        table: db.notes,
        // `pinned` is not nullable: a row that does not say is not pinned.
        fromJson: (json) => Note.fromJson({'pinned': false, ...json}),
        toJson: (note) => note.toJson(),
        toInsertable: toInsertable,
        getId: (note) => note.id,
        getUpdatedAt: (note) => note.updatedAt,
      );

  /// The recipe: what only the device fills is left out, so no server row
  /// writes it.
  Insertable<Note> withoutDeviceColumns(Note note) => note
      .toCompanion(false)
      .copyWith(localNote: const Value.absent(), pinned: const Value.absent());

  SyncEngine<LocalColumnDatabase> engineFor(SyncableTable<Note> table) {
    final engine = SyncEngine<LocalColumnDatabase>(
      db: db,
      transport: transport,
      tables: [table],
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Future<void> pull(
    SyncEngine<LocalColumnDatabase> engine,
    Map<String, Object?> page,
  ) async {
    transport.pullResponses
      ..clear()
      ..add(page);
    await engine.sync();
  }

  Future<Note> note([String id = 'a']) =>
      (db.select(db.notes)..where((n) => n.id.equals(id))).getSingle();

  /// What the device writes of its own: an update that queues nothing.
  Future<void> writeOnTheDevice() =>
      (db.update(db.notes)..where((n) => n.id.equals('a'))).write(
        const NotesCompanion(localNote: Value('draft'), pinned: Value(true)),
      );

  test("drift's data class as it is: every server row writes over the "
      "device's columns", () async {
    final engine = engineFor(notes());
    await pull(engine, row(v1));
    await writeOnTheDevice();

    await pull(engine, row(v2, title: 'edited elsewhere'));

    final now = await note();
    expect(now.title, 'edited elsewhere');
    expect(now.localNote, isNull);
    expect(now.pinned, isFalse);
  });

  test('left out of toInsertable, they survive a delete and the row brought '
      'back, and the row is live again', () async {
    final engine = engineFor(notes(toInsertable: withoutDeviceColumns));
    await pull(engine, row(v1));
    await writeOnTheDevice();

    await pull(engine, row(v2, deletedAt: v2)); // deleted elsewhere
    expect((await note()).deletedAt, isNotNull, reason: 'the tombstone');
    await pull(engine, row(v3, title: 'edited elsewhere')); // brought back

    final now = await note();
    expect(now.title, 'edited elsewhere');
    expect(now.deletedAt, isNull);
    expect(now.localNote, 'draft');
    expect(now.pinned, isTrue);
  });

  group('SyncWriter writes a row through the same toInsertable', () {
    test('replaceAndEnqueue leaves a column without a SQL default as it is, '
        'and sets one with a default back to it', () async {
      final table = notes(toInsertable: withoutDeviceColumns);
      final engine = engineFor(table);
      await pull(engine, row(v1));
      await writeOnTheDevice();
      final before = await note();

      await db
          .syncWriter()
          .forTable(table)
          .replaceAndEnqueue(
            before.copyWith(
              title: 'edited here',
              localNote: const Value('not written: the device writes it'),
            ),
            baseUpdatedAt: before.updatedAt,
          );

      final now = await note();
      expect(now.title, 'edited here');
      expect(now.localNote, 'draft');
      // drift's `replace` writes a column's SQL default into every column
      // it is not given.
      expect(now.pinned, isFalse);
    });

    test('insertAndEnqueue leaves both at their defaults', () async {
      final table = notes(toInsertable: withoutDeviceColumns);
      engineFor(table);

      await db
          .syncWriter()
          .forTable(table)
          .insertAndEnqueue(
            Note(
              id: 'b',
              title: 'made here',
              updatedAt: v1,
              localNote: 'not written',
              pinned: true,
            ),
          );

      final made = await note('b');
      expect(made.title, 'made here');
      expect(made.localNote, isNull);
      expect(made.pinned, isFalse);
    });
  });
}
