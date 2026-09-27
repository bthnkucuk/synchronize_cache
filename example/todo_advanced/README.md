# TODO Advanced

A hands-on laboratory for `offline_first_sync_drift`: two synced kinds, two
devices against one backend, a per-item "where is this saved?" badge, a panel
that answers "when will it sync?", and a screen of edge cases you can trigger
by hand and watch.

## Overview

Offline-first sync is invisible until it goes wrong, and by then it is too
late to explain it. This example makes it visible:

- **Every item says where it is.** A chip on each card reads `Synced`, `Only
  on this device`, `Changes not sent yet`, `Delete not sent yet`, `Waiting to
  retry`, `Stuck` or `Conflict — needs your decision`. Tap it for the queued
  operations, the attempts, the base version and one sentence about when it
  will be sent.
- **Two devices, one backend.** Open the app twice with `?device=A` and
  `?device=B`: two local databases, one server. Watch a change cross.
- **Users.** Sign in as alice, bob or carol — any name works, there are no
  passwords — and every user gets a database of their own on every device.
  Switch in the app bar: the other user's todos, notes and search results
  are gone, and their unsent changes wait for them.
- **Nothing happens by magic.** The sync panel shows the countdown to the next
  automatic sync, whether writes go out immediately, and four buttons that do
  it by hand.
- **Failures are explained in words.** "No connection to the server", "Your
  sign-in has expired", "The server refused this item (HTTP 422)" — and
  whether that counted against the item's retry budget.
- **Two kinds settle conflicts differently.** Todos ask you; notes merge
  themselves. Same engine, per-kind strategy.

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                      Flutter Web App                         │
├─────────────────────────────────────────────────────────────┤
│  UI Layer          │  Screens + ConflictDialog + DiffViewer │
│  Conflict Handler  │  Manual resolution with user choice    │
│  Repository        │  TodoRepository (CRUD + Outbox)        │
│  Database          │  Drift + SyncDatabaseMixin             │
│  Sync Engine       │  SyncEngine (manual strategy)          │
│  Transport         │  RestTransport (HTTP + conflict aware) │
└─────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌─────────────────────────────────────────────────────────────┐
│                      Dart Frog Backend                       │
├─────────────────────────────────────────────────────────────┤
│  Routes            │  /todos, /notes (CRUD + conflicts)     │
│  Change feed       │  /ws (tells apps when to pull)         │
│  Simulation        │  /simulate/* (outages, other devices)  │
│  Storage           │  In-memory with timestamps             │
└─────────────────────────────────────────────────────────────┘
```

Both kinds share one implementation. The sync contract — paging by
`(updated_at, id)`, the `_baseUpdatedAt` version check, idempotency keys and
soft delete — lives in `lib/api/sync_api.dart` and `lib/repositories/
sync_repository.dart`; `/todos` and `/notes` only declare their record type,
their validation and their name. A second kind that quietly disagreed about
paging or conflicts would not demonstrate anything.

## Features

- **Two synced kinds**: `todos` and `notes`, one engine, one outbox
- **Per-item sync state**: a chip on every card, derived from the outbox
- **Sync panel**: pending and stuck counts, last run, automatic sync with a
  live countdown, "send right after every change", and Send now / Get changes
  / Sync now / Full resync / Retry stuck / Discard stuck
- **Live updates**: a WebSocket wake channel so another device's change
  arrives in about a second — and a switch to turn it off and see the
  difference
- **Devices**: `?device=B` opens a second, independent local database
- **Users**: a sign-in screen, the user in the app bar with a switch to the
  others, sign-out, and "Forget this user on this device"; one database per
  device and user, so a switch never mixes two users' data
- **Conflict Detection**: server returns 409 when the base version does not
  match
- **Manual resolution for todos**: local / server / field-by-field merge, and
  for a delete that met someone else's edit, "Delete anyway" vs "Keep their
  version"
- **Automatic resolution for notes**: field-preserving merge, with the sync
  log naming which field came from where
- **Global search**: FTS5 over every kind, results while you type, grouped
  per kind with the number of matches of each, highlighted, and insensitive
  to the letters the tokenizer cannot fold (`isik` finds `ışık`, `igdir`
  finds `Iğdır`)
- **Search lab**: 1,000 / 10,000 / 100,000 generated rows, from the search
  screen itself, with insert and indexing rates, stuck documents, a rebuild
  that keeps answering searches, and a note whose text has to be downloaded
- **Sync lab**: nine experiments you arm and drive yourself
- **Automated scenarios**: 21 sync checks, 7 search checks and 5 user
  checks that run against the real engine and the real backend and report
  pass or fail
- **Sync Log**: history of sync operations, and every error with its whole
  text — a pulled row this device cannot store is named by its id

## Project Structure

```
todo_advanced/
├── frontend/
│   ├── lib/
│   │   ├── main.dart                   # the device, and who signed in last
│   │   ├── app/                        # ?device=B, the app and the scope
│   │   │                               #   that hands a session to screens
│   │   ├── auth/                       # sign-in, the token, renewing it
│   │   ├── session/                    # one user's database and engines,
│   │   │                               #   and the switch between users
│   │   ├── database/                   # schemaVersion 5, two synced kinds,
│   │   │                               #   three lab kinds, search tables;
│   │   │                               #   the device's own settings
│   │   ├── models/                     # Todo, Note
│   │   ├── repositories/               # todos, notes, settings
│   │   ├── search/
│   │   │   ├── app_search.dart         # the one SearchEngine, and what it
│   │   │   │                           #   indexes
│   │   │   ├── attachment_text.dart    # the content callback of `notes`
│   │   │   ├── search_lab_data.dart    # the seeded generator
│   │   │   └── search_lab_runner.dart  # one owner of a generator run
│   │   ├── scenarios/                  # the 21 sync, 8 search and 5 user
│   │   │                               #   checks
│   │   ├── services/
│   │   │   ├── sync_service.dart       # owns the engine and the panel state
│   │   │   ├── item_sync_state.dart    # the chip on every card
│   │   │   ├── auto_sync.dart          # the countdown, as pure functions
│   │   │   ├── live_updates.dart       # the /ws client
│   │   │   ├── live_feed_socket.dart   # its socket, per platform
│   │   │   ├── sync_failure.dart       # failures, in words
│   │   │   ├── network_switch.dart     # the device's airplane mode
│   │   │   ├── conflict_handler.dart   # manual resolution (todos)
│   │   │   └── notes_conflict_policy.dart  # automatic resolution (notes)
│   │   └── ui/
│   │       ├── screens/                # home, todos, notes, search, lab
│   │       └── widgets/                # chip, sheet, panel, dialog
│   └── test/
│
└── backend/
    ├── routes/
    │   ├── auth/               # login, me, logout
    │   ├── todos/              # CRUD with conflict detection
    │   ├── notes/              # Same contract, second kind
    │   ├── ws.dart             # Live change feed
    │   ├── reset.dart          # Clears the caller's data
    │   └── simulate/           # Outages and "another device" triggers
    │       ├── bare_conflict.dart
    │       ├── complete.dart
    │       ├── delay.dart
    │       ├── edit_note.dart
    │       ├── empty_page.dart
    │       ├── fail_writes.dart
    │       ├── prioritize.dart
    │       └── reminder.dart
    ├── lib/
    │   ├── auth/               # users, tokens, the 401 guard
    │   ├── api/                # SyncApi: the REST contract, once
    │   ├── models/             # SyncRecord, Todo, Note
    │   ├── repositories/       # SyncRepository + one class per kind
    │   ├── services/           # ChangeHub, SimulationService
    │   └── utils/              # serverNow()
    └── test/
```

## Running the Application

### Prerequisites

- Flutter SDK 3.35+
- Dart SDK 3.8+

### Backend

```bash
cd backend

# Install dependencies
dart pub get

# Run the server
dart_frog dev
```

The server starts at `http://localhost:8080`. Data is in memory, so a restart
empties it; `POST /reset` empties one user's — the one whose token it
carries, or the one it names: `{"user": "alice"}`.

### Frontend

```bash
cd frontend

# Install dependencies
flutter pub get

# Generate code (modular drift output — see build.yaml for why)
dart run build_runner build --delete-conflicting-outputs

# Run on Chrome
flutter run -d chrome
```

### Two devices, one backend

This is the part worth doing first. Build once and serve the output:

```bash
cd frontend
flutter build web --pwa-strategy=none
python3 -m http.server 8091 --directory build/web
```

Then open **two tabs**:

- <http://localhost:8091/?device=A>
- <http://localhost:8091/?device=B>

Each tab is a *device*: sign in on both, and `?device=B` opens alice's
database `todo_advanced_b_alice`, which shares nothing with device A's
`todo_advanced_a_alice` except the backend. Natively the same switch is
`--dart-define=DEVICE=B`. (Databases from before users — `todo_advanced` and
`todo_advanced_b` — are left where they are and no longer opened.)

What to try (signed in as the same user on both):

1. Create a todo on A. Its chip says **Only on this device**.
2. Press **Send now** on A (or wait for the automatic sync). The chip becomes
   **Synced**, and within a second the todo appears on B — the backend's
   `/ws` feed woke it.
3. Turn **Live updates** off on B (sync panel → the badge in the app bar).
   Change the todo on A again: B does not move until its next automatic sync,
   or until you press **Get changes**. That difference is the whole point of
   the wake channel.
4. Delete the todo on A. After B's next pull it is gone there too — the pull
   brought a tombstone, not an empty answer.

The same flow is checked automatically by scenario **D1** on the *Sync lab →
Automated sync scenarios* screen.

### Users on one device

The first start asks who is using the device; alice, bob and carol are one
tap away and any other name works. The last user is signed in again at the
next start. The person chip in the app bar says who is signed in and offers
the others, **Sign out** and **Forget … on this device**.

Every user has a database of their own on every device,
`todo_advanced_<device>_<user>`, and a switch closes one and opens the other:
the old user's sync and search engines are stopped and disposed, their
database is closed, and the new user's database, repositories and engines
are built again with the new user's token. Why a database per user rather
than one shared database is in the "Users" chapter of
[`docs/sync-engine.md`](../../docs/sync-engine.md); in short, the sync
engine's cursors and outbox belong to a database, not to a user.

What to try:

1. Sign in as alice, add a todo and a note, and sync. Switch to bob: none of
   it is listed, and searching for it finds nothing — also after bob pulls.
2. As bob, switch the connection off in the Sync lab and edit something.
   Switch it back on, then to alice: alice's sync sends nothing of bob's.
   Switch back to bob and press **Send now**: now it goes, as bob's. (The
   switch is the device's, not the user's: it stays as it is when somebody
   else signs in.)
3. Switching back to alice is instant: her rows and her search results are
   there before any pull. The switch signs bob out on the server — his
   token is revoked, as by **Sign out** — and her in.
4. **Forget alice on this device** deletes her database here. Her synced
   data comes back at her next sign-in; what was never sent does not — the
   dialog says how much that is.

The *Sync lab → Automated user scenarios* screen checks exactly these (U1 to
U5), with users of its own on a device of its own, so your data is never
touched.

### What each item's chip means

| Chip | Meaning |
|------|---------|
| `Synced` | This device and the server hold the same version. |
| `Only on this device` | Created here, never sent. No other device can see it. |
| `Changes not sent yet` | Edited here; the server still has the older version. |
| `Delete not sent yet` | Deleted here; the server still has it. |
| `Waiting to retry` | The last attempt failed for a reason that is not this item's fault (no connection, expired sign-in, server down). **Attempts are not counted**, so it can never become stuck this way. |
| `Stuck` | The server rejected it until the retry budget (5) ran out. Offers **Retry** and **Discard change** — which throws the change away and puts the item back the way the server has it. |
| `Conflict — needs your decision` | Changed here and on another device; the dialog is waiting. |

Tap any chip for "What happens next?": the queued operations with their type,
when they were queued, attempts *x* of 5, the base version they were made
against, the changed fields, the last error, and one sentence about when the
change will actually be sent.

### Sync lab

*Sync lab* is the fourth tab. Each card says what to do, what you should see,
and — the part that matters in sync — what must **not** happen.

| # | Experiment | Expected outcome |
|---|------------|------------------|
| 1 | **No connection** (client-side switch) | Items chip `Only on this device` / `Changes not sent yet`, then `Waiting to retry`; pending grows, reason "No connection to the server". Attempts stay 0, nothing is lost, and the next Send now delivers everything. The switch is the device's airplane mode: the live feed drops ("reconnecting…"), and no sign-in or attachment download gets out either — only the lab's buttons do, being the other device. |
| 2 | **Sign-in expired (401)** | `Waiting to retry`, reason "Your sign-in has expired". Never becomes stuck. |
| 3 | **Server down (503)** | `Waiting to retry`, reason "The server is having trouble (HTTP 503)". Never becomes stuck. |
| 4 | **The server rejects one item (422)** | After 5 attempts only the poisoned todo is `Stuck`; everything else keeps syncing. Retry and Discard change work from its chip. |
| 5 | **Edited on another device** | A todo opens the conflict dialog; a note merges itself and the sync log names which field came from where. |
| 6 | **Deleted on another device** | The item disappears here after the next pull. |
| 7 | **Two quick edits before a sync** | Both accepted, no conflict with yourself. |
| 8 | **Slow server** | The UI stays usable; the request is bounded by the transport timeout. |
| 9 | **Delete here what another device just edited** | Todos ask: "Delete anyway" or "Keep their version". Notes decide by themselves — the edit wins and the note comes back. |

The *Automated sync scenarios* button on the same screen opens the other kind
of check: 21 scenarios that run by themselves against a scratch database and
the real backend, and report pass or fail with the evidence. Each run is a
user of its own — `scenario-` and six random characters, with its own
sign-in and token — never the signed-in user: what a scenario writes to the
server would otherwise reach that user's devices with the next pull (they
once took a user's list from 4 todos to 38). The hooks a run arms are that
user's too, and when it is over its records go with a `POST /reset` as that
user. Use the lab to *watch* the behaviour, the scenarios to *prove* it.
*Automated user scenarios* next to it are the five checks of users sharing a
device.

The Search lab has the same button for the eight search scenarios, S1 to S8:
a row pulled with an older timestamp is still indexed, one row the app cannot
read does not stop the others, an attachment arrives after two failed
downloads, a changed child row re-indexes its parent, a delete made on
another device removes the hit, a thousand generated rows return exactly the
promised number of marker hits, searching keeps answering while the index is
rebuilt, and the channels come from the data, with a typed `#tag` narrowing
a search the way a picked chip does.

### Search

The *Search* tab queries every kind at once through FTS5 indexes in the same
SQLite file. Results update while you type, the parts that matched are in
bold, and a chip narrows the search to one kind — which is a search of that
kind's own index, not a filter over everything, because each kind has its
own table.

The index is derived, and nothing in the app maintains it. SQLite triggers
put every write into the engine's queue, whoever made it: a row that arrives
through a pull from another device becomes searchable without a restart, a
deleted row drops out, and a row written by raw SQL is picked up too. The app
never calls "reindex" — `lib/services/sync_service.dart` used to do so after
every sync and no longer does.

What the app has to say about searching is in
`lib/search/app_search.dart`, and it is short:

```dart
final appSearchConfig = SearchConfig(
  foldings: const {SearchFolding.turkish},          // dotless ı
  queryVariants: (term) => [removeDiacritics(term)],
  isTransient: isTransientAttachmentFailure,
);

SearchEngine<AppDatabase>(
  db: db,
  config: appSearchConfig,
  tables: [
    db.todos,                                        // columns say it all
    SearchableTable.of(db.notes, content: …),        // the attachment text
    SearchableTable.of(db.articles, content: …, dependsOn: […]),
    db.quotes,
    db.messages,
  ],
);
```

Accents are folded by the index itself (`sehir` finds `şehir`) and the stored
text keeps its glyphs, so a hit still reads the way it was written. Dotless
`ı` is not an accent — Unicode does not call it a variant of anything — so
`SearchFolding.turkish` adds it, and `queryVariants` hands the long tail to
the `diacritic` package. All of that is applied to the query, never to what
is stored.

Messages have channels, declared as `SearchText.scope`, and the chips next to
the sort buttons are the channels the index holds messages in —
`watchScopesOf('messages')`: nothing in the app keeps a list of them, so a
channel an older row was written in shows up too. Pick several and a message
in any of them is a hit (`SearchQuery.scopes`). A channel can be typed as
well: `#destek sunucu` becomes the chip *#destek* and the word `sunucu` as
soon as a space follows the tag (`parseScopeTags`), while a `#word` that is no
channel is searched for as it is. The chips are there while messages can
answer; under a kind without channels there are none, and a tag is text.

A query whose words are all shorter than three characters is not run at all,
and the result line asks for three: the index is built from three-letter
sequences, and the app does not turn on the `LIKE` fallback, which would read
other columns and quietly answer a different question.

### Search lab

The buttons above the results add **1,000 / 10,000 / 100,000** generated
rows — about one article in nine (with one or two sections of its own), the
rest short quotes and messages — and wipe them again. Every 250th item
contains the word `zanzibar`, so the number of hits is known in advance.

The rows are written in batches inside transactions, with the frame handed
back between them: the app stays usable, the progress moves, and **Stop**
ends a run after the batch it is writing. A hundred thousand takes minutes in
a browser, where SQLite is a WebAssembly build next to the UI.

A switch decides whether the engine indexes while the rows go in or waits
until they are all there (`withoutIndexing`). Both are real ways to do a bulk
import and they feel different — with indexing on the search box keeps up as
the rows arrive; with it off the whole lot is indexed once at the end, which
is faster and finds nothing until it is done.

The *Search lab* screen (the flask next to the search box) adds the rest:

- **add one item by hand** and see how long it takes to become searchable —
  measured from the insert to the first hit, `SearchConfig.debounce`
  included, with nothing asking the engine to index;
- **stuck documents**, with Retry and Give up. Two ways to get one: an
  attachment the server answers `403` to, or any failure repeated past
  `SearchConfig.maxTryCount`;
- **rebuild, optimize and verify**. A rebuild builds the new documents
  beside the live ones and swaps them, so searching keeps answering while it
  runs — fill the index with ten thousand items, start a rebuild and type;
- **a note with a document behind it**: `POST /simulate/attach` stores a text
  on the server and points the note's `attachment_url` at it. Only the
  address syncs; the engine downloads the text itself. Arm a failure or a
  delay and watch the note stay searchable by its title the whole time, with
  a `503` costing it none of its retry budget.

## API Endpoints

`{kind}` is `todos` or `notes`. Both behave identically — see
`docs/backend-transport.md` for the full contract.

### Users and sign-in

Users are names; there are no passwords. This is a showcase of what a
backend does *with* a signed-in user, not of how one proves who they are —
and that part is real: every record belongs to the user whose token wrote
it, and nobody else can tell it exists.

```http
POST /auth/login
{"user": "alice"}

200 OK
{"userId": "alice", "token": "3f9c…"}   // 64 hex characters, opaque
```

- The name is trimmed and lower-cased (`Alice` is `alice`) and must then be
  1–32 letters, digits, `-` or `_`; anything else is a `400` saying so. Every
  login returns a new token — two devices of one user hold two.
- Every `/todos`, `/notes` and `/attachments` request needs
  `Authorization: Bearer <token>`. Without one, or with a token the server
  does not know (signed out, or issued before a restart — tokens live in
  memory like everything else), the answer is
  `401 {"error": "…"}` with `WWW-Authenticate: Bearer`. The check runs before
  any armed `/simulate/*` switch, so a refused request consumes none of
  them.
- `GET /auth/me` answers `{"userId": "alice"}` for a valid token, `401`
  otherwise. `POST /auth/logout` invalidates the token it is sent with — which
  is also how the scenarios make a token expire on purpose.
- A record carries `user_id`, set from the token on every write: a body that
  names another user is ignored. A pull returns the caller's records only,
  paged by `(updated_at, id)` over their own rows. A record of another user
  answers `404` on `GET`, `PUT`, `DELETE`, a `POST` with its id, and its
  attachment — exactly what an id nobody ever used answers.
- The `/ws` feed is not signed in: every app hears every write, and the frame
  names the user it belongs to so an app can skip the ones that are not its
  signed-in user's.
- `/health`, `/ws`, `/reset` and `/simulate/*` need no token, and `/reset`
  and `/simulate/*` act for a user all the same: the one whose token they
  carry, or else the one their body names, `{"user": "alice"}` — which is
  how the `curl` examples below drive them. A token that is not valid any
  more is `401` there too; a body that names somebody other than the token's
  user is `403`.
- The hooks that act on one record find it by id (ids are UUIDs, unique
  across users); with a token or a `"user"`, a record of anybody else is
  `404`, as it is for the sync API. `/simulate/complete` acts on one user's
  todos: the caller, or the first user that ever signed in (`alice` before
  anybody has).
- `/reset` clears the caller's records, their attachments and whatever they
  armed, nobody else's; the tokens stay valid. Everybody's data goes with a
  restart.

### CRUD Endpoints

| Method | Endpoint | Description |
|--------|----------|-------------|
| POST | `/auth/login` | `{"user": "<name>"}` → `{"userId", "token"}` |
| GET | `/auth/me` | Who the token belongs to |
| POST | `/auth/logout` | Invalidates the token it is sent with |
| GET | `/health` | Health check (the client probes it before a sync run) |
| GET | `/{kind}` | Pull a page, ordered by `(updated_at, id)` |
| GET | `/{kind}/:id` | Get a single record |
| POST | `/{kind}` | Create with a server-chosen id |
| PUT | `/{kind}/:id` | Upsert with the version check — what the client uses |
| DELETE | `/{kind}/:id` | Soft delete (sets `deleted_at`) |
| GET | `/attachments/:id` | The text behind a note's `attachment_url` — `200 text/plain; charset=utf-8`, or `404` when nothing was attached or the note is another user's |
| POST | `/reset` | Clear the caller's todos, notes, attachments and armed simulations (development only) → `{"status": "cleared", "user", "todos", "notes"}` |
| GET | `/ws` | Live change feed (WebSocket) |

### Records

Field names are snake_case on the wire. Every `updated_at` / `deleted_at` the
server generates comes from `serverNow()` — UTC, ISO-8601 with `Z`, truncated
to **milliseconds** so browsers can echo a version back unchanged.

```jsonc
// todos
{ "id": "…", "user_id": "alice", "title": "Buy milk", "description": null,
  "completed": false, "priority": 3, "due_date": null,
  "updated_at": "2026-09-19T20:59:44.086Z", "deleted_at": null }

// notes
{ "id": "…", "user_id": "alice", "title": "Groceries", "body": "Milk, bread",
  "pinned": true, "attachment_url": null,
  "updated_at": "2026-09-19T20:59:44.071Z", "deleted_at": null }
```

A note's `attachment_url` is the address of a longer text that is **not** part
of the row — `GET /attachments/{id}`, plain text. `POST /simulate/attach` puts
one there; a write that does not mention `attachment_url` keeps the one the
server holds, so editing a title cannot orphan the document.

`title` is required and must be 1–255 characters, counted as a Dart string
and SQLite count them (an emoji is two or more). That is what the app's local
tables store (`withLength(max: 255)`), and a pulled row they refuse is
skipped on every device for good — so the server takes no title a client
cannot store: a missing one is answered with
`400 {"error": "title is required and must be 1-255 characters"}`, a longer
one with `400 {"error": "title must be at most 255 characters, and this one
has 300"}`. The app's forms stop at 255 in the first place, with a counter,
and `/simulate/edit_note` refuses a longer title as well.

### Pull parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `updatedSince` | — | Only records with `updated_at` **after** this |
| `limit` | `500` | Clamped to 1…1000 |
| `pageToken` | — | The `nextPageToken` of the previous page |
| `includeDeleted` | `true` | Tombstones are returned unless this is `false` |

```http
GET /notes?updatedSince=2026-09-19T00:00:00.000Z&limit=500&includeDeleted=true

200 OK
X-Next-Page-Token: note-1
{"items": [ … ], "nextPageToken": "note-1"}
```

`nextPageToken` (and the `X-Next-Page-Token` header) are absent on the last
page.

### Conflict and idempotency headers

| Header | Purpose |
|--------|---------|
| `X-Idempotency-Key` | Duplicate request prevention (the client sends the `opId`) |
| `X-Force-Update: true` | Skip the version check on `PUT` (after resolution) |
| `X-Force-Delete: true` | Skip the version check on `DELETE` |
| `X-Base-Updated-At` | Expected server version for a `DELETE` |

On `PUT` the expected version travels **in the body** as `_baseUpdatedAt`,
which is what `RestTransport` sends:

```http
PUT /notes/note-1
X-Idempotency-Key: 0a1b…

{"title": "Groceries", "body": "Milk", "pinned": true,
 "_baseUpdatedAt": "2026-09-19T20:59:44.071Z"}
```

A successful write always answers with the saved record, so the client can
re-base the edits still queued for it.

### Conflict Response (409)

```json
{
  "error": "conflict",
  "current": {
    "id": "note-1",
    "title": "Groceries",
    "body": "Milk",
    "pinned": true,
    "updated_at": "2026-09-19T20:59:44.071Z",
    "deleted_at": null
  }
}
```

### Live change feed (`GET /ws`)

A WebSocket that says *that* something changed, never *what*. The app answers
with its normal pull, so the data still travels over the one code path that
knows about paging, tombstones and conflicts. Nothing breaks without it — the
app just waits for its timer instead.

Two frame types, both JSON text, both server → client (the client never sends
anything):

```json
{"type": "hello",   "clients": 2}
{"type": "changed", "kind": "notes", "userId": "alice", "id": "note-1", "at": "2026-09-19T20:59:44.071Z"}
```

- `hello` arrives once on connect. `clients` counts the connection that just
  opened, so the first tab sees `1` and the second sees `2`.
- `changed` is broadcast after **every** write the server applies — client
  pushes, deletes and the `/simulate/*` endpoints — because the hub is wired
  to the repositories, not to the routes. Writes that changed nothing (a
  rejected conflict, a simulated failure) produce no frame.
- The device that made the write gets the frame too: the server cannot tell
  which device wrote it. Debounce on the client and pull; pulling your own
  change is harmless.
- `userId` is the user the changed record belongs to. The socket is not
  signed in, so every app hears every user's writes; the app ignores the
  frames of other users — their changes would not be in its pull anyway.
- `POST /reset` deliberately stays silent — a frame per cleared record would
  be a storm. Connected apps notice at their next pull.

The app follows the feed with the library's own wake listener,
`sync_socket_wake_listener`, the way any app of the library would
(`lib/services/live_updates.dart`): a `WebSocketWakeChannel` reads the frames
and a `SocketWakeListener` decides what they cause. One connection carries
both what the sync panel shows — the `hello` count, the `Woken by server` log
lines — and the wakes.

- The frames of a burst are collected for 300 ms, then each kind is pulled
  once ("Live update" in the sync log). A frame that arrives while its kind is
  being pulled causes one more pull after it; a sync you started yourself is
  waited for, not interrupted, and the frame is not dropped.
- Every (re)connect is followed by a pull of everything: the feed does not
  send again what an app missed while it was not connected.
- A lost connection is retried after about a second, then about twice as
  long each time, up to 30 s; the sync panel says "reconnecting…" meanwhile.
- The socket is closed while the app is not on screen — a hidden tab, a
  minimised window — and opened, with that catch-up, when it is shown again.
  A window that is only out of focus stays connected.

```bash
# Watch the feed from a terminal
websocat ws://localhost:8080/ws
```

### Simulation Endpoints

All of them are armed for a number of requests and then consumed, so you can
set one up and watch exactly one sync run hit it. They only affect `/todos`
and `/notes` (plus `/health` for `delay`); `/ws` is never delayed.
`GET /attachments/{id}` is a scope of its own: only `fail_attachments` and a
`delay` armed with `"target": "attachments"` reach a download, and a download
consumes nothing that was armed for the sync API.

**Everything armed belongs to the user who armed it** — the one whose token
the request carries, or else the one its body names (`"user"`, required
then). Only that user's requests use it up, a `requests: 0` disarms that
user's and nobody else's, `GET /simulate/state` shows it, and their
`POST /reset` clears it. Two people trying the lab on one demo backend — or a
person and the automated scenarios, each run of which is a user of its own —
never consume or clear each other's experiments. `/health` has no user of its
own: a probe that carries a token (the app's does, before every sync run)
takes that user's delay, and one without a token is never delayed.

| Method | Endpoint | Body | Description |
|--------|----------|------|-------------|
| GET | `/simulate/state` | — (`?user=alice` without a token) | What the caller has armed and not used up: `{"user": "alice", "armed": {"fail_writes": {"status": 422, "requests": 97, "id": "…"}}}` — each hook under its name, in the shape of the body that armed it. The Sync lab's ARMED badges read it |
| POST | `/simulate/reminder` | `{"id": "…", "text": "…", "user"?: "…"}` | Another device appended a reminder to a todo |
| POST | `/simulate/complete` | `{"user"?: "…"}` | A cron job auto-completed one user's overdue todos (default: the caller, or the first user that signed in, or `alice`) |
| POST | `/simulate/prioritize` | `{"id": "…", "priority": 1, "user"?: "…"}` | Another device changed a todo's priority |
| POST | `/simulate/edit_note` | `{"id": "…", "title"?: "…", "body"?: "…", "user"?: "…"}` | Another device edited a note; only the fields you send change |
| POST | `/simulate/attach` | `{"id": "…", "text": "…", "user"?: "…"}` | Another device attached a document to a note: the text goes behind `GET /attachments/{id}`, the note's `attachment_url` points at it and its `updated_at` is bumped |
| POST | `/simulate/fail_attachments` | `{"requests": 2, "status": 503, "user": "…"}` | The next attachment downloads fail with that status while the notes keep syncing; `requests: 0` disarms it |
| POST | `/simulate/delay` | `{"milliseconds": 6000, "requests": 1, "target"?: "attachments", "user": "…"}` | A stalled connection. Without `target` (or with `"api"`) the sync API and `/health` stall; with `"attachments"` only the downloads do — and one never uses up the other's slots. `requests: 0` disarms it |
| POST | `/simulate/fail_writes` | `{"status": 422, "requests": 5, "id"?: "…", "user": "…"}` | Writes fail with that status. With `id`, only that record fails — and only it uses up a slot. `requests: 0` disarms it |
| POST | `/simulate/bare_conflict` | `{"requests": 1, "user": "…"}` | A `409` **without** `current`, as a proxy would send |
| POST | `/simulate/empty_page` | `{"pages": 1, "kind"?: "notes", "user": "…"}` | An empty page that still names a next page |
| POST | `/simulate/poison_row` | `{"lists": 3, "kind"?: "todos", "user": "…"}` | The next non-empty list responses carry one record the client cannot read (required fields `null`); `lists: 0` disarms it |
| POST | `/simulate/poison_conflict` | `{"id": "…", "requests": 5, "user": "…"}` | The next `409`s about that record carry a `current` the client cannot read (fields `null`); `requests: 0` disarms it |
| POST | `/simulate/fail_lists` | `{"after": 1, "requests": 1, "status"?: 503, "user": "…"}` | Lets `after` list requests through, then fails the next ones: a download cut off in the middle; `requests: 0` disarms it |

A `"user"` in the table is required without a token and must be left out —
or be the token's user — with one. On the hooks that name a record it is
optional: with it (or a token), a record of anybody else is `404`, like in
the sync API; without either the id alone decides, since ids are unique
across users.

The `id` of `fail_writes` matches the `{id}` of `/{kind}/{id}`, which is what
the sync client uses for every upsert and delete. A body-only `POST /{kind}`
carries no id in its path and is therefore never blocked by a scoped failure.

## Demo Scenarios

Everything below is a button in the app now (*Sync lab*), but the `curl`
equivalents are useful when you want to drive the backend from a terminal
while watching the app. `<you>` is the user signed in in the app: a hook
that arms something for later is armed for one user, and names them.

### 1. Trigger and resolve a conflict (todos ask you)

1. Create a todo and press **Send now**. Its chip turns `Synced`.
2. Another device changes it:
   ```bash
   curl -X POST http://localhost:8080/simulate/prioritize \
     -H "Content-Type: application/json" \
     -d '{"id":"<todo-id>","priority":1}'
   ```
3. Edit the same todo here and press **Send now**.
4. The conflict dialog shows both versions. Choose **Use Local**, **Use
   Server**, or **Merge** to pick field by field.

### 2. The same thing with a note (notes decide themselves)

```bash
curl -X POST http://localhost:8080/simulate/edit_note \
  -H "Content-Type: application/json" \
  -d '{"id":"<note-id>","body":"Written by another device"}'
```

Change the note's *title* here, then **Send now**. No dialog: the two
versions are merged field by field, and the sync log says which field came
from which device.

### 3. Delete here what another device edited

```bash
curl -X POST http://localhost:8080/simulate/prioritize \
  -H "Content-Type: application/json" \
  -d '{"id":"<todo-id>","priority":1}'
```

Delete the todo here, then **Send now**. For a todo you are asked: **Delete
anyway** or **Keep their version**. A note answers by itself — the edit wins
and the note comes back, because that is the only automatic answer that
destroys nothing.

### 4. One poisoned item

```bash
curl -X POST http://localhost:8080/simulate/fail_writes \
  -H "Content-Type: application/json" \
  -d '{"status":422,"requests":100,"id":"<todo-id>","user":"<you>"}'
```

Edit that todo and press **Send now** five times, editing another todo in
between. Only the poisoned one ends up `Stuck`; the other keeps syncing. Its
chip then offers **Retry** and **Discard change**. What is left of the
failure, and that it is yours alone:

```bash
curl "http://localhost:8080/simulate/state?user=<you>"
curl -X POST http://localhost:8080/simulate/fail_writes \
  -H "Content-Type: application/json" \
  -d '{"status":422,"requests":0,"user":"<you>"}'    # disarms it
```

### 5. Watch the wake channel

```bash
websocat ws://localhost:8080/ws
```

Every write you make in either app instance prints a `changed` frame here.
That frame is what makes the other tab update within a second.

### 6. View the sync log

The clock icon in the app bar. It records sync runs, pushes, conflicts, which
fields a merge took from where, and every time the server woke this device.

## Conflict Resolution Flow

```
┌──────────────┐     ┌──────────────┐     ┌──────────────┐
│ Local Change │     │   Server     │     │   Conflict   │
│   (Push)     │────▶│   (409)      │────▶│   Detected   │
└──────────────┘     └──────────────┘     └──────────────┘
                                                 │
                                                 ▼
                                          ┌──────────────┐
                                          │   Dialog     │
                                          │   Shows      │
                                          └──────────────┘
                                                 │
                     ┌───────────────────────────┼───────────────────────────┐
                     ▼                           ▼                           ▼
              ┌──────────────┐           ┌──────────────┐           ┌──────────────┐
              │ Use Local    │           │ Use Server   │           │    Merge     │
              │ AcceptClient │           │ AcceptServer │           │ AcceptMerged │
              └──────────────┘           └──────────────┘           └──────────────┘
                     │                           │                           │
                     ▼                           ▼                           ▼
              ┌──────────────┐           ┌──────────────┐           ┌──────────────┐
              │ Force Push   │           │ Accept Pull  │           │ Force Push   │
              │ X-Force-*    │           │ (No action)  │           │ Merged Data  │
              └──────────────┘           └──────────────┘           └──────────────┘
```

## Running Tests

### Backend Tests

```bash
cd backend
dart test
```

Tests include:
- Sign-in, the `401` guard, and every record scoped to its user: another
  user's rows are not listed, fetched, edited, deleted or attached to, and
  pull pages stay within the caller's rows
- CRUD operations for both kinds
- Conflict detection (409 responses)
- Force update/delete headers and idempotency keys
- Paging and tombstones
- Titles no client can store refused with a `400`
- Simulation endpoints, each user's own: armed, consumed, listed
  (`/simulate/state`), disarmed and reset per user
- The change hub and what it broadcasts

### Frontend Tests

```bash
cd frontend
flutter test
```

Tests include:
- The session and the switch between users: one database per device and
  user, the old session closed before the new one opens, a queued change
  sent only with its own user's token, the token renewed after a `401`, the
  previous user's token revoked at a switch, the sign-in screen and the user
  menu
- The lab's "no connection": the sync, the live feed, the sign-ins and the
  attachment downloads all stay on the device
- The user scenarios U1–U5, and every sync scenario that needs no
  platform storage, against a real `dart_frog` backend — each as a user of
  its own, with the signed-in user's data untouched
- Model serialization
- Repository operations for both kinds, including what each write queues,
  and two windows editing one item with rows that are no longer current
- The per-item sync state, every state, without a widget
- The automatic-sync countdown
- Settings persistence
- The live-update client, against a fake channel
- The search wiring: what reaches the index and what takes it back out, the
  attachment download and its retry budget, the stuck list, folding, the
  scope and recency queries, and that a query shorter than three letters
  is not run
- The generator: same seed, same rows, and exactly the promised number of
  marker hits
- The schema, checked against drift's dump of it (`SchemaVerifier`): a new
  database is exactly what `drift_schemas/` says, table by table and index
  by index
- Conflict handler resolution
- Widget tests for the list, the chip, the panel, the conflict dialog and
  its merge editor, the edit forms and their title limit, and the Sync lab's
  ARMED badges
- The sync log: a pulled row this device cannot store is named in it
- End-to-end tests that start a real `dart_frog` backend on a free port

Anything that keeps a live drift subscription must be started explicitly
(`SyncService.start()`), never in a constructor: `pumpAndSettle` runs in a
fake-async zone that never completes real database I/O, so a service that
subscribes while being built deadlocks every widget test that touches it.

## Key Implementation Details

### Conflict Handler

```dart
class ConflictHandler extends ChangeNotifier {
  Future<ConflictResolution> resolve(Conflict conflict) async {
    // Convert to domain objects
    final info = ConflictInfo(
      conflict: conflict,
      localTodo: Todo.fromJson(conflict.localData),
      serverTodo: Todo.fromJson(conflict.serverData),
    );

    // Queue for UI display
    _pendingConflicts.add(info);
    notifyListeners();

    // Wait for user decision
    return await _completer.future;
  }

  void resolveWithLocal() {
    _complete(const AcceptClient());
  }

  void resolveWithServer() {
    _complete(const AcceptServer());
  }

  void resolveWithMerged(Todo merged) {
    _complete(AcceptMerged(merged.toJson()));
  }
}
```

### Sync Configuration

One engine, two kinds, two conflict policies:

```dart
_engine = SyncEngine<AppDatabase>(
  db: db,
  transport: _transport,
  tables: [todoSync, noteSync],
  config: SyncConfig(
    // Todos ask the user.
    conflictStrategy: ConflictStrategy.manual,
    conflictResolver: conflictHandler.resolve,
    pushOnEnqueue: _pushOnChange,
  ),
  tableConflictConfigs: {
    // Notes settle themselves.
    'notes': TableConflictConfig(
      strategy: ConflictStrategy.manual,
      resolver: resolveNoteConflict,
    ),
  },
);
```

Notes look like they should use `ConflictStrategy.autoPreserve` — and their
resolver does exactly what `autoPreserve` does, through
`ConflictUtils.preservingMerge`. They do not, because `autoPreserve` always
answers with `AcceptMerged`, and the engine drops `AcceptMerged` for anything
that is not an upsert. A queued **delete** that meets a server-side edit would
never resolve: the operation would sit in the outbox, be retried by every
sync, and never count as stuck (conflicts do not touch the retry budget).
Running the same merge through the manual hook lets a delete be answered with
something the engine acts on. See `lib/services/notes_conflict_policy.dart`.

`SyncConfig` is fixed for the life of an engine, so the "Send right after
every change" switch rebuilds the engine. `SyncService` forwards events
through its own broadcast stream for that reason — a rebuild closes the
engine's stream underneath anybody listening to it.

### An edit is what you changed, not the row you saw

A form sends everything it shows. `TodoRepository.update` (and
`NoteRepository.update`) keeps the fields that differ from the row the form
was opened with, lays them over the row as it is *now* — read again inside
the write — and queues exactly those as the operation's `changedFields`.

Two windows of the app on one device share one database, and each form
holds the row as it was when it opened. Written back whole, the second
window's save undid the first window's edit, and the engine pushed the undo
as this device's own change: after a push it re-bases the operations still
queued for the row, on the assumption that they were built on top of it.
Now both edits stay. Two edits of the **same** field are last-write-wins:
the later save is what stays, with no conflict dialog — both came from this
device. A change another device made that a pull brought in while the form
was open is kept the same way; one that has not arrived yet is still a
conflict at the next push.

The nullable fields take a `Value`, as in drift: `Value(null)` clears the
description or the due date, and leaving it out keeps it — a plain `null`
could not say which, so toggling a todo used to mark its description as
changed, and the merge editor could not pick an empty value.

### Conflict Detection (Server)

Written once in `lib/repositories/sync_repository.dart`, for every kind:

```dart
// PUT /{kind}/:id — the client sent `_baseUpdatedAt` in the body.
if (!forceUpdate && baseUpdatedAt != null) {
  // Equality, not `isAfter`: any other version means the client edited
  // something the server no longer holds, even an older one.
  if (current.updatedAt != baseUpdatedAt) {
    return OperationConflict(current);
  }
}
```

The equality check is why `serverNow()` truncates to milliseconds — a version
the client cannot echo back unchanged would make every web edit a conflict.

## Diff Viewer

The diff viewer highlights conflicting fields:

```
┌─────────────────────────────────────────┐
│            Sync Conflict                │
├─────────────────────────────────────────┤
│  Field      │  Local    │  Server      │
├─────────────────────────────────────────┤
│  title      │  Buy...   │  Buy...      │
│  completed  │  false    │  true   ⚠️   │
│  priority   │  3        │  1      ⚠️   │
└─────────────────────────────────────────┘
```

## Troubleshooting

### Conflict dialog not appearing

- Ensure `ConflictStrategy.manual` is configured
- Check that `conflictResolver` callback is set
- Verify server returns 409 with `current` data

### Force headers not working

- Headers are case-insensitive: `x-force-update` or `X-Force-Update`
- Value must be exactly `true` (string)

### Simulation endpoints returning 404

- Ensure the todo exists and is synced to server
- Check the todo ID is correct

### An armed simulation does nothing

- It is armed for one user — the token's, or the `"user"` named — and only
  that user's requests use it up. `GET /simulate/state?user=<you>` shows
  what is left of it.
- A `/health` probe without a token belongs to nobody and is never delayed.

### The two tabs show the same data

Check the URL: both are probably on the same `?device=`. Device A and device
B are only different because they open different local databases.

### A change does not arrive on the other device

- Is **Live updates** on in the sync panel? With it off, the other device only
  sees the change at its next automatic sync or when you press **Get changes**
  — which is the point of experiment 3 in the two-device walkthrough.
- Is the backend running? The panel says "reconnecting…" when `/ws` is gone.

### Search finds nothing

- A query whose words are all shorter than three characters is not run: the
  result line asks for three. The trigram index has no shorter tokens, and
  the app leaves the `LIKE` fallback off (see *Search*).
- The line above the results says how many documents are indexed, how many
  are queued and how many are stuck. If it says 0 indexed, the engine did not
  start — it is started with every sign-in, for the user who signed in.
- Search only finds the signed-in user's rows: every user has a database of
  their own.
- If it says something is stuck, the *Search lab* lists what and why.

### The app does not start after an upgrade

The schema is at version 5 and has no migration history: nothing of this
example is published, so the steps and dumps of the versions before it are
gone. A database from before — the user-less `todo_advanced` and
`todo_advanced_b` of earlier builds — is not opened any more; every user has a
database of their own, `todo_advanced_<device>_<user>`, created fresh at the
first sign-in. One that is still opened — the scratch database the automated
scenarios reuse, say — is built again from nothing, in today's shape; its rows
are gone.

`frontend/drift_schemas/` holds drift's dump of the current version, and
`test/database/migration_test.dart` checks that a database the app creates is
exactly that. The first real migration starts from there: bump
`schemaVersion`, write its step (`stepByStep`, once there are two versions),
regenerate in `frontend/`, and add a `v5 → v6` test on `verifier.startAt(5)`:

```bash
dart run drift_dev schema dump lib/database/database.dart drift_schemas/
dart run drift_dev schema steps drift_schemas/ lib/database/database.steps.dart
dart run drift_dev schema generate --data-classes --companions \
    drift_schemas/ test/generated_migrations/
```

## Related

- [todo_simple](../todo_simple/) - Simplified flow without conflicts
- [offline_first_sync_drift documentation](../../../packages/offline_first_sync_drift/)
- [Backend transport guide](../../../docs/backend-transport.md)
