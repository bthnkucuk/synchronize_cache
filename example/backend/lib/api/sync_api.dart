import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:demo_backend/models/sync_record.dart';
import 'package:demo_backend/repositories/sync_repository.dart';
import 'package:demo_backend/services/simulation_service.dart';
import 'package:demo_backend/utils/server_clock.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();
const _jsonHeaders = {'Content-Type': 'application/json'};

/// Thrown by a [RecordParser] when the request body is not a valid record.
///
/// The message is what the client sees in `{"error": …}` of the `400`, so
/// write it for a human ("title is required and must be 1-255 characters").
class InvalidRecord implements Exception {
  const InvalidRecord(this.message);
  final String message;
}

/// The longest `title` a record may have.
///
/// Not this server's limit but its clients': the example app's local tables
/// declare `title` as `withLength(max: 255)`, and a pulled row the local
/// database refuses is skipped — on every device, for good, because the
/// cursor moves past it. A title no client can store must therefore never
/// exist here, so a longer one is refused before it is written. The app's
/// forms stop at the same length, and never send one.
const maxTitleLength = 255;

/// The request header that names the device a request comes from.
const deviceHeader = 'x-device-id';

/// The longest device id a record keeps; a longer one is cut.
const maxDeviceIdLength = 64;

/// The device [request] says it comes from — its `X-Device-Id` header — or
/// else [named] (a `device_id` in its body, a `device` a hook was given),
/// cut to [maxDeviceIdLength]; `null` when neither says.
///
/// The header wins: it is what the device that sent this request says of
/// itself, where a body can carry a `device_id` it was handed — a merge of
/// another device's version, an edit queued before a resolution. The server
/// keeps it as the record's `device_id`, so a pull says which device a
/// change came from.
String? deviceOf(Request request, [Object? named]) {
  final header = request.headers[deviceHeader]?.trim();
  final device = header != null && header.isNotEmpty
      ? header
      : (named is String && named.trim().isNotEmpty ? named.trim() : null);
  if (device == null) return null;
  return device.length <= maxDeviceIdLength
      ? device
      : device.substring(0, maxDeviceIdLength);
}

/// Builds the record a write wants to store, or throws [InvalidRecord].
///
/// [id] comes from the URL (`PUT /todos/{id}`) or from the body / a fresh
/// uuid (`POST /todos`), [userId] is the caller — never a `user_id` the body
/// names — and [now] is the version the server stamps on it. The body's
/// `device_id` is already the one [deviceOf] says.
typedef RecordParser<T extends SyncRecord> = T Function(
  String id,
  String userId,
  Map<String, dynamic> json,
  DateTime now,
);

/// The version a write says it was made on — a `PUT`'s `_baseUpdatedAt`, a
/// `DELETE`'s query or `X-Base-Updated-At`, a batch operation's
/// `baseUpdatedAt` ([name]) — or `null` when it names none.
///
/// One that is there but is not a time throws [InvalidRecord], a `400`: it
/// cannot be compared with the record's version, and taken for none the
/// write would skip its conflict check and overwrite whatever another device
/// wrote. The library never sends one; a hand-written or older client may.
DateTime? readBase(Object? value, {String name = '_baseUpdatedAt'}) {
  if (value == null) return null;
  final parsed = value is String ? DateTime.tryParse(value) : null;
  if (parsed == null) {
    throw InvalidRecord(
      '$name is not a time: ${jsonEncode(value)}. Send the updated_at of the '
      'version the write is based on, or none for a new record',
    );
  }
  return parsed;
}

/// Reads the `title` every kind in this example requires: 1 to
/// [maxTitleLength] characters, counted the way a Dart `String` and the
/// clients' SQLite count them (UTF-16 code units — an emoji is two or more).
String requiredTitle(Map<String, dynamic> json) {
  final title = json['title'];
  if (title is! String || title.isEmpty) {
    throw const InvalidRecord(
      'title is required and must be 1-$maxTitleLength characters',
    );
  }
  if (title.length > maxTitleLength) {
    throw InvalidRecord(
      'title must be at most $maxTitleLength characters, and this one has '
      '${title.length}',
    );
  }
  return title;
}

/// The REST endpoints of one synced kind, answered for one signed-in user.
///
/// `/todos` and `/notes` are the same eight lines of routing on top of this:
/// list with `updatedSince`/`limit`/`pageToken`/`includeDeleted`, upsert with
/// the `_baseUpdatedAt` version check, and soft delete. Holding it in one
/// place is what keeps the two kinds honestly identical — a second kind that
/// quietly disagrees about paging or conflicts would not demonstrate much.
///
/// Everything is scoped to [userId]: a pull returns their records only, a
/// write stores the record as theirs, and a record of another user answers
/// `404` exactly like an id that was never used.
class SyncApi<T extends SyncRecord> {
  const SyncApi({
    required this.kind,
    required this.userId,
    required this.repository,
    required this.simulations,
    required this.parse,
    required this.notFoundMessage,
  });

  /// The wire name of the kind (`todos`, `notes`).
  final String kind;

  /// The signed-in caller, from the request's token.
  final String userId;
  final SyncRepository<T> repository;
  final SimulationService simulations;
  final RecordParser<T> parse;

  /// What a `404` says, e.g. `'Todo not found'`.
  final String notFoundMessage;

  /// Handles `GET /{kind}` and `POST /{kind}`.
  Future<Response> collection(Request request) async {
    return switch (request.method) {
      HttpMethod.get => _list(request),
      HttpMethod.post => await _create(request),
      _ => Response(statusCode: 405),
    };
  }

  /// Handles `GET`, `PUT` and `DELETE` on `/{kind}/{id}`.
  ///
  /// [id] is the path's segment as the router hands it over — still
  /// percent-encoded: `L1%3A1` for `L1:1`, a composite key's id. It is
  /// decoded here ([pathId]), so the id in the path is the id the client
  /// keys the row on; a malformed one is refused with `400`.
  Future<Response> entity(Request request, String id) async {
    final decoded = pathId(id);
    if (decoded == null) {
      return Response(
        statusCode: 400,
        body: jsonEncode({'error': 'Malformed id in the path: $id'}),
        headers: _jsonHeaders,
      );
    }
    id = decoded;
    return switch (request.method) {
      HttpMethod.get => _read(id),
      HttpMethod.put => await _update(request, id),
      HttpMethod.delete => _delete(request, id),
      _ => Response(statusCode: 405),
    };
  }

  Response _list(Request request) {
    final params = request.uri.queryParameters;

    DateTime? updatedSince;
    if (params['updatedSince'] != null) {
      updatedSince = DateTime.tryParse(params['updatedSince']!);
    }

    final limit = (int.tryParse(params['limit'] ?? '') ?? 500).clamp(1, 1000);
    final pageToken = params['pageToken'];
    // The sync client's cursor beside `updatedSince`: the last id it stored.
    final afterId = params['afterId'];

    // Armed via `POST /simulate/fail_lists` — by this user, for this kind or
    // any: the connection drops mid-download.
    final failure = simulations.takeListFailure(user: userId, kind: kind);
    if (failure != null) {
      return Response(
        statusCode: failure,
        body: jsonEncode({'error': 'simulated $failure'}),
        headers: _jsonHeaders,
      );
    }

    // Armed via `POST /simulate/empty_page`: nothing on this page, more behind
    // it. The token matches no record, so the next request starts from the top.
    if (simulations.takeEmptyPage(user: userId, kind: kind)) {
      const next = 'after-the-empty-page';
      return Response(
        body: jsonEncode({'items': <Object>[], 'nextPageToken': next}),
        headers: {..._jsonHeaders, 'X-Next-Page-Token': next},
      );
    }

    // Sync clients ask for tombstones by default (`includeDeleted=true`);
    // without them a delete never reaches the user's other devices.
    final includeDeleted = params['includeDeleted'] != 'false';

    final records = repository.list(
      userId: userId,
      updatedSince: updatedSince,
      limit: limit + 1,
      pageToken: pageToken,
      afterId: afterId,
      includeDeleted: includeDeleted,
    );

    String? nextPageToken;
    List<T> result;
    if (records.length > limit) {
      result = records.sublist(0, limit);
      nextPageToken = result.last.id;
    } else {
      result = records;
    }

    final items = result.map((r) => r.toJson()).toList();
    // Armed via `POST /simulate/poison_row`. The record sits at the front of
    // the page with the first real record's version, so it never decides
    // where the client's cursor ends up.
    if (items.isNotEmpty && simulations.takePoisonedList(kind, user: userId)) {
      items.insert(0, {
        for (final key in items.first.keys) key: null,
        'id': '!poisoned-${DateTime.now().microsecondsSinceEpoch}',
        'updated_at': items.first['updated_at'],
      });
    }

    return Response(
      body: jsonEncode({'items': items, 'nextPageToken': ?nextPageToken}),
      headers: {..._jsonHeaders, 'X-Next-Page-Token': ?nextPageToken},
    );
  }

  Future<Response> _create(Request request) async {
    try {
      final json = _stamped(request, await _decode(request));
      // The client normally generates the id itself and uses PUT; POST is
      // here for the rare client that lets the server name the record.
      final id = json['id'] as String? ?? _uuid.v4();
      final at = repository.nextVersion();
      return switch (repository.create(parse(id, userId, json, at))) {
        OperationSuccess<T>(:final record?) => Response(
          statusCode: 201,
          body: jsonEncode(record.toJson()),
          headers: _jsonHeaders,
        ),
        // The id belongs to another user's record.
        _ => _error(404, notFoundMessage),
      };
    } on InvalidRecord catch (e) {
      return _error(400, e.message);
    } on Object {
      return _error(400, 'Invalid request body');
    }
  }

  Response _read(String id) {
    final record = repository.find(id, userId: userId);
    if (record == null || record.deletedAt != null) {
      return _error(404, notFoundMessage);
    }
    return Response(body: jsonEncode(record.toJson()), headers: _jsonHeaders);
  }

  Future<Response> _update(Request request, String id) async {
    final headers = request.headers;
    final idempotencyKey = headers['x-idempotency-key'];
    final forceUpdate = headers['x-force-update']?.toLowerCase() == 'true';
    // A creation (RestTransport sends one with `If-None-Match: *`): stored
    // only when no live record has this id — another device may have created
    // one under it — and answered `409` with that record otherwise.
    final onlyIfNew = headers['if-none-match']?.trim() == '*';

    try {
      final json = _stamped(request, await _decode(request));
      // RestTransport sends the version it edited as `_baseUpdatedAt`
      // (camelCase, inside the body); one that is not a time is a 400.
      final baseUpdatedAt = readBase(json['_baseUpdatedAt']);
      final incoming = parse(id, userId, json, serverNow());

      final result = repository.update(
        id,
        incoming,
        baseUpdatedAt: baseUpdatedAt,
        forceUpdate: forceUpdate,
        onlyIfNew: onlyIfNew,
        idempotencyKey: idempotencyKey,
      );

      return _respond(result);
    } on InvalidRecord catch (e) {
      return _error(400, e.message);
    } on Object {
      return _error(400, 'Invalid request body');
    }
  }

  Response _delete(Request request, String id) {
    final headers = request.headers;
    final idempotencyKey = headers['x-idempotency-key'];
    final forceDelete = headers['x-force-delete']?.toLowerCase() == 'true';

    // A delete carries the version it was based on in the query string —
    // `DELETE /{kind}/{id}?_baseUpdatedAt=…` — because a DELETE has no body.
    // That is what `RestTransport` sends and what docs/backend-transport.md
    // specifies. The header is accepted as well for hand-written clients.
    final DateTime? baseUpdatedAt;
    try {
      baseUpdatedAt = readBase(
        request.uri.queryParameters['_baseUpdatedAt'] ??
            headers['x-base-updated-at'],
      );
    } on InvalidRecord catch (e) {
      return _error(400, e.message);
    }

    final result = repository.delete(
      id,
      userId: userId,
      baseUpdatedAt: baseUpdatedAt,
      forceDelete: forceDelete,
      idempotencyKey: idempotencyKey,
      deviceId: deviceOf(request),
    );

    return switch (result) {
      OperationSuccess<T>() => Response(statusCode: 204),
      OperationConflict<T>(:final current) => _conflict(current),
      OperationNotFound<T>() => _error(404, notFoundMessage),
    };
  }

  /// The answer to a write: the saved record, the current one on a conflict,
  /// or a `404`. Clients re-base their queued edits onto the record they get
  /// back, so a successful write must always return it.
  Response _respond(OperationResult<T> result) {
    return switch (result) {
      OperationSuccess<T>(:final record) => Response(
        body: jsonEncode(record?.toJson()),
        headers: _jsonHeaders,
      ),
      OperationConflict<T>(:final current) => _conflict(current),
      OperationNotFound<T>() => _error(404, notFoundMessage),
    };
  }

  Response _conflict(T current) {
    final record = current.toJson();
    // Armed via `POST /simulate/poison_conflict`: what the client is told
    // about the record it conflicts with is not something it can read.
    final reported = simulations.takePoisonedConflict(current.id, user: userId)
        ? {
            for (final key in record.keys) key: null,
            'id': current.id,
            'updated_at': record['updated_at'],
          }
        : record;
    return Response(
      statusCode: 409,
      body: jsonEncode({'error': 'conflict', 'current': reported}),
      headers: _jsonHeaders,
    );
  }

  Response _error(int statusCode, String message) => Response(
    statusCode: statusCode,
    body: jsonEncode({'error': message}),
    headers: _jsonHeaders,
  );

  Future<Map<String, dynamic>> _decode(Request request) async {
    return jsonDecode(await request.body()) as Map<String, dynamic>;
  }

  /// [json] with the `device_id` the record is stored with: [deviceOf] the
  /// request.
  static Map<String, dynamic> _stamped(
    Request request,
    Map<String, dynamic> json,
  ) => {...json, 'device_id': deviceOf(request, json['device_id'])};
}

/// The id of a `/{kind}/{id}` path segment, percent-decoded — Dart Frog's
/// router hands the segment over as the request's path has it — or `null`
/// when the encoding is malformed.
String? pathId(String segment) {
  try {
    return Uri.decodeComponent(segment);
  } on ArgumentError {
    return null;
  } on FormatException {
    return null;
  }
}
