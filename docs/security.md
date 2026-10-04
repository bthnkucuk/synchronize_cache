---
sidebar_position: 12
---
# Security

Who can do what to an app that syncs with `offline_first_sync_drift`, what the library guarantees
against each of them, and what it leaves to the app and to the server. The last section says what the
demo backend (`example/backend`) is, and what it is not.

## Table of Contents

- [Who Can Do What](#who-can-do-what)
- [What the Library Guarantees](#what-the-library-guarantees)
- [What the Library Does Not Do](#what-the-library-does-not-do)
- [What Your App Must Do](#what-your-app-must-do)
- [What Your Server Must Do](#what-your-server-must-do)
- [The Demo Backend Is a Demo](#the-demo-backend-is-a-demo)

---

## Who Can Do What

**The network.** The library sends every request to the URL you give it, as it is: it assumes TLS and
does not enforce it. Over `http://` and `ws://` anybody on the way reads the token and the rows, and can
answer in the server's place. Use `https://` and `wss://` everywhere but your own machine. Nothing else
stops a plain URL: dart:io's `HttpClient` — what `package:http` uses off the web — opens its own
sockets, and iOS's App Transport Security and Android's cleartext policy do not apply to it.

**The server you sync with.** It is trusted with the user's data: it decides which rows a user has,
and the client stores what it sends. It is not trusted with the client: whatever it answers — a broken
build, a proxy in between, a hostile host — the client must not loop, run out of memory or write a row
nobody asked about. [What the Library Guarantees](#what-the-library-guarantees) lists the answers it
survives.

**Another user of the same backend.** Only the server keeps users apart. A client cannot check what
the server sends it; a server that lets a user read, write or hear about another user's records leaks
them, whatever the client does. [What Your Server Must Do](#what-your-server-must-do) lists the places.

**The device.** The token, the database file and the logs live on it. Another app cannot read them on a
phone that is not rooted or jailbroken; somebody with the unlocked device, a backup, or a browser's
developer tools can.

**You, the integrator.** Some defaults are safe only together with something your app or your server
does: a token in a feed's URL, CORS that allows every origin, a log that keeps request bodies, the demo
backend run where others reach it. Each is named below.

---

## What the Library Guarantees

What the client does with answers no server should send:

| The answer | What the client does |
|---|---|
| A body larger than `maxResponseBytes` (32 MiB), or one that never ends | `RestTransport` stops reading, aborts the request and fails it with a `TransportException` that names the limit; it does not send it again |
| Silence — a connection that neither sends nor fails | `requestTimeout` (30 s) ends the attempt, which is retried like a network failure |
| JSON nested deeper than 256 levels | A pulled row is skipped and reported as unreadable (`skipInvalidPulledRows`); a write's answer is not written back; a conflict that reports such a record settles nothing |
| Pages that never end — empty pages with a next page, or pages that bring no row past the cursor | The pull follows them 32 times in a row at most, and never twice under the same token |
| `Retry-After` of a year | The automatic retry of the push waits a day at most. A sync the app starts is not held back |
| The answer to a write, a `409`, or a fetched record that is another record (another id) | It is not written: a `2xx` is acknowledged without its record, a `409` fails the operation as a protocol error and keeps it queued, and a resolution's answer and a fetched record are left out |
| A batch answer for an operation that was not sent | Ignored; an operation without an answer stays queued |
| A redirect of a write | Followed for a `307` or `308` to the same origin — scheme, host and port — only. A `301`, `302` or `303`, another origin or another scheme is not followed, and the credentials stay with the URL they were sent to |
| A redirect of a pull | Followed by the platform's HTTP client: dart:io drops `Authorization` when the origin changes, and so do current browsers. What the other origin answers is taken for the page. A `Location` that is not `http` or `https` is refused |
| A wake flood — a feed that names a kind thousands of times a second, or thousands of kinds | One run per kind at a time, at most 1000 wakes of a kind kept for its next run, and more than 256 kinds waiting at once become one catch-up |

What the client does with what it sends and stores:

- **An id is data, never part of a route.** `RestTransport` encodes an entity's id as exactly one path
  segment: `a/b`, `a?b`, `a#b`, `100%` and spaces reach the server as the id they are. An id that no
  encoding can make safe — empty, `.` or `..` — is refused before a request is sent. An id the device
  cannot read back the same — with a NUL, a byte order mark at the start or half an emoji — is refused
  earlier, by the `SyncWriter`, when nothing is written yet: read back from the outbox, it would address
  another record (see [Text a Device Can Read Back](database-tables.md#text-a-device-can-read-back)).
- **Values never reach SQL as text.** Every value the engine, the search engine and the converters
  write or look up is a bound variable; table and column names come from your drift schema, a search
  kind matches `[A-Za-z0-9_]+`, and a user id in a search table's name is hex. What a reader types into
  a search is a quoted FTS5 string — `NEAR(`, `-`, `^`, `:`, `*`, `"` are searched for, not interpreted,
  and a NUL, at which FTS5 would stop reading the string, is dropped — and `%` and `_` are escaped for
  `LIKE`.
- **Errors name what happened, not what was sent.** `TransportException.toString()` gives the message and
  the status; the body is in `responseBody`, for code that asks for it. A parse error's message quotes
  the line of the body it stopped at. The engine's events carry rows only with `eventsCarryRows: true`.
- **A token in a feed's URL stays out of the feed's reasons.** On dart:io a handshake that is not upgraded
  fails with the URL it was sent to; `WebSocketWakeChannel` cuts the values of `WebSocketAuth.query` out
  of the reason its status, its log and `onError` carry.
- **The conformance kit's reports hold no token.** The `Authorization` header and a feed's `?token=` are
  left out of the evidence, the Markdown report, the JSON report and every `curl` line.

---

## What the Library Does Not Do

- **It does not decide whose rows are whose.** The engine stores the rows the server sends for the
  signed-in user; it does not read `user_id`, and it cannot tell a row that the server should not have
  sent. A database is one user's: `SyncEngine(owner:)` refuses a database another user's engine
  claimed (`DatabaseOwnerException`).
- **It does not keep the token.** `token:` is a function the transport asks before every request, and
  `refreshToken:` the one it asks after a `401`. Where the token lives is the app's choice.
- **It does not encrypt the database.** The tables, the outbox — every queued edit with its payload —
  and the search index are an ordinary SQLite file, or IndexedDB / OPFS in a browser.
- **It does not pin certificates.** It uses the `http.Client` you pass (`client:`), or a default one
  that trusts the platform's certificates.
- **It does not limit what it pulls.** A server that sends a million rows, a page at a time, is pulled.

---

## What Your App Must Do

### The token at rest

Keep a refresh token in the platform's keystore — `flutter_secure_storage` keeps it in the iOS
Keychain, and on Android encrypted with a key the Android Keystore holds — and the access token in
memory, where `token:` reads it. Do not keep
either in `SharedPreferences`, a file or the synced database: those are readable from a backup and from
a rooted device.

A browser has no store that a script on the page cannot read. Keep sessions short there, or let the
server keep the session in an `HttpOnly` cookie and protect its writes against cross-site requests —
with cookies, CORS that allows every origin is not acceptable (see [CORS](#cors)).

The demo keeps its token in memory only (`UserCredentials` in `example/docs_example`) and signs in again
by name at every start — which only a demo backend allows.

### The database at rest

For data that must not be readable from a stolen device or a backup, encrypt the database. With
`package:sqlite3` 3.x — what drift uses — the native library can be SQLite3MultipleCiphers or SQLCipher
instead of SQLite, chosen in `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: sqlite3mc # or sqlcipher
```

Then set the key before anything else runs on the connection — a random key made once, kept in the
keystore, and read before the database is opened:

```dart
final key = await readOrCreateDatabaseKey(); // hex, from flutter_secure_storage
final executor = NativeDatabase.createInBackground(
  file,
  setup: (db) => db.execute("PRAGMA key = '$key'"),
);
```

In a browser, `package:sqlite3` publishes `sqlite3mc.wasm` for encrypted databases. Give every user a
database of their own, and delete it at sign-out when the device is shared.

### TLS and pinning

Use `https://` and `wss://`. To pin certificates, pass a client of your own: an `IOClient` over an
`HttpClient` whose `SecurityContext` trusts only your certificate, as `RestTransport(client:)`; for a
plain WebSocket feed, `WebSocketWakeChannel(connector:)` opens the socket with
`IOWebSocketChannel.connect(…, customClient:)`.

### Logs

The library writes nothing to a log by itself; what your logger writes is up to it:

- Leave the `Authorization` header and every request and response body out of an HTTP log; an
  interceptor that logs requests sees the token.
- `TransportException.responseBody` and the events of `eventsCarryRows: true` hold the user's records.
  Keep them out of crash reports.
- Do not put a credential into the transport's `base` URL: its query goes on every request, and into
  every network error's message.

### Live feed tokens

A browser can sign in a WebSocket with its URL only (`WebSocketAuth.query`), and a URL is written into
the access logs of the server and of every proxy on the way. Do not put the token every request carries
there: let the server hand out a ticket that is good for one connection and a minute, and put that in
the query. Off the web, sign in with `WebSocketAuth.headers` alone. A socket.io feed
(`SocketIoWakeChannel`) sends its `authProvider`'s payload in the connection's first message, not in
its URL.

The demo signs its feeds in with the session's token (`feedToken` in its `SyncService`), in the query on
every platform — fine for a demo backend on your machine, and not a pattern to copy.

### CORS

A browser app needs the server to allow its origin, the headers the transport sends and the ones it
reads ([Backend & Transport](backend-transport.md#server-recommendations)). `Access-Control-Allow-Origin:
*` lets any site call the API — with its own users' tokens, since a bearer token is not sent by the
browser on its own. List your app's origins in production anyway; and never answer `*`, or echo the
`Origin`, for an API that signs in with cookies.

---

## What Your Server Must Do

- **Scope every request to the token's user** — the pull, a read, a write, a delete, every operation of
  `POST /batch`, an attachment, and both feeds: a pull never returns another user's row, and a feed sends
  a user only the changes of their own records (a room per user).
- **Key records by `(user_id, id)`.** Ids are made on the device. A table keyed by the id alone lets one
  user take an id another will use — an id made from a name or a date is easy to guess — and that user's
  writes are refused for good; and an answer that differs for an id somebody else holds tells that it
  exists. Keyed by both, another user's id is simply not there.
- **Treat `X-Force-Update` as "skip the version check", never as "skip the authorization".** A forced
  write is a write of the caller's own record like any other.
- **Scope idempotency keys to the user** (`{userId}:{key}`), and keep them for as long as a client may
  retry; a bounded number per user, so that one user's writes cannot make the server forget another's.
- **Bound what a request can make the server do:** the size of a body, the depth of its JSON, the length
  of each field, the operations of one `POST /batch`, the requests per user and per address — a sign-in
  above all.
- **Let tokens expire, and let them be revoked.** The client renews an expired one after a `401`
  (`refreshToken`) and after a feed refuses it (`onRefused`).

---

## The Demo Backend Is a Demo

`example/backend` is the reference for the sync contract, and a showcase. It is not a server to deploy:

- **Anybody signs in as anybody.** `POST /auth/login {"user": "alice"}` returns a token for alice: there
  are no passwords. Whoever reaches the server reads and writes every user's records.
- **It listens on every interface.** `dart_frog dev` binds `*:8080`: anybody on the same network
  reaches it. `dart_frog dev --hostname 127.0.0.1` keeps it on your machine.
- **Its test hooks act for whoever a request names.** `/reset` and `/simulate/*` wipe, edit, read and
  slow down a user's records without a token (`{"user": "alice"}`), and a hook pointed at a record finds
  it by its id alone. They are answered by a server that runs with asserts on — `dart_frog dev` and the
  tests — and not by a build (`dart_frog build`, a compiled executable), unless the environment says
  `DEMO_HOOKS=on`; `DEMO_HOOKS=off` turns them off in development as well.
- **It keeps everything in memory**, tokens included: they do not expire, and a restart signs everybody
  out. Nothing limits how many users or records it keeps, nor how many requests it answers.
- **It keys records by the id alone** — the place where it is not the reference. Another user's record
  answers `404` on every route, as an id nobody holds does on a read; but a write under a free id is
  stored where one under a taken id answers `404`, which says that the id is taken, and lets a user take
  an id before the one who will use it.

What it does that a real backend copies: the token check on every data route (the sync kinds,
`/batch`, `/attachments`, `/auth/me`), every record stamped with the caller as its `user_id` whatever
the body says, `404` for another user's record, one room per user on both feeds, a refused feed closed
with `4401`, idempotency keys scoped to the user and bounded per user, request bodies cut at 16 MiB
(`413`), and 256-bit random tokens.
