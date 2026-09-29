import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// An in-memory server that follows docs/backend-transport.md: it stamps
/// every write with a new `updated_at`, answers a write whose
/// `_baseUpdatedAt` is not its version with a conflict carrying its record,
/// keeps a deleted row as a tombstone (`deleted_at`), and serves pulls with
/// keyset paging over `(updated_at, id)`.
///
/// Rows are stored as JSON, as a server would send them.
class VersionedServer implements TransportAdapter {
  VersionedServer({DateTime? start})
    : now = start ?? DateTime.utc(2026, 5, 1, 12);

  /// The rows, tombstones included, by id.
  final Map<String, Map<String, Object?>> rows = {};

  /// Every op that reached the server, in order (pushes and force pushes).
  final List<Op> dispatched = [];

  /// The ops of every `push` call.
  final List<List<Op>> batches = [];

  /// The ops that were force-pushed.
  final List<Op> forced = [];

  /// The ids asked for by `fetch`.
  final List<String> fetched = [];

  /// Runs when a `push` arrives, before it is answered — an edit made while
  /// the push is on its way.
  Future<void> Function(List<Op> ops)? onPush;

  /// An answer of the test's own for [Op]; `null` lets the server decide.
  PushResult? Function(Op op)? answer;

  /// The answer to `fetch`; `null` answers with the row the server holds.
  FetchResult? Function(String id)? onFetch;

  /// The server's clock: the time of its latest write. Set it, and the next
  /// write is stamped a second after that.
  DateTime now;

  DateTime _tick() => now = now.add(const Duration(seconds: 1));

  /// The version of [id], as the server has it.
  DateTime versionOf(String id) =>
      DateTime.parse(rows[id]!['updated_at']! as String);

  /// A write by another device: [fields] over the row, with a new version.
  Map<String, Object?> writeAsAnotherDevice(
    String id,
    Map<String, Object?> fields,
  ) => rows[id] = {
    ...?rows[id],
    'id': id,
    ...fields,
    'updated_at': _tick().toIso8601String(),
  };

  /// A delete by another device: the row becomes a tombstone.
  Map<String, Object?> deleteAsAnotherDevice(String id) {
    final at = _tick().toIso8601String();
    return rows[id] = {
      ...?rows[id],
      'id': id,
      'deleted_at': at,
      'updated_at': at,
    };
  }

  static DateTime? baseOf(Op op) => switch (op) {
    UpsertOp(:final baseUpdatedAt) => baseUpdatedAt,
    DeleteOp(:final baseUpdatedAt) => baseUpdatedAt,
  };

  PushResult _apply(Op op, {required bool force}) {
    dispatched.add(op);
    final own = force ? null : answer?.call(op);
    if (own != null) return own;

    final current = rows[op.id];
    final base = baseOf(op);
    if (!force &&
        current != null &&
        base != null &&
        !versionOf(op.id).isAtSameMomentAs(base)) {
      return PushConflict(
        serverData: current,
        serverTimestamp: versionOf(op.id),
      );
    }

    switch (op) {
      case UpsertOp(:final payloadJson):
        final row = {
          ...payloadJson,
          'deleted_at': null,
          'updated_at': _tick().toIso8601String(),
        };
        rows[op.id] = row;
        return PushSuccess(serverData: row);
      case DeleteOp():
        if (current == null) return const PushNotFound();
        final at = _tick().toIso8601String();
        rows[op.id] = {...current, 'deleted_at': at, 'updated_at': at};
        return const PushSuccess();
    }
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    batches.add(ops);
    await onPush?.call(ops);
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(opId: op.opId, result: _apply(op, force: false)),
      ],
    );
  }

  @override
  Future<PushResult> forcePush(Op op) async {
    forced.add(op);
    return _apply(op, force: true);
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    final since = updatedSince.toUtc();
    final after = afterId ?? '';
    final matching =
        rows.values.where((row) {
          final at = DateTime.parse(row['updated_at']! as String);
          return at.isAfter(since) ||
              (at.isAtSameMomentAs(since) &&
                  (row['id']! as String).compareTo(after) > 0);
        }).toList()..sort((a, b) {
          final byTime = DateTime.parse(a['updated_at']! as String)
              .compareTo(DateTime.parse(b['updated_at']! as String));
          return byTime != 0
              ? byTime
              : (a['id']! as String).compareTo(b['id']! as String);
        });
    return PullPage(items: matching.take(pageSize).toList());
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async {
    fetched.add(id);
    final own = onFetch?.call(id);
    if (own != null) return own;
    final row = rows[id];
    if (row == null || row['deleted_at'] != null) return const FetchNotFound();
    return FetchSuccess(data: row);
  }

  @override
  Future<bool> health() async => true;
}
