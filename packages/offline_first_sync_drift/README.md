# offline_first_sync_drift

[![CI](https://github.com/cherrypick-agency/synchronize_cache/actions/workflows/ci.yml/badge.svg)](https://github.com/cherrypick-agency/synchronize_cache/actions/workflows/ci.yml)
[![codecov](https://codecov.io/gh/cherrypick-agency/synchronize_cache/branch/main/graph/badge.svg?flag=offline_first_sync_drift)](https://codecov.io/gh/cherrypick-agency/synchronize_cache)

Offline-first synchronization library for Dart/Flutter applications built on top of [Drift](https://pub.dev/packages/drift). Provides local caching with background sync to remote servers, conflict resolution, and full resync capabilities.

## Features

- 🔄 **Offline-first architecture** - Read/write locally, sync in background
- 💾 **Drift integration** - Works seamlessly with Drift ORM
- ⚔️ **Conflict resolution** - Multiple strategies including smart merge
- 📦 **Outbox pattern** - Reliable operation queuing
- 📊 **Events stream** - Monitor sync progress in real-time
- 🔁 **Full resync** - Periodic or manual data refresh

## Installation

```yaml
dependencies:
  offline_first_sync_drift: ^0.3.0
  drift: ^2.35.0

dev_dependencies:
  drift_dev: ^2.35.0
  build_runner: ^2.16.1
```

Add `build.yaml` for modular generation:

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

`store_date_time_values_as_text: true` is required: without it drift stores
`DateTime` as whole seconds, the base version of every edit loses its
fraction, never equals the server's version again, and every edit is
rejected as a conflict.

## Quick Start

### 1. Define your table with sync columns

```dart
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

@UseRowClass(DailyFeeling, generateInsertable: true)
class DailyFeelings extends Table with SyncColumns {
  TextColumn get id => text()();
  IntColumn get mood => integer().nullable()();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get date => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}
```

### 2. Configure your database

```dart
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

The engine and the writers take a database `with SyncDatabaseMixin`
(`SyncEngine<DB extends SyncDatabaseMixin>`): one without it does not
compile.

### 3. Create SyncEngine

```dart
final feelings = db.dailyFeelings.syncTable(
  kind: 'daily_feeling',
  fromJson: DailyFeeling.fromJson,
  toJson: (e) => e.toJson(),
  toInsertable: (e) => e.toInsertable(),
  getId: (e) => e.id,
  getUpdatedAt: (e) => e.updatedAt,
);

final engine = SyncEngine(
  db: db,
  transport: yourTransport, // See offline_first_sync_drift_rest
  tables: [feelings],
  owner: userId, // optional: the user this database is synced for
);
```

A database holds one user's queue and cursors: give every user a database of
their own. With `owner`, the engine claims the database for that user the
first time it syncs, and an engine for anybody else is refused with a
`DatabaseOwnerException` before it sends anything. To refuse before a screen
shows the database, check right after opening it:

```dart
final db = AppDatabase(openUserDatabase(userId));
await db.claimSyncOwner(userId); // throws DatabaseOwnerException if not theirs
```

### 4. Local writes + outbox, in one transaction

A write and its outbox operation go together or not at all: never write the
row and then `enqueue` in a second step — a crash in between leaves a change
that is never sent, and nothing notices. The writer does both in one
transaction:

```dart
final writer = db.syncWriter().forTable(feelings);

// Create
await writer.insertAndEnqueue(feeling);

// Edit: the version it was made on, and the fields it changed
await writer.replaceAndEnqueueDiff(
  before: feeling,
  after: edited,
  baseUpdatedAt: feeling.updatedAt,
);

// Delete: mark the row locally, queue the delete
await writer.writeAndEnqueueDelete(
  localWrite: () => (db.update(db.dailyFeelings)
        ..where((t) => t.id.equals(feeling.id)))
      .write(DailyFeelingsCompanion(deletedAtLocal: Value(DateTime.now()))),
  id: feeling.id,
  baseUpdatedAt: feeling.updatedAt,
);

// Sync
final stats = await engine.sync();
print('Pushed: ${stats.pushed}, Pulled: ${stats.pulled}');

// Push/pull filters can be configured independently
await engine.sync(
  pushKinds: {'daily_feeling'},
  pullKinds: {'daily_feeling'},
);
```

An engine syncs the kinds of its tables (`engine.kinds`) and nothing else:
its pushes, its full resync and its push after a write leave the operations
another engine queued in the same database to that engine, and a filter that
names a kind it has no table for is an `ArgumentError`.

Ids are made on the device (a UUID): an entity whose id is empty is refused
(`StateError`) before anything is written — a server-assigned id cannot be
synced.

Edits of one row that no push has taken yet are one operation: toggling
something twice is one request, not two (`SyncWriter(coalesce: false)` keeps
one per write). `writeAndEnqueueOp` takes an `Op` you built yourself, with
the same guarantee; a bare `db.enqueue(op)` belongs inside a
`db.transaction` of your own, next to the write. It is never folded, and
`pushOnEnqueue` does not hear of it — only the writer tells the engine, after
its commit — so it goes out with the next sync: yours, `startAuto`'s, or a
`SyncCoordinator(pushOnOutboxChanges: true)` push.

### Optional app-flow coordinator

`SyncConfig` focuses on sync algorithm settings. App-flow triggers are handled
by `SyncCoordinator`, or by `SyncConfig(pushOnEnqueue: true)` for a push right
after every write (switchable at runtime with `engine.setPushOnEnqueue`):

```dart
final coordinator = SyncCoordinator(
  engine: engine,
  pullOnStartup: true,
  autoInterval: const Duration(minutes: 5),
  pushOnOutboxChanges: true,
);

await coordinator.start();
```

With `pushOnEnqueue` on, a send that fails for want of a connection or a server
is tried again by the engine itself: after `SyncConfig.backoffMin`, longer by
`backoffMultiplier` each time it fails again, up to `backoffMax`, and never
before a `Retry-After` the server sent. `OutboxEntry.nextAttemptAt` says when;
an operation the server turned down waits for the next write or sync.

## Conflict Resolution

| Strategy | Description |
|----------|-------------|
| `autoPreserve` | **(default)** Smart merge - preserves all data |
| `serverWins` | Server version wins |
| `clientWins` | Client version wins (force push) |
| `lastWriteWins` | Latest timestamp wins |
| `merge` | Custom merge function |
| `manual` | Manual resolution via callback |

```dart
final engine = SyncEngine(
  // ...
  config: SyncConfig(
    conflictStrategy: ConflictStrategy.autoPreserve,
  ),
);
```

A conflict with nothing to decide settles itself, whatever the strategy:
when every field the operation changed already holds the same value on the
server (both devices made the same edit), or both deleted the row, nothing
is sent and nobody is asked (`ConflictResolvedEvent.alreadyOnServer`). An
operation that names no `changedFields` is compared on every field of its row;
fields the app stamps on every write — the device that wrote it, say — go in
`SyncConfig.stampFields`, or such a conflict never settles itself.

A `Conflict` says whether it is a delete (`isDelete`) and whether the
server's row is a tombstone (`isServerDeleted`). A conflict that waits for a
decision survives a restart: `engine.getUnresolvedConflicts()` lists them,
`engine.resumeConflicts()` asks again.

## Events

`SyncEvent` is sealed, so a `switch` over it names every case — or ends with
`_`:

```dart
engine.events.listen((event) {
  switch (event) {
    case SyncRunStarted(:final runId, :final kinds, :final trigger):
      print('Run #$runId ($trigger): $kinds');
    case SyncStarted(:final phase):
      print('Started: $phase');
    case SyncProgress(:final done):
      print('Pulled so far: $done');
    case SyncCompleted(:final runId, :final stats):
      print('Run #$runId done: pushed=${stats?.pushed}, '
          'pulled=${stats?.pulled}');
    case SyncErrorEvent(:final phase, :final error):
      print('Error in $phase: $error');
    case FullResyncStarted(:final reason):
      print('Full resync: $reason');
    case ConflictDetectedEvent(:final conflict):
      print('Conflict: ${conflict.entityId}');
    case ConflictResolvedEvent() ||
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
```

`trigger` is what started a run: `manual` (your own call, the default), `auto`
(the timer of `startAuto`), `enqueue` (the push after a write), `wake` (what a
wake listener passes to `sync(trigger:)`) or `retry` (the engine's retry of a
failed send).

## Per-item sync state

```dart
// Everything queued for one row: what it is, how often it failed, when it
// is tried again. Empty when the row is synced.
engine.watchOutboxEntry('daily_feeling', id).listen((entries) { /* ... */ });
```

While a row has entries it shows this device's version: the engine writes the
server's row into it — the answer to a push, a pulled page, a conflict's
resolution — only once nothing of it is queued any more, so an edit made while
the row is being sent, or a delete queued behind an upsert, stays on screen. A
pulled version it did not store meets the queued operation as a conflict when
that is pushed.

## Transports

This package defines the `TransportAdapter` interface. Use one of the implementations:

- [`offline_first_sync_drift_rest`](https://pub.dev/packages/offline_first_sync_drift_rest) - REST API transport

## Migration guide

- [Migration guide](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/migration.md)

## Documentation

- [The engine](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/sync-engine.md) — runs, the outbox, full resyncs, stuck operations, users
- [Conflict resolution](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/conflict-resolution.md)
- [Events and exceptions](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/events-exceptions.md)
- [Backend and transport](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/backend-transport.md) — the REST contract a server implements
- [Flutter integration](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/flutter-integration.md)
- [Troubleshooting](https://github.com/cherrypick-agency/synchronize_cache/blob/main/docs/troubleshooting.md)

Related packages: `offline_first_sync_drift_rest` (REST transport),
`sync_socket_wake_listener` (wakes the engine when the server says a kind
changed, when the app is back on screen, when the network returns),
`search_engine` (full-text search over the same tables).

## Additional Information

- [GitHub Repository](https://github.com/cherrypick-agency/synchronize_cache)
- [API Documentation](https://pub.dev/documentation/offline_first_sync_drift/latest/)
- [Issue Tracker](https://github.com/cherrypick-agency/synchronize_cache/issues)
