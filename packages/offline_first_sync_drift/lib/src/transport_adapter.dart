import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:offline_first_sync_drift/src/op.dart';

/// Pull result: list of JSON items and next page pointer.
///
/// [items] are the page's records, tombstones included, in the order the
/// server pages them — by `updated_at`, then id: the engine moves its cursor
/// to the last one. [nextPageToken] is the server's token for the next page,
/// when it pages with tokens; the engine sends it back as `pageToken`,
/// together with the cursor it has reached. Without one the engine pages on
/// by its cursor (`updatedSince`, `afterId`) while pages come back full, and
/// stops at a page shorter than the page size.
@immutable
final class const PullPage({
  required final List<Map<String, Object?>> items,
  final String? nextPageToken,
});

/// Push result for a single operation: [result] is the server's answer to
/// the operation [opId].
@immutable
final class const OpPushResult({
  required final String opId,
  required final PushResult result,
}) {
  /// Whether [result] is a [PushSuccess].
  bool get isSuccess => result is PushSuccess;

  /// Whether [result] is a [PushConflict].
  bool get isConflict => result is PushConflict;

  /// Whether [result] is a [PushNotFound].
  bool get isNotFound => result is PushNotFound;

  /// Whether [result] is a [PushError].
  bool get isError => result is PushError;
}

/// Push result for a batch of operations.
@immutable
final class const BatchPushResult({required final List<OpPushResult> results}) {
  /// Whether all operations succeeded.
  bool get allSuccess => results.every((r) => r.isSuccess);

  /// Whether there are conflicts.
  bool get hasConflicts => results.any((r) => r.isConflict);

  /// Whether there are errors.
  bool get hasErrors => results.any((r) => r.isError);

  /// Conflict operations.
  Iterable<OpPushResult> get conflicts => results.where((r) => r.isConflict);

  /// Successful operations.
  Iterable<OpPushResult> get successes => results.where((r) => r.isSuccess);

  /// Failed operations.
  Iterable<OpPushResult> get errors => results.where((r) => r.isError);
}

/// Network transport interface.
abstract interface class const TransportAdapter() {
  /// Pull a page of data from the server.
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  });

  /// Push operations to the server.
  /// Returns a per-operation result, including conflicts.
  Future<BatchPushResult> push(List<Op> ops);

  /// Force-push an operation (ignore version conflict).
  /// Used by the `clientWins` strategy.
  Future<PushResult> forcePush(Op op);

  /// Fetch the current server version of an entity.
  Future<FetchResult> fetch({required String kind, required String id});

  /// Check server availability.
  Future<bool> health();
}

/// Result of fetching a single entity.
sealed class const FetchResult();

/// Entity found: [data] is the record as the server has it, [version] its
/// version when the transport reads one.
final class const FetchSuccess({
  required final Map<String, Object?> data,
  final String? version,
}) extends FetchResult;

/// Entity not found.
final class const FetchNotFound() extends FetchResult;

/// Fetch error: the server could not be asked, or answered with an error.
/// [error] is what the transport met, [stackTrace] where.
final class const FetchError(final Object error, [final StackTrace? stackTrace])
    extends FetchResult;
