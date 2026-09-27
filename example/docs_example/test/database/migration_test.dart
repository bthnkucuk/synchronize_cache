// The user's database, checked against drift's dumps of every version in
// `drift_schemas/app_database/`: a new database has exactly today's schema,
// and a database of every earlier version is migrated into exactly that —
// table by table, index by index — with its rows kept.
//
// Version 1 is what phase 1 of the demo created on every device it ran on:
// the settings, the outbox, the search engine's tables. Version 2 adds the
// demo's kinds. A new version: see `AppDatabase.schemaVersion`.
import 'package:docs_example/database/database.dart';
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated_migrations/schema.dart';
import 'generated_migrations/schema_v1.dart' as v1;
import 'generated_migrations/schema_v2.dart' as v2;

void main() {
  late SchemaVerifier verifier;

  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('a new database has exactly the schema dumped for version 2', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await verifier.migrateAndValidate(db, 2);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 2);
  });

  test('version 1 is migrated into exactly the schema of version 2', () async {
    final db = AppDatabase(await verifier.startAt(1));
    addTearDown(db.close);

    await verifier.migrateAndValidate(db, 2);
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
    await verifier.migrateAndValidate(db, 2);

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

    final todo = await db.select(db.todos).getSingle();
    expect(todo.title, 'Water the plants');
    // Stored as text (`store_date_time_values_as_text`), so the server's
    // version comes back to the microsecond — what `_baseUpdatedAt` is
    // compared with.
    expect(todo.updatedAt.isAtSameMomentAs(updatedAt), isTrue);
    expect((await db.select(db.messages).getSingle()).channel, 'genel');
  });
}
