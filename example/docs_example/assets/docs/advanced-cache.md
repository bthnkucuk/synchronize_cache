---
sidebar_position: 5
---
# Advanced Cache

A guide for experienced developers: conflict resolution, field-level merge, retry strategies, and sync monitoring.

> Before reading this guide, make sure you have completed the [Simple Cache](./simple-cache.md) guide.

---

## When You Need Advanced Cache

Simple cache is sufficient for apps with a single device and short offline periods. Advanced settings are needed when:

- **Multiple devices** — the user edits data on a phone and tablet simultaneously
- **Collaboration** — multiple users edit the same entity
- **Extended offline** — the device can be offline for hours or days, during which server data changes
- **Data criticality** — losing user changes is unacceptable (medical records, finances, notes)

In all these scenarios, when pushing local changes, the server may return a **conflict**: the data you are trying to update has already been modified by someone else.

---

## Conflict Resolution Strategies

`SyncConfig` accepts a `conflictStrategy` parameter that defines the behavior on conflict. The default is `autoPreserve`.

```dart
final config = SyncConfig(
  conflictStrategy: ConflictStrategy.autoPreserve,
);
```

Before a strategy or a resolver is asked, a conflict in which the server
already holds every value the operation changed settles itself, and so does a
delete of a row that is a tombstone there: the row becomes the server's,
nothing is sent, and `ConflictResolvedEvent.alreadyOnServer` is true.
`SyncConfig.stampFields` leaves fields the app stamps on every write (a device
id) out of that comparison. See
[When There Is Nothing to Decide](./conflict-resolution.md#when-there-is-nothing-to-decide).

### `autoPreserve` — smart merge without data loss (default)

The most advanced strategy. Uses `ConflictUtils.preservingMerge`, which:

1. Takes server data as the base
2. If `changedFields` are specified — applies **only the changed fields** from local data; without them, every local field that is not `null`
3. If the local value is not `null` but the server value is `null` — takes the local value
4. If a field in `changedFields` is `null` locally (a clear) — the merged value is `null`
5. Lists are merged: the server's items, then the local items the server does not have (an object is matched by its `id`, anything else by value)
6. Nested Maps are merged key by key, every local value that is not `null` winning
7. System fields (`id`, `updatedAt`, `createdAt`, `deletedAt`) are always taken from the server

```dart
final engine = SyncEngine(
  db: database,
  transport: transport,
  tables: tables,
  config: const SyncConfig(
    conflictStrategy: ConflictStrategy.autoPreserve,
  ),
);
```

**When to use:** In most applications. Nothing the user changed is lost, provided the operation names its `changedFields` (`replaceAndEnqueueDiff` does). Without them every non-null local field counts as changed and overwrites the server's value. Lists are the exception: an edit of an item the server also has (the same `id`) keeps the server's version, an edited item without an `id` appears twice, old and new, and an item removed on one side comes back while the other side still has it.

**Example scenario:** A user changed the `title` of a task while offline, and another user changed the `priority`. With `autoPreserve` and an edit that names its `changedFields` (`{'title'}`), the result contains both changes.

### `serverWins` — server is always right

The simplest strategy. On conflict, local changes are discarded and server data is applied.

```dart
const SyncConfig(
  conflictStrategy: ConflictStrategy.serverWins,
)
```

**When to use:** Reference data, system settings, data generated only by the server. Cases where the server version is authoritative.

**Risks:** Local user changes will be lost without warning.

### `clientWins` — client is always right

On conflict, the operation is retried with a forced push via `forcePush`. Server data is overwritten.

```dart
const SyncConfig(
  conflictStrategy: ConflictStrategy.clientWins,
)
```

**When to use:** Personal user data that is not collaboratively edited (profile, personal settings).

**Risks:** Other users' changes will be lost. If `forcePush` returns a conflict again, there will be up to `maxConflictRetries` retry attempts.

### `lastWriteWins` — the latest timestamp wins

Compares `Conflict.localTimestamp`, when the operation was queued, with `serverTimestamp`, the server's version. For edits folded into one operation `localTimestamp` is the first edit's, and it is never earlier than an operation queued before it. The later one wins; a tie goes to the server. With `TableConflictConfig(timestampField: ...)` a field of the record decides instead, when both sides carry a readable value.

```dart
const SyncConfig(
  conflictStrategy: ConflictStrategy.lastWriteWins,
)
```

**When to use:** Data where recency is determined by time (statuses, positions, last known location).

**Important:** Requires synchronized clocks. If the client clock is off, the result will be incorrect.

### `merge` — custom merge

Calls `MergeFunction` to combine data. If no function is provided, `ConflictUtils.defaultMerge` is used.

```dart
SyncConfig(
  conflictStrategy: ConflictStrategy.merge,
  mergeFunction: (local, server) {
    // Custom logic: server as base + non-null local fields
    final merged = Map<String, Object?>.from(server);
    for (final entry in local.entries) {
      if (entry.key == 'tags' && server['tags'] is List) {
        // For tags -- merge lists
        final serverTags = (server['tags']! as List).cast<String>();
        final localTags = (entry.value! as List).cast<String>();
        merged['tags'] = {...serverTags, ...localTags}.toList();
      } else if (entry.value != null) {
        merged[entry.key] = entry.value;
      }
    }
    return merged;
  },
)
```

**When to use:** When the merge logic is specific to your domain model.

### `manual` — manual resolution via callback

Calls `ConflictResolver` — an async callback that receives a `Conflict` object and returns a `ConflictResolution`.

```dart
SyncConfig(
  conflictStrategy: ConflictStrategy.manual,
  conflictResolver: (conflict) async {
    // Show user a choice dialog
    final userChoice = await showConflictDialog(conflict);
    return userChoice;
  },
)
```

If `conflictResolver` is not provided, the conflict is deferred (`DeferResolution`) and remains in the outbox until the next sync.

**When to use:** Critical data where the user must decide which version to keep.

---

## Tracking Changed Fields (Field-Level Merge)

The key to smart merging is the `changedFields` field in `UpsertOp`. It indicates which specific fields the user changed locally.

### How It Works

When creating an operation in the outbox, you can specify which fields were changed:

```dart
final op = UpsertOp.create(
  kind: 'todos',
  id: todo.id,
  localTimestamp: DateTime.now().toUtc(),
  payloadJson: todo.toJson(),
  baseUpdatedAt: todo.updatedAt,
  changedFields: {'title', 'description'}, // Only these fields were changed
);

await engine.outbox.enqueue(op);
```

A writer works them out for you: `replaceAndEnqueueDiff(before:, after:,
baseUpdatedAt:)` (see [Simple Cache](./simple-cache.md)). `engine.outbox.enqueue(op)`
queues an operation by itself: it is not in the transaction of the local write,
it is never folded into a queued one, and it does not schedule the
`pushOnEnqueue` push.

### How `autoPreserve` Uses `changedFields`

When `changedFields` is specified, `ConflictUtils.preservingMerge` applies **only the listed fields** from local data. The remaining fields are taken from the server.

```dart
// Local data (user changed title):
// {id: '1', title: 'New Title', priority: 3, status: 'open'}

// Server data (another user changed priority):
// {id: '1', title: 'Old Title', priority: 5, status: 'done'}

// changedFields: {'title'}

// preservingMerge result:
// {id: '1', title: 'New Title', priority: 5, status: 'done'}
//            ^^ from local       ^^ from server  ^^ from server
```

When `changedFields` is `null`, all non-null local fields are considered changed.

### `PreservingMergeResult`

The `preservingMerge` method returns not just data, but a `PreservingMergeResult` with information about field sources:

```dart
final result = ConflictUtils.preservingMerge(
  localData,
  serverData,
  changedFields: {'title'},
);

print(result.data);         // Merged data
print(result.localFields);  // {'title'} -- fields taken from local data
print(result.serverFields); // {'priority', 'status'} -- fields from server
```

`serverFields` names only the fields whose merged value is the server's **and
differs from the local one** — a field both sides hold alike is in neither
set (unless the edit changed it: `localFields`). System fields are named too
when the server's value was taken over a different local one: `updated_at`
almost always, and `deleted_at` when the server row is a tombstone — the
merge keeps the deletion, and now says so. For a list of the fields a user
would call "theirs", leave out `ConflictUtils.systemFields`.

---

## Per-Table Configuration

Different entity types may require different strategies. `TableConflictConfig` allows you to set a strategy for each table individually.

```dart
final engine = SyncEngine(
  db: database,
  transport: transport,
  tables: [todosTable, settingsTable, commentsTable],
  config: const SyncConfig(
    // Default global strategy
    conflictStrategy: ConflictStrategy.autoPreserve,
  ),
  tableConflictConfigs: {
    // User settings -- client is always right
    'settings': const TableConflictConfig(
      strategy: ConflictStrategy.clientWins,
    ),
    // Comments -- server is always right
    'comments': const TableConflictConfig(
      strategy: ConflictStrategy.serverWins,
    ),
    // Tasks -- custom merge
    'todos': TableConflictConfig(
      strategy: ConflictStrategy.merge,
      mergeFunction: (local, server) {
        final merged = Map<String, Object?>.from(server);
        // Priority always from server
        merged['title'] = local['title'] ?? server['title'];
        merged['description'] = local['description'] ?? server['description'];
        return merged;
      },
    ),
  },
);
```

If no configuration is specified for a table, the global strategy from `SyncConfig` is used.

Each `TableConflictConfig` can override:
- `strategy` — strategy for this table
- `resolver` — custom `ConflictResolver` (for the `manual` strategy)
- `mergeFunction` — custom merge function (for the `merge` strategy)
- `timestampField` — for `lastWriteWins`: a field of the record that decides instead of the times (null by default: the operation's time against the server's version)

---

## Custom ConflictResolver

For the `manual` strategy, you implement a `ConflictResolver` — a function with the following signature:

```dart
typedef ConflictResolver = Future<ConflictResolution> Function(Conflict conflict);
```

### The Conflict Object

`Conflict` contains all the information needed to make a decision:

```dart
class Conflict {
  final String kind;                      // Entity type ('todos', 'notes')
  final String entityId;                  // Entity ID
  final String opId;                      // Outbox operation ID
  final Map<String, Object?> localData;   // Client data
  final Map<String, Object?> serverData;  // Server data
  final DateTime localTimestamp;          // Local change time
  final DateTime serverTimestamp;         // Server change time
  final String? serverVersion;            // Server version (ETag)
  final Set<String>? changedFields;       // Fields changed by client
  final String operationType;             // OpType.upsert or OpType.delete

  bool get isDelete;                      // deleted here, changed elsewhere
  bool get isServerDeleted;               // the server row is a tombstone
  DateTime? get serverDeletedAt;          // its deleted_at, when readable
}
```

`isDelete` and `isServerDeleted` tell the four cases apart without guessing
from `localData` (which is empty for a delete):

| `isDelete` | `isServerDeleted` | What happened |
|---|---|---|
| `false` | `false` | Edited here and elsewhere |
| `false` | `true` | Edited here, deleted elsewhere — see [An edit against a tombstone](./conflict-resolution.md#an-edit-against-a-tombstone) |
| `true` | `false` | Deleted here, edited elsewhere |
| `true` | `true` | Deleted on both sides (a delete of an already deleted row) |

### Full Example: Conflict Resolution UI

```dart
SyncConfig(
  conflictStrategy: ConflictStrategy.manual,
  conflictResolver: (conflict) async {
    // Get BuildContext (e.g., via GlobalKey<NavigatorState>)
    final context = navigatorKey.currentContext!;

    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text('Conflict: ${conflict.kind}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Your version: ${conflict.localData}'),
            const SizedBox(height: 8),
            Text('Server version: ${conflict.serverData}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'server'),
            child: const Text('Use server version'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'client'),
            child: const Text('Keep mine'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'defer'),
            child: const Text('Decide later'),
          ),
        ],
      ),
    );

    return switch (choice) {
      'server' => const AcceptServer(),
      'client' => const AcceptClient(),
      _ => const DeferResolution(),
    };
  },
)
```

---

## ConflictResolution Types

`ConflictResolution` is a sealed class with five subtypes. Your `ConflictResolver` must return one of them:

### AcceptServer

Accept the server version. The operation is removed from the outbox and the local row becomes the server's version. If a later operation of the row is queued, that one owns the row until it is through, and is re-based onto the server's version meanwhile.

```dart
const AcceptServer()
```

### AcceptClient

Accept the client version. The operation is written again, based on the version of the record the conflict carried, under an idempotency key of its own; if the server holds a newer record by then, the conflict is decided again against it (a resolver is asked again), up to `maxConflictRetries` rounds (default 3). Under `clientWins` it is forced instead (`forcePush`), and a forced push that meets a conflict again is sent again, up to `maxConflictRetries` times, `conflictRetryDelay` (default 500ms) apart.

```dart
const AcceptClient()
```

### AcceptMerged

Use the merged data. It is written based on the version of the record it was merged with, under an idempotency key of its own (`{opId}:resolve:{fingerprint}`); a newer record on the server is merged with again, up to `maxConflictRetries` rounds. On success, the row the server returns (the merged data when it returns none) is written to the local DB, unless a later operation of the row is queued. A `DataMergedEvent` names the fields taken from each side, once a round. For a delete there is nothing to merge: `AcceptMerged` is applied as `AcceptServer`.

```dart
AcceptMerged(
  {'title': 'Merged Title', 'priority': 5},
  mergeInfo: MergeInfo(
    localFields: {'title'},
    serverFields: {'priority'},
  ),
)
```

`mergeInfo` is optional but useful for logging and debugging.

### DeferResolution

Defer the decision. The operation remains in the outbox and will be processed during the next sync. Generates a `ConflictUnresolvedEvent`. The conflict is written down with its operation, so it survives a restart: `engine.getUnresolvedConflicts()` lists them, `OutboxEntry.hasUnresolvedConflict` marks their rows, and `engine.resumeConflicts()` pushes their kinds so that each is detected again against what the server has now. `skipConflictingOps: true` leaves a deferred operation queued too (see below).

```dart
const DeferResolution()
```

### DiscardOperation

Cancel the operation. The operation is removed from the outbox and nothing is sent; the local row becomes the server's version the conflict reported, so the dropped edit does not stay behind in a row that looks synced. (Unless a later operation of the row is queued: that one owns the row until it is through.)

```dart
const DiscardOperation()
```

---

## Full Resync

Full resynchronization resets all cursors and re-downloads all data from the server.

### Automatic Full Resync

Configured via `fullResyncInterval`. Default is every 7 days.

```dart
const SyncConfig(
  fullResyncInterval: Duration(days: 7),
)
```

On each `sync()` call that pulls, the engine checks whether enough time has passed since the last full resync, or whether one was interrupted. If so, it runs one with reason `FullResyncReason.scheduled`. A push-only call (`pullKinds: const {}`, the push after a write) never starts one. The first sync of a new database is a full resync.

### Manual Full Resync

```dart
final stats = await engine.fullResync(clearData: false);
```

The `clearData` parameter:
- `false` (default) — cursors are reset, data is preserved, and the pull upserts the server's rows over it (an upsert, so child rows with `ON DELETE CASCADE` stay). A row with operations queued keeps this device's version. A resync that was interrupted continues from the cursors it reached.
- `true` — the synced rows are cleared before the pull, except the rows with operations queued, which stay until those are through. A table whose rows the engine cannot pick out by id (`SyncableTable.entityIdColumn` is null) is cleared whole, unsent edits included.

### Full Resync Workflow

1. `SyncRunStarted` is emitted (one run of every kind), and the resync waits for the per-kind runs under way
2. `FullResyncStarted` is emitted with the reason (`scheduled` or `manual`)
3. The queued operations of the engine's kinds are pushed (another engine's on the same database are left to it)
4. Cursors for all tables are reset — not when an interrupted resync is continued
5. (if `clearData: true`) The synced rows are cleared, except rows with operations queued
6. Pull is performed for all tables
7. The last full resync timestamp is updated
8. `SyncCompleted` is emitted

---

## Retry and Backoff

### Retries of a Failed Push

A push that fails for a reason that is not the operation's own (no connection,
a timeout, `401`/`403`, `408`/`425`/`429`, a `5xx`) leaves the operation queued
with its retry budget untouched, and `sync()` reports it as an
`OperationFailedEvent` with `willRetry: true`. The transport retries the request
first: `RestTransport` repeats it up to its own `maxRetries` (default 5), waiting
from its `backoffMin` up to its `backoffMax`. After that the operation waits for
the next sync. With `pushOnEnqueue: true` it waits for a push the engine
schedules after `backoffMin`; each further failure in a row waits
`backoffMultiplier` times longer, up to `backoffMax`, and never before a
`Retry-After` the server sent.

`maxPushRetries` and `MaxRetriesExceededException` belong to
`retryTransportErrorsInEngine: true` (default `false`), for a transport without
retries of its own. The engine then repeats a batch whose `push` threw up to
`maxPushRetries` times:

```dart
const SyncConfig(
  retryTransportErrorsInEngine: true, // off by default
  maxPushRetries: 5,             // Maximum 5 attempts
  backoffMin: Duration(seconds: 1),  // Initial delay 1 sec
  backoffMax: Duration(minutes: 2),  // Maximum delay 2 min
  backoffMultiplier: 2.0,           // Multiplier
)
```

Delay formula: `min(backoffMin * backoffMultiplier^(attempt-1), backoffMax)`

| Failed attempt | Wait before the next |
|----------------|----------------------|
| 1              | 1 sec                |
| 2              | 2 sec                |
| 3              | 4 sec                |
| 4              | 8 sec                |
| 5              | none: `MaxRetriesExceededException` |

### MaxRetriesExceededException

With `retryTransportErrorsInEngine: true`, if all attempts are exhausted, a `MaxRetriesExceededException` is thrown:

```dart
try {
  await engine.sync();
} on MaxRetriesExceededException catch (e) {
  print('Push failed after ${e.attempts}/${e.maxRetries} attempts');
  print('Reason: ${e.cause}');
}
```

### Conflict Retries

Retry settings for conflict resolution (for `AcceptClient` and `AcceptMerged`) are configured separately:

```dart
const SyncConfig(
  maxConflictRetries: 3,                      // rounds; forcePush attempts
  conflictRetryDelay: Duration(milliseconds: 500), // between forced pushes
)
```

### skipConflictingOps

If nobody can decide a conflict — the `manual` strategy without a resolver:

```dart
const SyncConfig(
  skipConflictingOps: true,  // Give the operation up; the local row becomes the server's version
  // skipConflictingOps: false, // Keep in outbox (default)
)
```

It applies to that conflict only. A `DeferResolution`, a resolution whose
write did not go through and a record that kept changing for
`maxConflictRetries` rounds keep the operation queued with it on too, and the
next sync takes them up again. To give an edit up on a conflict, use
`serverWins` or a resolver that answers `DiscardOperation`.

---

## Sync Monitoring

### SyncEvent

`SyncEvent` is a sealed class. Subscribe to `engine.events` to track the entire sync lifecycle:

```dart
engine.events.listen((event) {
  switch (event) {
    case SyncRunStarted(:final runId, :final kinds, :final trigger):
      print('Run #$runId (${trigger.name}): $kinds');

    case SyncStarted(:final phase):
      print('Sync: $phase');

    case SyncProgress(:final phase, :final done):
      print('$phase: $done rows so far');

    case SyncCompleted(:final took, :final stats):
      print('Completed in ${took.inMilliseconds}ms');
      if (stats != null) {
        print('  pushed: ${stats.pushed}');
        print('  pulled: ${stats.pulled}');
        print('  conflicts: ${stats.conflicts}');
        print('  resolved: ${stats.conflictsResolved}');
        print('  errors: ${stats.errors}');
      }

    case SyncErrorEvent(:final phase, :final error):
      print('Error $phase: $error');

    case FullResyncStarted(:final reason):
      print('Full resync: $reason');

    case ConflictDetectedEvent(:final conflict, :final strategy):
      print('Conflict: ${conflict.kind}/${conflict.entityId}, '
          'strategy: $strategy');

    case ConflictResolvedEvent(:final conflict, :final resolution):
      print('Resolved: ${conflict.entityId} -> '
          '${resolution.runtimeType}');

    case ConflictUnresolvedEvent(:final conflict, :final reason):
      print('Unresolved: ${conflict.entityId}, reason: $reason');

    case DataMergedEvent(:final kind, :final entityId,
        :final localFields, :final serverFields):
      print('Merge $kind/$entityId: '
          'local=${localFields.length}, server=${serverFields.length}');

    case CacheUpdateEvent(:final kind, :final upserts, :final deletes):
      print('Cache $kind: +$upserts -$deletes');

    case PullPageProcessedEvent(:final kind, :final pageSize):
      print('Page of $kind: $pageSize');

    case PushBatchProcessedEvent(:final batchSize, :final errorCount):
      print('Batch of $batchSize, $errorCount failed');

    case OperationPushedEvent(:final kind, :final entityId, :final operationType):
      print('Pushed: $operationType $kind/$entityId');

    case OperationFailedEvent(:final kind, :final entityId,
        :final error, :final willRetry):
      print('Failed: $kind/$entityId, retry=$willRetry: $error');
  }
});
```

### SyncStats

`SyncStats` is returned from `sync()` and `fullResync()`, and is also included in `SyncCompleted`:

```dart
final stats = await engine.sync();

print('Pushed: ${stats.pushed}');
print('Pulled: ${stats.pulled}');
print('Conflicts: ${stats.conflicts}');
print('Resolved: ${stats.conflictsResolved}');
print('Errors: ${stats.errors}');
```

### Logging Pattern

```dart
import 'dart:developer' as dev;

void setupSyncLogging(SyncEngine engine) {
  engine.events.listen((event) {
    switch (event) {
      case SyncErrorEvent(:final error, :final stackTrace):
        dev.log(
          'Sync error',
          error: error,
          stackTrace: stackTrace,
          name: 'sync',
        );
      case ConflictDetectedEvent(:final conflict, :final strategy):
        dev.log(
          'Conflict: ${conflict.kind}/${conflict.entityId} [$strategy]',
          name: 'sync.conflict',
        );
      case SyncCompleted(:final took, :final stats):
        dev.log(
          'Sync done in ${took.inMilliseconds}ms: $stats',
          name: 'sync',
        );
      default:
        dev.log('$event', name: 'sync');
    }
  });
}
```

---

## Exception Hierarchy

All sync exceptions inherit the sealed class `SyncException`. Use pattern matching for handling:

```dart
try {
  await engine.sync();
} on MaxRetriesExceededException catch (e) {
  // Only with retryTransportErrorsInEngine: true
  showSnackBar('Server unavailable. Try again later.');
} on NetworkException catch (e) {
  // Network error
  showSnackBar('No network connection');
} on TransportException catch (e) {
  // HTTP error
  showSnackBar('Server error: ${e.statusCode}');
} on DatabaseException catch (e) {
  // Database error
  showSnackBar('Database error');
} on SyncOperationException catch (e) {
  // General sync error
  showSnackBar('Sync error: ${e.message}');
}
```

A conflict does not throw: one that stays unresolved keeps its operation
queued and is reported as a `ConflictUnresolvedEvent`, and
`engine.getUnresolvedConflicts()` lists the ones that wait for a decision.

---

## Full Example: Collaborative Task App

```dart
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

// 1. Configure SyncEngine with advanced settings
final todoSync = SyncableTable<Todo>(
  kind: 'todos',
  table: database.todos,
  fromJson: Todo.fromJson,
  toJson: (t) => t.toJson(),
  toInsertable: (t) => t.toInsertable(),
);

final engine = SyncEngine(
  db: database,
  transport: apiTransport,
  tables: [
    todoSync,
    SyncableTable<Comment>(
      kind: 'comments',
      table: database.comments,
      fromJson: Comment.fromJson,
      toJson: (c) => c.toJson(),
      toInsertable: (c) => c.toInsertable(),
    ),
  ],
  config: SyncConfig(
    // Smart merge by default
    conflictStrategy: ConflictStrategy.autoPreserve,
    // The engine's retry of a failed send (with pushOnEnqueue)
    pushOnEnqueue: true,
    backoffMin: const Duration(seconds: 1),
    backoffMax: const Duration(minutes: 2),
    // Conflicts
    maxConflictRetries: 3,
    conflictRetryDelay: const Duration(milliseconds: 500),
    // Full resync every 3 days
    fullResyncInterval: const Duration(days: 3),
  ),
  tableConflictConfigs: {
    // Comments are not collaboratively edited -- server is always right
    'comments': const TableConflictConfig(
      strategy: ConflictStrategy.serverWins,
    ),
  },
);

// 2. Subscribe to events
engine.events.listen((event) {
  switch (event) {
    case ConflictDetectedEvent(:final conflict, :final strategy):
      debugPrint('Conflict ${conflict.kind}/${conflict.entityId}: $strategy');
    case SyncCompleted(:final stats):
      if (stats != null && stats.conflicts > 0) {
        debugPrint('Resolved ${stats.conflictsResolved}/${stats.conflicts} '
            'conflicts');
      }
    case SyncErrorEvent(:final error):
      debugPrint('Sync error: $error');
    default:
      break;
  }
});

// 3. Start auto-sync
engine.startAuto(interval: const Duration(minutes: 5));

// 4. Update a todo: the row and its operation in one transaction,
// the changed fields worked out from the JSON of both
Future<void> updateTodoTitle(Todo todo, String newTitle) async {
  final updated = todo.copyWith(title: newTitle);
  await database.syncWriter().forTable(todoSync).replaceAndEnqueueDiff(
    before: todo,
    after: updated,
    baseUpdatedAt: todo.updatedAt,
  );
}

// 5. Sync with error handling
Future<void> syncWithErrorHandling() async {
  try {
    final stats = await engine.sync();
    if (stats.conflicts > 0) {
      debugPrint('Conflicts: ${stats.conflicts}, '
          'resolved: ${stats.conflictsResolved}');
    }
  } on NetworkException {
    // Retry later
  } on SyncException catch (e) {
    debugPrint('Sync error: $e');
  }
}

// 6. Don't forget to release resources
engine.dispose();
```

---

## Protection Against Concurrent Calls

`SyncEngine` runs one sync per kind at a time. A call for a kind whose run is under way joins it when that run does what the call asks, and gets the same result. Otherwise it waits for the run and then does what it did not cover (a pull after a push-only run). Different kinds run in parallel, and a call that meets a full resync joins it. See [Runs, and Which Ones Are Joined](./sync-engine.md#runs-and-which-ones-are-joined).

```dart
// Both calls share the same result
final future1 = engine.sync();
final future2 = engine.sync();
// future1 == future2 by result
```

This protects against duplicate push/pull operations when `sync()` is called from multiple sources (automatic timer, UI button, push notification).
