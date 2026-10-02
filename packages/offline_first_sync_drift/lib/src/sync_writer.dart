import 'package:drift/drift.dart' show CouldNotRollBackException;
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/changed_fields.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/internal/sqlite_errors.dart';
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
///
/// [DB] is a database `with SyncDatabaseMixin`: one without it does not
/// compile (it used to be an [ArgumentError] when the writer was made).
class SyncWriter<DB extends SyncDatabaseMixin> {
  SyncWriter(
    this.db, {
    OpIdFactory? opIdFactory,
    SyncClock? clock,
    this.coalesce = true,
  }) : opIdFactory = opIdFactory ?? OpId.v4,
       clock = clock ?? (() => DateTime.now().toUtc());

  final DB db;
  final OpIdFactory opIdFactory;
  final SyncClock clock;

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
        table: table,
        opIdFactory: opIdFactory,
        clock: clock,
        coalesce: coalesce,
      );
}

/// A typed writer for a single entity kind/table.
@immutable
class SyncEntityWriter<T, DB extends SyncDatabaseMixin> {
  const SyncEntityWriter._({
    required this._db,
    required this._table,
    required this._opIdFactory,
    required this._clock,
    required this._coalesce,
  });

  final DB _db;
  final SyncableTable<T> _table;
  final OpIdFactory _opIdFactory;
  final SyncClock _clock;
  final bool _coalesce;

  /// Queues [op]: folded into the queued operation of its row when the
  /// writer coalesces and that operation can take it.
  Future<void> _enqueue(Op op) async {
    if (_coalesce) {
      await _db.enqueueCoalescing(op);
    } else {
      await _db.enqueue(op);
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
  ///
  /// A write SQLite rolls back by itself — on a full disk, an I/O error —
  /// throws a [DatabaseException] that names SQLite's code (`SQLITE_FULL`),
  /// whose cause is SQLite's error; neither the row nor the operation is
  /// written. It used to be drift's `CouldNotRollBackException` ("cannot
  /// rollback - no transaction is active"), the full disk two causes down.
  /// Any other failure — a constraint the row breaks, the app's own
  /// [localWrite] throwing — is thrown as it was.
  ///
  /// Text must be valid UTF-16: a string of an upsert's payload — or one in
  /// a list or a map inside it — with half of a surrogate pair is refused
  /// with an [ArgumentError] that names its field (`title`, `tags[1]`,
  /// `meta.note`), before anything is written. SQLite keeps text as UTF-8,
  /// where half a pair has no form: it was stored as U+FFFD here and on every
  /// other device, while the server kept it as sent — the two differed,
  /// silently, until the row was next edited. A string cut by code units
  /// (`substring`) through an emoji is the usual way to make one; cut by
  /// characters instead (`package:characters`).
  Future<void> writeAndEnqueueOp({
    required Future<void> Function() localWrite,
    required Op op,
  }) async {
    if (op case UpsertOp(:final payloadJson)) _refuseInvalidText(payloadJson);
    try {
      await _db.transaction(() async {
        await localWrite();
        await _enqueue(op);
      });
    } on CouldNotRollBackException catch (e, st) {
      final sqlite = sqliteErrorOf(e, st);
      final what = sqlite == null
          ? '${e.cause}'
          : '${sqliteCodeName(sqlite.extendedCode)}: '
                '${firstLineOf(sqlite.error)}';
      throw DatabaseException(
        'The local write of "${op.kind}" ${op.id} was not stored ($what); '
        'neither the row nor its operation was written',
        sqlite?.error ?? e.cause,
        sqlite?.stackTrace ?? e.originalStackTrace,
      );
    }
    // Notify after the transaction has committed. If the transaction throws,
    // control never reaches here, so the hook is not fired on rollback.
    _db.notifyOutboxCommitted(op.kind);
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
    _db.notifyOutboxCommitted(op.kind);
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

/// Convenience accessors on databases `with SyncDatabaseMixin` — and only on
/// those: a database without it has no outbox to write to.
extension SyncWriterDatabaseExtension<DB extends SyncDatabaseMixin> on DB {
  /// Create a [SyncWriter] for this database.
  ///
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

/// Throws an [ArgumentError] naming the first value of [payload] — a
/// string, or one in a list or a map inside it — that is not valid UTF-16;
/// see [SyncEntityWriter.writeAndEnqueueOp].
void _refuseInvalidText(Map<String, Object?> payload) {
  void check(Object? value, String path) {
    switch (value) {
      case final String text:
        final at = _loneSurrogateAt(text);
        if (at >= 0) {
          final unit = text.codeUnitAt(at).toRadixString(16).toUpperCase();
          throw ArgumentError(
            'has half of a character at index $at of ${text.length}: '
            'U+$unit, a surrogate without its pair. SQLite would store it as '
            'U+FFFD here and on every other device, while the server keeps '
            'it as sent. Text must be valid UTF-16: cut it by characters '
            '(package:characters), not by code units.',
            path,
          );
        }
      case final List<Object?> list:
        for (final (i, element) in list.indexed) {
          check(element, '$path[$i]');
        }
      case final Map<Object?, Object?> map:
        for (final MapEntry(:key, :value) in map.entries) {
          check(value, '$path.$key');
        }
    }
  }

  for (final MapEntry(:key, :value) in payload.entries) {
    check(value, key);
  }
}

/// The index of the first code unit of [text] that is half of a surrogate
/// pair on its own — a high one not followed by a low one, a low one not
/// preceded by a high one — or -1.
int _loneSurrogateAt(String text) {
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit < 0xD800 || unit > 0xDFFF) continue;
    if (unit <= 0xDBFF && i + 1 < text.length) {
      final next = text.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        i++;
        continue;
      }
    }
    return i;
  }
  return -1;
}
