# `synchronize_cache` Performance, Memory/GC, SSOT, Bloat & God-Object Audit Report

- **Scope:** `/Users/obenkucuk/dev/synchronize_cache` (`packages/offline_first_sync_drift` and `packages/offline_first_sync_drift_rest`)
- **Stage:** Stage 1 — Audit & Deterministic Failing Proof Tests Only (**0 production `lib/` edits**, **0 commits**)
- **SDK:** Dart `3.14.0` / Flutter `3.50.0` (`.fvmrc`)
- **Static Analysis Gate:** `fvm dart analyze --fatal-infos` on both new audit test files → **0 issues**
- **Proof Suites:**
  - `packages/offline_first_sync_drift/test/audit/perf_ssot_god_object_audit_test.dart` — **15/15 failing proofs** (`SC-1`..`SC-9`)
  - `packages/offline_first_sync_drift_rest/test/audit/rest_perf_ssot_audit_test.dart` — **6/6 failing proofs** (`SC-10`..`SC-12`)

---

## Executive Summary

| ID | Package | Severity | Category | Summary | Measured Ground Truth |
|---|---|---|---|---|---|
| **SC-1** | `core` | **P0** | CPU / SQL N+1 | `PushService` + `SyncDatabaseMixin.rebaseQueuedOutboxOps` / `_carryServerRow` execute a duplicate `queuedEntityIds` `SELECT` + `3N` per-entity SQL round-trips & `N` separate Drift batches | `N = 30` entities → `queuedIdSelects=2`, `rebaseUpdates=30`, `carrySelects=30`, `driftBatches=31` (expected `O(1)` per kind: `≤ 2`) |
| **SC-2** | `core` | **P0** | CPU / SQL Stampede | `SyncEngine._foreignKeys()` caches only the resolved value, not the in-flight `Future` → $O(K^2)$ `PRAGMA foreign_key_list` stampede on concurrent multi-kind sync | `K = 4` tables → `16` `PRAGMA foreign_key_list` queries (`4 × 4`, expected `≤ 4`) |
| **SC-3** | `core` | **P1** | CPU / SQL Write Amp | `PushService` unconditionally JSON-encodes & commits a `sync_outbox_meta` conflict mark before synchronous/automatic strategies (`serverWins`, `autoPreserve`, `alreadyOnServer`) only to delete it immediately, plus splits settlement into 3 transactions with 2× `queuedEntityIds` | `10` `serverWins` conflicts → `10` wasted `INSERT sync_outbox_meta` conflict marks, `20` `queuedEntityIds` `SELECT`s, `22` transactions |
| **SC-4** | `core` | **P1** | CPU / Redundant SerDe | Unnecessary `toJson()` on every pulled row when optional `getId` is omitted; double `toJson(after)` in `SyncEntityWriter.replaceAndEnqueueDiff` (contradicting its own comment); **triple** `fromJson()` on identical `conflict.serverData` for `serverWins` | Pull `50` rows → `50` `toJson` calls (expected `0`); `replaceAndEnqueueDiff` → `2` `toJson(after)` calls (expected `1`); 1 `serverWins` conflict → `3` `fromJson` calls (expected `1`) |
| **SC-5** | `core` | **P1** | CPU / Memory / SQL | `_foldIntoQueued` fetches & `jsonDecode`s discarded `payload` when `changedFields == null`; `getOutboxEntries` executes SQL `WHERE 0` on empty filters & drops `WHERE entity_id IN` for `> 500` IDs (full-table scan); `OutboxService.hasOperations` executes `SELECT * ORDER BY` + full JSON decode for a `bool` | `_foldIntoQueued` selects `payload` & `changed_fields`; empty filters run `2` `SELECT`s; `501` IDs run `1` unfiltered full-table scan; `hasOperations` runs `SELECT * FROM sync_outbox ORDER BY ts, rowid LIMIT ?` |
| **SC-6** | `core` | **P1** | CPU / Memory / GC | `SyncEngine.watchOutboxEntries` / `watchOutboxEntry` re-emit duplicate snapshots & re-allocate lists on every unrelated kind write/retry (`_retryChanges` is untyped `void` + no `ListEquality` distinctness) | Watching `test_item/t1` during unrelated `card` writes & 3 retry waves → `14` identical `[]` emissions (expected `1`) |
| **SC-7** | `core` | **P1** | CPU / SQL Overhead | Every incremental pull sync executes `2` separate `SELECT`s on `sync_cursors` (`__full_resync__`, `__full_resync_in_progress__`); `BasePrecisionRecovery` executes `SELECT *` + full `table.map` + `toJson()` on millisecond-timestamp updates even on `SynchronizableTable`s | `2` sequential `sync_cursors` meta `SELECT`s per sync; `1` `SELECT *` + `10` `toJson()` calls for `10` ms-timestamp updates |
| **SC-8** | `core` | **P1** | SSOT / Wrapper Bloat | `OutboxService.getStuck` / `resetStuck` swallow `ArgumentError` into `DatabaseException` (unlike `deleteStuck`/`purgeExcess`); `Op` lacks `baseUpdatedAt` (`_baseOf` duplicated `2×` in core + `1×` in rest); `_delay` copy-pasted `2×`; raw system-field literals in `ChangedFieldsDiff`; unescaped SQL table/column quotes at `10` sites across `4` files | `outbox.getStuck(minTryCount: 0)` throws `DatabaseException`; `opBaseHasField=false`, `_baseOf=2`, `_delay=2`, `ChangedFieldsDiff` references `SyncFields=false`, unescaped SQL identifier quotes=`10` |
| **SC-9** | `core` | **P1** | God Object / Bloat | `sync_engine.dart` (`1,531` non-comment code lines; `2,129` total, 7 tangled responsibilities) exceeds the `1,250`-code-line decomposition ceiling, and `outbox_service.dart` (`247` code lines; `321` total) repeats 1-to-1 try/catch wrappers (target `≤ 180` code lines via `_guard<T>`) | `sync_engine.dart`: `1,531` code lines (ceiling `≤ 1,250`); `outbox_service.dart`: `247` code lines (ceiling `≤ 180`) |
| **SC-10** | `rest` | **P1** | Concurrency / Throughput | `RestTransport.push` (`pushConcurrency > 1`) and `_pushBatch` (`pushConcurrency > 1`) use lockstep `Future.wait` wave barriers instead of a sliding worker pool, stalling `C - 1` slots behind any slow/retrying request | `pushConcurrency: 2`, 4 ops/chunks: completing #2 while #1 is in flight leaves slot 2 idle (`started: ['1', '2']` / `['op-1', 'op-2']`, #3 never starts) |
| **SC-11** | `rest` | **P0** | Memory/GC / UTF-8 / SSOT | `RestTransport` calls `res.body` + `jsonDecode` at `5` separate sites instead of a single fused UTF-8 JSON decoder (`utf8.decoder.fuse(json.decoder)` / `json.fuse(utf8)` on `res.bodyBytes`) — allocating full intermediate `String` copies (up to 32–64 MiB) AND corrupting UTF-8 to Latin-1 mojibake on `text/html`, headerless, `409`, batch, and BOM responses | `'İstanbul Café 🚀'` decoded as `'Ä°stanbul CafÃ© ðŸš€'`; `5` unfused `res.body` + `jsonDecode` sites (`usesFusedDecoder=false`) |
| **SC-12** | `rest` | **P1** | God Object / SSOT Drift | `rest_transport.dart` (`1,174` non-comment code lines; `1,738` total, ceiling `≤ 950` code lines) tangles 6 domains, duplicates core's FNV-1a `_fingerprint` (`0x811c9dc5`), and `createRestSyncEngine` omits `RestTransport.maxResponseBytes` | `rest_transport.dart`: `1,174` code lines (ceiling `≤ 950`); `duplicatedFnv=true`; `Function.apply(createRestSyncEngine, {#maxResponseBytes: 16})` throws `NoSuchMethodError` |

---

## Detailed Findings — `packages/offline_first_sync_drift`

### SC-1 `[P0]` `[CPU / SQL N+1]` — `PushService` + `SyncDatabaseMixin.rebaseQueuedOutboxOps` / `_carryServerRow` Execute `3N + 2` SQL Round-Trips & `N` Separate Drift Batches

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/services/push_service.dart:324-326, 373-380`
  - `packages/offline_first_sync_drift/lib/src/sync_database.dart:1248-1336` (`rebaseQueuedOutboxOps`, `_carryServerRow`)
  - Also triggered in `packages/offline_first_sync_drift/lib/src/services/stuck_operations_service.dart:300, 348-351` (`_handOver`)
- **Measured Ground Truth (`N = 30` entities with 1 queued follow-up op each):**
  - `queuedIdSelects = 2` (duplicate `SELECT DISTINCT entity_id FROM sync_outbox` inside the same transaction)
  - `rebaseUpdates = 30` (1 separate `UPDATE sync_outbox SET base_updated_at = ? ...` per entity)
  - `carrySelects = 30` (1 separate `SELECT op_id, payload, changed_fields FROM sync_outbox ...` per entity)
  - `driftBatches = 31` (`1` write-back batch + `30` separate per-entity `_carryServerRow` Drift `batch()` invocations)
  - **Total: `92` rebase/carry SQL statements + `30` Drift batches** instead of `O(1)` (`1` batched `SELECT` + `1` batched `UPDATE` per kind chunk).
- **Root Cause & Impact:**
  1. `PushService` calls `_outbox.queued(serverRowsByEntity.keys)` (line 326) to discover `waiting`, then passes only `waiting` into `_outbox.rebaseAll(...)` (line 374), which calls `rebaseQueuedOutboxOps(...)` and immediately re-runs `queuedEntityIds(kind, ids)` (line 1263) on IDs already verified to be queued inside the exact same transaction.
  2. `rebaseQueuedOutboxOps` loops `for (final entityId in queuedIds)` and invokes `rebaseOutboxOps(...)` (`1 UPDATE` + `markTablesUpdated`) and `_carryServerRow(...)` (`1 SELECT` + `1 batch()` + `markTablesUpdated`) sequentially per entity. On a Drift background isolate, every per-entity query incurs full isolate message round-trips and repeated `sync_outbox` table invalidations.
- **Failing Proof Test:**
  - `SC-1: Push write-back & rebaseQueuedOutboxOps N+1 SQL explosion rebasing 30 entities with queued follow-up ops executes O(1) SQL round-trips instead of 3N+2`
  - Failure output:
    ```text
    Expected: a value less than or equal to <2>
      Actual: <30>
       Which: is not a value less than or equal to <2>
    Rebasing 30 entities should batch base_updated_at updates in O(1) statements, not 1 UPDATE per entity (measured for 30 entities: queuedIdSelects=2, rebaseUpdates=30, carrySelects=30, driftBatches=31).
    ```
- **Proposed Minimal Root-Cause Fix:**
  - In `rebaseQueuedOutboxOps` (with an internal `alreadyVerifiedQueued: true` or direct batch query): for each kind (chunked by `maxSqlVariables`), run **one** `SELECT op_id, entity_id, op, payload, changed_fields, base_updated_at FROM sync_outbox WHERE kind = ? AND entity_id IN (...)` — this simultaneously identifies which entities have queued ops, reads payloads/changedFields for carry, AND determines which ops have non-null `base_updated_at`.
  - Compute the updated `(base_updated_at, payload)` in memory and persist all updates in **one** single `batch(...)` call per kind chunk (`O(1)` statements & `1` `markTablesUpdated`). In `PushService`, skip the duplicate `queuedEntityIds` call by letting the rebase step take `waiting` directly.
- **Stage-3 Regression Guard (Carbon Review):**
  - Use typed Drift `b.update(_outbox, ...)` inside `batch(...)` (never raw DML `customStatement`, which would bypass Drift stream-query table invalidation), and do **not** add an outer `transaction()` wrapper inside `rebaseQueuedOutboxOps` so callers already inside a transaction do not pay nested `SAVEPOINT` overhead.

---

### SC-2 `[P0]` `[CPU / SQL Stampede]` — `SyncEngine._foreignKeys()` Lacks In-Flight `Future` Deduplication ($O(K^2)$ `PRAGMA foreign_key_list` Stampede)

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/sync_engine.dart:1745-1751` (`_foreignKeys()`)
  - `packages/offline_first_sync_drift/lib/src/sync_engine.dart:877-887, 1182-1188`
- **Measured Ground Truth (`K = 4` registered tables, `pullBlockedByOutboxKinds` non-empty, default `batchMultiKindSync: false`):**
  - Expected `PRAGMA foreign_key_list` queries: `≤ 4` (`1` per registered table).
  - Actual `PRAGMA foreign_key_list` queries: **`16`** (`4 × 4 = K²`). For a 15-table app this explodes to **225 `PRAGMA` queries** on first sync.
- **Root Cause & Impact:**
  - `_foreignKeys()` writes `_cachedForeignKeys ??= await _loadForeignKeys()`, caching only the resolved record rather than the in-flight `Future` (unlike `_outboxIndexesReady ??= _createOutboxIndexes()` and `_ownerClaimed ??= _db.claimSyncOwner(owner)` in the same class).
  - Under default `batchMultiKindSync: false`, `_runSync` launches `K` concurrent `_runForKind` runs via `Future.wait`. All `K` runs see `_cachedForeignKeys == null` simultaneously and each scans all `K` tables with `PRAGMA foreign_key_list`.
- **Failing Proof Test:**
  - `SC-2: SyncEngine._foreignKeys O(K^2) PRAGMA stampede concurrent multi-kind sync inspects PRAGMA foreign_key_list once per table (K = 4), not K^2 (16)`
  - Failure output:
    ```text
    Expected: a value less than or equal to <4>
      Actual: <16>
       Which: is not a value less than or equal to <4>
    4 registered tables should execute at most 4 PRAGMA foreign_key_list queries on first sync; missing in-flight Future deduplication caused 16 PRAGMA queries (K^2).
    ```
- **Proposed Minimal Root-Cause Fix:**
  - Memoize the in-flight `Future` (`Future<_ForeignKeyGraph>? _foreignKeysFuture;`), clearing it only on error (matching `_ensureOutboxIndexes` / `_checkOwner`), so concurrent callers share a single `_loadForeignKeys()` execution (`K` PRAGMAs total).

---

### SC-3 `[P1]` `[CPU / SQL Write Amplification]` — Automatic Conflicts Persist & Immediately Delete Transient JSON Conflict Marks and Duplicate `queuedEntityIds` Across 3 Transactions

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/services/push_service.dart:416-580` (lines `428-434`, `544-567`)
  - `packages/offline_first_sync_drift/lib/src/services/conflict_service.dart:257, 388, 675-694` (`_writeServerRow`)
- **Measured Ground Truth (`10` `serverWins` conflicts in one push batch):**
  - `conflictMarkWrites = 10` (`INSERT INTO sync_outbox_meta` with full JSON-serialized `Unresolved conflict: {...}`, immediately deleted milliseconds later by `ack`!)
  - `queuedIdLookups = 20` (`2` `SELECT DISTINCT entity_id FROM sync_outbox` queries per conflict: once in `ConflictService._writeServerRow`, once again in `PushService` → `_outbox.rebaseAll`)
  - `transactions = 22` (`2` separate transactions per conflict + push batch transactions)
- **Root Cause & Impact:**
  - `PushService` calls `_outbox.recordConflict(...)` unconditionally on line 428 before calling `_conflictService.resolve(...)` — even when the effective strategy is synchronous/automatic (`serverWins`, `clientWins`, `lastWriteWins`, `merge`, `autoPreserve`) or `_alreadyOnServer` resolves it with zero user interaction.
  - Every automatic conflict therefore pays: `jsonEncode(conflict.serverData)` + a standalone `sync_outbox_meta` write commit + `_outboxMeta` stream watcher wake-ups showing a transient bogus `hasUnresolvedConflict: true` badge + a second transaction in `_writeServerRow` + a third transaction in `PushService` that immediately deletes the conflict mark and re-queries `queuedEntityIds`.
- **Failing Proof Test:**
  - `SC-3: Automatic conflict write amplification & duplicate queries resolving 10 serverWins conflicts does not persist transient sync_outbox_meta conflict marks or duplicate queuedEntityIds`
  - Failure output:
    ```text
    Expected: <0>
      Actual: <10>
    Automatic serverWins conflicts resolve synchronously without a user dialog and should not serialize/write+delete sync_outbox_meta conflict marks (measured for 10 serverWins conflicts: conflictMarkWrites=10, queuedIdLookups=20, transactions=22).
    ```
- **Proposed Minimal Root-Cause Fix:**
  - Move `recordConflict(...)` into `ConflictService` right before invoking an actual `ConflictStrategy.manual` resolver (or when returning `DeferResolution` / undecided manual conflict) — so `serverWins`, `autoPreserve`, `clientWins`, `lastWriteWins`, `merge`, and `_alreadyOnServer` incur **0** `sync_outbox_meta` conflict-mark writes.
  - Combine `_writeServerRow` + `ack` + `rebase` for a settled conflict into a single transaction that checks `queuedEntityIds` **once** (passing the parsed `Insertable` back from `ConflictService` to `PushService` or settling inside one shared helper).
- **Stage-3 Regression Guard (Carbon Review):**
  - Keep standalone `ConflictService.resolve()` callers and unit-test `_StubConflictService` doubles working unchanged (e.g., preserve existing `ConflictService` public constructor/behavior while allowing `PushService` to opt into deferred write-back/settlement).

---

### SC-4 `[P1]` `[CPU / Redundant Serialization]` — `toJson()` Called on Pure Pulls & Twice in `SyncEntityWriter`, and `fromJson()` Called 3× on Identical `conflict.serverData`

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/services/pull_service.dart:358-370`
  - `packages/offline_first_sync_drift/lib/src/internal/server_rows.dart:44-53`
  - `packages/offline_first_sync_drift/lib/src/sync_writer.dart:186-192, 214-239, 258-274`
  - `packages/offline_first_sync_drift/lib/src/services/push_service.dart:257, 477, 496`
  - `packages/offline_first_sync_drift/lib/src/services/conflict_service.dart:388, 678`
- **Measured Ground Truth:**
  - **SC-4a:** Pure pull of `50` rows with `SyncableTable` matching `SyncEngine`'s own documented example (`getId` omitted) → **`50` `toJson()` calls** (expected `0`).
  - **SC-4b:** `SyncEntityWriter.insertAndEnqueue` + `replaceAndEnqueueDiff(before: v1, after: v2)` with `getId` omitted → **`v2` serialized `2` times** (expected `1`, directly contradicting line 258's comment *"serialize `after` once, for the diff and for the op"*) and `v1` serialized `3` times (`2` in `insertAndEnqueue` + `1` in `replaceAndEnqueueDiff`).
  - **SC-4c:** Resolving **1** `serverWins` conflict → **`3` `fromJson()` calls** (plus `3` `nestsDeeperThan()` walks) on the **exact same `conflict.serverData` map**:
    1. `PushService._whyUnusable` (`push_service.dart:257`) → `parseServerRow(..., buildInsertable: false)` → `fromJson` #1 (result discarded)
    2. `ConflictService._writeServerRow` (`conflict_service.dart:678`) → `parseServerRow(...)` → `fromJson` #2
    3. `PushService._whyUnusable` (`push_service.dart:477`) → `parseServerRow(..., buildInsertable: false)` → `fromJson` #3!
- **Failing Proof Tests:**
  - `SC-4a: pure pull without optional getId does not invoke toJson() on every pulled row` → `Expected: <0>, Actual: <50>`
  - `SC-4b: SyncEntityWriter.insertAndEnqueue and replaceAndEnqueueDiff without getId serialize each target entity once, not twice` → `Expected: <1>, Actual: <2> (actual v2=2, v1=3)`
  - `SC-4c: resolving a serverWins conflict parses serverData with fromJson() once, not three times` → `Expected: <1>, Actual: <3>`
- **Proposed Minimal Root-Cause Fix:**
  - Add an internal `idOf(T entity, {Map<String, Object?>? json})` helper on `SyncableTable` (or `idFromJson(Map<String, Object?>)`): when `getId != null`, use `getId(entity)`; when `getId == null` and the caller already holds `json` (`PullService`, `parseServerRow`, `SyncEntityWriter`), read `SyncFields.idFields` directly from `json` with **zero** `toJson()` re-serialization.
  - In `PushService` + `ConflictService`, validate/parse `conflict.serverData` **once** (passing the `ParsedServerRow` or skipping redundant `_whyUnusable` on `result.serverData` when `identical(result.serverData, conflict.serverData)` or already validated inside `_writeServerRow`).

---

### SC-5 `[P1]` `[CPU / Memory / SQL]` — Outbox Coalescing Decodes Discarded Payload, `getOutboxEntries` Runs `WHERE 0` & Full-Table Scans `> 500` IDs, `OutboxService.hasOperations` Hydrates Full `Op` for a Bool

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/sync_database.dart:343-390` (`_foldIntoQueued`)
  - `packages/offline_first_sync_drift/lib/src/sync_database.dart:605-675, 704` (`getOutboxEntries`, `_outboxEntries`)
  - `packages/offline_first_sync_drift/lib/src/services/outbox_service.dart:185-188` (`hasOperations`)
- **Measured Ground Truth:**
  - **SC-5a:** `enqueueCoalescing` with `changedFields == null` executes `SELECT op_id, op, payload, changed_fields, try_count, ...` and calls `jsonDecode` on both `payload` and `changed_fields`, then immediately discards both (`payload = op.payloadJson; changed = null`).
  - **SC-5b:** `getOutboxEntries(kinds: const {})` and `getOutboxEntries(ids: const {})` execute **`2` SQL `SELECT ... WHERE 0` queries** instead of short-circuiting (`0`); passing `501` IDs (`> maxSqlVariables = 500`) drops `WHERE entity_id IN (...)` completely (`unfilteredFullScans = 1`), reading and hydrating **every row in `sync_outbox`** into Dart (and decoding every conflict mark JSON blob via `decodeConflictMark(lastError) != null` at line 704) before filtering in `_onlyIds`.
  - **SC-5c:** `OutboxService.hasOperations()` delegates to `take(limit: 1)`, executing `SELECT * FROM sync_outbox ORDER BY ts, rowid LIMIT ?` and running `jsonDecode` on the row's full `payload` and `changed_fields` just to check `ops.isNotEmpty`.
- **Failing Proof Tests:**
  - `SC-5a: enqueueCoalescing with changedFields == null does not fetch the discarded previous payload column from SQLite` → `Expected: not contains 'payload', Actual: 'SELECT op_id, op, payload, changed_fields, ...'`
  - `SC-5b: getOutboxEntries short-circuits empty filters (0 SQL queries) and chunks >500 ids in SQL instead of full-table scanning sync_outbox` → `actual emptyFilterSelects: 2; unfilteredFullScans for 501 ids: 1`
  - `SC-5c: OutboxService.hasOperations checks existence without SELECT * full payload hydration or ORDER BY` → `Expected: not contains 'SELECT *', Actual: 'SELECT * FROM sync_outbox ORDER BY ts, rowid LIMIT ?'`
- **Proposed Minimal Root-Cause Fix:**
  - `_foldIntoQueued`: when `op.changedFields == null`, select only `op_id, op, try_count, EXISTS(...) AS never_taken` and skip both `jsonDecode` calls completely.
  - `getOutboxEntries` / `watchOutboxEntries`: short-circuit empty `kinds`/`ids` (`Future.value(const [])` / `Stream.value(const [])`, matching `watchOutboxCount`); for `ids.length > maxSqlVariables` (accounting for `kinds.length`), query in `maxSqlVariables`-sized chunks in SQL and merge-sort the matched rows rather than full-table scanning `sync_outbox`. Also check `isConflictMark(lastError)` without allocating a full `ConflictMark` + `serverData` `Map` when only a `bool` is needed.
  - `OutboxService.hasOperations`: run `SELECT 1 FROM sync_outbox [WHERE kind IN (...)] LIMIT 1` (no `SELECT *`, no `ORDER BY`, no `jsonDecode`).
- **Stage-3 Regression Guard (Carbon Review):**
  - Keep `decodeConflictMark`'s prefix & JSON-validity guard intact (do not treat arbitrary strings merely starting with `'Unresolved conflict: '` as valid conflict marks if existing malformed-mark tests expect `decodeConflictMark(raw) != null` semantics).

---

### SC-6 `[P1]` `[CPU / Memory / GC]` — `SyncEngine.watchOutboxEntries` / `watchOutboxEntry` Re-Emits Spurious Identical Snapshots on Unrelated Kind Writes & Retries

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/sync_engine.dart:442, 544, 659, 1382-1435, 1484-1495`
- **Measured Ground Truth:**
  - Subscribing to `engine.watchOutboxEntry('test_item', 't1')` (an already-synced row returning `[]`) while an unrelated kind (`'card'`) enqueues 1 write and fails 3 backoff retries produces **`14` identical `[]` emissions** instead of **`1`**.
- **Root Cause & Impact:**
  - `_retryChanges` is an untyped `StreamController<void>` carrying no affected-kind set; every retry schedule/drop calls `emit()` on **every** active `watchOutboxEntries` / `watchOutboxEntry` subscriber regardless of its `kinds` filter or whether `latest` is empty.
  - In addition, Drift's table-level stream invalidation on `sync_outbox` / `sync_outbox_meta` re-emits `[]` to every item watcher whenever any unrelated kind writes to the outbox, and `watchOutboxEntries` never deduplicates identical consecutive `List<OutboxEntry>` snapshots (even though `OutboxEntry` implements value `==`/`hashCode`!).
  - In a UI displaying 100 list-item sync badges (`watchOutboxEntry`), background retries on one unrelated kind trigger `100 × N` spurious list allocations and Flutter widget rebuilds.
- **Failing Proof Test:**
  - `SC-6: watchOutboxEntry spurious re-emissions on unrelated retries watching test_item/t1 does not emit duplicate snapshots when unrelated kind 'card' schedules retries`
  - Failure output:
    ```text
    Expected: an object with length of <1>
      Actual: [[], [], [], [], [], [], [], [], [], [], [], [], [], []]
       Which: has length of <14>
    Unrelated `card` writes/retries forced watchOutboxEntry(test_item, t1) to re-emit 14 identical empty lists instead of 1.
    ```
- **Proposed Minimal Root-Cause Fix:**
  - Carry the changed `Set<String>` of kinds on `_retryChanges` (ignore retry events that do not intersect `kinds` or `latest`), skip emitting on retry updates when `latest.isEmpty`, and deduplicate emitted snapshots with `const ListEquality<OutboxEntry>().equals(previous, next)` before `controller.add(next)`.

---

### SC-7 `[P1]` `[CPU / SQL Overhead]` — Per-Sync Double `sync_cursors` Queries & `BasePrecisionRecovery` `SELECT *` + `toJson()` Fallback

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/sync_engine.dart:838-845`
  - `packages/offline_first_sync_drift/lib/src/services/cursor_service.dart:49-67`
  - `packages/offline_first_sync_drift/lib/src/internal/base_precision.dart:97-136`
- **Measured Ground Truth:**
  - **SC-7a:** Every incremental pull `sync()` runs **`2` sequential `SELECT`s** against `sync_cursors` (`WHERE kind = '__full_resync__'` then `WHERE kind = '__full_resync_in_progress__'`) before pulling (plus `K` more individual `SELECT`s in `PullService`).
  - **SC-7b:** Pushing `10` updates with standard millisecond-precision `baseUpdatedAt` (`microsecond == 0`, as produced by JS/Node/epoch-ms/RFC3339-ms backends) on a `SynchronizableTable` with optional `getUpdatedAt` omitted executes **`SELECT * FROM "test_items"`** (fetching all columns including large TEXT/BLOB fields) + full `table.map` + **`10` `toJson()` calls** — then discards all 10 results because `local.microsecond == 0`.
- **Failing Proof Tests:**
  - `SC-7a: incremental sync reads full-resync metadata from sync_cursors in at most 1 query, not 2 sequential SELECTs` → `Expected: <= 1, Actual: <2>`
  - `SC-7b: BasePrecisionRecovery on a SynchronizableTable projects only id + updated_at (no SELECT * and no toJson() fallback calls)` → `Expected: <0>, Actual: <1> (actual selectStars: 1, toJsonCalls: 10 for 10 updates)`
- **Proposed Minimal Root-Cause Fix:**
  - Add a batch `getCursors(Set<String> kinds)` (`SELECT kind, ts, last_id FROM sync_cursors WHERE kind IN (...)`) so `SyncEngine` reads both full-resync meta keys (and optionally pull cursors) in **1** SQL round-trip.
  - In `BasePrecisionRecovery._readLocalVersions`: when `tableConfig.table is SynchronizableTable` and `tableConfig.getUpdatedAt == null` (or the table's `updated_at` column is known), select **only** `SELECT "<idCol>", "<updatedAtCol>" FROM "<table>" WHERE "<idCol>" IN (...)` and decode the `DateTimeColumn` directly via Drift's `mapFromDatabaseResponse` — eliminating `SELECT *`, full entity mapping, and `toJson()` completely.

---

### SC-8 `[P1]` `[SSOT / Wrapper Bloat]` — `OutboxService` `ArgumentError` Swallowing Drift & Structural SSOT Duplication

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/services/outbox_service.dart:171-182, 268-311` (`getStuck`, `resetStuck` vs `deleteStuck`, `purgeExcess`)
  - `packages/offline_first_sync_drift/lib/src/op.dart:11-30, 76, 138` (missing `Op.baseUpdatedAt`)
  - `packages/offline_first_sync_drift/lib/src/services/push_service.dart:619-622, 686-690` (`_baseOf`, `_delay`)
  - `packages/offline_first_sync_drift/lib/src/services/conflict_service.dart:696-700, 765-778` (`_delay`, `_fingerprint`)
  - `packages/offline_first_sync_drift/lib/src/internal/base_precision.dart:86-89, 111-112` (`_baseOf`, unescaped SQL quoting)
  - `packages/offline_first_sync_drift/lib/src/changed_fields.dart:38-50` (raw string literals duplicating `SyncFields`)
  - `packages/offline_first_sync_drift/lib/src/sync_database.dart:32-37, 1570` (`_softDeleteFields`, unescaped `DELETE FROM "$tableName"`)
  - `packages/offline_first_sync_drift/lib/src/services/pull_service.dart:136, 367` (unescaped SQL quoting, `deletedAt ?? deleted_at` precedence vs `conflict_resolution.dart:141`'s `deleted_at ?? deletedAt`)
  - `packages/offline_first_sync_drift/lib/src/services/stuck_operations_service.dart:379-380, 419` (unescaped SQL quoting)
- **Measured Ground Truth:**
  - `OutboxService.deleteStuck(minTryCount: 0)` throws `ArgumentError`, while `OutboxService.getStuck(minTryCount: 0)` and `OutboxService.resetStuck(minTryCount: 0)` swallow `ArgumentError` and throw `DatabaseException`.
  - `opBaseHasField=false`; `_baseOf` switch duplicated `2` times in core (`push_service.dart`, `base_precision.dart`) + `1` inline switch in `rest_transport.dart:818`; `_delay` copy-pasted identically `2` times (`push_service.dart:686`, `conflict_service.dart:696`); `ChangedFieldsDiff` references `SyncFields` = `false` (hardcodes 11 raw field literals); unescaped SQL identifier interpolations (`FROM|WHERE|SELECT "$...`) = `10` matches across `4` files (`sync_database.dart:1570`, `pull_service.dart:136-137`, `base_precision.dart:111-112`, `stuck_operations_service.dart:379-380, 419`).
- **Failing Proof Tests:**
  - `SC-8a: OutboxService.getStuck and resetStuck preserve ArgumentError consistently with deleteStuck and SyncDatabaseMixin` → `threw DatabaseException instead of ArgumentError`
  - `SC-8b: core package maintains SSOT (Op.baseUpdatedAt on base class, single _delay helper, unified SQL quoting, no raw field literals)` → `opBaseHasField=false, _baseOf=2, _delay=2, ChangedFieldsDiff references SyncFields=false, unescaped SQL identifier quotes=10`
- **Proposed Minimal Root-Cause Fix:**
  - Unify `OutboxService` error wrapping into one tiny `_guard<T>(Future<T> Function() body)` helper that always preserves `ArgumentError` (cutting boilerplate across all 20 methods).
  - Promote `final DateTime? baseUpdatedAt;` onto `sealed class Op`, deleting all 3 `_baseOf` switches.
  - Move `delayWithCancellation(SyncCancellationToken?, Duration)` into `internal/cancellation.dart` and `quoteSqlIdentifier(String)` into `internal/sql_limits.dart` (or `internal/sql_utils.dart`), and build `ChangedFieldsDiff.defaultIgnoredFields` + `ConflictUtils.systemFields` directly from `SyncFields`.

---

### SC-9 `[P1]` `[God Object / Architectural Bloat]` — `SyncEngine` (`1,531` Code Lines) & `OutboxService` Wrapper Boilerplate (`247` Code Lines)

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/sync_engine.dart` — **`1,531` non-comment code lines** (`2,129` total lines including doc comments)
  - `packages/offline_first_sync_drift/lib/src/services/outbox_service.dart` — **`247` non-comment code lines** (`321` total lines) of 1-to-1 `try/catch` pass-throughs
  - *(Note: `sync_database.dart` is `1,137` non-comment code lines — already within 1,200 code lines once doc comments are excluded per `synchronize_cache/AGENTS.md` — so it is intentionally excluded from the file-size fail gate, and no speculative `OutboxStore`/`CursorStore` bypass layer is proposed.)*
- **Responsibility Breakdown:**
  - `SyncEngine` tangles **7 distinct subsystems** in one class:
    1. Async event-bus forwarding & microtask draining (`_forwardEvent`, `_stepEventDelivery`)
    2. Owner claim & outbox index bootstrap (`_checkOwner`, `_ensureOutboxIndexes`)
    3. Periodic auto-sync timer (`startAuto`, `stopAuto`)
    4. Push retry backoff scheduler + shared deadline timer + `watchOutboxEntries` retry-time overlay (`_retries`, `_armNextRetryTimer`, `_fireDueRetries`, `_withRetryTimes`, `watchOutboxEntries`)
    5. Single-flight per-kind / multi-kind / full-resync locking & phase joining (`_kindRuns`, `_fullResync`, `_joinResync`, `_runForKind`, `_runForKinds`, `_ensureFullResync`)
    6. SQLite FK graph introspection, topological sort, outbox-blocker SQL query, and leaf-first table clearing (`_loadForeignKeys`, `_sortByParents`, `_unblockedPullKinds`, `_clearSyncedRows`)
    7. Run execution & error reporting (`_reportedRun`, `_doSyncRun`, `_doFullResyncRun`, `_Run`)
  - `OutboxService` repeats identical `try { return await _db.X(...); } catch (e, st) { throw DatabaseException.fromError(e, st); }` boilerplate across ~20 methods (and drifted on `ArgumentError` rethrow in `SC-8a`).
- **Failing Proof Test:**
  - `SC-9: God-Object code-line ceiling & OutboxService wrapper bloat sync_engine.dart stays within 1,250 non-comment code lines and outbox_service.dart stays within 180 non-comment code lines`
  - Failure output:
    ```text
    Expected: a value less than or equal to <1250>
      Actual: <1531>
    sync_engine.dart has 1531 non-comment code lines (target <= 1,250 via retry_scheduler.dart + schema_graph.dart) and outbox_service.dart has 247 code lines (target <= 180 via shared _guard<T>).
    ```
- **Proposed Minimal Root-Cause Fix:**
  - Extract 2 focused internal collaborators out of `SyncEngine` (bringing `sync_engine.dart` cleanly `≤ 1,250` non-comment code lines without stripping documentation):
    - `internal/retry_scheduler.dart` (backoff timer, kind-scoped retry change stream, `withRetryTimes` overlay — fixes SC-6 cleanly)
    - `internal/schema_graph.dart` (future-deduplicated `PRAGMA foreign_key_list`, topological sort, blocker query, leaf-first clear — fixes SC-2 & SC-15c cleanly)
  - Collapse `OutboxService`'s repeated `try/catch` blocks into a single `_guard<T>` helper that always rethrows `ArgumentError` (fixing SC-8a and bringing `outbox_service.dart` cleanly `≤ 180` code lines).

---

## Detailed Findings — `packages/offline_first_sync_drift_rest`

### SC-10 `[P1]` `[Concurrency / Throughput]` — `RestTransport.push` & `_pushBatch` Use Lockstep `Future.wait` Wave Barriers Instead of a Sliding Concurrency Pool

- **Locations:**
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:637-658` (`push` with `pushConcurrency > 1`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:734-745` (`_pushBatch` with `pushConcurrency > 1`)
- **Measured Ground Truth (`pushConcurrency: 2`, 4 ops / 4 batch chunks):**
  - **SC-10a (`push`):** Ops `1` and `2` launch concurrently. When op `2` completes while op `1` is still in flight, slot 2 sits idle (`startedIds == ['1', '2']`) — op `3` never starts until op `1` finishes.
  - **SC-10b (`_pushBatch`):** Batch chunks `op-1` and `op-2` launch concurrently. When chunk `op-2` completes while `op-1` is still in flight, slot 2 sits idle (`startedChunks == ['op-1', 'op-2']`) — chunk `op-3` never starts until `op-1` finishes.
- **Root Cause & Impact:**
  - Both loops batch work into rigid slices of size `pushConcurrency` and `await Future.wait(slice)`. Any single slow request or `503`/`429` retry backoff (1s–120s) stalls all `pushConcurrency - 1` sibling slots, collapsing throughput by up to `pushConcurrency×`. In `_pushBatch`, wave buffering also holds `pushConcurrency` serialized `Uint8List` chunk bodies in RAM simultaneously while waiting for the slowest chunk, and `_pushBatchChunk` + `_pushBatch` build 2 redundant `Map<String, OpPushResult>` tables + 2 redundant `List<OpPushResult>` copies.
- **Failing Proof Tests:**
  - `SC-10a: push(pushConcurrency: 2) starts op #3 as soon as op #2 completes while op #1 is still in flight` → `Expected: contains '3', Actual: ['1', '2']`
  - `SC-10b: _pushBatch(pushConcurrency: 2) starts chunk #3 as soon as chunk #2 completes while chunk #1 is still in flight` → `Expected: contains 'op-3', Actual: ['op-1', 'op-2']`
- **Proposed Minimal Root-Cause Fix:**
  - Replace both wave-barrier loops with a small fixed worker pool (`math.min(pushConcurrency, total)` concurrent async workers pulling the next index/iterator item in a shared `while` loop), checking `blocked != null` before claiming each new op, and writing results directly into a pre-sized `List<OpPushResult?>` (eliminating the duplicate `resultsMap`/`resultsById` maps in `_pushBatch`).

---

### SC-11 `[P0]` `[Memory/GC / UTF-8 Correctness / SSOT]` — `RestTransport` Uses Unfused `res.body` + `jsonDecode` at 5 Sites (Intermediate String Allocation + Latin-1 Mojibake on Documented `text/html` / Headerless JSON)

- **Locations:**
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:528-531` (`pull`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:840` (`_pushBatchChunk`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:1197-1201` (`_successBody`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:1228-1231` (`_parseConflict`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:1345-1348` (`fetch`)
- **Measured Ground Truth:**
  - **SC-11a:** Returning UTF-8 JSON `'İstanbul Café 🚀'` with `Content-Type: text/html` (explicitly documented as supported in `rest_transport.dart:1188` for PHP/Django backends — and also hit whenever `Content-Type` is omitted) corrupts the payload to **`'Ä°stanbul CafÃ© ðŸš€'`** across `pull`, `push`, and `fetch` because `http.Response.body` falls back to `latin1.decode`.
  - **SC-11b:** While uploads use fused `_jsonUtf8 = JsonUtf8Encoder()`, downloads call `res.body` + `jsonDecode` at **`5` separate sites** (`usesFusedDecoder=false`), allocating a full intermediate UTF-16 `String` copy (up to 32–64 MiB for large pull pages) on every single JSON response and keeping `text` alive across the parse.
- **Failing Proof Tests:**
  - `SC-11a: JSON labelled text/html, without Content-Type, with UTF-8 BOM, or in 409/batch decodes UTF-8 directly while honoring explicit charset=iso-8859-1`
    ```text
    Expected: 'İstanbul Café 🚀'
      Actual: 'Ä°stanbul CafÃ© ðŸš€'
    ```
  - `SC-11b: RestTransport uses a single fused UTF-8 JSON decoder on bodyBytes instead of 5 separate res.body + jsonDecode allocations`
    ```text
    Expected: <0>
      Actual: <5>
    RestTransport already uses fused JsonUtf8Encoder on upload, but allocates full intermediate res.body Strings + jsonDecode at 5 separate sites (usesFusedDecoder=false).
    ```
- **Proposed Minimal Root-Cause Fix:**
  - Add a single shared fused UTF-8 JSON decoder (`static final _utf8Json = utf8.decoder.fuse(json.decoder);` or `json.fuse(utf8)`) in a shared `_decodeJsonBody(http.Response res)` helper that decodes `res.bodyBytes` directly (stripping a leading UTF-8 BOM `[0xEF, 0xBB, 0xBF]`, falling back to `res.body` only when an explicit non-UTF-8 `charset` header such as `charset=iso-8859-1` is present or when formatting bounded error diagnostics on `FormatException`). Use it uniformly across all 5 endpoints (`pull`, `_pushBatchChunk`, `_successBody`, `_parseConflict`, `fetch`).

---

### SC-12 `[P1]` `[God Object / SSOT Drift]` — `RestTransport` (`1,174` Code Lines), Duplicate FNV-1a Hashing & `createRestSyncEngine` Parameter Drift

- **Locations:**
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart` — **`1,174` non-comment code lines** (`1,738` total lines including doc comments), FNV-1a `_fingerprint` at lines `1643-1650` (duplicating `offline_first_sync_drift/lib/src/services/conflict_service.dart:765-778`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_sync_engine.dart:14-68` (missing `maxResponseBytes`, unclosable hidden `RestTransport` / owned `http.Client`)
- **Measured Ground Truth:**
  - `rest_transport.dart` = **`1,174` non-comment code lines** (`1,738` total; ceiling `≤ 950` code lines) tangling **6 distinct concerns**:
    1. Streaming HTTP execution, idle-silence watchdog timer, `maxResponseBytes` guard, `_TimedRequest` chunking (`_attempt`, `close`)
    2. Retry loop, backoff, RFC 9110 `Retry-After` HTTP-date parser, 307/308 same-origin redirects, gzip compression (`_withRetry`, `_sleep`, `_retryAfter`, `_httpDate`, `_redirectOf`)
    3. Single-flight `401` auth token renewal + 16-entry replaced-token LRU cache (`_renewAuth`, `_useRenewedAuth`, `_recordReplaced`)
    4. URL segment builder & traversal guard (`_url`, `_entityUrl`, `_resolve` — which also re-parses immutable `base.pathSegments` & `base.queryParameters` on every request)
    5. Push/batch UTF-8 JSON encoding & byte-budget chunking (`_pushBatch`, `_batchChunks`, `_encodeBatchOpBytes`, `_pushUpsert`, `_pushDelete`, `_fingerprint`)
    6. HTTP status classification, captive-portal JSON guard, conflict record/timestamp extraction, sub-microsecond pull validation (`pull`, `fetch`, `health`, `_classify`, `_parseConflictMap`, `_subMicrosecondVersion`)
  - `duplicatedFnv = true` (`0x811c9dc5` FNV-1a loop copy-pasted verbatim across both packages).
  - `createRestSyncEngine` omits `RestTransport.maxResponseBytes` (`Function.apply(createRestSyncEngine, {#maxResponseBytes: 16})` throws `NoSuchMethodError`).
- **Failing Proof Tests:**
  - `SC-12a: rest_transport.dart stays within 950 non-comment code lines and does not duplicate core FNV-1a hashing` → `Actual: <1174> (target <= 950, duplicatedFnv=true)`
  - `SC-12b: createRestSyncEngine exposes RestTransport.maxResponseBytes and enforces the byte limit at runtime` → `NoSuchMethodError: Closure call with mismatched arguments: function 'createRestSyncEngine' (maxResponseBytes: 16)`
- **Proposed Minimal Root-Cause Fix:**
  - Decompose `RestTransport` into 3 focused internal collaborators (bringing `rest_transport.dart` cleanly `≤ 950` code lines without stripping doc comments):
    - `internal/http_request_runner.dart` (streaming `_attempt`, idle watchdog, `maxResponseBytes`, retry/backoff/redirect/`Retry-After`, gzip)
    - `internal/auth_token_renewer.dart` (single-flight `401` renewal + replaced-token LRU)
    - `internal/rest_protocol_codec.dart` (fused UTF-8 JSON decode, URL builder with cached base segments/query params, batch chunking, conflict/status parsing)
  - **Stage-3 Regression Guard (Carbon Review):** Export the shared FNV-1a helper publicly from `package:offline_first_sync_drift/offline_first_sync_drift.dart` **without `@internal`** so `offline_first_sync_drift_rest` can call it with zero `implementation_imports` / `invalid_use_of_internal_member` analyzer issues.
  - Forward `maxResponseBytes` (defaulting to `RestTransport`'s `32 * 1024 * 1024`) in `createRestSyncEngine`.
