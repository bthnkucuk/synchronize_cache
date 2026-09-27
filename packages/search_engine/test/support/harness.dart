import 'package:drift/drift.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';
import 'package:test/test.dart';

import 'test_database.dart';
import 'test_database.drift.dart';

/// A configuration that never wakes the engine up on its own: the index
/// debounce is far longer than any test, so what a test sees is exactly what its own
/// `indexNow()` did. The backoff is zero so a failing document is due again
/// on the next call instead of after minutes.
const SearchConfig quiet = SearchConfig(
  indexDebounce: Duration(seconds: 30),
  backoffMin: Duration.zero,
  backoffMax: Duration.zero,
);

/// The registrations most tests use: a `Searchable` table whose kind is not
/// its table name, a table without a user column, and one wrapped in
/// `SearchableTable.of` with row callbacks.
List<SearchSource> allTables(TestDatabase db) => [
  db.notes,
  db.tags,
  articlesOf(db),
];

/// `Articles` knows nothing about searching; everything is said here.
SearchSource articlesOf(
  TestDatabase db, {
  String? Function(Article row)? title,
}) => SearchableTable.of(
  db.articles,
  kind: 'article',
  title: title ?? (Article row) => row.headline,
  description: (row) => row.body,
  include: (row) => !row.archived,
);

/// `notes` with its text somewhere else: the `content` callback reads the
/// child rows, and the dependency makes a change to one of them re-index the
/// note it belongs to.
SearchSource notesWithContent(
  TestDatabase db, {
  Future<String> Function(Note note)? content,
  bool dependsOnNodes = true,
  String? kind,
}) => SearchableTable.of(
  db.notes,
  kind: kind,
  content: content ?? ((Note note) => nodeTextOf(db, note)),
  dependsOn: dependsOnNodes
      ? [SearchDependency(db.noteNodes, parentId: db.noteNodes.noteId)]
      : const [],
);

/// What an app writes by hand: the text of a note, assembled from its rows.
Future<String> nodeTextOf(TestDatabase db, Note note) async {
  final nodes =
      await (db.select(db.noteNodes)
            ..where((t) => t.noteId.equals(note.id))
            ..orderBy([(t) => OrderingTerm(expression: t.id)]))
          .get();
  return nodes.map((node) => node.body).join(' ');
}

/// A clock a test moves by hand, so a backoff of hours costs no seconds.
///
/// It starts where the real clock is: the queue rows are stamped by a SQLite
/// trigger, which has no idea this clock exists, and "how long has this
/// document been failing" is measured against those stamps.
final class TestClock {
  DateTime _now = DateTime.now();

  DateTime now() => _now;

  void advance(Duration by) => _now = _now.add(by);
}

/// Builds an engine and disposes it when the test ends.
SearchEngine<TestDatabase> engineFor(
  TestDatabase db, {
  List<SearchSource>? tables,
  SearchConfig config = quiet,
  SearchTransport? transport,
  TestClock? clock,
}) {
  final engine = SearchEngine(
    db: db,
    tables: tables ?? allTables(db),
    config: config,
    transport: transport,
    clock: clock?.now,
  );
  addTearDown(engine.dispose);
  return engine;
}

/// Opens a database and closes it when the test ends.
TestDatabase openDatabase() {
  final db = TestDatabase();
  addTearDown(db.close);
  return db;
}

Future<void> putNote(
  TestDatabase db, {
  required String id,
  String userId = 'u1',
  String? title,
  String? description,
  String? projectId,
  DateTime? updatedAt,
  DateTime? deletedAt,
  DateTime? deletedAtLocal,
}) => db
    .into(db.notes)
    .insert(
      NotesCompanion.insert(
        id: id,
        userId: userId,
        title: Value(title),
        description: Value(description),
        projectId: Value(projectId),
        updatedAt: updatedAt ?? DateTime.utc(2026, 1, 1),
        deletedAt: Value(deletedAt),
        deletedAtLocal: Value(deletedAtLocal),
      ),
      // What a pull does with a row the server sent.
      mode: InsertMode.insertOrReplace,
    );

Future<void> putArticle(
  TestDatabase db, {
  required String id,
  String userId = 'u1',
  required String headline,
  String? body,
  bool archived = false,
}) => db
    .into(db.articles)
    .insert(
      ArticlesCompanion.insert(
        id: id,
        userId: userId,
        headline: headline,
        body: Value(body),
        archived: Value(archived),
      ),
      mode: InsertMode.insertOrReplace,
    );

Future<void> putNode(
  TestDatabase db, {
  required String id,
  required String noteId,
  String userId = 'u1',
  required String body,
}) => db
    .into(db.noteNodes)
    .insert(
      NoteNodesCompanion.insert(
        id: id,
        noteId: noteId,
        userId: userId,
        body: body,
      ),
      mode: InsertMode.insertOrReplace,
    );

Future<void> putTag(
  TestDatabase db, {
  required String id,
  required String label,
}) => db
    .into(db.tags)
    .insert(
      TagsCompanion.insert(id: id, label: label),
      mode: InsertMode.insertOrReplace,
    );

/// The ids the index returns for [query], in relevance order.
Future<List<String>> hits(
  SearchEngine<TestDatabase> search,
  String query, {
  String? userId,
  Set<String> kinds = const {},
  int limit = 100,
}) async {
  final results = await search.transport.search(
    SearchQuery(text: query, kinds: kinds.isEmpty ? null : kinds, limit: limit),
    userId: userId ?? search.userId!,
    kinds: [
      for (final kind in search.kinds)
        if (kinds.isEmpty || kinds.contains(kind)) kind,
    ],
  );
  return [for (final hit in results.hits) hit.id];
}

/// Collects what the engine says while a test drives it.
List<SearchEvent> recordEvents(SearchEngine<TestDatabase> search) {
  final events = <SearchEvent>[];
  final subscription = search.events.listen(events.add);
  addTearDown(subscription.cancel);
  return events;
}

/// Polls [condition] until it holds, instead of sleeping for a timer the
/// engine owns.
Future<void> eventually(
  Future<bool> Function() condition, {
  Duration timeout = const Duration(seconds: 5),
  String reason = 'the condition was never met',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail(reason);
}

/// The per-kind document tables that exist right now.
Future<List<String>> documentTables(TestDatabase db) async {
  final rows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        r"AND name LIKE 'global\_search\_\_%' ESCAPE '\' ORDER BY name",
      )
      .get();
  return [
    for (final row in rows)
      if (RegExp(r'^global_search__[A-Za-z0-9_]+__g\d+$')
          .hasMatch(row.read<String>('name')))
        row.read<String>('name'),
  ];
}

/// Everything still waiting in the queue, oldest first.
Future<List<SearchQueueRow>> queued(TestDatabase db) => (db.select(
  db.searchQueue,
)..orderBy([(t) => OrderingTerm(expression: t.seq)])).get();

/// The `search_engine__…` triggers of [db], with the rowid SQLite gave them:
/// a trigger that was dropped and created again has a new one, which is how
/// a test can tell "nothing changed" from "rewritten identically".
Future<List<({int rowid, String name, String sql})>> triggersOf(
  TestDatabase db,
) async {
  final rows = await db
      .customSelect(
        "SELECT rowid, name, sql FROM sqlite_master WHERE type = 'trigger' "
        'ORDER BY name',
      )
      .get();
  return [
    for (final row in rows)
      (
        rowid: row.read<int>('rowid'),
        name: row.read<String>('name'),
        sql: row.read<String>('sql'),
      ),
  ];
}
