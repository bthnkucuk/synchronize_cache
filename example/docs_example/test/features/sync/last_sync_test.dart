import 'package:docs_example/features/sync/model/last_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// The last run in words, as the sync panel says it: a count takes its
/// noun in the singular for one (QA 2026-09-28 #12 found "1 documents
/// indexed"; the panel said "1 conflicts, 1 errors" the same way).
void main() {
  LastSyncSummary summary(SyncStats stats) => LastSyncSummary(
    what: 'Sync',
    at: DateTime.utc(2026, 9, 28),
    stats: stats,
    stuckOps: 0,
  );

  test('one conflict and one error are said in the singular', () {
    expect(
      summary(const SyncStats(pushed: 1, pulled: 1, conflicts: 1, errors: 1))
          .headline,
      'Sync — 1 sent, 1 received, 1 conflict, 1 error',
    );
  });

  test('none, or more than one, in the plural', () {
    expect(
      summary(const SyncStats()).counts,
      '0 sent, 0 received, 0 conflicts, 0 errors',
    );
    expect(
      summary(const SyncStats(conflicts: 2, errors: 3)).counts,
      '0 sent, 0 received, 2 conflicts, 3 errors',
    );
  });
}
