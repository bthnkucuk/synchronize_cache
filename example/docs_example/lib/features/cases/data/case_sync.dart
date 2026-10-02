import 'dart:math' as math;

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync_log/data/sync_wire.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// The kinds of the conflict-strategy cases: one per strategy the demo's
/// todos (`manual`) and notes (`autoPreserve`) do not use. The backend
/// serves each at `/{kind}` like `/todos`.
abstract final class CaseKinds {
  static const tags = 'tags';
  static const preferences = 'preferences';
  static const progress = 'progress';
  static const counters = 'counters';

  static const all = {tags, preferences, progress, counters};
}

/// How the cases' kinds are synced — the same shape as `todoSyncTable`, one
/// [SyncableTable] per kind — and, after them, the kinds of the tables of
/// the features that had no table of their own ([featureSyncTables]): the
/// session's engine syncs all of them beside the todos and the notes.
List<SyncableTable<dynamic>> caseSyncTables(AppDatabase db) => [
  tagSyncTable(db),
  preferenceSyncTable(db),
  progressSyncTable(db),
  counterSyncTable(db),
  ...featureSyncTables(db),
];

/// What the sync log reads of the cases' rows — and of the feature
/// tables' — while a page is pulled over them.
Map<String, RowReader> caseRowReaders(AppDatabase db) => {
  CaseKinds.tags: rowReaderOf(db, tagSyncTable(db)),
  CaseKinds.preferences: rowReaderOf(db, preferenceSyncTable(db)),
  CaseKinds.progress: rowReaderOf(db, progressSyncTable(db)),
  CaseKinds.counters: rowReaderOf(db, counterSyncTable(db)),
  ...featureRowReaders(db),
};

SyncableTable<Tag> tagSyncTable(AppDatabase db) => SyncableTable<Tag>(
  kind: CaseKinds.tags,
  table: db.tags,
  fromJson: Tag.fromJson,
  toJson: (tag) => tag.toJson(),
  toInsertable: (tag) => tag.toInsertable(),
  getId: (tag) => tag.id,
  getUpdatedAt: (tag) => tag.updatedAt,
);

SyncableTable<Preference> preferenceSyncTable(AppDatabase db) =>
    SyncableTable<Preference>(
      kind: CaseKinds.preferences,
      table: db.preferences,
      fromJson: Preference.fromJson,
      toJson: (preference) => preference.toJson(),
      toInsertable: (preference) => preference.toInsertable(),
      getId: (preference) => preference.id,
      getUpdatedAt: (preference) => preference.updatedAt,
    );

SyncableTable<ReadingProgress> progressSyncTable(AppDatabase db) =>
    SyncableTable<ReadingProgress>(
      kind: CaseKinds.progress,
      table: db.progress,
      fromJson: ReadingProgress.fromJson,
      toJson: (progress) => progress.toJson(),
      toInsertable: (progress) => progress.toInsertable(),
      getId: (progress) => progress.id,
      getUpdatedAt: (progress) => progress.updatedAt,
    );

SyncableTable<Counter> counterSyncTable(AppDatabase db) =>
    SyncableTable<Counter>(
      kind: CaseKinds.counters,
      table: db.counters,
      fromJson: Counter.fromJson,
      toJson: (counter) => counter.toJson(),
      toInsertable: (counter) => counter.toInsertable(),
      getId: (counter) => counter.id,
      getUpdatedAt: (counter) => counter.updatedAt,
    );

/// How each case's kind settles a conflict — the point of the cases, one
/// strategy per table (`TableConflictConfig`), beside the todos' dialog and
/// the notes' merge that `SyncService` configures itself — and how the
/// feature tables' kinds do ([featureConflictConfigs]).
final caseConflictConfigs = <String, TableConflictConfig>{
  ...featureConflictConfigs,
  // Case "serverWins": the server's version replaces this device's edit,
  // every field of it; the queued operation is dropped.
  CaseKinds.tags: const TableConflictConfig(
    strategy: ConflictStrategy.serverWins,
  ),
  // Case "clientWins": this device's version is forced onto the server
  // (`X-Force-Update`), every field of it.
  CaseKinds.preferences: const TableConflictConfig(
    strategy: ConflictStrategy.clientWins,
  ),
  // Case "lastWriteWins": the edit's time on this device's clock against
  // the server's time of its version — the later one wins, whole.
  // (`TableConflictConfig.timestampField` is not set, so the engine compares
  // `Conflict.localTimestamp` and `serverTimestamp`; set, it would compare
  // that field of both rows instead.)
  CaseKinds.progress: const TableConflictConfig(
    strategy: ConflictStrategy.lastWriteWins,
  ),
  // Case "merge": [mergeCounts] decides, and the result is written onto the
  // server based on the version it was decided against.
  CaseKinds.counters: const TableConflictConfig(
    strategy: ConflictStrategy.merge,
    mergeFunction: mergeCounts,
  ),
};

/// The `counters` merge: the server's record, with every device's slot at
/// the higher of the two counts. A device only ever raises its own slot, so
/// the higher count is the later one — and an increment made on another
/// device, in its own slot, is never lost.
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

/// The slots of a `counts` value as JSON has it: an object of numbers.
Map<String, int> slotsOf(Object? counts) => {
  if (counts is Map)
    for (final MapEntry(:key, :value) in counts.entries)
      if (value is num) '$key': value.toInt(),
};
