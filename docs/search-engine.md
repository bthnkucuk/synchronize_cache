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
   wake-ups: a write drift reports (debounced), a backoff timer, indexNow()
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

`stop()` and a `start()` for another user end the pass that is running for
the user they leave: it writes what its batch has, and no document of that user
is written after they return. `dispose()` ends it the same way but returns at
once, so that batch may still be written afterwards: await `stop()` first when
nothing may be written any more — a database about to be closed. Its `content` callbacks are not
waited for — a callback may never answer, and a sign-out must not wait for a
server: what they return later is not written, and their documents stay queued
for that user's next start.

An app without accounts calls `start()`: the user id defaults to `''`, the
scope of every row without an owner — the rows of a table without a user
column, and those whose user column is null or empty.

`start()` returns once the triggers are in place and the backfill is queued,
not when the index is complete. `indexNow()` runs a pass at once —
`indexDebounce` ignored — and returns its `IndexStats`: what a test or a "the
sync has finished" hook awaits. It needs a signed-in user and throws a
`StateError` while indexing is paused. `pause()` and `resume()` are
`withoutIndexing` by hand: they nest, writes keep being queued, a pass that is
running ends at its next batch, and the last `resume()` wakes a pass
(`isPaused` says which). A pass starts when drift reports a write to a
registered table; a row written where drift does not see it — a
`customStatement`, a connection of its own — waits in the queue for the next
pass: the next write drift reports, or `indexNow()`.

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
the include declares only regular tables. `example/docs_example/build.yaml`
is a complete configuration.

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
written as one statement batch in one transaction. The queue rows are deleted
in that same transaction, and only while they still carry the `seq` that was
read — a row that changed while it was being indexed stays queued. On a device
the cost of indexing is not SQLite but the round trip to the isolate or worker
that runs it, once per statement: a document used to take four of them, a batch
of 200 now takes about five. A statement batch the database refuses is rolled
back and written again one document at a time, so the write that fails is that
row's failure and the rest commit.

**Rowids.** `search_lookup.id` is the document's rowid in its FTS5 table, and
the batch is written in rowid order: FTS5 keeps the terms of a transaction in
memory and writes them out as one segment when it commits, unless a rowid
arrives that is smaller than the one before it, which makes it write out what
it has first. In queue order a batch left one segment per document; in rowid
order it leaves one.

**Pass 2 — content.** Kinds with a `content` callback keep their queue row
(`content_pending`) after pass 1, so the title is searchable at once. The
callbacks run outside any transaction, at most `contentConcurrency` at a time,
and what they return is written as it arrives, a chunk per transaction —
`contentWriteChunk` texts, or fewer once they hold `contentWriteChunkBytes`
together — guarded by the same `seq`, so a batch of big attachments is never
held in memory at once. Every chunk is a commit, and every commit costs FTS5 a
segment, which is why a chunk is two hundred texts and not twenty.
`maxContentLength` cuts a text before it is written. A callback gets
`contentTimeout` (a minute) to answer; one that takes longer has failed with a
`TimeoutException`, which costs no attempt. Without it, one request on a socket
that went silent would hold its batch — and every title written after it,
which waits for the batch — for good.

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
| a `content` callback, for a reason it is not (`TimeoutException` — a callback slower than `contentTimeout` is one —, `SearchRetryLater`, `isTransient`) | none, until `contentGiveUpAfter` | `DocumentFailedEvent(isEnvironmental: true)` |

After `maxTryCount` attempts a document is **stuck**: it is not tried again
until the row changes or the app asks.

```dart
final stuck = await search.getStuckDocuments();      // kind, id, tryCount, lastError
await search.retryStuckDocuments(kinds: {'notes'});  // a fresh budget, due now
await search.dropStuckDocuments();                   // give up; the index is left as it is
```

A pass reports at most `maxFailureEventsPerDrain` failures one by one and then
one `IndexingFailuresSuppressed(suppressed)`; `IndexStats.failed` counts them all.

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
| `verify()` found a kind damaged — called by the app, or by the engine after a search could not read the kind | `manual` |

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

### Damage, and wiping a database

A damaged index table is **its user's problem, and nobody else's.** The
tables are one per kind and user, and a user's `start()`, `clear()`, passes
and searches touch their own tables and the shared ones only: `start()` makes
sure every user's table exists but writes into none that is there already,
and `optimize()` passes over a table SQLite finds damaged. (They used to
write a setting into every user's table at every `start()` and `clear()`, so
one damaged table stopped everybody — QA N1: a Search lab scenario emptied
the shadow tables of *every* user's notes index with a `LIKE`, and every
scenario after it failed with `fts5: corruption found reading blob 10`.) The
damaged table waits for its user: their first search names the kind, and the
pass it wakes builds it again. `verify()` checks the signed-in user's tables
(FTS5's `integrity-check`) and rebuilds what fails it; `rebuild({kinds})`
builds a kind again beside a damaged table without asking.

`simulateDamage(kind)` makes the signed-in user's index of a kind **behave**
as damaged — left out of searches and named in `failedKinds` (with a
`SimulatedIndexDamage`), reported once, found damaged by the next pass or by
`verify()` and built again, which ends it — without touching a table. It is
there for labs and tests that show what an app does with a damaged kind:
damage made for real by deleting a shadow table's rows is easy to aim at the
wrong table.

**Wiping a database that holds the index.** The documents live in FTS5 tables
(`global_search__<kind>__<owner>__g<n>`, where `<owner>` is `shared` for the
documents of tables without a user column and `u` followed by the hex of the
user id's UTF-8 bytes otherwise) and FTS5 keeps each one's index in
shadow tables beside it (`…_data`, `…_idx`, `…_content`, `…_docsize`,
`…_config`). What a wipe may do:

- **The app's own rows:** delete them as you like. The triggers queue every
  delete, and the next pass takes the documents out (inside
  `withoutIndexing` a wipe of 50,000 rows is one pass afterwards).
- **One user's index:** `clear(userId:)` — their tables are dropped with
  their shadow tables, their queue rows and state go; `clear(userId: '')`
  for the shared documents. It works on an engine that was never started.
- **The whole index:** `resetSearchSchema(m)` in a migration, or delete the
  database file. The next `start()` builds everything again from the rows.
- **Never** delete the rows of a shadow table, or of one of the engine's own
  tables (`search_lookup`, `search_index`, `search_queue`, `search_state`)
  without the others: emptied behind SQLite's back a shadow table *is* a
  damaged index (`database disk image is malformed` from then on), and a
  document table whose `search_lookup` rows are gone still matches documents
  that no hit can be built for — the totals count them, the pages do not.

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
  scopes: {'p-7', 'p-9'},  // the SearchText.scope of the row: any of these
  sort: SearchSort.relevance,
  limit: 20,               // per kind
));

for (final group in results.groups) {
  print('${group.kind}: ${group.total}');
  for (final hit in group.hits) print(hit.plainTitle);
}
```

- **Groups** come in registration order, each with the number of matches of
  that kind; `limit`/`offset` page one kind at a time. A kind with nothing on
  the page — no match, or a page past its last hit — has no group and no entry
  in `totalsByKind`.
- **`results.hits`** is every hit in one list — kind by kind for `relevance`,
  newest first across kinds for `recency` — and `totalsByKind` and `total`
  count the matches. They are worked out once, on first read, and cannot be
  changed: copy `hits` (`[...results.hits]`) to order it your own way.
  `group.hasMore` says whether a kind has more than its page;
  `query.nextPage()` asks for the next page of every kind.
- **Scopes** narrow a search to the rows whose `SearchText.scope` is one of
  `scopes`; `scope` is the one-value form, and given both a row may be in any
  of them (`SearchQuery.scopeFilter`). `null` or an empty set narrows
  nothing. The scope is compared on the lookup row, which the match finds by
  rowid — `l.scope = ?` for one, `l.scope IN (?, …)` for several — and the
  total is counted through the same rows, so it agrees with the pages. A kind
  without a scope column has no document in any scope: a search narrowed to
  scopes finds none of its documents.
- **`scopesOf(kind)`** lists what a search of the kind can be narrowed to:
  the distinct scopes of the signed-in user's documents and of the shared
  ones, sorted by code point. It reads the live generation — what a rebuild
  has written but not swapped in is not listed, and neither is a row that is
  not indexed yet — by walking `idx_search_lookup_user_kind_scope` from one
  scope to the next instead of reading the documents: 0.16 ms at 100,000
  documents in four scopes, where reading every lookup row took 23 ms.
  `watchScopesOf(kind)` is the same list as a stream, the one a row of chips
  is built from: read again when `search_lookup` or `search_index` changes,
  throttled by `watchThrottle` — without the slower rhythm `watch` keeps
  during a pass — and never the same list twice in a row — a batch
  of another kind says nothing. `scopesOf` needs a started engine,
  `watchScopesOf` follows the signed-in user (below), and an
  `ArgumentError` names the registered kinds when the kind is not one.
- **Ranking** is `SearchConfig.weights` (title 10, description 4, content 1)
  and then `updated_at` desc. `SearchSort.recency` orders by `updated_at`.
- **Segments**: `hit.title`, `hit.description` and `hit.snippet` are
  `List<SearchSegment>` — text and `isMatch`. No markup to escape or parse.
  The marks are made in Dart on the page's text, folded the way the
  tokenizer folds it, not by FTS5's `highlight()`: asked about twenty rows,
  FTS5 walks the whole match again for each of them. The snippet is a window
  of about `snippetTokens` characters around the first match in the content,
  empty when the content did not match; an edge of it that would fall
  between the two halves of an emoji takes the whole emoji instead.
- **`rowsOf(hits)`** reads the rows behind a page with one query per kind;
  `rowOf(hit)` is the single-hit version.
- **`watch(query)`** re-runs when the index changes for the queried kinds,
  throttled by `watchThrottle`, always ending on the final state. While an
  indexing pass is writing it re-runs no more than once per
  `watchThrottleWhileIndexing` and once more the moment the pass is over: a
  search during a pass is slow, the pass has the database, and a list that
  re-ran a few times a second for a minute would slow the pass down for
  nobody.
- **Streams follow the signed-in user.** `watch`, `results` and
  `watchScopesOf` — like `watchIndexState` — answer for whoever is signed in:
  after a switch they run again for the new user and never again for the one
  before, while nobody is signed in they answer with no hits (no scopes), and
  they end when the engine is disposed. They can be built before the first
  `start()`. `search` and `scopesOf`, asked once, need a user and throw a
  `StateError` without one.
- **A damaged kind is left out, not fatal.** When SQLite finds the index
  table of a kind damaged (`database disk image is malformed`), a search
  answers with the other kinds and names the damaged one in
  `SearchResults.failedKinds`, with the error. The engine reports it once,
  as `IndexingErrorEvent(…, kind:)`, and wakes a pass, which checks the kind
  as `verify()` does and builds it again beside the damaged table; until the
  swap, searches keep leaving it out. Once swapped in the kind is sound, and
  a later damage is reported and repaired again. Any other error still fails
  the search. See [Damage, and wiping a database](#damage-and-wiping-a-database).
- **A search is never caught by a rebuild.** Each kind resolves which
  generation is live and reads it inside one transaction, and the swap is a
  transaction too, so a search runs entirely before it or entirely after it —
  never against the table it has just dropped.
- **`results(Stream<String>)`** is the search field — it takes `kinds`,
  `scope`, `scopes`, `sort` and `limit` like `SearchQuery`, and waits
  `debounce` (250 ms) after the last keystroke: debounce, latest wins,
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

What a user types is words, not syntax — `*`, `AND`, `NEAR(` and a `:` inside
a word are searched for — and every word has to be in a hit, anywhere inside
its text. Four things are read the way a reader means them:

- **A phrase in double quotes** is one term, found only as it stands:
  `"new york"` finds "New York city", not "York is new" or "new, york" — the
  trigram index matches it as consecutive characters, the space included.
  Whitespace inside the quotes counts as one space; nothing else in them is
  changed. Curly quotes (`“…”`, `„…“`), which is what a phone types for `"`,
  quote as well, and a quote without its pair is dropped.
- **Punctuation that closes a word** — `,.;:!?()"` at either end of it — is
  not part of it: `york,` searches for `york`. Inside a word it stays
  (`node.js`, `e.g`, `a:b`), and a word made of nothing else is no word. The
  length a query is measured by (`minQueryLength`, `tooShort`) is that of
  these words: `ab,` is as short as `ab`.
- **Apostrophes** find their typographic spellings. iOS types `’` for `'`
  (and `‘` at the start of a word), and the index keeps the three characters
  apart, so each apostrophe of a query tries all three: `don't` finds
  `don’t`, and the other way round, and the highlight marks what the text
  holds. They count against the cap of 16 spellings a word, like the
  foldings.
- **A NUL (U+0000) is dropped**, wherever it is. Nobody types one, and FTS5
  would read the query only up to it. The index skips a NUL in the text it
  holds the same way, so a word with one inside finds the word without it. A
  byte order mark (U+FEFF) separates words, like a space.

A `#tag` is text too, until the app says otherwise: `parseScopeTags` takes the
tags that name a known scope out of what was typed.

```dart
final channels = await search.scopesOf('messages');
final typed = parseScopeTags('#destek sunucu', channels);
// typed.text == 'sunucu', typed.scopes == {'destek'}
final results = await search.search(
  SearchQuery(text: typed.text, scopes: {...picked, ...typed.scopes}),
);
```

- A tag is a word that starts with the prefix (`#` unless `prefix:` says
  otherwise). The punctuation that closes a sentence or a bracket after it,
  `,.;:!?)`, is not part of its name: `#random,` names `random`.
- A name matches a known scope whatever its case, and the scope comes back
  spelled the way it is known: `#Destek` names `destek`.
- A tag that names a known scope leaves the text with the whitespace in front
  of it (at the start, with the whitespace after it), so the words around it
  keep one separator; the rest stays as it was typed, a trailing space
  included. A scope named twice is one scope.
- A tag that names nothing known is text, exactly as typed — `#nosuch` is
  searched for, and so is a `#` on its own.
- Case is folded with `toLowerCase()`, which knows no language. Turkish is
  where that shows: `I` lowers to `i` and never to `ı`, so `#ILIK` does not
  name `ılık`, and `İ` lowers to `i` on the Dart VM but to `i` and a
  combining dot in a browser.

---

## Events

`engine.events` is a broadcast stream of a sealed `SearchEvent`:
`IndexingStarted(queued)`, `IndexingProgress(done, total)` (once per batch),
`IndexingCompleted(stats, took)`, `IndexingErrorEvent(error, stackTrace,
kind)`, `DocumentFailedEvent(…)`, `IndexingFailuresSuppressed(suppressed)` and
`RebuildStarted(kinds, reason, at)`. A pass with nothing to do says nothing.
An `IndexingErrorEvent` with a `kind` is a search that found that kind's index
damaged (see Querying); without one, a pass that failed.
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
throttled by `watchThrottle`, without the slower rhythm `watch` keeps during a
pass: while a pass writes, the numbers are read at most once
per `watchThrottle` (one pass over the queue each time) and always once more
after the last write; a pass starting or ending, and a pause, show at once.

---

## Configuration

| Field | Default | What it does |
|---|---|---|
| `foldings` | `{}` | Letters the tokenizer does not fold (`SearchFolding.turkish`, `.german`, `.nordic`, `.polish`, `.southSlavic`, `.icelandic`, `.french`, `.greek`, `.cyrillic`) |
| `queryVariants` | `null` | More spellings of a query word, from the app |
| `indexDebounce` | 250 ms | How long a write waits for more writes before a pass starts (the search field's delay is `results(debounce:)`) |
| `batchSize` | 500 | Queued rows per batch — one transaction and one statement batch each; bigger is cheaper per document, and holds the database longer |
| `progressInterval` | 500 ms | How often a pass counts again what is left, for `IndexingProgress.total` |
| `maxTryCount` | 5 | Attempts before a document is stuck |
| `indexVersion` | 1 | Bump it when what goes into a document changes |
| `backoffMin` / `backoffMax` | 2 s / 5 min | Wait between attempts of a failed document |
| `contentConcurrency` | 3 | `content` callbacks in flight at once |
| `contentTimeout` | 1 min | How long a `content` callback may take; a slower one has failed with a `TimeoutException`, which costs no attempt |
| `contentGiveUpAfter` | 7 days | When a content that keeps failing for free is parked |
| `contentWriteChunk` | 200 | Most `content` texts written per transaction, as they arrive |
| `contentWriteChunkBytes` | 2 MiB | Size of `content` text a chunk holds before it is written, in bytes of memory (about two per character); a bigger text is written on its own |
| `maxContentLength` | `null` | Longest `content` kept, in UTF-16 code units; longer texts are cut before they are written. The knob that bounds the index when attachments are big |
| `isTransient` | `null` | Which errors of a callback cost no attempt |
| `snippetTokens` | 32 | How much of the content a snippet shows around its first match, in trigram tokens — about as many characters, plus two |
| `minQueryLength` | 3 | The shortest word worth searching for; below it a query is not run (`tooShort`). Lower it for CJK, which turns the `LIKE` fallback on |
| `weights` | `(10, 4, 1)` | What a match is worth in title, description, content |
| `watchThrottle` | 300 ms | How often a `watch`, `watchIndexState()` or `watchScopesOf()` may re-run while the index is written |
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
- **Pages are stable only while the index stands still.** `limit` and
  `offset` page through the matches as they are when each page is read. Ties
  are ordered the same way every time, but a document indexed or removed
  between two pages moves every hit behind it by one: the next page repeats
  the last hit of the one before (a new match came in above it) or skips one
  (a match went away). A list that appends pages leaves out a hit whose `id`
  it already shows; one that must not miss any starts again from the first
  page when the index changes, which is what `watch` tells it.
- **Tables without a user column** are indexed once, under `''`, into a
  shared table per kind, and their documents are searchable by everybody who
  uses the database. Every other document lives in a table of its kind *and
  user*: a search reads the user's table and the shared one, never another
  user's, so nobody's documents make anybody else's search slower and
  `clear(userId:)` is a `DROP TABLE`.
- **Deleted text leaves the index, not the file.** A deleted document, and
  every document `clear(userId:)` drops, is gone from every search at once;
  but SQLite leaves the pages it frees as they were until it needs them
  again, so the text can still be read out of the database file for a while
  — and FTS5 keeps the trigrams of a deleted document in its older segments
  until they are merged (`optimize()` merges everything). An app whose data
  must not outlive a delete — health, finance, a device several people
  share — turns on `PRAGMA secure_delete = ON` on its own connection: SQLite
  then overwrites what it frees with zeros, and every delete, dropped table
  and merge writes those pages once more. It is a setting of the whole
  database, the app's own tables included, which is why the engine leaves
  it to the app.
- **Marks follow the tokenizer's folding, with one gap.** The Dart-side
  marking folds text exactly as `trigram remove_diacritics 1` does (a test
  checks it against SQLite for every code point up to U+1FFF), except for
  accents written as separate combining marks (U+0300–U+036F), which the
  tokenizer drops and the marking keeps: such a word is found, but may not be
  marked.
- **The index lives in the engine's database.** A `DriftFtsSearchTransport`
  built by hand has to be built on the database the engine was given. A
  `content` text is written only while the queue row that asked for it is
  still the current one — checked in the same statement, against the
  `search_queue` next to the index — and on another database that row is
  never there: titles and descriptions are indexed, and every content text
  is dropped without a word (`IndexStats.contentResolved` counts it all the
  same). The write is a statement batch, which reports no row counts, and a
  content that writes nothing is also what a row that changed meanwhile
  looks like, so the engine cannot tell the two apart.
- **SQLite 3.45 or newer** is required for `tokenize = 'trigram
  remove_diacritics 1'`. The pinned `sqlite3` package and the `sqlite3.wasm`
  this workspace ships are 3.53.4; a host that supplies its own older SQLite
  has to be upgraded.
