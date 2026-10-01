import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync_log/data/sync_wire.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// The kinds of the tables that exist for a feature of the sync packages —
/// the Tables page's Writing, Relations and Transport groups. The backend
/// serves each at `/{kind}` like `/todos`.
abstract final class FeatureKinds {
  static const labels = 'labels';
  static const checklists = 'checklists';
  static const checklistItems = 'checklist_items';
  static const readings = 'readings';

  /// The kinds the session's engine syncs, beside the todos, the notes and
  /// the conflict-strategy cases.
  static const session = {labels, checklists, checklistItems};

  /// Every one: [session]'s and `readings`, which an engine of its own
  /// sends in batches (`ReadingsSync`).
  static const all = {...session, readings};
}

/// How the session's engine syncs the feature kinds — the same shape as
/// `todoSyncTable`, one [SyncableTable] per kind. The parent before its
/// children: the engine starts every kind at once, and a page of children
/// is refused until its parents are there (`ChecklistItems`).
List<SyncableTable<dynamic>> featureSyncTables(AppDatabase db) => [
  labelSyncTable(db),
  checklistSyncTable(db),
  checklistItemSyncTable(db),
];

/// What the sync log reads of the feature kinds' rows while a page is
/// pulled over them.
Map<String, RowReader> featureRowReaders(AppDatabase db) => {
  FeatureKinds.labels: rowReaderOf(db, labelSyncTable(db)),
  FeatureKinds.checklists: rowReaderOf(db, checklistSyncTable(db)),
  FeatureKinds.checklistItems: rowReaderOf(db, checklistItemSyncTable(db)),
};

/// How the feature kinds settle a conflict. They are not about conflicts,
/// so each takes the one that loses nothing: the field-by-field merge
/// (`autoPreserve`) — which is what the labels show, a change here and a
/// change of another field elsewhere both kept.
const featureConflictConfigs = <String, TableConflictConfig>{
  FeatureKinds.labels: TableConflictConfig(
    strategy: ConflictStrategy.autoPreserve,
  ),
  FeatureKinds.checklists: TableConflictConfig(
    strategy: ConflictStrategy.autoPreserve,
  ),
  FeatureKinds.checklistItems: TableConflictConfig(
    strategy: ConflictStrategy.autoPreserve,
  ),
};

SyncableTable<Label> labelSyncTable(AppDatabase db) => SyncableTable<Label>(
  kind: FeatureKinds.labels,
  table: db.labels,
  fromJson: Label.fromJson,
  toJson: (label) => label.toJson(),
  toInsertable: (label) => label.toInsertable(),
  getId: (label) => label.id,
  getUpdatedAt: (label) => label.updatedAt,
);

SyncableTable<Checklist> checklistSyncTable(AppDatabase db) =>
    SyncableTable<Checklist>(
      kind: FeatureKinds.checklists,
      table: db.checklists,
      fromJson: Checklist.fromJson,
      toJson: (checklist) => checklist.toJson(),
      toInsertable: (checklist) => checklist.toInsertable(),
      getId: (checklist) => checklist.id,
      getUpdatedAt: (checklist) => checklist.updatedAt,
    );

/// The children's table is keyed on two columns: the engine finds a row by
/// its `id` column (`SyncableTable.entityIdColumn`), which holds the id the
/// server keys it on.
SyncableTable<ChecklistItem> checklistItemSyncTable(AppDatabase db) =>
    SyncableTable<ChecklistItem>(
      kind: FeatureKinds.checklistItems,
      table: db.checklistItems,
      fromJson: ChecklistItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );

/// The readings are not the session's engine's: `ReadingsSync` sends them,
/// and the session's sync pulls them with an engine of their own when the
/// backend's socket.io feed says they changed (`SyncService.socketIoKinds`).
SyncableTable<Reading> readingSyncTable(AppDatabase db) =>
    SyncableTable<Reading>(
      kind: FeatureKinds.readings,
      table: db.readings,
      fromJson: Reading.fromJson,
      toJson: (reading) => reading.toJson(),
      toInsertable: (reading) => reading.toInsertable(),
      getId: (reading) => reading.id,
      getUpdatedAt: (reading) => reading.updatedAt,
    );
