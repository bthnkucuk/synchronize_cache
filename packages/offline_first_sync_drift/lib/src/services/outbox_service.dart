import 'dart:convert';

import 'package:collection/collection.dart' show ListExtensions;
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/changed_fields.dart';
import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/internal/server_rows.dart';
import 'package:offline_first_sync_drift/src/internal/sql_limits.dart';
import 'package:offline_first_sync_drift/src/internal/timestamp_codec.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/op_id.dart';
import 'package:offline_first_sync_drift/src/outbox_entry.dart';
import 'package:offline_first_sync_drift/src/server_timestamp.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';
import 'package:offline_first_sync_drift/src/sync_writer.dart'
    show validateEncodedOpText, validateOpText;
import 'package:offline_first_sync_drift/src/tables/outbox.drift.dart';
import 'package:offline_first_sync_drift/src/tables/sync_data_classes.dart';

/// Service owning all reads and mutations on the `sync_outbox` queue.
@immutable
final class const OutboxService(final SyncDatabaseMixin _db) {
  TableInfo<Table, SyncOutboxData> get _outbox => _db.syncOutboxTable;

  /// Add operation to the outbox queue.
  ///
  /// The queue is dispatched in `ts` order, and `ts` never goes backwards:
  /// an op is stamped with its own [Op.localTimestamp] unless the queue
  /// already holds a later one, in which case it takes one millisecond past
  /// that. A device clock that steps back — an NTP correction, a time zone
  /// fixed by hand — used to reorder two edits of one record: the later edit
  /// was pushed first and the earlier one then overwrote it, on the server
  /// and, written back, on the device. Insertion order is the truth; the
  /// timestamp only has to agree with it.
  ///
  /// Every call is an operation of its own: this never folds an edit into
  /// one that is already queued. [enqueueCoalescing] does, and `SyncWriter`
  /// queues that way.
  ///
  /// An operation queued behind another of the same row takes that one's
  /// base (the latest queued one's that has a base), not the one it is given:
  /// the server has not seen anything of this device's newer than it, and
  /// the push re-bases every operation of the row together once the one
  /// before is through. An app bases an edit on its local row, whose
  /// `updated_at` is, after an edit that is still queued, that edit's own
  /// write time — a version the server never had. It used to be sent as it
  /// was when the operation before it was dropped (`dropStuckOperations`):
  /// a conflict with this device itself. An operation given no base (a
  /// creation, a delete that must not be conditional) keeps none; one
  /// queued behind a creation keeps its own, which the creation's push
  /// replaces.
  Future<void> enqueue(Op op) async {
    validateOpText(op);
    await enqueueValidated(op, coalesce: false);
  }

  /// Adds [op] to the outbox like [enqueue], except that an upsert is folded
  /// into the operation already queued for the same row when that one can
  /// still take it. Returns the id of the operation that holds the change:
  /// [op]'s own, or the one it was folded into.
  ///
  /// Toggling a todo twice used to queue two operations and send two
  /// requests. Now an upsert goes into the latest queued operation of the
  /// same `kind` and `id` when that is an upsert **no push has taken yet**
  /// ([markTaken]). The queued operation keeps its `opId`, its place in
  /// the queue (`ts`) and its `baseUpdatedAt` — conflict detection stays on
  /// the version the first edit was made on — and takes [op]'s edit:
  ///
  /// * `payload` is [op]'s row, except for the fields the queued operation
  ///   changed and [op] does not ([UpsertOp.changedFields]): those keep the
  ///   queued values. In the common case that is just [op]'s row. When the
  ///   local row was written over between the two edits — a push wrote the
  ///   server's row back, a pull stored it — [op]'s row no longer carries
  ///   the earlier edit, and taking it whole would undo that edit. Without
  ///   `changedFields` on [op], its row is taken whole.
  /// * `changedFields` is the union of both, or null (every field) when
  ///   either names none.
  ///
  /// Toggled and toggled back, the operation carries the value it started
  /// from, and it is still sent: the server may have moved in the meantime.
  ///
  /// Never folded:
  /// * into an operation a push has taken — it is on its way, or was, and a
  ///   retry must repeat the same request under the same idempotency key;
  ///   an edit then is a new operation, re-based when the one before it is
  ///   through;
  /// * a delete, into a delete, or across one: the latest queued operation
  ///   of the row must be an upsert.
  ///
  /// `SyncWriter` queues its operations this way unless it was made with
  /// `coalesce: false`.
  Future<String> enqueueCoalescing(Op op) {
    validateOpText(op);
    return enqueueValidated(op, coalesce: true);
  }

  /// Enqueues an outbox-only upsert whose [payloadJson] is already an encoded
  /// JSON object string, avoiding redundant JSON decode/encode passes.
  ///
  /// Validates [kind], [id], and raw UTF-16/NUL/BOM/surrogate text on
  /// [payloadJson] in O(N) without decoding JSON, stamps a monotonic `ts`,
  /// optionally coalesces into an untaken queued upsert for `(kind, id)`, and
  /// notifies `pushOnEnqueue` listeners once the enclosing transaction commits.
  ///
  /// Returns the id of the operation holding the change: [opId] (or a newly
  /// generated id), or the queued operation's id when coalesced.
  Future<String> enqueueRawEncodedJson({
    required String kind,
    required String id,
    required String payloadJson,
    String? opId,
    DateTime? localTimestamp,
    DateTime? baseUpdatedAt,
    Set<String>? changedFields,
    bool coalesce = true,
  }) {
    validateEncodedOpText(kind: kind, id: id, payloadJson: payloadJson);
    return _persistValidated(
      opId: opId ?? OpId.v4(),
      kind: kind,
      id: id,
      opType: OpType.upsert,
      localTimestamp: (localTimestamp ?? DateTime.now().toUtc()).toUtc(),
      baseUpdatedAt: baseUpdatedAt,
      changedFields: changedFields,
      coalesce: coalesce,
      encodedPayload: payloadJson,
    );
  }

  /// Persists an already-validated [op] (optionally coalescing untaken upserts)
  /// and notifies `pushOnEnqueue` listeners once committed.
  @internal
  Future<String> enqueueValidated(Op op, {required bool coalesce}) =>
      _persistValidated(
        opId: op.opId,
        kind: op.kind,
        id: op.id,
        opType: op is UpsertOp ? OpType.upsert : OpType.delete,
        localTimestamp: op.localTimestamp,
        baseUpdatedAt: op.baseUpdatedAt,
        changedFields: op is UpsertOp ? op.changedFields : null,
        coalesce: coalesce,
        payloadMap: op is UpsertOp ? op.payloadJson : null,
      );

  Future<String> _persistValidated({
    required String opId,
    required String kind,
    required String id,
    required String opType,
    required DateTime localTimestamp,
    required DateTime? baseUpdatedAt,
    required Set<String>? changedFields,
    required bool coalesce,
    String? encodedPayload,
    Map<String, Object?>? payloadMap,
  }) async {
    Future<void> insert() => _insertRawOp(
      opId: opId,
      kind: kind,
      id: id,
      opType: opType,
      localTimestamp: localTimestamp,
      payload:
          encodedPayload ??
          (payloadMap == null ? null : jsonEncode(payloadMap)),
      baseUpdatedAt: baseUpdatedAt,
      changedFields: changedFields == null
          ? null
          : jsonEncode(changedFields.toList()),
    );

    final storedOpId = await guardDb(() async {
      if (!coalesce || opType != OpType.upsert) {
        await insert();
        return opId;
      }
      return _db.writeInTransaction(() async {
        final holder = await _foldRawIntoQueued(
          opId: opId,
          kind: kind,
          id: id,
          changedFields: changedFields,
          encodedPayload: encodedPayload,
          payloadMap: payloadMap,
        );
        if (holder != null) return holder;
        await insert();
        return opId;
      });
    });
    _db.markOutboxEnqueued(kind);
    return storedOpId;
  }

  Future<void> _insertRawOp({
    required String opId,
    required String kind,
    required String id,
    required String opType,
    required DateTime localTimestamp,
    required String? payload,
    required DateTime? baseUpdatedAt,
    required String? changedFields,
  }) {
    const t = TableNames.syncOutbox;
    final storedBase = baseUpdatedAt == null
        ? null
        : encodeTimestamp(baseUpdatedAt);
    // One statement, the stamp and the base computed inside it: an enqueue
    // that read the queue first would land a moment later than it used to,
    // behind a push that was re-basing what it found queued.
    return _db.customInsert(
      'INSERT INTO $t (op_id, kind, entity_id, op, ts, payload, try_count, '
      'base_updated_at, changed_fields) VALUES (?, ?, ?, ?, '
      'MAX(?, IFNULL((SELECT MAX(ts) FROM $t), -1) + 1), ?, 0, '
      'CASE WHEN ? IS NULL THEN NULL ELSE IFNULL(('
      'SELECT base_updated_at FROM $t '
      'WHERE kind = ? AND entity_id = ? AND op_id <> ? '
      'AND base_updated_at IS NOT NULL '
      'ORDER BY +ts DESC, rowid DESC LIMIT 1), ?) END, ?) '
      'ON CONFLICT(op_id) DO UPDATE SET '
      'kind = excluded.kind, entity_id = excluded.entity_id, op = excluded.op, '
      'ts = excluded.ts, payload = excluded.payload, '
      'try_count = excluded.try_count, '
      'base_updated_at = excluded.base_updated_at, '
      'changed_fields = excluded.changed_fields, '
      'last_tried_at = NULL, last_error = NULL, conflict_json = NULL',
      variables: [
        Variable.withString(opId),
        Variable.withString(kind),
        Variable.withString(id),
        Variable.withString(opType),
        Variable.withInt(localTimestamp.toUtc().millisecondsSinceEpoch),
        Variable<String>(payload),
        Variable<int>(storedBase),
        Variable.withString(kind),
        Variable.withString(id),
        Variable.withString(opId),
        Variable<int>(storedBase),
        Variable<String>(changedFields),
      ],
      updates: {_outbox},
    );
  }

  /// Folds an incoming upsert into the latest queued operation of `(kind, id)`
  /// when that is an upsert no push has taken; returns its id, or null when
  /// there is none.
  Future<String?> _foldRawIntoQueued({
    required String opId,
    required String kind,
    required String id,
    required Set<String>? changedFields,
    String? encodedPayload,
    Map<String, Object?>? payloadMap,
  }) async {
    final readPrevious = changedFields != null;
    final rows = await _db
        .customSelect(
          'SELECT op_id, op, ${readPrevious ? 'payload, changed_fields, ' : ''}'
          'try_count, last_tried_at FROM ${TableNames.syncOutbox} '
          'WHERE kind = ? AND entity_id = ? '
          'ORDER BY +ts DESC, rowid DESC LIMIT 1',
          variables: [Variable.withString(kind), Variable.withString(id)],
          readsFrom: {_outbox},
        )
        .get();
    if (rows.isEmpty) return null;

    final row = rows.single;
    final queuedId = row.read<String>(TableColumns.opId);
    if (queuedId == opId ||
        row.read<String>(TableColumns.op) != OpType.upsert ||
        row.read<int>(TableColumns.tryCount) != 0 ||
        row.readNullable<int>(TableColumns.lastTriedAt) != null) {
      return null;
    }

    final String nextPayload;
    final String? nextChanged;
    if (!readPrevious) {
      // The edit says every field is its own: skip fetching/decoding the old
      // payload and changed_fields columns (and keep pre-encoded JSON as-is).
      nextPayload = encodedPayload ?? jsonEncode(payloadMap);
      nextChanged = null;
    } else {
      final incoming = payloadMap ?? decodeJsonMap(encodedPayload)!;
      final queuedPayload =
          decodeJsonMap(row.readNullable<String>(TableColumns.payload)) ??
          const {};
      final queuedChanged = decodeStringSet(
        row.readNullable<String>(TableColumns.changedFields),
      );
      final merged = {...incoming};
      // The fields the queued edit changed and this one does not keep the
      // queued values: the local row may have been written over since.
      // When the queued op had no changedFields (e.g. a creation), skip
      // system/timestamp fields ignored by ChangedFieldsDiff when the newer
      // edit supplies them (or for soft-delete timestamps), while preserving
      // identity/creation fields if a partial payload omits them.
      final keepFromQueued =
          queuedChanged ??
          queuedPayload.keys.where(
            (field) =>
                !ChangedFieldsDiff.defaultIgnoredFields.contains(field) ||
                (!incoming.containsKey(field) &&
                    !SyncFields.softDeleteFields.contains(field)),
          );
      for (final field in keepFromQueued) {
        if (changedFields.contains(field)) continue;
        if (queuedPayload.containsKey(field)) {
          merged[field] = queuedPayload[field];
        } else {
          merged.remove(field);
        }
      }
      nextPayload = jsonEncode(merged);
      nextChanged = queuedChanged == null
          ? null
          : jsonEncode({...queuedChanged, ...changedFields}.toList());
    }

    await _db.customUpdate(
      'UPDATE ${TableNames.syncOutbox} SET payload = ?, changed_fields = ? '
      'WHERE op_id = ?',
      variables: [
        Variable.withString(nextPayload),
        Variable<String>(nextChanged),
        Variable.withString(queuedId),
      ],
      updates: {_outbox},
      updateKind: UpdateKind.update,
    );
    return queuedId;
  }

  /// Records that a push handed the operations [opIds] to its transport, at
  /// [at] (now by default): their `last_tried_at` in `sync_outbox`.
  ///
  /// From then on [enqueueCoalescing] no longer folds edits into them — the
  /// server may apply them, or may have applied them already when the answer
  /// never arrived, and a retry must be the same request under the same
  /// idempotency key. The push of `SyncEngine` calls this in the same
  /// transaction in which it reads them from the outbox; a push loop of your
  /// own should do the same with the operations it sends.
  ///
  /// Only the attempt time is written; `last_error` and `conflict_json` stay
  /// until the operation fails again or is acknowledged.
  Future<void> markTaken(Iterable<String> opIds, {DateTime? at}) async {
    final ids = (opIds is Set<String> ? opIds : opIds.toSet()).toList(
      growable: false,
    );
    if (ids.isEmpty) return;
    final ts = (at ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    await guardDb(() async {
      for (final chunk in ids.slices(maxSqlVariables - 1)) {
        await _db.customUpdate(
          'UPDATE ${TableNames.syncOutbox} SET last_tried_at = ? '
          'WHERE op_id IN (${sqlPlaceholders(chunk.length)})',
          variables: [
            Variable.withInt(ts),
            for (final id in chunk) Variable.withString(id),
          ],
          updates: {_outbox},
          updateKind: UpdateKind.update,
        );
      }
    });
  }

  /// Writes down that the operation [opId] ran into a conflict with the
  /// server's row [serverData], so that it is still known when the app
  /// starts again: [getUnresolvedConflicts], [OutboxEntry.hasUnresolvedConflict].
  ///
  /// The push of `SyncEngine` calls this as soon as it has the conflict —
  /// before the resolver is asked, which may be a dialog the app is closed
  /// over. Resolving it acknowledges the operation, which removes the mark;
  /// a failure recorded later ([recordFailures]) replaces it. Stored in
  /// `sync_outbox.conflict_json`; [OutboxEntry.lastError] is null for it.
  Future<void> recordConflict(
    String opId, {
    required Map<String, Object?> serverData,
    required DateTime serverTimestamp,
    String? serverVersion,
    DateTime? at,
  }) => guardDb(() async {
    final ts = (at ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final conflictPayload = jsonEncode({
      'serverData': serverData,
      'serverTimestamp': serverTimestamp.toUtc().toIso8601String(),
      'serverVersion': ?serverVersion,
    }, toEncodable: _encodable);
    await _db.customUpdate(
      'UPDATE ${TableNames.syncOutbox} '
      'SET last_tried_at = COALESCE(last_tried_at, ?), '
      'last_error = NULL, conflict_json = ? WHERE op_id = ?',
      variables: [
        Variable.withInt(ts),
        Variable.withString(conflictPayload),
        Variable.withString(opId),
      ],
      updates: {_outbox},
      updateKind: UpdateKind.update,
    );
  });

  /// The conflicts that wait for a decision — of [kinds] when given — in
  /// the order their operations are sent: every operation marked by
  /// [recordConflict] and not settled since, as the [Conflict] it was,
  /// with the server's row as it was when the conflict was detected.
  Future<List<Conflict>> getUnresolvedConflicts({Set<String>? kinds}) async {
    if (kinds != null && kinds.isEmpty) return const [];
    return guardDb(() async {
      final (whereSql, variables) = _outboxWhere(
        kinds: kinds,
        suppressKindsIndex: kinds != null && kinds.length > 1,
        extraWhere: const ['conflict_json IS NOT NULL'],
      );
      final rows = await _db
          .customSelect(
            'SELECT op_id, kind, entity_id, op, ts, payload, changed_fields, '
            'conflict_json FROM ${TableNames.syncOutbox} $whereSql'
            'ORDER BY ts, rowid',
            variables: variables,
            readsFrom: {_outbox},
          )
          .get();
      return [for (final row in rows) ?_decodeConflict(row)];
    });
  }

  /// Get queued operations for sending.
  ///
  /// If [kinds] is provided, only operations for those entity kinds are returned.
  /// If [maxTryCountExclusive] is set, only operations with smaller tryCount
  /// are returned.
  ///
  /// With [firstPerEntity], only the first of each row's operations — of each
  /// `(kind, entity id)`, among those [maxTryCountExclusive] lets through —
  /// and [limit] counts those: the ones a push sends, one per row and pass,
  /// while the ones behind them wait for the version their send makes. The
  /// push used to take the oldest [limit] operations and keep the first of
  /// each row among them, so a row with more queued than that held every
  /// other row back: one operation per pass, for as long as its backlog
  /// lasted.
  ///
  /// Reading does not mark them as taken: a push loop of your own calls
  /// [markTaken] for the ones it sends, in the transaction it reads
  /// them in, so that no edit is folded into an operation on its way.
  Future<List<Op>> take({
    int limit = 100,
    Set<String>? kinds,
    int? maxTryCountExclusive,
    bool firstPerEntity = false,
  }) => _selectOps(
    kinds: kinds,
    maxTryCountExclusive: maxTryCountExclusive,
    firstPerEntity: firstPerEntity,
    limit: limit,
  );

  /// Operations with at least [minTryCount] attempts — of [kinds] when
  /// given — oldest first: all of them, or with [limit] the oldest [limit].
  Future<List<Op>> getStuck({
    required int minTryCount,
    int? limit,
    Set<String>? kinds,
  }) async {
    _checkMinTryCount(minTryCount);
    return _selectOps(kinds: kinds, minTryCount: minTryCount, limit: limit);
  }

  Future<List<Op>> _selectOps({
    Set<String>? kinds,
    int? minTryCount,
    int? maxTryCountExclusive,
    bool firstPerEntity = false,
    int? limit,
  }) async {
    if (kinds != null && kinds.isEmpty) return const [];
    return guardDb(() async {
      const t = TableNames.syncOutbox;
      // One kind is found through `(kind, ts)`, already in order. Several
      // are not: SQLite would look each of them up there and then sort every
      // operation of those kinds to hand out the first page — on every page
      // of a push. The unary `+` keeps `kind` from being taken from an index,
      // so they are read along `(ts)` in order instead, and the page ends
      // the walk: what a push of every kind did before the engine named its
      // own (a full resync).
      //
      // With `firstPerEntity`, ensure no operation of the same row is ahead
      // of it, among those the filters let through — looked up along
      // `(kind, entity_id)`, the row's own operations, so the walk along
      // `(kind, ts)` or `(ts)` stays as it is and the page still ends it. The
      // unary `+` keeps `ts` from being taken from an index there: SQLite
      // would answer the `OR` from two indexes, the first of them `(kind, ts)`
      // — every operation of the kind ahead of this one, for every one it
      // hands out (67 ms a page of 500 out of 10 000 queued, against 2 ms
      // this way).
      final (whereSql, variables) = _outboxWhere(
        kinds: kinds,
        minTryCount: minTryCount,
        maxTryCountExclusive: maxTryCountExclusive,
        suppressKindsIndex: kinds != null && kinds.length > 1,
        extraWhere: firstPerEntity
            ? [
                'NOT EXISTS (SELECT 1 FROM $t AS ahead '
                    'WHERE ahead.kind = $t.kind AND ahead.entity_id = $t.entity_id '
                    '${maxTryCountExclusive != null ? 'AND ahead.try_count < ? ' : ''}'
                    'AND (+ahead.ts < $t.ts OR (+ahead.ts = $t.ts AND ahead.rowid < $t.rowid)))',
              ]
            : const [],
        extraVariables: [
          if (firstPerEntity && maxTryCountExclusive != null)
            Variable.withInt(maxTryCountExclusive),
          if (limit != null) Variable.withInt(limit),
        ],
      );
      final rows = await _db
          .customSelect(
            'SELECT * FROM $t $whereSql'
            // `ts` has millisecond resolution; rowid keeps ops enqueued in the
            // same millisecond in insertion order instead of an arbitrary one.
            'ORDER BY ts, rowid${limit == null ? '' : ' LIMIT ?'}',
            variables: variables,
            readsFrom: {_outbox},
          )
          .get();
      return [for (final row in rows) _rowToOp(row)];
    });
  }

  /// The queued operations with their metadata, in the order they are
  /// dispatched — of [kinds] and entity [ids] when given — as
  /// [OutboxEntry]s.
  ///
  /// An operation with at least [stuckAt] counted failures is
  /// [OutboxEntry.stuck]; pass `SyncConfig.maxOutboxTryCount`.
  /// [OutboxEntry.nextAttemptAt] is null here: only the engine knows when it
  /// retries — `SyncEngine.getOutboxEntries` fills it in.
  Future<List<OutboxEntry>> getEntries({
    Set<String>? kinds,
    Set<String>? ids,
    int stuckAt = 5,
  }) async {
    if ((kinds != null && kinds.isEmpty) || (ids != null && ids.isEmpty)) {
      return const [];
    }
    return guardDb(() async {
      final maxIdsPerQuery = maxSqlVariables - (kinds?.length ?? 0);
      if (ids != null && maxIdsPerQuery >= 1 && ids.length > maxIdsPerQuery) {
        final combined = <(OutboxEntry, int)>[];
        for (final chunk
            in ids.toList(growable: false).slices(maxIdsPerQuery)) {
          combined.addAll(
            await _entriesWithRowId(
              kinds: kinds,
              ids: chunk.toSet(),
              stuckAt: stuckAt,
            ).get(),
          );
        }
        combined.sort((a, b) {
          final tsCmp = a.$1.queuedAt.compareTo(b.$1.queuedAt);
          return tsCmp != 0 ? tsCmp : a.$2.compareTo(b.$2);
        });
        return [for (final (entry, _) in combined) entry];
      }
      return _onlyIds(
        await _entriesWithRowId(
          kinds: kinds,
          ids: ids,
          stuckAt: stuckAt,
        ).map((pair) => pair.$1).get(),
        ids,
        maxIdsInSql: maxIdsPerQuery,
      );
    });
  }

  /// [getEntries] as a stream: a new list whenever `sync_outbox` changes.
  Stream<List<OutboxEntry>> watchEntries({
    Set<String>? kinds,
    Set<String>? ids,
    int stuckAt = 5,
  }) {
    if ((kinds != null && kinds.isEmpty) || (ids != null && ids.isEmpty)) {
      return Stream<List<OutboxEntry>>.value(const []);
    }
    final maxIdsInSql = maxSqlVariables - (kinds?.length ?? 0);
    return _entriesWithRowId(kinds: kinds, ids: ids, stuckAt: stuckAt)
        .map((pair) => pair.$1)
        .watch()
        .map((entries) => _onlyIds(entries, ids, maxIdsInSql: maxIdsInSql));
  }

  /// [entries] of [ids], for the ids that did not fit into the statement.
  List<OutboxEntry> _onlyIds(
    List<OutboxEntry> entries,
    Set<String>? ids, {
    required int maxIdsInSql,
  }) => ids == null || (maxIdsInSql >= 1 && ids.length <= maxIdsInSql)
      ? entries
      : [
          for (final entry in entries)
            if (ids.contains(entry.entityId)) entry,
        ];

  Selectable<(OutboxEntry, int)> _entriesWithRowId({
    required Set<String>? kinds,
    required Set<String>? ids,
    required int stuckAt,
  }) {
    final where = <String>[];
    final variables = <Variable<Object>>[];
    final maxIdsInSql = maxSqlVariables - (kinds?.length ?? 0);
    final byRow = ids != null && maxIdsInSql >= 1 && ids.length <= maxIdsInSql;
    if (kinds != null) {
      // Multi-kind scans without entity_id filter use `+kind` so SQLite
      // walks `idx_sync_outbox_ts` in dispatch order with zero TEMP B-TREE.
      addKindsInClause(
        where,
        variables,
        kinds,
        suppressIndex: kinds.length > 1 && !byRow,
      );
    }
    if (byRow) {
      // More than maxIdsInSql are handled by chunked queries or _onlyIds.
      where.add('entity_id IN (${sqlPlaceholders(ids.length)})');
      variables.addAll(ids.map(Variable.withString));
    }
    // The rows of a kind and some ids — `watchOutboxEntry`, every item's
    // badge — are few: they are found through `(kind, entity_id)` and sorted.
    // Ordered by the plain `ts`, SQLite took `(kind, ts)` to spare the sort
    // and walked every operation of the kind to find them. The unary `+`
    // keeps `ts` from being taken from an index, and changes nothing else.
    final ts = kinds != null && byRow ? '+ts' : 'ts';

    return _db
        .customSelect(
          'SELECT op_id, kind, entity_id, op, ts, try_count, base_updated_at, '
          'changed_fields, last_error, last_tried_at, conflict_json, '
          'rowid AS _row_id FROM ${TableNames.syncOutbox} '
          '${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')} '}'
          'ORDER BY $ts, rowid',
          variables: variables,
          readsFrom: {_outbox},
        )
        .map((row) {
          final triedAt = row.readNullable<int>(TableColumns.lastTriedAt);
          final tryCount = row.read<int>(TableColumns.tryCount);
          final conflicted =
              row.readNullable<String>(TableColumns.conflictJson) != null;
          return (
            OutboxEntry(
              opId: row.read<String>(TableColumns.opId),
              kind: row.read<String>(TableColumns.kind),
              entityId: row.read<String>(TableColumns.entityId),
              operationType: row.read<String>(TableColumns.op) == OpType.delete
                  ? OpType.delete
                  : OpType.upsert,
              queuedAt: _utcMs(row.read<int>(TableColumns.ts)),
              tryCount: tryCount,
              stuck: tryCount >= stuckAt,
              baseUpdatedAt: _readBaseUpdatedAt(row),
              changedFields: decodeStringSet(
                row.readNullable<String>(TableColumns.changedFields),
              ),
              lastError: conflicted
                  ? null
                  : row.readNullable<String>(TableColumns.lastError),
              lastTriedAt: triedAt == null ? null : _utcMs(triedAt),
              hasUnresolvedConflict: conflicted,
            ),
            row.read<int>('_row_id'),
          );
        });
  }

  /// Fast existence check for queued outbox operations without hydrating
  /// payloads or sorting.
  Future<bool> hasOperations({Set<String>? kinds}) async {
    if (kinds != null && kinds.isEmpty) return false;
    return guardDb(() async {
      final (whereSql, variables) = _outboxWhere(kinds: kinds);
      final rows = await _db
          .customSelect(
            'SELECT 1 FROM ${TableNames.syncOutbox} ${whereSql}LIMIT 1',
            variables: variables,
            readsFrom: {_outbox},
          )
          .get();
      return rows.isNotEmpty;
    });
  }

  Selectable<int>? _countQuery({
    Set<String>? kinds,
    int? minTryCount,
    int? maxTryCountExclusive,
  }) {
    if (kinds != null && kinds.isEmpty) return null;
    final (whereSql, variables) = _outboxWhere(
      kinds: kinds,
      minTryCount: minTryCount,
      maxTryCountExclusive: maxTryCountExclusive,
    );
    return _db
        .customSelect(
          'SELECT COUNT(*) as c FROM ${TableNames.syncOutbox} $whereSql',
          variables: variables,
          readsFrom: {_outbox},
        )
        .map((row) => row.read<int>('c'));
  }

  /// Reactive stream of pending operations count.
  Stream<int> watchPendingCount({
    Set<String>? kinds,
    int? maxTryCountExclusive,
  }) =>
      _countQuery(
        kinds: kinds,
        maxTryCountExclusive: maxTryCountExclusive,
      )?.watchSingle() ??
      Stream<int>.value(0);

  /// Reactive stream indicating whether pending operations exist.
  Stream<bool> watchHasOperations({
    Set<String>? kinds,
    int? maxTryCountExclusive,
  }) => watchPendingCount(
    kinds: kinds,
    maxTryCountExclusive: maxTryCountExclusive,
  ).map((count) => count > 0);

  /// Reactive stream of stuck operations count (`try_count >= minTryCount`).
  Stream<int> watchStuckCount({required int minTryCount, Set<String>? kinds}) =>
      _countQuery(kinds: kinds, minTryCount: minTryCount)?.watchSingle() ??
      Stream<int>.value(0);

  /// Counts stuck operations with `try_count >= minTryCount`.
  Future<int> countStuck({required int minTryCount, Set<String>? kinds}) =>
      guardDb(
        () =>
            _countQuery(kinds: kinds, minTryCount: minTryCount)?.getSingle() ??
            Future<int>.value(0),
      );

  /// Gives every operation with at least [minTryCount] attempts — of [kinds]
  /// when given — a new retry budget; returns how many there were.
  ///
  /// It writes what [resetTryCount] writes — the attempt count and
  /// nothing else — for all of them in one statement, without reading them
  /// first: there is no telling how many there are.
  Future<int> resetStuck({required int minTryCount, Set<String>? kinds}) async {
    _checkMinTryCount(minTryCount);
    if (kinds != null && kinds.isEmpty) return 0;
    return guardDb(() {
      // Unordered stuck mutations suppress `kind` index selection so SQLite
      // seeks `idx_sync_outbox_try_kind` on `try_count >= ?`.
      final (whereSql, variables) = _outboxWhere(
        minTryCount: minTryCount,
        kinds: kinds,
        suppressKindsIndex: true,
      );
      return _db.customUpdate(
        'UPDATE ${TableNames.syncOutbox} SET try_count = 0 $whereSql',
        variables: variables,
        updates: {_outbox},
        updateKind: UpdateKind.update,
      );
    });
  }

  /// Deletes every operation with at least [minTryCount] attempts — of [kinds]
  /// when given — returning how many operations were deleted.
  Future<int> deleteStuck({
    required int minTryCount,
    Set<String>? kinds,
  }) async {
    _checkMinTryCount(minTryCount);
    if (kinds != null && kinds.isEmpty) return 0;
    return guardDb(() {
      final (whereSql, variables) = _outboxWhere(
        minTryCount: minTryCount,
        kinds: kinds,
        suppressKindsIndex: true,
        includeWhereKeyword: false,
      );
      return _db.purgeOutboxWhere(whereSql, variables: variables);
    });
  }

  /// Increment try count for operations.
  Future<void> incrementTryCount(Iterable<String> opIds) =>
      _setTryCount(opIds, 'try_count + 1');

  /// Reset try count for operations.
  Future<void> resetTryCount(Iterable<String> opIds) =>
      _setTryCount(opIds, '0');

  Future<void> _setTryCount(Iterable<String> opIds, String expr) => guardDb(
    () => _db.writeWhereIn(
      'UPDATE ${TableNames.syncOutbox} SET try_count = $expr WHERE op_id',
      opIds,
      _outbox,
      UpdateKind.update,
    ),
  );

  /// Record outbox failures: increment tryCount and store last error metadata.
  ///
  /// With [countAttempts] false only the metadata is stored. Use it for
  /// failures that say nothing about the operation (no connectivity, expired
  /// credentials, a server that is down): they must not move an operation
  /// towards `SyncConfig.maxOutboxTryCount`, after which it is no longer sent.
  Future<void> recordFailures(
    Map<String, String> errors, {
    DateTime? triedAt,
    bool countAttempts = true,
  }) async {
    if (errors.isEmpty) return;
    final ts = (triedAt ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    final sql =
        'UPDATE ${TableNames.syncOutbox} '
        'SET ${countAttempts ? 'try_count = try_count + 1, ' : ''}'
        'last_tried_at = ?, last_error = ?, conflict_json = NULL '
        'WHERE op_id = ?';
    await guardDb(
      () => _db.writeInTransaction(() async {
        await _db.batch((b) {
          for (final MapEntry(key: opId, value: error) in errors.entries) {
            b.customStatement(sql, [ts, error, opId]);
          }
        });
        _db.markTablesUpdated({_outbox});
      }),
    );
  }

  /// The ids among [ids] of [kind] that have operations in the outbox — any
  /// operation: taken by a push or not, stuck or not, with a base or without
  /// one (a delete may have none) — apart from the operations [exceptOpIds].
  ///
  /// A row with operations queued shows this device's version: the engine's
  /// writers of server rows — the push's write-back, the pull, the
  /// resolution of a conflict — leave such a row alone, and the write-back
  /// of its last operation makes it the server's. One statement per
  /// [maxSqlVariables] ids, read along `idx_sync_outbox_kind_entity`.
  Future<Set<String>> queuedEntityIds(
    String kind,
    Iterable<String> ids, {
    Iterable<String> exceptOpIds = const [],
  }) async {
    final all = ids.toSet().toList(growable: false);
    if (all.isEmpty) return const {};
    final except = exceptOpIds.toSet().toList(growable: false);
    // The kind and the exceptions are bound in every statement.
    final perStatement = maxSqlVariables - 1 - except.length;
    if (perStatement < 1) {
      throw ArgumentError.value(
        except.length,
        'exceptOpIds',
        'at most ${maxSqlVariables - 2} operations can be left out',
      );
    }
    return guardDb(() async {
      // Fast-path when pulling large pages on an empty outbox: 1 bound variable
      // + 1 B-tree probe avoids binding hundreds of IN-clause variables per page.
      if (all.length > 8) {
        final probe = await _db
            .customSelect(
              'SELECT 1 FROM ${TableNames.syncOutbox} WHERE kind = ? LIMIT 1',
              variables: [Variable.withString(kind)],
              readsFrom: {_outbox},
            )
            .get();
        if (probe.isEmpty) return const {};
      }
      final queued = <String>{};
      for (final chunk in all.slices(perStatement)) {
        final rows = await _db
            .customSelect(
              'SELECT DISTINCT entity_id FROM ${TableNames.syncOutbox} '
              'WHERE kind = ? AND entity_id IN (${sqlPlaceholders(chunk.length)})'
              '${except.isEmpty ? '' : ' AND op_id NOT IN (${sqlPlaceholders(except.length)})'}',
              variables: [
                Variable.withString(kind),
                ...chunk.map(Variable.withString),
                ...except.map(Variable.withString),
              ],
              readsFrom: {_outbox},
            )
            .get();
        for (final row in rows) {
          queued.add(row.read<String>(TableColumns.entityId));
        }
      }
      return queued;
    });
  }

  /// Returns `(kind, entityId)` pairs among [rows] that still have queued ops.
  Future<Set<(String, String)>> queued(
    Iterable<(String, String)> rows, {
    Iterable<String> exceptOpIds = const [],
  }) async {
    final idsByKind = <String, Set<String>>{};
    for (final (kind, id) in rows) {
      (idsByKind[kind] ??= {}).add(id);
    }
    return {
      for (final MapEntry(key: kind, value: ids) in idsByKind.entries)
        for (final id in await queuedEntityIds(
          kind,
          ids,
          exceptOpIds: exceptOpIds,
        ))
          (kind, id),
    };
  }

  /// Re-bases the queued ops of many entities at once onto [serverVersions],
  /// keyed by `(kind, entity id)`.
  ///
  /// Call this when the server reports a new version of an entity (a
  /// successful push or a resolved conflict). Ops that were enqueued against
  /// the previous version would otherwise be pushed with a stale
  /// `baseUpdatedAt` and be rejected as conflicts with our own write. Ops
  /// without a base keep none: a null base means "create, fail if it exists",
  /// and inventing one would change that meaning.
  ///
  /// After a batch was pushed, almost none of its entities have further ops
  /// queued. One lookup per kind finds the few that do, and only those are
  /// updated — instead of one `UPDATE` per pushed op. Returns the number of
  /// re-based ops.
  ///
  /// With [serverRows] — the rows the server answered with, by the same
  /// key — a queued upsert of one of those entities is also rewritten to
  /// carry them: its payload becomes the server's row with the op's own
  /// `changedFields` laid over it. An op is enqueued with the whole row as
  /// the app had it then; pushed as it was after a conflict of an earlier op
  /// of the same row was resolved, it would put the row back the way it was
  /// before the resolution — the other device's field, or the server's — as
  /// silently as a push can. An op without `changedFields` said nothing
  /// about which fields are its own and is left as it is.
  Future<int> rebaseAll(
    Map<(String, String), DateTime> serverVersions, {
    Map<(String, String), Map<String, Object?>> serverRows = const {},
  }) async {
    if (serverVersions.isEmpty && serverRows.isEmpty) return 0;
    return guardDb(() async {
      final idsByKind = <String, Set<String>>{};
      for (final (kind, entityId) in [
        ...serverVersions.keys,
        ...serverRows.keys,
      ]) {
        (idsByKind[kind] ??= {}).add(entityId);
      }

      var rebased = 0;
      for (final MapEntry(key: kind, value: ids) in idsByKind.entries) {
        for (final chunk
            in ids.toList(growable: false).slices(maxSqlVariables - 1)) {
          final rows = await _db
              .customSelect(
                'SELECT op_id, entity_id, op, payload, changed_fields, '
                'base_updated_at FROM ${TableNames.syncOutbox} '
                'WHERE kind = ? AND entity_id IN (${sqlPlaceholders(chunk.length)})',
                variables: [
                  Variable.withString(kind),
                  ...chunk.map(Variable.withString),
                ],
                readsFrom: {_outbox},
              )
              .get();
          if (rows.isEmpty) continue;

          final updates = <(String, int?, String?)>[];
          for (final row in rows) {
            final key = (kind, row.read<String>(TableColumns.entityId));
            final update = _computeRebaseUpdate(
              row,
              serverVersion: serverVersions[key],
              serverRow: serverRows[key],
            );
            if (update != null) {
              if (update.$2 != null) rebased++;
              updates.add(update);
            }
          }
          await _applyOpFieldUpdates(updates);
        }
      }
      return rebased;
    });
  }

  /// Up to [limit] `(kind, entity id)`s that have stuck operations, in that
  /// order: from the first one, or from the one after [after].
  @internal
  Future<List<(String, String)>> stuckEntityPage({
    required int minTryCount,
    required Set<String> kinds,
    required int limit,
    (String, String)? after,
  }) async {
    if (kinds.isEmpty) return const [];
    final where = ['try_count >= ?'];
    final variables = <Variable<Object>>[Variable.withInt(minTryCount)];
    addKindsInClause(where, variables, kinds);
    if (after case (final kind, final id)) {
      // A row value lets the index seek straight to the cursor. It needs
      // SQLite 3.15; the upserts this package writes already need 3.24.
      where.add('(kind, entity_id) > (?, ?)');
      variables
        ..add(Variable.withString(kind))
        ..add(Variable.withString(id));
    }
    variables.add(Variable.withInt(limit));

    // `idx_sync_outbox_kind_entity` delivers the rows in this order: a page
    // costs one walk along it from the cursor, and nothing is sorted.
    final rows = await _db
        .customSelect(
          'SELECT kind, entity_id FROM ${TableNames.syncOutbox} '
          'WHERE ${where.join(' AND ')} '
          'GROUP BY kind, entity_id ORDER BY kind, entity_id LIMIT ?',
          variables: variables,
        )
        .get();
    return [
      for (final row in rows)
        (
          row.read<String>(TableColumns.kind),
          row.read<String>(TableColumns.entityId),
        ),
    ];
  }

  /// The stuck operations of `(kind, [id])`, oldest first, and the base of
  /// the oldest of them that has one: the last version of the row this
  /// device had from the server when they were queued.
  @internal
  Future<({List<String> opIds, DateTime? base})> stuckOpsForEntity(
    String kind,
    String id, {
    required int minTryCount,
  }) async {
    final rows = await _db
        .customSelect(
          'SELECT op_id, base_updated_at FROM ${TableNames.syncOutbox} '
          'WHERE kind = ? AND entity_id = ? AND try_count >= ? '
          'ORDER BY +ts, rowid',
          variables: [
            Variable.withString(kind),
            Variable.withString(id),
            Variable.withInt(minTryCount),
          ],
        )
        .get();
    final base = rows
        .map((row) => row.readNullable<int>(TableColumns.baseUpdatedAt))
        .nonNulls
        .firstOrNull;
    return (
      opIds: [for (final row in rows) row.read<String>(TableColumns.opId)],
      base: base == null ? null : decodeTimestamp(base),
    );
  }

  /// The newer operations of a row whose stuck ones were just dropped take
  /// over from them, the way operations queued behind a pushed one do — read
  /// once with all columns needed and updated in one batch so no extra
  /// `sync_outbox` round-trips run inside the transaction:
  ///
  /// * based on [base], the version the dropped ones were based on — the
  ///   last one this device had from the server, and theirs already unless
  ///   an older version of this package queued them with the app's own
  ///   write time. They used to go out on that, and meet a `409` from this
  ///   device itself (QA F25). Another device's write since then is still a
  ///   conflict when they are pushed: a real one.
  /// * carrying [serverRow], the server's row, with their own `changedFields`
  ///   laid over it: an upsert holds the whole row as the app had it, the
  ///   dropped edit included, and sent as it was it would put that edit on
  ///   the server after all. One that names no fields is left as it is.
  /// * returns `combinedChangedFields` (non-null only when every remaining op
  ///   is an upsert that names its fields) so the caller can overlay those
  ///   fields onto [serverRow] for the local row; otherwise leaves the local
  ///   row as it is.
  @internal
  Future<({bool hasLater, Set<String>? combinedChangedFields})> handOverEntity(
    String kind,
    String id, {
    required int maxTryCountExclusive,
    DateTime? base,
    Map<String, Object?>? serverRow,
  }) async {
    final rows = await _db
        .customSelect(
          'SELECT op_id, op, payload, changed_fields, base_updated_at '
          'FROM ${TableNames.syncOutbox} '
          'WHERE kind = ? AND entity_id = ? AND try_count < ?',
          variables: [
            Variable.withString(kind),
            Variable.withString(id),
            Variable.withInt(maxTryCountExclusive),
          ],
        )
        .get();
    if (rows.isEmpty) return (hasLater: false, combinedChangedFields: null);

    var canOverlayLocal = serverRow != null;
    final combinedChanged = <String>{};
    final updates = <(String, int?, String?)>[];
    for (final row in rows) {
      final isDelete = row.read<String>(TableColumns.op) == OpType.delete;
      final changed = decodeStringSet(
        row.readNullable<String>(TableColumns.changedFields),
      );
      if (isDelete || changed == null) {
        canOverlayLocal = false;
      } else if (canOverlayLocal) {
        combinedChanged.addAll(changed);
      }
      if (serverRow != null) {
        final update = _computeRebaseUpdate(
          row,
          serverVersion: base,
          serverRow: serverRow,
          decodedChanged: changed,
        );
        if (update != null) updates.add(update);
      }
    }
    await _applyOpFieldUpdates(updates);
    return (
      hasLater: true,
      combinedChangedFields: canOverlayLocal ? combinedChanged : null,
    );
  }

  static (String, int?, String?)? _computeRebaseUpdate(
    QueryRow row, {
    DateTime? serverVersion,
    Map<String, Object?>? serverRow,
    Set<String>? decodedChanged,
  }) {
    final newBase =
        serverVersion != null &&
            row.readNullable<int>(TableColumns.baseUpdatedAt) != null
        ? encodeTimestamp(serverVersion)
        : null;

    String? newPayload;
    if (serverRow != null &&
        row.read<String>(TableColumns.op) == OpType.upsert) {
      final changed =
          decodedChanged ??
          decodeStringSet(row.readNullable<String>(TableColumns.changedFields));
      if (changed != null) {
        final payload = decodeJsonMap(
          row.readNullable<String>(TableColumns.payload),
        );
        if (payload != null) {
          newPayload = jsonEncode(
            overlayChangedFields(serverRow, payload, changed),
          );
        }
      }
    }
    if (newBase == null && newPayload == null) return null;
    return (row.read<String>(TableColumns.opId), newBase, newPayload);
  }

  /// Applies combined `base_updated_at` and/or `payload` updates for specific
  /// outbox operations in a single typed Drift batch.
  Future<void> _applyOpFieldUpdates(
    List<(String opId, int? baseUpdatedAt, String? payload)> updates,
  ) async {
    if (updates.isEmpty) return;
    final opIdColumn =
        _outbox.columnsByName[TableColumns.opId]! as GeneratedColumn<String>;
    await _db.batch((b) {
      for (final (opId, base, payload) in updates) {
        b.update(
          _outbox,
          SyncOutboxCompanion(
            baseUpdatedAt: base != null ? Value(base) : const Value.absent(),
            payload: payload != null ? Value(payload) : const Value.absent(),
          ),
          where: (_) => opIdColumn.equals(opId),
        );
      }
    });
  }

  /// Acknowledge sent operations (remove from queue).
  Future<void> ack(Iterable<String> opIds) async {
    if (opIds.isEmpty) return;
    await guardDb(
      () => _db.writeWhereIn(
        'DELETE FROM ${TableNames.syncOutbox} WHERE op_id',
        opIds,
        _outbox,
        UpdateKind.delete,
      ),
    );
  }

  /// Deletes every queued operation with `ts <= threshold` — sent or not.
  ///
  /// The outbox holds only what has not reached the server yet, so this
  /// gives up on those edits: the local rows keep them and look synced,
  /// with nothing left to say otherwise. It is not routine cleanup; a queue
  /// that has been growing for a week holds a week of changes. To get rid
  /// of operations that keep failing, use `dropStuckOperations`, which
  /// puts the rows back the way the server has them.
  ///
  /// With [kinds], only the operations of those kinds go — one kind's edits
  /// given up while the others wait, which took a `getEntries(kinds:)`
  /// and an [ack] of what it found; an empty set purges nothing.
  /// Without, every kind's — another engine's on this database too.
  Future<int> purgeOlderThan(DateTime threshold, {Set<String>? kinds}) async {
    if (kinds != null && kinds.isEmpty) return 0;
    return guardDb(() {
      final whereParts = <String>['ts <= ?'];
      final variables = <Variable<Object>>[
        Variable.withInt(threshold.toUtc().millisecondsSinceEpoch),
      ];
      if (kinds != null) addKindsInClause(whereParts, variables, kinds);
      return _db.purgeOutboxWhere(
        whereParts.join(' AND '),
        variables: variables,
      );
    });
  }

  /// Caps the outbox queue for [kind] to its newest [keepLatest] operations,
  /// deleting the oldest excess rows in one transaction and returning how
  /// many operations were removed.
  ///
  /// Recency is determined by `(ts DESC, rowid DESC)` using
  /// `idx_sync_outbox_kind_ts`. Passing `keepLatest: 0` deletes every queued
  /// operation of [kind] directly. Operations of every other kind are
  /// untouched.
  ///
  /// Useful as a bounded ring buffer for high-volume outbox-only streams
  /// (telemetry, analytics, audit logs) while offline. Throws [ArgumentError]
  /// when [kind] is blank or [keepLatest] is negative.
  Future<int> purgeExcess({
    required String kind,
    required int keepLatest,
  }) async {
    if (kind.trim().isEmpty) {
      throw ArgumentError.value(kind, 'kind', 'must not be empty');
    }
    if (keepLatest < 0) {
      throw ArgumentError.value(keepLatest, 'keepLatest', 'must be >= 0');
    }
    return guardDb(
      () => _db.writeInTransaction(() async {
        if (keepLatest == 0) {
          return _db.purgeOutboxWhere(
            'kind = ?',
            variables: [Variable.withString(kind)],
          );
        }
        final boundary = await _db
            .customSelect(
              'SELECT ts, rowid FROM ${TableNames.syncOutbox} '
              'WHERE kind = ? ORDER BY ts DESC, rowid DESC LIMIT 1 OFFSET ?',
              variables: [
                Variable.withString(kind),
                Variable.withInt(keepLatest),
              ],
              readsFrom: {_outbox},
            )
            .get();
        if (boundary.isEmpty) return 0;
        final cutTs = boundary.single.read<int>(TableColumns.ts);
        final cutRowid = boundary.single.read<int>('rowid');
        return _db.purgeOutboxWhere(
          'kind = ? AND ts <= ? AND (ts < ? OR rowid <= ?)',
          variables: [
            Variable.withString(kind),
            Variable.withInt(cutTs),
            Variable.withInt(cutTs),
            Variable.withInt(cutRowid),
          ],
        );
      }),
    );
  }

  static void _checkMinTryCount(int minTryCount) {
    if (minTryCount <= 0) {
      throw ArgumentError.value(minTryCount, 'minTryCount', 'must be > 0');
    }
  }

  static (String, List<Variable<Object>>) _outboxWhere({
    Set<String>? kinds,
    int? minTryCount,
    int? maxTryCountExclusive,
    bool suppressKindsIndex = false,
    List<String> extraWhere = const [],
    List<Variable<Object>> extraVariables = const [],
    bool includeWhereKeyword = true,
  }) {
    final parts = <String>[];
    final variables = <Variable<Object>>[];
    if (minTryCount != null) {
      parts.add('try_count >= ?');
      variables.add(Variable.withInt(minTryCount));
    }
    if (maxTryCountExclusive != null) {
      parts.add('try_count < ?');
      variables.add(Variable.withInt(maxTryCountExclusive));
    }
    if (kinds != null) {
      addKindsInClause(
        parts,
        variables,
        kinds,
        suppressIndex: suppressKindsIndex,
      );
    }
    parts.addAll(extraWhere);
    variables.addAll(extraVariables);
    final sql = parts.isEmpty
        ? ''
        : '${includeWhereKeyword ? 'WHERE ' : ''}${parts.join(' AND ')}'
              '${includeWhereKeyword ? ' ' : ''}';
    return (sql, variables);
  }

  static DateTime _utcMs(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

  static DateTime? _readBaseUpdatedAt(QueryRow row) {
    final raw = row.readNullable<int>(TableColumns.baseUpdatedAt);
    return raw == null ? null : decodeTimestamp(raw);
  }

  static Conflict? _decodeConflict(QueryRow row) {
    final raw = row.readNullable<String>(TableColumns.conflictJson);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final isDelete = row.read<String>(TableColumns.op) == OpType.delete;
      return Conflict(
        kind: row.read<String>(TableColumns.kind),
        entityId: row.read<String>(TableColumns.entityId),
        opId: row.read<String>(TableColumns.opId),
        localData: isDelete
            ? const {}
            : decodeJsonMap(row.readNullable<String>(TableColumns.payload)) ??
                  const {},
        serverData: json['serverData']! as Map<String, Object?>,
        localTimestamp: _utcMs(row.read<int>(TableColumns.ts)),
        serverTimestamp: parseServerTimestamp(json['serverTimestamp']!),
        serverVersion: json['serverVersion'] as String?,
        changedFields: isDelete
            ? null
            : decodeStringSet(
                row.readNullable<String>(TableColumns.changedFields),
              ),
        operationType: isDelete ? OpType.delete : OpType.upsert,
      );
    } on Object {
      return null;
    }
  }

  static Op _rowToOp(QueryRow row) {
    final ts = _utcMs(row.read<int>(TableColumns.ts));
    final baseUpdatedAt = _readBaseUpdatedAt(row);
    if (row.read<String>(TableColumns.op) == OpType.delete) {
      return DeleteOp(
        opId: row.read<String>(TableColumns.opId),
        kind: row.read<String>(TableColumns.kind),
        id: row.read<String>(TableColumns.entityId),
        localTimestamp: ts,
        baseUpdatedAt: baseUpdatedAt,
      );
    }
    return UpsertOp(
      opId: row.read<String>(TableColumns.opId),
      kind: row.read<String>(TableColumns.kind),
      id: row.read<String>(TableColumns.entityId),
      localTimestamp: ts,
      payloadJson:
          decodeJsonMap(row.readNullable<String>(TableColumns.payload)) ??
          <String, Object?>{},
      baseUpdatedAt: baseUpdatedAt,
      changedFields: decodeStringSet(
        row.readNullable<String>(TableColumns.changedFields),
      ),
    );
  }

  static Object? _encodable(Object? value) =>
      value is DateTime ? value.toUtc().toIso8601String() : value.toString();
}
