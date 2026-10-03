# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Breaking

- **Requires `offline_first_sync_drift` 0.3.0** (`^0.3.0`). With it,
  `createRestSyncEngine<DB extends SyncDatabaseMixin>` — it was `DB extends
  GeneratedDatabase`, and a database without the mixin failed only when the
  engine was made; now it does not compile. A call with a concrete database
  (`createRestSyncEngine(db: appDatabase, …)`) needs no change; code generic
  over the database bounds it with `SyncDatabaseMixin`.
- **Contract: a write's `2xx` body is the record as JSON, or nothing** (F-1
  of the edge-case round, 2026-10-02). A non-empty `2xx` body that is not
  JSON — a captive portal's sign-in page, a proxy's error page, a static
  host's `index.html` at every path — is not taken for the API's answer: a
  `PushError` whose error is a `NetworkException` (its cause the
  `TransportException` with the status and the body; the message names the
  body's label), not counted against the operation, and the rest of the push
  is held back. It was a success without a version: the operation left the
  queue, and the server never had it. An empty body (`204`) and a JSON body —
  a record or not, whatever its label — are what they were; a `DELETE` is
  read the same way. The label does not decide: JSON labelled `text/html`
  (PHP's `echo json_encode`, Django's `HttpResponse`, Express's `res.send`)
  is the API's answer, as a pull of the same server takes it (decisions
  review, 2026-10-03). **Migration:** a server that answers a write with
  plain text (`OK`) has every such write refused now — answer the record as
  JSON, or `204`.
- **Contract: a creation is sent with `If-None-Match: *`** (F-5). An upsert
  without a base version — a `PUT` to the record's URL, not a force push —
  asks the server to store it only when no live record has that id, and to
  answer `409` with the one it holds otherwise: one id created on two devices
  (an id made from a date or a natural key) is a conflict, resolved by the
  table's strategy (`manual` asks), not a silent overwrite of the first. A
  server that ignores the header keeps the last creation, as before.
  **Migration:** a browser app whose server's CORS does not allow
  `If-None-Match` fails every creation's preflight — allow it, or pass
  `sendIfNoneMatch: false`. A server that evaluates `If-None-Match` itself
  answers `412`; with the record in the body that is the same conflict.
- **Contract: a pull page whose versions are finer than a microsecond is
  refused** (F-3). A row whose `updated_at` / `updatedAt` has a seventh or
  later fractional digit that is not `0` (a Go or Java server's nanoseconds)
  fails the pull of its kind with a `TransportException.parseError` that names
  the row, the version and the rule. Such a version can never be sent back as
  it is — Dart keeps microseconds — so every edit of the row was a conflict
  with its own base and every pull read the row again, silently.
  `.1234560Z` (.NET's round-trip form of a microsecond value) passes.
  **Migration:** store and compare versions at microseconds at most (Go:
  `Truncate(time.Microsecond)`).

### Added

- `createRestSyncEngine(owner:)`: the user the database is synced for,
  passed on to `SyncEngine(owner:)` — an engine for anybody else is refused
  with a `DatabaseOwnerException` before it sends anything.
- `RestTransport(sendIfNoneMatch:)` and `createRestSyncEngine(sendIfNoneMatch:)`
  (default `true`): whether a creation carries `If-None-Match: *` (see
  Breaking).

### Changed

- **A write answered with a redirect** (F-15). A `307` or `308` whose
  `Location` is on the same origin (scheme, host, port) is followed — the
  same method, body and headers, `X-Idempotency-Key`, `If-Match` and the
  credentials included — five times at most, not counted as a retry; a
  `POST /batch` too. Any other `3xx` — `301`, `302`, `303`, another origin,
  no `Location` — is a `NetworkException` (its cause the
  `TransportException` with the status) that names the write and the
  `Location`: not counted against the operation, and the rest of the push is
  held back. dart:io follows no redirect of a `PUT` or a `DELETE`, and a
  `3xx` was an error of the operation: five syncs, and every write queued
  behind an API that moved was parked as stuck.
- **`requestTimeout` bounds a silence, not an attempt** (F-12). An attempt
  fails when it sent and received nothing for that long — while getting a
  connection, between the parts of the request body the connection takes
  (64 KiB at a time), until the answer's head, between the parts of its
  body. A page or a write that keeps moving on a slow link is not cut: with
  the defaults (30 s, 500 rows a page) a link under ~32 kB/s could never pull
  a page over ~960 kB. What the body hands to the connection counts as sent:
  a client that reads the whole body before it sends any (a browser's) counts
  the upload as one silence, and the operating system's send buffer drains
  unseen. And a timeout once the connection was there does not stop the rest
  of the push any more — the operation stays queued, not counted, and goes
  again under its key; a timeout while getting the connection still does, like
  a refused one. A big write used to hold every operation behind it. The
  request is still an `http.Request` (an `AbortableRequest` before): a client
  of the app's own that reads `request.body` reads it as before.

- **A `Retry-After` longer than `backoffMax` is not cut short** (QA RT-2).
  The transport cut the server's wait to `backoffMax` and sent the request
  again before the server allowed it. A wait up to `backoffMax` is still
  waited for inside the call; a longer one fails the request at once — a
  `PushError` / thrown `TransportException` with the new `retryAfter` — and
  the engine's retry comes back no sooner (`offline_first_sync_drift`,
  `SyncConfig.pushOnEnqueue`). Every `TransportException` built from a `429`
  or `5xx` response now carries the wait it asked for, the retries used up
  or not: a push, a delete, a batch, a pull, a fetch.

- **`412 Precondition Failed` and `428 Precondition Required` are
  conflicts, like a `409`** (K2-17): with the server's record they are a
  `PushConflict`, without it an error of the operation. A push, a delete and
  a batch item are read by one classifier now; they had a status ladder
  each, and a `412` was an error. The one other difference that goes with
  it: a `DELETE` answered with a `2xx` other than `200` / `204` (`202`, say)
  is a success, like any `2xx`; it was an error.
- A force push carries an `X-Idempotency-Key` of its own,
  `{opId}:force:{fingerprint of the body}`, instead of the key of the request
  that was answered with the `409`. A server that stores its answers by key —
  as the IETF Idempotency-Key draft and Stripe do, 409s included, and as
  `docs/backend-transport.md` recommended — replayed the rejection: the
  conflict could never be resolved, and every sync sent the same requests
  again without an event saying so. A retry still carries the key of the
  request it repeats, and a push still carries the op's `opId`.
- A batch result without an integer `statusCode` is a `PushError`
  (`TransportException.parseError`) of that operation. It used to count as a
  `200`: the operation was acknowledged and left the queue whether the server
  had applied it or not.
- `batchSize` below 1 throws an `ArgumentError`. With `0` a batch push looped
  forever.

### Added

- **A request answered `401` is sent once more with renewed credentials**
  (K2-16). `RestTransport(refreshToken: …)` — and
  `createRestSyncEngine(refreshToken: …)` — is asked for them; without it
  `token` is asked again, and a request is not sent twice with the same
  credentials. Per request, inside the retry loop: requests rejected
  together (a batch, `pushConcurrency` of them) share one renewal, and the
  ones still to be sent carry the renewed credentials from the start. A
  second `401` fails the request as before. An expired token used to fail
  every op of the push until the next sync.
- `RestTransport(sendIfMatch: true)` sends a write's base version as
  `If-Match` (`"<_baseUpdatedAt>"`), for servers that check versions with
  HTTP preconditions — never for a force push or the ops of a batch
  request. Off by default. The `If-Match` code had been there, unused
  (K2-17).
- `RestTransport.close()` closes the HTTP client the transport created; a
  `client` passed in stays open. `SyncEngine.dispose()` does not call it.
- `createRestSyncEngine(requestTimeout: …)`. The helper did not pass the bound
  on, so its users could neither shorten nor turn off the 30 s default.

### Fixed

- **A pull page of another shape is a parse error, not a `TypeError`**
  (edge-cases round, FA4). A `200` whose body is a list, whose `items` is
  not a list, or whose `nextPageToken` is not a string threw a `TypeError` —
  outside the `SyncException` hierarchy — at every sync of the kind; it is a
  `TransportException.parseError` now, with the body. A numeric
  `nextPageToken` (`"nextPageToken": 2`) is read as the token `"2"`.
- (Tested, no change) **A `401` on page 2 of a pull** (QA RT-3) costs one
  renewal and page 2 asked for again with the new token — not page 1, and
  not a failed kind: the retry is of the one request that was refused, from
  the cursor the pull had reached. `test/e2e/unauthorized_retry_e2e_test.dart`
  pins it (a token that expires between pages of an engine's pull).
- A `2xx` body that is not a record — `{"ok": true}`, a `{"data": …}`
  envelope, `{}`, a batch `data` that is not an object — is a success without
  a version, like a `204`. It was handed to the engine as the server's row:
  the engine could not read it, the acknowledgement was rolled back, and the
  kind's push, and with it its pull, failed on every sync. A body is a record
  when it has an id or an `updatedAt` field, the rule a `409` already used.
- A timed-out attempt is aborted, which closes its connection. It was given
  up on but left in flight: one more open socket for every timeout, until the
  client was closed.
- `Retry-After` as an HTTP-date (the IMF-fixdate form), measured from the
  response's own `Date`. Only seconds were read: a date was ignored, and the
  retry went out after the shortest backoff.

### Security

- **An answer is read up to `maxResponseBytes`, 32 MiB by default** (security
  pass, 2026-10-02). Every answer was read whole into memory, however long
  it ran: a server — broken, hostile, or a proxy in between — that streamed
  a body without end was read until the app ran out of memory. A larger one
  now — a `Content-Length` that says so, or a body that goes on past the
  limit — is aborted and fails with a `TransportException` that names the
  limit, and is not sent again. **Migration:** an app whose pages are larger
  (rows with images as base64, long documents) raises
  `RestTransport(maxResponseBytes: …)` or asks for fewer rows at a time
  (`SyncConfig.pageSize`); `null` reads any size, as before.
- (With the core's 0.3.0) The record a write is answered with is not written
  over another row when it names another id, and a `409` that reports
  another record settles nothing: `test/e2e/conflict_e2e_test.dart`, "handles
  server returning wrong entity in conflict response", now pins the
  operation failing and staying queued. It pinned the old behaviour, under
  which the merge was forced onto the right record and the server's newer
  version was lost.

### Documentation

- `docs/backend-transport.md`: compare versions as points in time, not as
  strings (the client writes `_baseUpdatedAt` back as `…12:00:00.000Z`,
  whatever form the server sent); a table of what the client does with each
  status; how the client pages (every `pageToken` comes with the advanced
  `updatedSince` and `afterId`, so a token must not be an offset); batch mode
  still sends force pushes, fetches and pulls to the single-entity endpoints,
  and the batch example is idempotent and soft-deletes; the engine never calls
  `health()` and fetches only in `dropStuckOperations()`; `SyncEngine` cannot
  use the `POST` path.
- README: the fake e2e server is not importable (`test/` is not published);
  `batchPath`, `requestTimeout` and `close()` are listed.
- `docs/backend-transport.md`, the contract of the edge fixes (2026-10-02):
  a write's `2xx` body (JSON, or nothing); redirects; `If-None-Match: *` on a
  creation — in the `PUT` headers, the validation pseudo-code (the
  idempotency key first, then a live record, then the base), CORS; "The
  Precision of a Version" — every write moves `updated_at` strictly forward,
  whole seconds are too coarse, microseconds at most (the Go row of the
  comparison table fixed); a conflict's resolution is a write based on the
  version the `409` reported, under `{opId}:resolve:{fingerprint}`, and only
  `clientWins` forces (`offline_first_sync_drift` 0.3.0); `requestTimeout` as a
  silence, and which timeouts stop the rest of a push.

## [0.2.2] - 2026-09-19

### Changed

- Requires `offline_first_sync_drift: ^0.2.2`.
- A push that fails with an HTTP status is reported as
  `PushError(TransportException)` carrying `statusCode` and `responseBody` —
  single requests and the entries of a batch response alike. It used to be an
  `http.ClientException('Push failed 401')`: the status only existed inside a
  string, so the engine could not tell an expired token or an outage from a
  rejected operation (`SyncErrorInfo.category` was always `unknown`).
  `FetchError` already worked this way.
- Once an op fails because the network is gone (after its retries) or the
  token was rejected (`401`), the remaining ops of that `push()` are not sent
  and get the same error. Each of them used to run through its own retries
  and timeouts first: with the defaults more than 30 s per queued op, for a
  queue that could not go anywhere. A `403`, a `4xx` or a `5xx` may be about
  one op and does not stop the batch.

### Fixed

- A payload that cannot be encoded as JSON is that op's error
  (`TransportException`, no request sent). It was encoded inside the retry
  loop, retried `maxRetries` times and then reported as a network failure.

## [0.2.1] - 2026-09-19

### Changed

- Requires `offline_first_sync_drift: ^0.2.1`.

### Fixed

- A `409` that does not carry the server's record is a `PushError`
  (`TransportException`, status 409) instead of a `PushConflict` built from
  whatever the body was. An empty body, HTML from a proxy, a JSON array, an
  error envelope such as `{"error": "conflict"}` or an empty `current` used to
  become a conflict whose "server data" was that body and whose timestamp was
  `DateTime.now()`. The default `autoPreserve` strategy then "resolved" it and
  force-pushed the result past the server's version check. The op now stays
  queued and is retried. A body is a record when it has a non-empty `current`
  / `serverData` object, or is itself an object with an id or an `updatedAt`
  field. The same applies to `409` entries of a batch response.
- The timestamp of a conflict is read like every other server timestamp: a
  value without a zone designator is UTC, not device-local time.

## [0.2.0] - 2026-09-19

### Breaking

- The minimum Dart SDK is now **3.13** (was 3.7).
- Requires `offline_first_sync_drift: ^0.2.0`.
- Every HTTP attempt is now bounded by the new `requestTimeout`
  (default **30 s**, covers reading the response body). Pass
  `requestTimeout: null` to restore the previous unbounded behaviour.

### Added

- `RestTransport.requestTimeout`. Without a bound a half-open connection hung
  `pull` / `push` / `fetch` / `health` — and with them `SyncEngine.sync()` —
  forever, and no retry was ever triggered. A timed-out attempt is retried
  like any other network failure.

### Fixed

- Entity ids are encoded as exactly one URL path segment. They were
  interpolated raw, so `a#b` addressed `a`, `a?b` became a query, `a/b` another
  route, and `..` resolved to the parent — a `DELETE` against the collection
  root. Ids that no encoding can make safe (`.`, `..`, and an empty id for
  delete / fetch) are rejected with a `TransportException` before any request
  is sent.
- A query string on the base URL (`https://api.example.com/v1?tenant=acme`) is
  kept on every request.
- `drift` is declared under `dependencies`: `lib/` imports it, but it was only
  a dev dependency.

## [0.1.2] - 2026-02-13

### Changed

- Updated dependency to `offline_first_sync_drift: ^0.1.2`

## [0.1.1] - 2025-01-27

### Fixed

- Updated dependency to `offline_first_sync_drift: ^0.1.1`

### Documentation

- Improved installation and usage examples

## [0.1.0] - 2024-11-27

### Added

- Initial release
- `RestTransport` implementation of `TransportAdapter`
- REST API contract with standard CRUD endpoints
- Configurable retry with exponential backoff
- Parallel push support via `pushConcurrency` parameter
- Conflict detection with `409 Conflict` response handling
- Force push headers (`X-Force-Update`, `X-Force-Delete`)
- Idempotency support via `X-Idempotency-Key` header
- `TestServer` for E2E testing with:
  - Data seeding and manipulation
  - Error simulation (network errors, invalid JSON)
  - Request recording and inspection
  - Configurable conflict checking

