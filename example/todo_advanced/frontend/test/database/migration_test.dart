import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/database/database.dart';

import '../helpers/search_harness.dart';

const _dateTimeColumns = [
  'updated_at',
  'deleted_at',
  'deleted_at_local',
  'due_date',
];

/// Everything schema version 3 added. A replica of a v2 database must not
/// contain any of it, or `onUpgrade` would try to create what is there.
const _addedInV3 = {'notes', 'app_settings'};

/// The Search lab, which schema version 4 added. A v3 replica has none of
/// it, and neither has its `notes` table an `attachment_url`.
const _addedInV4 = {
  'articles',
  'article_sections',
  'quotes',
  'messages',
  'idx_articles_updated_at',
  'idx_article_sections_article',
  'idx_messages_channel',
};

/// Whether `search_engine` owns this table or index.
///
/// Matched by name rather than listed: v4 replaced the package's whole
/// schema, so a v3 replica gets [_searchSchemaV3] instead of any of it — and
/// a table the package adds later must not quietly end up in the replica.
bool _ownedBySearchEngine(String name) =>
    name.startsWith('search_') || name.startsWith('idx_search_');

/// The search schema as version 3 shipped it: one shared FTS5 table, a
/// pending queue, per-kind cursors, and a lookup table without `scope` or
/// `updated_at_ms`. Written out by hand because the package deleted all four
/// — and dropping them is exactly what the upgrade has to get right.
const _searchSchemaV3 = [
  'CREATE VIRTUAL TABLE "global_search" USING fts5(original_id UNINDEXED, '
      'kind UNINDEXED, user_id UNINDEXED, title, description, content, '
      'title_normalized, description_normalized, content_normalized, '
      "tokenize = 'trigram')",
  'CREATE TABLE "pending_search_items" ("id" TEXT NOT NULL, '
      '"kind" TEXT NOT NULL, "user_id" TEXT NOT NULL, "payload" TEXT NOT NULL, '
      '"queued_at" INTEGER NOT NULL, PRIMARY KEY ("id", "kind", "user_id"))',
  'CREATE INDEX idx_pending_search_items_user_id '
      'ON pending_search_items (user_id)',
  'CREATE TABLE "search_index_cursors" ("user_id" TEXT NOT NULL, '
      '"kind" TEXT NOT NULL, "last_updated_at" INTEGER NULL, '
      '"last_id" TEXT NULL, PRIMARY KEY ("user_id", "kind"))',
  'CREATE TABLE "search_lookup" ("original_id" TEXT NOT NULL, '
      '"kind" TEXT NOT NULL, "user_id" TEXT NOT NULL, '
      '"fts_rowid" INTEGER NOT NULL, '
      'PRIMARY KEY ("original_id", "kind", "user_id"))',
  'CREATE INDEX idx_search_lookup_user_kind ON search_lookup (user_id, kind)',
];

/// Every named object today's schema creates.
///
/// The document tables are not among them: v4 keeps one FTS5 table per kind,
/// created by the engine at runtime, so drift never declares them.
Future<List<({String name, String sql})>> _currentSchema() async {
  final current = AppDatabase(NativeDatabase.memory());
  final rows = await current
      .customSelect('SELECT name, sql FROM sqlite_master WHERE sql IS NOT NULL')
      .get();
  await current.close();

  return [
    for (final row in rows)
      (name: row.read<String>('name'), sql: row.read<String>('sql')),
  ];
}

/// The schema as version 3 created it.
Future<List<String>> _schemaV3() async => [
  for (final entity in await _currentSchema())
    if (!_addedInV4.contains(entity.name) && !_ownedBySearchEngine(entity.name))
      if (entity.name == 'notes')
        entity.sql.replaceFirst(', "attachment_url" TEXT NULL', '')
      else
        entity.sql,
  ..._searchSchemaV3,
];

/// The schema as version 2 created it: v3's, without notes, settings and any
/// search table at all.
Future<List<String>> _schemaV2() async => [
  for (final entity in await _currentSchema())
    if (!_addedInV4.contains(entity.name) &&
        !_addedInV3.contains(entity.name) &&
        !_ownedBySearchEngine(entity.name))
      entity.sql,
];

/// The schema as version 1 created it: v2's, except that the DateTime columns
/// of `todos` were INTEGER unix seconds.
Future<List<String>> _schemaV1() async {
  return [
    for (final sql in await _schemaV2())
      if (sql.contains('CREATE TABLE IF NOT EXISTS "todos"') ||
          sql.contains('CREATE TABLE "todos"'))
        _dateTimeColumns.fold(
          sql,
          (statement, column) => statement.replaceFirst(
            RegExp('"$column" TEXT'),
            '"$column" INTEGER',
          ),
        )
      else
        sql,
  ];
}

/// Opens a database on top of [statements], pretending it was written by
/// schema version [userVersion].
AppDatabase _databaseFrom(
  List<String> statements,
  int userVersion, {
  void Function(dynamic raw)? seed,
}) {
  return AppDatabase(
    NativeDatabase.memory(
      setup: (raw) {
        statements.forEach(raw.execute);
        seed?.call(raw);
        raw.execute('PRAGMA user_version = $userVersion');
      },
    ),
  );
}

/// The names of every table in [db].
Future<Set<String>> _tables(AppDatabase db) async {
  final rows = await db
      .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
      .get();
  return {for (final row in rows) row.read<String>('name')};
}

void main() {
  test(
    'v1 → v4 converts unix-second DateTime columns to ISO-8601 text',
    () async {
      final statements = await _schemaV1();
      expect(
        statements.where((sql) => sql.contains('"updated_at" INTEGER')),
        hasLength(1),
        reason: 'the v1 replica must really use INTEGER DateTime columns',
      );

      final updatedAt = DateTime.utc(2026, 9, 19, 18, 17, 8);
      final dueDate = DateTime.utc(2026, 10, 1, 9, 30);

      final db = _databaseFrom(
        statements,
        1,
        seed: (raw) => raw.execute(
          'INSERT INTO todos '
          '(id, title, description, completed, priority, due_date, '
          'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [
            'todo-1',
            'Written by v1',
            null,
            0,
            2,
            dueDate.millisecondsSinceEpoch ~/ 1000,
            updatedAt.millisecondsSinceEpoch ~/ 1000,
          ],
        ),
      );
      addTearDown(db.close);

      final todo = await db.select(db.todos).getSingle();

      expect(todo.title, 'Written by v1');
      expect(todo.updatedAt.isAtSameMomentAs(updatedAt), isTrue);
      expect(todo.dueDate!.isAtSameMomentAs(dueDate), isTrue);
      expect(todo.deletedAt, isNull);

      final stored = await db
          .customSelect('SELECT typeof(updated_at) AS t, updated_at FROM todos')
          .getSingle();
      expect(stored.read<String>('t'), 'text');
      expect(stored.read<String>('updated_at'), '2026-09-19T18:17:08.000Z');
    },
  );

  test('a DateTime written by v2 keeps its milliseconds', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final precise = DateTime.utc(2026, 9, 19, 18, 17, 8, 281);

    await db
        .into(db.todos)
        .insert(
          Todo(id: 'todo-1', title: 'T', updatedAt: precise).toInsertable(),
        );

    final todo = await db.select(db.todos).getSingle();
    expect(todo.updatedAt, precise);
  });

  group('v2 → v4', () {
    // Every browser that ran this app a year ago holds a v2 database. If this
    // upgrade throws, the app does not start for them at all.
    test('creates notes, settings and every search table in place', () async {
      final statements = await _schemaV2();
      expect(
        statements.where((sql) => sql.contains('"notes"')),
        isEmpty,
        reason: 'the v2 replica must not already contain v3 tables',
      );

      final updatedAt = DateTime.utc(2026, 9, 19, 18, 17, 8, 281);
      final db = _databaseFrom(
        statements,
        2,
        seed: (raw) => raw.execute(
          'INSERT INTO todos (id, title, completed, priority, updated_at) '
          'VALUES (?, ?, ?, ?, ?)',
          ['todo-1', 'Written by v2', 0, 2, updatedAt.toIso8601String()],
        ),
      );
      addTearDown(db.close);

      // The old data survives untouched.
      final todo = await db.select(db.todos).getSingle();
      expect(todo.title, 'Written by v2');
      expect(todo.updatedAt, updatedAt);

      // The new tables are usable.
      await db
          .into(db.notes)
          .insert(
            Note(
              id: 'note-1',
              title: 'Written after the upgrade',
              attachmentUrl: 'http://example.test/attachments/note-1',
              updatedAt: updatedAt,
            ).toInsertable(),
          );
      expect(
        (await db.select(db.notes).getSingle()).attachmentUrl,
        'http://example.test/attachments/note-1',
      );

      await db
          .into(db.appSettings)
          .insert(AppSettingsCompanion.insert(key: 'k', value: 'v'));
      expect((await db.select(db.appSettings).getSingle()).value, 'v');

      expect(await db.select(db.searchQueue).get(), isEmpty);
      expect(await db.select(db.searchState).get(), isEmpty);
      expect(await db.select(db.searchLookup).get(), isEmpty);
      expect(await db.select(db.searchIndex).get(), isEmpty);
    });
  });

  group('v3 → v4', () {
    /// A v3 database with one todo and one note in it.
    AppDatabase v3({required List<String> statements}) => _databaseFrom(
      statements,
      3,
      seed: (raw) {
        raw
          ..execute(
            'INSERT INTO todos (id, title, completed, priority, updated_at) '
            'VALUES (?, ?, ?, ?, ?)',
            ['todo-1', 'Harbour inspection', 0, 2, '2026-09-19T18:17:08.281Z'],
          )
          ..execute(
            'INSERT INTO notes (id, title, body, pinned, updated_at) '
            'VALUES (?, ?, ?, ?, ?)',
            [
              'note-1',
              'Işık Raporu',
              'çalışma notları',
              0,
              '2026-09-19T18:17:08.281Z',
            ],
          )
          // Something in the old queue, to prove the table really goes.
          ..execute(
            'INSERT INTO pending_search_items '
            '(id, kind, user_id, payload, queued_at) VALUES (?, ?, ?, ?, ?)',
            ['todo-1', 'todos', 'local', '{}', 0],
          );
      },
    );

    test('adds the note column and the Search lab tables', () async {
      final statements = await _schemaV3();
      expect(
        statements.where((sql) => sql.contains('attachment_url')),
        isEmpty,
        reason: 'the v3 replica must not already have the new column',
      );

      final db = v3(statements: statements);
      addTearDown(db.close);

      final note = await db.select(db.notes).getSingle();
      expect(note.title, 'Işık Raporu');
      expect(note.attachmentUrl, isNull);

      await db
          .into(db.articles)
          .insert(
            ArticlesCompanion.insert(
              id: 'a1',
              title: 'Granite',
              updatedAt: DateTime.utc(2026),
            ),
          );
      expect((await db.select(db.articles).getSingle()).title, 'Granite');
      expect(await db.select(db.quotes).get(), isEmpty);
      expect(await db.select(db.messages).get(), isEmpty);
    });

    test('drops the tables the old search engine owned', () async {
      final db = v3(statements: await _schemaV3());
      addTearDown(db.close);

      // Force the migration to run.
      await db.select(db.todos).get();

      final tables = await _tables(db);
      expect(tables, isNot(contains('pending_search_items')));
      expect(tables, isNot(contains('search_index_cursors')));
      // v4 keeps one FTS5 table per kind instead of one shared one, so the
      // old table has to go with the rest.
      expect(tables, isNot(contains('global_search')));
      expect(
        tables,
        containsAll(['search_queue', 'search_state', 'search_index']),
      );

      // The lookup table was recreated with the two columns v4 added.
      final lookup = await db
          .customSelect("SELECT name FROM pragma_table_info('search_lookup')")
          .get();
      expect({
        for (final row in lookup) row.read<String>('name'),
      }, containsAll(['scope', 'updated_at_ms']));
    });

    test('ends with an index that finds the rows that were there', () async {
      final db = v3(statements: await _schemaV3());
      addTearDown(db.close);
      final search = createTestSearch(db);
      addTearDown(search.dispose);

      await search.start();
      final stats = await search.indexNow();

      expect(stats.indexed, 2, reason: 'the todo and the note were backfilled');
      expect(await hitIds(search, 'Harbour'), ['todo-1']);
      // And the folding still works on a row written before the upgrade.
      expect(await hitIds(search, 'isik'), ['note-1']);
    });

    test('leaves the database at the current schema version', () async {
      final db = v3(statements: await _schemaV3());
      addTearDown(db.close);

      await db.select(db.todos).get();

      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), db.schemaVersion);
      expect(db.schemaVersion, 4);
    });
  });
}
