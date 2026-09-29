---
sidebar_position: 6
---

# Conflict Resolution

Conflicts are inevitable in offline-first systems. Two devices edit the same record, both go online, and the server has to figure out whose version wins. This library handles conflicts **on the client side** with six ready-to-use strategies — no backend merge logic required.

This guide covers how to choose a strategy, implement it, and handle edge cases.

## How Conflicts Happen

A conflict occurs when a record was modified both locally and on the server since the last sync.

```
Timeline:
  t0  Client pulls record {id: "1", title: "Buy milk", updatedAt: t0}
  t1  Client edits locally → {title: "Buy oat milk"} + enqueue with baseUpdatedAt: t0
  t2  Another device pushes → server now has {title: "Buy almond milk", updatedAt: t2}
  t3  First client calls sync() → pushes {title: "Buy oat milk", _baseUpdatedAt: t0}
  t4  Server sees _baseUpdatedAt (t0) < current updatedAt (t2) → responds 409
```

What happens after 409:

```
1. Client → PUT /items/1  {data, _baseUpdatedAt: t0}
2. Server compares _baseUpdatedAt with its current updatedAt
3. t0 < t2 → 409 + {current: {title: "Buy almond milk", updatedAt: t2}}
4. Client receives 409, invokes the chosen ConflictStrategy
5. Strategy produces a ConflictResolution (accept server, client, merge, defer, discard)
6. If resolution requires a write → Client sends PUT with X-Force-Update: true
7. Server accepts the force-update (or rejects if business rules are violated)
```

The server always has the final say — it can reject a force-update. But you don't write merge logic on the backend — just detect the conflict (`409`) and validate the result.

### When There Is Nothing to Decide

Two devices often make the **same** change: both tick a todo, both fix the
same typo, both delete the row. The second push still meets a `409` — its
base is the version before the first device's write — but the server already
holds everything it would send. Such a conflict **settles itself**, before
the strategy or the resolver is asked:

- an edit settles when every field it changed (`UpsertOp.changedFields`; every
  field of its row when it names none) holds the same value on the server.
  The version (`updated_at`), `created_at` and the id never count; the
  fields in `SyncConfig.stampFields` — `{'device_id'}`, say: who wrote it,
  not what it says — do not count either for an edit that names no fields;
- a delete settles when the server's row is a tombstone.

Nothing is sent and nobody is asked, whatever the strategy: the operation is
acknowledged and the row becomes the server's — with any field the other
device changed besides, which this edit had nothing to say about. The run
counts the conflict and its resolution (`SyncStats.conflicts`,
`conflictsResolved`); `ConflictResolvedEvent` has `resolution: AcceptServer()`
and `alreadyOnServer: true`, so a log can say "the same on both sides" rather
than "the other device's version was kept". An edit queued behind it goes out
on the server's version, as after any resolution.

What still asks: a field this edit changed that holds another value on the
server (without the version the edit was based on, "both changed it" cannot
be told from "only this device did"), and an edit of a row the server has
deleted — whatever its fields say. Before, a `manual` app put the same-change
conflict before the user with nothing different anywhere (QA N22), and
`autoPreserve` merged it and forced the identical row onto the server.

## Choosing a Strategy

### Decision Tree

```mermaid
flowchart TD
    A[What kind of data?] --> B{User-generated content?}
    B -->|Yes| C{Multiple users edit same record?}
    C -->|Yes| D{Users should resolve manually?}
    D -->|Yes| manual[manual]
    D -->|No| autoPreserve1[autoPreserve]
    C -->|No| autoPreserve2[autoPreserve]
    B -->|No| E{Device-local settings?}
    E -->|Yes| clientWins[clientWins]
    E -->|No| F{Server-authoritative data?}
    F -->|Yes| serverWins[serverWins]
    F -->|No| G{Need custom business logic?}
    G -->|Yes| merge[merge]
    G -->|No| lastWriteWins[lastWriteWins]
```

### Quick Reference

| Strategy | Best for | Risk |
|----------|----------|------|
| `autoPreserve` | Multi-user editing, forms, CRM | None if `changedFields` is tracked correctly |
| `serverWins` | Server-authoritative data, prices, permissions | Local changes are silently discarded |
| `clientWins` | Device settings, user preferences | Other clients' changes are overwritten |
| `lastWriteWins` | Simple apps, single-user multi-device | Depends on clock accuracy |
| `merge` | Domain-specific logic, calculated fields | You must handle all edge cases yourself |
| `manual` | Collaborative editing, critical data | Requires UI, user must act |

### By App Type

| App type | Recommended | Why |
|----------|------------|-----|
| Notes / todo app | `autoPreserve` | Users edit different fields; merge preserves both |
| CRM / forms | `autoPreserve` + `changedFields` | Sales reps edit different sections of a contact |
| Settings sync | `clientWins` | User's device preferences should always win |
| E-commerce catalog | `serverWins` | Prices and stock come from the server |
| Collaborative documents | `manual` | Users should see diffs and choose |
| Health / mood tracker | `autoPreserve` | Personal data, rarely conflicts |
| Analytics events | `serverWins` | Append-only, conflicts are rare |

## Strategies in Practice

### autoPreserve — Smart Merge (Default)

The recommended strategy for most apps. Merges local and server data field by field, preserving changes from both sides.

```dart
final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: [todoSync],
  config: SyncConfig(
    conflictStrategy: ConflictStrategy.autoPreserve,
  ),
);
```

How the merge works:

```
Local data:    {title: "Buy oat milk", priority: 1}
changedFields: {title}

Server data:   {title: "Buy almond milk", priority: 5, tags: ["grocery"]}

autoPreserve starts with server data, then applies only changedFields from local:

Result:        {title: "Buy oat milk", priority: 5, tags: ["grocery"]}
               ↑ local (in changedFields)  ↑ server       ↑ server
```

Merge rules:
1. Start with server data as the base
2. Apply local changes — **only** fields listed in `changedFields`
3. If `changedFields` is null — apply ALL non-system local fields (behaves like `clientWins`); an empty set applies none
4. Lists are merged (union, no duplicates)
5. Nested objects are merged recursively
6. System fields (`id`, `updatedAt`, `deletedAt`) always come from the server — so an edit merged into a row the server deleted stays deleted ([An edit against a tombstone](#an-edit-against-a-tombstone)). `MergeInfo.serverFields` names the server fields that differ from the local ones, system fields included.

**Key rule:** Always pass `changedFields` when updating. Without it, `autoPreserve` applies all local fields, which may overwrite server changes you didn't intend to touch.

```dart
// Good — precise merge, only title and notes overwrite server
await writer.replaceAndEnqueue(
  updated,
  baseUpdatedAt: existing.updatedAt,
  changedFields: {'title', 'notes'},
);

// Also good — changedFields computed automatically by comparing before/after
await writer.replaceAndEnqueueDiff(
  before: existing,
  after: updated,
  baseUpdatedAt: existing.updatedAt,
);

// Bad — no changedFields, ALL local fields overwrite server
await writer.replaceAndEnqueue(
  updated,
  baseUpdatedAt: existing.updatedAt,
);
```

### serverWins — Server is Truth

The simplest strategy. On conflict, the server version replaces local data. The local operation is dropped from the outbox.

```dart
config: SyncConfig(
  conflictStrategy: ConflictStrategy.serverWins,
),
```

```
Local:  {title: "My edit", priority: 1}
Server: {title: "Admin edit", priority: 5}
Result: {title: "Admin edit", priority: 5}  ← server data applied to local DB
```

Use when:
- Data is managed by admins or backend systems
- Local edits are "suggestions" that can be discarded
- You want zero complexity

Risk: **User's changes are silently lost.** Consider showing a notification when this happens (listen for `ConflictResolvedEvent`).

### clientWins — User is Always Right

Local data overwrites the server via force-update. No merge, no questions asked.

```dart
config: SyncConfig(
  conflictStrategy: ConflictStrategy.clientWins,
),
```

```
Local:  {theme: "dark", fontSize: 16}
Server: {theme: "light", fontSize: 14}
Result: {theme: "dark", fontSize: 16}  ← force-pushed to server
```

Use when:
- Device-specific settings (theme, layout, notifications)
- User preferences that shouldn't sync from other devices

Risk: **Other clients' changes are overwritten.** Only use for data that is inherently per-device.

### lastWriteWins — Timestamp Decides

Compares timestamps. The newer version wins — either local is force-pushed or server data is accepted.

```dart
config: SyncConfig(
  conflictStrategy: ConflictStrategy.lastWriteWins,
),
```

```
Local:  {title: "Edit at 14:05", updatedAt: 2025-01-15T14:05:00Z}
Server: {title: "Edit at 14:03", updatedAt: 2025-01-15T14:03:00Z}
Result: {title: "Edit at 14:05"}  ← local wins (14:05 > 14:03)
```

The comparison uses `conflict.localTimestamp` (from `DateTime.now()` at enqueue time) vs `conflict.serverTimestamp` (server's `updatedAt`). The winner depends solely on these two timestamps — no field-level merging happens. A table whose records carry their own edit time — a field every device writes and the server stores as it is sent — can decide by it instead: `TableConflictConfig(strategy: ConflictStrategy.lastWriteWins, timestampField: 'edited_at')` compares `localData['edited_at']` with `serverData['edited_at']`, and falls back to the two times when either side has none.

Use when:
- Single-user, multi-device (phone + tablet)
- Simple apps where "most recent edit" is good enough

Risk: **Clock skew.** If one device has an incorrect clock, it always wins (or always loses). The server sets `updatedAt`, so the risk only applies to local timestamps before the first push.

### merge — Custom Logic

Provide a synchronous function that receives both data maps and returns the merged result.

```dart
config: SyncConfig(
  conflictStrategy: ConflictStrategy.merge,
  mergeFunction: (local, server) {
    // Custom: keep server title, sum quantities
    return {
      ...server,
      'quantity': (local['quantity'] as int) + (server['quantity'] as int),
    };
  },
),
```

The typedef:

```dart
typedef MergeFunction = Map<String, Object?> Function(
  Map<String, Object?> local,
  Map<String, Object?> server,
);
```

Built-in helpers in `ConflictUtils`:

```dart
// Local non-null fields override server (flat, nulls are skipped)
ConflictUtils.defaultMerge(local, server);

// Recursive merge for nested objects
ConflictUtils.deepMerge(local, server);

// Smart merge respecting changedFields
final result = ConflictUtils.preservingMerge(
  local, server,
  changedFields: {'title', 'notes'},
);
// result.data         — merged Map
// result.localFields  — Set<String> of fields taken from local
// result.serverFields — Set<String> of fields taken from server
```

### manual — User Decides

The most powerful strategy. An async callback receives the `Conflict` object and returns a `ConflictResolution`.

```dart
config: SyncConfig(
  conflictStrategy: ConflictStrategy.manual,
  conflictResolver: (conflict) async {
    final choice = await showConflictDialog(
      localData: conflict.localData,
      serverData: conflict.serverData,
      entityKind: conflict.kind,
      entityId: conflict.entityId,
      changedFields: conflict.changedFields,
    );

    return switch (choice) {
      'keep_mine'   => AcceptClient(),
      'keep_theirs' => AcceptServer(),
      'merge'       => AcceptMerged(mergedData, mergeInfo: MergeInfo(
                          localFields: {'title'},
                          serverFields: {'priority'},
                        )),
      'later'       => DeferResolution(),
      _             => DiscardOperation(),
    };
  },
),
```

The `Conflict` object:

| Field | Type | Description |
|-------|------|-------------|
| `kind` | `String` | Entity kind (e.g., `'todos'`) |
| `entityId` | `String` | Record ID |
| `opId` | `String` | Outbox operation ID |
| `localData` | `Map<String, Object?>` | Local version of the record |
| `serverData` | `Map<String, Object?>` | Current server version |
| `localTimestamp` | `DateTime` | When the client made the change |
| `serverTimestamp` | `DateTime` | Server's `updatedAt` |
| `serverVersion` | `String?` | ETag or version string (if provided) |
| `changedFields` | `Set<String>?` | Fields the client changed |

Resolution options:

| Resolution | What happens |
|------------|-------------|
| `AcceptServer()` | Discard local changes, apply server version to local DB |
| `AcceptClient()` | Force-push local version to server |
| `AcceptMerged(data)` | Force-push custom merged data; optionally pass `mergeInfo` |
| `DeferResolution()` | Keep in outbox, retry on next `sync()` |
| `DiscardOperation()` | Remove from outbox; the local row becomes the server's version the conflict reported. Nothing is sent |

A resolution writes into the local row only when no later operation of that row
is queued (an edit made while the conflicting one was being pushed). That
operation carries the outcome instead — it is re-based onto the server's version
— and its own write-back puts it into the row: a row with changes waiting shows
this device's version (see
[What a Row Shows](./sync-engine.md#what-a-row-shows)).

## Per-Table Configuration

Different data needs different strategies. Override per table via `tableConflictConfigs`:

```dart
final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: [todoSync, settingsSync, analyticsSync],
  config: SyncConfig(
    conflictStrategy: ConflictStrategy.autoPreserve,  // Global default
  ),
  tableConflictConfigs: {
    'user_settings': TableConflictConfig(
      strategy: ConflictStrategy.clientWins,
    ),
    'shared_documents': TableConflictConfig(
      strategy: ConflictStrategy.manual,
      resolver: (conflict) async => showDocConflictDialog(conflict),
    ),
    'analytics_events': TableConflictConfig(
      strategy: ConflictStrategy.serverWins,
    ),
  },
);
```

`TableConflictConfig` fields:

| Field | Type | Description |
|-------|------|-------------|
| `strategy` | `ConflictStrategy?` | Override global strategy |
| `resolver` | `ConflictResolver?` | Override global resolver (for `manual`) |
| `mergeFunction` | `MergeFunction?` | Override global merge (for `merge`) |
| `timestampField` | `String?` | For `lastWriteWins`: a field of the record that decides instead of the times — the side whose record holds the later value wins (read like a server timestamp). Either side without a readable value, or null (the default): the operation's time against the server's version |

Per-table config takes priority. Tables without an entry use the global `conflictStrategy`.

## Every Strategy in the Demo

The demo app syncs six kinds with one engine, each settling a conflict its own way — one table per
strategy — and its sync log tells, for every conflict, which strategy settled it and, field by field,
whose value won and why. Each is a case you can run ([Cases](./cases.md)):

| Kind | Strategy | Configured as | Case | The sync log says |
|---|---|---|---|---|
| `todos` | `manual` | `conflictResolver`: the dialog | [C1](./cases.md#c1-manual-the-todos-ask-you) | your answer, and every field it took |
| `notes` | `manual` + an automatic resolver | `preservingMerge`, an edit beats a delete | [C2](./cases.md#c2-autopreserve-the-notes-merge-by-themselves) | "title: yours", "body: server" |
| `tags` | `serverWins` | `TableConflictConfig(strategy: serverWins)` | [C3](./cases.md#c3-serverwins-the-tags-the-server-keeps) | "you changed it here, but serverWins keeps the server's" |
| `preferences` | `clientWins` | `TableConflictConfig(strategy: clientWins)` | [C4](./cases.md#c4-clientwins-this-devices-preferences) | the other device's changes "overwritten — the price of this strategy" |
| `progress` | `lastWriteWins` | `TableConflictConfig(strategy: lastWriteWins)` | [C5](./cases.md#c5-lastwritewins-a-reading-position-and-the-clocks) | both times, and which is later |
| `counters` | `merge` | `TableConflictConfig(strategy: merge, mergeFunction: mergeCounts)` | [C6](./cases.md#c6-merge-a-tally-both-devices-add-to) | "counts: merged" — every device's increments kept |

`counters` shows why `merge` exists: a tally each device adds to keeps a slot per device, and the
merge function keeps every slot's higher count —

```dart
Map<String, Object?> mergeCounts(
  Map<String, Object?> local,
  Map<String, Object?> server,
) {
  final mine = slotsOf(local['counts']);
  final theirs = slotsOf(server['counts']);
  return {
    ...server,
    'counts': {
      for (final device in {...theirs.keys, ...mine.keys})
        device: math.max(mine[device] ?? 0, theirs[device] ?? 0),
    },
  };
}
```

— where `serverWins` would drop this device's increment, `clientWins` the other device's, and
`lastWriteWins` one of the two by the clocks.

## Building Conflict Resolution UI

When using `manual` strategy, you need a UI for users to resolve conflicts.

### Diff View Pattern

Show the user what changed on each side:

```dart
Future<ConflictResolution> showConflictDialog(Conflict conflict) async {
  final local = conflict.localData;
  final server = conflict.serverData;

  // Find fields that differ
  final diffFields = <String>{};
  for (final key in {...local.keys, ...server.keys}) {
    if (local[key] != server[key]) {
      diffFields.add(key);
    }
  }

  final result = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      title: Text('Conflict in ${conflict.kind}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final field in diffFields)
            ListTile(
              title: Text(field),
              subtitle: Text('Yours: ${local[field]}\nServer: ${server[field]}'),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, 'mine'),
          child: const Text('Keep Mine'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'theirs'),
          child: const Text('Keep Theirs'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'later'),
          child: const Text('Decide Later'),
        ),
      ],
    ),
  );

  return switch (result) {
    'mine'   => AcceptClient(),
    'theirs' => AcceptServer(),
    'later'  => DeferResolution(),
    _        => DeferResolution(),
  };
}
```

### Silent Auto-Merge with Notification

For non-critical conflicts, resolve automatically but let the user know:

```dart
conflictResolver: (conflict) async {
  // Auto-merge using preservingMerge
  final result = ConflictUtils.preservingMerge(
    conflict.localData,
    conflict.serverData,
    changedFields: conflict.changedFields,
  );

  // Notify UI (e.g., via a stream or state management)
  _conflictNotifications.add(
    'Merged ${conflict.kind} "${conflict.entityId}": '
    '${result.localFields.length} local + '
    '${result.serverFields.length} server fields',
  );

  return AcceptMerged(
    result.data,
    mergeInfo: MergeInfo(
      localFields: result.localFields,
      serverFields: result.serverFields,
    ),
  );
},
```

### Defer and Retry

`DeferResolution()` keeps the operation in the outbox. On the next `sync()`, the push is attempted again, the server returns 409 again, and the resolver is called once more. Use this when:

- The user is in the middle of editing and shouldn't be interrupted
- The app is in the background and can't show a dialog
- You want to present all conflicts in a batch later

### Conflicts Across a Restart

A deferred conflict is written down with its operation (in
`sync_outbox_meta.last_error`), and so is one whose dialog was still open
when the app was closed: the push records the conflict before it asks the
resolver, and settling it removes the record. After a restart:

```dart
// Which rows wait for the user — with the server's row as it was then,
// enough for a "needs your decision" badge and a diff.
final waiting = await engine.getUnresolvedConflicts();

// Or per row, next to the rest of its sync state:
engine.watchOutboxEntry('todos', id).listen((entries) {
  final needsDecision = entries.any((e) => e.hasUnresolvedConflict);
});

// When the user is ready: push those kinds again. Each conflict is detected
// again against what the server has now, and your resolver is asked.
await engine.resumeConflicts();
```

`resumeConflicts()` needs the server; the stored server row is for showing
the conflict, not for resolving it — the server may have moved since.

## Monitoring Conflicts

### Events

Subscribe to conflict events for logging, analytics, or UI indicators:

```dart
engine.events.listen((event) {
  switch (event) {
    case ConflictDetectedEvent(:final conflict, :final strategy):
      log.info('Conflict detected: ${conflict.kind}/${conflict.entityId}, '
          'strategy: $strategy');

    case ConflictResolvedEvent(:final conflict, :final resolution, :final resultData):
      log.info('Resolved ${conflict.entityId}: ${resolution.runtimeType}');

    case ConflictUnresolvedEvent(:final conflict, :final reason):
      log.warning('Unresolved ${conflict.entityId}: $reason');

    case DataMergedEvent(:final kind, :final entityId, :final localFields, :final serverFields, :final mergedData):
      log.info('Merged $kind/$entityId: '
          '${localFields.length} local + ${serverFields.length} server fields, '
          '${mergedData.length} total keys');

    default:
      break;
  }
});
```

| Event | When |
|-------|------|
| `ConflictDetectedEvent` | Server returned 409, before resolution |
| `ConflictResolvedEvent` | Strategy produced a resolution |
| `ConflictUnresolvedEvent` | Resolution failed (e.g., resolver threw an exception) |
| `DataMergedEvent` | `autoPreserve` or `merge` produced a merged result |

### Stats

After each sync, check conflict counters:

```dart
final stats = await engine.sync();
if (stats.conflicts > 0) {
  log.info('Conflicts: ${stats.conflicts}, '
      'resolved: ${stats.conflictsResolved}, '
      'unresolved: ${stats.conflicts - stats.conflictsResolved}');
}
```

`SyncStats` conflict fields:

| Field | Type | Description |
|-------|------|-------------|
| `conflicts` | `int` | Total conflicts detected during this sync |
| `conflictsResolved` | `int` | Conflicts successfully resolved |

### Diagnosing High Conflict Rates

| Symptom | Likely cause | Fix |
|---------|-------------|-----|
| Conflicts on every sync | `baseUpdatedAt` not passed on update | Always pass `baseUpdatedAt` from the last-known record |
| Same field conflicts repeatedly | Multiple users editing the same field concurrently | Use `autoPreserve` with `changedFields` to merge non-overlapping edits |
| Conflicts after app re-install | Cursors reset, full re-pull causes mismatches | Use `fullResync()` for a clean re-sync |
| Conflicts on newly created records | Duplicate IDs across devices | Use UUID v4 for IDs |
| Cascading conflicts (resolved → 409 again) | Another client pushed between resolution and force-push | Increase `maxConflictRetries` |

## Edge Cases and Pitfalls

### Always Pass baseUpdatedAt on Updates

Without `baseUpdatedAt`, the server can't detect conflicts — every push succeeds, silently overwriting other clients' changes:

```dart
// Bad — server has no way to detect a conflict
await db.enqueue(UpsertOp.create(
  kind: 'todo',
  id: todo.id,
  payloadJson: todo.toJson(),
));

// Good — server compares baseUpdatedAt with its current updatedAt
await db.enqueue(UpsertOp.create(
  kind: 'todo',
  id: todo.id,
  payloadJson: todo.toJson(),
  baseUpdatedAt: todo.updatedAt,
  changedFields: {'title'},
));
```

Note: `baseUpdatedAt` is only needed for **updates**. For new records (creates), omit it — there's nothing to conflict with.

### Cascading Conflicts and Retries

A force-push can trigger another 409 if a third client pushed in between:

```
Client A pushes → 409 → resolves → force-push → 409 again (Client C pushed)
```

The library retries automatically up to `maxConflictRetries` (default: 3). Each retry re-fetches the current server state and re-runs the strategy:

```dart
config: SyncConfig(
  maxConflictRetries: 5,
  conflictRetryDelay: Duration(milliseconds: 500),
),
```

If retries are exhausted, the operation stays in the outbox for the next `sync()`. You can also choose to skip stuck operations:

```dart
config: SyncConfig(
  skipConflictingOps: true,  // Skip and continue with other operations
),
```

### Clock Skew with lastWriteWins

Device clocks can differ by minutes or hours, and `lastWriteWins` decides by them. It compares two
times from two clocks:

- `Conflict.localTimestamp` — when the edit was made, **by the clock of the device that made it**:
  the operation's time in the outbox, which the writer stamps (`SyncWriter(clock:)`, the device's
  clock by default);
- `Conflict.serverTimestamp` — the server's time of its version (the `409`'s `serverTimestamp`, else
  the record's `updated_at`).

The server sets `updated_at` on every write, so the server side is reliable; the local side is not.
A device whose clock runs behind loses to an earlier edit made elsewhere; one whose clock runs ahead
wins with an edit that really came first. Two details move the local time further from "when the
user made this edit":

- an edit folded into an operation still waiting in the outbox (coalescing) keeps that operation's
  time — the time of the first edit;
- the outbox never goes backwards: an operation stamped before the latest queued one takes that one's
  time plus a millisecond.

**A clock corrected while an edit waits** does not change that edit's time: it keeps the stamp it was
queued with. An edit made 2 h ahead and sent after the clock was set right still wins against an
edit another device made in between (the demo's C5, "2 h ahead", then "on time" before Send now).
The engine neither re-stamps the operation when it sends it nor cuts its time to its own clock:
every version a push meets was written before the push, so a time cut to "now" wins the same
comparisons, and a time taken at the send would make every edit that waited offline win against
the newer edits it should lose to. Operations queued after the correction while the early one still
waits take its time plus a millisecond (the rule above), so they win the same way. Where that
matters, stamp edits with a clock the app keeps in step with the server — `SyncWriter(clock:)` — or
decide by a field of the record both devices write (`TableConflictConfig.timestampField`).

Use `lastWriteWins` where "most recent" is good enough and the clocks are trusted (a reading position,
a last-opened timestamp); inject a clock to test it (`SyncWriter(clock:)` for the stamps,
`SyncConfig(clock:)` for the engine's own times). The demo's case **C5** runs it with this device's
clock set 2 h behind or ahead — see [Cases](./cases.md#c5-lastwritewins-a-reading-position-and-the-clocks).

### An Edit Against a Tombstone

"Edited here, deleted elsewhere": the operation is an upsert, and the server
answers the conflict with its row — a tombstone, carrying `deleted_at`. The
`Conflict` says so: `isDelete` is false and `isServerDeleted` is true, with
`serverDeletedAt` when the timestamp is readable. (The mirror case, "deleted
here, edited elsewhere", has `isDelete` true; the merging strategies keep the
edit and drop the delete there.)

What each resolution does with it:

| Resolution | The row afterwards |
|---|---|
| `AcceptServer` (`serverWins`) | **Stays deleted.** The server's tombstone is written into the local row, the edit is dropped. |
| `AcceptClient` (`clientWins`) | **Revived** — when the pushed row carries `deleted_at: null` (or `deletedAt: null`), as a `toJson` that writes every column does. A row whose JSON leaves the field out is revived only by a server that replaces the whole row on a forced write; one that merges fields keeps the deletion. |
| `AcceptMerged` from `preservingMerge` (`autoPreserve`, the default) | **Stays deleted, with the edit inside.** System fields come from the server, `deleted_at` among them: the merge writes the edit's fields into the tombstone. Nothing is lost on the server, but nobody sees the edit. `MergeInfo.serverFields` (and `DataMergedEvent.serverFields`) name `deleted_at`, so a log or a notice can say what happened. |
| `AcceptMerged` from `ConflictUtils.defaultMerge` (`merge` without a `mergeFunction`) | **Stays deleted**: a local `null` never overrides a server value. |
| `lastWriteWins` | `AcceptClient` when the edit is newer than the server's version, else `AcceptServer`. |
| `DeferResolution` | The operation stays queued and conflicts again at the next sync. |
| `DiscardOperation` | **Stays deleted**: the operation is dropped and the server's tombstone is written into the local row. |

To let the edit win — "an edit beats a delete", the mirror of what the
merging strategies do for a delete — revive it in the merge:

```dart
conflictResolver: (conflict) async {
  final merged = ConflictUtils.preservingMerge(
    conflict.localData,
    conflict.serverData,
    changedFields: conflict.changedFields,
  );
  if (conflict.isServerDeleted && !conflict.isDelete) {
    // The edit brings the row back: everything the other device had, the
    // edit's fields on top, and no deletion (the key your JSON uses).
    return AcceptMerged({...merged.data, 'deleted_at': null});
  }
  return AcceptMerged(merged.data);
},
```

To let the deletion win, answer `AcceptServer()` — and tell the user, whose
edit is gone: "This was deleted on another device."

### Conflicts During Long Offline Periods

While offline, the user may edit a record multiple times. Edits no push has tried to send yet are one operation; once a push tried one (with `pushOnEnqueue`, the first failed attempt), later edits fold into a second one queued behind it. On sync:

1. Operations are pushed in order
2. The first push may conflict (server changed the record)
3. After resolution, subsequent pushes for the same record may also conflict
4. Each conflict goes through the strategy independently

Edits made while nothing is being pushed are one operation: `SyncWriter` folds an edit into the queued, not yet sent operation of the same record, which keeps the base version of the first edit — so the conflict is detected once, against the version the user started from, and its `changedFields` name every field the edits changed ([Coalescing](./sync-engine.md#coalescing-edits-of-one-row-are-one-operation)). An edit made while that operation is being pushed is a new one. The queue is dispatched one operation per record per batch, oldest first, and an operation queued behind a resolved conflict is re-based onto the resolution: its base becomes the resolved version, and its payload becomes the server's row with its own `changedFields` laid over it — so the fields the resolution decided (the other device's, or the server's) are not put back the way they were.

## What's Next

- **[Advanced Cache](./advanced-cache.md)** — full API reference for `ConflictService`, `ConflictResolver`, resolution types
- **[Testing](./testing.md)** — writing tests for each conflict strategy with mock transports
- **[Backend and Transport](./backend-transport.md)** — implementing 409 detection and `X-Force-Update` on the server
- **[Events and Exceptions](./events-exceptions.md)** — complete event type reference
