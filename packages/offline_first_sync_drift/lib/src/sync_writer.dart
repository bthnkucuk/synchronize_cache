import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/changed_fields.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/op_id.dart';
import 'package:offline_first_sync_drift/src/sync_clock.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';

export 'package:offline_first_sync_drift/src/sync_clock.dart' show SyncClock;

/// Generates ids for outbox operations.
typedef OpIdFactory = String Function();

/// High-level DX wrapper for local writes + outbox enqueue.
///
/// Keeps the low-level escape hatch (`db.enqueue(Op)`) intact, but removes
/// boilerplate like opId/now/kind/toJson from typical CRUD flows.
///
/// An edit of a row whose previous edit is still queued and not taken by a
/// push yet is folded into that operation ([coalesce]): three edits before a
/// push are one operation and one request.
class SyncWriter<DB extends GeneratedDatabase> {
  SyncWriter(
    this.db, {
    OpIdFactory? opIdFactory,
    SyncClock? clock,
    this.coalesce = true,
  }) : opIdFactory = opIdFactory ?? OpId.v4,
       clock = clock ?? (() => DateTime.now().toUtc()),
       _syncDb = _requireSyncDb(db);

  final DB db;
  final OpIdFactory opIdFactory;
  final SyncClock clock;
  final SyncDatabaseMixin _syncDb;

  /// Whether an upsert is folded into the queued, untaken upsert of the same
  /// row ([SyncDatabaseMixin.enqueueCoalescing]) instead of being queued as
  /// an operation of its own. Default `true`.
  ///
  /// With `false` every write is an operation and a request, as it used to be:
  /// for a server that must see every edit on its own (an audit trail of
  /// requests), or a test that counts them.
  final bool coalesce;

  /// Create a typed writer bound to a registered [SyncableTable].
  SyncEntityWriter<T, DB> forTable<T>(SyncableTable<T> table) =>
      SyncEntityWriter<T, DB>._(
        db: db,
        syncDb: _syncDb,
        table: table,
        opIdFactory: opIdFactory,
        clock: clock,
        coalesce: coalesce,
      );

  static SyncDatabaseMixin _requireSyncDb(GeneratedDatabase db) {
    if (db is SyncDatabaseMixin) return db;
    throw ArgumentError(
      'Database must implement SyncDatabaseMixin. '
      'Add "with SyncDatabaseMixin" to your database class.',
    );
  }
}

/// A typed writer for a single entity kind/table.
@immutable
class SyncEntityWriter<T, DB extends GeneratedDatabase> {
  const SyncEntityWriter._({
    required this._db,
    required this._syncDb,
    required this._table,
    required this._opIdFactory,
    required this._clock,
    required this._coalesce,
  });

  final DB _db;
  final SyncDatabaseMixin _syncDb;
  final SyncableTable<T> _table;
  final OpIdFactory _opIdFactory;
  final SyncClock _clock;
  final bool _coalesce;

  /// Queues [op]: folded into the queued operation of its row when the
  /// writer coalesces and that operation can take it.
  Future<void> _enqueue(Op op) async {
    if (_coalesce) {
      await _syncDb.enqueueCoalescing(op);
    } else {
      await _syncDb.enqueue(op);
    }
  }

  String _entityId(T entity) => _table.idOf(entity);

  // `Map<String, dynamic>` already is a `Map<String, Object?>`: no `cast`,
  // which would wrap the map and type-check every read of it.
  Map<String, Object?> _payload(T entity) => _table.toJson(entity);

  /// Run a local write and enqueue [op] atomically.
  ///
  /// An upsert of a row whose previous upsert is still queued and not taken
  /// by a push is folded into it, unless the writer was made with
  /// `coalesce: false`; see [SyncDatabaseMixin.enqueueCoalescing]. The
  /// operation that goes out then has the queued one's `opId`, not [op]'s.
  Future<void> writeAndEnqueueOp({
    required Future<void> Function() localWrite,
    required Op op,
  }) async {
    await _db.transaction(() async {
      await localWrite();
      await _enqueue(op);
    });
    // Notify after the transaction has committed. If the transaction throws,
    // control never reaches here, so the hook is not fired on rollback.
    _syncDb.notifyOutboxCommitted(op.kind);
  }

  /// Insert [entity] into local DB and enqueue an upsert operation.
  Future<void> insertAndEnqueue(
    T entity, {
    String? opId,
    DateTime? localTimestamp,
  }) async {
    final ts = (localTimestamp ?? _clock()).toUtc();
    final id = _entityId(entity);
    final op = UpsertOp.create(
      kind: _table.kind,
      id: id,
      localTimestamp: ts,
      opId: opId ?? _opIdFactory(),
      payloadJson: _payload(entity),
    );

    await writeAndEnqueueOp(
      localWrite: () async {
        await _db.into(_table.table).insert(_table.getInsertable(entity));
      },
      op: op,
    );
  }

  /// Replace [entity] in local DB and enqueue an upsert operation.
  ///
  /// [baseUpdatedAt] is required for conflict detection for updates.
  /// [changedFields] should include only fields changed by the user.
  Future<void> replaceAndEnqueue(
    T entity, {
    required DateTime baseUpdatedAt,
    Set<String>? changedFields,
    String? opId,
    DateTime? localTimestamp,
  }) => _replaceAndEnqueue(
    entity,
    payload: _payload(entity),
    baseUpdatedAt: baseUpdatedAt,
    changedFields: changedFields,
    opId: opId,
    localTimestamp: localTimestamp,
  );

  Future<void> _replaceAndEnqueue(
    T entity, {
    required Map<String, Object?> payload,
    required DateTime baseUpdatedAt,
    Set<String>? changedFields,
    String? opId,
    DateTime? localTimestamp,
  }) async {
    final ts = (localTimestamp ?? _clock()).toUtc();
    final id = _entityId(entity);
    final op = UpsertOp.create(
      kind: _table.kind,
      id: id,
      localTimestamp: ts,
      opId: opId ?? _opIdFactory(),
      payloadJson: payload,
      baseUpdatedAt: baseUpdatedAt,
      changedFields: changedFields,
    );

    await writeAndEnqueueOp(
      localWrite: () async {
        await _db.update(_table.table).replace(_table.getInsertable(entity));
      },
      op: op,
    );
  }

  /// Replace [after] in local DB and enqueue an upsert operation with
  /// automatically calculated `changedFields`.
  Future<void> replaceAndEnqueueDiff({
    required T before,
    required T after,
    required DateTime baseUpdatedAt,
    Set<String> ignoredFields = ChangedFieldsDiff.defaultIgnoredFields,
    String? opId,
    DateTime? localTimestamp,
  }) async {
    // `toJson` is the app's code and may be costly: serialize `after` once,
    // for the diff and for the op.
    final payload = _payload(after);
    final changedFields = ChangedFieldsDiff.diffOrNullMaps(
      _payload(before),
      payload,
      ignoredFields: ignoredFields,
    );

    await _replaceAndEnqueue(
      after,
      payload: payload,
      baseUpdatedAt: baseUpdatedAt,
      changedFields: changedFields,
      opId: opId,
      localTimestamp: localTimestamp,
    );
  }

  /// Enqueue a delete operation (no local write).
  Future<void> enqueueDelete({
    required String id,
    DateTime? baseUpdatedAt,
    String? opId,
    DateTime? localTimestamp,
  }) async {
    final op = DeleteOp.create(
      kind: _table.kind,
      id: id,
      baseUpdatedAt: baseUpdatedAt,
      opId: opId ?? _opIdFactory(),
      localTimestamp: (localTimestamp ?? _clock()).toUtc(),
    );
    await _enqueue(op);
    _syncDb.notifyOutboxCommitted(op.kind);
  }

  /// Run a custom local write and enqueue a delete operation atomically.
  Future<void> writeAndEnqueueDelete({
    required Future<void> Function() localWrite,
    required String id,
    DateTime? baseUpdatedAt,
    String? opId,
    DateTime? localTimestamp,
  }) async {
    final op = DeleteOp.create(
      kind: _table.kind,
      id: id,
      baseUpdatedAt: baseUpdatedAt,
      opId: opId ?? _opIdFactory(),
      localTimestamp: (localTimestamp ?? _clock()).toUtc(),
    );
    await writeAndEnqueueOp(localWrite: localWrite, op: op);
  }
}

/// Convenience accessors on Drift databases.
extension SyncWriterDatabaseExtension<DB extends GeneratedDatabase> on DB {
  /// Create a [SyncWriter] for this database.
  ///
  /// Throws if the database does not implement [SyncDatabaseMixin].
  /// [coalesce]: see [SyncWriter.coalesce].
  SyncWriter<DB> syncWriter({
    OpIdFactory? opIdFactory,
    SyncClock? clock,
    bool coalesce = true,
  }) => SyncWriter<DB>(
    this,
    opIdFactory: opIdFactory,
    clock: clock,
    coalesce: coalesce,
  );
}
