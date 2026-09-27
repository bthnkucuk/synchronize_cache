# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
