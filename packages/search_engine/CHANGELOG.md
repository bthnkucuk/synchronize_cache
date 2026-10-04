# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Breaking

- **One FTS5 table per kind *and user*** (`global_search__<kind>__<user>__g<n>`,
  the shared documents of tables without a user column under `shared`).
  A search reads one user's postings of one kind and nothing else: the owner
  filter is gone, and with it the content-row read FTS5 needed for it. On
  100,000 documents with a three-letter query matching half of them, another
  user's 100,000 documents cost a search nothing, where one table for
  everybody cost 17 ms of 65 per kind. `clear(userId:)` drops the user's
  tables instead of deleting their rows, and `rebuild()` builds the signed-in
  user's documents again without touching anybody else's — the other users'
  documents used to go with the swap. Storage version 3: a database of an
  earlier release is repaired by the next `start()`, which builds the index
  again from the rows (a one-time cost, like any storage change).
  `SearchTransport` — the extension point — takes the user: `prepare(kinds,
  userId:)`, `beginRebuild`/`finishRebuild`/`isRebuilding(kind, userId:)`,
  `verify(kinds, userId:)`; `search_index` is keyed by `(kind, user_id)`.
- `SearchConfig.debounce` is now `SearchConfig.indexDebounce`: it is the
  write-side delay before a pass. The search field's delay is
  `results(debounce:)`, which is unchanged.
- `SearchDocument` is no longer exported. It is the engine's write model,
  built from the registered tables and never by an app; hits are
  `SearchHit`. Its 0.2.x leftovers (`fromSql`, `hl*`, `displayed*`) are gone.
- **Storage version 4.** `search_lookup.id` is the document's rowid in its
  FTS5 table — an `INTEGER PRIMARY KEY`, unique across every document table
  at once — and the document tables hold the text and nothing else: the
  `original_id` and `user_id` `UNINDEXED` columns are gone, `search_lookup`
  is keyed by `id` with a unique index on `(kind, user_id, generation,
  original_id)`, and the page joins by rowid. A database of an earlier
  release is repaired by the next `start()`, which builds the index again
  from the rows — one `RebuildStarted(…, storageVersion)`, like any storage
  change. `SearchTransport` gains `writeAll(List<SearchWrite>)`: the writes
  of one batch as one unit, all or nothing; a backend that cannot batch
  loops over the single methods, which is what the engine falls back to
  itself when `writeAll` throws.
- `SearchConfig.batchSize` is 500 (was 200) and `contentWriteChunk` 200
  (was 20); `contentWriteChunkBytes` (2 MiB) bounds a chunk by size as
  well. See "Changed" for the measurements.

### Added

- `start()` without a user id: an app without accounts no longer invents
  one. The default is `''`, the scope every row without an owner is indexed
  under. `followUser` is unchanged.
- `SearchConfig.progressInterval` (500 ms): how often a pass counts again
  what is left, for `IndexingProgress.total`.
- `SearchConfig.contentWriteChunk` (200) and `contentWriteChunkBytes`
  (2 MiB): `content` texts written per transaction, as the callbacks answer
  — a chunk closes at either bound, and a text bigger than the budget is
  written on its own.
- `SearchConfig.maxContentLength` (`null`): longer `content` is cut before it
  is written — the one knob that bounds the index when attachments are big.
- `SearchQuery.scopes`: a search narrowed to the rows of any of several
  scopes. `scope` is the one-value form, the two together are one filter
  (`SearchQuery.scopeFilter`), and `null` or an empty set narrows nothing.
  One `IN` on the lookup row, which the match still finds by rowid, and the
  total counts through the same rows. `SearchEngine.results(scopes:)` passes
  it on.
- `SearchEngine.scopesOf(kind)` and `watchScopesOf(kind)`: the distinct
  scopes of the signed-in user's documents and of the shared ones, in the
  live generation, sorted — what a row of chips is built from. A walk over
  `idx_search_lookup_user_kind_scope` from one scope to the next: 0.16 ms at
  100,000 documents in four scopes, where reading every lookup row took
  23 ms. The stream reads again when `search_lookup` or `search_index`
  changes, throttled by `watchThrottle`, and says nothing when the list did
  not change.
- `parseScopeTags(text, known)` and `ScopeTags`: the `#tags` typed into a
  search field that name a known scope become scopes and leave the text;
  any other `#word` stays text. Case is folded with `toLowerCase()`, which
  knows no language — see its documentation for what that means in Turkish.
- `SearchConfig.contentTimeout` (1 minute): how long a `content` callback
  may take. A slower one has failed with a `TimeoutException`, which costs
  no attempt: it is tried again after a backoff and parked after
  `contentGiveUpAfter`. See "Fixed".
- `SearchResults.failedKinds` and `IndexingErrorEvent.kind`: the kinds a
  search could not read because SQLite found their index damaged, each
  with its error. See "Fixed".
- `SearchEngine.simulateDamage(kind)` and `SimulatedIndexDamage`: the
  signed-in user's index of a kind behaves as damaged — left out of searches
  and named in `failedKinds`, reported once, found damaged by the next pass
  or `verify()` and built again, which ends it — without touching a table.
  For labs and tests that show what an app does with a damaged kind; the
  docs app's Search lab damaged it for real by emptying FTS5's shadow
  tables, and its `LIKE` caught every user's (QA N1).

### Changed

- **A batch of documents is one statement batch.** A document cost four
  round trips to the isolate or worker that runs SQLite — the insert, the
  delete of its previous row, the lookup upsert, the queue ack — and on a
  device that round trip, not SQLite, is what indexing costs. A batch now
  costs about five: one read of the rowids its documents already have, one
  statement batch for the documents, one for their queue rows, and the reads
  a pass makes anyway. 20,000 documents through an isolate: 2,572 → 647 ms
  (4×); in process 1,017 → 589 ms; the same 20,000 rewritten in place
  3,404 → 861 ms; 3,000 documents as batches 92 ms against 565 one statement
  at a time. A batch the database refuses is rolled back and written again
  one document at a time, so the write that fails is still that document's
  failure alone.
- **Written in rowid order.** FTS5 keeps the terms of a transaction in
  memory and writes them out as one segment when it commits — unless a
  rowid arrives that is smaller than the one before it, which makes it
  write out what it has first. A batch in queue order left up to one segment
  per document; the documents that have a rowid now go first, ascending, and
  the new ones after them, so a batch leaves one.
- **The page's total is counted from the index alone.** It was a window
  over the page's own match (`COUNT(*) OVER ()`), which materializes every
  matching row before the page is cut from it; now that the lookup join is
  a rowid lookup that window was the dearest part of a page. The total is a
  scalar subquery FTS5 answers from its index without reading a row: 37 →
  25 ms at 50,000 matches of "ısı" in 100,000 documents, 7.5 → 5.0 ms at
  10,000 — through the lookup rows only when a scope narrows the page.
- **Content chunks of 200 texts, bounded by 2 MiB.** Every chunk is a
  commit and every commit costs FTS5 a segment: 20 texts per commit spent a
  third of a content pass on them. 20,000 callbacks through an isolate:
  3,946 ms in chunks of 20, 2,622 in chunks of 200.
- Every document table is created with `automerge` 8 (FTS5's default is 4):
  fewer merges during a pass, whose segments the pass merges afterwards
  anyway; a query over the handful more segments in between costs the same.
- A watched search no longer re-runs a moment after a pass is over for a
  change the pass made: a change is judged before the throttle, so one held
  back during the pass cannot come out of the throttle's trailing edge after
  the end of the pass has already answered it.
- **A table a pass left in pieces is merged afterwards.** FTS5 leaves a
  table written in a hurry — a first index, a repair, a rebuild — in many
  segments, and a query pays a lookup per segment and term: a search over a
  table in hundreds of pieces took four times as long as over the same
  table in a few. After every pass the engine now counts the pieces of the
  tables the user searches and merges, in bounded steps, those above
  `SearchConfig.maxSegments` (32); a table in shape costs one small read.
  `mergeAfterDocuments` and its `4 × merge(16)` — which never merged
  anything, since with the default `automerge` no level holds enough
  segments — are gone.
- **A watched search stays calm while a pass is writing.** It re-runs no
  more than once per `SearchConfig.watchThrottleWhileIndexing` (2 s) during
  a pass and once more the moment the pass is over, instead of every
  `watchThrottle` (300 ms) for as long as the pass takes: each of those runs
  was slow, the pass had the database, and the pass was slower for every
  one of them. `SearchTransport` gained `changes(kinds)`, the stream a watch
  is built on, and `merge(kinds, userId:)`.
- **One segment per batch on the FTS5 writes.** A `DELETE … WHERE rowid IN
  (…)` on a virtual table opens a statement savepoint, and FTS5 answers a
  savepoint by flushing a segment: a batch of 200 documents left 200 behind
  and a first index of 100,000 spent a third of its time on it. The writes
  use `rowid = (…)` now — 8.6 → 5.7 s natively, 20.0 → 12.4 s with content
  callbacks.
- **Hits are marked in Dart, not by FTS5.** `highlight()` and `snippet()`
  are auxiliary functions of a `MATCH`: asked about the twenty rows of a
  page, FTS5 walked the whole match again for each of them — on a
  three-letter query over 100,000 documents, 19 ms per kind, as much as the
  page itself. The page's text is now read by rowid and marked on its
  folded form, the way the tokenizer folded it when it indexed the text
  (`trigram remove_diacritics 1`; a test checks the folding against SQLite
  for every code point up to U+1FFF): 0.24 ms per page, the same words
  marked. The snippet is a window of about `snippetTokens` characters around
  the first match, where FTS5 chose the busiest window. Private-use
  characters in a document are stored as they are; they used to be stripped
  because the marks were made of them.
- **A query is expanded once per search, not once per kind.** Folding a
  word runs every configured folding and the app's `queryVariants` hook;
  a search over five kinds did it about seven times per kind.
- **A page of results costs less on a query that matches a lot.** The
  owner of a document is now checked on its `search_lookup` row instead of
  on the FTS5 table's `user_id` column: an `UNINDEXED` column is read from
  the content row, so the filter loaded the text of every matching
  document. And a page sorted by recency no longer computes `bm25()` for
  every match — it only served as a tiebreaker between rows of the same
  millisecond, which is now broken by the newest write. Measured on
  100,000 documents with a three-letter query that matches half of them,
  per kind: a page 68 → 52 ms, a page by recency 55 → 39 ms; the rows and
  totals are the same. Rare terms were and are a few milliseconds.
- `SearchResults.hits`, `totalsByKind` and `total` are worked out once, on
  first read, instead of on every read — a UI reads them on every build, and
  `hits` sorts for `SearchSort.recency`. `hits` and `totalsByKind` can no
  longer be modified: code that sorted `hits` in place copies it first
  (`[...results.hits]`).
- The `SearchResults` constructor is no longer `const`: its views are `late`,
  which a const constructor cannot have. Breaking only for code that wrote
  `const SearchResults(…)`; results are built at runtime.

Bookkeeping that grew with the size of the queue on every batch — O(n²/batch)
over a backfill — is now per batch or per interval. Measured at 100,000
queued rows (native SQLite, medians, both variants in the same test):

- Taking the next batch reads it through `idx_search_queue_seq`, in `seq`
  order, and stops at the batch size instead of reading and sorting the
  whole kind: 8.8 ms → 0.5 ms per batch near the end of the queue.
- A pass no longer counts what is left before every batch: once at its
  start, when it has done all it knew of, and at most every
  `progressInterval` — 501 → 101 counts in a 100,000-row pass of 500 batches,
  and the count near the end reads what is left (7.5 ms → 0.1 ms). The last
  `IndexingProgress` of a pass that ran to its end still has `done == total`.
- `watchIndexState()` is throttled by `watchThrottle` (trailing, so the state
  the index settles in is always delivered), reads the queue in one pass
  instead of three (23.4 ms → 16.6 ms), shows a pass starting or ending and a
  pause at once, and does not repeat an equal state. A 100-batch drain reads
  it about 5 times instead of 102.
- A search runs two statements per kind instead of three: the page carries
  the kind's total (29.7 ms → 24.5 ms at 20,000 matches when it was a window
  over the match; see above for what it is now). Totals and paging are
  unchanged; a page past the end of a kind still leaves the kind out.
- The content pass writes as the callbacks answer, a chunk per transaction,
  instead of holding a batch's texts until the last one answered: about two
  chunks wait in memory instead of the whole batch.

### Fixed

- **One user's damaged index no longer stops everybody** (QA N1). `start()`
  and `clear()` made sure every user's table existed by writing FTS5's
  `automerge` setting into each, which reads the table's structure: one
  damaged table of anybody's made every `start()` and `clear()` of every
  user fail with `fts5: corruption found reading blob 10` — its own user's
  too, so the damage could not even be found by a search and repaired.
  A table that exists is no longer written to (the setting is persistent);
  `optimize()` passes over a damaged table instead of failing on it; and
  a table nobody expects any more that cannot be dropped is left for the
  next start instead of failing this one. The fallback of a drop that
  fails deletes the table's rows — `'delete-all'`, used until now, is only
  for contentless tables and always failed on these with "SQL logic
  error".
- **A kind damaged again after its repair is repaired again.** The engine
  remembered for the whole sign-in that a kind had been found damaged, to
  report it once; a second damage after the repair was neither reported nor
  repaired until the next `start()`. A kind that is swapped in rebuilt is
  forgotten.
- **`stop()` completes on a fake clock.** It awaited the cancel of drift's
  `tableUpdates` subscription, whose future completes in the root zone — a
  zone a fake-async test never runs — so `stop()`, `start()` for another
  user and `clear()` of the signed-in user hung in an app's widget tests
  until they stepped out into real time. The cancel is no longer awaited:
  no write is delivered after it either way.
- **A `content` callback that never answers no longer locks the engine.**
  One request on a socket that went silent held its batch for good:
  `indexNow()`, `stop()` and `start(userId: 'u2')` never returned, and the
  engine stayed attached to the old user. A callback now gets
  `contentTimeout`, and `stop()`, a switch to another user and `dispose()`
  end the pass that is running without waiting for its callbacks: they wait
  for the writes of its batch and nothing else. What a callback returns
  after its user was left is not written; the document stays queued, owing
  its content, with its retry budget untouched. Nor do they wait any more
  for that pass to work through the rest of the queue — the user it works
  for is left the moment they begin, so it stops at its batch, as
  documented.
- **`watch()`, `results()` and `watchScopesOf()` follow the signed-in user**,
  as `watchIndexState()` does. They were bound to the user they were built
  for: after `start(userId: 'u2')` a list on screen went on answering with
  the documents of u1, after `stop()` the next keystroke put a `StateError`
  on the stream, and `results()` built before the first `start()` threw.
  Now they run again for the new user and never again for the one before,
  answer with no hits (no scopes) while nobody is signed in, end when the
  engine is disposed, and can be built before `start()`. `search()` and
  `scopesOf()`, asked once, still need a user.
- **Quotes, closing punctuation and typographic apostrophes.** `"new york"`
  found nothing — the quotes were searched for — and neither did `york,`;
  `don't` and the `don’t` iOS types did not find each other; and a phrase
  could not be searched for at all. Text between double quotes, straight or
  curly, is now one phrase, matched as consecutive characters;
  `,.;:!?()"` at either end of a word is not part of it; and each
  apostrophe of a query tries `'`, `’` and `‘`, which the tokenizer keeps
  apart. `minQueryLength` is measured on those words: `ab,` is as short as
  `ab`. Breaking only for an app that relied on quotes being searched for.
- **A NUL in a query is dropped, not an error.** A word or a phrase with a
  NUL (U+0000) inside — `mi\0nus`, pasted from a cut buffer — reached FTS5
  in a quoted string, which FTS5 reads only up to the NUL: the search threw
  `SqliteException(1) … unterminated string`. The query loses every NUL
  before it is split into words; the trigram tokenizer skips one in the
  text it indexes the same way, so `mi\0nus` finds `minus`. A byte order
  mark (U+FEFF) already separated words, at the start of a query and inside
  it; a test says so now.
- **A snippet no longer cuts an emoji in two.** When an edge of the snippet
  window fell between the two halves of a character outside the Basic
  Multilingual Plane, the snippet held half of it — a replacement character,
  or an exception from the text renderer. The window now takes the whole
  character, and the ellipses still say where the content was cut. A mark
  could not do this and cannot: it begins and ends where a spelling does.
- **One damaged kind no longer fails every search.** A kind whose index
  table SQLite found damaged (`SqliteException(267) … database disk image
  is malformed`) made every search over all kinds throw until the app
  called `verify()`. The search now answers with the other kinds and names
  the damaged one in `SearchResults.failedKinds`; the engine reports it
  once, as an `IndexingErrorEvent` with its `kind`, and wakes a pass, which
  checks the kind as `verify()` does and builds it again
  (`RebuildStarted(…, manual)`). Any other error still fails the search.

## [0.3.0] - 2026-09-22

Rewritten around what the database already knows: triggers queue every change,
a durable queue with a retry budget turns them into documents, and one object
does the rest. The 0.2.x API is gone — see the migration table in the README.

### Breaking

- `searchableTable(...)` and the 8-override `SearchableTable` are replaced by
  the `Searchable` mixin on a table and `SearchableTable.of(db.table, …)`.
- `SearchIndexer`, `addSearchItems`, `processPendingItems`, `PendingSearchItem`
  and the pending-queue and cursor APIs are gone; there is nothing to call.
- `SearchContentLoader`, `SearchContentParser` and `JsonTextContentParser` are
  replaced by one `content: (row) async => …` callback, which may throw.
- `SearchConfig.normalizer` and the `*_normalized` columns are gone: the
  tokenizer folds accents (`trigram remove_diacritics 1`), and what it does not
  fold is handled per query by `SearchConfig.foldings` / `queryVariants`.
- `errorHandler` is replaced by `engine.events`.
- Documents live in one FTS5 table per kind, created and swapped at runtime;
  `global_search`, `pending_search_items` and `search_index_cursors` are gone.
  Host databases run `resetSearchSchema(m)` once in `onUpgrade`.
- `GlobalSearch` is now `SearchDocument` (write model); hits are `SearchHit`
  with `List<SearchSegment>` instead of marker strings, and
  `SearchHighlightConfig` is gone.
- `SearchTransport` carries the new read and rebuild shapes.
- `search_lookup` is keyed by `(original_id, kind, user_id, generation)`, so
  the two generations of a rebuild hold their rows side by side. Storage
  version 2; a database written by an earlier build of this version needs
  `resetSearchSchema(m)`, like any other change of this package's schema.

### Added

- `SearchEngine(db:, tables:, config:)` with `start`/`stop`/`dispose`,
  `indexNow()`, `rebuild()`, `clear()`, `pause`/`resume`/`withoutIndexing`,
  `optimize()`, `verify()`, `followUser(Stream<String?>)`.
- Query API: `SearchQuery`, `search`, `watch`, `results(Stream<String>)`,
  grouped `SearchResults` with per-kind totals, `rowsOf`/`rowOf`, scope filter,
  and relevance and recency sorts.
- `SearchConfig.minQueryLength` (3): a query whose every word is shorter is
  not run — empty groups, `SearchResults.tooShort`, nothing read. Three is
  what a trigram index holds, so below it a search field would answer its
  first two keystrokes differently from its third. An app whose words are
  shorter (Chinese, Japanese) lowers it and gets the `LIKE` fallback over
  titles and descriptions for those queries (`usedFallback`).
- `content:` callbacks with limited concurrency, backoff and
  `SearchRetryLater`; `dependsOn:` so a child row re-indexes its parent.
- Events (`IndexingStarted/Progress/Completed/ErrorEvent`,
  `DocumentFailedEvent`, `RebuildStarted(kinds, reason, at)`),
  `SearchEngine.lastRebuild` for the one an app awaiting `start()` cannot
  hear, `watchIndexState()`, and
  `getStuckDocuments` / `retryStuckDocuments` / `dropStuckDocuments`.

### Fixed

- **K1-16**: a row that a pull brings in with an older `updated_at` than
  everything already indexed is indexed. The `updated_at` cursor is gone;
  triggers queue by arrival, not by timestamp.
- **K1-17**: a row whose document cannot be built no longer stops the rows
  behind it. Every document is built in its own try/catch, failures are
  reported, and a document that keeps failing is parked as stuck.
- A `kind` that differs from the table name is indexed live; the old
  `tableUpdates` subscription silently watched a table that did not exist.
- Content that failed to load once is retried with a backoff instead of
  staying empty for ever, and never withholds the document it belongs to.
- A rebuild no longer empties the live results document by document: writing a
  document into the new generation used to replace the lookup row of the live
  one, so a search run while a kind rebuilt lost every document the rebuild had
  already reached (441 of 444 hits at 111k documents, and 0 of 4 on a small
  index). `IndexState.documents` counts the live generation, so it neither
  doubles nor dips while a rebuild runs.
- A document that keeps failing no longer holds its kind's rebuild hostage:
  the swap waits for every row to have been *tried*, not to have succeeded.
  A kind with one poison row used to answer from the old generation for ever —
  and after `rebuild()` on a fresh index, from an empty one.
- `results(input)` keeps following the index after the last keystroke, so a
  document indexed while the reader waits appears without retyping, and it
  passes the text on untrimmed — the trailing-space rule of `SearchQuery.text`
  could not be reached before.
- `clear(userId:)` before the first `start()` throws instead of silently
  leaving the documents of every kind in place.
- A search is no longer caught by a rebuild's swap: each kind resolves the
  generation it reads and runs its statements in one transaction, so a search
  during a rebuild can no longer fail with `no such table:
  global_search__<kind>__g<n>` or answer out of a generation that is gone.
- `clear(userId:)` works on an engine that was never started: it prepares the
  storage it is about to clear instead of refusing.
- `start()` repairs its own storage: it compares `search_lookup`,
  `search_queue`, `search_state` and `search_index` with what the running
  version declares and rebuilds them (and the per-kind FTS5 tables) when they
  differ, reporting `RebuildStarted(…, storageVersion)`. A database written by
  an earlier build no longer rejects every document write because a host
  forgot a migration; `resetSearchSchema(m)` is optional from now on, and
  still the right call when coming from 0.2.x.
- Composite primary keys (`{user_id, id}`) are handled: two users with the same
  row id keep separate documents.

### Removed

- `pending_search_items`, `search_index_cursors`, `global_search`,
  `SearchHighlightConfig`, `GlobalSearch`, and everything listed as breaking.

## [0.2.2] - 2026-09-20

### Fixed

- `incrementPendingTryCount` tells drift that it changed
  `pending_search_items` (it ran a raw `customStatement`, which reports
  nothing), so a `watch()` on the pending queue sees an item move towards the
  dead-letter threshold. `watchSearch` was not affected: every index write is
  paired with a typed write to `search_lookup`, which is what it listens to.

## [0.2.1] - 2026-09-19

### Added

- `DriftFtsSearchTransport(db, normalizer: …)`: applied to every query before
  it reaches FTS5.

### Fixed

- With a `normalizer` on `SearchEngine`, rows were indexed normalized but
  queries were sent as typed, so anything the normalizer changes could not be
  found: with Turkish folding, `ışık` and `IŞIK` found nothing although
  `isik` was indexed (the trigram tokenizer does not fold `ı` / `İ`). Pass the
  same function to the transport; `SearchEngine` asserts that both get it or
  neither does.

## [0.2.0] - 2026-09-19

### Breaking

- The minimum Dart SDK is now **3.13** (was 3.7).
- `GlobalSearch` and `PendingSearchItem` no longer extend `Equatable`; the
  `equatable` dependency is gone. `==`, `hashCode` and `toString` are
  hand-written and keep value semantics — `PendingSearchItem.data` is still
  compared deeply, as decoded JSON — but `props` and `stringify` are no longer
  part of the public API.
- `toString()` now always lists the fields. With Equatable that only happened
  in debug builds.

### Changed

- Dependencies: `drift` ^2.35.0, `synchronized` ^3.4.2; adds `meta`.

## [0.1.0]

- Initial version: FTS5-backed search index, pending queue, cursor-based
  incremental indexing and a swappable transport layer.
