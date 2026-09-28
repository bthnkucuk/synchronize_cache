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
);
```

> **Performance Tip**: Using `pushConcurrency: 5` speeds up synchronization **~5x** with high network latency. E2E tests show push batch time reduced from 600ms to 120ms (with 50ms latency per request).

### Parameters

| Parameter | Type | Description |
|-----------|------|-------------|
| `base` | `Uri` | Base API URL |
| `token` | `Future<String> Function()` | Authorization token provider, asked for every request |
| `refreshToken` | `Future<String> Function()?` | Renews the credentials after a `401`; the request is sent once more with them (default: `token` is asked again) |
| `sendIfMatch` | `bool` | Send a write's base version as `If-Match` (default: `false`) |
| `client` | `http.Client?` | HTTP client (optional) |
| `backoffMin` | `Duration` | Minimum retry delay (default: 1s) |
| `backoffMax` | `Duration` | Maximum retry delay (default: 2m) |
| `maxRetries` | `int` | Maximum retry attempts (default: 5) |
| `pushConcurrency` | `int` | Parallel push requests (default: 1) |
| `enableBatch` | `bool` | Enable batch push endpoint (default: `false`) |
| `batchSize` | `int` | Maximum operations per batch request (default: `100`, at least 1) |
| `batchPath` | `String` | Batch endpoint path, relative to `base` (default: `'batch'`) |
| `requestTimeout` | `Duration?` | Bound on one attempt; a timed-out attempt is aborted and retried (default: 30s, `null` disables it) |

`transport.close()` closes the HTTP client the transport created (a `client` you pass in stays yours). `SyncEngine.dispose()` does not call it, and `createRestSyncEngine` does not hand out its transport: pass your own `client` if you need to close it.

## REST API Contract

### Endpoints

| Method | URL | Description |
|--------|-----|-------------|
| `GET` | `/{kind}` | Pull with pagination |
| `GET` | `/{kind}/{id}` | Fetch single entity |
| `POST` | `/{kind}` | Create without an id (server generates it) — not usable with `SyncEngine`, which needs ids generated on the client |
| `PUT` | `/{kind}/{id}` | Update |
| `DELETE` | `/{kind}/{id}` | Delete |
| `GET` | `/health` | Health check |

### Query Parameters (Pull)

```
GET /daily_feeling?updatedSince=2024-01-01T00:00:00Z&limit=100&includeDeleted=true
```

| Parameter | Description |
|-----------|-------------|
| `updatedSince` | ISO8601 timestamp |
| `limit` | Page size |
| `pageToken` | Next page token |
| `afterId` | ID for cursor pagination |
| `includeDeleted` | Include soft-deleted |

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

### Force Push Headers

| Header | Value | Description |
|--------|-------|-------------|
| `X-Force-Update` | `true` | Force update |
| `X-Force-Delete` | `true` | Force delete |
| `X-Idempotency-Key` | `{opId}`, or `{opId}:force:{fingerprint}` for a force push | Names the request; retries keep it |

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
