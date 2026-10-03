import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:offline_first_sync_drift/src/sync_error.dart';

/// Synchronization events for logging, UI, and metrics.

sealed class const SyncEvent();

/// Synchronization phase.
enum SyncPhase { push, pull }

/// Reason for triggering a full resync.
enum FullResyncReason {
  /// Triggered by schedule (`fullResyncInterval`).
  scheduled,

  /// Triggered manually.
  manual,
}

/// Full resync started.
@immutable
final class const FullResyncStarted(final FullResyncReason reason)
    implements SyncEvent {
  @override
  String toString() => 'FullResyncStarted($reason)';
}

/// What started a run: a call of the app's own, the periodic timer of
/// `startAuto`, the debounced push after a local write
/// (`SyncConfig.pushOnEnqueue`), a wake from the server — the value a wake
/// listener passes to `sync(trigger:)` — or a retry the engine scheduled
/// after a push that failed for want of a connection or a server
/// (`SyncConfig.pushOnEnqueue`, backing off from `SyncConfig.backoffMin` to
/// `SyncConfig.backoffMax`).
enum SyncTrigger {
  /// A call of the app's own: the default of `sync()` and `syncRun()`, and
  /// the trigger of `fullResync()`.
  manual,

  /// The periodic timer of `SyncEngine.startAuto`. The wake listener's
  /// `AppLifecycleSyncHandler` and `NetworkSyncHandler` pass it too.
  auto,

  /// The debounced push after a local write (`SyncConfig.pushOnEnqueue`).
  enqueue,

  /// A wake from the server. The engine never picks it by itself: a wake
  /// listener passes it to `sync(trigger:)`.
  wake,

  /// A retry the engine scheduled after a push that failed for want of a
  /// connection or a server.
  retry,
}

/// A run started: [runId] names it — the [SyncCompleted] that ends it
/// carries the same — [kinds] are what it syncs, [push] and [pull] which
/// phases it does, [trigger] what started it. One per run of one kind, and
/// one for a full resync.
///
/// [SyncStarted] is still emitted once per phase inside the run.
@immutable
final class const SyncRunStarted({
  required final int runId,
  required final Set<String> kinds,
  required final bool push,
  required final bool pull,
  required final SyncTrigger trigger,
}) implements SyncEvent {
  @override
  String toString() =>
      'SyncRunStarted(#$runId, ${trigger.name}, kinds: $kinds, '
      'push: $push, pull: $pull)';
}

/// Synchronization started.
@immutable
final class const SyncStarted(final SyncPhase phase) implements SyncEvent {
  @override
  String toString() => 'SyncStarted($phase)';
}

/// Synchronization progress: the pull's, after every page it stores.
///
/// [done] is the rows of the kind this pull has received so far. A server
/// does not say how many are to come, so [total] is [done] as well and
/// [progress] reads 1; count [done] rather than show a fraction.
@immutable
final class const SyncProgress(
  final SyncPhase phase,
  final int done,
  final int total,
) implements SyncEvent {
  double get progress => total > 0 ? done / total : 0;

  @override
  String toString() => 'SyncProgress($phase, $done/$total)';
}

/// Synchronization completed.
@immutable
class SyncCompleted implements SyncEvent {
  const SyncCompleted(
    this.took,
    this.at, {
    this.stats,
    this.runId,
    this.kinds,
    this.push,
    this.pull,
    this.trigger,
  });

  /// How long the run took.
  final Duration took;

  /// When it ended, by `SyncConfig.clock`.
  final DateTime at;

  /// What it did: the counts of its push and pull.
  final SyncStats? stats;

  /// The run this ends — the [SyncRunStarted] with the same [runId] — and
  /// what it was: its [kinds], whether it [push]ed and [pull]ed, and its
  /// [trigger]. Null only when the event was made by hand.
  final int? runId;
  final Set<String>? kinds;
  final bool? push;
  final bool? pull;
  final SyncTrigger? trigger;

  @override
  String toString() => 'SyncCompleted(took: ${took.inMilliseconds}ms)';
}

/// Synchronization statistics.
class SyncStats {
  const SyncStats({
    this.pushed = 0,
    this.pulled = 0,
    this.conflicts = 0,
    this.conflictsResolved = 0,
    this.errors = 0,
  });

  /// Operations the server accepted.
  final int pushed;

  /// Rows the pull received: every row of every page, stored or not — a
  /// row this device has changes queued for, a tombstone of a row it never
  /// had and a row it could not read count too ([CacheUpdateEvent] says
  /// what a page stored).
  final int pulled;

  /// Conflicts the push met.
  final int conflicts;

  /// Conflicts settled: by the strategy, by the resolver, or by themselves
  /// because the server had the change already
  /// ([ConflictResolvedEvent.alreadyOnServer]).
  final int conflictsResolved;

  /// Operations whose push failed — the server turned them down, or it or
  /// the connection could not be reached — and conflicts whose resolution
  /// threw: one [OperationFailedEvent] each. With them, the pull's: every
  /// row it skipped (`SyncConfig.skipInvalidPulledRows` — one the app could
  /// not read, one the database refused; one [SyncErrorEvent] each), and a
  /// push answer that could not be written back.
  final int errors;

  /// A copy with the given counts replaced.
  SyncStats copyWith({
    int? pushed,
    int? pulled,
    int? conflicts,
    int? conflictsResolved,
    int? errors,
  }) => SyncStats(
    pushed: pushed ?? this.pushed,
    pulled: pulled ?? this.pulled,
    conflicts: conflicts ?? this.conflicts,
    conflictsResolved: conflictsResolved ?? this.conflictsResolved,
    errors: errors ?? this.errors,
  );

  @override
  String toString() =>
      'SyncStats(pushed: $pushed, pulled: $pulled, '
      'conflicts: $conflicts, resolved: $conflictsResolved, errors: $errors)';
}

/// Synchronization error.
///
/// A run that fails ends with one of these instead of a [SyncCompleted], and
/// it carries the run's [runId] — the [SyncRunStarted] it ends — so that an
/// app can close the run it opened. Errors of single rows reported while a
/// run goes on (a pulled row that cannot be stored, a row that cannot be
/// restored) carry their [kind], and the [runId] of the run they happened
/// in.
class SyncErrorEvent implements SyncEvent {
  SyncErrorEvent(this.phase, this.error, [this.stackTrace])
    : runId = null,
      kind = null,
      errorInfo = SyncErrorInfo.fromError(error);

  /// A [SyncErrorEvent] that says where it belongs: the run [runId] and the
  /// entity [kind].
  SyncErrorEvent.of(
    this.phase,
    this.error, {
    this.stackTrace,
    this.runId,
    this.kind,
  }) : errorInfo = SyncErrorInfo.fromError(error);

  /// Where it happened: the push or the pull.
  final SyncPhase phase;

  /// What went wrong, as it was thrown — a [SyncException] of the engine
  /// or the transport's own error.
  final Object error;

  /// Where [error] was thrown, when known.
  final StackTrace? stackTrace;

  /// [error] sorted for an app: its category, whether a retry may help,
  /// its HTTP status ([SyncErrorInfo.fromError]).
  final SyncErrorInfo errorInfo;

  /// The run this happened in — the [SyncRunStarted] and [SyncCompleted]
  /// with the same id — or null when it happened outside one
  /// (`dropStuckOperations`) or the event was made by hand.
  final int? runId;

  /// The entity kind this is about, when it is about one: the kind of a
  /// run of one kind; for a full resync, which runs every kind, the kind
  /// whose pull failed — one event for each kind that failed, the resync
  /// going on with the others — or null when its push failed; the kind of a
  /// row that could not be stored or restored.
  final String? kind;

  @override
  String toString() => [
    'SyncError($phase',
    if (kind != null) ', $kind',
    if (runId != null) ', run #$runId',
    '): $error',
  ].join();
}

/// Data conflict detected.
@immutable
class ConflictDetectedEvent implements SyncEvent {
  const ConflictDetectedEvent({required this.conflict, required this.strategy});

  /// Conflict information.
  final Conflict conflict;

  /// Strategy that will be applied.
  final ConflictStrategy strategy;

  @override
  String toString() =>
      'ConflictDetected(${conflict.kind}/${conflict.entityId}, '
      'strategy: $strategy)';
}

/// Conflict resolved.
@immutable
class ConflictResolvedEvent implements SyncEvent {
  const ConflictResolvedEvent({
    required this.conflict,
    required this.resolution,
    this.resultData,
    this.alreadyOnServer = false,
  });

  /// Conflict information.
  final Conflict conflict;

  /// Applied conflict resolution.
  final ConflictResolution resolution;

  /// Final data after resolution.
  final Map<String, Object?>? resultData;

  /// Whether the server had what the operation would send already, and the
  /// conflict settled itself: every field the operation changed (every field
  /// of its row, when it names none) holds the same value there — only the
  /// version and the stamps differ (`SyncConfig.stampFields`) — or it is a
  /// delete of a row deleted there too. The strategy and the resolver were
  /// not asked, nothing was sent, and the row became the server's
  /// ([resolution] is [AcceptServer]). Something to tell as "the same on
  /// both sides" rather than as "the other device's version was kept".
  final bool alreadyOnServer;

  @override
  String toString() =>
      'ConflictResolved(${conflict.kind}/${conflict.entityId}, '
      // Named here rather than by runtimeType, which is minified on the web.
      '${switch (resolution) {
        AcceptServer() => 'AcceptServer',
        AcceptClient() => 'AcceptClient',
        AcceptMerged() => 'AcceptMerged',
        DeferResolution() => 'DeferResolution',
        DiscardOperation() => 'DiscardOperation',
      }}${alreadyOnServer ? ', already on the server' : ''})';
}

/// Conflict could not be resolved automatically.
@immutable
class ConflictUnresolvedEvent implements SyncEvent {
  const ConflictUnresolvedEvent({required this.conflict, required this.reason});

  /// Conflict information.
  final Conflict conflict;

  /// Why resolution failed.
  final String reason;

  @override
  String toString() =>
      'ConflictUnresolved(${conflict.kind}/${conflict.entityId}, '
      'reason: $reason)';
}

/// Data was merged during conflict resolution.
@immutable
class DataMergedEvent implements SyncEvent {
  const DataMergedEvent({
    required this.kind,
    required this.entityId,
    required this.localFields,
    required this.serverFields,
    required this.mergedData,
  });

  /// Entity kind.
  final String kind;

  /// Entity ID.
  final String entityId;

  /// Fields taken from local data.
  final Set<String> localFields;

  /// Fields taken from server data.
  final Set<String> serverFields;

  /// Merged data.
  final Map<String, Object?> mergedData;

  @override
  String toString() =>
      'DataMerged($kind/$entityId, '
      'local: ${localFields.length} fields, server: ${serverFields.length} fields)';
}

/// A pulled page was stored: what it did to the local table of [kind].
@immutable
class CacheUpdateEvent implements SyncEvent {
  const CacheUpdateEvent(
    this.kind, {
    this.upserts = 0,
    this.deletes = 0,
    this.waiting = 0,
    this.unknownDeletes = 0,
  });

  /// The entity kind the page was of.
  final String kind;

  /// Rows written.
  final int upserts;

  /// Tombstones written over a row this device had: the deletions.
  final int deletes;

  /// Rows not written because this device has operations of theirs queued:
  /// such a row shows this device's version until they are through, and
  /// their push meets the pulled version as a conflict when it has to.
  final int waiting;

  /// Tombstones of rows this device does not have — deleted elsewhere
  /// before they ever reached it, or removed here already: not stored, and
  /// not counted in [deletes]. A new device's first pull has many.
  final int unknownDeletes;

  @override
  String toString() =>
      'CacheUpdate($kind, upserts: $upserts, deletes: $deletes'
      '${waiting == 0 ? '' : ', waiting: $waiting'}'
      '${unknownDeletes == 0 ? '' : ', unknownDeletes: $unknownDeletes'})';
}

/// Operation pushed successfully.
@immutable
class OperationPushedEvent implements SyncEvent {
  const OperationPushedEvent({
    required this.opId,
    required this.kind,
    required this.entityId,
    required this.operationType,
    this.payload,
    this.changedFields,
    this.baseUpdatedAt,
    this.serverData,
  });

  /// The operation, as `Op.opId` names it.
  final String opId;

  /// The entity kind of its row.
  final String kind;

  /// The id of its row.
  final String entityId;

  /// [OpType.upsert] or [OpType.delete].
  final String operationType;

  /// With `SyncConfig.eventsCarryRows`: the row the upsert sent (null for a
  /// delete), the fields it named as its own, the version it was based on,
  /// and the row the server answered with (null without one — a `204`, a
  /// delete). Null otherwise.
  final Map<String, Object?>? payload;
  final Set<String>? changedFields;
  final DateTime? baseUpdatedAt;
  final Map<String, Object?>? serverData;

  @override
  String toString() => 'OperationPushed($operationType $kind/$entityId)';
}

/// Operation failed.
class OperationFailedEvent implements SyncEvent {
  OperationFailedEvent({
    required this.opId,
    required this.kind,
    required this.entityId,
    required this.error,
    this.willRetry = false,
    this.payload,
    this.changedFields,
    this.baseUpdatedAt,
  }) : errorInfo = SyncErrorInfo.fromError(error);

  /// The operation, as `Op.opId` names it.
  final String opId;

  /// The entity kind of its row.
  final String kind;

  /// The id of its row.
  final String entityId;

  /// What went wrong: the transport's error for this operation, or what a
  /// conflict's resolution threw.
  final Object error;

  /// `true` for a failure that is not the operation's own
  /// ([SyncErrorInfo.isEnvironmental] — no connection, a server that is
  /// down, expired credentials) and, unless `SyncConfig.skipConflictingOps`
  /// is on, for any other; also for a conflict whose resolution threw.
  ///
  /// The operation stays queued either way: `skipConflictingOps` gives up
  /// on a conflict nobody can decide, not on failed operations. A failure of
  /// its own counts against its retry budget, and once
  /// `SyncConfig.maxOutboxTryCount` is used up the operation is stuck and
  /// no longer sent.
  final bool willRetry;

  /// [error] sorted for an app ([SyncErrorInfo.fromError]).
  final SyncErrorInfo errorInfo;

  /// With `SyncConfig.eventsCarryRows`: what the operation tried to send —
  /// the row of an upsert (null for a delete), the fields it named, the
  /// version it was based on. Null otherwise.
  final Map<String, Object?>? payload;
  final Set<String>? changedFields;
  final DateTime? baseUpdatedAt;

  @override
  String toString() => 'OperationFailed($kind/$entityId, retry: $willRetry)';
}

/// Pull page processed.
@immutable
class PullPageProcessedEvent implements SyncEvent {
  const PullPageProcessedEvent({
    required this.kind,
    required this.pageSize,
    required this.totalDone,
    this.rows,
  });

  /// The entity kind pulled.
  final String kind;

  /// The rows the page held, stored or not.
  final int pageSize;

  /// The rows this pull of [kind] has received so far, this page included.
  final int totalDone;

  /// With `SyncConfig.eventsCarryRows`: the page's rows as the server sent
  /// them — stored or not ([CacheUpdateEvent] says how many were). Null
  /// otherwise.
  final List<Map<String, Object?>>? rows;
}

/// Push batch processed.
@immutable
class PushBatchProcessedEvent implements SyncEvent {
  const PushBatchProcessedEvent({
    required this.batchSize,
    required this.successCount,
    required this.errorCount,
    required this.conflictCount,
  });

  /// The operations the batch sent.
  final int batchSize;

  /// Those the server accepted, deletes of rows it no longer had included.
  final int successCount;

  /// Those that failed: one [OperationFailedEvent] each.
  final int errorCount;

  /// Those the server answered with a conflict, resolved after the batch.
  final int conflictCount;
}
