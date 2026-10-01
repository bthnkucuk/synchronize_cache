# search_engine

Full-text search over the tables a Flutter app already has, kept up to date by
the database itself.

Declare which columns of which tables are searchable. SQLite triggers put every
insert, update and delete into a durable queue — whoever wrote it: your code, a
sync, raw SQL, another isolate — and the engine turns them into FTS5 documents
in batches. Nothing is polled, nothing is missed, and a row that cannot be
indexed does not hold up the rest. A pass starts when drift reports a write to a
registered table; a row written where drift does not see it — a
`customStatement`, a connection of its own — waits in the queue for the next
pass: the next write drift reports, or `indexNow()`.

The search side of [`offline_first_sync_drift`](../offline_first_sync_drift),
and shaped like it: one object, a queue with a retry budget, events, a config.

## Installation

```yaml
dependencies:
  search_engine: ^0.3.0
  drift: ^2.35.0
dev_dependencies:
  drift_dev: ^2.35.0
  build_runner: ^2.16.1
```

SQLite 3.45 or newer; see the Limitations in
[docs/search-engine.md](../../docs/search-engine.md).

## Quick start

```dart
// 1. Say what is searchable, next to the columns it is about.
class ProjectNotes extends Table with Searchable {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get projectId => text().nullable()();
  TextColumn get title => text().nullable()();
  TextColumn get description => text().nullable()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {userId, id};
  @override
  String get searchKind => 'notes';
  @override
  SearchText get searchText =>
      SearchText(title: title, description: description, scope: projectId);
}

// 2. One include, one mixin.
@DriftDatabase(
  include: {'package:search_engine/src/tables/search_tables.drift'},
  tables: [ProjectNotes],
)
class AppDatabase extends $AppDatabase with SearchDatabaseMixin { /* … */ }

// 3. One engine, for as long as the app lives.
final search = SearchEngine(db: db, tables: [db.projectNotes]);
search.followUser(auth.userIds);   // or await search.start(userId: uid);
                                   // no accounts at all: await search.start();
```

> **Build setup.** The include brings the package's tables into your database,
> so your app has to generate drift code in *modular* mode (`drift_dev:analyzer`
> + `drift_dev:modular` in `build.yaml`, the default `drift_dev` builder off).
> With the default monolithic builder your app would generate its own copy of
> the package's row classes, and the engine — which finds its tables by their
> generated types — would report "table not found". No `sqlite: modules:` entry
> is needed: the FTS5 tables are created by the engine at runtime. A complete
> `build.yaml` is in `example/docs_example/`.

In a widget. The stream is built once — a field or `initState`, never
`build`, which would start a new search on every frame:

```dart
late final _results = search.results(controller.textStream, kinds: const {'notes'});

@override
Widget build(BuildContext context) => StreamBuilder<SearchResults>(
  stream: _results,
  builder: (context, snapshot) {
    final results = snapshot.data;
    if (results == null) return const SizedBox.shrink();
    return ListView(
      children: [
        for (final group in results.groups) ...[
          ListTile(title: Text('${group.kind} (${group.total})')),
          for (final hit in group.hits)
            ListTile(
              title: Text.rich(
                TextSpan(
                  children: [
                    for (final segment in hit.title)
                      TextSpan(
                        text: segment.text,
                        style: segment.isMatch
                            ? const TextStyle(fontWeight: FontWeight.bold)
                            : null,
                      ),
                  ],
                ),
              ),
              subtitle: Text(hit.plainSnippet),
              onTap: () async {
                final note = await search.rowOf<Note>(hit);
                if (note != null) openNote(note);
              },
            ),
        ],
      ],
    );
  },
);
```

`results` debounces, drops the answer of a query the user has typed past, and
answers an empty field with empty results at once. The list of the last thing
typed then stays live: a document indexed while the reader is looking at it
appears in it, which is what a bulk load looks like when it is working. It
follows the signed-in user, like `followUser` does: it can be built before
sign-in and stay on screen across a switch, and answers for whoever is signed
in — with no hits while nobody is. For one-off searches there are
`search(SearchQuery)` and `watch(SearchQuery)`. `search` and `scopesOf`, asked
once, need a signed-in user and throw a `StateError` without one; `watch`
follows the user like `results`.

A query whose every word is shorter than three characters is not run at all —
empty groups with `SearchResults.tooShort`, nothing read — because three is
what a trigram index holds, and a field that answered the first two keystrokes
from somewhere else would change its mind at the third. An app whose words are
shorter than that (Chinese, Japanese) sets `SearchConfig.minQueryLength: 1` and
gets a `LIKE` over titles and descriptions for those queries instead.

Every word of a query has to be in a hit, anywhere inside its text. Text in
double quotes is one phrase — `"new york"` finds "New York city", not "York is
new" — the punctuation that closes a word is not searched for (`york,` is
`york`), and an apostrophe finds its typographic twin: `don't` finds the
`don’t` an iPhone types.

## Filtering by scope

A `SearchText.scope` — a project, a folder, a channel — narrows a search to
its rows, and `SearchQuery.scopes` to the rows of any of several; a kind
without a scope column has nothing in any scope. The scopes to offer come
from the index itself — `scopesOf(kind)`, or `watchScopesOf(kind)` for a row
of chips that keeps up — and `#tags` typed into the field can pick them too:

```dart
final channels = await search.scopesOf('messages');  // ['destek', 'duyurular']
final typed = parseScopeTags('#destek sunucu', channels);
final results = await search.search(SearchQuery(
  text: typed.text,                                  // 'sunucu'
  scopes: {...picked, ...typed.scopes},              // chips, and 'destek'
));
```

## Text that is not in the row

Child rows, a file on a CDN, anything the app can produce:

```dart
SearchableTable.of(
  db.projectNotes,
  content: (note) => noteText(db, note),
  dependsOn: [SearchDependency(db.noteNodes, parentId: db.noteNodes.noteId)],
);

/// The app composes "load" and "parse" itself — three lines, and no error is
/// swallowed: the engine has to see them to retry or to give up.
Future<String> noteText(AppDatabase db, Note note) async {
  final nodes = await (db.select(db.noteNodes)
        ..where((n) => n.noteId.equals(note.id)))
      .get();
  return nodes.map((node) => node.body).join(' ');
}

Future<String> transcript(Uri url) async {
  try {
    final body = await httpClient.read(url);
    return parse(body);
  } on http.ClientException catch (error) {
    // Nothing the row is to blame for: retried for free, and given up on
    // after SearchConfig.contentGiveUpAfter.
    throw SearchRetryLater('transcript $url', cause: error);
  }
}
```

The title and the description are searchable as soon as the row is written;
content arrives when it arrives. A failed fetch never withholds the document.
Errors that are not about the row (`TimeoutException`, `SearchRetryLater`, or
whatever `SearchConfig.isTransient` accepts) cost no attempt; everything else
brings the document closer to `getStuckDocuments()`. A callback that has not
answered within `SearchConfig.contentTimeout` (a minute) has failed with a
`TimeoutException`, and a sign-out never waits for one: what it returns after
the user has gone is not written.

Content is written as the callbacks answer, a chunk per transaction —
`SearchConfig.contentWriteChunk` texts, or fewer once they hold
`contentWriteChunkBytes` together — so a batch of big attachments is never
held in memory all at once. `SearchConfig.maxContentLength` is the one knob that bounds the
size of the index: longer texts are cut before they are written, and what is
cut off is not found.

## Letters the index does not fold

The tokenizer folds accents: `sehir` finds `şehir`, `cagri` finds `ÇAĞRI`, and
the highlight still reads `şehir`. Letters that are their own letter — `ı`,
`ß`, `ø`, `đ`, `ά`, `ё` — are not folded by anyone, so the query side carries
them:

```dart
SearchConfig(
  foldings: {SearchFolding.turkish, SearchFolding.german},
  // The long tail of Latin letters, from the `diacritic` package.
  queryVariants: (term) => [removeDiacritics(term)],
);
```

A query that already contains a special letter always tries the plain form as
well; the configured foldings are what let `igdir` find `Iğdır`.

## Bulk work, maintenance, migrations

```dart
await search.withoutIndexing(() => importer.run());   // triggers keep queueing
await search.optimize();                              // when the device is idle
final broken = await search.verify();                 // and rebuilds what is
await search.rebuild(kinds: {'notes'});               // damaged
await search.clear(userId: uid);                      // a sign-out that wipes
```

A rebuild is built beside the live index and swapped in one transaction, so a
search keeps answering with everything it had — and a search that is running
while the swap happens is never caught by it. A pass merges what it left in
pieces by itself (`SearchConfig.maxSegments`); `optimize()` is for an index
that has been edited for a long time, and after a fresh load it gains nothing
measurable. `clear(userId:)` leaves the
shared documents of tables without a user column alone — those are indexed
under `''`, and `clear(userId: '')` is what removes them; it needs no `start()`
first.

A damaged index table is its user's alone: another user's `start()`, passes
and searches do not touch it, and its user's first search names the kind
(`SearchResults.failedKinds`) and wakes the pass that builds it again.
`simulateDamage(kind)` shows that path in a lab or a test without damaging
anything. To wipe the index, use `clear(userId:)` or `resetSearchSchema(m)` —
never delete the rows of FTS5's shadow tables (`…_data`, `…_idx`): that *is*
damage.

A host database upgrades in one line — the index is derived data:

```dart
@override
MigrationStrategy get migration => MigrationStrategy(
  onUpgrade: (m, from, to) async {
    // 4: the first schemaVersion of your app on search_engine 0.3 — your
    // number, not the package's
    if (from < 4) await resetSearchSchema(m);   // coming from 0.2.x
  },
);
```

**Upgrading this package needs nothing.** `start()` compares its own four
tables with what the version in the app declares and builds them again when a
release changed their layout — they hold nothing that is not derived from your
rows. What you get is one `RebuildStarted(…, storageVersion)` and a backfill;
what you do not get is every document write failing because a database created
by last month's version still has last month's key. `resetSearchSchema(m)`
stays for hosts that would rather do it inside their own migration, at a
moment they choose.

```dart
await search.start(userId: uid);
// Events are a stream, and this one is decided inside start(): an app that
// awaits it can only read the fact, not hear it.
if (search.lastRebuild?.reason == RebuildReason.storageVersion) showReindexing();
```

## Coming from 0.2.x

The old API is gone, not deprecated.

| 0.2.x | 0.3.0 |
|---|---|
| `searchableTable(kind:, watch:, idOf:, toJson:, …)` | a table `with Searchable`, or `SearchableTable.of(db.table, …)` |
| `SearchIndexer(…)` + `refreshAll()` | nothing: triggers queue every write, `SearchEngine.start()` does the rest |
| `addSearchItems(…)` / `processPendingItems(…)` | nothing; `indexNow()` when you need the index to be current |
| `SearchContentLoader` / `SearchContentParser` / `JsonTextContentParser` | `content: (row) async => …` — the app composes load and parse |
| `SearchEngine(normalizer: …)` | nothing: the tokenizer folds accents; `SearchConfig.foldings` for the rest |
| `SearchEngine(errorHandler: …)` | `engine.events` (`DocumentFailedEvent`, `IndexingErrorEvent`) |
| `db.watchSearchGlobal(query:, userId:, …)` | `engine.watch(SearchQuery(text: …))` / `results(stream)` |
| `GlobalSearch` (hit, with `hl*` marker strings) | `SearchHit` with `List<SearchSegment>` |
| `pending_search_items`, `search_index_cursors` | `search_queue`, `search_state`, `search_index` — `resetSearchSchema(m)` |
| `global_search` (one FTS5 table) | one table per kind and user, created and swapped by the engine |

## Documentation

[docs/search-engine.md](../../docs/search-engine.md) — lifecycle, how indexing
works, failure handling, rebuilds, the query API, events, every configuration
field, and a **Limitations** chapter that says what this cannot do.
