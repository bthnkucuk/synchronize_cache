import 'dart:async';
import 'dart:collection';

import 'package:collection/collection.dart' show DeepCollectionEquality;
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/internal/deep_equals.dart';
import 'package:offline_first_sync_drift/src/server_timestamp.dart';

/// Strategies and types for sync conflict resolution.

/// Conflict resolution strategy.
enum ConflictStrategy {
  /// Server version always wins.
  serverWins,

  /// Client version always wins (retry with force).
  clientWins,

  /// Version with a newer timestamp wins: the operation's time against the
  /// server version's, or a field of the record both sides write
  /// ([TableConflictConfig.timestampField]).
  lastWriteWins,

  /// Try to merge changes.
  merge,

  /// Manual resolution via callback.
  manual,

  /// Automatic smart merge without data loss.
  autoPreserve,
}

/// Conflict resolution result.
sealed class const ConflictResolution();

/// Accept server version.
class const AcceptServer() extends ConflictResolution;

/// Accept client version: pushed again, based on the version the conflict
/// was decided against — a `409` to it asks again; forced under `clientWins`.
class const AcceptClient() extends ConflictResolution;

/// Use merged data: [mergedData] is pushed for an upsert, based on the
/// version it was merged against. [mergeInfo]
/// says which fields came from which side, for `DataMergedEvent`; without
/// it the engine works that out ([ConflictUtils.mergeInfoOf]). For a
/// delete, nothing can be merged into: the server's version is kept and the
/// delete dropped.
final class const AcceptMerged(
  final Map<String, Object?> mergedData, {
  final MergeInfo? mergeInfo,
}) extends ConflictResolution;

/// Data merge metadata: [localFields] name what the merge took from the
/// local side, [serverFields] what it took from the server where that
/// differs from the local value.
final class const MergeInfo({
  required final Set<String> localFields,
  required final Set<String> serverFields,
});

/// Defer resolution (keep operation in outbox): the next sync pushes it
/// again, meets the conflict again and asks again. Meanwhile the conflict
/// is written down with its operation, so it is still known after a
/// restart (`SyncEngine.getUnresolvedConflicts`,
/// `SyncEngine.resumeConflicts`).
class const DeferResolution() extends ConflictResolution;

/// Discard operation (remove from outbox): the row becomes the server's
/// version the conflict reported — unless newer operations of the row are
/// queued, which are re-based onto it and own the row until they are
/// through.
class const DiscardOperation() extends ConflictResolution;

/// Conflict details.
class Conflict {
  const Conflict({
    required this.kind,
    required this.entityId,
    required this.opId,
    required this.localData,
    required this.serverData,
    required this.localTimestamp,
    required this.serverTimestamp,
    this.serverVersion,
    this.changedFields,
    this.operationType = OpType.upsert,
  });

  /// Entity kind.
  final String kind;

  /// Entity ID.
  final String entityId;

  /// Operation ID.
  final String opId;

  /// Local client data.
  final Map<String, Object?> localData;

  /// Server data.
  final Map<String, Object?> serverData;

  /// Local change timestamp.
  final DateTime localTimestamp;

  /// Server change timestamp.
  final DateTime serverTimestamp;

  /// Server version (ETag, version number).
  final String? serverVersion;

  /// Fields changed by the client.
  final Set<String>? changedFields;

  /// The operation that ran into the conflict: [OpType.upsert] (an edit or
  /// a creation) or [OpType.delete]. The engine always sets it; a conflict
  /// made by hand is an upsert unless it says otherwise.
  final String operationType;

  /// Whether the operation is a delete — deleted here, changed elsewhere.
  /// [localData] is empty then: a delete carries no row.
  bool get isDelete => operationType == OpType.delete;

  /// Whether the server's row is a tombstone: it carries a `deleted_at` (or
  /// `deletedAt`). With [isDelete] false that is "edited here, deleted
  /// elsewhere" — see "An edit against a tombstone" in
  /// `docs/conflict-resolution.md` for what each resolution does with it.
  bool get isServerDeleted => _serverDeletedAtValue != null;

  /// When the server deleted the row, when [isServerDeleted] and its
  /// `deleted_at` is a timestamp this library can read
  /// ([parseServerTimestamp]); null otherwise.
  DateTime? get serverDeletedAt =>
      tryParseServerTimestamp(_serverDeletedAtValue);

  Object? get _serverDeletedAtValue =>
      serverData[SyncFields.deletedAtSnake] ?? serverData[SyncFields.deletedAt];

  @override
  String toString() =>
      'Conflict(kind: $kind, id: $entityId, '
      '${isDelete ? 'delete, ' : ''}'
      '${isServerDeleted ? 'server deleted, ' : ''}'
      'local: ${localTimestamp.toIso8601String()}, '
      'server: ${serverTimestamp.toIso8601String()})';
}

/// Callback for manual conflict resolution.
typedef ConflictResolver = FutureOr<ConflictResolution> Function(
  Conflict conflict,
);

/// Callback for data merging.
typedef MergeFunction = Map<String, Object?> Function(
  Map<String, Object?> local,
  Map<String, Object?> server,
);

/// Push operation result.
sealed class const PushResult();

/// Operation pushed successfully.
final class const PushSuccess({
  final Map<String, Object?>? serverData,
  final String? serverVersion,
}) extends PushResult;

/// Conflict during push.

final class PushConflict extends PushResult {
  const PushConflict({
    required this.serverData,
    required this.serverTimestamp,
    this.serverVersion,
  });

  /// Current server data.
  final Map<String, Object?> serverData;

  /// Server data timestamp.
  final DateTime serverTimestamp;

  /// Server version.
  final String? serverVersion;
}

/// Entity not found on server (for update/delete).
final class const PushNotFound() extends PushResult;

/// Push error (not a conflict).
final class const PushError(final Object error, [final StackTrace? stackTrace])
    extends PushResult;

/// Conflict utility functions.
abstract final class ConflictUtils {
  /// System fields that should not be merged.
  static const systemFields = {
    SyncFields.id,
    SyncFields.idUpper,
    SyncFields.uuid,
    SyncFields.updatedAt,
    SyncFields.updatedAtSnake,
    SyncFields.createdAt,
    SyncFields.createdAtSnake,
    SyncFields.deletedAt,
    SyncFields.deletedAtSnake,
  };

  /// Default merge: the server's fields with every local field that is not
  /// null laid over them. It does not know which fields the client changed,
  /// so a local value the user never touched wins too, and a field cleared
  /// on purpose keeps the server's value; [preservingMerge] with
  /// `changedFields` takes only the edit's own fields.
  static Map<String, Object?> defaultMerge(
    Map<String, Object?> local,
    Map<String, Object?> server,
  ) {
    final merged = Map<String, Object?>.from(server);
    for (final entry in local.entries) {
      if (entry.value != null) {
        merged[entry.key] = entry.value;
      }
    }
    return merged;
  }

  /// Deep merge for nested objects.
  static Map<String, Object?> deepMerge(
    Map<String, Object?> local,
    Map<String, Object?> server,
  ) {
    final merged = <String, Object?>{};

    final allKeys = {...local.keys, ...server.keys};

    for (final key in allKeys) {
      final localValue = local[key];
      final serverValue = server[key];

      if (localValue is Map<String, Object?> &&
          serverValue is Map<String, Object?>) {
        merged[key] = deepMerge(localValue, serverValue);
      } else if (local.containsKey(key)) {
        merged[key] = localValue;
      } else {
        merged[key] = serverValue;
      }
    }

    return merged;
  }

  /// Smart merge that preserves ALL data without loss.
  ///
  /// Rules:
  /// - System fields always come from server
  /// - If [changedFields] is provided, only those local fields are applied
  /// - If local value is non-null and server value is null, use local
  /// - Lists are merged as union
  /// - Nested objects are merged recursively
  ///
  /// [PreservingMergeResult.serverFields] names the fields whose merged
  /// value is (or has a part of) the server's and differs from the local
  /// one — system fields included: an edit merged into a row the server
  /// deleted keeps the server's `deleted_at`, and says so. A field both
  /// sides hold alike is named by neither set, unless the edit changed it
  /// ([PreservingMergeResult.localFields]). Two timestamps of the system
  /// fields that are the same moment written two ways are alike.
  static PreservingMergeResult preservingMerge(
    Map<String, Object?> local,
    Map<String, Object?> server, {
    Set<String>? changedFields,
  }) =>
      _preservingMerge(local, server, changedFields: changedFields, root: true);

  static PreservingMergeResult _preservingMerge(
    Map<String, Object?> local,
    Map<String, Object?> server, {
    Set<String>? changedFields,
    required bool root,
  }) {
    final result = Map<String, Object?>.from(server);
    final localFieldsUsed = <String>{};
    final serverFieldsUsed = <String>{};
    final handledServerKeys = <String>{};

    for (final key in local.keys) {
      // Top-level system fields always come from server; nested objects may
      // legitimately carry domain keys named `id`, `uuid`, `updated_at`, etc.
      if (root && systemFields.contains(key)) continue;

      // If changedFields is provided, apply only those fields.
      if (changedFields != null && !changedFields.contains(key)) {
        continue;
      }

      final localVal = local[key];
      final serverVal = server[key];

      // Both null: values are alike, nothing to add to either set.
      if (localVal == null && serverVal == null) {
        handledServerKeys.add(key);
        continue;
      }

      // Local is present and server is missing: use local.
      if (localVal != null && serverVal == null) {
        result[key] = localVal;
        localFieldsUsed.add(key);
        handledServerKeys.add(key);
        continue;
      }

      // Local is null and server is present. When the caller told us which
      // fields the user changed, a null here is a deliberate clear and must
      // win; without that information keep the server value.
      if (localVal == null && serverVal != null) {
        if (changedFields != null) {
          result[key] = null;
          localFieldsUsed.add(key);
        } else {
          serverFieldsUsed.add(key);
        }
        handledServerKeys.add(key);
        continue;
      }

      // Both present: smart merge by value type.
      if (localVal is List && serverVal is List) {
        result[key] = _mergeLists(localVal, serverVal);
        localFieldsUsed.add(key);
        if (!deepEquals(localVal, serverVal)) {
          serverFieldsUsed.add(key);
        }
        handledServerKeys.add(key);
      } else if (localVal is Map<String, Object?> &&
          serverVal is Map<String, Object?>) {
        final nestedResult = _preservingMerge(localVal, serverVal, root: false);
        result[key] = nestedResult.data;
        if (nestedResult.localFields.isNotEmpty) {
          localFieldsUsed.add(key);
        }
        if (nestedResult.serverFields.isNotEmpty) {
          serverFieldsUsed.add(key);
        }
        handledServerKeys.add(key);
      } else {
        // Primitive values: use local (user changed it).
        result[key] = localVal;
        localFieldsUsed.add(key);
        handledServerKeys.add(key);
      }
    }

    // Remaining server fields not overwritten/merged above: record as
    // server-sourced whenever their value differs from local.
    for (final key in server.keys) {
      if (handledServerKeys.contains(key)) continue;
      if (!_alike(key, local[key], server[key])) {
        serverFieldsUsed.add(key);
      }
    }

    return PreservingMergeResult(
      data: result,
      localFields: localFieldsUsed,
      serverFields: serverFieldsUsed,
    );
  }

  /// Which fields of [merged], a merge of [local] and [server], came from
  /// which side: [MergeInfo.localFields] holds the fields whose merged value
  /// is the local one and not the server's, [MergeInfo.serverFields] those
  /// whose merged value is the server's and not the local one. A field both
  /// sides hold alike, or one set to a value of neither side, is in
  /// neither. Values compare as [preservingMerge] compares them — as JSON,
  /// and the timestamp system fields as moments.
  ///
  /// What a [DataMergedEvent] says of a merge that came without a
  /// [MergeInfo]: the `merge` strategy's, a resolver's `AcceptMerged`.
  static MergeInfo mergeInfoOf(
    Map<String, Object?> local,
    Map<String, Object?> server,
    Map<String, Object?> merged,
  ) {
    final localFields = <String>{};
    final serverFields = <String>{};
    for (final MapEntry(:key, :value) in merged.entries) {
      final isLocal = _alike(key, value, local[key]);
      final isServer = _alike(key, value, server[key]);
      if (isLocal && !isServer) localFields.add(key);
      if (isServer && !isLocal) serverFields.add(key);
    }
    return MergeInfo(localFields: localFields, serverFields: serverFields);
  }

  /// [_alike], for the engine's own code: whether the values of [key] on
  /// the two sides are the same.
  @internal
  static bool sameValue(String key, Object? local, Object? server) =>
      _alike(key, local, server);

  /// Whether [local] and [server], the values of [key], are the same: equal
  /// JSON, or — for the timestamp system fields — the same moment, however
  /// either side wrote it (`…12:00:00Z` and `…12:00:00.000Z`). A missing
  /// value is null.
  static bool _alike(String key, Object? local, Object? server) {
    if (deepEquals(local, server)) return true;
    if (local == null || server == null) return false;
    if (!_timestampFields.contains(key)) return false;
    final localTime = tryParseServerTimestamp(local);
    final serverTime = tryParseServerTimestamp(server);
    return localTime != null &&
        serverTime != null &&
        localTime.isAtSameMomentAs(serverTime);
  }

  static const _timestampFields = {
    SyncFields.updatedAt,
    SyncFields.updatedAtSnake,
    SyncFields.createdAt,
    SyncFields.createdAtSnake,
    SyncFields.deletedAt,
    SyncFields.deletedAtSnake,
  };

  /// Merge lists: the server's items, then the local items the server does
  /// not have, in local order.
  ///
  /// An item with an id ([_listItemId]) is the server's item with the same
  /// id; any other item is one the server has when it holds an equal one.
  static List<Object?> _mergeLists(List<Object?> local, List<Object?> server) {
    // Looking every local item up in the server list one by one cost
    // O(n·m), which lists of a few thousand items turned into a pause on
    // every conflict. The server list is indexed once instead.
    final serverIds = <Object?>{};
    // A plain `Set` compares maps and lists by identity and would take an
    // equal, separately decoded item for a new one on every conflict.
    // `DeepCollectionEquality.hash` agrees with `deepEquals` on JSON values:
    // maps hash alike whatever their key order, lists element by element,
    // numbers that are `==` (1 and 1.0) alike. NaN, the one value
    // `deepEquals` treats specially, cannot come out of JSON.
    final serverValues = HashSet<Object?>(
      equals: deepEquals,
      hashCode: const DeepCollectionEquality().hash,
    );
    for (final item in server) {
      if (_listItemId(item) case final Object id) {
        serverIds.add(id);
      } else {
        serverValues.add(item);
      }
    }

    final result = List<Object?>.from(server);
    for (final item in local) {
      final onServer = switch (_listItemId(item)) {
        final Object id => serverIds.contains(id),
        null => serverValues.contains(item),
      };
      if (!onServer) result.add(item);
    }
    return result;
  }

  /// The id of a list item: the `id` of a map, unless it is null.
  ///
  /// A null id identifies nothing, so such an item is compared by value like
  /// one without an id. It used to be the same item as every server map
  /// without an id, and the local item — data this merge promises to keep —
  /// vanished whenever the server list held one.
  static Object? _listItemId(Object? item) =>
      item is Map ? item[SyncFields.id] : null;

  /// Extract timestamp from JSON data in UTC using [parseServerTimestamp].
  static DateTime? extractTimestamp(Map<String, Object?> data) =>
      tryParseServerTimestamp(
        data[SyncFields.updatedAt] ?? data[SyncFields.updatedAtSnake],
      );
}

/// `preservingMerge` result with field source information.
class PreservingMergeResult {
  const PreservingMergeResult({
    required this.data,
    required this.localFields,
    required this.serverFields,
  });

  /// Merged data.
  final Map<String, Object?> data;

  /// Fields taken from local data.
  final Set<String> localFields;

  /// Fields taken from server data where they differ from the local value,
  /// system fields included (see [ConflictUtils.preservingMerge]).
  final Set<String> serverFields;
}
