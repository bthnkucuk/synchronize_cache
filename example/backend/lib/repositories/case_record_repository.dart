import 'package:demo_backend/models/case_record.dart';
import 'package:demo_backend/repositories/sync_repository.dart';

/// The kinds of the conflict-strategy cases, as the routes serve them:
/// `/tags`, `/preferences`, `/progress`, `/counters`.
const strategyKinds = ['tags', 'preferences', 'progress', 'counters'];

/// The kinds of the tables of the features that had no table of their own
/// in the demo: `/labels` (partial updates), `/checklists` and
/// `/checklist_items` (a parent and its children — a delete of the parent
/// tombstones them), `/readings` (sent in batches, `POST /batch`).
const featureKinds = ['labels', 'checklists', 'checklist_items', 'readings'];

/// Every kind whose records are generic [CaseRecord]s.
const caseKinds = [...strategyKinds, ...featureKinds];

/// The records of one case kind — the same sync contract as `todos`.
class CaseRecordRepository extends SyncRepository<CaseRecord> {
  CaseRecordRepository({required super.kind, super.onChanged})
    : super(
        tombstone: (record, at, device) =>
            record.copyWith(updatedAt: at, deletedAt: at, deviceId: device),
        restamp: (record, at) => record.copyWith(updatedAt: at),
      );
}

/// Every generic kind's records ([caseKinds]), by kind.
class CaseRecords {
  CaseRecords({RecordChanged? onChanged})
    : _byKind = {
        for (final kind in caseKinds)
          kind: CaseRecordRepository(kind: kind, onChanged: onChanged),
      };

  final Map<String, CaseRecordRepository> _byKind;

  /// The records of [kind], or `null` for a kind that is not a case's.
  CaseRecordRepository? operator [](String kind) => _byKind[kind];

  /// Removes every record of [userId], of every case kind; how many.
  int clearUser(String userId) => _byKind.values.fold(
    0,
    (removed, records) => removed + records.clearUser(userId).length,
  );

  /// Clears everybody's records (for tests).
  void clear() {
    for (final records in _byKind.values) {
      records.clear();
    }
  }
}
