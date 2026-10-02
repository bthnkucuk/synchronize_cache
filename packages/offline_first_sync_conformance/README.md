# offline_first_sync_conformance

Does your server speak the sync contract of
[`offline_first_sync_drift`](../offline_first_sync_drift/README.md)? This
package checks **any backend** against
[`docs/backend-transport.md`](../../docs/backend-transport.md), from a URL and
a token: the HTTP contract request by request, then the real client —
`RestTransport` and `SyncEngine` of this repository on an in-memory database —
and, when you name it, the live feed. Every check is **PASS**, **FAIL** or
**SKIP**, with the request and the response that decide it and the sentence of
the contract it tests. The report orders the FAILs by what they cost your app,
and gives the curl of each.

The repository's demo backend (`example/backend`) is the reference: it passes
every check.

## Run it

```sh
cd packages/offline_first_sync_conformance
dart run offline_first_sync_conformance \
  --base-url https://api.example.com --token <a test user's token> \
  --kind tasks --sample '{"title": "Conformance check", "done": false}' \
  --report report.md --json report.json
```

**Use a test user.** The kit writes records of its own — every id starts with
`conformance-<run>-`, `<run>` 8 hex digits per run — under the token's user,
and deletes them at the end; `client.full-resync` pulls every record of the kind
that user has.

| Flag | |
|---|---|
| `--base-url` | The API's base URL; every path is resolved below it, as RestTransport resolves them (`https://api.example.com/v1` → `/v1/tasks/<id>`). Required |
| `--token` | The bearer token (`Bearer ` is added unless the value names its scheme, `Token abc`). Without it, `$CONFORMANCE_TOKEN` — a token on a command line stays in the shell's history |
| `--kind` | The kind to write and pull. Default `todos` |
| `--sample` | One record the kind accepts, as JSON, without `id` and the versions (removed if given, and said). Default `{"title": "Conformance check"}`. The kit changes its `title` (or `name`, `text`, `body`, `note`, `notes`, `description`, `label`, or else its first text field) from write to write, so that every write is a change it can see |
| `--device` | The `X-Device-Id` of the kit's writes. Default `conformance` |
| `--report`, `--json` | Write the report as Markdown, as JSON |
| `--only` | Groups or check ids, comma-separated: `--only paging,batch,upsert.force`. `--list` shows them |
| `--feed` | `ws` or `socketio`: also check the live feed (`none` by default) |
| `--feed-path` | Where the feed is below the origin: `/ws`, `/socket_io` for socket.io by default (the demo backend's paths; a stock socket.io server is at `/socket.io`) |
| `--throttle` | `'<METHOD> <path> [json]'`: a request of your server's own that makes its next write answer `429` or `503`, for `retry-after`. The demo backend: `'POST /simulate/throttle {"requests":1,"retryAfter":1}'` |
| `--verbose` | Print every request as it is made |

Exit code: `0` when no check FAILed, `1` when one did, `64` for arguments it
cannot use.

The kit calls nothing but the contract's endpoints — `GET /health`,
`GET|PUT|DELETE /<kind>[/<id>]`, `POST /batch`, the CORS preflight — the feed
`--feed` names and the hook `--throttle` names.

## What a result means

- **PASS**: the server answered as the contract says, in this run. A run proves
  no more than it saw: `timestamps.commit-order` writes twenty records while a
  client pages, and a race it did not meet is not ruled out.
- **FAIL**: it did not; the evidence says what came back instead, and "what to
  fix first" says what it costs — *nothing syncs*, *changes are lost or never
  arrive*, *operations get stuck or are sent for ever*, *browser clients*,
  *optional*. The curl of every FAIL repeats its request (`export
  CONFORMANCE_TOKEN=<token>` first: no report holds the token).
- **SKIP**: the server does not offer what the check needs — no `POST /batch`
  (or not for this kind), no CORS at all, If-Match not checked, no `device_id`,
  no way to provoke a `429` — or a record the check needed could not be
  written (the check that covers that write FAILs). Not a failure: the report
  says what it means for your app ("Settings your app needs": keep
  `enableBatch` off, set `batchSize` to what the server takes, keep
  `sendIfMatch` off).

## The checks

The HTTP contract first, then the real client and the feed. *Tier* is what a
FAIL costs (1 nothing syncs … 5 optional).

| Check | What | The contract's section | Tier |
|---|---|---|---|
| `health` | `GET /health` answers 2xx | Health: Availability Check | 5 |
| `auth.401` | No token or an unknown one: 401 | Status Codes | 1 |
| `upsert.create` | PUT of a new id creates the record and answers it | Push: Creating/Updating a Single Entity | 1 |
| `fetch.record` | `GET /<kind>/<id>`: the record, or 404 | Fetch: Retrieving a Single Entity | 5 |
| `fetch.encoded-id` | An id that needs percent-encoding comes back as it was | Push: Creating/Updating a Single Entity | 3 |
| `upsert.fresh-base` | A write based on the current version is accepted | Push / Comparing Versions | 1 |
| `upsert.stale-base` | A write based on another version: 409 with the record | Server-Side Conflicts | 2 |
| `upsert.force` | X-Force-Update, under a key of its own, is applied | Force Push: Forced Update | 3 |
| `upsert.unreadable-base` | A base the server cannot read is a 400, on PUT and DELETE | Push: Creating/Updating a Single Entity | 2 |
| `delete.tombstone` | DELETE leaves a tombstone that pages out | Soft Delete / Delete: Deleting an Entity | 2 |
| `delete.stale-base` | A delete based on another version: 409 with the record | Delete: Deleting an Entity | 2 |
| `delete.force` | X-Force-Delete, under a key of its own, deletes | Delete: Deleting an Entity | 3 |
| `delete.missing` | DELETE of an unknown id: 404 or 2xx | Delete: Deleting an Entity / Status Codes | 3 |
| `paging.shape` | A page: items with id and updated_at, a token or null | Pull: Fetching Data | 1 |
| `paging.position` | updatedSince is inclusive; with afterId, strictly after | Pull: Fetching Data / Pagination | 2 |
| `paging.same-ms` | Rows that share a version all arrive, 2 a page | Pagination (Cursor-Based) | 2 |
| `paging.walk` | The client's walk: every row once, in order, to the end | Pagination (Cursor-Based) | 1 |
| `paging.tombstones` | includeDeleted=true carries tombstones, false leaves them out | Soft Delete | 2 |
| `idempotency.replay` | An update sent again: the same answer, stored once | Idempotency | 2 |
| `idempotency.replay-later` | Sent again after a later write: the answer it got then | Idempotency | 2 |
| `idempotency.delete-replay` | A delete sent again: done, not a conflict | Idempotency | 2 |
| `batch.envelope` | `POST /batch` answers each op: a string `opId`, an integer `statusCode` | Batch Push / Status Codes | 3 |
| `batch.mixed` | A mixed batch: each op answered like a single request | Batch Push / Status Codes | 3 |
| `batch.replay` | The same ops again: the same answers, nothing applied twice | Batch Push | 2 |
| `batch.size` | RestTransport's default batch of 100 ops, or the size it takes | RestTransport Configuration / Status Codes | 3 |
| `device.id` | X-Device-Id comes back as device_id | RestTransport Configuration — Naming the Device | 5 |
| `timestamps.format` | Every updated_at and deleted_at is an ISO 8601 time with a zone | Comparing Versions | 3 |
| `timestamps.precision` | Versions a browser can echo back: milliseconds | Push: Creating/Updating a Single Entity | 3 |
| `timestamps.versions` | Each write of a record gets a later version, to the millisecond | Push / Server-Side Conflicts | 2 |
| `timestamps.commit-order` | Writes landing while a client pages never land behind it | Pagination (Cursor-Based) | 2 |
| `cors.preflight` | The preflight allows the methods and the client's headers | Automatic Retries — Server Recommendations | 4 |
| `cors.expose` | Retry-After, Date and ETag are exposed | Automatic Retries — Server Recommendations | 4 |
| `cors.errors` | A 401 and a 409 carry the CORS headers too | Status Codes | 4 |
| `retry-after` | A 429 or 503 says Retry-After in a form the client reads | Automatic Retries | 4 |
| `if-match` | If-Match / 412 / 428: checked and taken in the client's form | Status Codes | 5 |
| `client.push` | SyncEngine pushes new rows and takes the server's versions | Push: Creating/Updating a Single Entity | 1 |
| `client.conflict` | A conflict with another device's write is resolved | Server-Side Conflicts — What Happens After a 409 on the Client | 2 |
| `client.tombstone` | Another device's delete reaches the client as a tombstone | Soft Delete — Client-Side Handling | 2 |
| `client.paged-pull` | 25 rows another device wrote, pulled 7 a page: all arrive | Pagination — How the Client Pages Through a Kind | 1 |
| `client.batch-push` | enableBatch: 25 rows pushed in `POST /batch` requests of 10 | Batch Push — Client Configuration | 3 |
| `client.full-resync` | A full resync leaves the rows as the server has them | Soft Delete — Hard Delete vs Soft Delete | 2 |
| `feed.refuse` | An unknown token is refused in a way the client reads | Live Feed: Telling Apps What Changed | 5 |
| `feed.wake` | A write wakes the user's app within a second | Live Feed: Telling Apps What Changed | 5 |

Every check makes the records it needs, so any of them runs alone
(`--only paging.walk`). Where it reads a record back it pages for it, as the
client does (`GET /<kind>/<id>` is optional for SyncEngine: only
`dropStuckOperations()` calls it, and `fetch.*` checks it).

**The real client** runs on a drift database in memory with one generic table,
`conformance_records(id, data, updated_at, deleted_at, deleted_at_local)` —
`data` holds a record's other fields as JSON — whose push sends the sample's
keys. Each check gets an engine whose cursor stands on a record the kit just
wrote, so that it pulls only what the check writes after it — except
`client.full-resync`, which pulls the kind from the epoch.

**The feed** is read as the wake listener's channels
(`sync_socket_wake_listener`) read it: `/ws?token=…` refused with a close
`4401`, `4403` or `1008` or a `401`/`403` handshake; socket.io (Engine.IO
v4, the websocket transport) signed in with `{"token": …}` in the CONNECT,
refused with `connect_error`, woken with `sync:wake` `{"kind", "id"?,
"device"?}`. A wake is a JSON object whose `kind` is the run's.

## In a test

```dart
import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';

final report = await ConformanceRun(
  ConformanceOptions(
    baseUrl: Uri.parse('http://localhost:8080'),
    token: token,
    kind: 'tasks',
    sample: {'title': 'Conformance check'},
    only: {'paging', 'upsert'},
  ),
).run();
expect(report.passed, isTrue, reason: markdownReport(report));
```

## Not checked

- **Keys scoped to the user** ("Scope the key to the user"): one token sees one
  user.
- **An id with `/`** (`%2F` in the path): many proxies and routers refuse or
  split it; the encoded-id check uses `key a+b:ç` (`%20`, `%C3%A7`).
- **socket.io over long-polling**: the wake listener uses the websocket
  transport.
- **A feed's rooms**: that a wake reaches the writing user's apps *only* takes a
  second user.

## The demo backend

```sh
cd example/backend && dart_frog dev --port 8081
curl -s -X POST localhost:8081/auth/login -H 'Content-Type: application/json' -d '{"user":"checker"}'
cd packages/offline_first_sync_conformance
CONFORMANCE_TOKEN=<token> dart run offline_first_sync_conformance --base-url http://localhost:8081 \
  --feed ws --throttle 'POST /simulate/throttle {"requests":1,"retryAfter":1}'
```

42 PASS, 1 SKIP (`if-match`: it does not check preconditions). The e2e test
does the same against a backend it starts itself:

```sh
dart test --run-skipped --tags e2e test/e2e
```

## Tests

`dart test` checks every check against a fake server in memory
(`test/support/fake_server.dart`) — right in everything, and with a fault per
way to break each check, so that every PASS, FAIL and SKIP path runs.
