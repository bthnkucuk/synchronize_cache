# The demo backend

`example/backend` (the package `demo_backend`) is the Dart Frog server of the
docs app's demo — `example/docs_example`, `/app/**`. It speaks the REST
contract `RestTransport` expects ([`docs/backend-transport.md`](../../docs/backend-transport.md))
for ten kinds, tells the apps of a user when one of their records changed
(`GET /ws`, and the same in socket.io's shape on `/socket_io/`), signs users
in by name, and keeps a set of `/simulate/*` hooks
that make a real server's bad days reproducible: failures, stalls, awkward
answers, another device's edits. The demo's Sync lab, its Tables page and
its scenarios drive those hooks; its end-to-end tests start this server
themselves.

Everything lives in memory: a restart empties it and signs everybody out,
and the apps sign in again at their next `401`.

**Not a server to deploy.** Anybody who reaches it signs in as anybody — a
user is a name, without a password — and `dart_frog dev` listens on every
interface: `dart_frog dev --hostname 127.0.0.1` keeps it on your machine.
The test hooks (`/reset`, `/simulate/*`) are answered by a server that runs
with asserts on — `dart_frog dev` and the tests — and not by a build, unless
`DEMO_HOOKS=on`; `DEMO_HOOKS=off` turns them off in development too. What it
does and does not do that a real backend must: [`docs/security.md`](../../docs/security.md).

## Run it

```sh
fvm flutter pub get                 # at the repository's root: the workspace
cd example/backend
fvm dart run build_runner build     # the models' generated code, once
dart_frog dev                       # http://localhost:8080
```

`dart_frog` is `dart pub global activate dart_frog_cli`; `dart_frog dev --port
8081` picks another port. `dart_frog dev` writes the server it runs into
`.dart_frog/server.dart`, which git tracks: a run leaves it regenerated.

Then the app, which signs in against `http://localhost:8080`:

```sh
cd example/docs_example
fvm flutter run -d chrome           # ?device=B in the URL: a second device
```

## Tests

```sh
cd example/backend
fvm dart test
```

They call the routes through `dart_frog_test`, with no server running:
sign-in, the `401` guard and every record scoped to its user (another user's rows are not
listed, fetched, edited, deleted or attached to); every kind's pull, paging
and tombstones, the version check and its `409`, the force and idempotency
headers, titles and records no client can store refused with a `400`; the
checklist's delete that tombstones its items, `POST /batch`; every hook —
armed, used up, listed by `/simulate/state`, disarmed and reset per user; the
change hub, `/ws` signed in and its frames; the socket.io feed over real
sockets (`test/routes/socket_io_test.dart`) — Engine.IO's handshake and its
errors, the heartbeat, the signed-in CONNECT and its refusals, `sync:wake`
to the user's apps alone — and the wake listener's own client,
`socket_io_client`, against it.

The docs app's end-to-end tests (`example/docs_example/test/e2e/`, tag `e2e`)
start this backend with `dart_frog dev` on a free port and run the lab
against it — its README says how.

## Users and sign-in

Users are names; there are no passwords. This is a showcase of what a backend
does *with* a signed-in user, not of how one proves who they are — and that
part is real: every record belongs to the user whose token wrote it, and
nobody else can tell it exists.

```http
POST /auth/login
{"user": "alice"}

200 OK
{"userId": "alice", "token": "3f9c…"}     // 64 hex characters, opaque
```

- The name is trimmed and lower-cased (`Alice` is `alice`) and must then be
  1–32 letters, digits, `-` or `_`, starting with a letter or a digit;
  anything else is a `400` that says so. Every login returns a new token: two
  devices of one user hold two.
- Every request to a kind, to `/batch` and to `/attachments` needs
  `Authorization: Bearer <token>`. Without one, or with a token the server
  does not know (signed out, or issued before a restart), the answer is `401
  {"error": "…"}` with `WWW-Authenticate: Bearer`. The check runs before any
  armed hook, so a refused request uses none of them up.
- `GET /auth/me` answers `{"userId": "alice"}` for a valid token.
  `POST /auth/logout` makes the token it is sent with **expire**: every later
  request with it is a `401`, as an expired token's would be. That is how the
  lab and the scenarios make a sign-in expire — there is no `/simulate`
  hook for it; `fail_writes` with `401` answers writes as if it had.
- A record carries `user_id`, set from the token on every write; a body that
  names another user is ignored. A pull returns the caller's records only.
  Another user's record answers `404` on `GET`, `PUT`, `DELETE` and its
  attachment — what an id nobody ever used answers.
- `/ws` is signed in too: `/ws?token=<token>` (a browser cannot put headers
  on a WebSocket) or the `Authorization` header. So is `/socket_io/`: the
  token in the CONNECT's auth payload, `{"token": "<token>"}` — or `/ws`'s
  two ways.
- `/health`, `/reset` and `/simulate/*` need no token, and `/reset` and the
  hooks act for a user all the same: the one whose token they carry, or else
  the one their body names, `{"user": "alice"}` (`?user=alice` for
  `GET /simulate/state`). A token that is not valid any more is a `401` there
  too; a body that names somebody other than the token's user is a `403`.
  A build answers `/reset` and `/simulate/*` with `404` unless `DEMO_HOOKS=on`
  (`lib/auth/demo_hooks.dart`).
- A request body over 16 MiB is refused: `413` when its `Content-Length` says
  so, and a body sent without one stops being read there
  (`lib/utils/body_limit.dart`).

## Routes

| Method | Path | What |
|---|---|---|
| `POST` | `/auth/login` | `{"user": "<name>"}` → `{"userId", "token"}` |
| `GET` | `/auth/me` | whom the token belongs to |
| `POST` | `/auth/logout` | the token expires |
| `GET` | `/health` | `{"status": "ok"}` — the client probes it before a sync run |
| `GET` | `/{kind}` | a page of the caller's records, by `(updated_at, id)` |
| `POST` | `/{kind}` | create, with a server-chosen id unless the body has one |
| `GET` | `/{kind}/{id}` | one record |
| `PUT` | `/{kind}/{id}` | upsert, with the version check — what the client sends |
| `DELETE` | `/{kind}/{id}` | soft delete: a tombstone (`deleted_at`) |
| `POST` | `/batch` | many writes of any kind, each answered on its own |
| `GET` | `/attachments/{id}` | the text behind a note's `attachment_url` |
| `POST` | `/reset` | clears the caller's data |
| `GET` | `/ws` | the live change feed (WebSocket) |
| `GET` | `/socket_io/` | the same feed in socket.io's shape (Engine.IO 4, the websocket transport) |
| | `/simulate/*` | the hooks, below |

### The kinds

`todos` and `notes` have models of their own; the other eight are generic:
the server keeps the JSON its client sent, under the fields every synced
record has, and checks only what a client could not store. Each kind shows
one thing in the demo ([`docs/cases.md`](../../docs/cases.md)):

| Kind | Fields the server checks | In the demo |
|---|---|---|
| `todos` | `title` (1–255), `priority` (1–5, clamped), `completed`, `description`, `due_date` | C1: a conflict asks you (`manual`) |
| `notes` | `title` (1–255), `body`, `pinned`, `attachment_url` | C2: merges itself (`autoPreserve`) |
| `tags` | `name` (1–255) | C3: `serverWins` |
| `preferences` | `theme`, a text when present | C4: `clientWins` |
| `progress` | `title` (1–255), `page` (a whole number, 0 or more) | C5: `lastWriteWins` |
| `counters` | `name` (1–255), `counts` (whole numbers, 0 or more) | C6: `merge` |
| `labels` | `name` (1–255) | W9: giving up on edits never sent |
| `checklists` | `title` (1–255) | R1: a pulled update keeps its items; R3: a delete tombstones them |
| `checklist_items` | `title`, `checklist_id`, `position` (1 or more); id `<checklist>:<position>` | R2: a key of two columns |
| `readings` | `sensor`, `value` (a number, -100 to 100) | T1–T3: sent in batches, `POST /batch` |

The first four generic kinds are the conflict-strategy cases' — one kind per
strategy; the last four are the Tables page's.

### Records

Field names are snake_case on the wire. Every `updated_at` and `deleted_at`
comes from the server's clock — UTC, ISO-8601 with `Z`, cut to milliseconds,
so a browser can echo a version back unchanged. `device_id` is the device
that wrote the version: the request's `X-Device-Id` (else a `device_id` in
its body), cut to 64 characters; a hook's change carries the device it was
told it is, else `SERVER`.

```jsonc
// todos
{"id": "…", "user_id": "alice", "device_id": "A", "title": "Buy milk",
 "description": null, "completed": false, "priority": 3, "due_date": null,
 "updated_at": "2026-09-19T20:59:44.086Z", "deleted_at": null}

// tags — a generic kind: its client's fields, and the server's
{"name": "home", "color": "sky", "id": "…", "user_id": "alice",
 "device_id": "B", "updated_at": "2026-09-19T20:59:44.071Z", "deleted_at": null}
```

A note's `attachment_url` is the address of a longer text that is **not**
part of the row — `GET /attachments/{id}`, plain text, the caller's own note's
or a `404`. A write that does not mention `attachment_url` keeps the one the
server holds.

### Pulling

| Parameter | Default | |
|---|---|---|
| `updatedSince` | — | only records with `updated_at` at or after it |
| `afterId` | — | the client's cursor beside `updatedSince`: the id of the last record it stored, whose `updated_at` is `updatedSince`; with it the page starts after that record — the records of that same millisecond with a greater id, then the later ones |
| `limit` | `500` | clamped to 1…1000 |
| `pageToken` | — | the `nextPageToken` of the page before |
| `includeDeleted` | `true` | tombstones are part of a page unless `false` |

```http
GET /notes?updatedSince=2026-09-19T00:00:00.000Z&afterId=note-7&limit=500

200 OK
X-Next-Page-Token: note-9
{"items": [ … ], "nextPageToken": "note-9"}
```

`nextPageToken` and `X-Next-Page-Token` are left out on the last page.

### Writing: versions, conflicts, headers

`PUT /{kind}/{id}` carries the version it was made on in its body,
`_baseUpdatedAt`; `DELETE` in its query, `?_baseUpdatedAt=` (what
`RestTransport` sends; `X-Base-Updated-At` is read too). Any other version
than the server's — newer or older — is a conflict, `409` with the server's
record:

```json
{"error": "conflict", "current": {"id": "note-1", "title": "Groceries", "updated_at": "2026-09-19T20:59:44.071Z", "deleted_at": null}}
```

A version that is not a time — `"not-a-date"`, a number, an empty text — is a
`400` (`{"error": "_baseUpdatedAt is not a time: …"}`), in a `PUT`, a `DELETE`
and a batch operation alike: it cannot be compared, and taken for no version
the write would skip its check. A write with no version at all is a creation,
and is applied over a live record of that id — the last creation wins.

| Header | |
|---|---|
| `X-Idempotency-Key` | the operation's id: a write the server has seen is answered again — with what it answered then, not the record as a later write left it — and not applied again; checked before anything else |
| `If-None-Match: *` | a creation (a `PUT` without `_baseUpdatedAt`): a live record under the id — another device created it — is a `409` with that record, not written over; a tombstone is not live |
| `X-Force-Update: true` | skips the version checks of a `PUT` — `clientWins`'s resolution |
| `X-Force-Delete: true` | skips the version check of a `DELETE` |
| `X-Base-Updated-At` | the version a `DELETE` was made on, when its query does not say (`?_baseUpdatedAt=`) |
| `X-Device-Id` | the device the request comes from, kept as the record's `device_id` |

A successful write answers with the saved record (a delete with `204`), so
the client can re-base the edits still queued for it. The id in the path is
percent-decoded: `checklist_items/c1%3A2` is the item `c1:2`.

The server, not the request, gives a write its version — the clock, but
always later than the version it replaces (two writes of a record in one
millisecond are two versions), never before the last version it gave the
kind, and never at or before a version a pull may already have served: a
record written after a pull never sorts behind the cursor of the client that
pulled. Writes between two pulls may share a version — a burst, the
operations of one `POST /batch`, a `/simulate/seed` — which the paging by
`(updated_at, id)` serves in full.

### `POST /batch`

```json
{"ops": [{"opId": "…", "kind": "readings", "id": "…", "type": "upsert", "payload": {"sensor": "t1", "value": 21.5}, "baseUpdatedAt": "…"},
         {"opId": "…", "kind": "readings", "id": "…", "type": "delete"}]}
```

What `RestTransport(enableBatch: true)` sends, for every kind — `todos`,
`notes` and the eight generic ones; an operation of another kind is answered
`404`. Every operation is answered on its own — `{"results": [{"opId": "…",
"statusCode": 200, "data": {…}}, …]}` — so one refused operation is refused
alone: `409` with `error.current`, `400` for a record the kind's checks
refuse, an armed `fail_writes` for the record it names. Each `opId` is its
operation's idempotency key. A checklist deleted here tombstones its items as
`DELETE /checklists/{id}` does.

### The live change feed: `GET /ws`

A WebSocket that says *that* something changed, never *what*: the app
answers with its ordinary pull. Without a token the server knows, it is
closed at once with `4401`. Two frames, JSON text, server to client:

```json
{"type": "hello",   "clients": 2}
{"type": "changed", "kind": "notes", "userId": "alice", "id": "note-1", "at": "2026-09-19T20:59:44.071Z", "device": "B"}
```

- `hello` arrives on connect; `clients` counts that user's connected apps,
  this one included.
- `changed` follows every write the server applies — pushes, deletes, the
  hooks' changes — and goes to that user's apps only. `device` is the device
  that wrote it (`X-Device-Id`, or the device a hook was told it is) and is
  left out when nobody said: an app skips the frames of its own writes by it.
  The writing app gets the frame too.
- A refused write, an armed failure and `POST /reset` send nothing.
- A ping every 30 seconds notices a tab that closed without saying so.

```sh
websocat "ws://localhost:8080/ws?token=<token>"
```

### The same feed in socket.io's shape: `/socket_io/`

For an app that listens through a socket.io client — the demo's readings do,
through the wake listener's `SocketIoWakeChannel` (case L6). The same changes
as `/ws`, to the same rooms, signed in with the same token; what differs is
the wire: a socket.io server's (Engine.IO v4, Socket.IO v5 — socket.io 3 and
4 servers speak it), small enough to read
(`lib/services/socket_io_feed.dart`):

- **The websocket transport only**, on the backend's own port: a client sets
  `transports: ['websocket']` and the path `/socket_io` — not socket.io's
  usual `/socket.io`, which cannot be a dart_frog route (a route's directory
  names its import, and a dot is no name). Long-polling, another Engine.IO
  version or a session to carry on is answered with Engine.IO's error, `400
  {"code", "message"}`, and no upgrade.
- **Signed in at the CONNECT**: the auth payload's `token`, else the
  upgrade's `?token=` or `Authorization: Bearer`. A token the server does not
  know — and an armed `POST /simulate/refuse_feed` — is refused with
  CONNECT_ERROR, `{"message": "Sign in first: …"}`: the client's
  `connect_error`, which the wake listener reads as a refused sign-in.
- **`sync:wake`**, the wake listener's event, after every write the server
  applies, to that user's apps only: `{"kind", "userId", "id", "at",
  "device"}` — the fields of `/ws`'s `changed`. The hub that sends `/ws`'s
  frames tells this feed of every change (`ChangeHub(alsoTell:)`), so a write
  is announced once and said on both. No `hello`: the count of apps online
  is `/ws`'s.
- **Engine.IO's heartbeat**: a ping (`2`) every 25 s, and an app that has not
  answered (`3`) within 20 s is closed; a transport that connects no
  namespace within 45 s is closed too. Only the namespace `/`.

```dart
final socket = io.io('http://localhost:8080', io.OptionBuilder()
    .setTransports(['websocket'])
    .setPath('/socket_io')
    .setAuth({'token': token})
    .build());
socket.on('sync:wake', (change) => print(change));
```

Or by hand: `websocat "ws://localhost:8080/socket_io/?EIO=4&transport=websocket"`,
then send `40{"token":"<token>"}` — and `3` whenever the server sends `2`.

### `POST /reset`

Clears the caller's records of every kind (tombstones included), the
attachments of their notes and everything they armed — nobody else's. The
caller is the token's user, or the one the body names, `{"user": "alice"}`;
one of the two is required. Tokens stay valid, and no `changed` frames go
out. Answers `{"status": "cleared", "user": "alice", "todos": 3, "notes": 1,
"cases": 4}` (`cases`: the records of the eight generic kinds).

## The hooks: `/simulate/*`

The hooks of the first table are armed for a number of requests and used up
by them, so one sync run can be made to meet exactly one. What is armed
belongs to the user who armed it: the token's, or else the body's `"user"`
(required without a token, and the token's user when both are there — else
`403`). Only that user's requests use it up; a count of 0 disarms it —
except `bare_conflict` and `empty_page`, which take 1 or more and go when
used up or reset; `GET /simulate/state` lists it; that user's `POST /reset`
clears it. A `kind` in a body is any of the ten; a key with `?` may be left
out.

Armed for later:

| Hook | Body | What it does |
|---|---|---|
| `GET /simulate/state` | `?user=alice` without a token | what the caller has armed, each hook under its name, in the shape of its body — the lab's ARMED stamps read it |
| `POST /simulate/fail_writes` | `{"status": 422, "requests"?: 5, "id"?: "…"}` | the next writes fail with that status (400–599) and are not applied; with `id` only that record's writes fail and use a slot — one stuck item while the rest syncs |
| `POST /simulate/fail_lists` | `{"after"?: 1, "requests"?: 1, "status"?: 503, "kind"?: "tags"}` | lets `after` pulls through, then fails the next ones: a pull cut off halfway; with `kind` only that kind's pulls count and fail |
| `POST /simulate/fail_attachments` | `{"requests"?: 2, "status"?: 503}` | the next downloads from `/attachments` fail; the notes keep syncing |
| `POST /simulate/delay` | `{"milliseconds": 6000, "requests"?: 1, "target"?: "api"}` | the next requests stall (0–60,000 ms): the sync API, `/batch` and the token's `/health` probes, or with `"attachments"` only the downloads |
| `POST /simulate/throttle` | `{"requests"?: 1, "retryAfter"?: 2, "kind"?: "readings"}` | the next writes — a `/batch` with an operation of `kind` included — answer `429` with `Retry-After` (0–60 s), not applied |
| `POST /simulate/bare_conflict` | `{"requests"?: 1}` | the next writes answer `409 {"error": "conflict"}` without `current`, as a proxy would |
| `POST /simulate/empty_page` | `{"pages"?: 1, "kind"?: "notes"}` | the next pulls answer an empty page that still names a next page |
| `POST /simulate/poison_row` | `{"lists"?: 1, "kind"?: "todos"}` | the next non-empty pages carry one record whose required fields are `null` |
| `POST /simulate/poison_conflict` | `{"id": "…", "requests"?: 1}` | the next `409`s about that record carry a `current` whose fields are `null` |
| `POST /simulate/refuse_feed` | `{"handshakes"?: 1}` | the next live feed handshakes are refused as an unknown token's are — `/ws` closed with `4401`, a socket.io CONNECT answered with `connect_error`; each uses up one — while the token stays good for everything else |

Another device, now — nothing is armed: the change is made at once, stamped
with the device the request names (`X-Device-Id`, or `"device"` in the body),
else `SERVER`, and wakes the user's apps. A record is found by its id; with a
token or a `"user"`, another user's is a `404`:

| Hook | Body | What it does |
|---|---|---|
| `POST /simulate/prioritize` | `{"id": "…", "priority": 1}` | changes a todo's priority (1–5) |
| `POST /simulate/reminder` | `{"id": "…", "text": "…"}` | a server job appends a reminder to a todo's description |
| `POST /simulate/complete` | `{"user"?: "alice"}` | a server job completes the overdue todos of one user: the caller, the one named, or else the first user that ever signed in (`alice` before anybody) |
| `POST /simulate/edit_note` | `{"id": "…", "title"?: "…", "body"?: "…"}` | edits a note; only the fields sent change |
| `POST /simulate/attach` | `{"id": "…", "text": "…"}` | attaches a document to a note: the text goes behind `GET /attachments/{id}`, and only the note's `attachment_url` syncs |
| `POST /simulate/edit` | `{"kind": "tags", "id": "…", "fields": {"name": "team"}}` | changes those fields of a record of a generic kind; the others stay |
| `POST /simulate/seed` | `{"kind": "tags", "count": 1200, "prefix"?: "seed", "fields"?: {…}}` | writes up to 2,000 records at once, ids `{prefix}-1`…: pages to pull, and a burst of frames |
| `POST /simulate/purge_tombstones` | `{"kind"?: "checklists"}` | forgets the caller's tombstones, of one kind or all — a device behind them never learns of those deletes — and answers `{"purged": {"checklists": 1}}` |

### From a terminal

`<token>` is what `POST /auth/login` answered; without it, name the user in
the body.

```sh
curl -X POST localhost:8080/auth/login -H 'Content-Type: application/json' -d '{"user":"alice"}'

# Another device changes a todo: edit it in the app too, and send — a conflict.
curl -X POST localhost:8080/simulate/prioritize -H 'Content-Type: application/json' \
  -d '{"id":"<todo-id>","priority":1,"user":"alice","device":"B"}'

# One poisoned todo: it ends up stuck, the others keep syncing.
curl -X POST localhost:8080/simulate/fail_writes -H 'Content-Type: application/json' \
  -d '{"status":422,"requests":100,"id":"<todo-id>","user":"alice"}'
curl "localhost:8080/simulate/state?user=alice"
curl -X POST localhost:8080/simulate/fail_writes -H 'Content-Type: application/json' \
  -d '{"status":422,"requests":0,"user":"alice"}'      # disarms it

curl -X POST localhost:8080/reset -H 'Authorization: Bearer <token>'
```
