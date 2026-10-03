import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

/// The scratch database a run starts from is emptied of every table the
/// sync list writes. Tags, quotes and readings were left out once, which
/// only a database that outlives a run showed: in a browser the scratch
/// database persists between runs, and P38 — 1,200 tags pulled, the table
/// counted whole — found the previous runs' rows (the web lab run of
/// 2026-10-03).
void main() {
  test(
    'wipeScratchDatabase empties every table the sync list writes',
    () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final at = DateTime.utc(2026, 10, 3);
      await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(id: 'todo-1', title: 'A todo', updatedAt: at),
          );
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(id: 'note-1', title: 'A note', updatedAt: at),
          );
      await db
          .into(db.tags)
          .insert(
            TagsCompanion.insert(id: 'tag-1', name: 'work', updatedAt: at),
          );
      await db
          .into(db.quotes)
          .insert(
            QuotesCompanion.insert(
              id: 'quote-1',
              author: 'A',
              body: 'B',
              updatedAt: at,
            ),
          );
      await db
          .into(db.readings)
          .insert(
            ReadingsCompanion.insert(
              id: 'reading-1',
              sensor: 's',
              value: 1,
              takenAt: at,
              updatedAt: at,
            ),
          );

      await wipeScratchDatabase(db);

      for (final (name, table) in <(String, TableInfo<Table, Object?>)>[
        ('todos', db.todos),
        ('notes', db.notes),
        ('tags', db.tags),
        ('quotes', db.quotes),
        ('readings', db.readings),
      ]) {
        expect(await db.select(table).get(), isEmpty, reason: name);
      }
    },
  );
}
