# `synchronize_cache` Round 2 Deep Audit Report — SQLite Query Plans, Memory Leaks, Algorithmic Complexity & Transport Edge Cases

- **Scope:** `/Users/obenkucuk/dev/synchronize_cache` (`packages/offline_first_sync_drift` and `packages/offline_first_sync_drift_rest`)
- **Stage:** Stage 1 Round 2 — Brand-New Findings Beyond Round 1 (`SC-1`..`SC-12`) (**0 production `lib/` edits**, **0 commits**, Round 1 files untouched)
- **SDK:** Dart `3.14.0` / Flutter `3.50.0` (`.fvmrc`)
- **Static Analysis Gate:** `fvm dart analyze --fatal-infos` on both Round 2 audit test files → **0 issues**
- **Proof Suites:**
  - `packages/offline_first_sync_drift/test/audit/perf_ssot_round2_audit_test.dart` — **10/10 failing proofs** (`SC-13`..`SC-17`)
  - `packages/offline_first_sync_drift_rest/test/audit/rest_perf_ssot_round2_audit_test.dart` — **4/4 failing proofs** (`SC-18`..`SC-19`)

---

## Executive Summary (Round 2 New Findings: `SC-13`..`SC-19`)

| ID | Package | Severity | Category | Summary | Measured Ground Truth |
|---|---|---|---|---|---|
| **SC-13** | `core` | **P0** | CPU / SQLite Plan $O(N^2)$ | `_foldIntoQueued` (every `SyncWriter` upsert!) and `enqueue` (`base_updated_at` subquery on every update!) omit unary `+ts` on `ORDER BY ts DESC LIMIT 1` → SQLite ignores `idx_sync_outbox_kind_entity` and scans ALL queued rows of that kind via `idx_sync_outbox_kind_ts` ($O(N^2)$ for $N$ offline writes) | Both plans: `SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)` instead of `idx_sync_outbox_kind_entity (kind=? AND entity_id=?)` |
| **SC-14** | `core` | **P0** | Memory Leak / Lifecycle | `SyncEngine.watchOutboxEntries` / `watchOutboxEntry` never closes on `engine.dispose()` — `rowsSub` remains subscribed on `db.streamQueries` forever, executing zombie SQL queries on future DB writes AND pinning the entire disposed `SyncEngine` graph in RAM so it **cannot be GC-collected** | `done=false`, `postDisposeEmissions=1`, `zombieSelects=1`; `WeakReference(engine).target` remains `<Instance of 'SyncEngine<TestDatabase>'>` after `forceGC()` |
| **SC-15** | `core` | **P1** | CPU / SQLite Plans & Indexes | `countStuckOutbox` (all kinds) does a full table `SCAN sync_outbox`; multi-kind `getOutboxEntries`, `getStuckOutbox`, and `getUnresolvedConflicts` all hit `USE TEMP B-TREE FOR ORDER BY` (missing `+kind` hint); `_unblockedPullKinds` heap-scans every row of blocker kinds instead of `EXISTS(... LIMIT 1)` / covering `(kind, try_count)` index | `countStuckOutbox`: `[SCAN sync_outbox]`; all 3 multi-kind queries: `USE TEMP B-TREE FOR ORDER BY`; `_unblockedPullKinds`: `SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)` |
| **SC-16** | `core` | **P1** | CPU / Algorithmic $O(D^2)$ | `ConflictUtils._preservingMerge` runs recursive `deepEquals` down every nested `Map` subtree in Pass 1 AND recurses `_preservingMerge` in Pass 2 — re-traversing every nested level $O(D)$ times ($O(D^2)$ on a chain, $O(M \cdot D)$ on nested trees) | `depth=10` → `140` reads; `depth=20` → `480` reads (**`3.43×`** for `2×` depth; linear is `~2.00×`) |
| **SC-17** | `core` | **P1** | CPU / SQL / Batching | `PullService.pullKind` invokes `_db.batch(...)` → `runBatched(BatchedStatements([], []))` (0 statements!) when `stored.isEmpty`, and binds `pageSize + 1` SQL variables per page in `queuedEntityIds` even when `sync_outbox` is completely empty | `emptyBatches = 1` on 20-tombstone page; `202` bound outbox SQL variables across 2 pages of 100 rows on an empty outbox |
| **SC-18** | `rest` | **P1** | Network / Bandwidth Waste | `RestTransport._pushBatch` rethrows when chunk $K+1$ fails (`503`/`NetworkException`), **discarding all `PushSuccess` results already committed on the server in chunks $1..K$** — unlike single-op `push()`, forcing `PushService` to leave them unacknowledged and re-upload them next sync | Chunk 1 (`op-1`, `op-2`) returned `200 OK`, chunk 2 returned `503` → threw `TransportException(503)` and discarded `op-1`/`op-2` successes |
| **SC-19** | `rest` | **P1** | SSOT / Memory / CPU | `RestTransport` imports `package:clock` and uses `clock.now()` in `_attempt`, yet calls raw wall-clock `DateTime.now().toUtc()` in `_retryAfter` (retrying immediately instead of honoring HTTP-date `Retry-After`) and `_parseConflictMap` (stamping wall-clock time on timestamp-less 409s); `_pushUpsert` copies `payloadJson` via `Map.from` even on creates/force-push; `_resolve` re-parses immutable `base` URI segments/query params per request | `_retryAfter`: `attempts=2` at `t=2s` on a `5s` HTTP-date wait; `_parseConflictMap`: stamped wall clock `2026-12-31` instead of fixed clock `2020-01-01`; `copiesPayloadBeforeBranch=true`, `reparsesBaseUriPerRequest=true` |

---

## Detailed Findings — `packages/offline_first_sync_drift`

### SC-13 `[P0]` `[CPU / SQLite Plan O(N^2)]` — `_foldIntoQueued` (Every `SyncWriter` Write) & `enqueue` (`base_updated_at` Subquery) Scan All Queued Rows of the Kind via `idx_sync_outbox_kind_ts`

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/sync_database.dart:343-355` (`_foldIntoQueued`)
  - `packages/offline_first_sync_drift/lib/src/sync_database.dart:240-245` (`enqueue` `base_updated_at` scalar subquery)
- **Measured Ground Truth (real Drift SQLite `EXPLAIN QUERY PLAN`):**
  - `_foldIntoQueued`:
    ```text
    SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)
    CORRELATED SCALAR SUBQUERY 1
    SEARCH sync_outbox_meta USING INDEX sqlite_autoindex_sync_outbox_meta_1 (op_id=?)
    ```
  - `enqueue` (`base_updated_at` subquery):
    ```text
    SCALAR SUBQUERY 1
    SEARCH sync_outbox USING COVERING INDEX idx_sync_outbox_ts
    SCALAR SUBQUERY 2
    SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)
    ```
- **Root Cause & Impact:**
  - Both queries filter `WHERE kind = ? AND entity_id = ?` and sort `ORDER BY ts DESC, rowid DESC LIMIT 1`.
  - Because `idx_sync_outbox_kind_ts` is `(kind, ts)` and `idx_sync_outbox_kind_entity` is `(kind, entity_id)` (without `ts`), SQLite's query planner chooses `idx_sync_outbox_kind_ts (kind=?)` to satisfy `ORDER BY ts DESC LIMIT 1` without a sort — **completely ignoring `entity_id = ?` in the index lookup**!
  - Whenever an entity is NOT already queued (100% of `SyncWriter.insertAndEnqueue` calls and 100% of first edits of any entity while offline!), SQLite walks backwards through **every single queued row of that `kind`** (fetching every heap row to check `entity_id`) before returning 0 rows.
  - Enqueuing $N$ offline items via `SyncWriter` therefore performs $\frac{N(N-1)}{2}$ row scans (**$O(N^2)$**), and `replaceAndEnqueue` pays this **twice** (`_foldIntoQueued` + `enqueue` subquery).
  - Ironically, `sync_database.dart:672-679` already documented and fixed this exact SQLite optimizer trap with unary `+ts` in `_outboxEntries` (and in `takeOutbox`), but missed the two hottest write-path queries.
- **Failing Proof Tests:**
  - `SC-13a: _foldIntoQueued (every SyncWriter write) looks up the entity via idx_sync_outbox_kind_entity, NOT by scanning idx_sync_outbox_kind_ts`
    ```text
    Expected: contains 'idx_sync_outbox_kind_entity (kind=? AND entity_id=?)'
      Actual: 'SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)'
    ```
  - `SC-13b: enqueue base_updated_at subquery looks up the entity via idx_sync_outbox_kind_entity, NOT by scanning idx_sync_outbox_kind_ts`
    ```text
    Expected: true
      Actual: <false>
    Actual plan: [SCALAR SUBQUERY 1, SEARCH sync_outbox USING COVERING INDEX idx_sync_outbox_ts, SCALAR SUBQUERY 2, SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)]
    ```
- **Proposed Minimal Root-Cause Fix:**
  - Use `ORDER BY +${TableColumns.ts} DESC, rowid DESC LIMIT 1` in both `_foldIntoQueued` (`sync_database.dart:352`) and `enqueue` (`sync_database.dart:245`) so SQLite always seeks `idx_sync_outbox_kind_entity (kind=? AND entity_id=?)` in $O(\log N)$ (each entity typically has 0–2 queued ops). Even better: evolve `idx_sync_outbox_kind_entity` (or add a covering index) to `(kind, entity_id, ts)` so both equality lookup and `ORDER BY ts DESC LIMIT 1` resolve in a single $O(\log N)$ B-tree seek with zero temp sort.

---

### SC-14 `[P0]` `[Memory Leak / Lifecycle]` — `SyncEngine.watchOutboxEntries` / `watchOutboxEntry` Leaks Zombie Drift Subscription & Pins Disposed `SyncEngine` Forever in RAM

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/sync_engine.dart:1382-1435` (`watchOutboxEntries`, `watchOutboxEntry`)
  - `packages/offline_first_sync_drift/lib/src/sync_engine.dart:1951-1967` (`dispose`)
- **Measured Ground Truth:**
  - **SC-14a:** After attaching a listener to `engine.watchOutboxEntry('test_item', 't1')` and calling `engine.dispose()`, `done = false`, and writing a new op to `db.syncOutbox` still triggers `zombieSelects = 1` (`LEFT JOIN sync_outbox_meta`) and delivers `postDisposeEmissions = 1` to the listener of the disposed engine.
  - **SC-14b:** After attaching an active consumer via `unawaited(engine.watchOutboxEntry('test_item', 'item-1').drain<void>())`, calling `engine.dispose()`, and running full GC (`leak_tracker` `forceGC`), `WeakReference(engine).target` is **still `<Instance of 'SyncEngine<TestDatabase>'>`** (not `null`)!
- **Root Cause & Impact:**
  - Inside `watchOutboxEntries`, `retriesSub = _retryChanges.stream.listen((_) => emit())` has **no `onDone` callback**.
  - When `engine.dispose()` closes `_retryChanges`, `retriesSub` completes silently while `rowsSub` (subscribed to `_db.watchOutboxEntries(...)`) remains open as long as the database stays open (e.g. account switch / engine recreation / long-lived DB).
  - `db.streamQueries` retains `rowsSub` → closure capturing `emit()` → `this` (`SyncEngine`), permanently leaking the entire disposed `SyncEngine` object graph (`_transport`, `_tables`, `_pushService`, `_pullService`, `_conflictService`, `_retries`) AND continuing to execute SQL queries on every future outbox write.
- **Failing Proof Tests:**
  - `SC-14a: engine.dispose() closes active watchOutboxEntry streams and stops zombie SQL queries on subsequent DB writes`
    ```text
    Expected: true
      Actual: <false>
    SyncEngine.dispose() closes _retryChanges without closing watchOutboxEntries controllers or cancelling Drift rowsSub (done=false, postDisposeEmissions=1, zombieSelects=1).
    ```
  - `SC-14b: disposed SyncEngine is GC-collected even when a caller relied on engine.dispose() to close watchOutboxEntry`
    ```text
    Expected: null
      Actual: <Instance of 'SyncEngine<TestDatabase>'>
    Disposed SyncEngine was pinned in RAM and could not be GC-collected because db.streamQueries retained rowsSub -> emit() -> SyncEngine after engine.dispose().
    ```
- **Proposed Minimal Root-Cause Fix:**
  - In `watchOutboxEntries`: if `_disposed` is already `true`, return `const Stream.empty()`. On `retriesSub`, attach `onDone`: cancel `rowsSub` (unawaited), clear `latest`/`rowsSub`/`retriesSub`, and close `controller` (`if (!controller.isClosed) unawaited(controller.close())`) so `engine.dispose()` cleanly terminates every active watcher and breaks all retaining paths from `db.streamQueries`.

---

### SC-15 `[P1]` `[CPU / SQLite Plans & Missing Indexes]` — Full Table `SCAN` on `countStuckOutbox`, `TEMP B-TREE` Sorts on Multi-Kind Outbox Queries, and Unbounded Blocker Row Scans in `_unblockedPullKinds`

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/sync_database.dart:650-658, 759-764, 1006-1026, 1074-1104`
  - `packages/offline_first_sync_drift/lib/src/sync_engine.dart:1782-1795` (`_unblockedPullKinds`)
  - `packages/offline_first_sync_drift/lib/src/tables/outbox.dart:19-29`
- **Measured Ground Truth (real Drift SQLite `EXPLAIN QUERY PLAN`):**
  - **SC-15a (`countStuckOutbox(minTryCount: 5)` without `kinds`):**
    `Plan: [SCAN sync_outbox]` (full table scan with zero index!)
  - **SC-15b (3-kind `getOutboxEntries`, `getStuckOutbox`, `getUnresolvedConflicts`):**
    - `getOutboxEntries`: `SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)` → `LEFT-JOIN` → **`USE TEMP B-TREE FOR ORDER BY`**
    - `getStuckOutbox`: `SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)` → **`USE TEMP B-TREE FOR ORDER BY`**
    - `getUnresolvedConflicts`: `SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)` → `SEARCH sync_outbox_meta` → **`USE TEMP B-TREE FOR ORDER BY`**
    - *(Also, `getUnresolvedConflicts()` with no kind filter scans every outbox row along `idx_sync_outbox_ts` and probes `sync_outbox_meta` for every row because `substr(m.last_error, 1, ?) = ?` has no index on `sync_outbox_meta`.)*
  - **SC-15c (`SyncEngine._unblockedPullKinds`):**
    `SQL: SELECT DISTINCT kind FROM sync_outbox WHERE kind IN (?) AND try_count < ?`
    `Plan: [SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)]` — walks and heap-fetches **every queued row** of every blocker kind (e.g. 10,000 `wallet_deltas`!) just to check whether at least 1 non-stuck op exists!
- **Failing Proof Tests:**
  - `SC-15a: countStuckOutbox (all kinds) does not full-table SCAN sync_outbox` → `Plan: [SCAN sync_outbox]`
  - `SC-15b: multi-kind getOutboxEntries, getStuckOutbox, and getUnresolvedConflicts avoid TEMP B-TREE sorts` → all 3 produce `USE TEMP B-TREE FOR ORDER BY`
  - `SC-15c: _unblockedPullKinds checks blocker existence with O(1) EXISTS/LIMIT 1 or covering index instead of scanning every blocker row` → `Plan: [SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)]`
- **Proposed Minimal Root-Cause Fix:**
  - Add unary `+kind IN (...)` when `kindList.length > 1` in `_outboxEntries`, `getStuckOutbox`, and `getUnresolvedConflicts` (matching `takeOutbox` line 549) so SQLite walks `(ts)` in order with zero `TEMP B-TREE`.
  - Add covering index `idx_sync_outbox_try_kind ON sync_outbox (try_count, kind)` (or `(kind, try_count)`) so `countStuckOutbox`, `watchPendingPushCount`, and `_unblockedPullKinds` execute as index-only `COVERING INDEX` queries without heap-fetching `payload` blobs.
  - Rewrite `_unblockedPullKinds` using `WHERE EXISTS (SELECT 1 FROM sync_outbox WHERE kind = blocker AND try_count < ? LIMIT 1)` (e.g. `WITH blockers(kind) AS (VALUES (?),(?)) SELECT kind FROM blockers WHERE EXISTS (SELECT 1 FROM sync_outbox o WHERE o.kind = blockers.kind AND o.try_count < ?)`) so SQLite stops at the **first** matching row per blocker kind ($O(1)$ per kind instead of $O(N)$).
- **Stage-3 Regression Guard (Carbon Review):**
  - When adding any new outbox index for `SC-15a`, update both `ensureSyncIndexes()` / `outbox.dart` (`@TableIndex`) AND the schema-index assertions in `test/outbox_indexes_test.dart` and `test/sync_probes.dart` (keeping Drift `.drift.dart` generated files in sync).

---

### SC-16 `[P1]` `[CPU / Algorithmic O(D^2)]` — `ConflictUtils.preservingMerge` Performs Quadratic $O(D^2)$ / $O(M \cdot D)$ Traversal on Nested Maps

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/conflict_resolution.dart:280-362` (`ConflictUtils._preservingMerge`)
- **Measured Ground Truth (deterministic `_CountingMap` value reads on a nested chain):**
  - `depth = 10` → **`140` map reads**
  - `depth = 20` → **`480` map reads**
  - Scaling ratio for `2×` depth: **`3.43×`** (quadratic $\Theta(D^2)$; linear $O(D)$ is `~2.00×`). On deeper nested JSON documents (up to `maxRowDepth = 256`), read count explodes to tens of thousands per conflict!
- **Root Cause & Impact:**
  - Pass 1 (lines 292–296) iterates every key of `server` and calls `_alike(key, local[key], server[key])` → `deepEquals(localVal, serverVal)`, recursively walking the **entire nested `Map` subtree**.
  - Pass 2 (lines 339–349) then recurses `_preservingMerge(localVal, serverVal, root: false)`, which executes Pass 1's `deepEquals` **all over again** on every child level (and overwrites `serverFieldsUsed` based on `nestedResult.serverFields.isEmpty`, proving Pass 1's `deepEquals` on nested maps was 100% redundant!).
- **Failing Proof Test:**
  - `SC-16: ConflictUtils.preservingMerge O(D^2) nested-map traversal merging a depth-20 nested map chain reads entries in O(D) rather than O(D^2) redundant deepEquals passes`
    ```text
    Expected: a value less than <2.5>
      Actual: <3.4285714285714284>
    ConflictUtils._preservingMerge runs deepEquals down the full nested subtree in Pass 1 and then recurses _preservingMerge in Pass 2, producing O(D^2) reads: depth=10 took 140 reads, depth=20 took 480 reads (ratio: 3.43x; linear is ~2.00x).
    ```
- **Proposed Minimal Root-Cause Fix:**
  - In `_preservingMerge`, defer `_alike` for keys that will be merged in Pass 2 (especially when `localVal is Map && serverVal is Map` or when `key` is overwritten by a local scalar/clear): only run `_alike` on `server` keys that Pass 2 did **not** handle (system fields, unchanged keys outside `changedFields`, or server-only keys), and derive `serverFieldsUsed` for nested maps solely from `nestedResult.serverFields.isNotEmpty`. This reduces nested-map merge complexity from $O(M \cdot D)$ to linear $O(M)$ and also skips wasted `deepEquals` on overwritten fields.
- **Stage-3 Regression Guard (Carbon Review):**
  - Preserve exact `List` equality semantics and nested `Map` `serverFieldsUsed` attribution (a nested map whose server values differ from local values must still include the parent key in `serverFields` whenever any server value was retained inside the merged child map, and exclude it when local overwrote every differing child).

---

### SC-17 `[P1]` `[CPU / SQL / Batching]` — `PullService` Runs Empty `runBatched([])` Round-Trips When `stored.isEmpty` & Binds `pageSize` Outbox `IN` Variables When `sync_outbox` Is Empty

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/services/pull_service.dart:397-437`
  - `packages/offline_first_sync_drift/lib/src/sync_database.dart:1162-1202` (`queuedEntityIds`)
- **Measured Ground Truth:**
  - **SC-17a:** Pulling a page of 20 unknown tombstones (fresh device, `stored.isEmpty`) still calls `_db.batch(...)` → `executor.runBatched(BatchedStatements([], []))` with **0 SQL statements** (`emptyBatches = 1`), paying an unnecessary Drift batch round-trip on every all-tombstone or all-waiting page.
  - **SC-17b:** Pulling 2 pages of 100 rows (= 200 rows) when `sync_outbox` is completely empty binds **`202` SQL variables** across 2 `SELECT DISTINCT entity_id FROM sync_outbox WHERE kind = ? AND entity_id IN (100 ?)` queries (allocating 3 copies of `ids` + 101 `Variable` objects + 100 B-tree probes per page; for 20 pages of 500 rows on initial sync, that is **10,020 bound variables** on an empty outbox!).
- **Failing Proof Tests:**
  - `SC-17a: pulling a page of unknown tombstones (stored.isEmpty) does not execute an empty Drift runBatched([]) round-trip` → `Expected: <0>, Actual: <1>`
  - `SC-17b: pulling pages when sync_outbox is empty avoids binding pageSize IN-clause variables per page` → `Expected: <= 10, Actual: <202>`
- **Proposed Minimal Root-Cause Fix:**
  - Guard `if (stored.isNotEmpty)` before `await _db.batch(...)` in `pull_service.dart:433`.
  - In `queuedEntityIds` (or `PullService._queuedIds`), when `ids` is large (e.g. `> 8`), run a cheap `SELECT 1 FROM sync_outbox WHERE kind = ? LIMIT 1` check first (1 bound variable, 1 B-tree probe) — returning `const {}` immediately with zero `Set`/`List`/`Variable` allocations and zero `IN (500 ?)` probes on the 99% common case where push already drained the outbox!

---

## Detailed Findings — `packages/offline_first_sync_drift_rest`

### SC-18 `[P1]` `[Network / Bandwidth Waste]` — `RestTransport._pushBatch` Discards Already-Succeeded Chunks When a Later Chunk Fails

- **Locations:**
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:723-760` (`_pushBatch`)
- **Measured Ground Truth:**
  - With `enableBatch: true, batchSize: 2, maxRetries: 0`, pushing 4 ops where chunk 1 (`op-1`, `op-2`) succeeds (`200 OK` with canonical `serverData`) and chunk 2 (`op-3`, `op-4`) fails (`503`):
    - `_pushBatch` **throws `TransportException(503)`** and **discards `op-1` and `op-2`'s `PushSuccess` results** that were already stored in `resultsById`.
    - `PushService` therefore never acknowledges `op-1`/`op-2` or writes back their canonical server rows, and re-transmits all already-applied chunks on the next sync.
- **Root Cause & Impact:**
  - Single-op `RestTransport.push` (`rest_transport.dart:633-672`) catches per-op transport failures and returns partial `BatchPushResult` (`PushSuccess` for completed ops + `PushError` for remaining ops) so `PushService` immediately commits progress.
  - `_pushBatch` instead lets any chunk exception escape lines 751–755, wiping out all prior chunks' progress on multi-chunk batch pushes (e.g. 400 committed ops thrown away when chunk 5 of 5 hits a transient mobile disconnect!).
- **Failing Proof Test:**
  - `SC-18: when chunk 1 succeeds (200 OK) and chunk 2 fails (503), push() preserves chunk 1 PushSuccess results instead of throwing and forcing re-upload of already-applied ops`
    ```text
    Expected: null
      Actual: TransportException:<TransportException: HTTP error 503 (status: 503)>
    Chunk 1 already committed op-1 & op-2 on the server, but _pushBatch threw TransportException: HTTP error 503 (status: 503) and discarded their PushSuccess results (forcing PushService to re-upload them next sync).
    ```
- **Proposed Minimal Root-Cause Fix:**
  - In `_pushBatch`: when a chunk throws after at least one chunk has already populated `resultsById` (partial progress exists), record that error as `PushError` for the failed chunk's ops and any unattempted remaining ops (matching single-op `_notAttempted` semantics) and return `BatchPushResult` so `PushService` acknowledges and mirrors all committed chunks.
- **Stage-3 Regression Guard (Carbon Review):**
  - Return a partial `BatchPushResult` **only** when `>= 1` chunk actually succeeded; when zero chunks succeeded (e.g., chunk 1 itself failed), continue rethrowing to preserve backwards compatibility with `rest_transport_push_failures_test.dart:540`.

---

### SC-19 `[P1]` `[SSOT / Memory / CPU]` — `RestTransport` Clock SSOT Bypass (`DateTime.now()` vs `clock.now()`) & Per-Request `Map.from` / `Uri` Re-Parsing

- **Locations:**
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:1604` (`_retryAfter`: `DateTime.now().toUtc()`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:1269` (`_parseConflictMap`: `DateTime.now().toUtc()`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:1076-1079` (`_pushUpsert`: unconditional `Map.from(op.payloadJson)`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:456-466` (`_resolve`: re-parses immutable `base.queryParameters` & `base.pathSegments` on every request)
- **Measured Ground Truth:**
  - **SC-19a:** Under `FakeAsync(initialTime: 2020-01-01T12:00:00Z)` (which binds `package:clock`'s `clock.now()`), a `503` with `Retry-After: Wed, 01 Jan 2020 12:00:05 GMT` (+5s ahead of `clock.now()`, no `Date` header) retried immediately (`attempts = 2` at `t = 2s`, expected `1`) because `_retryAfter` compared against wall-clock `DateTime.now()`.
  - **SC-19b:** Under `withClock(Clock.fixed(2020-01-01T12:00:00Z))`, a timestamp-less `409` conflict stamped `serverTimestamp = 2026-12-31T11:53:48.733337Z` (wall clock) instead of `2020-01-01T12:00:00.000Z` (`clock.now()`).
  - **SC-19c:** `_pushUpsert` allocates a full `Map<String, Object?>.from(op.payloadJson)` copy even for creates (`baseUpdatedAt == null`) and `forcePush` (`force == true`) where `_baseUpdatedAt` is never added (proven behaviorally with `_CountingMap`: `21` key reads instead of `1` on both `push` create and `forcePush`); `_resolve` re-reads `base.pathSegments` and `base.queryParameters` on every HTTP call despite `base` being `final` (proven behaviorally with `_CountingUri`: `7` reads across 5 pulls + 2 pushes instead of `≤ 1`).
- **Failing Proof Tests:**
  - `SC-19a: HTTP-date Retry-After without Date header uses clock.now() instead of wall-clock DateTime.now()` → `Expected: <1>, Actual: <2>` (and after fix, advances `+3s` so retry completes cleanly before `transport.close()`)
  - `SC-19b: timestamp-less 409 conflict stamps serverTimestamp from clock.now() instead of wall-clock DateTime.now()` → `Expected: 2020-01-01 12:00:00.000Z, Actual: 2026-12-31 ...`
  - `SC-19c: RestTransport avoids unconditional Map.from copy on creates/force-push and caches immutable base Uri pathSegments/queryParameters` → `Expected: <1>, Actual: <21> (forcePush reads: 21; base.pathSegments reads across 5 pulls: 7; base.queryParameters reads: 7)`
- **Proposed Minimal Root-Cause Fix:**
  - Replace `DateTime.now().toUtc()` with `clock.now().toUtc()` at lines `1269` and `1604` (already imported at line `6`).
  - In `_pushUpsert`: only copy `op.payloadJson` when `op.baseUpdatedAt != null && !force` (`final payload = (op.baseUpdatedAt != null && !force) ? {...op.payloadJson, '_baseUpdatedAt': op.baseUpdatedAt!.toUtc().toIso8601String()} : op.payloadJson;`).
  - Precompute `_basePathSegments` and `_baseQueryParameters` once in `RestTransport`'s constructor.

---

## Verified Clean Areas (Checked in Round 2 — No Defect Found)

For completeness, the following areas were explicitly inspected and confirmed healthy:
- **`RestTransport._batchChunks` (`rest_transport.dart:765-824`):** Encodes each `Op` **once** via `JsonUtf8Encoder` into `BytesBuilder(copy: false)` even when `maxBatchBytes` triggers a chunk split — no duplicate per-op re-encoding.
- **`RestTransport` gzip path (`rest_transport.dart:1390-1400`, `gzip_codec_io.dart`):** Compresses once before the retry loop, skips bodies `< compressionThresholdBytes`, discards gzip output if not strictly smaller, and offloads `>= 32 KiB` to `Isolate.run`.
- **`http.Request.bodyBytes` in `RestTransport._TimedRequest` (`rest_transport.dart:349, 1714`):** `package:http` 1.7.0 `toUint8List` does not copy an existing `Uint8List`, and `_TimedRequest._parts` slices zero-copy via `Uint8List.sublistView`.
- **`EnqueuePushScheduler` & `SyncCancellationToken` (`internal/enqueue_push_scheduler.dart`, `internal/cancellation.dart`):** Properly cancel all debounce/deadline/delay timers and detach `onOutboxCommittedListener` on `dispose()`.
