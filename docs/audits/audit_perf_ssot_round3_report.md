# `synchronize_cache` Round 3 Deep Audit Report — Stuck-Ops Scale Plans, EventBus Zero-Listener Waste, Error Classification SSOT & REST Error-Body Memory/Shape Safety

- **Scope:** `/Users/obenkucuk/dev/synchronize_cache` (`packages/offline_first_sync_drift` and `packages/offline_first_sync_drift_rest`)
- **Stage:** Stage 1 Round 3 — Brand-New Findings Beyond Round 1 (`SC-1`..`SC-12`) & Round 2 (`SC-13`..`SC-19`) (**0 production `lib/` edits**, **0 commits**)
- **SDK:** Dart `3.14.0` / Flutter `3.50.0` (`.fvmrc`)
- **Static Analysis Gate:** `fvm dart analyze --fatal-infos` on all audit test suites → **0 issues**
- **Round 3 Proof Suites:**
  - `packages/offline_first_sync_drift/test/audit/perf_ssot_round3_audit_test.dart` — **6/6 failing proofs** (`SC-20`..`SC-22`)
  - `packages/offline_first_sync_drift_rest/test/audit/rest_perf_ssot_round3_audit_test.dart` — **5/5 failing proofs** (`SC-23`..`SC-24`)
- **Combined Rounds 1 + 2 + 3 Total:** **46/46 deterministic failing proof tests** (`31` core + `15` rest), **0 analyzer issues under `--fatal-infos`**, identical under UTC and `TZ=America/Los_Angeles`.

---

## Executive Summary (Round 3 New Findings: `SC-20`..`SC-24`)

| ID | Package | Severity | Category | Summary | Measured Ground Truth |
|---|---|---|---|---|---|
| **SC-20** | `core` | **P0** | CPU / SQLite Plan $O(S \cdot N)$ & Redundant SQL | `StuckOperationsService._stuckOf` omits unary `+ts` on `ORDER BY ts, rowid` → SQLite ignores `idx_sync_outbox_kind_entity` and scans ALL queued rows of `kind` via `idx_sync_outbox_kind_ts` for every stuck entity dropped ($O(S \cdot N)$); `_discard` + `_handOver` run `3` separate `SELECT`s and `2` separate `UPDATE`s on `sync_outbox` for the same `(kind, id)` inside one transaction | `_stuckOf` plan: `SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)`; `_discard`+`_handOver`: `3` `sync_outbox` `SELECT`s (`_laterOps` + redundant `queuedEntityIds` + `_carryServerRow`) and `2` `UPDATE`s |
| **SC-21** | `core` | **P1** | CPU / Memory / GC | `SyncEngine`'s permanent `_eventBus.stream.listen(_forwardEvent)` hides zero external listeners on `engine.events` — `ConflictService` still runs full `ConflictUtils.mergeInfoOf` (`deepEquals` on every field/subtree) solely for a dropped `DataMergedEvent`, and `PullService` still copies `[...jsons.nonNulls]` and constructs `PullPageProcessedEvent`/`CacheUpdateEvent`/`SyncProgress` even when `events.hasListener == false` | `AcceptMerged` with 20-key nested `_CountingMap`: `0`-listener reads = **`60`** (`= 1`-listener reads `60`; `40` reads wasted in `mergeInfoOf`); `PullService` with `hasListener == false` still builds & emits `3` events including copied `rows` list |
| **SC-22** | `core` | **P1** | SSOT / Bug (Stuck Ops) | `SyncErrorInfo.fromError` fails to unwrap `SyncOperationException.cause` and drops `TransportException.retryAfter` through `NetworkException` wrappers — so `PushService` blames wrapped `503`/timeout outages against `tryCount` (parking valid ops as stuck) & skips auto-retry/`Retry-After`, while `SyncEngine` stacked 2 duplicate 8-hop band-aid loops (`_isEnvironmental`, `_retryAfterOf`) beside it | `SyncErrorInfo.fromError(SyncOperationException(cause: 503, retryAfter: 30s))` returns `unknown / retryable: false / isEnvironmental: false / retryAfter: null`; end-to-end `PushService` increments `tryCount` to `1` and sets `nextAttemptAt = null` |
| **SC-23** | `rest` | **P1** | Memory/GC / Retry Bug | `RestTransport._attempt` buffers the entire response body (up to `maxResponseBytes = 32 MiB`) on retryable `503`/`429`/`401`/`307`/`308` attempts that `_withRetry` immediately discards without reading `res.body`, aborts retries if a transient `503` has `Content-Length > maxResponseBytes`, and stores untruncated multi-MiB strings verbatim in `TransportException.responseBody` | Discarded `503` attempt 1 buffered **`1,048,576` bytes** before retry; oversized `503` (`Content-Length > cap`) aborted on attempt `1` without retrying; final `503` retained **`1,048,576` chars** verbatim in `TransportException.responseBody` |
| **SC-24** | `rest` | **P1** | SSOT / Error Classification | `RestTransport.fetch` and `_pushBatchChunk` / `_parseBatchItem` omit the JSON shape checks added to `pull()`, throwing uncaught `TypeError`s on wrong-shape `200 OK` JSON (`[]`, missing `opId`) that fall into `catch (e, st)` → environmental `NetworkException` (`retryable: true`, `isEnvironmental: true`), causing infinite auto-retry loops on schema mismatches | `fetch` `200 OK` `[]` → `FetchError(NetworkException)` (`isEnvironmental: true`); `_pushBatchChunk` missing `opId` → throws `NetworkException` (`isEnvironmental: true`, `retryable: true`) instead of `TransportException.parseError` |

---

## Detailed Findings — `packages/offline_first_sync_drift`

### SC-20 `[P0]` `[CPU / SQLite Plan O(S·N) & Redundant SQL]` — `StuckOperationsService._stuckOf` Scans `idx_sync_outbox_kind_ts (kind=?)` & `_discard` + `_handOver` Re-Query/Re-Update `sync_outbox` 3×/2× for One `(kind, id)`

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/services/stuck_operations_service.dart:172-198` (`_stuckOf`)
  - `packages/offline_first_sync_drift/lib/src/services/stuck_operations_service.dart:203-233, 297-366` (`_laterOps`, `_discard`, `_handOver`)
- **Measured Ground Truth:**
  - **SC-20a (`_stuckOf` real SQLite `EXPLAIN QUERY PLAN` during `engine.dropStuckOperations()`):**
    ```text
    SQL: SELECT op_id, base_updated_at FROM sync_outbox
         WHERE kind = ? AND entity_id = ? AND try_count >= ?
         ORDER BY ts, rowid
    EXPLAIN QUERY PLAN:
      SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)
    ```
    Because `ORDER BY ts, rowid` omits unary `+ts` (the exact SQLite planner trap from `SC-13`, independently present in `StuckOperationsService`), SQLite ignores `idx_sync_outbox_kind_entity (kind, entity_id)` and scans **every queued operation of `kind`** on **every stuck entity dropped** ($O(S \cdot N)$).
  - **SC-20b (`_discard` + `_handOver` for 1 stuck entity with 1 newer queued edit carrying `changedFields`):**
    Inside the single `_db.transaction(...)` after `_outbox.ack(stuck.opIds)`, dropping 1 entity executes **3 separate `SELECT`s** and **2 separate `UPDATE`s** on `sync_outbox` for the exact same `(kind, id)`:
    1. `_laterOps`: `SELECT op, changed_fields FROM sync_outbox WHERE kind = ? AND entity_id = ? AND try_count < ?`
    2. `_handOver` → `_outbox.rebaseAll` → `queuedEntityIds`: `SELECT DISTINCT entity_id FROM sync_outbox WHERE kind = ? AND entity_id IN (?)` (100% redundant — `_laterOps` just proved `later.isNotEmpty` inside the same transaction!)
    3. `_handOver` → `_outbox.rebaseAll` → `_carryServerRow`: `SELECT op_id, payload, changed_fields FROM sync_outbox WHERE kind = ? AND entity_id = ? AND op = ? AND payload IS NOT NULL AND changed_fields IS NOT NULL`
    4. `UPDATE sync_outbox SET base_updated_at = ? WHERE kind = ? AND entity_id = ?` followed by a separate Drift batch `UPDATE sync_outbox SET payload = ? WHERE op_id = ?`.
- **Failing Proof Tests:**
  - `SC-20a: StuckOperationsService._stuckOf uses idx_sync_outbox_kind_entity (kind=? AND entity_id=?) instead of scanning idx_sync_outbox_kind_ts (kind=?) across all queued ops`
    ```text
    Expected: contains 'idx_sync_outbox_kind_entity (kind=? AND entity_id=?)'
      Actual: 'SEARCH sync_outbox USING INDEX idx_sync_outbox_kind_ts (kind=?)'
    ```
  - `SC-20b: StuckOperationsService._discard + _handOver does not re-query and re-update sync_outbox 3x/2x for the same (kind, id) inside one transaction`
    ```text
    Expected: a value less than or equal to <1>
      Actual: <3>
    Actual SELECTs (3): [
      SELECT op, changed_fields FROM sync_outbox WHERE kind = ? AND entity_id = ? AND try_count < ?,
      SELECT DISTINCT entity_id FROM sync_outbox WHERE kind = ? AND entity_id IN (?),
      SELECT op_id, payload, changed_fields FROM sync_outbox WHERE kind = ? AND entity_id = ? AND op = ? AND payload IS NOT NULL AND changed_fields IS NOT NULL
    ]
    ```
- **Proposed Minimal Root-Cause Fix:**
  - Change `_stuckOf` (`stuck_operations_service.dart:182`) to `ORDER BY +${TableColumns.ts}, rowid` (or benefit automatically if `idx_sync_outbox_kind_entity` is extended to `(kind, entity_id, ts)` in `SC-13`), forcing SQLite to seek `idx_sync_outbox_kind_entity (kind=? AND entity_id=?)` in $O(\log N)$.
  - In `_discard` + `_handOver`: read `op_id, op, payload, changed_fields, base_updated_at` in **one** `_laterOps` query and update each affected later op's `(base_updated_at, payload)` in **one** typed Drift `batch` update (skipping `queuedEntityIds` and `_carryServerRow`'s second `SELECT` completely).
- **Stage-3 Regression Guard:**
  - Preserve `_handOver`'s exact semantics when `base == null` (do not overwrite existing `base_updated_at`) and when any later op is a `DeleteOp` or has `changedFields == null` (leave the local table row untouched while still rebasing/carrying eligible queued upserts).

---

### SC-21 `[P1]` `[CPU / Memory / GC]` — Permanent `_forwardEvent` Listener on `_eventBus` Disables Zero-Listener Elision in `ConflictService` (`mergeInfoOf`) & `PullService` (`eventsCarryRows`)

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/sync_engine.dart:102, 118-135, 1248-1264` (`_eventBus`, `_events`, `_forwardEvent`, `_reportedRun`)
  - `packages/offline_first_sync_drift/lib/src/services/conflict_service.dart:429-444` (`ConflictUtils.mergeInfoOf` + `DataMergedEvent`)
  - `packages/offline_first_sync_drift/lib/src/services/pull_service.dart:481-513` (`CacheUpdateEvent`, `PullPageProcessedEvent(rows: [...jsons.nonNulls])`, `SyncProgress`)
  - `packages/offline_first_sync_drift/lib/src/internal/event_emitter.dart:14-16` (`SyncEventEmitter.emit`)
- **Measured Ground Truth:**
  - **SC-21a (`SyncEngine` + `ConflictService` with `AcceptMerged` and a 20-key nested `_CountingMap`):**
    - With **1 external listener** on `engine.events`: `60` nested map reads (`20` from `_resolutionOp`'s `_fingerprint` + `40` from `ConflictUtils.mergeInfoOf` comparing against both `local` and `server`).
    - With **0 external listeners** on `engine.events`: **`60` nested map reads** (`readsWithoutListener == readsWithListener == 60`)! All `40` deep-equals reads + timestamp parses + `Set<String>` allocations in `mergeInfoOf` were performed solely to emit a `DataMergedEvent` that `_forwardEvent` immediately discarded at `if (_events.isClosed || !_events.hasListener) return;`.
  - **SC-21b (`PullService.pullKind` with `SyncConfig(eventsCarryRows: true)` and `events.hasListener == false`):**
    - Eagerly allocates `[...jsons.nonNulls]` and calls `events.add(...)` **3 times per page** (`CacheUpdateEvent`, `PullPageProcessedEvent`, `SyncProgress`) even when `events.hasListener` is `false`.
- **Root Cause & Impact:**
  - `SyncEngine` permanently attaches `_eventBus.stream.listen(_forwardEvent)` in its constructor, making `_eventBus.hasListener` permanently `true` inside every service even when `engine.events` has `0` listeners.
  - Meanwhile, `_reportedRun` ONLY observes `OperationFailedEvent` and `SyncErrorEvent` — it never reads `DataMergedEvent`, `PullPageProcessedEvent`, `CacheUpdateEvent`, `SyncProgress`, or `OperationPushedEvent`. Under multi-kind sync with `K` concurrent `_reportedRun` listeners, every non-error event also fires `K + 1` wasted callbacks.
- **Failing Proof Tests:**
  - `SC-21a: ConflictService runs ConflictUtils.mergeInfoOf full deepEquals even when engine.events has 0 external listeners`
    ```text
    Expected: a value less than <60>
      Actual: <60>
    With 0 listeners on engine.events, ConflictService should skip ConflictUtils.mergeInfoOf (which exists solely for DataMergedEvent). Measured nested map reads: 0-listener=60 vs 1-listener=60 (permanent _forwardEvent subscription hides zero-listener state).
    ```
  - `SC-21b: PullService eagerly copies page rows and emits non-error progress events even when events.hasListener is false`
    ```text
    Expected: empty
      Actual: [
                CacheUpdateEvent:CacheUpdate(test_item, upserts: 5, deletes: 0),
                Instance of 'PullPageProcessedEvent',
                SyncProgress:SyncProgress(SyncPhase.pull, 5/5)
              ]
    ```
- **Proposed Minimal Root-Cause Fix:**
  - Pass a lightweight `bool Function() hasEventListeners` predicate (or an internal `SyncEventSink` wrapper exposing `bool get hasExternalListeners => _events.hasListener`, defaulting to `events.hasListener` for standalone `PullService`/`ConflictService`/`PushService` construction) so:
    1. `ConflictService` skips `ConflictUtils.mergeInfoOf(...)` and `DataMergedEvent` allocation when `!hasExternalListeners`.
    2. `PullService` skips `[...jsons.nonNulls]` copying and `CacheUpdateEvent` / `PullPageProcessedEvent` / `SyncProgress` construction when `!hasExternalListeners`.
    3. `PushService` skips `OperationPushedEvent` allocation when `!hasExternalListeners` (while always emitting `OperationFailedEvent` and `SyncErrorEvent` so `_reportedRun` always tracks `firstError` and retries).
- **Stage-3 Regression Guard:**
  - Always continue emitting `OperationFailedEvent` and `SyncErrorEvent` into `_eventBus` even with 0 external listeners on `engine.events` — `_reportedRun` relies on them synchronously to populate `SyncRunResult.firstError` and schedule retries.

---

### SC-22 `[P1]` `[SSOT / Production Stuck-Op Bug]` — `SyncErrorInfo.fromError` Fails to Unwrap `SyncOperationException` / `SyncException.cause`, Causing `PushService` to Park Valid Ops During Outages & Duplicating Band-Aid Loops in `SyncEngine`

- **Locations:**
  - `packages/offline_first_sync_drift/lib/src/sync_error.dart:79-138` (`SyncErrorInfo.fromError`)
  - `packages/offline_first_sync_drift/lib/src/services/push_service.dart:177, 444` (calls `SyncErrorInfo.fromError(error).isEnvironmental`)
  - `packages/offline_first_sync_drift/lib/src/sync_engine.dart:664-686, 1249-1254, 1268-1273` (duplicate `_retryAfterOf` & `_isEnvironmental` band-aid loops; calls `_retryAfterOf(error)` inside `for (final kind in kindsPushed)`)
- **Measured Ground Truth:**
  - **SC-22a (`SyncErrorInfo.fromError`):**
    - `SyncOperationException('Push failed', phase: 'push', cause: TransportException('Service unavailable', statusCode: 503, retryAfter: Duration(seconds: 30)))` → returns `category: SyncErrorCategory.unknown`, `retryable: false`, `isEnvironmental: false`, `statusCode: null`, `retryAfter: null`!
    - `SyncOperationException('Pull failed', phase: 'pull', cause: TimeoutException('timed out'))` → returns `category: SyncErrorCategory.unknown`, `retryable: false`, `isEnvironmental: false`!
    - `NetworkException('Wrapped rate limit', TransportException('Too many requests', statusCode: 429, retryAfter: Duration(seconds: 60)))` → drops `retryAfter` to `null`!
  - **SC-22b (End-to-end `SyncEngine.syncRun` + `PushService`):**
    - When a transport returns `PushError(SyncOperationException(..., cause: TransportException(statusCode: 503, retryAfter: 30s)))` (or a conflict resolver throws a wrapped timeout/503), `PushService` calls `SyncErrorInfo.fromError(error).isEnvironmental` → gets `false` → **increments outbox `tryCount` from `0` to `1`** (parking valid user writes as stuck after `maxOutboxTryCount` outages!), reports `firstError.isEnvironmental == false` & `retryAfter == null`, and leaves `watched.single.nextAttemptAt == null` (no automatic retry scheduled!).
- **Root Cause & Impact:**
  - Instead of fixing `SyncErrorInfo.fromError` to unwrap `SyncException.cause`, `SyncEngine` stacked two parallel 8-hop cause-walking band-aid loops (`_retryAfterOf` at line 664 and `_isEnvironmental` at line 679), violating SSOT and leaving `PushService`, `SyncErrorEvent.of`, `OperationFailedEvent.errorInfo`, and every public caller of `SyncErrorInfo.fromError` broken.
  - Additionally, `sync_engine.dart:1270-1272` calls `_retryAfterOf(error)` inside `for (final kind in kindsPushed)` instead of hoisting it once.
- **Failing Proof Tests:**
  - `SC-22a: SyncErrorInfo.fromError unwraps SyncOperationException causes and preserves TransportException.retryAfter through NetworkException wrappers`
    ```text
    Expected: SyncErrorCategory:<SyncErrorCategory.server>
      Actual: SyncErrorCategory:<SyncErrorCategory.unknown>
    ```
  - `SC-22b: PushService treats SyncOperationException(cause: 503) as environmental — does not increment tryCount and schedules retry with Retry-After`
    ```text
    Expected: <0>
      Actual: <1>
    Wrapped 503 outage is environmental and must not consume the operation retry budget (tryCount). Actual tryCount: 1.
    ```
- **Proposed Minimal Root-Cause Fix:**
  - Fix `SyncErrorInfo.fromError` at the root:
    1. For `SyncOperationException` with a non-null `cause`, recursively unwrap `cause` (bounded to depth 8 to prevent pathological cycles) so `SyncOperationException(cause: 503 / Timeout / ParseException / DatabaseException)` inherits the root cause's `category`, `retryable`, `statusCode`, and `retryAfter` (keeping the outer message when informative).
    2. For `NetworkException` and `MaxRetriesExceededException`, extract the longest `retryAfter` along the `cause` chain (bounded to depth 8) so `NetworkException(cause: TransportException(429, retryAfter: ...))` preserves `retryAfter`.
  - Delete `SyncEngine._retryAfterOf` and `SyncEngine._isEnvironmental` completely and rely directly on `SyncErrorInfo.fromError(error)` (hoisted once before `for (final kind in kindsPushed)`).
- **Stage-3 Regression Guard:**
  - Keep existing `SyncErrorInfo.fromError` tests passing for direct `NetworkException` / `MaxRetriesExceededException` (category remains `SyncErrorCategory.network`, `retryable: true`; only `retryAfter` is propagated from causes) and `SyncOperationException` with `cause == null` (still `SyncErrorCategory.unknown`, `retryable: false`).

---

## Detailed Findings — `packages/offline_first_sync_drift_rest`

### SC-23 `[P1]` `[Memory/GC & Retry Bug]` — `RestTransport._attempt` Buffers Full Up-To-32 MiB Error Bodies on Discarded Retry Attempts (Aborting Retries When Oversized) & Retains Untruncated Multi-MiB `responseBody`

- **Locations:**
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:363-412` (`_attempt`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:1413-1458` (`_withRetry`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:533, 539, 547, 555, 573, 1025, 1152, 1171, 1218, 1350` (`_httpError`, `parseError`, `_successBody`, `_parseResponse`, `_pushDelete`)
- **Measured Ground Truth:**
  - **SC-23a (Discarded retry body buffering):** A `503 Service Unavailable` (`Retry-After: 0`) streaming a 1 MiB error page (16 × 64 KiB chunks) on attempt 1 before `200 OK` on attempt 2 caused `_attempt` to buffer all **`1,048,576` bytes** into `BytesBuilder` + `Uint8List` + `http.Response.bytes`, which `_withRetry` immediately threw away after inspecting only `res.statusCode` and `res.headers['retry-after']`. Over `maxRetries: 5`, transient error pages buffer up to `5 × 32 MiB = 160 MiB` of dead memory.
  - **SC-23b (Transient oversized `503` aborts retries):** When attempt 1 returned `503` (`Retry-After: 0`) with `Content-Length: cap + 1` (and attempt 2 would return `200 OK`), `_attempt` threw `TransportException('larger than maxResponseBytes')` before `_withRetry` checked `_isRetryable(503)` — and `_withRetry` line 1455 (`on TransportException { rethrow; }`) aborted all remaining retries! (The same applies to an oversized `401` SSO login page preventing `refreshToken` renewal or an oversized `307`/`308` redirect body.)
  - **SC-23c (Untruncated multi-MiB `TransportException.responseBody`):** A final `503` with a 1 MiB error body stored all **`1,048,576` characters** verbatim in `TransportException.responseBody` (up to `32 MiB` raw = `64 MiB` UTF-16 `String`), which stays pinned in RAM inside `SyncErrorEvent` / `OperationFailedEvent`!
- **Failing Proof Tests:**
  - `SC-23a: retryable 503 attempt that will be retried does not buffer a 1 MiB error body into memory only to discard it` → `Expected: <= 65536, Actual: <1048576>`
  - `SC-23b: retryable 503 with Content-Length > maxResponseBytes still retries instead of aborting with TransportException` → threw `TransportException: The answer to GET /v1/todos is larger than maxResponseBytes (65536 bytes)` on attempt 1 without retrying
  - `SC-23c: final 503 TransportException.responseBody is bounded rather than retaining a 1 MiB error string verbatim` → `Expected: <= 65536, Actual: <1048576>`
- **Proposed Minimal Root-Cause Fix:**
  - Pass a `bool Function(int statusCode, Map<String, String> headers) willDiscardBody` predicate from `_withRetry` into `_attempt` (returning `true` when the response will be redirected, `401`-renewed, or retried with `attempt <= maxRetries` and `Retry-After <= backoffMax`). When `willDiscardBody` is `true`, skip `maxResponseBytes` rejection and cancel/abort the response stream without buffering into `BytesBuilder` (returning an empty-body `http.Response.bytes(Uint8List(0), ...)` preserving `statusCode` and `headers`).
  - Cap `responseBody` captured for `TransportException` error/parse diagnostics to a bounded preview (e.g., `const _maxErrorBodyChars = 8 * 1024`, appending `… (truncated)` when exceeded), preserving small error payloads verbatim while preventing 1–64 MiB strings from pinning RAM in exceptions and events.
- **Stage-3 Regression Guard:**
  - Keep `maxResponseBytes` enforced unchanged on `2xx` responses and on final (non-retried) `409`/`412`/`428` conflict responses (whose JSON body is needed for conflict resolution), and keep small error bodies (`<= 8 KiB`) intact verbatim so all existing unit tests (`rest_transport_unit_test.dart`, `rest_transport_push_failures_test.dart`) pass unchanged.

---

### SC-24 `[P1]` `[SSOT / Error Classification]` — `RestTransport.fetch` & `_pushBatchChunk` Lack `pull()` JSON Shape Guards, Misclassifying Schema `TypeError`s as Environmental `NetworkException`

- **Locations:**
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:1344-1367` (`fetch`)
  - `packages/offline_first_sync_drift_rest/lib/src/rest_transport.dart:751-755, 839-866, 880-899` (`_pushBatch`, `_pushBatchChunk`, `_parseBatchItem`)
  - Contrast with `pull()` at `rest_transport.dart:535-551` (which explicitly guards `if (body is! Map<String, Object?>)` and throws `TransportException.parseError`)
- **Measured Ground Truth:**
  - **SC-24a (`fetch` `200 OK` returning `[]`):**
    `jsonDecode(text) as Map<String, Object?>` throws `TypeError`, misses `on FormatException` and `on SyncException`, and hits `catch (e, st)` at line 1365 → returns **`FetchError(NetworkException)`** with `SyncErrorInfo.category == SyncErrorCategory.network`, `retryable: true`, `isEnvironmental: true`!
  - **SC-24b (`_pushBatchChunk` `200 OK` returning `{"results": [{"statusCode": 200}]}` missing `opId` — or `[]` / `{"results": "bad"}` / `{"results": [123]}`):**
    `_parseBatchItem` casts `item['opId'] as String`, throwing `TypeError` → caught by `_pushBatch` line 753 and wrapped as **`NetworkException.fromError(TypeError)`** (`retryable: true`, `isEnvironmental: true`)! `SyncEngine` then treats a deterministic server schema mismatch as an environmental outage — never incrementing `tryCount` and looping automatic backoff retries indefinitely!
- **Root Cause & Impact:**
  - SSOT drift: `pull`, `fetch`, `_pushBatchChunk`, and `_successBody` each implemented separate inline JSON decoding and shape checking (4 divergent copies). When `pull()` was hardened against non-object JSON `TypeError`s, `fetch()` and `_pushBatchChunk` / `_parseBatchItem` were left behind.
- **Failing Proof Tests:**
  - `SC-24a: fetch() 200 OK returning JSON array [] reports non-environmental TransportException.parseError, not NetworkException`
    ```text
    Expected: <Instance of 'TransportException'>
      Actual: NetworkException:<NetworkException: Network request failed: type 'List<dynamic>' is not a subtype of type 'Map<String, Object?>' in type cast>
    ```
  - `SC-24b: _pushBatchChunk 200 OK returning wrong-shape JSON reports non-environmental TransportException.parseError, not retryable NetworkException`
    ```text
    Expected: <Instance of 'TransportException'>
      Actual: NetworkException:<NetworkException: Network request failed: type 'Null' is not a subtype of type 'String' in type cast>
    ```
- **Proposed Minimal Root-Cause Fix:**
  - Share one fused UTF-8 JSON object decoder helper (combined cleanly with `SC-11` in `internal/rest_protocol_codec.dart`) across `pull`, `fetch`, and `_pushBatchChunk`: validate `decoded is Map<String, Object?>`, validate `decoded['results'] is List` and each element `is Map<String, Object?>` with `item['opId'] is String`, and throw `TransportException.parseError(...)` on any schema mismatch instead of letting `TypeError` escape into `NetworkException.fromError`.
- **Stage-3 Regression Guard:**
  - Keep captive-portal / non-JSON `2xx` responses on `_successBody` (and if desired on `_pushBatchChunk` when `FormatException` occurs on HTML) returning `NetworkException` as documented in `rest_transport_unit_test.dart:322`, while valid-JSON wrong-shape responses (`[]`, non-List `results`, non-Map item, missing/non-String `opId`) throw `TransportException.parseError` (`isEnvironmental: false`, `retryable: false`).

---

## Verified Clean Areas (Checked in Round 3 — No Defect Found)

Per the Round 3 Honesty Rule, the following focus areas were thoroughly inspected and confirmed genuinely clean (no manufactured nitpicks):

1. **`SyncEngine._clearSyncedRows` (`sync_engine.dart:1894-1931`):** Clears tables in child-before-parent topological order inside a single transaction (wrapped by `_doFullResyncRun` line 1714); SQLite `EXPLAIN QUERY PLAN` confirms `NOT IN (SELECT entity_id FROM sync_outbox WHERE kind = ?)` uses `COVERING INDEX idx_sync_outbox_kind_entity (kind=?)` + SQLite Bloom filter, and self-FK tables loop cleanly only when `hasSelfFk && deleted > 0`.
2. **`purgeOutboxOlderThan` (`sync_database.dart:1460-1473`) & `purgeOutboxExcess` (`sync_database.dart:1487-1528`):** Both execute inside a single transaction and use `idx_sync_outbox_ts` / `idx_sync_outbox_kind_ts` + `sqlite_autoindex_sync_outbox_meta_1` covering index with zero `TEMP B-TREE` sorts.
3. **`CursorService.resetAll` (`sync_database.dart:1555-1560`):** Single chunked `DELETE FROM sync_cursors WHERE kind IN (...)` via `_writeWhereIn`.
4. **`StuckOperationsService._laterOps` (`stuck_operations_service.dart:203-219`):** Uses `idx_sync_outbox_kind_entity (kind=? AND entity_id=?)` cleanly (the defect is strictly in `_stuckOf` and `_handOver`'s extra round-trips, captured in `SC-20`).
5. **`RestTransport` `maxResponseBytes` streaming cut-off on `2xx` (`rest_transport.dart:370-390`):** Checks `Content-Length` upfront and cancels the `StreamSubscription` + aborts the request mid-stream via `BytesBuilder(copy: false)` as soon as `bytes.length > cap` (does NOT buffer past the limit).
6. **`RestTransport` `token()` invocation frequency across multi-page pulls / pushes (`rest_transport.dart:511, 626, 1326, 1338`):** Fetches auth token once per `pull` page / `push` batch (never per op), and `401` token renewal coalesces concurrent callers via single-flight `_renewing`.
7. **`SyncWriter` / `SyncEntityWriter` text validation (`sync_writer.dart:389-465`):** Single-pass O(L) code-unit scan with zero regex/substring allocations on valid strings. (Write-path $O(N^2)$ coalescing/enqueue query plans are already captured in `SC-13`.)
