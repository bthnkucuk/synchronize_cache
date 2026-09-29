// The user's database, checked against drift's dumps of every version in
// `drift_schemas/app_database/`: a new database has exactly today's schema,
// and a database of every earlier version is migrated into exactly that —
// table by table, index by index — with its rows kept.
//
// Version 1 is what phase 1 of the demo created on every device it ran on:
// the settings, the outbox, the search engine's tables. Version 2 adds the
// demo's kinds. Version 3 adds the device stamp to todos and notes, the sync
// log's runs and the kinds of the conflict-strategy cases. Version 4 adds the
// tables of the features that had no table of their own — labels,
// checklists with their items (a foreign key, a composite key), readings.
// A new version: see `AppDatabase.schemaVersion`.
import 'package:docs_example/database/database.dart';
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated_migrations/schema.dart';
import 'generated_migrations/schema_v1.dart' as v1;
import 'generated_migrations/schema_v2.dart' as v2;
import 'generated_migrations/schema_v3.dart' as v3;
import 'generated_migrations/schema_v4.dart' as v4;

void main() {
  late SchemaVerifier verifier;

  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('a new database has exactly the schema dumped for version 4', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await verifier.migrateAndValidate(db, 4);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 4);
  });

  for (final from in [1, 2, 3]) {
    test(
      'version $from is migrated into exactly the schema of version 4',
      () async {
        final db = AppDatabase(await verifier.startAt(from));
        addTearDown(db.close);

        await verifier.migrateAndValidate(db, 4);
      },
    );
  }

  test('the migration from 3 keeps the cases\' records and the queued '
      'changes; the feature tables start empty', () async {
    await verifier.testWithDataIntegrity(
      oldVersion: 3,
      newVersion: 4,
      createOld: v3.DatabaseAtV3.new,
      createNew: v4.DatabaseAtV4.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, old) {
        batch
          ..insert(
            old.tags,
            v3.TagsCompanion.insert(
              id: 'tag-1',
              name: 'work',
              updatedAt: '2026-09-28T12:00:00.000Z',
            ),
          )
          ..insert(
            old.syncOutbox,
            v3.SyncOutboxCompanion.insert(
              opId: 'op-1',
              kind: 'tags',
              entityId: 'tag-1',
              op: 'upsert',
              ts: 1700000000000,
            ),
          );
      },
      validateItems: (db) async {
        expect((await db.select(db.tags).getSingle()).name, 'work');
        expect(
          [for (final op in await db.select(db.syncOutbox).get()) op.opId],
          ['op-1'],
        );
        expect(await db.select(db.labels).get(), isEmpty);
        expect(await db.select(db.checklists).get(), isEmpty);
        expect(await db.select(db.checklistItems).get(), isEmpty);
        expect(await db.select(db.readings).get(), isEmpty);
      },
    );
  });

  test('foreign keys are on: a checklist\'s items go with it, an item needs '
      'its checklist — checked when the transaction commits', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final at = DateTime.utc(2026, 9, 29, 12);
    final pragma = await db.customSelect('PRAGMA foreign_keys').getSingle();
    expect(pragma.read<int>('foreign_keys'), 1);

    Future<void> item(String list, int position) => db
        .into(db.checklistItems)
        .insert(
          ChecklistItem(
            checklistId: list,
            position: position,
            id: ChecklistItem.idFor(list, position),
            title: 'Step $position',
            updatedAt: at,
          ).toInsertable(),
        );

    // A child before its parent, in one transaction: fine — the key is
    // checked at the commit.
    await db.transaction(() async {
      await item('list-1', 1);
      await item('list-1', 2);
      await db
          .into(db.checklists)
          .insert(
            Checklist(
              id: 'list-1',
              title: 'Packing',
              updatedAt: at,
            ).toInsertable(),
          );
    });
    expect(await db.select(db.checklistItems).get(), hasLength(2));

    // A child whose parent never comes: the whole transaction is refused.
    await expectLater(
      db.transaction(() => item('list-2', 1)),
      throwsA(anything),
    );
    expect(await db.select(db.checklistItems).get(), hasLength(2));

    // The parent goes, and its children with it.
    await (db.delete(db.checklists)..where((c) => c.id.equals('list-1'))).go();
    expect(await db.select(db.checklistItems).get(), isEmpty);
  });

  test('the migration from 2 keeps the todos, the notes and the queued '
      'changes; their device is not known', () async {
    await verifier.testWithDataIntegrity(
      oldVersion: 2,
      newVersion: 3,
      createOld: v2.DatabaseAtV2.new,
      createNew: v3.DatabaseAtV3.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, old) {
        batch
          ..insert(
            old.todos,
            v2.TodosCompanion.insert(
              id: 'todo-1',
              title: 'Water the plants',
              updatedAt: '2026-09-28T12:00:00.000Z',
            ),
          )
          ..insert(
            old.notes,
            v2.NotesCompanion.insert(
              id: 'note-1',
              title: 'Groceries',
              updatedAt: '2026-09-28T12:00:00.000Z',
            ),
          )
          ..insert(
            old.syncOutbox,
            v2.SyncOutboxCompanion.insert(
              opId: 'op-1',
              kind: 'todos',
              entityId: 'todo-1',
              op: 'upsert',
              ts: 1700000000000,
            ),
          );
      },
      validateItems: (db) async {
        final todo = await db.select(db.todos).getSingle();
        expect(todo.title, 'Water the plants');
        expect(todo.deviceId, isNull);
        final note = await db.select(db.notes).getSingle();
        expect(note.title, 'Groceries');
        expect(note.deviceId, isNull);
        expect(
          [for (final op in await db.select(db.syncOutbox).get()) op.opId],
          ['op-1'],
        );
        expect(await db.select(db.syncLog).get(), isEmpty);
        expect(await db.select(db.tags).get(), isEmpty);
      },
    );
  });

  test('the migration from 1 keeps the settings and the queued changes of '
      'phase 1', () async {
    await verifier.testWithDataIntegrity(
      oldVersion: 1,
      newVersion: 2,
      createOld: v1.DatabaseAtV1.new,
      createNew: v2.DatabaseAtV2.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, old) {
        batch
          ..insert(
            old.appSettings,
            v1.AppSettingsCompanion.insert(
              key: 'sync.auto.enabled',
              value: 'true',
            ),
          )
          ..insert(
            old.syncOutbox,
            v1.SyncOutboxCompanion.insert(
              opId: 'op-1',
              kind: 'todos',
              entityId: 'todo-1',
              op: 'upsert',
              ts: 1700000000000,
            ),
          );
      },
      validateItems: (db) async {
        expect(await db.select(db.appSettings).get(), [
          const v2.AppSettingsData(key: 'sync.auto.enabled', value: 'true'),
        ]);
        expect(
          [for (final op in await db.select(db.syncOutbox).get()) op.opId],
          ['op-1'],
        );
        expect(await db.select(db.todos).get(), isEmpty);
      },
    );
  });

  test('a database migrated from 1 takes the demo\'s rows', () async {
    final db = AppDatabase(await verifier.startAt(1));
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 4);

    final updatedAt = DateTime.utc(2026, 9, 28, 12, 0, 0, 123, 456);
    await db
        .into(db.todos)
        .insert(
          Todo(
            id: 'todo-1',
            title: 'Water the plants',
            updatedAt: updatedAt,
          ).toInsertable(),
        );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: 'm1',
            sender: 'Ayşe',
            body: 'merhaba',
            channel: 'genel',
            updatedAt: updatedAt,
          ),
        );

    await db
        .into(db.counters)
        .insert(
          Counter(
            id: 'water',
            name: 'Glasses of water',
            counts: const {'A': 2, 'LAB': 3},
            updatedAt: updatedAt,
          ).toInsertable(),
        );

    final todo = await db.select(db.todos).getSingle();
    expect(todo.title, 'Water the plants');
    expect((await db.select(db.counters).getSingle()).total, 5);
    // Stored as text (`store_date_time_values_as_text`), so the server's
    // version comes back to the microsecond — what `_baseUpdatedAt` is
    // compared with.
    expect(todo.updatedAt.isAtSameMomentAs(updatedAt), isTrue);
    expect((await db.select(db.messages).getSingle()).channel, 'genel');
  });
}
