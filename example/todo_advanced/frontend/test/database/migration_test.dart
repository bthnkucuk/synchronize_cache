// The schema, checked against drift's dump of it: `drift_schemas/` holds
// what version 5 looks like, and a database the app creates has to be exactly
// that — table by table, index by index. There is no migration to test:
// nothing of this example is published, so the steps and dumps of the
// versions before this one are gone, and a database of one of them is built
// again from nothing.
//
// The first real migration: bump `schemaVersion`, write its step
// (`stepByStep`, once there are two versions), and regenerate, in `frontend/`:
//
//   dart run drift_dev schema dump lib/database/database.dart drift_schemas/
//   dart run drift_dev schema steps drift_schemas/ lib/database/database.steps.dart
//   dart run drift_dev schema generate --data-classes --companions \
//       drift_schemas/ test/generated_migrations/
//
// then add a `v5 → v6` test here on `verifier.startAt(5)`.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/database/database.dart';

import '../generated_migrations/schema.dart';

void main() {
  late SchemaVerifier verifier;

  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('a new database has exactly the schema drift_schemas/ dumped for '
      'version 5', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await verifier.migrateAndValidate(db, 5);
  });

  test('a new database is at version 5', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final version = await db.customSelect('PRAGMA user_version').getSingle();

    expect(version.read<int>('user_version'), equals(5));
    expect(db.schemaVersion, equals(5));
  });

  test('a database of an earlier version is built again from nothing, in '
      "today's shape", () async {
    final file = File(
      '${Directory.systemTemp.createTempSync('todo_advanced').path}/old.db',
    );
    addTearDown(() => file.parent.delete(recursive: true));
    // Today's tables with a row in them, stamped as version 4: what a build
    // from before the users feature left behind.
    final old = AppDatabase(NativeDatabase(file));
    await old
        .into(old.todos)
        .insert(
          TodosCompanion.insert(
            id: 'from-v4',
            title: 'a todo of the old build',
            updatedAt: DateTime.utc(2026),
          ),
        );
    await old.customStatement('PRAGMA user_version = 4');
    await old.close();

    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);

    await verifier.migrateAndValidate(db, 5);
    expect(await db.select(db.todos).get(), isEmpty, reason: 'built anew');
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), equals(5));
  });
}
