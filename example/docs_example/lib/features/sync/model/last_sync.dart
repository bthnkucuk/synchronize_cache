import 'package:docs_example/design/design.dart' show counted;
import 'package:docs_example/features/sync/model/failure_reason.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// What the last run of the sync did.
@immutable
final class LastSyncSummary {
  const new({
    required this.what,
    required this.at,
    required this.stats,
    required this.stuckOps,
    this.firstError,
    this.forced = 0,
    this.echoes = 0,
  });

  /// `Sync`, `Send now`, `Get changes`, `Full resync`, `Live update`.
  final String what;
  final DateTime at;
  final SyncStats stats;

  /// Operations that ran out of retries, after the run.
  final int stuckOps;

  /// The first thing that went wrong on the way, in words — a run can
  /// finish and still have skipped a row.
  final FailureReason? firstError;

  /// The resolutions this run forced onto the server, which the server took
  /// — this device's version, or a merge: sent, though the engine counts
  /// them as resolved rather than pushed ([SyncStats.pushed]).
  final int forced;

  /// Pulled rows that were this device's own changes coming back — among
  /// [SyncStats.pulled], not news (QA round 4, N29: the Cases lab's burst of
  /// five said "8 received", three of them the set-up's own).
  final int echoes;

  /// What was sent: the plain pushes and the forced ones (QA round 2's F16,
  /// round 3's N16 — the sync log said "1 sent" of a forced merge, the
  /// panel, the toast and the log's line "0 sent").
  int get sent => stats.pushed + forced;

  /// What arrived from elsewhere: the rows pulled but this device's own.
  int get received => stats.pulled - echoes < 0 ? 0 : stats.pulled - echoes;

  /// `2 sent, 1 received, 0 conflicts, 1 error` — with `3 own changes back`
  /// after the received when some were this device's own.
  String get counts =>
      '$sent sent, $received received, '
      '${echoes > 0 ? '${counted(echoes, 'own change')} back, ' : ''}'
      '${counted(stats.conflicts, 'conflict')}, '
      '${counted(stats.errors, 'error')}';

  /// `Sync — 2 sent, 1 received, 0 conflicts, 0 errors`.
  String get headline => '$what — $counts';

  /// Whether nothing went wrong on the way.
  bool get isClean => firstError == null && stats.errors == 0 && stuckOps == 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LastSyncSummary &&
          other.what == what &&
          other.at == at &&
          other.stats.pushed == stats.pushed &&
          other.forced == forced &&
          other.echoes == echoes &&
          other.stats.pulled == stats.pulled &&
          other.stats.conflicts == stats.conflicts &&
          other.stats.conflictsResolved == stats.conflictsResolved &&
          other.stats.errors == stats.errors &&
          other.stuckOps == stuckOps &&
          other.firstError == firstError;

  @override
  int get hashCode => Object.hash(
    what,
    at,
    stats.pushed,
    forced,
    echoes,
    stats.pulled,
    stats.conflicts,
    stats.errors,
    stuckOps,
    firstError,
  );

  @override
  String toString() => 'LastSyncSummary($headline)';
}
