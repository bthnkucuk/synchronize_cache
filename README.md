# Offline-first Cache Sync

[![CI](https://github.com/cherrypick-agency/synchronize_cache/actions/workflows/ci.yml/badge.svg)](https://github.com/cherrypick-agency/synchronize_cache/actions/workflows/ci.yml)
![coverage](https://img.shields.io/badge/coverage-78.4%25-yellow)

**[Documentation](https://cherrypick-agency.github.io/synchronize_cache/)**

Dart/Flutter library for offline-first data handling. Local cache on Drift + server sync.

**Principle:** read locally → write locally + to outbox → `sync()` pushes and pulls data.

Built on [Drift](https://drift.simonbinder.eu/) (best Flutter ORM) + Outbox pattern (used by Shopify, Uber, Stripe).

## Packages

| Package | What it is |
|---|---|
| [`offline_first_sync_drift`](packages/offline_first_sync_drift/README.md) | The sync engine: local writes and their outbox in one transaction, push, pull, conflicts |
| [`offline_first_sync_drift_rest`](packages/offline_first_sync_drift_rest/README.md) | The REST transport |
| [`sync_socket_wake_listener`](packages/sync_socket_wake_listener/README.md) | Wakes the engine when the server says a kind changed (socket.io or a plain WebSocket), when the app comes back on screen and when the network returns |
| [`search_engine`](packages/search_engine/README.md) | Full-text search over your own tables (drift + FTS5), kept up to date by SQLite triggers |
| [`offline_first_sync_conformance`](packages/offline_first_sync_conformance/README.md) | Checks any backend against the sync contract from a URL and a token — the HTTP contract, then the real client — and reports what to fix first; the demo backend is its reference |
| [`drift_helpers`](packages/drift_helpers/README.md) | drift `TypeConverter`s for JSON kept in TEXT columns; part of the workspace, not published |

## Table of contents

- [Offline-first Cache Sync](#offline-first-cache-sync)
  - [Table of contents](#table-of-contents)
  - [Why this library?](#why-this-library)
    - [Where we are stronger](#where-we-are-stronger)
    - [Where others are stronger](#where-others-are-stronger)
    - [When to choose what](#when-to-choose-what)
  - [Quick start](#quick-start)
    - [1. Installation](#1-installation)
    - [2. Database setup](#2-database-setup)
    - [3. SyncEngine setup](#3-syncengine-setup)
    - [4. Data model](#4-data-model)
  - [Working with data](#working-with-data)
    - [Reading](#reading)
    - [Local changes + outbox](#local-changes--outbox)
    - [Synchronization](#synchronization)
  - [Conflict resolution](#conflict-resolution)
    - [Strategies](#strategies)
    - [autoPreserve](#autopreserve)
    - [Manual resolution](#manual-resolution)
    - [Custom merge](#custom-merge)
    - [Per-table strategy](#per-table-strategy)
  - [Events and stats](#events-and-stats)
  - [Full-text search](#full-text-search)
  - [Server requirements](#server-requirements)
  - [Security](#security)
  - [Migration guide](#migration-guide)
  - [CI/CD](#cicd)
  - [Detailed comparison](#detailed-comparison)

---

## Why this library?

The Flutter ecosystem has several offline-first solutions. Each has real strengths — here is an honest breakdown of where this library fits and where alternatives may serve you better.

### Where we are stronger

**Hybrid conflict resolution: client merges, server validates.** The library ships six ready-to-use strategies (`autoPreserve`, `serverWins`, `clientWins`, `lastWriteWins`, `merge`, `manual`) that run on the client. The actual flow is hybrid:

```
1. Client → PUT /todos/123  {data, _baseUpdatedAt: "..."}
2. Server checks _baseUpdatedAt → 409 + current server data
3. Client merges (autoPreserve / chosen strategy)
4. Client → PUT /todos/123  {merged, _baseUpdatedAt: <the 409's version>}
   (X-Force-Update: true only under clientWins)
5. Server validates and accepts — or rejects if business rules are violated
```

The server retains the final say — it can reject the resolution's write if needed, or answer `409` again when the record moved meanwhile (e.g., no seats left, budget exceeded). But you don't need to write merge logic on the backend — just detect the conflict (`409`) and validate the result.

> **Client-side vs server-side — when to use what:**
> For most CRUD apps (notes, tasks, CRM, health tracking) client-side resolution is simpler and faster to ship. For financial transactions, bookings, or multi-platform products with 5+ clients — server-side resolution (PowerSync's approach) is more reliable, because only the server knows the full state.

PowerSync documents 7 conflict resolution *patterns*, but they are **design guidelines for your backend code** — the PowerSync SDK itself does not resolve conflicts. Brick has **no** conflict handling at all. Firebase is LWW only.

**`changedFields` + `autoPreserve` merge.** When the server returns 409:
```
Local change:  {mood: 5, notes: "My notes"}   (changedFields: {mood, notes})
Server state:  {mood: 3, energy: 7, notes: "Old"}
─────────────────────────────────────────────
autoPreserve:  {mood: 5, energy: 7, notes: "My notes"}
               ↑ local   ↑ server   ↑ local (was in changedFields)
```

Only the fields you actually changed overwrite the server. Fields modified by other users are preserved. PowerSync's field-level LWW resolves per-field, but doesn't track *which* fields the client intended to change — it compares timestamps per field.

**Per-table conflict strategies.** Different data needs different handling:
```dart
tableConflictConfigs: {
  'user_settings': TableConflictConfig(strategy: ConflictStrategy.clientWins),
  'shared_docs':   TableConflictConfig(strategy: ConflictStrategy.manual),
  'analytics':     TableConflictConfig(strategy: ConflictStrategy.serverWins),
}
```

No other Flutter library offers this.

**Works with any backend via TransportAdapter.** REST, GraphQL, gRPC, WebSocket, legacy SOAP — implement `TransportAdapter` and you are done. PowerSync requires Postgres, MongoDB, MySQL, or SQL Server as your *source database*. Firebase is Firebase-only. Brick supports REST/GraphQL/Supabase.

**Drift-native.** Built on Drift from the ground up — type-safe queries, reactive streams, code generation. PowerSync has Drift integration in alpha. Brick uses its own DSL over sqflite.

**Free forever, MIT license.** No SaaS, no usage limits, no deactivation after seven days of inactivity (PowerSync free tier does this). No vendor lock-in at all.

### Where others are stronger

We believe in honest comparison. Here is where alternatives genuinely win:

| Alternative | What they do better |
|-------------|---------------------|
| **PowerSync** | Real-time streaming sync: the server sends the data itself (here a wake over a socket starts the normal pull — `sync_socket_wake_listener`). Managed cloud dashboard with monitoring. Larger community (230 GitHub stars, funded company). Production-proven at Fortune 500 scale. Multi-platform SDKs beyond Flutter (React Native, Kotlin, Swift, .NET). |
| **Firebase** | Fully managed infrastructure — auth, analytics, push notifications, hosting, all integrated. Massive community and ecosystem. Real-time snapshot listeners. Zero backend to build. |
| **Brick** | Simpler mental model if you only need basic offline cache. No conflict concepts to learn. Just works as a transparent cache layer. |
| **sql_crdt** | True CRDT with mathematical convergence guarantees (HLC). Can work without a central server. Eventual consistency is provable, not dependent on server behavior. |

### When to choose what

| You need | Use |
|----------|-----|
| Smart conflict resolution without writing backend logic | **This library** |
| CRUD app with one Flutter client, any backend | **This library** |
| Zero cost, full control, MIT license | **This library** |
| Financial/booking system where only the server knows the full state | **PowerSync** (server-side resolution) |
| Managed real-time sync with dashboard and monitoring | **PowerSync** |
| Multi-platform product (Flutter + React Native + Web) | **PowerSync** (SDKs for all platforms) |
| Full managed backend (auth, storage, analytics) | **Firebase** |
| Simple offline cache, no conflict handling needed | **Brick** |
| P2P sync or mathematical CRDT guarantees | **sql_crdt** |

See [Detailed comparison](#detailed-comparison) at the end for a full feature matrix.

---

## Quick start

Minimal checklist: install packages, prepare a Drift database with `include` for sync tables, then register your tables in `SyncEngine`.

### 1. Installation

```yaml
dependencies:
  offline_first_sync_drift: ^0.3.0
  offline_first_sync_drift_rest: ^0.2.2
  drift: ^2.35.0
  json_annotation: ^4.8.0

dev_dependencies:
  drift_dev: ^2.35.0
  build_runner: ^2.16.1
  json_serializable: ^6.7.0
```

**build.yaml** (modular generation is required for cross-package sharing):

```yaml
targets:
  $default:
    builders:
      drift_dev:
        enabled: false
      drift_dev:analyzer:
        enabled: true
        options: &options
          store_date_time_values_as_text: true
      drift_dev:modular:
        enabled: true
        options: *options
```

> **`store_date_time_values_as_text: true` is required, not optional.** By
> default drift stores `DateTime` as unix **seconds**, which truncates the
> server's `updated_at`. Your app then sends that truncated value back as the
> base version of every edit, it never equals the server's version, and each
> edit is rejected as a conflict.

Switching an app whose database already exists needs a migration that
rewrites the stored seconds as text — drift's own recipe, run once when the
schema version goes up (the fraction the seconds lost does not come back:
run a `fullResync()` afterwards, so the rows carry the server's versions):

```dart
@override
MigrationStrategy get migration => MigrationStrategy(
  onCreate: (m) => m.createAll(),
  onUpgrade: (m, from, to) async {
    if (from < 2) {
      // Version 2 switched store_date_time_values_as_text on.
      for (final table in allTables) {
        final dateTimeColumns = table.$columns
            .where((c) => c.type == DriftSqlType.dateTime)
            .toList();
        if (dateTimeColumns.isEmpty) continue;
        await m.alterTable(
          TableMigration(
            table,
            columnTransformer: {
              for (final column in dateTimeColumns)
                column: DateTimeExpressions.fromUnixEpoch(
                  column.dartCast<int>(),
                ),
            },
          ),
        );
      }
    }
  },
);
```

### 2. Database setup

1. Describe your domain tables and add `SyncColumns` to automatically get `updatedAt/deletedAt/deletedAtLocal`.
2. Include the sync tables via `include` — this adds `sync_outbox`, `sync_outbox_meta` and `sync_cursors` (a database that exists already creates all three in its migration; see [`docs/migration.md`](docs/migration.md)).
3. Mix in `SyncDatabaseMixin`, which provides `enqueue()`, `takeOutbox()`, `setCursor()`, and other utilities. The engine and the writers take only a database with it (`SyncEngine<DB extends SyncDatabaseMixin>`): one without it does not compile.

```dart
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import 'database.drift.dart';
import 'models/daily_feeling.dart'; // see "Data model" section

@DriftDatabase(
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
  tables: [DailyFeelings],
)
class AppDatabase extends $AppDatabase with SyncDatabaseMixin {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 1;
}
```

### 3. SyncEngine setup

SyncEngine connects the local DB and the transport. In `tables` list each entity: `kind` is the server name, `table` is the Drift table reference, `fromJson`/`toJson` convert between the local model and the API.

```dart
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';

final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await getToken()}',
);

final dailyFeelingSync = db.dailyFeelings.syncTable(
  kind: 'daily_feeling',
  fromJson: DailyFeeling.fromJson,
  toJson: (e) => e.toJson(),
  toInsertable: (e) => e.toInsertable(),
  getId: (e) => e.id,
  getUpdatedAt: (e) => e.updatedAt,
);

final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: [dailyFeelingSync],
  owner: userId, // optional: the user this database is synced for
);
```

A database holds one user's queue and cursors, with no user column: give every
user a database of their own (named after the user), and close it at sign-out.
With `owner`, the engine claims the database for that user the first time it
syncs, and an engine for anybody else is refused with a
`DatabaseOwnerException` before it sends anything.
`await db.claimSyncOwner(userId)` right after opening the database refuses
before a screen shows it. See [Users](docs/sync-engine.md#users).

### 4. Data model

To participate in sync a table must:

- have a string id: a single-column primary key (`id` by convention) or, on a table keyed on several columns such as `{userId, id}`, a column named `id`. The id is made on the device (a UUID): the writer refuses an empty one (`StateError`) before it writes anything — a server-assigned id cannot be synced;
- store `updatedAt` in UTC (the server updates this field);
- optionally have `deletedAt` for soft-delete and `deletedAtLocal` for local marks;
- contain any of your business fields.

Add `SyncColumns` to get all required system fields automatically — you only describe domain columns. The table automatically implements `SynchronizableTable`, so you can type-safely distinguish it from regular Drift tables:

```dart
import 'package:drift/drift.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

part 'daily_feeling.g.dart';

/// Data model (row class).
@JsonSerializable(fieldRename: FieldRename.snake)
class DailyFeeling {
  DailyFeeling({
    required this.id,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
    required this.date,
    this.mood,
    this.energy,
    this.notes,
  });

  final String id;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final DateTime? deletedAtLocal;
  final DateTime date;
  final int? mood;
  final int? energy;
  final String? notes;

  factory DailyFeeling.fromJson(Map<String, dynamic> json) =>
      _$DailyFeelingFromJson(json);

  Map<String, dynamic> toJson() => _$DailyFeelingToJson(this);

  // toInsertable() is generated automatically thanks to generateInsertable: true
}

/// Drift table with all sync fields.
@UseRowClass(DailyFeeling, generateInsertable: true)
class DailyFeelings extends Table with SyncColumns {
  TextColumn get id => text()();
  IntColumn get mood => integer().nullable()();
  IntColumn get energy => integer().nullable()();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get date => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}
```

---

## Working with data

Use Drift as usual, and for changes follow the pattern “update locally → put the operation into outbox”.

### Reading

Queries behave the same as standard Drift: data is already in the local DB, queries are instant and offline-friendly.

```dart
final all = await db.select(db.dailyFeelings).get();

final today = await (db.select(db.dailyFeelings)
  ..where((t) => t.date.equals(DateTime.now())))
  .getSingleOrNull();

db.select(db.dailyFeelings).watch().listen((list) {
  setState(() => _feelings = list);
});
```

### Local changes + outbox

A change is two writes — the row, and the operation in the outbox that tells
the server — and they must happen together: **in one transaction**. Written
one after the other, a crash in between leaves a row that is never sent, and
nothing notices. The typed writer does both at once. For updates it also
takes `baseUpdatedAt` (the version the edit was made on) and the fields that
changed, which conflict resolution merges by.

```dart
final writer = db.syncWriter().forTable(dailyFeelingSync);

Future<void> create(DailyFeeling feeling) => writer.insertAndEnqueue(feeling);

// `changedFields` worked out from the JSON of `before` and `after`.
Future<void> updateFeeling(DailyFeeling before, DailyFeeling after) =>
    writer.replaceAndEnqueueDiff(
      before: before,
      after: after,
      baseUpdatedAt: before.updatedAt,
    );

// Or name the changed fields yourself.
Future<void> updateMood(DailyFeeling before, DailyFeeling after) =>
    writer.replaceAndEnqueue(
      after,
      baseUpdatedAt: before.updatedAt,
      changedFields: {'mood'},
    );

// Hide the row locally and queue the delete, together.
Future<void> deleteFeeling(DailyFeeling feeling) =>
    writer.writeAndEnqueueDelete(
      localWrite: () => (db.update(db.dailyFeelings)
            ..where((t) => t.id.equals(feeling.id)))
          .write(DailyFeelingsCompanion(deletedAtLocal: Value(DateTime.now()))),
      id: feeling.id,
      baseUpdatedAt: feeling.updatedAt,
    );
```

Edits of one row that no push has taken yet are folded into one operation:
toggling a switch twice is one request. (`SyncWriter(coalesce: false)` queues
one per write.) For an operation you build yourself, `writeAndEnqueueOp`
gives the same guarantee; the low-level `db.enqueue(op)` belongs inside a
`db.transaction(...)` of your own, next to the write it describes. It is never
folded, and `pushOnEnqueue` does not hear of it — only the writer tells the
engine, after its commit — so it goes out with the next sync.

### Synchronization

Call `sync()` manually when needed (pull/push/merge) or enable the auto timer. You can limit the kinds it pushes and pulls if you only need to refresh part of the data.

```dart
// Manual
final stats = await engine.sync();

// Auto-sync every 5 minutes
engine.startAuto(interval: Duration(minutes: 5));
engine.stopAuto();

// Independent push/pull filters, kinds of this engine's tables only
// ('health_record' needs a table in tables: too, or this is an ArgumentError)
await engine.sync(
  pushKinds: {'daily_feeling'},
  pullKinds: {'daily_feeling', 'health_record'},
);

// Push only — a "send now" button
await engine.sync(pullKinds: const {});

// The whole result: counts, kinds, stuck operations, the first error
final run = await engine.syncRun();
```

Or push right after every write: `SyncConfig(pushOnEnqueue: true)` —
switchable while the app runs with `engine.setPushOnEnqueue(...)`. A send
that fails for want of a connection is then tried again by itself, backing
off.

For changes made elsewhere to arrive while the app is open,
[`sync_socket_wake_listener`](packages/sync_socket_wake_listener/README.md)
wakes the engine when the server says a kind changed — over socket.io or a
plain WebSocket — and when the app comes back on screen or the network returns;
the engine's own pull does the rest, within about a second.

Optional app-flow automation:

```dart
final coordinator = SyncCoordinator(
  engine: engine,
  pullOnStartup: true,
  autoInterval: const Duration(minutes: 5),
  pushOnOutboxChanges: true,
);

await coordinator.start();
```

---

## Conflict resolution

A conflict happens when data changed both on the client and server. Configure behavior via `SyncConfig(conflictStrategy: ...)` globally or `tableConflictConfigs` for specific tables.

### Strategies

| Strategy | Description |
|----------|-------------|
| `autoPreserve` | **(default)** Smart merge that keeps all data |
| `serverWins` | Server version wins |
| `clientWins` | Client version wins (force push) |
| `lastWriteWins` | Later timestamp wins |
| `merge` | Custom merge function |
| `manual` | Manual resolution via callback |

A conflict with nothing to decide settles itself, whatever the strategy: when
every field the operation changed already holds the same value on the server
(both devices made the same edit), or both deleted the row, nothing is sent and
nobody is asked (`ConflictResolvedEvent.alreadyOnServer`).

### autoPreserve

Default strategy — merges without losing data:

```dart
// Local:  {mood: 5, notes: "My notes"}
// Server: {mood: 3, energy: 7}
// Result: {mood: 5, energy: 7, notes: "My notes"}
```

How it works:
1. Takes server data as the base
2. Applies local changes (only `changedFields` if provided)
3. Merges lists without duplicates
4. Merges nested objects recursively
5. Uses server values for system fields (`id`, `updatedAt`, `createdAt`,
   `deletedAt` — an edit merged into a row the server deleted stays deleted;
   `MergeInfo.serverFields` says so)
6. Sends the result with `X-Force-Update: true`

### Manual resolution

```dart
final engine = SyncEngine(
  // ...
  config: SyncConfig(
    conflictStrategy: ConflictStrategy.manual,
    conflictResolver: (conflict) async {
      // Show a dialog to the user or resolve programmatically
      final choice = await showConflictDialog(conflict);
      
      return switch (choice) {
        'server' => AcceptServer(),
        'client' => AcceptClient(),
        'merge'  => AcceptMerged({...}),
        'defer'  => DeferResolution(),
        _        => DiscardOperation(),
      };
    },
  ),
);
```

### Custom merge

```dart
final engine = SyncEngine(
  // ...
  config: SyncConfig(
    conflictStrategy: ConflictStrategy.merge,
    mergeFunction: (local, server) {
      return {...server, ...local};
    },
  ),
);

// Built-in helpers
ConflictUtils.defaultMerge(local, server);
ConflictUtils.deepMerge(local, server);
ConflictUtils.preservingMerge(local, server, changedFields: {'mood'});
```

### Per-table strategy

```dart
final engine = SyncEngine(
  // ...
  tableConflictConfigs: {
    'user_settings': TableConflictConfig(
      strategy: ConflictStrategy.clientWins,
    ),
  },
);
```

---

## Events and stats

SyncEngine emits an event stream that is handy for UI indicators, logging, and metrics.

```dart
// Subscribe to events. `SyncEvent` is sealed: a switch names every case
// (or ends with `_`).
engine.events.listen((event) {
  switch (event) {
    case SyncRunStarted(:final runId, :final kinds, :final trigger):
      print('Run #$runId ($trigger): $kinds');
    case SyncStarted(:final phase):
      print('Started: $phase');
    case SyncProgress(:final done, :final total):
      print('Progress: $done/$total');
    case SyncCompleted(:final runId, :final stats):
      print('Run #$runId done: pushed=${stats?.pushed}, '
          'pulled=${stats?.pulled}');
    case ConflictDetectedEvent(:final conflict):
      print('Conflict: ${conflict.entityId}');
    case SyncErrorEvent(:final error):
      print('Error: $error');
    case FullResyncStarted() ||
        ConflictResolvedEvent() ||
        ConflictUnresolvedEvent() ||
        DataMergedEvent() ||
        CacheUpdateEvent() ||
        OperationPushedEvent() ||
        OperationFailedEvent() ||
        PullPageProcessedEvent() ||
        PushBatchProcessedEvent():
      break;
  }
});

// Stats after sync
final stats = await engine.sync();
print('Pushed: ${stats.pushed}');
print('Pulled: ${stats.pulled}');
print('Conflicts: ${stats.conflicts}');
print('Resolved: ${stats.conflictsResolved}');
// Operations that failed, and rows that could not be read or stored
// (a pulled row skipped, a push's answer not written back)
print('Errors: ${stats.errors}');
```

---

## Full-text search

`packages/search_engine` is the search side of the same idea: the tables you
already sync become searchable, and the database keeps the index up to date.

```dart
class ProjectNotes extends Table with SyncColumns, Searchable {
  @override String get searchKind => 'notes';
  @override SearchText get searchText =>
      SearchText(title: title, description: description, scope: projectId);
}

final search = SearchEngine(db: db, tables: [db.projectNotes]);
search.followUser(auth.userIds);

// A search field: debounced, latest query wins, grouped and highlighted.
search.results(queryController.textStream);
```

SQLite triggers put every insert, update and delete into a durable queue — no
matter who wrote the row: your code, a `sync()`, raw SQL, another isolate —
and the engine turns queued rows into FTS5 documents in batches. It has the
same vocabulary as `SyncEngine`: a queue with a retry budget, stuck documents
you can inspect and retry, an event stream, one configuration object.

- [`packages/search_engine/README.md`](packages/search_engine/README.md) — quick start and the 0.2.x migration table
- [`docs/search-engine.md`](docs/search-engine.md) — lifecycle, indexing, failures, rebuilds, the query API, every configuration field, and what it cannot do

---

## Server requirements

The server must support a predictable REST contract: idempotent PUT requests, stable pagination, and conflict checks via `updatedAt`. See [`docs/backend-transport.md`](docs/backend-transport.md) for the full guide with examples and a checklist.

Quick reminder:

- implement CRUD endpoints `/{kind}` with filters `updatedSince`, `afterId`, `limit`, `includeDeleted`;
- keep `updatedAt` and (optionally) `deletedAt`, setting system fields on the server;
- on PUT, validate `_baseUpdatedAt`, return `409` with current data, and support `X-Force-Update` + `X-Idempotency-Key`;
- return lists as `{ "items": [...], "nextPageToken": "..." }`, building the cursor from `(updatedAt, id)`;
- refer to the e2e example in `packages/offline_first_sync_drift_rest/test/e2e` for a reference implementation.

---

## Security

What a hostile server, another user of the same backend, the device and an
integration can do — what the library guarantees against each, and what it
leaves to the app and to the server:

- [`docs/security.md`](docs/security.md) — the threat model, the answers the
  client survives, the token and the database at rest, TLS, logs, feed tokens,
  CORS, what a server must scope and bound, and why the demo backend is not a
  server to deploy

---

## Migration guide

For the API changes of 0.3 (the database type, an engine's own kinds, the owner
check, ids made on the device, the counts) and of 0.2, and for schema migration
patterns, see:

- [`docs/migration.md`](docs/migration.md)

---

## CI/CD

The GitHub Actions pipeline `.github/workflows/ci.yml` runs on every push and pull request to `main`/`master`: `dart analyze .` over the whole workspace; the tests of the six packages (`packages/drift_helpers`, `packages/offline_first_sync_drift`, `packages/offline_first_sync_drift_rest`, `packages/offline_first_sync_conformance`, `packages/search_engine`, `packages/sync_socket_wake_listener`), and the pub.dev examples of the core and REST packages, which run without a server; and the tests of the apps (`example/backend`, the demo's server, which then passes the conformance kit — its e2e starts the backend itself; and `example/docs_example`, which is also built for the web and runs every scenario of its lab — the probes and every list — against that backend, which the tests start themselves). `.github/workflows/docs.yml` deploys the docs app to GitHub Pages on every push to `main`. Locally you can mirror the same checks with (the apps and the REST, search, conformance and drift_helpers packages run `dart run build_runner build` first; `ci.yml` has every step):

```bash
flutter pub get
dart analyze .
(cd packages/offline_first_sync_drift && flutter test && dart run example/example.dart)
(cd packages/offline_first_sync_drift_rest && flutter test && dart run example/example.dart)
(cd packages/search_engine && dart test)
(cd packages/sync_socket_wake_listener && flutter test)
(cd packages/drift_helpers && dart test)
(cd packages/offline_first_sync_conformance && dart test)
(cd example/backend && dart test)
(cd packages/offline_first_sync_conformance && dart test --run-skipped --tags e2e test/e2e)  # needs dart_frog on the PATH
(cd example/docs_example && dart run tool/sync_docs.dart --check && flutter test)
(cd example/docs_example && flutter test --run-skipped --tags e2e --concurrency=1 test/e2e)  # needs dart_frog on the PATH
```

---

## Detailed comparison

Feature matrix based on research of official docs, pub.dev, and GitHub (last updated: February 2026).

| Feature | This library | PowerSync | Brick | Firebase | sql_crdt |
|---------|:------------:|:---------:|:-----:|:--------:|:--------:|
| **Offline read/write** | Full | Full | Full | Partial | Full |
| **Conflict resolution** | 6 strategies, client-side, out of the box | You implement on your backend (7 documented patterns) | None (de facto LWW) | LWW only | LWW only (HLC, automatic) |
| **Field-level merge** | Yes — `changedFields` tracking | Yes — field-level LWW (per-field timestamps) | No | Partial — `set(merge:true)` | No (row-level) |
| **Per-table conflict config** | Yes | No (bucket-level sync rules) | No (per-request policies) | No | No |
| **ORM** | Drift (native, type-safe) | Drift (alpha integration) | Custom DSL (sqflite) | No | Raw SQL / drift_crdt (third-party) |
| **Backend support** | Any (TransportAdapter) | Postgres, MongoDB, MySQL (beta), SQL Server (alpha) | REST, GraphQL, Supabase | Firebase only | Any (changeset-based) |
| **Web support** | Yes | Beta (production-ready) | Experimental | Yes (write promises hang offline) | Experimental |
| **Real-time sync** | Server wake-ups over socket.io or a WebSocket (`sync_socket_wake_listener`), push after every write, timer | Yes (streaming) | Partial (Supabase only) | Yes (snapshot listeners) | Yes (WebSocket) |
| **Self-hosted** | Yes (just a library) | Yes (Open Edition, free) | Yes (just a library) | No | Yes |
| **Price** | Free (MIT) | Free tier (7-day inactivity limit) + $49+/mo Pro | Free (MIT) | Pay-per-use (free tier: 50K reads/day) | Free (Apache 2.0) |
| **Vendor lock-in** | None | Low-Medium (FSL→Apache 2.0 after 2y) | Medium (custom DSL) | High | None |
| **Community** | New | Growing (230 GitHub stars) | Small (500 GitHub stars) | Large | Niche (~180 GitHub stars) |

<details>
<summary><strong>Notes on each competitor (click to expand)</strong></summary>

**PowerSync** — a well-funded sync platform. Free tier exists (2 GB/mo, 50 connections) but deactivates after 7 days of inactivity. Documents 7 conflict resolution patterns (field-level LWW, timestamp-based, sequence versioning, business rules, conflict recording, change-level tracking, cumulative deltas), but these are **design patterns you implement in your backend** — the PowerSync client SDK only sends data via `uploadData()` callback, it does not resolve conflicts itself. Client SDKs are Apache 2.0, server is FSL (converts to Apache 2.0 after 2 years). Self-hosted Open Edition is free. Web is beta but functionally production-ready. Drift integration via `drift_sqlite_async` (alpha).

**Brick** — a transparent offline cache layer with no built-in conflict resolution. Operations are replayed sequentially from an HTTP request queue — the last request to reach the server wins. Uses its own annotation-based DSL over sqflite (not Drift). Web support is not officially listed on pub.dev; experimental only via `sqflite_common_ffi_web`. The Supabase provider includes `subscribeToRealtime()` for real-time push sync. Documentation exists but is considered hard to follow by the community.

**Firebase Firestore** — a fully managed platform with the largest ecosystem. Offline read/write works for previously cached data, but: transactions fail offline entirely, write promises on web never resolve when offline (confirmed WONTFIX), cached queries are slow without `enablePersistentCacheIndexAutoCreation()` (3-12s per query, not "8+ minutes" as sometimes claimed). Auto-generated document IDs work fully offline. `set(merge: true)` provides field-level writes, but conflicts are still LWW per-field — no custom strategies. No self-hosting, no per-collection cache settings. Free tier: 50K reads/day, 20K writes/day.

**sql_crdt** — a true CRDT implementation using Hybrid Logical Clocks. Conflict resolution is automatic (LWW at row level, not field-level) with mathematical convergence guarantees. No custom strategies available. Drift integration exists via third-party `drift_crdt` package (requires dependency overrides). Project of a single developer (Daniel Cachapa), used in production (Libra app, 1M+ installs). No built-in P2P — client-server sync via WebSocket (`crdt_sync`).

**Also researched (not recommended for new projects):**
- **Amplify DataStore** — effectively deprecated. Gen 1 in maintenance mode (Flutter v1 deprecated April 2025, JS v4 EOS April 2026), Gen 2 does not support DataStore. No web, no self-hosting, AWS-only.
- **Realm** — Atlas Device Sync shut down September 30, 2025. Local DB continues as community fork but no sync.
- **ObjectBox Sync** — active, but proprietary sync with unpublished pricing, no web support.
- **Isar** — no sync capabilities, uncertain maintenance status, v4 unstable.

</details>
