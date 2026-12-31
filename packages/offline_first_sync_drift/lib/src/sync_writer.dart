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
/// Keeps the low-level escape hatch (`db.outbox.enqueue(Op)`) intact, but removes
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
  /// row (`OutboxService.enqueueCoalescing`) instead of being queued as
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

  /// Enqueue an outbox-only [op] (no local table write), validating its id and
  /// payload text and notifying [SyncConfig.pushOnEnqueue] listeners after
  /// commit.
  Future<void> enqueueOp(Op op) =>
      _persistAndNotify(db, op: op, coalesce: coalesce);

  /// Enqueue an outbox-only upsert operation (for example, for a kind
  /// registered in `SyncEngine.outboxOnlyKinds`) with id/text validation and
  /// post-commit `pushOnEnqueue` notification.
  Future<void> enqueueUpsert({
    required String kind,
    required String id,
    required Map<String, Object?> payloadJson,
    String? opId,
    DateTime? localTimestamp,
    DateTime? baseUpdatedAt,
    Set<String>? changedFields,
  }) => enqueueOp(
    UpsertOp.create(
      kind: kind,
      id: id,
      localTimestamp: (localTimestamp ?? clock()).toUtc(),
      opId: opId ?? opIdFactory(),
      payloadJson: payloadJson,
      baseUpdatedAt: baseUpdatedAt,
      changedFields: changedFields,
    ),
  );

  /// Enqueue an outbox-only delete operation with id validation and
  /// post-commit `pushOnEnqueue` notification.
  Future<void> enqueueDelete({
    required String kind,
    required String id,
    String? opId,
    DateTime? localTimestamp,
    DateTime? baseUpdatedAt,
  }) => enqueueOp(
    DeleteOp.create(
      kind: kind,
      id: id,
      localTimestamp: (localTimestamp ?? clock()).toUtc(),
      opId: opId ?? opIdFactory(),
      baseUpdatedAt: baseUpdatedAt,
    ),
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

  String _entityId(T entity, {Map<String, Object?>? payload}) =>
      _table.idOfWithJson(entity, payload);

  // `Map<String, dynamic>` already is a `Map<String, Object?>`: no `cast`,
  // which would wrap the map and type-check every read of it.
  Map<String, Object?> _payload(T entity) => _table.toJson(entity);

  /// Run a local write and enqueue [op] atomically.
  ///
  /// An upsert of a row whose previous upsert is still queued and not taken
  /// by a push is folded into it, unless the writer was made with
  /// `coalesce: false`; see `OutboxService.enqueueCoalescing`. The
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
  /// Text must read back on every device as it was written. A string of an
  /// upsert's payload — or one in a list or a map inside it — is refused with
  /// an [ArgumentError] that names its field (`title`, `tags[1]`,
  /// `meta.note`), before anything is written, when it holds:
  /// - half of a surrogate pair. SQLite keeps text as UTF-8, where half a
  ///   pair has no form: it was stored as U+FFFD here and on every other
  ///   device, while the server kept it as sent — the two differed, silently,
  ///   until the row was next edited. A string cut by code units
  ///   (`substring`) through an emoji is the usual way to make one; cut by
  ///   characters instead (`package:characters`);
  /// - a NUL (U+0000), anywhere. SQLite keeps it, but `package:sqlite3` on
  ///   the web reads the text back only up to it, SQLite's text functions
  ///   (`length`, `LIKE`, `substr`) stop at it, and a server on Postgres
  ///   cannot store it. Nobody types one: it comes from a cut buffer or an
  ///   import — strip control characters there;
  /// - a byte order mark (U+FEFF) at its start. Decoding UTF-8 drops a
  ///   leading one, so every device read the text back without it, while the
  ///   server kept it. One inside the text is kept, and allowed.
  ///
  /// The id of [op] is held to the same rule, an upsert's and a delete's
  /// ([enqueueDelete] too): the outbox reads it back to address the record,
  /// and an id read back otherwise sends the operation to another one. The
  /// [ArgumentError] names `id`.
  Future<void> writeAndEnqueueOp({
    required Future<void> Function() localWrite,
    required Op op,
  }) => _persistAndNotify(
    _db,
    op: op,
    coalesce: _coalesce,
    localWrite: localWrite,
  );

  /// Insert [entity] into local DB and enqueue an upsert operation.
  Future<void> insertAndEnqueue(
    T entity, {
    String? opId,
    DateTime? localTimestamp,
  }) => _upsertAndEnqueue(
    entity,
    localWrite: () =>
        _db.into(_table.table).insert(_table.getInsertable(entity)),
    opId: opId,
    localTimestamp: localTimestamp,
  );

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
  }) => _upsertAndEnqueue(
    entity,
    localWrite: () =>
        _db.update(_table.table).replace(_table.getInsertable(entity)),
    baseUpdatedAt: baseUpdatedAt,
    changedFields: changedFields,
    opId: opId,
    localTimestamp: localTimestamp,
  );

  Future<void> _upsertAndEnqueue(
    T entity, {
    required Future<void> Function() localWrite,
    Map<String, Object?>? payload,
    DateTime? baseUpdatedAt,
    Set<String>? changedFields,
    String? opId,
    DateTime? localTimestamp,
  }) async {
    final resolvedPayload = payload ?? _payload(entity);
    return writeAndEnqueueOp(
      localWrite: localWrite,
      op: UpsertOp.create(
        kind: _table.kind,
        id: _entityId(entity, payload: resolvedPayload),
        localTimestamp: (localTimestamp ?? _clock()).toUtc(),
        opId: opId ?? _opIdFactory(),
        payloadJson: resolvedPayload,
        baseUpdatedAt: baseUpdatedAt,
        changedFields: changedFields,
      ),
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

    return _upsertAndEnqueue(
      after,
      localWrite: () =>
          _db.update(_table.table).replace(_table.getInsertable(after)),
      payload: payload,
      baseUpdatedAt: baseUpdatedAt,
      changedFields: changedFields,
      opId: opId,
      localTimestamp: localTimestamp,
    );
  }

  /// Enqueue a delete operation (no local write).
  ///
  /// An [id] a device cannot read back as it was written — with a NUL, a
  /// leading byte order mark or half of a surrogate pair — is refused with
  /// an [ArgumentError] naming `id`, and nothing is queued; see
  /// [writeAndEnqueueOp].
  Future<void> enqueueDelete({
    required String id,
    DateTime? baseUpdatedAt,
    String? opId,
    DateTime? localTimestamp,
  }) => _persistAndNotify(
    _db,
    op: DeleteOp.create(
      kind: _table.kind,
      id: id,
      baseUpdatedAt: baseUpdatedAt,
      opId: opId ?? _opIdFactory(),
      localTimestamp: (localTimestamp ?? _clock()).toUtc(),
    ),
    coalesce: _coalesce,
  );

  /// Run a custom local write and enqueue a delete operation atomically.
  Future<void> writeAndEnqueueDelete({
    required Future<void> Function() localWrite,
    required String id,
    DateTime? baseUpdatedAt,
    String? opId,
    DateTime? localTimestamp,
  }) => writeAndEnqueueOp(
    localWrite: localWrite,
    op: DeleteOp.create(
      kind: _table.kind,
      id: id,
      baseUpdatedAt: baseUpdatedAt,
      opId: opId ?? _opIdFactory(),
      localTimestamp: (localTimestamp ?? _clock()).toUtc(),
    ),
  );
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

  /// Enqueues an outbox-only upsert whose [payloadJson] is already an encoded
  /// JSON object string, avoiding redundant JSON decode/encode passes.
  ///
  /// Delegates to [OutboxService.enqueueRawEncodedJson], validating [kind],
  /// [id], and raw UTF-16/NUL/BOM/surrogate text on [payloadJson] in O(N),
  /// assigning a monotonic `ts`, optionally coalescing into an untaken queued
  /// upsert, and notifying `pushOnEnqueue` listeners once committed.
  Future<String> enqueueRawEncodedJson({
    required String kind,
    required String id,
    required String payloadJson,
    String? opId,
    DateTime? localTimestamp,
    DateTime? baseUpdatedAt,
    Set<String>? changedFields,
    bool coalesce = true,
  }) => outbox.enqueueRawEncodedJson(
    kind: kind,
    id: id,
    payloadJson: payloadJson,
    opId: opId,
    localTimestamp: localTimestamp,
    baseUpdatedAt: baseUpdatedAt,
    changedFields: changedFields,
    coalesce: coalesce,
  );
}

void _validateKindAndId(String kind, String id) {
  if (kind.trim().isEmpty) {
    throw ArgumentError.value(kind, 'kind', 'kind must not be empty');
  }
  if (_unreadable(id) case final problem?) {
    final consequence =
        'The id is read back to address its record: this "$kind" '
        'operation would go to another one.';
    throw ArgumentError('$problem $consequence', 'id');
  }
}

/// Validates [op]'s kind, entity id, and upsert payload strings so SQLite and
/// cross-platform UTF-8/UTF-16 round-trips never silently corrupt data.
@internal
void validateOpText(Op op) {
  _validateKindAndId(op.kind, op.id);
  if (op case UpsertOp(:final payloadJson)) {
    _refuseUnreadableText(payloadJson);
  }
}

/// Validates [kind], [id], and a pre-encoded JSON object string [payloadJson]
/// in O(N) without decoding JSON.
@internal
void validateEncodedOpText({
  required String kind,
  required String id,
  required String payloadJson,
}) {
  _validateKindAndId(kind, id);
  if (_unreadable(payloadJson) case final problem?) {
    throw ArgumentError(problem, 'payloadJson');
  }
  final trimmed = payloadJson.trim();
  if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) {
    throw ArgumentError.value(
      payloadJson,
      'payloadJson',
      'must be a JSON object string',
    );
  }
}

/// Shared validation, persistence, rollback wrapping, and post-commit
/// notification for both table-backed and outbox-only writes.
Future<void> _persistAndNotify(
  SyncDatabaseMixin db, {
  required Op op,
  required bool coalesce,
  Future<void> Function()? localWrite,
}) async {
  validateOpText(op);
  Future<void> enqueueOp() =>
      db.outbox.enqueueValidated(op, coalesce: coalesce && op is UpsertOp);
  try {
    if (localWrite != null) {
      await db.writeInTransaction(() async {
        await localWrite();
        await enqueueOp();
      });
    } else {
      await enqueueOp();
    }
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
}

/// Throws an [ArgumentError] naming the first value of [payload] — a
/// string, or one in a list or a map inside it — that a device cannot read
/// back as it was written ([_unreadable]); see
/// [SyncEntityWriter.writeAndEnqueueOp].
void _refuseUnreadableText(Map<String, Object?> payload) {
  void check(Object? value, String path) {
    switch (value) {
      case final String text:
        if (_unreadable(text) case final problem?) {
          throw ArgumentError(problem, path);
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

/// What in [text] a device cannot read back as it was written — said the
/// way an [ArgumentError] after the field's name says it — or null:
/// - a byte order mark (U+FEFF) at the start, which decoding UTF-8 drops;
/// - a NUL (U+0000), at which `package:sqlite3` on the web stops reading;
/// - half of a surrogate pair, which UTF-8 cannot hold.
///
/// The first of them in [text] is named, with its index in code units.
String? _unreadable(String text) {
  if (text.startsWith('\uFEFF')) {
    return 'starts with a byte order mark (U+FEFF). SQLite keeps it, but '
        'every device reads the text back without it — decoding UTF-8 drops '
        'a leading one — while the server keeps it as sent. Text must not '
        'start with U+FEFF: drop it where the text was decoded, from a file '
        'or an import; one inside the text is kept.';
  }
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit == 0) {
      return 'has a NUL (U+0000) at index $i of ${text.length}. SQLite keeps '
          'it, but on the web the text reads back cut there, its text '
          'functions (length, LIKE, substr) stop at it, and a server on '
          'Postgres cannot store it. Text must hold no NUL: strip control '
          'characters from it — a NUL is never typed, it comes from a cut '
          'buffer or an import.';
    }
    if (unit < 0xD800 || unit > 0xDFFF) continue;
    if (unit <= 0xDBFF && i + 1 < text.length) {
      final next = text.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        i++;
        continue;
      }
    }
    final hex = unit.toRadixString(16).toUpperCase();
    return 'has half of a character at index $i of ${text.length}: '
        'U+$hex, a surrogate without its pair. SQLite would store it as '
        'U+FFFD here and on every other device, while the server keeps it '
        'as sent. Text must be valid UTF-16: cut it by characters '
        '(package:characters), not by code units.';
  }
  return null;
}
