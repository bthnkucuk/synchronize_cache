# offline_first_sync_drift_rest

REST transport adapter for [offline_first_sync_drift](https://pub.dev/packages/offline_first_sync_drift).

## Installation

```yaml
dependencies:
  offline_first_sync_drift_rest: ^0.2.2
```

## Usage

### RestTransport

```dart
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';

final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await getAccessToken()}',
  backoffMin: const Duration(seconds: 1),
  backoffMax: const Duration(minutes: 2),
  maxRetries: 5,
  pushConcurrency: 5, // Send 5 requests in parallel
);

final engine = SyncEngine(
  db: database,
  transport: transport,
  tables: [/* ... */],
);
```

One-liner helper:

```dart
final engine = createRestSyncEngine(
  db: database,
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await getAccessToken()}',
  tables: [/* ... */],
  pushConcurrency: 5,
  owner: userId, // optional: the user this database is synced for
);
```

`createRestSyncEngine<DB extends SyncDatabaseMixin>` takes the database the
engine does, and passes `owner` on to `SyncEngine(owner:)`: an engine for
another user's database is refused with a `DatabaseOwnerException` before it
sends anything.

> **Performance Tip**: `pushConcurrency: 5` sends five requests at a time, which pays off with high network latency. With 50 ms added to every request, ten operations take at least 500 ms one at a time and at least 100 ms five at a time; `test/e2e/parallel_push_test.dart` requires the parallel push to take less than 60 % of the sequential one.

### Parameters

| Parameter | Type | Description |
|-----------|------|-------------|
| `base` | `Uri` | Base API URL |
| `token` | `Future<String> Function()` | Value of the `Authorization` header, asked at the start of every push, pull page, fetch and force push (the requests of one push share it), and again after a `401` when there is no `refreshToken` |
| `refreshToken` | `Future<String> Function()?` | Renews the credentials after a `401`; the request is sent once more with them (default: `token` is asked again) |
| `sendIfMatch` | `bool` | Send a write's base version as `If-Match` (default: `false`) |
| `sendIfNoneMatch` | `bool` | Send a creation (an upsert without a base version) with `If-None-Match: *` (default: `true`; off for a server whose CORS does not allow the header) |
| `client` | `http.Client?` | HTTP client (optional) |
| `backoffMin` | `Duration` | Minimum retry delay (default: 1s) |
| `backoffMax` | `Duration` | Maximum retry delay (default: 2m) |
| `maxRetries` | `int` | Maximum retry attempts (default: 5) |
| `pushConcurrency` | `int` | Parallel push requests (default: 1) |
| `enableBatch` | `bool` | Enable batch push endpoint (default: `false`) |
| `batchSize` | `int` | Maximum operations per batch request (default: `100`, at least 1) |
| `batchPath` | `String` | Batch endpoint path, relative to `base` (default: `'batch'`) |
| `requestTimeout` | `Duration?` | How long one attempt may send and receive nothing — a slow link that keeps delivering is not cut; a timed-out attempt is aborted and retried, and once its connection was there it does not stop the rest of the push (default: 30s, `null` disables it) |

`transport.close()` closes the HTTP client the transport created (a `client` you pass in stays yours). `SyncEngine.dispose()` does not call it, and `createRestSyncEngine` does not hand out its transport: pass your own `client` if you need to close it.

## REST API Contract

### Endpoints

| Method | URL | Description |
|--------|-----|-------------|
| `GET` | `/{kind}` | Pull with pagination |
| `GET` | `/{kind}/{id}` | Fetch single entity — `SyncEngine` asks only in `dropStuckOperations()` |
| `POST` | `/{kind}` | Create without an id (server generates it) — not usable with `SyncEngine`, which needs ids generated on the client |
| `PUT` | `/{kind}/{id}` | Update |
| `DELETE` | `/{kind}/{id}` | Delete |
| `POST` | `/batch` | With `enableBatch: true` (`batchPath`): a push's upserts and deletes in one request, answered per operation — see [Batch Push](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/backend-transport.md#batch-push) |
| `GET` | `/health` | Health check — `SyncEngine` never calls it |

### Query Parameters (Pull)

```
GET /daily_feeling?updatedSince=2024-01-01T00:00:00Z&limit=100&includeDeleted=true
```

| Parameter | Description |
|-----------|-------------|
| `updatedSince` | ISO 8601: `updated_at` of the last record the client stored (the epoch on the first pull) |
| `afterId` | `id` of that record. With `updatedSince`: return the records after `(updatedSince, afterId)` in `(updated_at, id)` order |
| `limit` | Page size |
| `pageToken` | The previous page's `nextPageToken`. It comes with `updatedSince` and `afterId` already moved to that page's last record, so it must not be an offset |
| `includeDeleted` | The engine always sends `true`: return tombstones |

Sort by `updated_at`, then `id`. See [Pagination](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/backend-transport.md#pagination-cursor-based).

### Response Format (Pull)

```json
{
  "items": [
    {"id": "123", "name": "...", "updated_at": "..."}
  ],
  "nextPageToken": "abc123"
}
```

### Conflict Detection

Client sends `_baseUpdatedAt` on update:

```json
PUT /daily_feeling/123
{
  "name": "Updated",
  "_baseUpdatedAt": "2024-01-01T12:00:00.000Z"
}
```

Server compares it with the current `updated_at` as a point in time — not as a
string: the client writes every timestamp back in Dart's UTC form
(`2024-01-01T12:00:00.000Z`), whatever form the server sent (see
[Comparing Versions](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/backend-transport.md#comparing-versions)).
A `DELETE` carries it as a query parameter
(`DELETE /daily_feeling/123?_baseUpdatedAt=…`); a force push carries none.
Answer a successful write with the saved record, as JSON: the client writes it
to the row and re-bases the edits still queued for it. A non-empty `2xx` body
that is not JSON, or one labelled `text/html` — a captive portal's page, a
static host's `index.html` — is not taken for an answer: the operation stays
queued. Keep every version at microseconds at most, moving forward at every
write: a pull page whose versions are finer than a microsecond is refused (see
[The Precision of a Version](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/backend-transport.md#the-precision-of-a-version)).

A creation — an upsert with no base version — carries `If-None-Match: *`
instead: store it only when you hold no live record under that id, and answer
`409` with the one you hold otherwise (the same id created on another device).
A server that ignores the header keeps the last creation. The write that
resolves a conflict is a `PUT` (or `DELETE`) based on the version the `409`
reported, under a key of its own; only `clientWins` forces it.

On mismatch returns `409 Conflict` — or `412 Precondition Failed` / `428
Precondition Required`, which the client reads the same way (a server that
checks `If-Match`: see `sendIfMatch`):

```json
{
  "error": "conflict",
  "current": {"id": "123", "name": "Server version", "updated_at": "..."},
  "serverTimestamp": "2024-01-01T12:30:00Z"
}
```

### Write Headers

| Header | Value | Description |
|--------|-------|-------------|
| `X-Force-Update` | `true` | Force update |
| `X-Force-Delete` | `true` | Force delete |
| `If-None-Match` | `*` | A creation: `409` with the record when one is live under the id |
| `If-Match` | `"{base version}"` | With `sendIfMatch: true` |
| `X-Idempotency-Key` | `{opId}`; `{opId}:resolve:{fingerprint}` for a conflict's resolution; `{opId}:force:{fingerprint}` for a force push | Names the request; retries keep it |

A write answered `307` or `308` to the same origin is sent there as it was;
any other `3xx` is an error that costs the operation no attempt and stops the
rest of the push (the API moved: move `base`).

## E2E Testing

The package's own e2e tests run against an in-process fake server,
`test/e2e/helpers/test_server.dart`. It is not part of the published API — a
`package:` import only reaches `lib/` — so copy it if it is useful for your own
tests. Its API:

```dart
// Data
server.seed(kind, data);           // Add entity
server.update(kind, id, data);     // Update directly
server.get(kind, id);              // Get entity
server.getAll(kind);               // Get all by kind
server.clear();                    // Clear storage

// Error simulation
server.failNextRequests(count, statusCode: 500);               // N errors
server.delayNextRequests(const Duration(milliseconds: 100));   // Delay
server.returnInvalidJson(true);                                // Invalid JSON
server.returnIncompleteConflict(true);                         // Incomplete conflict response
server.returnWrongEntity(true);                                // Wrong entity
server.answerWritesWith((record) => {'data': record});         // Writes answer with something else

// Settings
server.conflictCheckEnabled = true;     // Enable conflict checking
server.replaysByIdempotencyKey = true;  // Answer a known X-Idempotency-Key from storage, 409s included

// Inspection
server.recordedRequests;  // List of all requests
server.requestCounts;     // Count by method
```

## Tests

```bash
# Generate the e2e test database first
dart run build_runner build

# Run e2e tests
dart test test/e2e/conflict_e2e_test.dart

# With verbose output
dart test test/e2e/ --reporter expanded
```

### Test Coverage

- ConflictStrategy.serverWins
- ConflictStrategy.clientWins  
- ConflictStrategy.lastWriteWins
- ConflictStrategy.merge (+ deepMerge, preservingMerge)
- ConflictStrategy.autoPreserve
- ConflictStrategy.manual
- Delete conflicts
- Batch conflicts
- Table-specific configs
- Network errors & retries
- Invalid server responses

## Additional Information

- [GitHub Repository](https://github.com/cherrypick-agency/synchronize_cache)
- [API Documentation](https://pub.dev/documentation/offline_first_sync_drift_rest/latest/)
- [Issue Tracker](https://github.com/cherrypick-agency/synchronize_cache/issues)
