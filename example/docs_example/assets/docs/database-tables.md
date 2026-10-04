---
sidebar_position: 2
---
# Database and Tables

Guide to configuring a Drift database for synchronization:
system tables, user tables with `SyncColumns`, `SyncableTable` configuration,
and migrations.

---

## SyncDatabaseMixin

`SyncDatabaseMixin` is a mixin that adds all methods for working with the outbox
and sync cursors to your Drift database.

### Setup

Three required steps:

1. A `build.yaml` with modular generation and `store_date_time_values_as_text: true`
   (see [Quick Start](quick-start.md#installation)). By default drift stores a
   `DateTime` as whole seconds: the base version of every edit loses its
   fraction, never equals the server's version, and every edit is rejected as a
   conflict.
2. In the `@DriftDatabase` annotation, add `include` with the system tables file.
3. Add `with SyncDatabaseMixin` to the database class. `SyncEngine`, `SyncWriter`
   and `SyncRepository` take only such a database (`DB extends
   SyncDatabaseMixin`), and the one-liners such as `db.insertAndEnqueue(…)`
   exist only on it: a database without the mixin does not compile with them.

```dart
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import 'app_database.drift.dart';

@DriftDatabase(
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
  tables: [Todos, Categories],
)
class AppDatabase extends $AppDatabase with SyncDatabaseMixin {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 1;
}
```

> `sync_tables.drift` imports three tables from the package: `SyncOutbox`,
> `SyncOutboxMeta` and `SyncCursors`. `m.createAll()` creates them, with the
> outbox indexes, on a new database; a database that exists already needs a
> migration (see [Schema Migrations](#schema-migrations)).

Open one database per user. The outbox and the pull cursors belong to the
database and know no user: with one database for everyone, a change queued by
one user would be pushed with the next one's credentials, and the next one's
pull would start from the first one's cursors. Name the database after the
user (the demo opens one per device and user) and close it at sign-out. Then
let the library check it: `await db.claimSyncOwner(userId)` right after
opening claims the database for that user, and throws a
`DatabaseOwnerException` when another user claimed it first;
`SyncEngine(owner: userId)` checks the same before it sends anything. See
[Users](./sync-engine.md#users).

### SyncDatabaseMixin Methods

| Method | Signature | Description |
|---|---|---|
| `enqueue` | `Future<void> enqueue(Op op)` | Add an operation (upsert/delete) to the send queue, as one of its own: it is never folded into a queued one, and an `opId` that is queued already is replaced. An operation queued behind another of the same row takes that one's base; `ts` never goes backwards |
| `enqueueCoalescing` | `Future<String> enqueueCoalescing(Op op)` | Fold an upsert into the queued upsert of the same row when no push has taken it yet (what `SyncWriter` does); returns the id of the operation that holds the change |
| `takeOutbox` | `Future<List<Op>> takeOutbox({int limit = 100, Set<String>? kinds, int? maxTryCountExclusive, bool firstPerEntity = false})` | Get operations from the queue in the order they are sent — of `kinds` when given, stuck ones included unless `maxTryCountExclusive` is given; with `firstPerEntity`, only the first operation of each row, `limit` counting rows (what a push sends: one operation per row and pass). It does not mark them taken: a push loop of your own calls `markOutboxTaken` in the transaction it reads them in |
| `markOutboxTaken` | `Future<void> markOutboxTaken(Iterable<String> opIds, {DateTime? at})` | Record that a push handed these operations to its transport; no edit is folded into them from then on |
| `ackOutbox` | `Future<void> ackOutbox(Iterable<String> opIds)` | Acknowledge delivery — remove operations from the queue by `opId`, with their metadata |
| `getOutboxEntries` / `watchOutboxEntries` | `({Set<String>? kinds, Set<String>? ids, int stuckAt = 5})` | The queue as `OutboxEntry`s, for per-item sync states (`SyncEngine`'s versions add `nextAttemptAt`) |
| `queuedEntityIds` | `Future<Set<String>> queuedEntityIds(String kind, Iterable<String> ids, {Iterable<String> exceptOpIds})` | Which of these rows have operations queued — the rows a pull, a write-back or a resolution leaves alone |
| `getStuckOutbox` | `Future<List<Op>> getStuckOutbox({required int minTryCount, int? limit, Set<String>? kinds})` | Stuck operations, oldest first: all of them, or the oldest `limit` |
| `resetStuckOutbox` | `Future<int> resetStuckOutbox({required int minTryCount, Set<String>? kinds})` | A new retry budget for every stuck operation, in one statement; returns how many |
| `claimSyncOwner` | `Future<void> claimSyncOwner(String owner)` | Claim the database's sync for a user — a stable id — the first time, and check it every time after: a claim for anybody else throws a `DatabaseOwnerException` and changes nothing. An empty `owner` is an `ArgumentError` |
| `getSyncOwner` | `Future<String?> getSyncOwner()` | The user the database was claimed for, or null while nobody claimed it |
| `getCursor` | `Future<Cursor?> getCursor(String kind)` | Get the sync cursor for an entity type |
| `setCursor` | `Future<void> setCursor(String kind, Cursor cursor)` | Save a sync cursor |
| `purgeOutboxOlderThan` | `Future<int> purgeOutboxOlderThan(DateTime threshold, {Set<String>? kinds})` | Give up every queued operation with `ts <= threshold` — of `kinds` when given, of every engine's kinds otherwise — with its metadata; returns how many. Those edits never reach the server, while the local rows keep them and look synced: this is not routine cleanup. `dropStuckOperations()` gets rid of operations that keep failing and puts their rows back the way the server has them |
| `resetAllCursors` | `Future<void> resetAllCursors(Set<String> kinds)` | Reset cursors for the specified entity types |
| `clearSyncableTables` | `Future<void> clearSyncableTables(List<String> tableNames)` | Clear data from syncable tables |
| `ensureSyncIndexes` | `Future<void> ensureSyncIndexes()` | Create the three outbox indexes on a database that lacks them; safe to call at any time |
| `addOutboxCommittedListener` / `removeOutboxCommittedListener` | `(OnOutboxCommittedCallback listener)` | Hear of every operation a `SyncWriter` queues, after the commit. Every engine adds one for `pushOnEnqueue` and removes it on `dispose()`. The single `onOutboxCommitted` field is deprecated |

An app writes through a `SyncWriter` (`db.syncWriter().forTable(todoSync)`): it
writes the row and queues its operation in one transaction, folds an edit into
the queued upsert of the same row, and tells the listeners above, so that
`pushOnEnqueue` pushes it. `enqueue` is the low-level call under it, and
`takeOutbox` / `ackOutbox` are for a push loop of your own.

### Text a Device Can Read Back

Text must read back on every device as it was written. A `SyncWriter` holds
every string of an upsert's payload — and one in a list or a map inside it —
and the id of every operation it queues to three rules:

- **Valid UTF-16.** SQLite stores text as UTF-8, where half of a surrogate
  pair — a string cut by code units, through the middle of an emoji — has no
  form: this device and every other one read it back as U+FFFD, while the
  server keeps what it was sent, and the two differ until the row is next
  edited. Cut text by characters (`package:characters`), not with
  `substring`.
- **No NUL (U+0000), anywhere.** SQLite keeps one, but `package:sqlite3` on
  the web reads text back only up to it — `before\0after` is `before` in a
  browser and whole everywhere else, and an edit made there sends the cut
  text to the server. SQLite's text functions (`length`, `LIKE`, `substr`)
  stop at it too, and a server on Postgres cannot store it. Nobody types a
  NUL: it comes from a cut buffer or an import, which is where to strip
  control characters.
- **No byte order mark (U+FEFF) at the start.** Decoding UTF-8 drops a
  leading one on every device, while the server keeps it. Drop it where a
  file is decoded. One inside a text is a zero-width no-break space, and
  stays.

A write that breaks one is refused with an `ArgumentError` that names the
field (`title`, `tags[1]`, `meta.note`, or `id`) and the index, before
anything is written. An id read back otherwise would send its operation to
another record. `enqueue` takes what it is given. A row a pull brings is
stored as it comes: one holding a NUL is refused at its next edit through the
writer, until the app strips the NUL.

### Example: Adding an Operation to the Outbox

```dart
final db = AppDatabase(executor);

// Upsert operation
await db.enqueue(
  UpsertOp.create(
    kind: 'todos',
    id: 'todo-1',
    payloadJson: {'id': 'todo-1', 'title': 'Buy milk', 'completed': false},
    baseUpdatedAt: existingTodo.updatedAt, // null for a new record
    changedFields: {'title', 'completed'},
    // Optional overrides:
    opId: 'op-uuid-1',
    localTimestamp: DateTime.now().toUtc(),
  ),
);

// Delete operation
await db.enqueue(
  DeleteOp.create(
    kind: 'todos',
    id: 'todo-1',
    baseUpdatedAt: existingTodo.updatedAt,
    // Optional overrides:
    opId: 'op-uuid-2',
    localTimestamp: DateTime.now().toUtc(),
  ),
);
```

---

## SyncColumns Mixin

`SyncColumns` is a mixin for Drift tables that adds required
system synchronization fields.

### Fields

| Field | Type | Nullable | Description |
|---|---|---|---|
| `updatedAt` | `DateTimeColumn` | No | Last update time (UTC) |
| `deletedAt` | `DateTimeColumn` | Yes | Server deletion time (UTC), `null` if not deleted |
| `deletedAtLocal` | `DateTimeColumn` | Yes | Local deletion time for deferred cleanup |

### SynchronizableTable Interface

`SyncColumns` implements the `SynchronizableTable` marker interface,
which guarantees the presence of all three fields:

```dart
abstract interface class SynchronizableTable {
  DateTimeColumn get updatedAt;
  DateTimeColumn get deletedAt;
  DateTimeColumn get deletedAtLocal;
}
```

### Usage

```dart
@UseRowClass(Todo, generateInsertable: true)
class Todos extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get title => text()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}
```

The `Todos` table will have columns: `id`, `title`, `completed`, `updated_at`,
`deleted_at`, `deleted_at_local`. You only need to define your own
business fields — the system fields are added automatically via the mixin.

### Multiple Tables with SyncColumns

```dart
@UseRowClass(Todo, generateInsertable: true)
class Todos extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get title => text()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@UseRowClass(Category, generateInsertable: true)
class Categories extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get color => text().withDefault(const Constant('#000000'))();

  @override
  Set<Column> get primaryKey => {id};
}

@UseRowClass(Tag, generateInsertable: true)
class Tags extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get label => text()();

  @override
  Set<Column> get primaryKey => {id};
}
```

---

## System Tables

The library uses three system tables, included via `sync_tables.drift`.

### SyncOutbox

Queue of local operations waiting to be sent to the server.

| Column | SQL Type | Dart Type | Description |
|---|---|---|---|
| `op_id` | TEXT PK | `String` | Unique operation UUID (for idempotency) |
| `kind` | TEXT | `String` | Entity type (e.g., `'todos'`) |
| `entity_id` | TEXT | `String` | Entity ID |
| `op` | TEXT | `String` | Operation type: `'upsert'` or `'delete'` |
| `payload` | TEXT? | `String?` | JSON payload for upsert operations |
| `ts` | INTEGER | `int` | Dispatch order: the operation's `localTimestamp` (milliseconds UTC), or 1 ms past the latest queued operation's when that is later — it never goes backwards, whatever the device clock does |
| `try_count` | INTEGER | `int` | Failed attempts the operation is to blame for (default 0). No connection, timeouts, `401`/`403`, `408`/`425`/`429` and `5xx` are not counted; at `maxOutboxTryCount` it is stuck |
| `base_updated_at` | INTEGER? | `int?` | The server version the operation was based on, for conflict detection (microseconds UTC; milliseconds in rows written before 0.2.0). An operation queued behind another of the same row takes that one's base. NULL: a creation, or an unconditional delete |
| `changed_fields` | TEXT? | `String?` | JSON array of changed field names |

Indexes (declared on the table, so `m.createAll()` creates them):

| Index | Columns | Used by |
|---|---|---|
| `idx_sync_outbox_kind_ts` | `(kind, ts)` | taking the next batch of one kind, in dispatch order; `purgeOutboxOlderThan(kinds:)` |
| `idx_sync_outbox_ts` | `(ts)` | taking the next batch of several kinds or of any (a full resync: the engine's kinds, `kind` kept off the index), `purgeOutboxOlderThan` |
| `idx_sync_outbox_kind_entity` | `(kind, entity_id)` | finding and re-basing the ops still queued for a pushed entity |

The engine reads the queue once per batch and updates it once per pushed
operation. Without the indexes each of those statements scans and sorts the
whole queue, so draining N operations costs N².

A database created before 0.2.1 has the table without them. Nothing to
migrate: they are declared `CREATE INDEX IF NOT EXISTS`, and `SyncEngine`
creates them before its first sync. If you verify the schema after your
migrations (`validateDatabaseSchema`), create them in `onUpgrade` — see
[Migration](migration.md#outbox-indexes-021).

Table definition (`outbox.dart`):

```dart
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_sync_outbox_kind_ts '
  'ON sync_outbox (kind, ts)',
)
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_sync_outbox_ts ON sync_outbox (ts)',
)
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_sync_outbox_kind_entity '
  'ON sync_outbox (kind, entity_id)',
)
@UseRowClass(SyncOutboxData)
class SyncOutbox extends Table {
  TextColumn get opId => text()();
  TextColumn get kind => text()();
  TextColumn get entityId => text()();
  TextColumn get op => text()();
  TextColumn get payload => text().nullable()();
  IntColumn get ts => integer()();
  IntColumn get tryCount => integer().withDefault(const Constant(0))();
  IntColumn get baseUpdatedAt => integer().nullable()();
  TextColumn get changedFields => text().nullable()();

  @override
  Set<Column> get primaryKey => {opId};

  @override
  String get tableName => 'sync_outbox';
}
```

### SyncOutboxMeta

What the engine records about each queued operation besides the operation. A
row goes with its operation (`ackOutbox`, `purgeOutboxOlderThan`).

| Column | SQL Type | Dart Type | Description |
|---|---|---|---|
| `op_id` | TEXT PK | `String` | The operation (`sync_outbox.op_id`) |
| `last_tried_at` | INTEGER? | `int?` | When a push last handed the operation to its transport, or it last failed (milliseconds UTC). NULL: queued by a `SyncWriter` and not taken yet, so a later edit of the row can still be folded into it |
| `last_error` | TEXT? | `String?` | The last failure. While a conflict waits for a decision: `Unresolved conflict: ` and the server's row as JSON (`getUnresolvedConflicts`) |

The metadata is best effort: without this table the engine still syncs, but
no edit is folded, no failure or unresolved conflict is recorded, and
`getOutboxEntries` / `watchOutboxEntries` fail.

### SyncCursors

Stores the last synchronization position (cursor-based pagination).

| Column | SQL Type | Dart Type | Description |
|---|---|---|---|
| `kind` | TEXT PK | `String` | Entity type |
| `ts` | INTEGER | `int` | Version (`updated_at`) of the last row pulled, microseconds UTC (milliseconds in rows written before 0.2.2) |
| `last_id` | TEXT | `String` | ID of the last item (for resolving collisions with identical ts) |

Besides one row per kind, it holds `__full_resync__` (when the last full
resync finished), while one runs `__full_resync_in_progress__`, and once the
database is claimed `__owner__`, the user it is synced for in `last_id`
(`claimSyncOwner`) — all three `CursorKinds`. A wipe that hands the database to
another user deletes every row here, the claim with the cursors.

Table definition (`cursors.dart`):

```dart
@UseRowClass(SyncCursorData)
class SyncCursors extends Table {
  TextColumn get kind => text()();
  IntColumn get ts => integer()();
  TextColumn get lastId => text()();

  @override
  Set<Column> get primaryKey => {kind};

  @override
  String get tableName => 'sync_cursors';
}
```

### Cursor — Cursor Model

```dart
class Cursor {
  const Cursor({required this.ts, required this.lastId});

  final DateTime ts;
  final String lastId;
}
```

The cursor stores a `(ts, lastId)` pair for stable pagination during pull.
This allows correct handling of situations where multiple records
have the same `updatedAt`.

---

## Op — Outbox Operations

`Op` is a sealed class describing an outbox operation. Two subtypes:

### UpsertOp

Creating or updating an entity:

```dart
class UpsertOp extends Op {
  final Map<String, Object?> payloadJson;  // JSON to send to the server
  final DateTime? baseUpdatedAt;           // null = new record
  final Set<String>? changedFields;        // null = all fields changed

  bool get isNewRecord => baseUpdatedAt == null;
}
```

### DeleteOp

Deleting an entity:

```dart
class DeleteOp extends Op {
  final DateTime? baseUpdatedAt;  // Timestamp of data from server
}
```

### Common Op Fields

| Field | Type | Description |
|---|---|---|
| `opId` | `String` | UUID for idempotency |
| `kind` | `String` | Entity type |
| `id` | `String` | Entity ID |
| `localTimestamp` | `DateTime` | Operation creation time |

---

## `SyncableTable<T>` — Syncable Table Configuration

`SyncableTable<T>` is a configuration that links a Drift table
to the server. Registered in `SyncEngine`.

### Constructor Parameters

```dart
class SyncableTable<T> {
  const SyncableTable({
    required this.kind,
    required this.table,
    required this.fromJson,
    required this.toJson,
    this.toInsertable,
    this.getId,
    this.getUpdatedAt,
  });
}
```

| Parameter | Type | Required | Description |
|---|---|---|---|
| `kind` | `String` | Yes | Entity name on the server (e.g., `'todos'`) |
| `table` | `TableInfo<Table, T>` | Yes | Drift table |
| `fromJson` | `T Function(Map<String, dynamic>)` | Yes | Create an object from server JSON |
| `toJson` | `Map<String, dynamic> Function(T)` | Yes | Serialize an object to JSON for the server |
| `toInsertable` | `Insertable<T> Function(T)?` | No | Convert entity to `Insertable` for DB writes |
| `getId` | `String Function(T)?` | No | Get entity ID. Without it, the id is read from `toJson(entity)` under `id`, `ID` or `uuid`. An empty id is a `StateError` |
| `getUpdatedAt` | `DateTime Function(T)?` | No | Get `updatedAt`. Without it, from `toJson(entity)` under `updatedAt` or `updated_at` |

### Which Column Holds the Entity Id

The engine keys operations on the entity id (`getId`) and finds a table's rows
by it through `SyncableTable.entityIdColumn`: the single primary-key column
when the table has one, otherwise the column named `id`. A table keyed on
several columns (`primaryKey => {userId, id}`) needs that `id` column. Without
one, the engine cannot pick a row out:

- `dropStuckOperations` keeps the local row of a creation the server never
  got, and reports a `DatabaseException` that names the table;
- `fullResync(clearData: true)` clears the table whole, unsent edits included;
- a pull stores the tombstones of rows this device never had.

The id is made on the device (a UUID), before the first write. An empty one is
a server-assigned id that is not assigned yet, which the engine cannot follow:
`SyncableTable.idOf` throws a `StateError` for it — `getId`'s too — and the
writes that take an entity (`insertAndEnqueue`, `replaceAndEnqueue`,
`replaceAndEnqueueDiff`) read the id before their transaction, so nothing is
written. An operation you build yourself (`db.enqueue`, `writeAndEnqueueOp`) is
not checked.

### When toInsertable Is Needed

If the data model `T` does not implement `Insertable<T>`, you must provide
`toInsertable`. Typical case — using `@UseRowClass(T, generateInsertable: true)`:

```dart
SyncableTable<Todo>(
  kind: 'todos',
  table: db.todos,
  fromJson: Todo.fromJson,
  toJson: (t) => t.toJson(),
  toInsertable: (t) => t.toInsertable(), // Drift-generated method
)
```

If `T` implements `Insertable<T>` directly, `toInsertable` can be omitted —
the `getInsertable()` method will cast `entity as Insertable<T>`:

```dart
Insertable<T> getInsertable(T entity) {
  if (toInsertable != null) {
    return toInsertable!(entity);
  }
  return entity as Insertable<T>;
}
```

### A Column Only the Device Fills

A server row is written whole — every column `toInsertable` maps, nulls
included — so that what the server set back to null, `deleted_at` of a row
brought back among them, is null here too. A column the server never sends,
such as a draft or the path of a cached file, is null in the entity `fromJson`
makes of a server row, and every pull, every push's answer and the weekly full
resync write that null over it. Leave such a column out of `toInsertable`, and
no server row writes it:

```dart
SyncableTable<Note>(
  kind: 'notes',
  table: db.notes,
  fromJson: Note.fromJson,
  toJson: (n) => n.toJson()..remove('localNote'), // the server never sees it
  toInsertable: (n) =>
      n.toCompanion(false).copyWith(localNote: const Value.absent()),
)
```

`SyncWriter` writes rows through the same `toInsertable`, so the device writes
that column itself, with an update of its own, which queues nothing.
`insertAndEnqueue` leaves it at its default, and `replaceAndEnqueue` leaves it
as it is — unless it has a SQL default (`withDefault`), which drift's `replace`
writes into every column it is not given: give such a column no SQL default.
Or keep what only the device knows in a table of its own, keyed by the row's
id: no server row and no `fullResync(clearData: true)` touches it.

### Custom getId / getUpdatedAt

By default, the library reads the id and the version from what `toJson`
returns (`db.table.syncTable(...)` asks for both functions). If your model
uses different names:

```dart
SyncableTable<Note>(
  kind: 'notes',
  table: db.notes,
  fromJson: Note.fromJson,
  toJson: (n) => n.toJson(),
  toInsertable: (n) => n.toInsertable(),
  getId: (n) => n.noteUuid,       // Custom ID field name
  getUpdatedAt: (n) => n.modifiedAt, // Custom timestamp field name
)
```

---

## JSON and List Columns

SQLite has no JSON or array column type. A map or a list is stored as JSON
text in a `TextColumn`, and a drift `TypeConverter` maps it to and from Dart.
That converter runs on every read and on every write. With the data class
drift generates it also runs on both sync paths: a pulled row goes through its
`fromJson`, and a pushed one through its `toJson`. With a row class of your
own (`@UseRowClass`) the sync paths go through that class's `fromJson` /
`toJson`, and the two rules below are theirs to keep too. Two rules keep sync
correct: null stays NULL, and a converter throws on data it does not map.

### Converters

The `drift_helpers` package in this repository has four. It is not on
pub.dev: depend on it through git, with `path: packages/drift_helpers`.

| Converter | Dart type | Stored as |
|---|---|---|
| `JsonConverter` | `Map<String, Object?>` | a JSON object |
| `JsonListConverter` | `List<Map<String, Object?>>` | a JSON array of objects |
| `IntListConverter` | `List<int>` | a JSON array of integers |
| `StringListConverter` | `List<String>` | a JSON array of strings |

```dart
class Notes extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get tags => text()
      .map(const StringListConverter())
      .withDefault(const Constant('[]'))();
  TextColumn get extra => text().map(const JsonConverter()).nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
```

drift can do the same without the package. `TypeConverter.json2` is enough:

```dart
final jsonObject = TypeConverter.json2<Map<String, Object?>>(
  fromJson: (json) => json! as Map<String, Object?>,
);
final jsonObjects = TypeConverter.json2<List<Map<String, Object?>>>(
  fromJson: (json) => List<Map<String, Object?>>.from(json! as List),
);
final intList = TypeConverter.json2<List<int>>(
  fromJson: (json) => List<int>.from(json! as List),
);
final stringList = TypeConverter.json2<List<String>>(
  fromJson: (json) => List<String>.from(json! as List),
);
```

For a typed model (json_serializable, freezed), give it a converter that
uses its own `fromJson` / `toJson`:

```dart
class Preferences {
  // fields, fromJson, toJson ...

  static final converter = TypeConverter.json2<Preferences>(
    fromJson: (json) => Preferences.fromJson(json! as Map<String, Object?>),
    toJson: (preferences) => preferences.toJson(),
  );
}

TextColumn get preferences => text().map(Preferences.converter).nullable()();
```

Both kinds are `JsonTypeConverter2`s. The generated `toJson` therefore sends
the object or array itself, not a string of JSON. drift's deprecated
`TypeConverter.json` encodes twice.

The package's converters differ from `json2` in three ways. They are `const`.
They check every element. Their messages name the converter and the element,
never the column's content. `json2` passes on `jsonDecode`'s
`FormatException`, which quotes the text, or a `TypeError` from the cast.

### Nullable Columns

Use a converter whose Dart and SQL types are both non-nullable, and put
`.nullable()` on the column. drift_dev then wraps the converter in
`JsonTypeConverter2.asNullable`, which maps null to SQL NULL and to JSON null
in both directions. The converter itself only ever sees values. Without
`.nullable()` the column is NOT NULL, and a null in a pulled row is an error.

A converter with a nullable SQL type (`TypeConverter<Map?, String?>`) cannot
map a NOT NULL column: drift_dev refuses it. On a nullable column it has to
handle null itself.

### Null Stays NULL

Never turn null into `{}` or `[]` (or back). `replaceAndEnqueueDiff` finds
the fields an edit changed by comparing `toJson` of the row before and after.
Suppose a null was stored as `'{}'`. A `before` read back from the database
then says `{}`, where the app's own `after` still says null. The edit lists
that field in `changedFields`, although nobody touched it. In a conflict,
`autoPreserve` keeps the local value of every field in `changedFields`
([Advanced Cache](advanced-cache.md)), so this one overwrites whatever the
server holds for it. Queries break too: `WHERE extra IS NULL` no longer
finds those rows.

An empty map or list is a value, distinct from null. When a field is never
null, make the column NOT NULL with a default (`'{}'` or `'[]'`).

### Converters Must Throw

A pull reads each row inside a `try`. With `SyncConfig.skipInvalidPulledRows`
(the default, `true`), a row whose `fromJson` throws is skipped. It is
reported as a `SyncErrorEvent` with a `ParseException`, and the rest of the
page is stored. That only works if the converter throws. One that returns
`null`, `[]` or a truncated list instead stores the row altered. The next
edit then pushes the altered value back to the server.

The same holds for local reads: a value that does not decode should fail the
read, not come back as something else. Keep exception messages free of the
stored content. The engine puts the message in the `ParseException`, and it
ends up in logs.

---

## Constants (constants.dart)

The library defines three groups of constants for uniform name access.

### OpType — Operation Types

```dart
abstract final class OpType {
  static const upsert = 'upsert';
  static const delete = 'delete';
}
```

### SyncFields — Field Names for JSON Serialization

```dart
abstract final class SyncFields {
  // ID fields
  static const id = 'id';
  static const idUpper = 'ID';
  static const uuid = 'uuid';

  // Timestamp fields (camelCase)
  static const updatedAt = 'updatedAt';
  static const createdAt = 'createdAt';
  static const deletedAt = 'deletedAt';

  // Timestamp fields (snake_case)
  static const updatedAtSnake = 'updated_at';
  static const createdAtSnake = 'created_at';
  static const deletedAtSnake = 'deleted_at';

  // Lookup across multiple variants
  static const idFields = [id, idUpper, uuid];
  static const updatedAtFields = [updatedAt, updatedAtSnake];
  static const deletedAtFields = [deletedAt, deletedAtSnake];
}
```

### TableColumns — SQL Column Names (snake_case)

```dart
abstract final class TableColumns {
  static const opId = 'op_id';
  static const kind = 'kind';
  static const entityId = 'entity_id';
  static const op = 'op';
  static const payload = 'payload';
  static const ts = 'ts';
  static const tryCount = 'try_count';
  static const baseUpdatedAt = 'base_updated_at';
  static const changedFields = 'changed_fields';
  static const lastTriedAt = 'last_tried_at';
  static const lastError = 'last_error';
  static const lastId = 'last_id';
}
```

### TableNames — Table Names

```dart
abstract final class TableNames {
  static const syncOutbox = 'sync_outbox';
  static const syncOutboxMeta = 'sync_outbox_meta';
  static const syncCursors = 'sync_cursors';
}
```

### CursorKinds — Special Cursor Values

```dart
abstract final class CursorKinds {
  // When the last full resync finished
  static const fullResync = '__full_resync__';
  // Present while a full resync runs; an interrupted one is continued
  static const fullResyncInProgress = '__full_resync_in_progress__';
  // The user the database's sync was claimed for, in its last_id
  static const owner = '__owner__';
}
```

---

## Field Name Mapping

The library automatically searches for fields across multiple name variants
to support different server JSON formats.

### ID Fields

The server may send the ID in one of these formats:

| JSON Key | Dart Field | Description |
|---|---|---|
| `id` | `id` | Standard variant |
| `ID` | `id` | Upper case |
| `uuid` | `id` | UUID format |

Lookup order: `id` -> `ID` -> `uuid`.

### Timestamp Fields

| JSON Key | Dart Field | Format |
|---|---|---|
| `updatedAt` | `updatedAt` | camelCase |
| `updated_at` | `updatedAt` | snake_case |
| `createdAt` | `createdAt` | camelCase |
| `created_at` | `createdAt` | snake_case |
| `deletedAt` | `deletedAt` | camelCase |
| `deleted_at` | `deletedAt` | snake_case |

### Example fromJson with Mapping

```dart
factory Todo.fromJson(Map<String, dynamic> json) => Todo(
  id: json['id'] as String,
  title: json['title'] as String,
  completed: json['completed'] as bool,
  updatedAt: parseServerTimestamp(json['updated_at'] as Object),
  deletedAt: json['deleted_at'] != null
      ? parseServerTimestamp(json['deleted_at'] as Object)
      : null,
  deletedAtLocal: json['deleted_at_local'] != null
      ? parseServerTimestamp(json['deleted_at_local'] as Object)
      : null,
);
```

Read server timestamps with `parseServerTimestamp`, as the engine does:
`DateTime.parse` reads one without a zone (`2024-01-01T10:00:00`) as
device-local time.

---

## Multi-Table Synchronization

### Registering Multiple SyncableTables

Pass a list of `SyncableTable` to `SyncEngine`:

```dart
final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: [
    SyncableTable<Todo>(
      kind: 'todos',
      table: db.todos,
      fromJson: Todo.fromJson,
      toJson: (t) => t.toJson(),
      toInsertable: (t) => t.toInsertable(),
    ),
    SyncableTable<Category>(
      kind: 'categories',
      table: db.categories,
      fromJson: Category.fromJson,
      toJson: (c) => c.toJson(),
      toInsertable: (c) => c.toInsertable(),
    ),
    SyncableTable<Tag>(
      kind: 'tags',
      table: db.tags,
      fromJson: Tag.fromJson,
      toJson: (t) => t.toJson(),
      toInsertable: (t) => t.toInsertable(),
    ),
  ],
);
```

### Per-Table Conflict Strategies

The global strategy is set in `SyncConfig`, while per-table strategies
are set via `tableConflictConfigs`:

```dart
final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: [...],
  config: const SyncConfig(
    conflictStrategy: ConflictStrategy.autoPreserve, // global strategy
  ),
  tableConflictConfigs: {
    'todos': const TableConflictConfig(
      strategy: ConflictStrategy.lastWriteWins,
    ),
    'categories': const TableConflictConfig(
      strategy: ConflictStrategy.serverWins,
    ),
    // 'tags' — uses the global strategy (autoPreserve)
  },
);
```

Available strategies (`ConflictStrategy`):

| Strategy | Description |
|---|---|
| `serverWins` | Server version always wins |
| `clientWins` | Client version always wins (retry with force) |
| `lastWriteWins` | Version with the later timestamp wins |
| `merge` | Merge changes via `mergeFunction` |
| `manual` | Manual resolution via `conflictResolver` callback |
| `autoPreserve` | Smart merge without data loss (default) |

### Selective Synchronization

You can sync only specific entity types:

```dart
// Sync only todos and categories
await engine.sync(
  pushKinds: {'todos', 'categories'},
  pullKinds: {'todos', 'categories'},
);

// Sync everything (default)
await engine.sync();
```

Only the engine's own kinds can be named: naming a kind it has no table for is
an `ArgumentError`. The legacy `kinds:` parameter is deprecated.

---

## Schema Migrations

### Adding Sync Tables to an Existing Database

If you are adding synchronization to an already existing Drift database,
you need to update `schemaVersion` and write a migration.

```dart
@DriftDatabase(
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
  tables: [Todos, Categories],
)
class AppDatabase extends $AppDatabase with SyncDatabaseMixin {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 2; // was 1, increment

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      // Create all tables on first install
      await m.createAll();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // Create the three sync system tables
        for (final name in ['sync_outbox', 'sync_outbox_meta', 'sync_cursors']) {
          await m.createTable(
            allTables.firstWhere((t) => t.actualTableName == name),
          );
        }
        await ensureSyncIndexes();
      }
    },
  );
}
```

`m.createTable` creates a table without its indexes; `ensureSyncIndexes()`
creates the three outbox indexes and is safe to repeat. See
[Migration](migration.md#5-migration-structure-and-schemaversion).

### Adding a New Sync Table

When adding a new syncable table to an already running database:

```dart
@override
int get schemaVersion => 3; // increment

@override
MigrationStrategy get migration => MigrationStrategy(
  onCreate: (m) async {
    await m.createAll();
  },
  onUpgrade: (m, from, to) async {
    if (from < 2) {
      for (final name in ['sync_outbox', 'sync_outbox_meta', 'sync_cursors']) {
        await m.createTable(
          allTables.firstWhere((t) => t.actualTableName == name),
        );
      }
      await ensureSyncIndexes();
    }
    if (from < 3) {
      // New Tags table
      await m.createTable(allTables
          .firstWhere((t) => t.actualTableName == 'tags'));
    }
  },
);
```

---

## Complete Example

Full database setup with three syncable tables.

### Data Models

```dart
// models/todo.dart
class Todo {
  final String id;
  final String title;
  final bool completed;
  final String? categoryId;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final DateTime? deletedAtLocal;

  Todo({
    required this.id,
    required this.title,
    required this.completed,
    this.categoryId,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  factory Todo.fromJson(Map<String, dynamic> json) => Todo(
    id: json['id'] as String,
    title: json['title'] as String,
    completed: json['completed'] as bool,
    categoryId: json['category_id'] as String?,
    updatedAt: parseServerTimestamp(json['updated_at'] as Object),
    deletedAt: json['deleted_at'] != null
        ? parseServerTimestamp(json['deleted_at'] as Object)
        : null,
    deletedAtLocal: json['deleted_at_local'] != null
        ? parseServerTimestamp(json['deleted_at_local'] as Object)
        : null,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'completed': completed,
    'category_id': categoryId,
    'updated_at': updatedAt.toIso8601String(),
    if (deletedAt != null) 'deleted_at': deletedAt!.toIso8601String(),
  };

  TodosCompanion toInsertable() => TodosCompanion.insert(
    id: id,
    title: title,
    completed: completed,
    categoryId: Value(categoryId),
    updatedAt: updatedAt,
    deletedAt: Value(deletedAt),
    deletedAtLocal: Value(deletedAtLocal),
  );
}

// models/category.dart
class Category {
  final String id;
  final String name;
  final String color;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final DateTime? deletedAtLocal;

  Category({
    required this.id,
    required this.name,
    required this.color,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  factory Category.fromJson(Map<String, dynamic> json) => Category(
    id: json['id'] as String,
    name: json['name'] as String,
    color: json['color'] as String,
    updatedAt: parseServerTimestamp(json['updated_at'] as Object),
    deletedAt: json['deleted_at'] != null
        ? parseServerTimestamp(json['deleted_at'] as Object)
        : null,
    deletedAtLocal: json['deleted_at_local'] != null
        ? parseServerTimestamp(json['deleted_at_local'] as Object)
        : null,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'updated_at': updatedAt.toIso8601String(),
    if (deletedAt != null) 'deleted_at': deletedAt!.toIso8601String(),
  };

  CategoriesCompanion toInsertable() => CategoriesCompanion.insert(
    id: id,
    name: name,
    color: color,
    updatedAt: updatedAt,
    deletedAt: Value(deletedAt),
    deletedAtLocal: Value(deletedAtLocal),
  );
}
```

### Table Definitions

```dart
// tables.dart
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

@UseRowClass(Todo, generateInsertable: true)
class Todos extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get title => text()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
  TextColumn get categoryId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@UseRowClass(Category, generateInsertable: true)
class Categories extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get color => text().withDefault(const Constant('#000000'))();

  @override
  Set<Column> get primaryKey => {id};
}
```

### Database Setup

```dart
// database.dart
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

part 'database.g.dart';

@DriftDatabase(
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
  tables: [Todos, Categories],
)
class AppDatabase extends _$AppDatabase with SyncDatabaseMixin {
  AppDatabase(QueryExecutor executor) : super(executor);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
    },
  );
}
```

### Creating SyncEngine

```dart
// sync_setup.dart
final db = AppDatabase(executor);

final todoSync = SyncableTable<Todo>(
  kind: 'todos',
  table: db.todos,
  fromJson: Todo.fromJson,
  toJson: (t) => t.toJson(),
  toInsertable: (t) => t.toInsertable(),
);

final engine = SyncEngine(
  db: db,
  transport: myTransportAdapter,
  tables: [
    todoSync,
    SyncableTable<Category>(
      kind: 'categories',
      table: db.categories,
      fromJson: Category.fromJson,
      toJson: (c) => c.toJson(),
      toInsertable: (c) => c.toInsertable(),
    ),
  ],
  config: const SyncConfig(
    conflictStrategy: ConflictStrategy.autoPreserve,
    pageSize: 500,
    fullResyncInterval: Duration(days: 7),
  ),
  tableConflictConfigs: {
    'categories': const TableConflictConfig(
      strategy: ConflictStrategy.serverWins,
    ),
  },
);

// Write and send changes
final todo = Todo(
  id: 'todo-1',
  title: 'Write docs',
  completed: false,
  updatedAt: DateTime.now().toUtc(),
);

// The row and its operation in one transaction
await db.syncWriter().forTable(todoSync).insertAndEnqueue(todo);

// Synchronization
final stats = await engine.sync();
print('Pushed: ${stats.pushed}, Pulled: ${stats.pulled}');

// Cleanup
engine.dispose();
await db.close();
```
