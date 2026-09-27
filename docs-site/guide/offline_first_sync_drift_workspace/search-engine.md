---
sidebar_position: 12
---
# SearchEngine: Indexing and Querying

## Overview

`SearchEngine` keeps a full-text index of the tables an app already has. It is
the search-side counterpart of `SyncEngine`: one object, a durable queue with a
retry budget, events, a configuration.

- SQLite triggers queue every insert, update and delete of a registered table
- a drain turns queued rows into FTS5 documents in batches, two passes each
- one FTS5 table per kind and user, so a search of one kind reads one kind
- failures are per document: one bad row never blocks the others
- `search`, `watch` and `results(stream)` answer grouped, ranked, highlighted

---

## Lifecycle

```
SearchEngine(db:, tables:, config:)   // validates the registration
        │
        ▼
start(userId:)  ──►  triggers reconciled ──► index tables prepared
        │                                         │
        │                                    backfill: what this user
        │                                    has never had indexed
        ▼
   wake-ups: a write (debounced), a backoff timer, indexNow()
        │
        ▼
     drain  ──►  pass 1 (text) ──► pass 2 (content) ──► swap a finished rebuild
        │
        ▼
stop()      // triggers stay, the queue keeps filling
dispose()   // every call afterwards throws
```

`followUser(Stream<String?>)` does `start`/`stop` for you: requests are applied
in order, the same user twice is one start, two that arrive together start only
the later one, and a `start` that fails becomes an `IndexingErrorEvent`.

An app without accounts calls `start()`: the user id defaults to `''`, the
scope of every row without an owner — the rows of a table without a user
column, and those whose user column is null or empty.

---

## Registration

A table says what is searchable next to the columns it is about:

```dart
class ProjectNotes extends Table with SyncColumns, Searchable {
  @override String get searchKind => 'notes';          // default: the SQL name
  @override SearchText get searchText =>
      SearchText(title: title, description: description, scope: projectId);
}
```

Conventions, all overridable in the mixin: the id column is `id`, the user
column is `user_id` (when the table has one — otherwise its documents are
shared by every user), a row is deleted while `deleted_at` or
`deleted_at_local` is not null, and `updated_at` is stored with the document
for sorting.

`SearchableTable.of(db.table, …)` adds what cannot live in a table class:
`kind`, row callbacks (`title`, `description`, `scope`, `include`), `content`
and `dependsOn`. It inherits everything the table already declares.

The constructor throws an `ArgumentError` that says how to fix it when: the
database lacks `SearchDatabaseMixin`, two tables share a kind, one table is
registered twice, a kind is not `[A-Za-z0-9_]+` (it becomes part of a table
name), the id column is missing or is not text, or a `SearchText` column
belongs to another table.

---

### Build setup

The `.drift` include brings the package's tables into the host database, which
means the host generates drift code in **modular** mode: `drift_dev:analyzer` +
`drift_dev:modular` enabled in `build.yaml`, the default `drift_dev` builder
disabled. The monolithic builder would generate the host its own copy of the
package's row classes; the engine finds its tables by their generated types
(`TableInfo<SearchLookup, SearchLookupData>`), so with two classes of that name
it finds nothing and reports "table not found". No `sqlite: modules:` entry is
needed — the FTS5 tables are created by the engine at runtime, one per kind and user, and
the include declares only regular tables. `example/todo_advanced/frontend/
build.yaml` is a complete configuration.

## How indexing works

**Triggers.** `start()` writes three triggers per table
(`search_engine__<table>__{ai,au,ad}`) and three per dependency
(`search_engine__<child>__to__<parent>__{ai,au,ad}`), and drops the ones that
are stale. They insert `(kind, entity_id, user_id)` into `search_queue` with a
new `seq`. For a table whose documents come from its columns alone, the UPDATE
trigger is gated with a `WHEN` on those columns: touching an unrelated column
queues nothing.

**Queue.** One row per `(kind, entity_id, user_id)`: a row that changes ten
times before the engine gets to it is indexed once. `seq` strictly increases
while a row is queued, which is what makes the drain safe.

**Bookkeeping.** A batch is read through the index on `seq`, in the order it
is taken, and reading stops at the batch size: taking the next batch costs the
batch, not the queue (0.5 ms instead of 8.8 ms at 100,000 queued rows, where
the planner's own choice read and sorted the whole kind every time). What is
left of a pass is counted when it starts, when it has done all it knew of,
and otherwise at most every `progressInterval` — not before every batch.

**Pass 1 — text.** A batch is read with one query per kind, every document is
built in its own try/catch *before* anything is written, and the whole batch is
written in one transaction. The queue row is deleted in that same transaction,
and only while it still carries the `seq` that was read — a row that changed
while it was being indexed stays queued.

**Pass 2 — content.** Kinds with a `content` callback keep their queue row
(`content_pending`) after pass 1, so the title is searchable at once. The
callbacks run outside any transaction, at most `contentConcurrency` at a time,
and what they return is written as it arrives, `contentWriteChunk` texts per
transaction, guarded by the same `seq` — a batch of big attachments is never
held in memory at once. `maxContentLength` cuts a text before it is written.

**Backfill.** The first `start()` of a user queues every row of every kind with
one `INSERT … SELECT` per kind.

---

### Bulk imports

Writing tens of thousands of rows is work for a background isolate. drift's
`computeWithDatabase` runs a function on a short-lived isolate with a second
instance of your database class on the same connection; that is what a
constructor like the example's `AppDatabase([QueryExecutor? executor])` is
for:

```dart
await search.withoutIndexing(() => db.computeWithDatabase(
  connect: AppDatabase.new,
  computation: (db) => db.batch((b) => b.insertAll(db.notes, rows)),
));
```

The triggers queue every row the isolate writes, and the engine indexes them
in one pass once `withoutIndexing` returns. The web has no isolates: there,
write a few hundred rows per transaction and `await Future<void>.delayed(
Duration.zero)` between batches, as the Search lab does, so the page keeps
drawing.

## Failures and stuck documents

| What failed | Cost | Event |
|---|---|---|
| building or writing a document | one attempt | `DocumentFailedEvent(stage: build\|write)` |
| a `content` callback, for a reason the row is to blame for | one attempt | `DocumentFailedEvent(stage: content)` |
| a `content` callback, for a reason it is not (`TimeoutException`, `SearchRetryLater`, `isTransient`) | none, until `contentGiveUpAfter` | `DocumentFailedEvent(isEnvironmental: true)` |

After `maxTryCount` attempts a document is **stuck**: it is not tried again
until the row changes or the app asks.

```dart
final stuck = await search.getStuckDocuments();      // kind, id, tryCount, lastError
await search.retryStuckDocuments(kinds: {'notes'});  // a fresh budget, due now
await search.dropStuckDocuments();                   // give up; the index is left as it is
```

A pass reports at most `maxFailureEventsPerDrain` failures one by one and then
one `IndexingFailuresSuppressed(count)`; `IndexStats.failed` counts them all.

---

## Rebuilds and versions

A rebuild is built **beside** the live index, in the next generation of the
kind's table, and swapped in one transaction. A search therefore never falls
into a hole, and never sees a half-built index either: the documents of the
two generations are separate rows, so the live one keeps answering with
everything it had until the moment of the swap.

Writes made while a rebuild runs land in the new table and become visible at
the swap — an edit, and a delete in the same way: a row deleted in the
meantime is still found until the swap, and gone afterwards.

The swap happens once every queued row of the kind has been **tried** once,
not once every row has succeeded. A row that fails — a `content` behind a URL
that is down, a row that cannot be read — would otherwise hold its whole kind
on the old generation for as long as it kept failing, which may be for ever.
It stays queued, is retried on the usual backoff, and is written into the new
live generation when a retry works; if it runs out of attempts it becomes one
of `getStuckDocuments()`.

| Trigger | `RebuildStarted.reason` |
|---|---|
| the first `start()` of a user for a kind | `firstStart` |
| `SearchConfig.indexVersion` differs from what the documents were built with | `indexVersion` |
| a new version of the package writes its tables differently | `storageVersion` |
| `rebuild({kinds})` | `manual` |

`start()` also checks the package's own four tables against what the version
in the app declares — the columns, the primary key, the indexes — and builds
them again when they differ or one is missing. Upgrading the package therefore
needs no migration in the host: these tables are derived data, and the
alternative to noticing is SQLite rejecting every document write in an app
that did nothing but change a dependency. The app hears one
`RebuildStarted(…, storageVersion)`; its own tables are not touched.
`resetSearchSchema(m)` is still there for a host that would rather do it in its
own migration, and is still the right call when coming from 0.2.x, where the
host's own drift schema changes with it.

An interrupted rebuild leaves the old index answering; the next `start()`
throws the half-written table away and begins again. A rebuild is one
user's: it builds the signed-in user's documents again — and, for tables
without a user column, the shared ones — in a table beside the live one.
Other users' documents live in tables of their own and are not touched; an
interrupted rebuild of theirs is abandoned at the next `start()`, their live
table answering on.

`clear(userId:)` removes one user's documents, queue rows and state (a sign-out
that wipes the account, or the hand-off from an anonymous user to a real one).
The documents go as tables, so it costs the same for a million as for ten.
The shared documents of tables without a user column are indexed under `''` and
belong to everybody, so they survive it; `clear(userId: '')` is what removes
those, and the next `start()` indexes them again. It works on an engine that
was never started — a sign-out can be the first thing an app asks for, so it
prepares (and repairs) the storage it is about to clear itself.

---

## Querying

```dart
final results = await search.search(const SearchQuery(
  text: 'rhubarb',
  kinds: {'notes'},        // null: every registered kind
  scope: 'project-7',      // the SearchText.scope of the row
  sort: SearchSort.relevance,
  limit: 20,               // per kind
));

for (final group in results.groups) {
  print('${group.kind}: ${group.total}');
  for (final hit in group.hits) print(hit.plainTitle);
}
```

- **Groups** come in registration order, each with the number of matches of
  that kind; `limit`/`offset` page one kind at a time.
- **Ranking** is `SearchConfig.weights` (title 10, description 4, content 1)
  and then `updated_at` desc. `SearchSort.recency` orders by `updated_at`.
- **Segments**: `hit.title`, `hit.description` and `hit.snippet` are
  `List<SearchSegment>` — text and `isMatch`. No markup to escape or parse.
  The marks are made in Dart on the page's text, folded the way the
  tokenizer folds it, not by FTS5's `highlight()`: asked about twenty rows,
  FTS5 walks the whole match again for each of them. The snippet is a window
  of about `snippetTokens` characters around the first match in the content,
  empty when the content did not match.
- **`rowsOf(hits)`** reads the rows behind a page with one query per kind;
  `rowOf(hit)` is the single-hit version.
- **`watch(query)`** re-runs when the index changes for the queried kinds,
  throttled by `watchThrottle`, always ending on the final state. While an
  indexing pass is writing it re-runs no more than once per
  `watchThrottleWhileIndexing` and once more the moment the pass is over: a
  search during a pass is slow, the pass has the database, and a list that
  re-ran a few times a second for a minute would slow the pass down for
  nobody.
- **A search is never caught by a rebuild.** Each kind resolves which
  generation is live and reads it inside one transaction, and the swap is a
  transaction too, so a search runs entirely before it or entirely after it —
  never against the table it has just dropped.
- **`results(Stream<String>)`** is the search field: debounce, latest wins,
  blank input answered at once — and so is a query below `minQueryLength`,
  since waiting out a debounce for an answer that needs no database would
  only make the field feel slow. The list of the last thing typed stays live —
  it follows the index like `watch` does, so a document written while the
  reader is looking at the results appears in them. Build the stream once (a
  field, or `initState`), not in `build`.
- **The text is passed on as it was typed**, spaces included: a trailing one
  asks for the word rather than words that begin with it. (A trigram index
  answers both the same way — a match may sit anywhere inside a word — so it
  takes a transport that tokenizes by word to tell them apart.)

Whatever a user types is text: quotes, `*`, `:`, `AND` and `NEAR(` are searched
for, not interpreted.

---

## Events

`engine.events` is a broadcast stream of a sealed `SearchEvent`:
`IndexingStarted(queued)`, `IndexingProgress(done, total)` (once per batch),
`IndexingCompleted(stats, took)`, `IndexingErrorEvent(error, stackTrace)`,
`DocumentFailedEvent(…)`, `IndexingFailuresSuppressed(count)` and
`RebuildStarted(kinds, reason, at)`. A pass with nothing to do says nothing.
`total` is counted when the pass starts, when it has done all it knew of, and
at most every `progressInterval` in between, so a row written during the pass
reaches it at the next count; the last event of a pass that ran to its end
has `done == total`.

A stream says nothing about what happened before anyone listened, and an app
that awaits `start()` before its first frame misses exactly the event it wants:
the rebuild that start decided on (a repaired storage, a bumped
`indexVersion`). `engine.lastRebuild` is that event, kept — `reason`, `kinds`
and `at`.

`watchIndexState()` gives `IndexState(documents, queued, stuck, contentPending,
isIndexing, isPaused)` for a status line, and follows the signed-in user. It is
throttled like `watch`: while a pass writes, the numbers are read at most once
per `watchThrottle` (one pass over the queue each time) and always once more
after the last write; a pass starting or ending, and a pause, show at once.

---

## Configuration

| Field | Default | What it does |
|---|---|---|
| `foldings` | `{}` | Letters the tokenizer does not fold (`SearchFolding.turkish`, `.german`, `.nordic`, `.polish`, `.southSlavic`, `.icelandic`, `.french`, `.greek`, `.cyrillic`) |
| `queryVariants` | `null` | More spellings of a query word, from the app |
| `indexDebounce` | 250 ms | How long a write waits for more writes before a pass starts (the search field's delay is `results(debounce:)`) |
| `batchSize` | 200 | Queued rows per batch |
| `progressInterval` | 500 ms | How often a pass counts again what is left, for `IndexingProgress.total` |
| `maxTryCount` | 5 | Attempts before a document is stuck |
| `indexVersion` | 1 | Bump it when what goes into a document changes |
| `backoffMin` / `backoffMax` | 2 s / 5 min | Wait between attempts of a failed document |
| `contentConcurrency` | 3 | `content` callbacks in flight at once |
| `contentGiveUpAfter` | 7 days | When a content that keeps failing for free is parked |
| `contentWriteChunk` | 20 | `content` texts written per transaction, as they arrive |
| `maxContentLength` | `null` | Longest `content` kept, in UTF-16 code units; longer texts are cut before they are written. The knob that bounds the index when attachments are big |
| `isTransient` | `null` | Which errors of a callback cost no attempt |
| `snippetTokens` | 32 | How much of the content a snippet shows around its first match, in trigram tokens — about as many characters, plus two |
| `minQueryLength` | 3 | The shortest word worth searching for; below it a query is not run (`tooShort`). Lower it for CJK, which turns the `LIKE` fallback on |
| `weights` | `(10, 4, 1)` | What a match is worth in title, description, content |
| `watchThrottle` | 300 ms | How often a `watch` or `watchIndexState()` may re-run while the index is written |
| `watchThrottleWhileIndexing` | 2 s | How often a `watch` may re-run while a pass is writing; once more when the pass is over |
| `maxSegments` | 32 | Pieces a table may be in before the engine merges it after a pass — a table in many pieces answers slowly |
| `maxFailureEventsPerDrain` | 100 | Failures reported one by one before a summary |

---

## Limitations

- **Trigram, not words.** A match may sit anywhere inside a word, which is what
  makes search-as-you-type work — and it means there is no stemming and no
  typo tolerance. "run" does not find "ran".
- **Ranking is about where, not how rare.** Every three-character sequence is
  about as common as the next, so bm25's statistical half barely moves;
  `weights` and recency decide. Scores of different kinds come from different
  tables and are not comparable, which is why results are grouped.
- **Below `minQueryLength` (3) nothing is searched.** A word shorter than
  three characters cannot be in a trigram index: it is dropped from a query
  that has longer words too ("a meeting" searches for "meeting"), and a query
  made only of such words is not run at all — empty groups,
  `SearchResults.tooShort`, no statement executed. It is not "nothing found":
  a reader is still typing, and a field that answered these two keystrokes
  from somewhere else would change its mind at the third.
- **CJK apps opt in.** Where two characters are a whole word, set
  `SearchConfig.minQueryLength: 1`. Those queries are then answered by a
  `LIKE` over the titles and descriptions of each kind, newest first, with
  `usedFallback` set: exact characters, no folding, no content, and a scan
  rather than an index lookup.
- **Content beyond `maxContentLength` is not searched.** An app that sets it
  trades the tail of long texts for an index of bounded size.
- **Triggers cost something on mass writes.** A wipe of 50,000 rows queues
  50,000 rows. Wrap bulk work in `withoutIndexing(() async {…})`: the triggers
  keep queueing, the drain waits, and one pass afterwards does the work once.
- **Edits during a rebuild** land in the table being built and appear at the
  swap, not before.
- **Tables without a user column** are indexed once, under `''`, into a
  shared table per kind, and their documents are searchable by everybody who
  uses the database. Every other document lives in a table of its kind *and
  user*: a search reads the user's table and the shared one, never another
  user's, so nobody's documents make anybody else's search slower and
  `clear(userId:)` is a `DROP TABLE`.
- **Marks follow the tokenizer's folding, with one gap.** The Dart-side
  marking folds text exactly as `trigram remove_diacritics 1` does (a test
  checks it against SQLite for every code point up to U+1FFF), except for
  accents written as separate combining marks (U+0300–U+036F), which the
  tokenizer drops and the marking keeps: such a word is found, but may not be
  marked.
- **SQLite 3.45 or newer** is required for `tokenize = 'trigram
  remove_diacritics 1'`. The pinned `sqlite3` package and the `sqlite3.wasm`
  this workspace ships are 3.53.4; a host that supplies its own older SQLite
  has to be upgraded.
