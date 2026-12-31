import 'dart:async';
import 'dart:convert';

import 'package:docs_example/features/sync_log/model/row_compare.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// What the sync's traffic said about one exchange with the backend — a
/// queued change sent, a page pulled, a row fetched — for the sync log.
///
/// The engine's events say that a change was sent, that a page was stored,
/// that a conflict was settled; they do not carry the rows. What was sent,
/// what the server answered, and how a pulled row differs from the row this
/// device had are read here, on the wire, while the exchange is under way.
@immutable
sealed class WireFact {
  const new({required this.kind, this.status, this.error});

  /// The kind the request was about (`/todos` → `todos`).
  final String kind;

  /// The HTTP status of the answer; `null` when none came.
  final int? status;

  /// What the request threw instead of answering: no connection, a
  /// timeout.
  final Object? error;

  /// Whether the exchange failed: no answer, or an answer that is neither a
  /// success nor a conflict.
  bool get failed =>
      error != null ||
      (status != null &&
          status! >= 400 &&
          !const {404, 409, 412, 428}.contains(status));
}

/// A queued change sent: `PUT /{kind}/{id}` or `DELETE /{kind}/{id}`, and
/// what the server answered.
final class PushFact extends WireFact {
  const new({
    required super.kind,
    required this.entityId,
    required this.opId,
    required this.isDelete,
    super.status,
    super.error,
    this.forceKey,
    this.resolveKey,
    this.sent,
    this.base,
    this.response,
    this.queued,
    this.title,
  });

  final String entityId;

  /// The operation's id: its `X-Idempotency-Key`, without the force suffix.
  final String opId;
  final bool isDelete;

  /// A forced push's own key (`{opId}:force:{fingerprint}`); `null` for an
  /// ordinary push.
  final String? forceKey;

  /// The key of a resolution's write based on the version the conflict
  /// reported (`{opId}:resolve:{fingerprint}`); `null` for an ordinary push.
  final String? resolveKey;

  /// The record as sent, without `_baseUpdatedAt`; `null` for a delete.
  final Map<String, Object?>? sent;

  /// The version the change was based on (`_baseUpdatedAt`).
  final DateTime? base;

  /// The answer's JSON object: the stored record, or a conflict's
  /// `{"error": "conflict", "current": …}`.
  final Map<String, Object?>? response;

  /// The queued operation as the outbox had it when it was sent: its
  /// attempts, its changed fields, what it last failed with.
  final OutboxEntry? queued;

  /// What the record is called, when the request did not say: a delete
  /// carries no record.
  final String? title;

  bool get forced => forceKey != null;

  /// Whether this request wrote the resolution of a conflict: forced, or
  /// based on the version the conflict reported.
  bool get resolves => forceKey != null || resolveKey != null;
}

/// A page pulled: `GET /{kind}?updatedSince=…`, with each row as the server
/// sent it next to the row this device had before the page was stored.
final class PullFact extends WireFact {
  const new({
    required super.kind,
    super.status,
    super.error,
    this.rows = const [],
    this.count = 0,
  });

  /// The page's rows, the first `SyncWire.maxRowsPerPage` of them.
  final List<PulledRow> rows;

  /// How many of [rows] are [device]'s own changes coming back — the
  /// device the server names as their writer (QA round 4, N29).
  int ownRows(String? device) => device == null
      ? 0
      : rows.where((row) => row.row['device_id'] == device).length;

  /// How many of [rows] are another device's that this device had already
  /// as the server has them: read again, nothing changed — a full
  /// resync's, a catch-up's (QA round 5, CT-2). What the run's records
  /// tell "Already as the server has it" ([unchangedByPull]).
  int readAgainRows(String? device) => rows
      .where(
        (row) =>
            (device == null || row.row['device_id'] != device) &&
            unchangedByPull(row.row, row.before),
      )
      .length;

  /// How many rows the page had.
  final int count;
}

/// One row of a pulled page.
@immutable
final class PulledRow {
  const new(this.row, {this.before, this.queuedHere = false});

  /// The row as the server sent it.
  final Map<String, Object?> row;

  /// The row as this device had it; `null` for a row it did not have.
  final Map<String, Object?>? before;

  /// Whether this device had a change of it queued. The pull does not store
  /// the pulled row over it (`CacheUpdateEvent.waiting`): the row keeps this
  /// device's version, and the queued change meets the pulled one as a
  /// conflict at its push.
  final bool queuedHere;
}

/// A row fetched on its own: `GET /{kind}/{id}` — what discarding a stuck
/// change does to put the row back the way the server has it.
final class FetchFact extends WireFact {
  const new({
    required super.kind,
    required this.entityId,
    super.status,
    super.error,
    this.response,
  });

  final String entityId;
  final Map<String, Object?>? response;
}

/// Reads [ids] of one kind from this device's table, as JSON by id.
typedef RowReader = Future<Map<String, Map<String, Object?>>> Function(
  List<String> ids,
);

/// A [RowReader] over [table] — the rows as `SyncableTable.toJson` writes
/// them, which is what the server sends too.
RowReader rowReaderOf<T>(GeneratedDatabase db, SyncableTable<T> table) =>
    (ids) async {
      final column = table.entityIdColumn;
      if (column == null || ids.isEmpty) return const {};
      final rows = await (db.select(
        table.table,
      )..where((_) => column.isIn(ids))).get();
      return {for (final row in rows) table.idOf(row): table.toJson(row)};
    };

/// What the wire reads of this device's database while an exchange is under
/// way: the queued operation a request sends, the rows a page is stored
/// over. The outbox is read through the engine's own view ([OutboxEntry]).
final class SyncWireReads {
  new(this._db, this._rows, {this.stuckAt = 5});

  final SyncDatabaseMixin _db;
  final Map<String, RowReader> _rows;

  /// How many counted failures make an operation stuck.
  final int stuckAt;

  /// The queued operation [opId] of [kind]/[id].
  Future<OutboxEntry?> entry(String kind, String id, String opId) async {
    final entries = await _db.outbox.getEntries(
      kinds: {kind},
      ids: {id},
      stuckAt: stuckAt,
    );
    for (final entry in entries) {
      if (entry.opId == opId) return entry;
    }
    return null;
  }

  /// The rows [ids] of [kind] as this device has them.
  Future<Map<String, Map<String, Object?>>> rows(
    String kind,
    List<String> ids,
  ) async => await _rows[kind]?.call(ids) ?? const {};

  /// Which of [ids] of [kind] have a change queued.
  Future<Set<String>> queued(String kind, Set<String> ids) async => {
    for (final entry in await _db.outbox.getEntries(kinds: {kind}, ids: ids))
      entry.entityId,
  };
}

/// The sync's requests, told to the sync log as [WireFact]s — and every
/// request marked with the device it comes from (`X-Device-Id`), which the
/// backend keeps as the record's `device_id`.
///
/// It sits between the transport and the session's client, so it sees what
/// the transport sends and what comes back, retries included. A request of
/// a kind it does not know, or to another host, goes through untouched. A
/// pulled page is handed on only once the rows it will be stored over have
/// been read, so "what this device had" is what it had before the pull.
final class SyncWire extends http.BaseClient {
  /// Requests go through [inner]; without one, a client of its own, which
  /// [close] closes.
  new({
    required this.backendUrl,
    required this._kinds,
    http.Client? inner,
    this.device,
    this.reads,
    this.onFact,
  }) : _inner = inner ?? http.Client(),
       _ownsInner = inner == null;

  /// How many rows of a page the wire looks at: the log keeps a bounded
  /// number of records per run anyway.
  static const maxRowsPerPage = 100;

  /// The header that names the device a request comes from.
  static const deviceHeader = 'X-Device-Id';

  final Uri backendUrl;
  final Set<String> _kinds;
  final http.Client _inner;
  final bool _ownsInner;

  /// This device; `null` sends no `X-Device-Id`.
  final String? device;

  /// Reads the outbox and the rows; `null` reads nothing.
  final SyncWireReads? reads;

  /// Where the facts go; `null` tells nobody.
  void Function(WireFact fact)? onFact;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (device case final device?) request.headers[deviceHeader] = device;
    final told = onFact;
    final route = _routeOf(request.url);
    if (told == null || route == null) return _inner.send(request);
    // The log is never a reason for a request to fail.
    void tell(WireFact fact) {
      try {
        told(fact);
      } on Object {
        // Told nobody: the request goes on as it went.
      }
    }

    final (kind, id) = route;
    return switch ((request.method, id)) {
      ('GET', null) => _pull(request, kind, tell),
      ('GET', final String id) => _fetch(request, kind, id, tell),
      ('PUT' || 'DELETE', final String id) => _push(request, kind, id, tell),
      _ => _inner.send(request),
    };
  }

  Future<http.StreamedResponse> _push(
    http.BaseRequest request,
    String kind,
    String id,
    void Function(WireFact fact) tell,
  ) async {
    // Case W8 (docs/cases.md): a forced push carries a key of its own,
    // `{opId}:force:{fingerprint}` — the log shows it; so does the write of
    // a resolution based on the version the conflict reported,
    // `{opId}:resolve:{fingerprint}`.
    final key = request.headers['X-Idempotency-Key'] ?? '';
    final forced = key.indexOf(':force:');
    final resolves = forced < 0 ? key.indexOf(':resolve:') : -1;
    final suffix = forced >= 0 ? forced : resolves;
    final opId = suffix < 0 ? key : key.substring(0, suffix);
    final isDelete = request.method == 'DELETE';
    Map<String, Object?>? sent;
    DateTime? base;
    if (request is http.Request && request.body.isNotEmpty) {
      final body = _object(request.body);
      if (body != null) {
        base = _date(body['_baseUpdatedAt']);
        sent = {...body}..remove('_baseUpdatedAt');
      }
    }
    base ??= _date(request.url.queryParameters['_baseUpdatedAt']);
    final queued = await _quietly(() => reads?.entry(kind, id, opId));
    // A delete sends no record: its name comes from the row here.
    final title = sent == null
        ? _titleOf((await _quietly(() => reads?.rows(kind, [id])))?[id])
        : null;

    PushFact fact({int? status, Object? error, Map<String, Object?>? body}) =>
        PushFact(
          kind: kind,
          entityId: id,
          opId: opId,
          isDelete: isDelete,
          status: status,
          error: error,
          forceKey: forced < 0 ? null : key,
          resolveKey: resolves < 0 ? null : key,
          sent: sent,
          base: base,
          response: body,
          queued: queued,
          title: title,
        );

    final http.StreamedResponse response;
    final List<int> bytes;
    try {
      response = await _inner.send(request);
      bytes = await response.stream.toBytes();
    } on Object catch (error) {
      tell(fact(error: error));
      rethrow;
    }
    tell(
      fact(
        status: response.statusCode,
        body: _object(utf8.decode(bytes, allowMalformed: true)),
      ),
    );
    return _again(response, bytes);
  }

  Future<http.StreamedResponse> _pull(
    http.BaseRequest request,
    String kind,
    void Function(WireFact fact) tell,
  ) async {
    final http.StreamedResponse response;
    final List<int> bytes;
    try {
      response = await _inner.send(request);
      bytes = await response.stream.toBytes();
    } on Object catch (error) {
      tell(PullFact(kind: kind, error: error));
      rethrow;
    }
    final status = response.statusCode;
    if (status < 200 || status >= 300) {
      tell(PullFact(kind: kind, status: status));
      return _again(response, bytes);
    }
    final items = [
      for (final item
          in (_object(utf8.decode(bytes, allowMalformed: true))?['items']
                  as List?) ??
              const [])
        if (item is Map) item.cast<String, Object?>(),
    ];
    final looked = items.take(maxRowsPerPage).toList();
    final ids = [
      for (final item in looked)
        if (item['id'] != null) '${item['id']}',
    ];
    // Case P6 (docs/cases.md): the rows a page is stored over, read before
    // the engine writes it. A row with a change queued here is not written
    // over: that change meets the pulled version at its push.
    final before = await _quietly(() => reads?.rows(kind, ids)) ?? const {};
    final queued =
        await _quietly(() => reads?.queued(kind, ids.toSet())) ??
        const <String>{};
    tell(
      PullFact(
        kind: kind,
        status: status,
        count: items.length,
        rows: [
          for (final item in looked)
            PulledRow(
              item,
              before: before['${item['id']}'],
              queuedHere: queued.contains('${item['id']}'),
            ),
        ],
      ),
    );
    return _again(response, bytes);
  }

  Future<http.StreamedResponse> _fetch(
    http.BaseRequest request,
    String kind,
    String id,
    void Function(WireFact fact) tell,
  ) async {
    final http.StreamedResponse response;
    final List<int> bytes;
    try {
      response = await _inner.send(request);
      bytes = await response.stream.toBytes();
    } on Object catch (error) {
      tell(FetchFact(kind: kind, entityId: id, error: error));
      rethrow;
    }
    tell(
      FetchFact(
        kind: kind,
        entityId: id,
        status: response.statusCode,
        response: _object(utf8.decode(bytes, allowMalformed: true)),
      ),
    );
    return _again(response, bytes);
  }

  /// `(kind, id)` of a request of the sync — `id` null for a collection —
  /// or `null` for any other request.
  (String, String?)? _routeOf(Uri url) {
    if (url.origin != backendUrl.origin) return null;
    final base = backendUrl.pathSegments.where((s) => s.isNotEmpty).toList();
    final segments = url.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length < base.length + 1) return null;
    for (var i = 0; i < base.length; i++) {
      if (segments[i] != base[i]) return null;
    }
    final rest = segments.sublist(base.length);
    if (!_kinds.contains(rest.first) || rest.length > 2) return null;
    return (rest.first, rest.length == 2 ? rest[1] : null);
  }

  /// [response] with its body — read already — to be read once more.
  static http.StreamedResponse _again(
    http.StreamedResponse response,
    List<int> bytes,
  ) => http.StreamedResponse(
    Stream.value(bytes),
    response.statusCode,
    contentLength: bytes.length,
    request: response.request,
    headers: response.headers,
    isRedirect: response.isRedirect,
    persistentConnection: response.persistentConnection,
    reasonPhrase: response.reasonPhrase,
  );

  /// What [read] returns, or `null` when it fails: the log is never a
  /// reason for a request to fail.
  static Future<T?> _quietly<T>(Future<T>? Function() read) async {
    try {
      return await read();
    } on Object {
      return null;
    }
  }

  static Map<String, Object?>? _object(String text) {
    if (text.isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      return decoded is Map ? decoded.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    }
  }

  static DateTime? _date(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;

  static String? _titleOf(Map<String, Object?>? row) =>
      (row?['title'] ?? row?['name']) as String?;

  @override
  void close() {
    if (_ownsInner) _inner.close();
  }
}
