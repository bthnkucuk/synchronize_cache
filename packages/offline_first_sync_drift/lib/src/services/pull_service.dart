import 'dart:async';

import 'package:collection/collection.dart' show ListExtensions;
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/cursor.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/internal/event_emitter.dart';
import 'package:offline_first_sync_drift/src/internal/json_depth.dart';
import 'package:offline_first_sync_drift/src/internal/server_rows.dart';
import 'package:offline_first_sync_drift/src/internal/sql_limits.dart';
import 'package:offline_first_sync_drift/src/internal/sqlite_errors.dart';
import 'package:offline_first_sync_drift/src/server_timestamp.dart';
import 'package:offline_first_sync_drift/src/services/cursor_service.dart';
import 'package:offline_first_sync_drift/src/services/push_service.dart'
    show RunFailureRecorder;
import 'package:offline_first_sync_drift/src/sync_database.dart';
import 'package:offline_first_sync_drift/src/sync_error.dart';
import 'package:offline_first_sync_drift/src/sync_events.dart';
import 'package:offline_first_sync_drift/src/sync_run_result.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';
import 'package:offline_first_sync_drift/src/transport_adapter.dart';

/// Service for pulling changes from the server.
@immutable
final class const PullService<DB extends SyncDatabaseMixin>({
  required final DB _db,
  required final TransportAdapter _transport,
  required final Map<String, SyncableTable<dynamic>> _tables,
  required final CursorService _cursorService,
  required final SyncConfig _config,
  required final StreamController<SyncEvent> _events,
}) {
  bool get _hasEventListeners => _events.hasListener;

  /// Empty pages followed in a row before a pull gives up on a server that
  /// never returns rows — and pages that did not move the cursor, before it
  /// gives up on one that never returns new ones.
  static const _maxConsecutiveEmptyPages = 32;

  /// Pull changes for specified kinds, and add up what [pullKind] says of
  /// each. [runId]: see [pullKind].
  Future<PullStats> pullKinds(
    Set<String> kinds, {
    int? runId,
    @internal RunFailureRecorder? failureRecorder,
  }) async {
    var pulled = 0;
    var errors = 0;
    for (final kind in kinds) {
      if (_tables.containsKey(kind)) {
        final stats = await pullKind(
          kind,
          runId: runId,
          failureRecorder: failureRecorder,
        );
        pulled += stats.pulled;
        errors += stats.errors;
      }
    }
    return PullStats(pulled: pulled, errors: errors);
  }

  /// Fetches all server rows for [kind] across every page without mutating
  /// local tables or advancing sync cursors (e.g. for `410` snapshot recovery).
  Future<List<Map<String, Object?>>> fetchAllSnapshots(
    String kind, {
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) async {
    final snapshots = <Map<String, Object?>>[];
    await _paginate(
      kind: kind,
      since:
          (updatedSince ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
              .toUtc(),
      includeDeleted: includeDeleted,
      onPage: (page) async {
        snapshots.addAll(page.items);
        return _lastPositionOf(page.items);
      },
    );
    return snapshots;
  }

  /// Shared keyset + pageToken pagination driver with empty-page and
  /// standing-cursor loop guards.
  Future<void> _paginate({
    required String kind,
    required DateTime since,
    String? afterId,
    required bool includeDeleted,
    required Future<(DateTime, String)?> Function(PullPage page) onPage,
  }) async {
    var currentSince = since;
    var currentAfterId = afterId;
    String? token;
    var emptyPages = 0;
    // Pages in a row that did not move the cursor, and named a next page.
    var standingPages = 0;

    while (true) {
      final asked = token;
      final page = await _transport.pull(
        kind: kind,
        updatedSince: currentSince,
        pageSize: _config.pageSize,
        pageToken: asked,
        afterId: currentAfterId,
        includeDeleted: includeDeleted,
      );

      if (page.items.isEmpty) {
        // No rows, but the server may still name a next page (a filter
        // hid every row of this one). Follow it — unless it repeats, or a
        // server keeps producing empty pages without end.
        final next = page.nextPageToken;
        if (next == null ||
            next == token ||
            ++emptyPages > _maxConsecutiveEmptyPages) {
          break;
        }
        token = next;
        continue;
      }
      emptyPages = 0;

      final cursorRow = await onPage(page);
      var moved = false;
      if (cursorRow case (final nextSince, final nextAfterId)) {
        moved =
            !nextSince.isAtSameMomentAs(currentSince) ||
            nextAfterId != currentAfterId;
        currentSince = nextSince;
        currentAfterId = nextAfterId;
      }

      token = page.nextPageToken;
      // A full page that neither moved the cursor nor names a next page
      // would be asked for again, and answered the same way, without end.
      if (token == null && (page.items.length < _config.pageSize || !moved)) {
        break;
      }
      // Nor does one that names a next page: the same rows under a new
      // token every time, or the page naming itself again, kept the pull —
      // and the sync — going for good (security pass, 2026-10-02). Followed
      // like an empty page: a bounded number of times in a row, and never
      // again under the token it was asked with.
      if (moved) {
        standingPages = 0;
      } else if (token == asked ||
          ++standingPages > _maxConsecutiveEmptyPages) {
        break;
      }
    }
  }

  static Object? _rawId(Map<String, Object?>? json) =>
      json?[SyncFields.id] ??
      json?[SyncFields.idUpper] ??
      json?[SyncFields.uuid];

  void _emitPullError(
    String kind,
    Object error,
    StackTrace? stackTrace, {
    int? runId,
    RunFailureRecorder? failureRecorder,
  }) {
    failureRecorder?.recordError(SyncErrorInfo.fromError(error));
    if (_hasEventListeners) {
      _events.emit(
        SyncErrorEvent.of(
          SyncPhase.pull,
          error,
          stackTrace: stackTrace,
          runId: runId,
          kind: kind,
        ),
      );
    }
  }

  /// Reports a pulled row that was skipped: one the app could not read
  /// ([refused] false: `fromJson` or the `Insertable` threw) as a
  /// [ParseException], one the database refused (a constraint, a value too
  /// long for its column) as a [DatabaseException]. Both used to be a
  /// [ParseException] — "the server sent something we cannot read" for a row
  /// the server sent well and this device's schema did not take.
  void _reportSkippedRow(
    String kind,
    Map<String, Object?>? json,
    Object error,
    StackTrace stackTrace, {
    required bool refused,
    int? runId,
    RunFailureRecorder? failureRecorder,
  }) {
    final id = _rawId(json);
    final what =
        'Skipped a pulled "$kind" row${id == null ? '' : ' (id $id)'} that '
        'could not be ${refused ? 'stored' : 'read'}: $error';
    _emitPullError(
      kind,
      refused
          ? DatabaseException(what, error, stackTrace)
          : ParseException(what, error, stackTrace),
      stackTrace,
      runId: runId,
      failureRecorder: failureRecorder,
    );
  }

  /// The entity id of a pulled row as the outbox keys it
  /// ([SyncableTable.idOf]), or null when the table cannot tell — such a
  /// row is stored as it always was.
  static String? _idOf(
    SyncableTable<dynamic> table,
    Object? entity,
    Map<String, Object?> json,
  ) {
    try {
      return table.idOfWithJson(entity, json);
    } on Object {
      return null;
    }
  }

  /// The ids among [ids] that have a local row in [table]'s table; null when
  /// the table cannot pick rows out by their entity id
  /// ([SyncableTable.entityIdColumn]) — every row is then stored as it
  /// always was.
  FutureOr<Set<String>?> _presentIds(
    SyncableTable<dynamic> table,
    List<String> ids,
  ) {
    final idColumn = table.entityIdColumn;
    if (idColumn == null) return null;
    if (ids.isEmpty) return const {};
    return _queryPresentIds(table, idColumn, ids);
  }

  Future<Set<String>> _queryPresentIds(
    SyncableTable<dynamic> table,
    GeneratedColumn<Object> idColumn,
    List<String> ids,
  ) async {
    final present = <String>{};
    final quotedTable = quoteSqlIdentifier(table.table.actualTableName);
    final quotedId = quoteSqlIdentifier(idColumn.name);
    for (final chunk in ids.slices(maxSqlVariables)) {
      final rows = await _db
          .customSelect(
            'SELECT $quotedId AS id FROM $quotedTable '
            'WHERE $quotedId IN (${sqlPlaceholders(chunk.length)})',
            variables: [for (final id in chunk) Variable.withString(id)],
            readsFrom: {table.table},
          )
          .get();
      for (final row in rows) {
        present.add('${row.data['id']}');
      }
    }
    return present;
  }

  /// Reports a page of [kind] of which no row says where it is — no
  /// version the engine can read ([parseServerTimestamp]), or no id: the
  /// cursor cannot move past it, and the next pull asks for the same rows
  /// again. [first] is the page's first row, to show what it sent. That used
  /// to go unsaid: a server whose versions were epoch numbers had every row
  /// pulled again at every sync, and only the first page of a kind ever
  /// arrived (edge-cases round, PR3).
  void _reportNoPosition(
    String kind,
    int rows,
    Map<String, Object?>? first, {
    int? runId,
    RunFailureRecorder? failureRecorder,
  }) {
    final ts =
        first?[SyncFields.updatedAt] ?? first?[SyncFields.updatedAtSnake];
    final id = _rawId(first);
    final what = switch ((first, ts, id)) {
      (null, _, _) => 'its first row is not a JSON object',
      (_, null, _) => 'its first row has no updated_at',
      (_, _, null) => 'its first row has no id',
      (_, final String version, _) => 'its first row has updated_at "$version"',
      (_, final version, _) => 'its first row has updated_at $version',
    };
    _emitPullError(
      kind,
      ParseException(
        'Pull of kind=$kind: no row of a page of $rows says where it is — '
        'a version the engine can read (an ISO-8601 string, or '
        'milliseconds since the epoch) and an id; $what. The cursor stays '
        'where it was, and the next pull asks for the same rows again.',
      ),
      null,
      runId: runId,
      failureRecorder: failureRecorder,
    );
  }

  /// Where a pulled row is in `(updated_at, id)` order, or `null` when it
  /// does not say: either is missing, or the version is not a timestamp.
  /// When [strictKind] is provided, throws [ParseException] instead.
  (DateTime, String)? _positionOf(
    Map<String, Object?> json, {
    String? strictKind,
  }) {
    final tsRaw = json[SyncFields.updatedAt] ?? json[SyncFields.updatedAtSnake];
    final id = _rawId(json);
    if (strictKind != null) {
      if (tsRaw == null) {
        throw ParseException(
          'Transport returned item without updatedAt for kind=$strictKind',
        );
      }
      // `null.toString()` is the legal string "null"; persisting it would
      // silently poison keyset pagination for this kind.
      if (id == null) {
        throw ParseException(
          'Transport returned item without id for kind=$strictKind',
        );
      }
      return (parseServerTimestamp(tsRaw), id.toString());
    }
    if (id == null) return null;
    final ts = tryParseServerTimestamp(tsRaw);
    return ts == null ? null : (ts, id.toString());
  }

  /// Scans [items] backward to find the last row that names a readable
  /// `(updated_at, id)` position, avoiding per-row timestamp parsing across
  /// the whole page.
  (DateTime, String)? _lastPositionOf(List<Map<String, Object?>> items) {
    for (var i = items.length - 1; i >= 0; i--) {
      try {
        if (_positionOf(items[i]) case final position?) return position;
      } on Object {
        // Lazily cast lists throw on non-object elements; keep scanning.
      }
    }
    return null;
  }

  /// Whether [error] is the database refusing one row — a constraint it
  /// breaks (SQLITE_CONSTRAINT: SQLite undoes that statement and nothing
  /// else), or a value drift's own checks refuse (`InvalidDataException`, a
  /// text longer than its column's `withLength`: thrown before any
  /// statement runs) — and nothing worse.
  static bool _refusesARow(Object error) =>
      error is InvalidDataException ||
      sqliteResultCodeOf(error) == sqliteConstraint;

  /// Runs [store] — a page of [kind], [rows] rows, and the cursor past them
  /// — in one transaction. When the database fails it, the error says what
  /// SQLite said, by name: a [DatabaseException] whose cause is SQLite's
  /// error itself. It used to be whatever drift met last — on a full disk
  /// "cannot commit - no transaction is active", SQLITE_FULL nowhere.
  Future<void> _storePage(
    String kind,
    int rows,
    Future<void> Function() store,
  ) async {
    try {
      await _db.writeInTransaction(store);
    } on SyncException {
      rethrow;
    } on Object catch (e, st) {
      final sqlite = sqliteErrorOf(e, st);
      if (sqlite == null) rethrow;
      throw DatabaseException(
        'Pull failed for kind=$kind: a page of $rows rows could not be '
        'stored (${sqliteCodeName(sqlite.extendedCode)}: '
        '${firstLineOf(sqlite.error)}); nothing of it was, and the cursor '
        'stays where it was',
        sqlite.error,
        sqlite.stackTrace ?? st,
      );
    }
  }

  /// Pull changes for a kind: how many rows were received
  /// ([PullStats.pulled]), and how many of them were skipped
  /// ([PullStats.errors], with [SyncConfig.skipInvalidPulledRows]: each one
  /// is reported as a [SyncErrorEvent]). [runId] is the run this pull is part
  /// of, for those events ([SyncErrorEvent.runId]).
  Future<PullStats> pullKind(
    String kind, {
    int? runId,
    @internal RunFailureRecorder? failureRecorder,
  }) async {
    final tableConfig = _tables[kind];
    if (tableConfig == null) return const PullStats(pulled: 0);

    var done = 0;
    var skippedRows = 0;

    try {
      final cursor = await _cursorService.get(kind);
      await _paginate(
        kind: kind,
        since:
            cursor?.ts ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        afterId: cursor?.lastId,
        includeDeleted: true,
        onPage: (page) async {
          var upserts = 0;
          var deletes = 0;
          // A row this app cannot read (a field the model does not expect, a
          // null where it needs a value, …) must not take the page down with
          // it: the cursor only moves when a page was stored, so one such row
          // stopped this kind at the same place in every later sync, forever.
          // It is skipped and reported; everything around it arrives.
          final rows = <Insertable<dynamic>>[];
          final tombstones = <bool>[];
          // The entity id of each row, as the outbox keys it; null when the
          // table cannot say.
          final ids = <String?>[];
          // The JSON each row was read from, so that a row the database
          // refuses is reported with its id.
          final jsons = <Map<String, Object?>?>[];
          // The page's first row, for a page of which no row names a position.
          Map<String, Object?>? firstRow;

          for (var i = 0; i < page.items.length; i++) {
            Map<String, Object?>? json;
            final Object? entity;
            final Insertable<dynamic> row;
            try {
              // By index, inside the `try`: a transport may hand over a lazily
              // cast list (`RestTransport` does), which throws right here for
              // an element that is not a JSON object.
              json = page.items[i];
              if (i == 0) firstRow = json;
              // Read, stored, encoded into an edit's operation, compared or
              // printed, it would run out of stack.
              if (nestsDeeperThan(json, maxRowDepth)) {
                throw const FormatException(
                  'The row nests deeper than $maxRowDepth levels',
                );
              }
              entity = tableConfig.fromJson(json);
              row = tableConfig.serverRow(entity);
            } on Object catch (e, st) {
              if (!_config.skipInvalidPulledRows) rethrow;
              skippedRows++;
              _reportSkippedRow(
                kind,
                json,
                e,
                st,
                refused: false,
                runId: runId,
                failureRecorder: failureRecorder,
              );
              continue;
            }
            final deletedAt =
                json[SyncFields.deletedAt] ?? json[SyncFields.deletedAtSnake];
            rows.add(row);
            tombstones.add(deletedAt != null);
            ids.add(_idOf(tableConfig, entity, json));
            jsons.add(json);
          }

          // With `skipInvalidPulledRows` a last row that does not say where it
          // is (no version, no id) is one more row to skip: the cursor goes to
          // the last row that does. Without it, it is the error it always was —
          // before anything of the page is written.
          final cursorRow = _config.skipInvalidPulledRows
              ? _lastPositionOf(page.items)
              : _positionOf(page.items.last, strictKind: kind);

          // The page's rows and the cursor that moves past them are one
          // commit. They used to be two — the rows in the batch's transaction,
          // the cursor on its own — and on a device every commit is a write to
          // storage: a pull of N pages cost 2N of them, and the cursor could be
          // committed apart from the rows it stands for.
          final skipped = <(Map<String, Object?>?, Object, StackTrace)>[];
          var waiting = 0;
          var unknownDeletes = 0;
          await _storePage(kind, page.items.length, () async {
            // A row with operations queued here shows this device's version:
            // the pulled one is not written over it. Its operations still carry
            // the version they were based on, so their push meets this one as
            // the conflict it is; the write-back of the last of them makes the
            // row the server's. Read in the page's transaction, so an edit
            // queued meanwhile is either seen here or made after the page.
            final queued = await _db.outbox.queuedEntityIds(kind, ids.nonNulls);
            // A tombstone of a row this device does not have deletes nothing
            // here: it is not stored, nor counted as a deletion. A new
            // device's first pull used to store every row ever deleted on the
            // server, and report them as deletions ("1337 received (122
            // deletions)").
            final presentOrFuture = _presentIds(tableConfig, [
              for (var i = 0; i < rows.length; i++)
                if (tombstones[i] && !queued.contains(ids[i])) ?ids[i],
            ]);
            final present = presentOrFuture is Future<Set<String>?>
                ? await presentOrFuture
                : presentOrFuture;
            final stored = <int>[];
            for (var i = 0; i < rows.length; i++) {
              final id = ids[i];
              if (queued.contains(id)) {
                waiting++;
              } else if (tombstones[i] &&
                  id != null &&
                  present != null &&
                  !present.contains(id)) {
                unknownDeletes++;
              } else {
                stored.add(i);
              }
            }
            for (final i in stored) {
              tombstones[i] ? deletes++ : upserts++;
            }
            // An upsert, never `INSERT OR REPLACE`: REPLACE deletes the row and
            // writes a new one, and with `PRAGMA foreign_keys = ON` that delete
            // cascades — every pulled update of a parent row took its local
            // child rows with it. Only a row the database refused is a row to
            // skip; anything else (e.g. SQLITE_FULL) fails the page before
            // another statement runs (edge-cases round, LS3).
            await batchUpsertWithFallback<int>(
              _db,
              tableConfig.table,
              stored,
              insertableOf: (i) => rows[i],
              shouldFallback: (e) =>
                  _config.skipInvalidPulledRows && _refusesARow(e),
              onRowError: (i, e, st) {
                tombstones[i] ? deletes-- : upserts--;
                skipped.add((jsons[i], e, st));
              },
            );
            if (cursorRow case (final nextSince, final nextAfterId)) {
              await _cursorService.set(
                kind,
                Cursor(ts: nextSince, lastId: nextAfterId),
              );
            }
          });

          // Said once the page is committed: a listener that reads the table
          // then finds what was reported.
          skippedRows += skipped.length;
          for (final (json, error, stackTrace) in skipped) {
            _reportSkippedRow(
              kind,
              json,
              error,
              stackTrace,
              refused: true,
              runId: runId,
              failureRecorder: failureRecorder,
            );
          }
          if (_hasEventListeners) {
            _events.emit(
              CacheUpdateEvent(
                kind,
                upserts: upserts,
                deletes: deletes,
                waiting: waiting,
                unknownDeletes: unknownDeletes,
              ),
            );
          }
          if (cursorRow == null) {
            _reportNoPosition(
              kind,
              page.items.length,
              firstRow,
              runId: runId,
              failureRecorder: failureRecorder,
            );
          }

          done += page.items.length;
          if (_hasEventListeners) {
            _events
              ..emit(
                PullPageProcessedEvent(
                  kind: kind,
                  pageSize: page.items.length,
                  totalDone: done,
                  // The rows that could be read: the page itself may be a
                  // lazily cast list that throws for an element that is not an
                  // object.
                  rows: _config.eventsCarryRows ? [...jsons.nonNulls] : null,
                ),
              )
              ..emit(SyncProgress(SyncPhase.pull, done, done));
          }
          return cursorRow;
        },
      );
    } on SyncException {
      rethrow;
    } catch (e, st) {
      throw SyncOperationException(
        'Pull failed for kind=$kind',
        phase: 'pull',
        cause: e,
        stackTrace: st,
      );
    }

    return PullStats(pulled: done, errors: skippedRows);
  }
}
