---
sidebar_position: 10
---
# Performance and Optimization

Guide to tuning sync engine performance. All default values and parameters are taken directly from the source code.

---

## SyncConfig Parameters

The `SyncConfig` parameters that affect performance:

| Parameter | Type | Default Value | Description |
|---|---|---|---|
| `pageSize` | `int` | `500` | Page size for pull operations, and the most operations one push batch takes |
| `backoffMin` | `Duration` | `1 second` | Minimum retry backoff delay |
| `backoffMax` | `Duration` | `2 minutes` | Maximum retry backoff delay |
| `backoffMultiplier` | `double` | `2.0` | Exponential backoff multiplier |
| `maxPushRetries` | `int` | `5` | Attempts of a throwing `transport.push()`, with `retryTransportErrorsInEngine` only |
| `fullResyncInterval` | `Duration` | `7 days` | Interval between full resyncs |
| `maxOutboxTryCount` | `int` | `5` | Failures an operation may have before it is stuck and no longer sent; only failures that are about the operation count |
| `pushOnEnqueue` | `bool` | `false` | Push a kind shortly after a local write of it, and retry by itself a push that failed for want of a connection or a server |
| `enqueuePushDebounce` | `Duration` | `250 ms` | Writes of one kind closer together than this are one push |
| `enqueuePushMaxWait` | `Duration?` | `null` | The longest a write waits for its push however the writes keep coming: the first write of a burst sets a deadline the later ones do not move |
| `retryTransportErrorsInEngine` | `bool` | `false` | Call `transport.push()` again, up to `maxPushRetries` times, when it throws |
| `skipInvalidPulledRows` | `bool` | `true` | Skip and report a pulled row that cannot be read or stored instead of failing the pull; it counts in `SyncStats.errors` |
| `conflictStrategy` | `ConflictStrategy` | `autoPreserve` | Conflict resolution strategy |
| `maxConflictRetries` | `int` | `3` | Maximum conflict resolution attempts |
| `conflictRetryDelay` | `Duration` | `500 ms` | Delay between conflict resolution attempts |
| `skipConflictingOps` | `bool` | `false` | Give up an operation whose conflict nobody can decide (`manual` without a resolver) |

`pullOnStartup`, `pushImmediately`, `reconcileInterval` and `lazyReconcileOnMiss`
are deprecated, and the engine reads none of them. A write is sent by the next
`sync()` (the `startAuto` timer, a wake, the app), or right after it with
`pushOnEnqueue: true`. `SyncCoordinator(pullOnStartup:, autoInterval:,
pushOnOutboxChanges:)` does what the first three named.

Additional `RestTransport` parameters:

| Parameter | Type | Default Value | Description |
|---|---|---|---|
| `pushConcurrency` | `int` | `1` | Number of concurrent push requests |
| `enableBatch` | `bool` | `false` | Enable batch API mode |
| `batchSize` | `int` | `100` | Maximum operations per batch request |
| `batchPath` | `String` | `'batch'` | Batch endpoint path |
| `backoffMin` | `Duration` | `1 second` | Minimum transport-level retry delay |
| `backoffMax` | `Duration` | `2 minutes` | Maximum transport-level retry delay |
| `maxRetries` | `int` | `5` | Maximum HTTP-level retries |
| `requestTimeout` | `Duration?` | `30 seconds` | How long one attempt may send and receive nothing; `null` disables it |

---

## Page Size (pageSize)

The `pageSize` parameter determines the number of records requested per HTTP call during pull operations and the number of operations fetched from the outbox per push cycle.

**Default value:** `500`

### Performance Impact

- **Pull:** determines the `limit` parameter in the server request. Larger pages mean fewer HTTP requests but higher memory consumption for JSON parsing and DB writes.
- **Push:** determines the `limit` for `OutboxService.take()`. Operations from the outbox are fetched in batches of `pageSize` and sent to the server.

A page is `pageSize` rows, however big they are, and the device holds a whole
page at once: the answer's bytes, its text and the rows decoded from it — four
to five times the page on the wire. 100,000 todos in pages of 500 (120 kB a
page) raise the memory of the device that pulls them by 33 MB; 50 notes of
5 MB in one page of 500 (288 MB on the wire) raise it by 1.3 GB, which a phone
does not have. A push pass holds the payloads of the `pageSize` operations it
takes the same way: pushing those 50 notes took 1.2 GB. With rows of more than
a few kilobytes, keep `pageSize × row size` to a few megabytes — `pageSize: 5`
for notes of a megabyte. Keep what is big out of the row instead when it can be
(an attachment the row only names, as the demo's notes do). The REST transport
refuses an answer larger than `maxResponseBytes` (32 MiB by default): such a
page fails before it costs the memory — a `TransportException` the run reports
and does not retry — and a smaller `pageSize` is the fix.

### Trade-offs

| Size | HTTP Calls | Memory | Single Page Latency |
|---|---|---|---|
| Small (50-100) | Many | Low | Low |
| Medium (500) | Moderate | Moderate | Medium |
| Large (1000-5000) | Few | High | High |

### Scenario Recommendations

```dart
// Mobile app: conserve memory
final config = SyncConfig(pageSize: 200);

// Desktop app: balanced
final config = SyncConfig(pageSize: 500); // default value

// Background sync on server: maximum throughput
final config = SyncConfig(pageSize: 2000);
```

---

## Concurrent Push (pushConcurrency)

The `pushConcurrency` parameter in `RestTransport` controls the number of simultaneously executing push requests.

**Default value:** `1` (sequential sending)

### How It Works

When `pushConcurrency == 1`, operations are sent strictly sequentially one after another.
When `pushConcurrency > 1`, operations are grouped into chunks of `pushConcurrency` and sent in parallel via `Future.wait()`:

```dart
// From rest_transport.dart, push() method:
if (pushConcurrency > 1) {
  for (var i = 0; i < ops.length; i += pushConcurrency) {
    final end = (i + pushConcurrency).clamp(0, ops.length);
    final chunk = ops.sublist(i, end);
    final chunkResults = await Future.wait(
      chunk.map((op) async {
        return await _pushSingleOp(op, auth);
      }),
    );
  }
}
```

### When to Increase

- Many small operations in the outbox (tens to hundreds)
- The server supports concurrent requests without degradation
- High-latency network (each request waits for a response)

### Impact on Order

With `pushConcurrency: 1` a kind's queue is sent oldest first, one request at a
time. With more, the requests of a chunk run at the same time and may reach the
server in any order. The operations of one row never go out together, whatever
`pushConcurrency` says: each waits for the one before it. Different kinds sync
in parallel (see [Race Condition Protection](./sync-engine.md#race-condition-protection)),
so no `pushConcurrency` makes a parent kind arrive before a child kind. Have the
server accept a child whose parent has not arrived yet, or push the parent kind
first: `await engine.sync(pushKinds: {'checklists'}, pullKinds: const {});`.

### Configuration Examples

```dart
// Sequential sending (default, strict order)
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  pushConcurrency: 1,
);

// Parallel sending (5 concurrent requests)
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  pushConcurrency: 5,
);

// Aggressive parallelization (for background tasks)
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  pushConcurrency: 10,
);
```

### Resource Impact

| pushConcurrency | Requests at once per kind | Server Load |
|---|---|---|
| 1 | 1 | Minimal |
| 3-5 | 3-5 | Moderate |
| 10+ | 10+ | High |

Kinds sync in parallel, so up to `pushConcurrency` requests per kind being pushed
are open at once. With 50 ms added to every request, ten operations take at
least 500 ms one at a time and at least 100 ms five at a time;
`test/e2e/parallel_push_test.dart` in `offline_first_sync_drift_rest` requires
the parallel push to take less than 60 % of the sequential one.

---

## Batch Push

Batch mode sends multiple operations in a single HTTP request to the `/{batchPath}` endpoint.

### Configuration

```dart
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  enableBatch: true,   // enable batch mode (default: false)
  batchSize: 100,      // max operations per request (default: 100)
  batchPath: 'batch',  // endpoint path (default: 'batch')
);
```

### How Batch Push Works

Operations are split into chunks of `batchSize`. Each chunk is sent as a single POST request. If `pushConcurrency > 1`, chunks are processed in parallel:

```dart
// Example: 250 operations, batchSize=100, pushConcurrency=2
// Chunk 1: 100 operations  }
// Chunk 2: 100 operations  } sent in parallel
// Chunk 3:  50 operations    sent separately
```

### When to Use Batch

**Batch is beneficial:**
- Many small operations (tens to hundreds of upsert/delete)
- The server API supports a batch endpoint
- Need to minimize the number of HTTP round-trips

**Individual sending is better:**
- Large payload per operation
- Immediate feedback per operation is needed
- The server does not support batch API
- Strict send order is important

### Performance Comparison

| Scenario | Without Batch | Batch (100) | Batch (100) + Concurrency 3 |
|---|---|---|---|
| 10 operations | 10 requests | 1 request | 1 request |
| 100 operations | 100 requests | 1 request | 1 request |
| 500 operations | 500 requests | 5 requests | 5 requests in 2 rounds |

---

## Retry and Backoff

Retries happen in the transport. `RestTransport` sends a request up to
`maxRetries + 1` times (6 by default) after a network error, a timeout, a `429`
or a `5xx`. It waits `backoffMin`, then twice as long each time, up to
`backoffMax`: 1 + 2 + 4 + 8 + 16 = 31 s with the defaults. After that the
operation has failed for this sync. The failure is not counted against
`maxOutboxTryCount`, and the next sync sends it again.

The engine retries by itself in two cases only. With `pushOnEnqueue: true`, a
push that failed for want of a connection or a server runs again after
`SyncConfig.backoffMin`, `backoffMultiplier` times longer each time it fails
again, up to `backoffMax`. With `retryTransportErrorsInEngine: true` (off by
default), a `push()` that throws is called again, up to `maxPushRetries`
attempts in all, waiting `backoffMin × backoffMultiplier^(n−1)` between them
(1 + 2 + 4 + 8 = 15 s with the defaults). In `RestTransport` only a batch
request (`enableBatch`) or a `token` that throws makes `push()` throw. Leave that
flag off with `RestTransport`, which has its own retries: on, a batch can be sent
`(maxRetries + 1) × maxPushRetries` = 30 times.

A request that gets no answer costs `requestTimeout` (30 s) for each of its
`maxRetries + 1` attempts, plus the waits between them. With the defaults that
is 6 × 30 s + 31 s, about three and a half minutes, before the operation fails.
Without a connection the rest of that push is not sent; once the connection was
there it is — a write too big for the link, or a slow answer, holds back no
other operation. `requestTimeout` bounds a silence, not an attempt: a page or a
write that keeps moving on a slow link is not cut.

### Default Values

| Parameter | SyncConfig | RestTransport |
|---|---|---|
| Min delay | `1 second` | `1 second` |
| Max delay | `2 minutes` | `2 minutes` |
| Multiplier | `2.0` | `2.0` (hardcoded) |
| Max attempts | `5` | `5` |

### Delay Calculation

Formula of the engine's own retries (`PushService._pushBatch()` with `retryTransportErrorsInEngine`, and the retry after a failed send):

```
delay = backoffMin * (backoffMultiplier ^ (attempt - 1))
if delay > backoffMax, then delay = backoffMax
```

Delay table with default parameters (`backoffMin=1s`, `backoffMultiplier=2.0`, `backoffMax=120s`):

| After failed attempt | Calculation | Delay |
|---|---|---|
| 1 | `1s * 2^0` | 1 second |
| 2 | `1s * 2^1` | 2 seconds |
| 3 | `1s * 2^2` | 4 seconds |
| 4 | `1s * 2^3` | 8 seconds |

Five attempts have four waits: ~15 seconds in all. (The transport's own retries,
six attempts with the defaults, wait five times: ~31 seconds.)

### When to Change maxPushRetries

Only with `retryTransportErrorsInEngine: true`; otherwise it is read nowhere.

```dart
// Stable server, fast error detection
final config = SyncConfig(
  retryTransportErrorsInEngine: true,
  maxPushRetries: 3,
);

// Unstable network (mobile app)
final config = SyncConfig(
  retryTransportErrorsInEngine: true,
  maxPushRetries: 7,
);

// Critical data, maximum reliability
final config = SyncConfig(
  retryTransportErrorsInEngine: true,
  maxPushRetries: 10,
  backoffMax: Duration(minutes: 5),
);
```

### Impact on Sync Duration

| maxPushRetries | backoffMultiplier | Max Wait Time |
|---|---|---|
| 3 | 2.0 | ~3 seconds |
| 5 | 2.0 | ~15 seconds |
| 7 | 2.0 | ~63 seconds |
| 5 | 1.5 | ~8 seconds |
| 5 | 3.0 | ~40 seconds |

### Retry-After

`RestTransport` respects the `Retry-After` header from the server: a wait up to `backoffMax` is used instead of the calculated backoff (at least `backoffMin`); a longer one fails the request at once with `TransportException.retryAfter`, and the engine's retry after a failed send comes back no sooner. Neither the transport nor the engine's retry after a failed push sends a request again before the server allows it; a `sync()` started by `startAuto`, a wake or the app does not look at the wait.

---

## Auto Sync Interval

The `startAuto()` method starts periodic synchronization via `Timer.periodic`.

**Default value:** `5 minutes`

```dart
// From sync_engine.dart:
void startAuto({Duration interval = const Duration(minutes: 5)}) {
  _checkNotDisposed(); // a StateError after dispose()
  stopAuto();
  _autoTimer = Timer.periodic(interval, (_) {
    // A failed tick reports itself on events; nothing is thrown
    unawaited(sync(trigger: SyncTrigger.auto)
        .catchError((Object _) => const SyncStats()));
  });
}
```

### Recommendations by Application Type

| Application Type | Interval | Rationale |
|---|---|---|
| Messenger / chat | 15-30 seconds | Data freshness is critical |
| Task tracker | 2-5 minutes | Balance of freshness and resources |
| Documents / notes | 10-15 minutes | Infrequent changes, battery savings |
| IoT / telemetry | 30-60 minutes | Minimize traffic |

### Examples

```dart
// Chat app: frequent sync
engine.startAuto(interval: Duration(seconds: 30));

// Task manager: medium frequency
engine.startAuto(interval: Duration(minutes: 5)); // default value

// Notes app: infrequent sync
engine.startAuto(interval: Duration(minutes: 15));
```

### Trade-offs

| Frequency | Battery | Traffic | Data Freshness |
|---|---|---|---|
| 15-30 sec | High consumption | High | Maximum |
| 2-5 min | Moderate | Moderate | Good |
| 10-15 min | Low | Low | Acceptable |
| 30-60 min | Minimal | Minimal | Low |

---

## Full Resync

Full resync resets all cursors and reloads all data from the server.

**Default interval:** `7 days`

### When Full Resync Occurs

From `SyncEngine._runSync()`: before a sync that pulls, the engine checks whether `fullResyncInterval` has passed since the last full resync, or whether one was interrupted; if so, the sync is a full resync. A database's first sync is one, and a push-only sync (`pullKinds: const {}`) never starts one. A full resync pushes every kind, then pulls them one after another.

```dart
final lastFullResync = await _cursorService.getLastFullResync();
final now = _config.now();
final needsFullResync =
    lastFullResync == null ||
    now.difference(lastFullResync) >= _config.fullResyncInterval ||
    await _cursorService.isFullResyncInProgress();
```

### Configuring the Interval

```dart
// Frequent full resyncs (data is frequently modified by external systems)
final config = SyncConfig(fullResyncInterval: Duration(days: 1));

// Standard interval (default)
final config = SyncConfig(fullResyncInterval: Duration(days: 7));

// Infrequent resyncs (large data volume, stable server)
final config = SyncConfig(fullResyncInterval: Duration(days: 30));

// Practically disable automatic full resync
final config = SyncConfig(fullResyncInterval: Duration(days: 365));
```

### Cost of Full Resync

Full resync is expensive because:
1. It resets all cursors (`_cursorService.resetAll()`)
2. It may clear local tables (if `clearData: true`)
3. It loads all records from the server page by page

For a table with 100,000 records and `pageSize: 500` — that is a minimum of 200 HTTP requests.

### Manual Full Resync

```dart
// Without clearing data (default):
// cursors are reset and the pull upserts every row it gets; a row with
// operations still queued keeps this device's version
await engine.fullResync();

// With clearing: the synced rows are deleted before the pull, except the
// rows with operations queued
await engine.fullResync(clearData: true);
```

---

## Outbox Cleanup

The outbox holds only what has not reached the server yet: an acknowledged operation is deleted the moment the server accepts it, so a healthy queue cleans itself. What stays behind is either waiting for a connection or stuck (`getStuckOperations()`), and neither is a candidate for a retention period.

`OutboxService.purgeOlderThan()` deletes every operation queued before a threshold, sent or not. It gives up on those edits — the local rows keep them and look synced, with nothing left to say otherwise — so it is a deliberate decision, not routine cleanup, and never a timer:

```dart
// After the user chose to abandon what never made it to the server
final dropped = await engine.outbox.purgeOlderThan(
  DateTime.now().subtract(Duration(days: 30)),
);
```

With `kinds:` it gives up on those kinds' operations alone (`purgeOlderThan(threshold, kinds: {'labels'})`), through the `(kind, ts)` index.

To get rid of operations that keep failing, use `dropStuckOperations()`, which also puts their rows back the way the server has them.

### Impact of Outbox Size on Performance

A large outbox does not slow a sync down by itself: `OutboxService.take()` reads the next batch through the `(kind, ts)` index, so taking a batch costs the batch, not the queue: with 20,000 operations queued, 0.09 ms instead of 9.4 ms without the index. What a large queue costs is the requests it takes to drain. A pass takes `pageSize` operations, at most one per row, and sends each as a request of its own (`batchSize` of them per request with `enableBatch`). A pass in which one of them fails is the last of that sync.

The operations of one row go one per pass, each based on the version the one
before produced, so a row with n operations queued takes n passes whatever
`pageSize` says; the other rows are not held behind it. Every operation of the
row that goes through also re-carries the server's answer into the row's
operations still queued, so such a backlog costs more than its requests. 2,000
edits of one row queued with `coalesce: false`, beside 1,000 other rows: the
other rows go out in the first two passes, the row's own in the next 1,998,
and the push takes 25 s on the soak's device for 3,000 requests of a
millisecond each. Keep coalescing on (the default) unless the server has to
see every edit.

### Fewer Operations, Fewer Commits

`SyncWriter` folds an edit into the operation already queued for its row, as
long as no push has taken that operation: a burst of edits of one row is one
operation and one request (`db.syncWriter(coalesce: false)` keeps one per
write). An edit made while the row's operation is on its way is an operation of
its own and waits for it. On the device, a pulled page is one commit (its rows
and the cursor together), and a pushed batch is two: one that takes the
operations, one that writes the answers, the acknowledgements and the re-base.

---

## Performance Monitoring

### Extracting Timing from SyncCompleted

The `SyncCompleted` event contains the sync duration and statistics:

```dart
engine.events.listen((event) {
  if (event is SyncCompleted) {
    final duration = event.took;
    final timestamp = event.at;
    final stats = event.stats;

    print('Sync completed in ${duration.inMilliseconds}ms');
    print('Pushed: ${stats?.pushed}, Pulled: ${stats?.pulled}');
    print('Conflicts: ${stats?.conflicts}, Resolved: ${stats?.conflictsResolved}');
    print('Errors: ${stats?.errors}');
  }
});
```

### Tracking Push/Pull Statistics

`SyncStats` provides counters:
- `pushed` — number of successfully pushed operations
- `pulled` — number of received records
- `conflicts` — number of detected conflicts
- `conflictsResolved` — number of successfully resolved conflicts
- `errors` — number of errors

### Detecting Slow Syncs

```dart
engine.events.listen((event) {
  if (event is SyncCompleted) {
    if (event.took > Duration(seconds: 30)) {
      logWarning('Slow sync detected: ${event.took.inSeconds}s');
    }
  }
});
```

### Error Monitoring

```dart
int errorCount = 0;
DateTime? errorWindowStart;

engine.events.listen((event) {
  if (event is SyncErrorEvent) {
    errorWindowStart ??= DateTime.now();
    errorCount++;

    // Check error threshold
    final windowDuration = DateTime.now().difference(errorWindowStart!);
    if (windowDuration < Duration(minutes: 5) && errorCount > 10) {
      logAlert('High sync error rate: $errorCount errors in ${windowDuration.inSeconds}s');
      errorCount = 0;
      errorWindowStart = null;
    }
  }

  if (event is OperationFailedEvent) {
    logError(
      'Operation ${event.opId} failed for ${event.kind}/${event.entityId}, '
      'willRetry: ${event.willRetry}',
    );
  }
});
```

### Pull Progress Monitoring

```dart
engine.events.listen((event) {
  if (event is SyncProgress && event.phase == SyncPhase.pull) {
    print('Pull progress: ${event.done} records');
  }

  if (event is CacheUpdateEvent) {
    print('Cache update [${event.kind}]: '
        '+${event.upserts} upserts, -${event.deletes} deletes');
  }
});
```

---

## Optimization for Large Datasets

### Selective Sync

`sync()` takes `pushKinds` and `pullKinds` to sync only some of the engine's kinds:

```dart
// Sync only critical tables
await engine.sync(
  pushKinds: {'users', 'messages'},
  pullKinds: {'users', 'messages'},
);

// Less important tables -- less frequently
Timer.periodic(Duration(minutes: 30), (_) async {
  await engine.sync(
    pushKinds: {'audit_logs', 'analytics'},
    pullKinds: {'audit_logs', 'analytics'},
  );
});
```

This allows:
- Prioritizing important data
- Reducing load during frequent sync
- Splitting sync into stages

### Cursor-based Pagination Efficiency

The pull service uses cursor-based pagination based on `updatedSince` + `afterId`. This means:
- Only records changed since the last pull are requested
- No data duplication between pages
- Each subsequent sync requests only the delta

```dart
// Cursor is saved after each page
await _cursorService.set(kind, Cursor(ts: since, lastId: afterId));
```

### Preventing Full Table Scans

To ensure the server API works efficiently:
- Ensure the server has an index on `(updated_at, id)` for each table, or `(user_id, updated_at, id)` when every list is one user's
- Use `includeDeleted: true` (default) to correctly handle soft-delete without separate queries

---

## Network Optimization

### Reducing Round-Trips via Batch Push

The most effective way to reduce the number of HTTP requests:

```dart
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  enableBatch: true,
  batchSize: 100,
  pushConcurrency: 3,
);
```

### HTTP Client Reuse

`RestTransport` creates one `http.Client` and sends every request through it, so its connections are reused already; `transport.close()` closes it. Pass a client of your own to share one connection pool with the rest of the app, or to close the client `createRestSyncEngine` would otherwise create. A client you pass in is yours to close:

```dart
import 'package:http/http.dart' as http;

// Single client for the entire app (keep-alive, connection pooling)
final httpClient = http.Client();

final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  client: httpClient,
);

// Don't forget to close the client when done
// httpClient.close();
```

### Retry Timeout Configuration

```dart
// Fast failure on unstable network: lower requestTimeout too, which bounds
// how long an attempt may send and receive nothing (30 s by default)
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  requestTimeout: const Duration(seconds: 10),
  maxRetries: 3,
  backoffMin: Duration(milliseconds: 500),
  backoffMax: Duration(seconds: 30),
);

// Persistent sending for critical data
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  maxRetries: 10,
  backoffMin: Duration(seconds: 2),
  backoffMax: Duration(minutes: 5),
);
```

---

## Measured at Scale

`example/soak` runs devices of the demo's schema against the demo backend for
as long as it is told — each device a process with a database file of its own —
and reports memory, timers, latencies, requests and whether every device ended
with the server's rows (`fvm dart run soak --help` in `example/soak`). These are
its numbers on a laptop (Apple M3 Pro; a device is a debug build under
`flutter test`, the demo backend runs on the same machine), and the bounds a
release keeps. A phone is slower and its network is not a loopback: the shapes
carry over, the milliseconds do not.

| What | Measured | Bound |
|---|---|---|
| First sync of 100,000 rows of one kind (201 pages of 500, 26 MB) | 4.6 s; memory +33 MB | under a minute; memory grows by the page, not by the table |
| The same rows again: `fullResync()` / `fullResync(clearData: true)` | 3.7 s / 5.2 s | as the first sync |
| The search engine over those 100,000 rows | 4.5 s; a search 20 ms | |
| 50 kinds × 2,000 rows, first sync | 1.7 s, 250 requests | a sync costs a request per kind even when nothing changed |
| 10,000 operations queued offline, then one sync | coalesced into 2,000: 1.7 s (0.3 s with `enableBatch`); one per edit: 8.8 s (3.4 s) | |
| 50 notes of 5 MB | everything arrives whole; memory +1.2 GB pushing, +1.3 GB pulling one page | `pageSize × row size` of a few megabytes (see [Page Size](#page-size-pagesize)) |
| 1,200 writes a minute on one device, another listening to the live feed | 1,151 wakes made 117 pulls; the listener held every row 0.5 s after the writer's last push | a stream of writes sets `enqueuePushMaxWait`: without it, nothing is pushed until the stream stops |
| The backend restarted every 30 s for 5 minutes | one sign-in renewal per device per restart; converged | the live feed is back within `reconnectionDelayMax` of the server (29 s with 30 s) |
| A device database of 2 GB (10.7 million rows) | an ordinary sync of 10 edits: 51 ms, against 21 ms on a few megabytes | an ordinary sync stays in tens of milliseconds whatever the database's size: it reads through indexes, never a table whole |
| Two hours: four devices each writing a row a second and editing one every 5 s, the live feed on, `startAuto` every 5 s, a minute of delays and `503`s every 15 minutes | converged at every check (28,668 rows on each device at the end); 22,000 runs and 34,000 wakes a device; the Dart heap 73 → 76 MB; timers, stream subscriptions, sockets and HTTP connections as many at the end as after the warm-up | memory flat (+15 MB in two hours, not in the Dart heap); nothing left behind by a run, a wake or a retry |
| Ten minutes of three devices writing, editing and deleting one another's rows (357 deletes; now and then an edit merged over a delete brings a row back) | converged at every check (1,645 todos and 1,610 notes on each device at the end) | every device ends with the server's rows, a row brought back included |
| Two engines on one database (the readings with a batch transport of their own), an hour at 10 rows a second on each of two devices | 72,000 rows converged; each engine sent only its own kinds; memory and timers flat | |
| Eight days on a fake clock (`SyncConfig.clock`) | the timer fired 2,304 times of 2,304; full resyncs at 0 h and 168 h; 18 retries in an hour of outage; no retry within a `Retry-After` of a day; one token renewal per expiry; at most 4 timers pending | nothing fires twice or never; timers do not accumulate |

A device that kept a cursor through a server that lost its data keeps the rows
the server forgot: nothing pushes them again and no tombstone removes them, and
the rows written after the loss arrive as usual. `fullResync(clearData: true)`
makes it the server's again (see `docs/cases.md`, P39).

---

## Scenario Recommendations

### Configuration Profiles

| Parameter | Mobile App | Desktop | Background Service | IoT Device |
|---|---|---|---|---|
| `pageSize` | 200 | 500 | 2000 | 100 |
| `pushConcurrency` | 1-3 | 3-5 | 5-10 | 1 |
| `enableBatch` | `true` | `true` | `true` | `false` |
| `batchSize` | 50 | 100 | 200 | — |
| `maxPushRetries` (with `retryTransportErrorsInEngine`) | 5 | 3 | 7 | 10 |
| `backoffMin` | 1s | 1s | 500ms | 5s |
| `backoffMax` | 2min | 1min | 30s | 10min |
| `fullResyncInterval` | 7 days | 7 days | 1 day | 30 days |
| auto sync interval | 2-5 min | 1-3 min | 30 sec | 30-60 min |

`SyncConfig`'s `backoffMin` / `backoffMax` time the engine's own retries: the
retry after a failed send with `pushOnEnqueue`, and the `maxPushRetries`
attempts with `retryTransportErrorsInEngine`. Without either, the transport's
(`RestTransport(maxRetries:, backoffMin:, backoffMax:)`) are the ones that
count.

### Mobile App

```dart
final config = SyncConfig(
  pageSize: 200,
  fullResyncInterval: Duration(days: 7),
  pushOnEnqueue: true,
);

final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  pushConcurrency: 3,
  enableBatch: true,
  batchSize: 50,
);

final engine = SyncEngine(
  db: database,
  transport: transport,
  tables: tables,
  config: config,
);

engine.startAuto(interval: Duration(minutes: 3));
```

### Desktop App

```dart
final config = SyncConfig(
  pageSize: 500,
  backoffMax: Duration(minutes: 1),
  fullResyncInterval: Duration(days: 7),
);

final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  pushConcurrency: 5,
  enableBatch: true,
  batchSize: 100,
);

engine.startAuto(interval: Duration(minutes: 1));
```

### Background Service

```dart
final config = SyncConfig(
  pageSize: 2000,
  backoffMin: Duration(milliseconds: 500),
  backoffMax: Duration(seconds: 30),
  fullResyncInterval: Duration(days: 1),
);

final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  pushConcurrency: 10,
  enableBatch: true,
  batchSize: 200,
);

engine.startAuto(interval: Duration(seconds: 30));
```

### IoT Device

```dart
final config = SyncConfig(
  pageSize: 100,
  backoffMin: Duration(seconds: 5),
  backoffMax: Duration(minutes: 10),
  fullResyncInterval: Duration(days: 30),
);

final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  pushConcurrency: 1,
  enableBatch: false,
  maxRetries: 10,
);

engine.startAuto(interval: Duration(minutes: 60));
```
