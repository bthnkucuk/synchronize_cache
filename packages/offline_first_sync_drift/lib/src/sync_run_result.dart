import 'package:offline_first_sync_drift/src/services/push_service.dart';
import 'package:offline_first_sync_drift/src/sync_error.dart';
import 'package:offline_first_sync_drift/src/sync_events.dart';

/// Rich result model for a sync run.
class SyncRunResult {
  const SyncRunResult({
    required this.push,
    required this.pull,
    required this.stats,
    required this.duration,
    required this.kindsPushed,
    required this.kindsPulled,
    required this.stuckOpsCount,
    this.firstError,
  });

  /// One result for several per-kind runs that were started together.
  ///
  /// Counters add up; the runs were concurrent, so the duration is the
  /// longest one; the stuck count is the engine's, of all its kinds, so the
  /// last run's reading is the freshest.
  factory SyncRunResult.merge(List<SyncRunResult> results) {
    if (results.length == 1) return results.first;

    var pushed = 0;
    var conflicts = 0;
    var conflictsResolved = 0;
    var pushErrors = 0;
    var pulled = 0;
    var pullErrors = 0;
    final kindsPushed = <String>{};
    final kindsPulled = <String>{};
    SyncErrorInfo? firstError;
    var duration = Duration.zero;

    for (final r in results) {
      pushed += r.push.pushed;
      conflicts += r.push.conflicts;
      conflictsResolved += r.push.conflictsResolved;
      pushErrors += r.push.errors;
      pulled += r.pull.pulled;
      pullErrors += r.pull.errors;
      kindsPushed.addAll(r.kindsPushed);
      kindsPulled.addAll(r.kindsPulled);
      firstError ??= r.firstError;
      if (r.duration > duration) duration = r.duration;
    }

    return SyncRunResult(
      push: PushStats(
        pushed: pushed,
        conflicts: conflicts,
        conflictsResolved: conflictsResolved,
        errors: pushErrors,
      ),
      pull: PullStats(pulled: pulled, errors: pullErrors),
      stats: SyncStats(
        pushed: pushed,
        pulled: pulled,
        conflicts: conflicts,
        conflictsResolved: conflictsResolved,
        errors: pushErrors + pullErrors,
      ),
      duration: duration,
      kindsPushed: kindsPushed,
      kindsPulled: kindsPulled,
      // No runs at all: an engine without tables has nothing to sync.
      stuckOpsCount: results.isEmpty ? 0 : results.last.stuckOpsCount,
      firstError: firstError,
    );
  }

  /// The push's counts.
  final PushStats push;

  /// The pull's counts.
  final PullStats pull;

  /// Both together, as `sync()` returns them.
  final SyncStats stats;

  /// How long the run took, by `SyncConfig.clock`.
  final Duration duration;

  /// The kinds it pushed.
  final Set<String> kindsPushed;

  /// The kinds it pulled.
  final Set<String> kindsPulled;

  /// The engine's stuck operations once it was over — of all its kinds, not
  /// only the run's: operations that used up `SyncConfig.maxOutboxTryCount`
  /// and are no longer sent (`SyncEngine.getStuckOperations`).
  final int stuckOpsCount;

  /// The first failure reported while the run went on — an
  /// [OperationFailedEvent] or a [SyncErrorEvent], such as a pulled row that
  /// could not be stored — sorted ([SyncErrorInfo.fromError]).
  final SyncErrorInfo? firstError;

  /// Whether anything failed along the way: an operation
  /// ([SyncStats.errors]) or a row ([firstError]).
  bool get hadErrors => stats.errors > 0 || firstError != null;
}

/// What the pull of a run did: [pulled] rows received — every one, also
/// the ones it could not store — and [errors], the rows it skipped
/// (`SyncConfig.skipInvalidPulledRows`): one the app cannot read, one the
/// database refuses, each reported as a `SyncErrorEvent`. They count in
/// `SyncStats.errors` with the push's.
final class const PullStats({required final int pulled, final int errors = 0});
