import 'package:collection/collection.dart' show SetEquality;
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/constants.dart';

/// One operation waiting in the outbox, as an app shows it: what it is and
/// how far it got — `SyncEngine.getOutboxEntries`,
/// `SyncEngine.watchOutboxEntries`, `SyncEngine.watchOutboxEntry`.
///
/// It is read from `sync_outbox` and `sync_outbox_meta` with this package's
/// own encoding of their timestamps — microseconds for a base version,
/// milliseconds for rows an older version wrote — so an app does not read
/// those tables, or copy that codec, itself.
@immutable
final class OutboxEntry {
  /// An entry as the engine reads it; made by hand in tests.
  const OutboxEntry({
    required this.opId,
    required this.kind,
    required this.entityId,
    required this.operationType,
    required this.queuedAt,
    required this.tryCount,
    required this.stuck,
    this.baseUpdatedAt,
    this.changedFields,
    this.lastError,
    this.lastTriedAt,
    this.nextAttemptAt,
    this.hasUnresolvedConflict = false,
  });

  /// The operation's id — its idempotency key on the server.
  final String opId;

  /// The entity kind.
  final String kind;

  /// The entity id.
  final String entityId;

  /// [OpType.upsert] or [OpType.delete].
  final String operationType;

  /// The operation's place in the queue (`sync_outbox.ts`): when it was
  /// queued, or one millisecond after the operation before it when the
  /// device clock stepped back. An edit folded into a queued operation
  /// keeps that operation's time.
  final DateTime queuedAt;

  /// How many failures counted against the operation's retry budget
  /// (`SyncConfig.maxOutboxTryCount`). Failures that say nothing about it —
  /// no connection, a server that is down — do not count.
  final int tryCount;

  /// Whether the operation used up its retry budget: it is not sent any
  /// more until `SyncEngine.retryStuckOperations` gives it a new one.
  final bool stuck;

  /// The server version the change was made on; null for a creation.
  final DateTime? baseUpdatedAt;

  /// The fields the change is about; null means every field.
  final Set<String>? changedFields;

  /// What the last attempt failed with, until the next one.
  final String? lastError;

  /// When a push last took the operation to send it (or recorded its
  /// failure); null while no push has. From then on no edit is folded into
  /// it.
  final DateTime? lastTriedAt;

  /// When the engine will try to send it again by itself: a retry it
  /// scheduled after a failure (`SyncConfig.pushOnEnqueue`). Null when none
  /// is scheduled — it then waits for the next sync (a write with
  /// `pushOnEnqueue`, `startAuto`, a call of `sync`) — and for an operation
  /// that is [stuck].
  final DateTime? nextAttemptAt;

  /// Whether the operation ran into a conflict that waits for a decision —
  /// a `DeferResolution`, a resolver that never answered because the app
  /// was closed. It is known across restarts;
  /// `SyncEngine.getUnresolvedConflicts` has the conflict itself, and
  /// `SyncEngine.resumeConflicts` asks again.
  final bool hasUnresolvedConflict;

  /// Whether the operation is a delete.
  bool get isDelete => operationType == OpType.delete;

  /// Whether it creates the row: an upsert without a base version, which the
  /// server has never seen.
  bool get isCreate => !isDelete && baseUpdatedAt == null;

  /// A copy with the given fields replaced.
  OutboxEntry copyWith({
    int? tryCount,
    bool? stuck,
    String? lastError,
    DateTime? lastTriedAt,
    DateTime? nextAttemptAt,
  }) => OutboxEntry(
    opId: opId,
    kind: kind,
    entityId: entityId,
    operationType: operationType,
    queuedAt: queuedAt,
    tryCount: tryCount ?? this.tryCount,
    stuck: stuck ?? this.stuck,
    baseUpdatedAt: baseUpdatedAt,
    changedFields: changedFields,
    lastError: lastError ?? this.lastError,
    lastTriedAt: lastTriedAt ?? this.lastTriedAt,
    nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
    hasUnresolvedConflict: hasUnresolvedConflict,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutboxEntry &&
          other.opId == opId &&
          other.kind == kind &&
          other.entityId == entityId &&
          other.operationType == operationType &&
          other.queuedAt == queuedAt &&
          other.tryCount == tryCount &&
          other.stuck == stuck &&
          other.baseUpdatedAt == baseUpdatedAt &&
          const SetEquality<String>().equals(
            other.changedFields,
            changedFields,
          ) &&
          other.lastError == lastError &&
          other.lastTriedAt == lastTriedAt &&
          other.nextAttemptAt == nextAttemptAt &&
          other.hasUnresolvedConflict == hasUnresolvedConflict;

  @override
  int get hashCode => Object.hash(
    opId,
    kind,
    entityId,
    operationType,
    queuedAt,
    tryCount,
    stuck,
    baseUpdatedAt,
    const SetEquality<String>().hash(changedFields),
    lastError,
    lastTriedAt,
    nextAttemptAt,
    hasUnresolvedConflict,
  );

  @override
  String toString() =>
      'OutboxEntry($operationType $kind/$entityId, $opId, '
      'tries: $tryCount${stuck ? ', stuck' : ''}'
      '${hasUnresolvedConflict ? ', conflict' : ''}'
      '${lastError == null ? '' : ', last error: $lastError'})';
}
