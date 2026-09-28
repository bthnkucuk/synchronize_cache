import 'package:todo_advanced_backend/models/case_record.dart';
import 'package:todo_advanced_backend/repositories/sync_repository.dart';

/// The kinds of the conflict-strategy cases, as the routes serve them:
/// `/tags`, `/preferences`, `/progress`, `/counters`.
const caseKinds = ['tags', 'preferences', 'progress', 'counters'];

/// The records of one case kind — the same sync contract as `todos`.
class CaseRecordRepository extends SyncRepository<CaseRecord> {
  CaseRecordRepository({required super.kind, super.onChanged})
    : super(
        tombstone: (record, at, device) =>
            record.copyWith(updatedAt: at, deletedAt: at, deviceId: device),
      );
}

/// Every case kind's records, by kind.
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
