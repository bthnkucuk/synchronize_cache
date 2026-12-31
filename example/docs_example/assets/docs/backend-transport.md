---
sidebar_position: 7
---
# Backend and Transport

A guide for backend developers on implementing a server API compatible with `offline_first_sync_drift`, and for client developers on configuring the transport layer.

---

## REST API Contract

The client library expects a specific set of endpoints from the server. Each endpoint is described below with exact request and response formats.

### Pull: Fetching Data

```
GET /{kind}
```

Fetches a list of entities from the server with pagination and incremental sync support.

**Query Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|:---:|-------------|
| `updatedSince` | `string` (ISO 8601) | yes | Return records where `updated_at >= value`. With `afterId`: the records after `(updatedSince, afterId)` in `(updated_at, id)` order |
| `limit` | `int` | yes | Maximum number of records per page |
| `pageToken` | `string` | no | The previous page's `nextPageToken`. Sent together with `updatedSince` and `afterId`, which have already moved to that page's last record |
| `afterId` | `string` | no | `id` of the last record the client has: with `updatedSince`, the position to continue after |
| `includeDeleted` | `bool` | no | Include soft-deleted records (defaults to `true`) |

How the client moves from page to page is described in [Pagination](#pagination-cursor-based).

**Request Headers:**

```http
GET /tasks?updatedSince=2025-01-01T00:00:00.000Z&limit=500&includeDeleted=true
Accept: application/json
Authorization: Bearer eyJhbGciOi...
```

**Response Format (200 OK):**

```json
{
  "items": [
    {
      "id": "550e8400-e29b-41d4-a716-446655440000",
      "title": "Buy milk",
      "done": false,
      "updated_at": "2025-01-15T10:00:00Z"
    },
    {
      "id": "6ba7b810-9dad-11d1-80b4-00c04fd430c8",
      "title": "Call mom",
      "done": true,
      "updated_at": "2025-01-15T10:05:00Z",
      "deleted_at": "2025-01-15T11:00:00Z"
    }
  ],
  "nextPageToken": "eyJ0cyI6IjIwMjUtMDEtMTVUMTA6MDU6MDBaIiwibGFzdElkIjoiNmJhN2..."
}
```

- `items` — array of JSON objects. Each object must contain `id` and `updated_at` (or `updatedAt`): an ISO-8601 string, or an integer the client reads as milliseconds since the epoch (`updatedSince` still comes as an ISO-8601 string) — a page of which no record carries a version the client can read leaves its cursor where it was, and the pull reports it as a `ParseException`.
- `nextPageToken` — string for requesting the next page. `null` if this is the last page. Optional: after a full page without one, the client asks for the next page by `updatedSince` and `afterId` alone.
- Sorting: `ORDER BY updated_at ASC, id ASC` — required for stable pagination.

**Response Codes:**

| Code | Description |
|------|-------------|
| 200 | Success |
| 401 | Unauthorized |
| 429 | Rate limit (client will automatically retry, see `Retry-After`) |
| 5xx | Server error (client will automatically retry) |

---

### Push: Creating/Updating a Single Entity

```
PUT /{kind}/{id}
```

Creates or updates an entity (upsert). The client generates the `id` (UUID) itself.

**Request Headers:**

| Header | Description |
|--------|-------------|
| `Authorization` | Authorization token |
| `Content-Type` | `application/json` |
| `X-Idempotency-Key` | Names this request: the operation's `opId`, or `{opId}:force:{fingerprint}` for a force push (see [Idempotency](#idempotency)) |
| `X-Force-Update` | `true` — skip conflict checks (after client-side merge) |
| `If-None-Match` | `*` — on a creation: an upsert without `_baseUpdatedAt`. Store it only when you hold no live record under this `id`; otherwise answer `409` with the record you hold (see [the validation](#server-side-validation-algorithm)) |
| `If-Match` | The base version, with `RestTransport(sendIfMatch: true)` (see [Status Codes](#status-codes)) |

**Request Body:**

```json
{
  "title": "Buy milk",
  "done": true,
  "_baseUpdatedAt": "2025-01-15T10:00:00Z"
}
```

- `_baseUpdatedAt` — timestamp of the version the client based its changes on. The server compares it with the current `updated_at` of the record to detect conflicts. Absent for new records, which carry `If-None-Match: *` instead: an id made from a date or a natural key can be created on two devices, and the second creation must not write over the first.
- Text in the body, and the `id` in the path, holds no NUL (U+0000) and does not start with a byte order mark (U+FEFF) when a `SyncWriter` wrote it: the writer refuses both, and half an emoji, because a device cannot read them back as they were written (see [Text a Device Can Read Back](database-tables.md#text-a-device-can-read-back)). An operation built by hand (`db.enqueue`) is sent as it is. A server that cannot store such text — Postgres holds no NUL in `text` or `jsonb` — answers `400` or `422`, which the client counts against the operation.

> **Version precision.** The comparison is an equality check, so `updated_at` must survive a round trip through every client unchanged. Compare the two values as points in time, not as strings (see [Comparing Versions](#comparing-versions)). Dart VM clients keep microseconds (the outbox stores them since 0.2.0), but browsers — JavaScript `Date`, and therefore Dart on the web — only keep **milliseconds**. If web clients talk to your API, generate `updated_at` with millisecond precision (or compare at millisecond precision); otherwise no web client can ever echo a version back and each of its edits is a conflict. Always return the saved record from a successful write: the client re-bases its queued edits of that record onto the returned `updated_at`.

**Response Format (200 OK / 201 Created):**

```json
{
  "id": "550e8400-e29b-41d4-a716-446655440000",
  "title": "Buy milk",
  "done": true,
  "updated_at": "2025-01-15T12:00:00Z"
}
```

The body must be the record itself, as JSON (`Content-Type: application/json`). A JSON body that is not a record — `{"ok": true}`, a `{"data": {…}}` envelope — and an empty body are taken as a success without a version: the client acknowledges the operation, leaves the local row as it is and gets the record with the next pull. A non-empty body that is not JSON is not taken for the API's answer: it is what a captive portal's sign-in page, a proxy's error page or a static host that serves its `index.html` at every path answers. The operation stays queued without using up an attempt, the rest of the push is held back, and the next sync sends it again (up to 0.2.2 it was acknowledged, and the server never had it). The label does not decide — JSON sent as `text/html` is taken, as a pull takes it — but label JSON as JSON: without a `charset`, only `application/json` is read as UTF-8. A body that looks like a record (it has an `id` or an `updated_at`) but that the app's `fromJson` cannot read, or the local database refuses, acknowledges the operation too: the row keeps what the device wrote, the edits queued behind it are based on the version the body names, and the client reports the answer (a `SyncErrorEvent`, counted in `SyncStats.errors`).

Optional `ETag` header with record version:

```http
HTTP/1.1 200 OK
ETag: "v3"
Content-Type: application/json
```

**Response Codes:**

| Code | Description |
|------|-------------|
| 200 | Updated |
| 201 | Created (upsert of a new record) |
| 404 | The record does not exist and was not created: an error that uses up one of the operation's attempts |
| 409 | Version conflict, or a creation (`If-None-Match: *`) over a live record (see [Server-Side Conflicts](#server-side-conflicts)) |
| 429 | Rate limit |
| 5xx | Server error |

Every status the client can get is summarized in [Status Codes](#status-codes).

---

### Push: Creating a New Entity (Without id)

```
POST /{kind}
```

`RestTransport` sends an upsert whose `id` is empty as a `POST` to the collection. **`SyncEngine` cannot use it:** the engine keys the local row, the queued operations and the record's version on the id, and nothing replaces the empty id with the one the server assigns. After a sync the placeholder row and the server's record both exist locally; every later upsert of the placeholder row is another `POST`, and another record on the server; and a table holds only one row with an empty id at a time. With `SyncEngine`, generate the `id` on the client (a UUID) and use `PUT`. The writers hold you to it: `insertAndEnqueue`, `replaceAndEnqueue` and `replaceAndEnqueueDiff` refuse an entity whose id is empty (`SyncableTable.idOf` throws a `StateError`) before they write anything, so only an operation built by hand (`db.enqueue(UpsertOp.create(id: '', …))`) still reaches this endpoint.

**Request Body:**

```json
{
  "title": "New task",
  "done": false
}
```

**Response (201 Created):**

```json
{
  "id": "server-generated-uuid",
  "title": "New task",
  "done": false,
  "updated_at": "2025-01-15T12:00:00Z"
}
```

---

### Force Push: Forced Update

```
PUT /{kind}/{id}
```

Same endpoint as regular push, but with the `X-Force-Update: true` header (for upsert) or `X-Force-Delete: true` (for deletion).

```http
PUT /tasks/550e8400-e29b-41d4-a716-446655440000
Authorization: Bearer eyJhbGciOi...
Content-Type: application/json
X-Idempotency-Key: op-789:force:755baad7
X-Force-Update: true

{
  "title": "Buy milk and bread",
  "done": true
}
```

When the server sees `X-Force-Update: true`, it **skips** the `_baseUpdatedAt` check and saves the data unconditionally. The client sends one to resolve a conflict under `ConflictStrategy.clientWins` — this device's version wins whatever the server holds — and in two cases where a conditional write cannot work: the record the `409` carried has no readable `updated_at`, or the server answered the resolution's conditional write with that very version (it cannot match its own versions as the client sends them back; see [Comparing Versions](#comparing-versions)). Every other resolution is an ordinary write based on the version the `409` reported (see [What Happens After a 409](#what-happens-after-a-409-on-the-client)).

A force push is a request of its own, with its own `X-Idempotency-Key` — not the key of the request that was answered with the `409` (see [Idempotency](#idempotency)). It goes to this endpoint in batch mode as well.

---

### Delete: Deleting an Entity

```
DELETE /{kind}/{id}
```

**Request Headers:**

| Header | Description |
|--------|-------------|
| `Authorization` | Authorization token |
| `X-Idempotency-Key` | The operation's `opId`; for a force delete `{opId}:force:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` (the SHA-256 fingerprint of an empty body) — see [Idempotency](#idempotency) |
| `X-Force-Delete` | `true` — skip conflict checks |

**Query Parameters:**

| Parameter | Description |
|-----------|-------------|
| `_baseUpdatedAt` | Version timestamp for conflict detection |

**Example Request:**

```http
DELETE /tasks/550e8400-e29b-41d4-a716-446655440000?_baseUpdatedAt=2025-01-15T10:00:00Z
Authorization: Bearer eyJhbGciOi...
X-Idempotency-Key: op-456
```

**Response Codes:**

| Code | Description |
|------|-------------|
| 200 | Deleted (with response body) |
| 204 | Deleted (no body) |
| 404 | Not found (the client takes it as done) |
| 409 | Version conflict |

Any `2xx` answers a delete, `202` included (up to 0.2.2 only `200` and `204` did) — with no body or with JSON: a non-empty body that is not JSON is not the API's answer, as for a push.

---

### Fetch: Retrieving a Single Entity

```
GET /{kind}/{id}
```

Retrieves the current state of a single entity. `SyncEngine` only calls it from `dropStuckOperations()`, to make the local row what the server holds: `200` replaces the local row with the record, `404` removes the local row, and any other answer leaves both the row and the operations as they are. Conflict resolution does not fetch: it works with the record the `409` carries.

**Example Request:**

```http
GET /tasks/550e8400-e29b-41d4-a716-446655440000
Authorization: Bearer eyJhbGciOi...
Accept: application/json
```

**Response (200 OK):**

```json
{
  "id": "550e8400-e29b-41d4-a716-446655440000",
  "title": "Buy milk",
  "done": true,
  "updated_at": "2025-01-15T12:00:00Z"
}
```

Optional `ETag` header:

```http
HTTP/1.1 200 OK
ETag: "v3"
```

**Response Codes:**

| Code | Description |
|------|-------------|
| 200 | Found (`FetchSuccess`) |
| 404 | Not found (`FetchNotFound`) |
| other | Error (`FetchError`) |

---

### Health: Availability Check

```
GET /health
```

**Example Request:**

```http
GET /health
Authorization: Bearer eyJhbGciOi...
Accept: application/json
```

**Response:**

Any `2xx` status means the server is available. The response body is irrelevant.

```json
{
  "status": "ok"
}
```

`SyncEngine` never calls `health()`; it is there for your app, for example to show whether the server can be reached.

---

### Status Codes

How the client handles each answer to a push. *Counted* means the failure uses up one of the operation's attempts (`SyncConfig.maxOutboxTryCount`, 5 by default); once they are used up the operation is *stuck*: it stays queued, is no longer sent, and your app decides what becomes of it (`getStuckOperations()`, `retryStuckOperations()`, `dropStuckOperations()`). A failure that is not counted says nothing about the operation — no network, an expired token, a server that is down — and every sync tries again.

| Answer | Upsert (`PUT` / `POST`) | `DELETE` | Retried at once by the transport | Rest of the push | Counted |
|--------|-------------------------|----------|:---:|---|:---:|
| `2xx` | Success; a body that is the record is written to the local row | Success | — | Continues | — |
| `2xx` with a non-empty body that is not JSON, whatever its label | Error: not the API's answer (a captive portal's, a proxy's, a static host's page) | The same | No | **Stops** | No |
| `307`, `308` to the same origin | Sent there: the same method, body and headers, the key included (5 redirects at most) | The same | — | As the answer there | As the answer there |
| Any other `3xx`: `301`, `302`, `303`, a `307` / `308` to another origin or without `Location` | Error: the API is not where the write went | The same | No | **Stops** | No |
| `404` | Error | Success: already gone | No | Continues | Upsert: yes |
| `409`, `412`, `428` with the record | Conflict, resolved by the `ConflictStrategy` | Conflict | No | Continues | No |
| `409`, `412`, `428` without the record, `400`, `410`, `413`, `422` and other `4xx` | Error | Error | No | Continues | Yes |
| `401` | Sent once more with renewed credentials (`refreshToken`); a second `401` is an error | The same | Once, renewed | **Stops** after a second `401` | No |
| `403` | Error | Error | No | Continues | No |
| `408`, `425` | Error | Error | No | Continues | No |
| `429`, `5xx` | Error, once the retries are used up | Error, once the retries are used up | Yes, honouring `Retry-After` | Continues | No |
| No connection: refused, a host that does not resolve, `requestTimeout` while connecting, a connection lost mid-answer | Error, once the retries are used up | Error, once the retries are used up | Yes | **Stops** | No |
| `requestTimeout` once the connection was there: nothing sent or received for that long (a write too big for the link, a slow answer) | Error, once the retries are used up | The same | Yes | Continues | No |

- A `403` is not counted. To reject one record for good, answer `404` or `422`.
- **Redirects:** a write answered `307` or `308` with a `Location` on the same
  origin (scheme, host and port) is sent there as it was — the method, the
  body, `X-Idempotency-Key`, `If-Match` and the credentials. Any other `3xx`
  is not followed: another origin would get the credentials, and after a
  `301`, `302` or `303` a client may send the write again as a `GET`. It
  is not counted against the operation — the API moved, the operation did
  nothing wrong — and it stops the rest of the push; move `base` to where
  the API is. Up to 0.2.2 any `3xx` was an error of the operation, and an
  API that moved parked every queued write as stuck after five syncs. A
  `GET` (a pull, a fetch) is redirected by the HTTP client, as before.
- `412 Precondition Failed` and `428 Precondition Required` are read like a
  `409`: a server that checks versions with HTTP preconditions answers them
  for a stale write, or for one without `If-Match`. With
  `RestTransport(sendIfMatch: true)` a write that has a base version sends it
  as `If-Match: "2026-01-02T03:04:05.006Z"` — the `_baseUpdatedAt` value as a
  strong entity tag; never a force push, never the ops of a batch request.
  Up to 0.2.2 a `DELETE` answered with a `2xx` other than `200` / `204` was an
  error; it is a success now, like any `2xx`.
- **401:** the request is sent once more with the credentials `refreshToken`
  returns (without it, `token` is asked again, and the request is not sent
  twice with the same credentials). Requests rejected together share one
  renewal. A second `401` fails the request, and so does the first when the
  renewal brings nothing new (the same credentials, or a `refreshToken` that
  throws). Either stops the rest of the push, whose ops get the same error
  without being sent.
- **Batch:** each result of a `POST /batch` answer is read like the answer to a single request with its `statusCode`, except that nothing is retried at once and nothing stops the rest. A result without an integer `statusCode`, or no result for an operation, is an error of that operation (counted). An answer to `POST /batch` itself that is not `2xx` fails the whole push once the transport's retries are used up; no operation is counted. An answer the client cannot read (not JSON, a result without a string `opId`, a `409` whose `error` is not an object) fails the whole push like a lost connection: nothing is counted, and every sync sends the batch again.
- **Pull:** any answer but `2xx` fails the pull of that kind (after the retries for `429` / `5xx`); the next sync asks again from the same position.
- **Fetch** (`dropStuckOperations()` only): see [Fetch](#fetch-retrieving-a-single-entity).

*Rest of the push* is the other operations of the same pass, up to
`SyncConfig.pageSize` of the kind. After a pass with a failure the engine takes
no further pass in that sync; the rest of the queue waits for the next one.

---

## RestTransport Configuration

`RestTransport` — a ready-made `TransportAdapter` implementation for REST APIs. Located in the `offline_first_sync_drift_rest` package.

### Constructor Parameters

```dart
RestTransport({
  required Uri base,
  required AuthTokenProvider token,
  AuthTokenProvider? refreshToken,
  bool sendIfMatch = false,
  bool sendIfNoneMatch = true,
  http.Client? client,
  Duration backoffMin = const Duration(seconds: 1),
  Duration backoffMax = const Duration(minutes: 2),
  int maxRetries = 5,
  int pushConcurrency = 1,
  bool enableBatch = false,
  int batchSize = 100,
  String batchPath = 'batch',
  Duration? requestTimeout = const Duration(seconds: 30),
})
```

| Parameter | Type | Default | Description |
|-----------|------|:---:|-------------|
| `base` | `Uri` | — | Base API URL. All requests are built relative to it |
| `token` | `Future<String> Function()` | — | Function returning the `Authorization` header value |
| `refreshToken` | `Future<String> Function()?` | `null` | Renews the credentials after a `401`: the request is sent once more with what it returns. Without it `token` is asked again |
| `sendIfMatch` | `bool` | `false` | Send a write's base version as `If-Match` (for servers that answer `412`) |
| `sendIfNoneMatch` | `bool` | `true` | Send a creation (an upsert without a base version) with `If-None-Match: *`, so that a server answers `409` rather than write it over a record another device created under the same id. Off for a server that cannot take the header (a browser app's server whose CORS does not allow it) |
| `client` | `http.Client?` | `http.Client()` | HTTP client. Useful for tests or adding interceptors |
| `backoffMin` | `Duration` | 1 second | Minimum delay between retries |
| `backoffMax` | `Duration` | 2 minutes | Maximum delay between retries |
| `maxRetries` | `int` | 5 | Maximum number of retry attempts |
| `pushConcurrency` | `int` | 1 | Number of parallel push requests. 1 = sequential |
| `enableBatch` | `bool` | `false` | Enable batch API (multiple operations in one request) |
| `batchSize` | `int` | 100 | Maximum number of operations per batch request (at least 1) |
| `batchPath` | `String` | `'batch'` | Batch endpoint path (relative to `base`) |
| `requestTimeout` | `Duration?` | 30 seconds | How long one attempt may go without sending or receiving anything: getting a connection, between the parts of the request body the connection takes, until the answer's head, between the parts of its body. A slow link that keeps delivering is not cut (up to 0.2.2 it bounded the whole attempt: at 30 s and 32 kB/s no page over a megabyte arrived). A timed-out attempt is aborted, which closes its connection, and retried like a network error; once the connection was there, a timeout does not stop the rest of the push. `null` disables it |

`close()` closes the HTTP client the transport created; a `client` you pass in stays yours to close. `SyncEngine.dispose()` does not call it. `createRestSyncEngine(...)` takes the same parameters, but does not hand out the transport it creates: pass your own `client` when you need to close it.

### Minimal Configuration

```dart
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await authService.getAccessToken()}',
);
```

### Configuration with Parallel Push

```dart
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await authService.getAccessToken()}',
  pushConcurrency: 5,
  maxRetries: 3,
  backoffMin: const Duration(milliseconds: 500),
  backoffMax: const Duration(seconds: 30),
);
```

With `pushConcurrency: 5` the client sends up to 5 operations in parallel. This significantly speeds up push when there is a large backlog of accumulated offline changes.

### Configuration with Batch API

```dart
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await authService.getAccessToken()}',
  enableBatch: true,
  batchSize: 50,
  batchPath: 'batch',
  pushConcurrency: 3,
);
```

With `enableBatch: true` the client groups operations into batch requests of `batchSize` items and can send multiple batches in parallel (`pushConcurrency`).

### Configuration with a Custom HTTP Client

```dart
import 'package:http/http.dart' as http;

// For example, to log requests
class LoggingClient extends http.BaseClient {
  LoggingClient(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    print('${request.method} ${request.url}');
    return _inner.send(request);
  }
}

final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await authService.getAccessToken()}',
  client: LoggingClient(http.Client()),
);
```

### Naming the Device

`RestTransport` does not say which device a request comes from. An app that
wants the server to know — to show who changed a record, or to skip the
live-feed wake of its own write — adds a header with a client of its own, like
the one above: `request.headers['X-Device-Id'] = deviceId;` in `send`. The
example backend (`example/backend`) keeps it as the record's `device_id`: the
header wins over a `device_id` in the body and is cut to 64 characters, so every
pulled version says which device wrote it. Allow the header in CORS. If your
rows carry the field, list it in `SyncConfig.stampFields`, so that an edit the
server already has is not a conflict just because another device wrote it.

---

## Server-Side Conflicts

A conflict occurs when a client attempts to update a record that has already been modified by another client (or the server) since the last pull.

### Detection Mechanism

1. The client receives a record with `updated_at: "2025-01-15T10:00:00Z"` during pull
2. The client modifies the record offline
3. Another client updates the same record, `updated_at` becomes `"2025-01-15T11:00:00Z"`
4. The first client sends a push with `_baseUpdatedAt: "2025-01-15T10:00:00Z"`
5. The server compares: `10:00:00 != 11:00:00` — conflict

### Server-Side Validation Algorithm

```
if (X-Idempotency-Key was applied before)
  return the answer it got then           -- a creation sent again is no conflict with itself

if (X-Force-Update != true)
  AND (If-None-Match == *)
  AND (existing record is live: not deleted)
then
  return 409 Conflict with the record      -- created on another device under the same id

if (X-Force-Update != true)
  AND (_baseUpdatedAt exists)
  AND (instant(existing.updated_at) != instant(_baseUpdatedAt))
then
  return 409 Conflict with the record
```

`If-None-Match: *` comes with a creation — an upsert without `_baseUpdatedAt` — and never with a force push, a delete or a `POST` to a collection. The client resolves the `409` like any other conflict, by the table's `ConflictStrategy`: `manual` asks the resolver, `serverWins` takes your record, `autoPreserve` merges the creation's fields into it and sends the merge. A tombstone is not a live record: a creation over it is stored. A `412 Precondition Failed` with the record — what HTTP prescribes for a failed `If-None-Match` — is read the same way. A server that ignores the header keeps what it did before: the last creation of an id wins, silently. In batch mode an operation carries no headers, so a creation in `POST /batch` is not checked; use ids that are unique per creation (UUIDs) there, or single requests. A browser app's server must allow the header in CORS (see [Automatic Retries](#server-recommendations)); one that cannot is served with `RestTransport(sendIfNoneMatch: false)`, as before.

### Comparing Versions

`_baseUpdatedAt` is the `updated_at` the client last received, but not in the form you sent it: the client parses every timestamp and writes it back the way Dart writes a UTC time — `2025-01-15T12:00:00.000Z`, milliseconds always, microseconds (`.123456Z`) only when they are not zero. Compare the two as points in time. As strings they only match when your server happens to write that exact form: JavaScript's `toISOString()` does; Go's `time.RFC3339` (`…12:00:00Z`), PostgreSQL's `to_json` (`…12:00:00.123456+00:00`) and zone-less SQL (`2025-01-15 12:00:00.5`) do not, and with them every conditional write would be a conflict.

| Server | Comparison |
|--------|------------|
| Node.js | `new Date(base).getTime() === row.updated_at.getTime()` |
| Go | `t, err := time.Parse(time.RFC3339Nano, base)`, then `t.Equal(row.UpdatedAt)` — with `UpdatedAt` written at microseconds (`time.Now().UTC().Truncate(time.Microsecond)`): a nanosecond `UpdatedAt` never equals what a client sends back |
| PostgreSQL | `… WHERE id = $1 AND updated_at = $2::timestamptz` — the database parses the value |
| Zone-less SQL types | Store UTC; convert `_baseUpdatedAt` to UTC before comparing |

Compare at the precision you store: a column that keeps milliseconds is compared with the value cut to milliseconds.

#### The Precision of a Version

A version is compared for equality, and pages are cut by it, so it has to tell every write of a record from the one before:

- **Every write moves `updated_at` strictly forward**, at the precision you store and compare it. Two writes of a record within one tick carry one version: an edit based on the first is taken over the second, and a device whose cursor is on that version never pulls the second.
- **Whole seconds are too coarse.** MySQL's `DATETIME` and `TIMESTAMP` keep whole seconds unless declared `DATETIME(6)` / `TIMESTAMP(6)`: two writes of a record in one second are one version.
- **Microseconds at most.** A client keeps microseconds — a browser milliseconds, see [the precision note](#push-creatingupdating-a-single-entity) — and sends the version back as it read it. Go's `time.Now()` and Java's `Instant.now()` keep nanoseconds: cut them before you store, or no edit ever matches its base and every pull reads the newest row again. `RestTransport` refuses a page whose versions are finer than a microsecond (a seventh fractional digit that is not `0`): the pull of that kind fails with a `TransportException` that says so, instead of every edit becoming a conflict.

| Server | A version that moves forward |
|--------|------------------------------|
| PostgreSQL | `updated_at = GREATEST(clock_timestamp(), updated_at + interval '1 microsecond')` — `timestamptz` keeps microseconds; a new record `clock_timestamp()` |
| MySQL | A `DATETIME(6)` column; `updated_at = GREATEST(NOW(6), updated_at + INTERVAL 1 MICROSECOND)` |
| Go | `v := time.Now().UTC().Truncate(time.Microsecond)`; `if !v.After(prev) { v = prev.Add(time.Microsecond) }` |
| Node.js | `let v = new Date(); if (v <= prev) v = new Date(prev.getTime() + 1);` — milliseconds |

### 409 Conflict Response Format

The client supports multiple response formats. Recommended:

```json
{
  "error": "conflict",
  "current": {
    "id": "550e8400-e29b-41d4-a716-446655440000",
    "title": "Buy milk (updated by another device)",
    "done": false,
    "updated_at": "2025-01-15T11:00:00Z"
  }
}
```

The client looks for server data in the following priority order:
1. `body["current"]` — recommended format
2. `body["serverData"]` — alternative format
3. `body` as a whole — fallback, when it is a record itself (it has an `id` or an `updated_at` / `updatedAt` field)

A `409` without the record is not a conflict the client can resolve: it is an error of the operation, like a `422` (see [Status Codes](#status-codes)). The same holds for `412` and `428`, which are read like a `409`.

Server timestamp is extracted from:
1. `body["serverTimestamp"]`
2. `current["updatedAt"]` or `current["updated_at"]`

Server version (optional):
1. `body["version"]`
2. `current["version"]`
3. `ETag` header

### What Happens After a 409 on the Client

Depending on the configured `ConflictStrategy`:

| Strategy | Behavior |
|----------|----------|
| `serverWins` | Accepts the server version, discards local changes |
| `clientWins` | Retries push with `X-Force-Update: true` |
| `lastWriteWins` | Compares timestamps, the later one wins: the local version is written based on the server's version |
| `merge` | Calls `mergeFunction`, writes the result based on the server's version |
| `autoPreserve` | Smart merge without data loss, written based on the server's version |
| `manual` | Calls `conflictResolver` callback; what it answers is written based on the server's version |

A write that resolves a conflict is an ordinary `PUT` (or `DELETE`): its `_baseUpdatedAt` is the `updated_at` of the record the `409` carried, and its `X-Idempotency-Key` is `{opId}:resolve:{fingerprint}` — a request of its own. Your server needs nothing new for it. If the record changed again in the meantime — another device wrote it, or resolved the same conflict — answer `409` with the newer record, as for any stale write: the client resolves again against it (`manual` asks again), up to `maxConflictRetries` rounds (3 by default), and then leaves the conflict for the next sync. Up to 0.2.x every resolution was a force push without a version, and wrote over such a record unseen. Only `clientWins` forces, and the two cases under [Force Push](#force-push-forced-update).

---

## Idempotency

### X-Idempotency-Key Header

Every `PUT` and `DELETE`, and a `POST` to a collection, carries an `X-Idempotency-Key` that names the request (a `POST /batch` carries none: each operation in it has its `opId`):

| Request | `X-Idempotency-Key` |
|---------|---------------------|
| Push of an operation | The operation's `opId` (a UUID) |
| Resolution of that operation's conflict: a write based on the version the `409` reported | `{opId}:resolve:{fingerprint}`, the fingerprint taken from the base version and the body |
| Force push of that operation after a conflict (`X-Force-Update` / `X-Force-Delete`) | `{opId}:force:{fingerprint}`, the fingerprint taken from the request body |

A retry carries the key of the request it repeats — the transport's own retries after a network error or a `5xx`, and a later sync's attempt when no answer arrived. A resolution is a different request from the push that met the conflict: another base, after a merge another body. It has a key of its own, and a resolution against another version, or with another result, has another key; a force push likewise. Treat keys as opaque strings.

```http
PUT /tasks/abc-123
X-Idempotency-Key: 7f3d2a1b-4e5c-6d8f-9a0b-1c2d3e4f5a6b
Content-Type: application/json

{"title": "Task", "done": false}
```

In batch mode `POST /batch` carries no key: every operation carries its `opId` in the body instead. Force pushes still go to `PUT` / `DELETE /{kind}/{id}`, with their own key.

### Why Idempotency Matters for Offline Sync

1. The client sends an operation, the server processes it
2. The connection drops before the client receives a response
3. The client does not know whether the operation was processed
4. The operation remains in the outbox and is resent
5. Without idempotency this would create a duplicate or double update

### Server Requirements

```javascript
async function handlePut(req, res) {
  const key = req.header('x-idempotency-key');
  const cacheKey = key && `idempotency:${req.user.id}:${key}`;

  // 1. A request seen before gets the answer it got then
  if (cacheKey) {
    const cached = await cache.get(cacheKey);
    if (cached) return res.status(cached.statusCode).json(cached.body);
  }

  // 2. Process the request...
  const result = await processRequest(req);

  // 3. Remember the answer of a write that was applied, for 24 hours
  if (cacheKey && result.status < 300) {
    await cache.set(cacheKey, {
      statusCode: result.status,
      body: result.data,
    }, 86400); // 24 hours
  }

  return res.status(result.status).json(result.data);
}
```

Recommendations:
- Keep the answers for 24 hours (sufficient to cover extended offline periods)
- Scope the key to the user: `idempotency:{userId}:{key}`
- Store the answer of every write you applied: status and body
- A `409` — or any other answer that changed nothing — need not be stored. Evaluated again, a repeated operation meets the record you hold now, which is the one the client should resolve against. Storing every answer, as the IETF Idempotency-Key draft and Stripe do, works as well, because the force push that resolves the conflict has its own key; a replayed `409` carries the record as it was, though, not as it is
- For DELETE it is sufficient to store the execution flag

---

## Custom TransportAdapter

If your backend uses GraphQL, gRPC, WebSocket, or another protocol, you can implement a custom `TransportAdapter`.

### Abstract Interface

```dart
abstract interface class TransportAdapter {
  /// Fetch a page of data from the server.
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  });

  /// Send operations to the server.
  /// Returns a result for each operation including conflicts.
  Future<BatchPushResult> push(List<Op> ops);

  /// Force-push an operation (ignore version conflict).
  /// Used for the clientWins strategy.
  Future<PushResult> forcePush(Op op);

  /// Fetch the current version of an entity from the server.
  Future<FetchResult> fetch({required String kind, required String id});

  /// Check server availability.
  Future<bool> health();
}
```

Report failures the engine can classify. Use `NetworkException` when the server
could not be reached, and `TransportException(statusCode: …)` for a status the
server answered with: they decide whether a failure counts against the
operation's retry budget, and any other error does count. `push()` must return
one result for every operation it is given (a missing one is a counted failure,
and one for an operation it was not given fails the push), and should not throw
for one operation's failure: a throw fails the kind's whole push.

### Data Types

**PullPage** — pull request result:

```dart
class PullPage {
  PullPage({required this.items, this.nextPageToken});

  final List<Map<String, Object?>> items;
  final String? nextPageToken;
}
```

**Op** — sealed class of outbox operations:

```dart
sealed class Op {
  final String opId;          // Operation UUID (for idempotency)
  final String kind;          // Entity type ("tasks", "notes")
  final String id;            // Entity ID
  final DateTime localTimestamp; // Operation creation time
}

class UpsertOp extends Op {
  final Map<String, Object?> payloadJson; // Data to send
  final DateTime? baseUpdatedAt;          // null = new record
  final Set<String>? changedFields;       // Changed fields (for merge)
}

class DeleteOp extends Op {
  final DateTime? baseUpdatedAt;
}
```

**PushResult** — sealed class of push results:

```dart
sealed class PushResult {}

class PushSuccess extends PushResult {
  final Map<String, Object?>? serverData;  // Data from the server
  final String? serverVersion;             // ETag/version
}

class PushConflict extends PushResult {
  final Map<String, Object?> serverData;   // Current data on the server
  final DateTime serverTimestamp;           // Server timestamp
  final String? serverVersion;
}

class PushNotFound extends PushResult {}

class PushError extends PushResult {
  final Object error;
  final StackTrace? stackTrace;
}
```

**BatchPushResult** — batch push result:

```dart
class BatchPushResult {
  final List<OpPushResult> results;

  bool get allSuccess => results.every((r) => r.isSuccess);
  bool get hasConflicts => results.any((r) => r.isConflict);
  bool get hasErrors => results.any((r) => r.isError);
}

class OpPushResult {
  final String opId;
  final PushResult result;
}
```

**FetchResult** — sealed class of fetch results:

```dart
sealed class FetchResult {}

class FetchSuccess extends FetchResult {
  final Map<String, Object?> data;
  final String? version;  // ETag
}

class FetchNotFound extends FetchResult {}

class FetchError extends FetchResult {
  final Object error;
  final StackTrace? stackTrace;
}
```

### Example: GraphQL TransportAdapter

```dart
import 'package:graphql/graphql.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

class GraphQLTransport implements TransportAdapter {
  GraphQLTransport({required this.client});

  final GraphQLClient client;

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    final result = await client.query(QueryOptions(
      document: gql('''
        query Pull(\$kind: String!, \$updatedSince: DateTime!,
                    \$afterId: String, \$limit: Int!, \$cursor: String) {
          syncPull(kind: \$kind, updatedSince: \$updatedSince,
                   afterId: \$afterId, limit: \$limit, cursor: \$cursor) {
            items
            nextPageToken
          }
        }
      '''),
      variables: {
        'kind': kind,
        'updatedSince': updatedSince.toUtc().toIso8601String(),
        'afterId': afterId,
        'limit': pageSize,
        'cursor': pageToken,
      },
    ));

    if (result.hasException) {
      throw NetworkException.fromError(result.exception!);
    }

    final data = result.data!['syncPull'];
    final items = (data['items'] as List)
        .cast<Map<String, Object?>>();

    return PullPage(
      items: items,
      nextPageToken: data['nextPageToken'] as String?,
    );
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    final results = <OpPushResult>[];

    for (final op in ops) {
      final pushResult = await _pushSingle(op);
      results.add(OpPushResult(opId: op.opId, result: pushResult));
    }

    return BatchPushResult(results: results);
  }

  Future<PushResult> _pushSingle(Op op) async {
    try {
      if (op is UpsertOp) {
        final result = await client.mutate(MutationOptions(
          document: gql('''
            mutation Upsert(\$kind: String!, \$id: String!,
                            \$data: JSON!, \$baseUpdatedAt: DateTime) {
              syncUpsert(kind: \$kind, id: \$id, data: \$data,
                         baseUpdatedAt: \$baseUpdatedAt) {
                success
                conflict
                data
                serverTimestamp
              }
            }
          '''),
          variables: {
            'kind': op.kind,
            'id': op.id,
            'data': op.payloadJson,
            'baseUpdatedAt': op.baseUpdatedAt?.toUtc().toIso8601String(),
          },
        ));

        if (result.hasException) {
          // A failure the engine can classify: not reached is not counted
          return PushError(NetworkException.fromError(result.exception!));
        }

        final response = result.data!['syncUpsert'];

        if (response['conflict'] == true) {
          return PushConflict(
            serverData: (response['data'] as Map).cast<String, Object?>(),
            serverTimestamp: DateTime.parse(response['serverTimestamp']),
          );
        }

        return PushSuccess(
          serverData: (response['data'] as Map?)?.cast<String, Object?>(),
        );
      } else if (op is DeleteOp) {
        final result = await client.mutate(MutationOptions(
          document: gql('''
            mutation Delete(\$kind: String!, \$id: String!,
                            \$baseUpdatedAt: DateTime) {
              syncDelete(kind: \$kind, id: \$id,
                         baseUpdatedAt: \$baseUpdatedAt) {
                success
                notFound
                conflict
                data
                serverTimestamp
              }
            }
          '''),
          variables: {
            'kind': op.kind,
            'id': op.id,
            'baseUpdatedAt': op.baseUpdatedAt?.toUtc().toIso8601String(),
          },
        ));

        if (result.hasException) {
          return PushError(NetworkException.fromError(result.exception!));
        }

        final response = result.data!['syncDelete'];

        if (response['notFound'] == true) return const PushNotFound();

        if (response['conflict'] == true) {
          return PushConflict(
            serverData: (response['data'] as Map).cast<String, Object?>(),
            serverTimestamp: DateTime.parse(response['serverTimestamp']),
          );
        }

        return const PushSuccess();
      }

      return PushError(ArgumentError('Unknown op type: $op'));
    } catch (e, st) {
      return PushError(NetworkException.fromError(e, st));
    }
  }

  @override
  Future<PushResult> forcePush(Op op) async {
    // Same as _pushSingle, but with a force: true argument: the server must
    // skip its version check here. A force push that meets the conflict again
    // leaves it unresolved.
    return _pushSingle(op); // simplified
  }

  @override
  Future<FetchResult> fetch({
    required String kind,
    required String id,
  }) async {
    try {
      final result = await client.query(QueryOptions(
        document: gql('''
          query Fetch(\$kind: String!, \$id: String!) {
            syncFetch(kind: \$kind, id: \$id) {
              found
              data
              version
            }
          }
        '''),
        variables: {'kind': kind, 'id': id},
      ));

      if (result.hasException) {
        return FetchError(result.exception!);
      }

      final response = result.data!['syncFetch'];

      if (response['found'] != true) return const FetchNotFound();

      return FetchSuccess(
        data: (response['data'] as Map).cast<String, Object?>(),
        version: response['version'] as String?,
      );
    } catch (e, st) {
      return FetchError(e, st);
    }
  }

  @override
  Future<bool> health() async {
    try {
      final result = await client.query(QueryOptions(
        document: gql('query { health }'),
      ));
      return !result.hasException;
    } catch (_) {
      return false;
    }
  }
}
```

---

## Pagination (Cursor-Based)

### Cursor Class

```dart
class Cursor {
  const Cursor({required this.ts, required this.lastId});

  final DateTime ts;    // Timestamp of the last element
  final String lastId;  // ID of the last element
}
```

The Cursor stores the sync position of each `kind`: the `updated_at` and `id` of the last record the client stored. The client saves it after **every** page, so an interrupted pull continues where it stopped.

### How the Client Pages Through a Kind

1. **First pull:** `updatedSince=1970-01-01T00:00:00.000Z`, no `afterId`, no `pageToken`
2. The server returns up to `limit` records sorted by `(updated_at, id)`, and a `nextPageToken` when there are more
3. The client stores the page and moves its cursor to the page's last record
4. **Next page:** `updatedSince` = that record's `updated_at`, `afterId` = its `id`, and the `nextPageToken` it got — all three together
5. It stops after a page with fewer than `limit` records and no `nextPageToken`. A full page without a token does not stop it: it asks again from the new position
6. **Next sync:** the same request as in step 4, from the saved cursor, without a `pageToken`

From the second page on, `pageToken` never comes alone: `updatedSince` and `afterId` have already moved to the last record of the previous page. Serve every page from `(updatedSince, afterId)` — the records after that position — and treat `pageToken` as optional. A token that counts records from the first request, an offset, skips records: the filter it was counted in has moved on.

One case needs the token: a page with **no** records but more behind it (a server that filters records after its `LIMIT`). The client has no new position then. It sends `updatedSince` and `afterId` unchanged with the new token, and that token has to say where the next page starts.

The client follows a token past at most 32 empty pages in a row, and stops at a
token that repeats. The pull of the kind ends there, and the next sync starts
from the same position. A position the client has passed is never asked for
again, so a record must not land behind it: give it its `updated_at` from one
clock when the write commits. Two writes that commit out of order (the one with
the earlier `updated_at` last) leave that record behind every client that paged
in between, until it changes again or a full resync. Stamp versions in commit
order (a sequence, or one lock around the write and its stamp), or leave the
newest few seconds out of every page (`WHERE updated_at < now() - interval '2 seconds'`).

### Pagination Parameters

| Parameter | Type | Description |
|-----------|------|-------------|
| `updatedSince` | `DateTime` (ISO 8601) | `updated_at` of the last record the client stored (the epoch on the first pull) |
| `limit` | `int` | Page size (defaults to 500 in `SyncConfig.pageSize`) |
| `pageToken` | `String?` | The previous page's `nextPageToken`, when it had one |
| `afterId` | `String?` | `id` of the last record the client stored |

### Why Cursor Is Better Than Offset for Sync

**Offset-based pagination** (`OFFSET 100 LIMIT 50`):
- Records can shift when inserts/deletes happen between pages
- Records can be skipped or duplicated
- Performance degrades at large offsets

**Cursor-based pagination** (`WHERE (updated_at, id) > (cursor_ts, cursor_id)`):
- Stable: each record is guaranteed to be processed exactly once
- Unaffected by inserts/deletes between requests
- Performance is consistent at any position

### Server-Side Implementation

```sql
-- The records after (updatedSince, afterId)
SELECT * FROM tasks
WHERE updated_at > :updatedSince
   OR (updated_at = :updatedSince AND id > :afterId)
ORDER BY updated_at ASC, id ASC
LIMIT :limit;

-- Without afterId (the first pull): WHERE updated_at >= :updatedSince
```

```javascript
async function handleList(req, res) {
  const { kind } = req.params;
  const { afterId } = req.query;
  const since = new Date(req.query.updatedSince);
  const limit = parseInt(req.query.limit || '500', 10);

  let query = db(kind)
    .orderBy('updated_at', 'asc')
    .orderBy('id', 'asc');

  // The position is (updatedSince, afterId); pageToken is not needed.
  if (afterId) {
    query = query.where(function () {
      this.where('updated_at', '>', since).orWhere(function () {
        this.where('updated_at', '=', since).andWhere('id', '>', afterId);
      });
    });
  } else {
    query = query.where('updated_at', '>=', since);
  }

  const items = await query.limit(limit + 1); // +1 to check for next page
  const hasMore = items.length > limit;
  if (hasMore) items.pop();

  // Tells the client there is more. It comes back with the next request,
  // next to updatedSince and afterId, which already say where that page starts.
  const last = items[items.length - 1];
  const nextPageToken = hasMore
    ? `${last.updated_at.toISOString()}|${last.id}`
    : null;

  return res.json({ items, nextPageToken });
}
```

---

## Soft Delete

Soft delete is necessary for synchronization across multiple devices: the client needs to learn that a record was deleted on another device.

### The deleted_at Field on the Server

Instead of physically deleting a record, the server sets `deleted_at`:

```json
{
  "id": "abc-123",
  "title": "Deleted task",
  "done": false,
  "updated_at": "2025-01-15T12:00:00Z",
  "deleted_at": "2025-01-15T12:00:00Z"
}
```

### The includeDeleted Parameter in Pull

The client passes `includeDeleted=true` (default) to receive deleted records:

```http
GET /tasks?updatedSince=2025-01-01T00:00:00Z&limit=500&includeDeleted=true
```

The server must:
- When `includeDeleted=true` — return **all** records, including those where `deleted_at IS NOT NULL`
- When `includeDeleted=false` — return only records where `deleted_at IS NULL`

### Client-Side Handling

The client supports both formats: `deletedAt` (camelCase) and `deleted_at` (snake_case).

A record with `deleted_at != null` is a **tombstone**. The client stores it like
any other record — `deleted_at` included — it does **not** remove the local
row. That is deliberate: the row keeps the version (`updated_at`) the delete
produced, and your app decides when the data physically goes away. Two things
follow:

- Your queries must leave tombstones out. With the `SyncColumns` mixin:
  `..where((t) => t.deletedAt.isNull() & t.deletedAtLocal.isNull())`
  (`deletedAtLocal` marks a delete made on this device that is still queued).
- Tombstones accumulate locally until you remove them, for example after a
  successful sync:
  `(db.delete(db.todos)..where((t) => t.deletedAt.isNotNull())).go()`.

`CacheUpdateEvent.deletes` counts the tombstones a pull wrote over a record the
device had. The tombstone of a record it never had — a new device's first pull
gets every record ever deleted — is neither stored nor counted there:
`CacheUpdateEvent.unknownDeletes` says how many there were.

If your list endpoint ignores `includeDeleted` and never returns deleted
records, a delete made on one device **never** reaches the user's other
devices: they keep showing the record.

### Hard Delete vs Soft Delete

| | Hard Delete | Soft Delete |
|---|---|---|
| **Implementation** | `DELETE FROM table` | `UPDATE SET deleted_at = NOW()` |
| **Multi-device sync** | Not supported | Supported |
| **DB size** | Does not grow | Grows (cleanup needed) |
| **Recommendation** | Single device | Multiple devices |

If you use hard delete, clients do not learn about deletions at all in normal
operation: a pull only ever adds and updates rows, and the periodic full resync
(`fullResyncInterval`, default 7 days) runs with `clearData: false`, so a row
the server no longer returns simply stays. Only `engine.fullResync(clearData:
true)` — which wipes the local tables first — removes it. Use soft delete for
anything that syncs to more than one device.

---

## Batch Push

The Batch API allows sending multiple operations in a single HTTP request, reducing the number of round-trips and speeding up synchronization.

Batch mode covers the push only. Everything else still goes to the single-entity endpoints, so a server that offers `POST /batch` alone cannot resolve a conflict:

- force pushes after a conflict: `PUT` / `DELETE /{kind}/{id}` with `X-Force-Update` / `X-Force-Delete` and their own `X-Idempotency-Key`;
- fetch: `GET /{kind}/{id}`;
- pull: `GET /{kind}`.

### Client Configuration

```dart
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await getToken()}',
  enableBatch: true,   // Enable batch mode
  batchSize: 50,       // Up to 50 operations per request
  batchPath: 'batch',  // POST /batch
  pushConcurrency: 3,  // Up to 3 batch requests in parallel
);
```

### Request Format

```http
POST /batch
Authorization: Bearer eyJhbGciOi...
Content-Type: application/json
```

```json
{
  "ops": [
    {
      "opId": "op-001",
      "kind": "tasks",
      "id": "abc-123",
      "type": "upsert",
      "payload": {
        "title": "Buy milk",
        "done": true
      },
      "baseUpdatedAt": "2025-01-15T10:00:00Z"
    },
    {
      "opId": "op-002",
      "kind": "tasks",
      "id": "def-456",
      "type": "delete",
      "baseUpdatedAt": "2025-01-15T09:30:00Z"
    },
    {
      "opId": "op-003",
      "kind": "notes",
      "id": "ghi-789",
      "type": "upsert",
      "payload": {
        "text": "Note"
      }
    }
  ]
}
```

**Fields for each operation:**

| Field | Type | Description |
|-------|------|-------------|
| `opId` | `string` | Operation UUID (for idempotency and result matching) |
| `kind` | `string` | Entity type |
| `id` | `string` | Entity ID |
| `type` | `string` | `"upsert"` or `"delete"` |
| `payload` | `object?` | Data (upsert only) |
| `baseUpdatedAt` | `string?` | ISO 8601 timestamp for conflict detection |

### Response Format

```json
{
  "results": [
    {
      "opId": "op-001",
      "statusCode": 200,
      "data": {
        "id": "abc-123",
        "title": "Buy milk",
        "done": true,
        "updated_at": "2025-01-15T12:00:00Z"
      },
      "version": "v3"
    },
    {
      "opId": "op-002",
      "statusCode": 409,
      "error": {
        "error": "conflict",
        "current": {
          "id": "def-456",
          "title": "Modified task",
          "updated_at": "2025-01-15T11:30:00Z"
        }
      }
    },
    {
      "opId": "op-003",
      "statusCode": 201,
      "data": {
        "id": "ghi-789",
        "text": "Note",
        "updated_at": "2025-01-15T12:00:00Z"
      }
    }
  ]
}
```

**Fields for each result:**

| Field | Type | Description |
|-------|------|-------------|
| `opId` | `string` | Operation UUID (for matching with the request) |
| `statusCode` | `int` | HTTP status of the operation (200, 201, 404, 409, 500). Required: a result without an integer `statusCode` is an error of that operation |
| `data` | `object?` | Data on success |
| `version` | `string?` | Version/ETag on success |
| `error` | `object?` | Error object on 409 (same format as a single 409) |

The client parses each result by `statusCode`:
- `200-299` -> `PushSuccess` (with `data` as the record, when it is one)
- `404` -> `PushNotFound`
- `409`, `412`, `428` -> `PushConflict` (parses `error` as a conflict)
- Other -> `PushError`
- No integer `statusCode` -> `PushError` (a parse error)

### Performance Considerations

- Batch reduces the number of HTTP round-trips: 100 operations = 1 request instead of 100
- On the server, operations can be processed within a transaction
- `batchSize` limits the payload size to prevent timeouts
- With `pushConcurrency > 1`, multiple batches are sent in parallel

### Server-Side Implementation

```javascript
app.post('/batch', async (req, res) => {
  const { ops } = req.body;
  const results = [];

  for (const op of ops) {
    // The opId is the operation's idempotency key, as the header is for a
    // single request: an operation seen before gets the answer it got then.
    const cacheKey = `idempotency:${req.user.id}:${op.opId}`;
    const cached = await cache.get(cacheKey);
    if (cached) {
      results.push({ opId: op.opId, ...cached });
      continue;
    }

    try {
      const handle = { upsert: handleUpsertOp, delete: handleDeleteOp }[op.type];
      const result = handle
        ? await handle(op)
        : { statusCode: 400, error: { message: `Unknown type ${op.type}` } };
      if (result.statusCode < 300) {
        await cache.set(cacheKey, result, 86400); // 24 hours
      }
      results.push({ opId: op.opId, ...result });
    } catch (err) {
      results.push({
        opId: op.opId,
        statusCode: 500,
        error: { message: err.message },
      });
    }
  }

  return res.json({ results });
});

// Versions are compared as points in time (see "Comparing Versions").
const sameInstant = (a, b) => new Date(a).getTime() === new Date(b).getTime();

async function handleUpsertOp(op) {
  const existing = await db(op.kind).where({ id: op.id }).first();
  const now = new Date();

  if (!existing) {
    await db(op.kind).insert({ ...op.payload, id: op.id, updated_at: now });
    const created = await db(op.kind).where({ id: op.id }).first();
    return { statusCode: 201, data: created };
  }

  if (op.baseUpdatedAt && !sameInstant(existing.updated_at, op.baseUpdatedAt)) {
    return {
      statusCode: 409,
      error: { error: 'conflict', current: existing },
    };
  }

  await db(op.kind).where({ id: op.id }).update({
    ...op.payload,
    updated_at: now,
  });
  const updated = await db(op.kind).where({ id: op.id }).first();
  return { statusCode: 200, data: updated };
}

async function handleDeleteOp(op) {
  const existing = await db(op.kind).where({ id: op.id }).first();

  if (!existing) return { statusCode: 404 };

  if (op.baseUpdatedAt && !sameInstant(existing.updated_at, op.baseUpdatedAt)) {
    return {
      statusCode: 409,
      error: { error: 'conflict', current: existing },
    };
  }

  // A soft delete: the tombstone is how the user's other devices learn of it.
  const now = new Date();
  await db(op.kind).where({ id: op.id }).update({
    deleted_at: now,
    updated_at: now,
  });
  return { statusCode: 204 };
}
```

---

## Automatic Retries

`RestTransport` automatically retries requests on network errors and certain HTTP status codes.

### Which Codes Are Retried

- `429 Too Many Requests` — respecting the `Retry-After` header
- `500-599` — server errors
- No answer: a network error, or an attempt that sent and received nothing for `requestTimeout` (it is aborted first)

### Exponential Backoff

The delay between attempts doubles with each retry:

```
Attempt 1: 1 sec  (backoffMin)
Attempt 2: 2 sec
Attempt 3: 4 sec
Attempt 4: 8 sec
Attempt 5: 16 sec
... up to backoffMax (2 min by default)
```

If the server returns `Retry-After` on a `429` or a `5xx`, the transport does not send that request again before then: a wait up to `backoffMax` is waited out inside the call, and a longer one fails the request at once (see below). The engine's own retry (`pushOnEnqueue`) waits too. A `sync()` started any other way (the `startAuto` timer, a wake, the app) sends what is queued whenever it runs. The transport reads both forms RFC 9110 allows: seconds (`Retry-After: 30`) and a date in the IMF-fixdate form (`Retry-After: Wed, 15 Jan 2025 12:00:30 GMT`), measured from the response's own `Date` header when there is one. The two obsolete date forms are not read; such a value falls back to the backoff.

### Server Recommendations

```http
HTTP/1.1 429 Too Many Requests
Retry-After: 30
```

A wait up to `backoffMax` is waited for inside the call (at least `backoffMin`), and the request is sent again. A longer one is not waited out there — a sync would hang for as long as the server says: the request fails at once with a `TransportException` whose `retryAfter` is the wait, and the engine's own retry (`SyncConfig.pushOnEnqueue`) comes back no sooner than that (`OutboxEntry.nextAttemptAt` says when). The wait costs the operation no attempt. It used to be cut to `backoffMax`, and the retry went out before the server allowed it.

In a browser the client can read `Retry-After`, `Date` and `ETag` only when your server lists them in `Access-Control-Expose-Headers`. The requests carry `Authorization`, `Content-Type`, `X-Idempotency-Key`, `X-Force-Update`, `X-Force-Delete` and — on a creation — `If-None-Match`, plus `If-Match` with `sendIfMatch: true` and any header your own `client` adds (an `X-Device-Id`, say); `Access-Control-Allow-Headers` has to allow them. A preflight that does not allow `If-None-Match` fails every creation of a browser app: allow it, or turn it off with `sendIfNoneMatch: false`.

---

## Live Feed: Telling Apps What Changed

Optional. Sync is a pull: without a feed, a change made on one device reaches another at that device's
next sync. A live feed tells the apps of a user *that* a kind changed — never the rows — and the app
answers with its ordinary pull, so paging, tombstones and conflicts stay on the contract above. The
client side is `sync_socket_wake_listener` (Flutter Integration, section 6).

A wake names the kind; it may also name the record and the device that wrote it — the request's
`X-Device-Id` — so an app can skip the wake of its own write (`WakeEvent.onlyFrom`). Send it after the
write is committed, to the writing user's apps only (a room per user), and refuse a connection whose
credentials you do not accept in a way the client can read as a refusal: it then renews the sign-in and
connects again at once, instead of retrying a stale token with backoff.

The wake listener reads two shapes of feed:

| | A plain WebSocket | socket.io |
|---|---|---|
| Client | `WebSocketWakeChannel(url:, parse:, authProvider:)` | `SocketIoWakeChannel(urlProvider:, pathProvider:, authProvider:)` — the listener's default |
| Signed in by | the upgrade: a `?token=` (the one place a browser can put it), or headers off the web | the CONNECT's auth payload, e.g. `{"token": "…"}` |
| A wake | any frame your `parse` turns into a `WakeMessage` | the event `sync:wake` (or the `event:` you name) with `{"kind", "id"?, "device"?}` |
| Refused | a close with `4401`, `4403` or `1008`, or the handshake answered `401` / `403` | the connection middleware's error — the client's `connect_error` |
| Reconnecting | the listener, with its backoff | socket.io after a dropped transport; the listener after a refusal or a kick |

The example backend (`example/backend`) offers both, on the same port, to the same rooms, signed in
with the same token:

- `GET /ws?token=<token>` — JSON frames: `{"type": "hello", "clients": 2}` on connect, then
  `{"type": "changed", "kind": "todos", "userId": "alice", "id": "…", "at": "…", "device": "B"}` after
  every write; refused with `4401`.
- `/socket_io/` — a socket.io server (Engine.IO v4, Socket.IO v5; the websocket transport only, the
  namespace `/` only): `io('http://localhost:8080', {path: '/socket_io', transports: ['websocket'],
  auth: {token}})`, then `sync:wake` with `{"kind", "userId", "id", "at", "device"}` — the fields of
  `/ws`'s `changed`. Refused with `connect_error`, `{"message": "Sign in first: …"}`. The path is not
  socket.io's usual `/socket.io`, which cannot be a dart_frog route; the client's `path` option says
  where it is.

`POST /simulate/refuse_feed` refuses the next handshakes of either, as an expired sign-in is refused.
The demo listens to `/ws` for every kind but the readings, which are woken over socket.io (case L6,
`docs/cases.md`).

---

## Checking Your Backend

`offline_first_sync_conformance` (`packages/offline_first_sync_conformance` in
this repository) checks a server against this page from its URL and a test
user's token:

```sh
cd packages/offline_first_sync_conformance
dart run offline_first_sync_conformance --base-url https://api.example.com \
  --token <token> --kind tasks --sample '{"title": "Conformance check"}' \
  --report report.md
```

It checks the HTTP contract request by request — paging by `(updatedSince,
afterId)`, versions and `409`s, force pushes, tombstones, idempotency,
`POST /batch`, timestamps, CORS, `Retry-After`, If-Match — then syncs with
`RestTransport` and `SyncEngine` themselves, and with `--feed ws` or
`--feed socketio` checks the live feed. It writes only records of its own
(`conformance-<run>-…`) and deletes them at the end.

A **PASS** means the server answered as this page says, in that run. A
**FAIL** comes with what came back, the sentence of this page it breaks, what
it costs your app, and the curl that shows it. A **SKIP** is something your
server does not offer — no `POST /batch`, no CORS, If-Match not checked, no
`--throttle` request that provokes a `429` — and the report says what your
app then has to set. The example backend passes every check but `if-match`,
which it does not implement. The package's README lists the checks.
