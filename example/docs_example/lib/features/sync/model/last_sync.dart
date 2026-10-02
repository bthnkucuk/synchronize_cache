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
    this.readAgain = 0,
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

  /// The resolutions this run wrote onto the server, which the server took
  /// — this device's version, or a merge; forced for `clientWins`, else
  /// based on the version they were decided against: sent, though the
  /// engine counts them as resolved rather than pushed ([SyncStats.pushed]).
  final int forced;

  /// Pulled rows that were this device's own changes coming back — among
  /// [SyncStats.pulled], not news (QA round 4, N29: the Cases lab's burst of
  /// five said "8 received", three of them the set-up's own).
  final int echoes;

  /// Pulled rows of another device that were here already as the server
  /// has them — read again, nothing changed: among [SyncStats.pulled], not
  /// received (QA round 5, CT-2: a full resync said "5 received" of five
  /// tags it only read again).
  final int readAgain;

  /// What was sent: the plain pushes and the forced ones (QA round 2's F16,
  /// round 3's N16 — the sync log said "1 sent" of a forced merge, the
  /// panel, the toast and the log's line "0 sent").
  int get sent => stats.pushed + forced;

  /// What arrived from elsewhere and changed here: the rows pulled but
  /// this device's own, and those read again.
  int get received {
    final received = stats.pulled - echoes - readAgain;
    return received < 0 ? 0 : received;
  }

  /// `2 sent, 1 received, 0 conflicts, 1 error` — with `5 read again` and
  /// `3 own changes back` after the received when there were some.
  String get counts =>
      '$sent sent, $received received, '
      '${readAgain > 0 ? '$readAgain read again, ' : ''}'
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
          other.readAgain == readAgain &&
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
    readAgain,
    stats.pulled,
    stats.conflicts,
    stats.errors,
    stuckOps,
    firstError,
  );

  @override
  String toString() => 'LastSyncSummary($headline)';
}
