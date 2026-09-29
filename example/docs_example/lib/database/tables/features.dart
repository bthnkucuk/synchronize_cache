/// The tables that exist for a feature of the sync packages rather than for
/// a conflict strategy — as few as the features need, each carrying
/// several (the Tables page groups them by feature, `docs/cases.md` walks
/// through each):
///
/// - [Labels]: partial updates (`changedFields`), a field-by-field merge,
///   giving up on old unsent edits;
/// - [Checklists] and their [ChecklistItems]: foreign-key children the
///   pull's upsert keeps, a composite key, a parent's delete that tombstones
///   its children, tombstones and a restore;
/// - [Readings]: append-only rows sent in batches, a few batches at a time,
///   and the server's `Retry-After`.
///
/// Every one is a synced table like `Todos` ([SyncColumns], a client-made
/// `id`, the owner, the device stamp); none is searchable.
library;

import 'package:docs_example/features/tables/model/feature_records.dart';
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// `labels` — a name, a colour and a note that change on their own: an
/// edit queues the fields it changed (`changedFields`); the request carries
/// the whole row, and the fields tell a merge which are this device's.
@UseRowClass(Label, generateInsertable: true)
class Labels extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get name => text().withLength(min: 1, max: Label.maxNameLength)();
  TextColumn get colour => text().withDefault(const Constant('yellow'))();
  TextColumn get note => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {id};
}

/// `checklists` — the parent of [ChecklistItems].
@UseRowClass(Checklist, generateInsertable: true)
class Checklists extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get title => text().withLength(min: 1, max: 255)();

  @override
  Set<Column> get primaryKey => {id};
}

/// `checklist_items` — the children of [Checklists]: keyed on their place in
/// their checklist, `(checklist_id, position)`, with the id the server keys
/// them on in `id` — the column the sync engine keys its operations on when
/// a table's key has several columns (`SyncableTable.entityIdColumn`).
///
/// The reference to the parent is a foreign key that cascades a delete and
/// is checked when the transaction commits (`DEFERRABLE INITIALLY
/// DEFERRED`): the engine pulls every kind at once, and a page of children
/// that commits before its parents is refused whole — the cursor does not
/// move, and the next sync reads it again — instead of losing the rows one
/// by one (`SyncConfig.skipInvalidPulledRows` skips a row the database
/// refuses). `AppDatabase` turns `PRAGMA foreign_keys` on.
@UseRowClass(ChecklistItem, generateInsertable: true)
class ChecklistItems extends Table with SyncColumns {
  TextColumn get checklistId => text().references(
    Checklists,
    #id,
    onDelete: KeyAction.cascade,
    initiallyDeferred: true,
  )();
  IntColumn get position => integer()();
  TextColumn get id => text().unique()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get title => text()();
  BoolColumn get done => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {checklistId, position};
}

/// `readings` — measurements, written once: the kind that travels in
/// batches.
@UseRowClass(Reading, generateInsertable: true)
class Readings extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get sensor => text()();
  RealColumn get value => real()();
  DateTimeColumn get takenAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}
