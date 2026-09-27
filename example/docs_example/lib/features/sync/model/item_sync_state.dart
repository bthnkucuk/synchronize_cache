import 'dart:convert';

import 'package:docs_example/features/sync/model/failure_reason.dart';
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// One row of one kind, e.g. `('todos', 'a1b2…')`: a record, so it works as
/// a map key without an equality written by hand.
typedef ItemKey = (String kind, String id);

/// Where one item stands between this device and the server.
enum ItemSyncStatus {
  /// The same here and on the server.
  synced,

  /// Created here and never sent (an upsert queued without a base version).
  onlyOnThisDevice,

  /// Edited here; the server still has the older version.
  changesNotSent,

  /// Deleted here; the server still has it.
  deleteNotSent,

  /// The last attempt failed for a reason that is not this item's fault.
  waitingToRetry,

  /// The server rejected it until the retry budget ran out.
  stuck,

  /// The manual conflict flow is waiting for the user.
  conflict;

  /// What the chip on a card says.
  String get label => switch (this) {
    synced => 'Synced',
    onlyOnThisDevice => 'Only on this device',
    changesNotSent => 'Changes not sent yet',
    deleteNotSent => 'Delete not sent yet',
    waitingToRetry => 'Waiting to retry',
    stuck => 'Stuck',
    conflict => 'Conflict — needs your decision',
  };

  /// One sentence on what the state means.
  String get explanation => switch (this) {
    synced => 'This device and the server hold the same version.',
    onlyOnThisDevice =>
      'You created this here and it has never reached the server. No other '
          'device can see it yet.',
    changesNotSent =>
      'Your edit is saved here. The server still has the version everyone '
          'else sees.',
    deleteNotSent =>
      'You deleted this here. It is still on the server until the delete is '
          'sent.',
    waitingToRetry =>
      "The last attempt failed for a reason that is not this item's fault, "
          'so it was not counted. It will go out as soon as that clears up.',
    stuck =>
      'The server rejected this change until the retry budget ran out. It '
          'will not be sent again until you retry it.',
    conflict =>
      'This item changed here and on another device. Nothing is lost while '
          'you decide.',
  };
}

/// One operation waiting in the outbox for an item.
@immutable
final class QueuedOperation {
  const new({
    required this.opId,
    required this.kind,
    required this.entityId,
    required this.isDelete,
    required this.queuedAt,
    required this.tryCount,
    this.baseUpdatedAt,
    this.changedFields,
    this.lastError,
    this.lastTriedAt,
  });

  final String opId;
  final String kind;
  final String entityId;
  final bool isDelete;
  final DateTime queuedAt;
  final int tryCount;

  /// The server version this change was made against. `null` on an upsert
  /// means "this row has never existed on the server".
  final DateTime? baseUpdatedAt;

  /// The JSON keys the user actually changed, when the app tracked them.
  final Set<String>? changedFields;

  final String? lastError;
  final DateTime? lastTriedAt;

  ItemKey get key => (kind, entityId);

  /// An upsert with no base version: a create the server has never seen.
  bool get isCreate => !isDelete && baseUpdatedAt == null;

  /// What the sheet calls this operation.
  String get typeLabel => isDelete
      ? 'Delete'
      : isCreate
      ? 'Create'
      : 'Edit';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QueuedOperation &&
          other.opId == opId &&
          other.kind == kind &&
          other.entityId == entityId &&
          other.isDelete == isDelete &&
          other.queuedAt == queuedAt &&
          other.tryCount == tryCount &&
          other.baseUpdatedAt == baseUpdatedAt &&
          _sameFields(other.changedFields, changedFields) &&
          other.lastError == lastError &&
          other.lastTriedAt == lastTriedAt;

  @override
  int get hashCode => Object.hash(
    opId,
    kind,
    entityId,
    isDelete,
    queuedAt,
    tryCount,
    baseUpdatedAt,
    changedFields == null ? null : Object.hashAllUnordered(changedFields!),
    lastError,
    lastTriedAt,
  );

  static bool _sameFields(Set<String>? a, Set<String>? b) => a == null
      ? b == null
      : b != null && a.length == b.length && a.containsAll(b);

  @override
  String toString() =>
      'QueuedOperation($typeLabel $kind/$entityId, '
      'tries $tryCount)';
}

/// The state of one item, and the evidence behind it.
@immutable
final class ItemSyncState {
  const new({
    required this.status,
    this.operations = const [],
    this.reason,
    this.maxTryCount = 5,
  });

  static const synced = ItemSyncState(status: ItemSyncStatus.synced);

  final ItemSyncStatus status;

  /// The operations queued for this item, oldest first.
  final List<QueuedOperation> operations;

  /// Why it is waiting or stuck, in words; `null` when there is nothing to
  /// explain.
  final FailureReason? reason;

  /// The retry budget, so a sheet can say "attempt 2 of 5".
  final int maxTryCount;

  bool get isSynced => status == ItemSyncStatus.synced;

  /// Whether the user can do something about it.
  bool get needsAttention =>
      status == ItemSyncStatus.stuck || status == ItemSyncStatus.conflict;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ItemSyncState &&
          other.status == status &&
          other.reason == reason &&
          other.maxTryCount == maxTryCount &&
          listEquals(other.operations, operations);

  @override
  int get hashCode =>
      Object.hash(status, reason, maxTryCount, Object.hashAll(operations));

  @override
  String toString() => 'ItemSyncState(${status.name})';
}

/// Turns the outbox into one state per item.
///
/// Pure on purpose — no drift, no widgets, no clock: everything a screen
/// shows about an item comes from here, and it is checked state by state in
/// a plain unit test.
///
/// Precedence, most urgent first: a conflict the user must decide, then an
/// item that ran out of retries, then one that waits on the environment,
/// and only then the plain "what is queued" states.
Map<ItemKey, ItemSyncState> deriveItemSyncStates({
  required List<QueuedOperation> operations,
  required Set<ItemKey> conflicted,
  required Map<String, FailureReason> liveFailures,
  int maxTryCount = 5,
}) {
  final byItem = <ItemKey, List<QueuedOperation>>{};
  for (final op in operations) {
    byItem.putIfAbsent(op.key, () => []).add(op);
  }
  for (final key in conflicted) {
    byItem.putIfAbsent(key, () => []);
  }

  final states = <ItemKey, ItemSyncState>{};
  for (final MapEntry(key: key, value: queued) in byItem.entries) {
    final ops = queued.toList()
      ..sort((a, b) => a.queuedAt.compareTo(b.queuedAt));

    // The freshest thing known about why it is not through yet: the live
    // event if there is one, otherwise what the outbox stored.
    FailureReason? reason;
    for (final op in ops) {
      final live = liveFailures[op.opId];
      final stored = op.lastError;
      reason =
          live ?? (stored == null ? reason : describeStoredFailure(stored));
      if (live != null) break;
    }

    final status = _statusFor(
      ops: ops,
      isConflicted: conflicted.contains(key),
      reason: reason,
      maxTryCount: maxTryCount,
    );

    states[key] = ItemSyncState(
      status: status,
      operations: List.unmodifiable(ops),
      reason:
          status == ItemSyncStatus.waitingToRetry ||
              status == ItemSyncStatus.stuck
          ? reason
          : null,
      maxTryCount: maxTryCount,
    );
  }
  return states;
}

ItemSyncStatus _statusFor({
  required List<QueuedOperation> ops,
  required bool isConflicted,
  required FailureReason? reason,
  required int maxTryCount,
}) {
  if (isConflicted) return ItemSyncStatus.conflict;
  if (ops.isEmpty) return ItemSyncStatus.synced;

  if (ops.any((op) => op.tryCount >= maxTryCount)) return ItemSyncStatus.stuck;
  if (reason != null && reason.environmental) {
    return ItemSyncStatus.waitingToRetry;
  }

  // Otherwise what is actually queued. A delete is the most consequential
  // thing pending, so it wins over an earlier edit.
  if (ops.any((op) => op.isDelete)) return ItemSyncStatus.deleteNotSent;
  if (ops.every((op) => op.isCreate)) return ItemSyncStatus.onlyOnThisDevice;
  return ItemSyncStatus.changesNotSent;
}

/// A [QueuedOperation] out of an outbox row joined with its meta row.
QueuedOperation queuedOperationFrom(
  SyncOutboxData row,
  SyncOutboxMetaData? meta,
) => QueuedOperation(
  opId: row.opId,
  kind: row.kind,
  entityId: row.entityId,
  isDelete: row.op == OpType.delete,
  queuedAt: DateTime.fromMillisecondsSinceEpoch(row.ts, isUtc: true),
  tryCount: row.tryCount,
  baseUpdatedAt: row.baseUpdatedAt == null
      ? null
      : decodeOutboxTimestamp(row.baseUpdatedAt!),
  changedFields: _decodeChangedFields(row.changedFields),
  lastError: meta?.lastError,
  lastTriedAt: meta?.lastTriedAt == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(meta!.lastTriedAt!, isUtc: true),
);

/// `sync_outbox.base_updated_at` holds microseconds for anything after 1973
/// and milliseconds for older rows, so that the column could gain precision
/// without a schema change. The library keeps the codec internal; reading
/// the column for display means applying the same rule here.
DateTime decodeOutboxTimestamp(int stored) => stored.abs() >= 100000000000000
    ? DateTime.fromMicrosecondsSinceEpoch(stored, isUtc: true)
    : DateTime.fromMillisecondsSinceEpoch(stored, isUtc: true);

Set<String>? _decodeChangedFields(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    return (jsonDecode(raw) as List).cast<String>().toSet();
  } on Object {
    return null;
  }
}
