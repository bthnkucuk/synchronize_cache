import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One way to break the contract — each check of the kit has at least one
/// that makes it FAIL (or SKIP) against [FakeServer].
enum Fault {
  // auth
  anyToken,
  forbiddenFor401,
  // upsert
  createAnswersOk,
  versionsAsStrings,
  staleApplied,
  conflictWithoutRecord,
  forceRefused,
  keysCutAtColon,
  unreadableBaseApplied,
  // fetch
  fetchMissing200,
  idsNotDecoded,
  // delete
  hardDelete,
  deleteKeepsVersion,
  deleteIgnoresBase,
  forceDeleteRefused,
  missingDelete410,
  // paging
  itemsWithoutUpdatedAt,
  tokenNotAString,
  sinceExclusive,
  afterIdIgnoredInclusive,
  afterIdIgnoredExclusive,
  offsetToken,
  limitIgnored,
  unsorted,
  tombstonesHidden,
  includeDeletedIgnored,
  // idempotency
  noIdempotency,
  replayAnswersCurrent,
  // batch
  noBatch,
  batchKindNotServed,
  batchWithoutStatusCode,
  batchAppliesStale,
  batchDropsResults,
  batchLimit50,
  batchErrorNotObject,
  // device
  deviceIgnored,
  deviceWrong,
  // timestamps
  timestampsZoneless,
  timestampsLocal,
  timestampsNumbers,
  microsecondVersions,
  microsecondsComparedAtMs,
  sameVersionTwice,
  secondsPrecision,
  lateCommit,
  // cors
  noCors,
  corsWithoutIdempotencyHeader,
  corsWithoutIfNoneMatch,
  corsWildcardHeaders,
  exposeWithoutDateEtag,
  corsOnlyOnSuccess,
  // retry-after (with the hook)
  retryAfterMissing,
  retryAfterGarbage,
  retryAfterDate,
  // if-match
  ifMatchChecked,
  ifMatchOwnTags,
  ifMatchWithoutRecord,
  // health
  noHealth,
  health500,
  // the live feed
  feedAcceptsAnyToken,
  feedNoWake,
  feedRefusesWith1000,
}

/// A server of the sync contract, in memory, on a loopback port: right in
/// everything (paging by `(updatedSince, afterId)`, versions compared as
/// instants and later for every write of a record, `409` with the record,
/// soft deletes, idempotency keys that replay the answer, `POST /batch`,
/// CORS, `GET /health`, the live feed on `/ws` and `/socket_io/`) — except
/// for the [faults] it is told to have.
///
/// One user: [token]. Any path that is not a reserved one is a kind.
final class FakeServer {
  FakeServer({Set<Fault> faults = const {}}) : faults = {...faults};

  static const token = 'good-token';
  static const user = 'fake-user';

  /// The faults it has; tests may change them between requests.
  final Set<Fault> faults;

  late final HttpServer _server;

  /// Records per kind, by id: their fields, and `updated_at` / `deleted_at`
  /// as [DateTime]s.
  final Map<String, Map<String, Map<String, Object?>>> records = {};

  /// Every request, `METHOD /path?query`, with its headers.
  final List<(String, Map<String, String>)> requests = [];

  final Map<String, (int, Object?)> _answers = {};
  var _throttled = 0;
  var _writes = 0;
  final List<WebSocket> _wsApps = [];
  final List<WebSocket> _ioApps = [];

  Uri get baseUrl => Uri.parse('http://127.0.0.1:${_server.port}');

  bool has(Fault fault) => faults.contains(fault);

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) => unawaited(_handle(request)));
  }

  Future<void> close() async {
    for (final socket in [..._wsApps, ..._ioApps]) {
      await socket.close();
    }
    await _server.close(force: true);
  }

  Map<String, Map<String, Object?>> _kind(String kind) =>
      records.putIfAbsent(kind, () => {});

  // ---------------------------------------------------------------------
  // Time
  // ---------------------------------------------------------------------

  /// The last version given.
  DateTime _last = DateTime.utc(1970);

  /// A version for a write: the clock — milliseconds, or microseconds with
  /// [Fault.microsecondVersions] — and always later than the last version
  /// given, so that writes are stamped in the order they commit and no
  /// record lands behind a client that paged past it. A batch is stamped
  /// once: its records share a version, which is safe, because nothing
  /// pages between them.
  ///
  /// With [Fault.sameVersionTwice] the clock counts whole seconds and
  /// writes within one share it.
  DateTime _stamp() {
    final now = DateTime.now().toUtc();
    if (has(Fault.secondsPrecision)) {
      // Whole seconds, but still later for every write.
      var stamp = DateTime.utc(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
        now.second,
      );
      if (!stamp.isAfter(_last)) stamp = _last.add(const Duration(seconds: 1));
      return _last = stamp;
    }
    if (has(Fault.sameVersionTwice)) {
      return DateTime.utc(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
        now.second,
      );
    }
    final micro = has(Fault.microsecondVersions);
    var stamp = micro
        ? now
        : DateTime.fromMillisecondsSinceEpoch(
            now.millisecondsSinceEpoch,
            isUtc: true,
          );
    if (!stamp.isAfter(_last)) {
      stamp = _last.add(
        micro
            ? const Duration(microseconds: 1)
            : const Duration(milliseconds: 1),
      );
    }
    return _last = stamp;
  }

  Object? _time(DateTime? at) {
    if (at == null) return null;
    if (has(Fault.timestampsNumbers)) return at.millisecondsSinceEpoch;
    if (has(Fault.timestampsLocal)) {
      final local = at.add(const Duration(hours: 3)).toIso8601String();
      return local.substring(0, local.length - 1);
    }
    final text = at.toIso8601String();
    if (has(Fault.secondsPrecision)) {
      return text.replaceFirst(RegExp(r'\.\d+Z$'), 'Z');
    }
    if (has(Fault.timestampsZoneless)) {
      return text.substring(0, text.length - 1);
    }
    if (has(Fault.versionsAsStrings)) {
      return '${text.substring(0, text.length - 1)}+00:00';
    }
    return text;
  }

  /// Whether the base a client sent is the version [record] has.
  bool _isVersion(Map<String, Object?> record, String base) {
    final at = record['updated_at']! as DateTime;
    if (has(Fault.versionsAsStrings)) return _time(at) == base;
    final parsed = DateTime.tryParse(base);
    if (parsed == null) return false;
    if (has(Fault.microsecondsComparedAtMs)) {
      return parsed.millisecondsSinceEpoch == at.millisecondsSinceEpoch;
    }
    return parsed.isAtSameMomentAs(at);
  }

  Map<String, Object?> _wire(
    Map<String, Object?> record, {
    bool inPage = false,
  }) {
    final out = <String, Object?>{
      for (final MapEntry(:key, :value) in record.entries)
        if (key != 'updated_at' && key != 'deleted_at') key: value,
    };
    if (has(Fault.deviceIgnored)) out.remove('device_id');
    if (!inPage || !has(Fault.itemsWithoutUpdatedAt)) {
      out['updated_at'] = _time(record['updated_at'] as DateTime?);
    }
    out['deleted_at'] = _time(record['deleted_at'] as DateTime?);
    return out;
  }

  // ---------------------------------------------------------------------
  // HTTP
  // ---------------------------------------------------------------------

  Future<void> _handle(HttpRequest request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    requests.add(('${request.method} ${request.uri}', headers));
    final segments = request.uri.pathSegments;
    final first = segments.isEmpty ? '' : segments.first;

    if (first == 'ws' && WebSocketTransformer.isUpgradeRequest(request)) {
      return _ws(request);
    }
    if (first == 'socket_io' &&
        WebSocketTransformer.isUpgradeRequest(request)) {
      return _socketIo(request);
    }
    final response = request.response;
    final body = await utf8.decoder.bind(request).join();
    if (request.method == 'OPTIONS') {
      _cors(response, preflight: true);
      response.statusCode = 204;
      return response.close();
    }
    final (status, answer, extra) = _route(request, segments, body);
    if (status < 300 || !has(Fault.corsOnlyOnSuccess)) _cors(response);
    response.statusCode = status;
    response.headers.set('date', HttpDate.format(DateTime.now()));
    extra.forEach(response.headers.set);
    if (answer != null) {
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(answer));
    }
    await response.close();
  }

  void _cors(HttpResponse response, {bool preflight = false}) {
    if (has(Fault.noCors)) return;
    response.headers.set('access-control-allow-origin', '*');
    if (preflight) {
      response.headers
        ..set('access-control-allow-methods', 'GET, POST, PUT, DELETE, OPTIONS')
        ..set(
          'access-control-allow-headers',
          has(Fault.corsWildcardHeaders)
              ? '*'
              : [
                  'Content-Type',
                  'Accept',
                  'Authorization',
                  if (!has(Fault.corsWithoutIdempotencyHeader))
                    'X-Idempotency-Key',
                  'X-Force-Update',
                  'X-Force-Delete',
                  'If-Match',
                  if (!has(Fault.corsWithoutIfNoneMatch)) 'If-None-Match',
                  'X-Device-Id',
                ].join(', '),
        );
    } else {
      response.headers.set(
        'access-control-expose-headers',
        has(Fault.exposeWithoutDateEtag)
            ? 'Retry-After'
            : 'Retry-After, Date, ETag',
      );
    }
  }

  (int, Object?, Map<String, String>) _route(
    HttpRequest request,
    List<String> segments,
    String body,
  ) {
    const none = <String, String>{};
    final first = segments.isEmpty ? '' : segments.first;
    if (first == 'health') {
      if (has(Fault.noHealth)) return (404, {'error': 'not found'}, none);
      if (has(Fault.health500)) return (500, {'error': 'down'}, none);
      return (200, {'status': 'ok'}, none);
    }
    final auth = request.headers.value('authorization');
    if (!has(Fault.anyToken) && auth != 'Bearer $token') {
      return (
        has(Fault.forbiddenFor401) ? 403 : 401,
        {'error': 'Sign in first'},
        none,
      );
    }
    if (first == 'hook' && segments.length == 2 && segments[1] == 'throttle') {
      _throttled = 1;
      return (200, {'armed': true}, none);
    }
    final write = const {'PUT', 'DELETE', 'POST'}.contains(request.method);
    if (write && _throttled > 0) {
      _throttled--;
      final extra = <String, String>{};
      if (has(Fault.retryAfterDate)) {
        extra['retry-after'] = HttpDate.format(
          DateTime.now().add(const Duration(seconds: 1)),
        );
      } else if (has(Fault.retryAfterGarbage)) {
        extra['retry-after'] = 'soon';
      } else if (!has(Fault.retryAfterMissing)) {
        extra['retry-after'] = '1';
      }
      return (429, {'error': 'slow down'}, extra);
    }
    if (first == 'batch') {
      if (has(Fault.noBatch)) return (404, {'error': 'not found'}, none);
      return _batch(request, body);
    }
    if (segments.length == 1 && request.method == 'GET') {
      return (200, _list(first, request.uri.queryParameters), none);
    }
    if (segments.length == 2) {
      final raw = request.uri.path.split('/').last;
      final id = has(Fault.idsNotDecoded) ? raw : segments[1];
      final key = request.headers.value('x-idempotency-key');
      final device = request.headers.value('x-device-id');
      switch (request.method) {
        case 'GET':
          return _read(first, id);
        case 'PUT':
          final Object? json;
          try {
            json = jsonDecode(body);
          } on FormatException {
            return (400, {'error': 'not JSON'}, none);
          }
          if (json is! Map<String, Object?>) {
            return (400, {'error': 'not an object'}, none);
          }
          final object = json;
          final base = _readBase(object['_baseUpdatedAt']);
          if (base == _unreadable) {
            return (400, {'error': '_baseUpdatedAt is not a time'}, none);
          }
          final (status, answer) = _keyed(
            key,
            () => _upsert(
              first,
              id,
              object,
              base: base,
              force: request.headers.value('x-force-update') == 'true',
              ifMatch: request.headers.value('if-match'),
              device: device,
            ),
            current: () => _kind(first)[id],
          );
          return (status, answer, none);
        case 'DELETE':
          final base = _readBase(request.uri.queryParameters['_baseUpdatedAt']);
          if (base == _unreadable) {
            return (400, {'error': '_baseUpdatedAt is not a time'}, none);
          }
          final (status, answer) = _keyed(
            key,
            () => _delete(
              first,
              id,
              base: base,
              force: request.headers.value('x-force-delete') == 'true',
              device: device,
            ),
            current: () => _kind(first)[id],
          );
          return (status, answer, none);
      }
    }
    return (405, {'error': 'method not allowed'}, none);
  }

  /// What a request's base is: null when it has none, [_unreadable] when it
  /// is not a time — unless [Fault.unreadableBaseApplied], which takes such a
  /// base for none.
  String? _readBase(Object? raw) {
    if (raw == null) return null;
    if (raw is String && DateTime.tryParse(raw) != null) return raw;
    return has(Fault.unreadableBaseApplied) ? null : _unreadable;
  }

  static const _unreadable = '\u0000unreadable';

  /// [apply] once per idempotency key: an applied write's answer is stored
  /// and given again.
  (int, Object?) _keyed(
    String? key,
    (int, Object?) Function() apply, {
    required Map<String, Object?>? Function() current,
  }) {
    if (key == null || has(Fault.noIdempotency)) return apply();
    final stored =
        _answers[key] ??
        (has(Fault.keysCutAtColon) ? _answers[key.split(':').first] : null);
    if (stored != null) {
      if (has(Fault.replayAnswersCurrent) && stored.$1 == 200) {
        final now = current();
        return (200, now == null ? null : _wire(now));
      }
      return stored;
    }
    final answer = apply();
    if (answer.$1 < 300 || has(Fault.keysCutAtColon)) _answers[key] = answer;
    return answer;
  }

  (int, Object?) _conflict(Map<String, Object?> record) {
    if (has(Fault.conflictWithoutRecord)) return (409, {'error': 'conflict'});
    return (409, {'error': 'conflict', 'current': _wire(record)});
  }

  (int, Object?) _upsert(
    String kind,
    String id,
    Map<String, Object?> body, {
    String? base,
    bool force = false,
    String? ifMatch,
    String? device,
    DateTime? at,
  }) {
    final existing = _kind(kind)[id];
    if (force && has(Fault.forceRefused) && existing != null) {
      return _conflict(existing);
    }
    if (existing != null && !force) {
      if (ifMatch != null && has(Fault.ifMatchOwnTags)) {
        return (
          412,
          {'error': 'precondition failed', 'current': _wire(existing)},
        );
      }
      if (ifMatch != null &&
          (has(Fault.ifMatchChecked) || has(Fault.ifMatchWithoutRecord))) {
        final tag = ifMatch.replaceAll('"', '');
        if (!_isVersion(existing, tag)) {
          return has(Fault.ifMatchWithoutRecord)
              ? (412, {'error': 'precondition failed'})
              : (
                  412,
                  {'error': 'precondition failed', 'current': _wire(existing)},
                );
        }
      }
      if (base != null &&
          !has(Fault.staleApplied) &&
          !_isVersion(existing, base)) {
        return _conflict(existing);
      }
    }
    if (has(Fault.createAnswersOk) && existing == null) {
      _store(kind, id, body, existing: null, device: device, at: at);
      return (200, {'ok': true});
    }
    final stored = _store(
      kind,
      id,
      body,
      existing: existing,
      device: device,
      at: at,
    );
    return (existing == null ? 201 : 200, _wire(stored));
  }

  Map<String, Object?> _store(
    String kind,
    String id,
    Map<String, Object?> body, {
    required Map<String, Object?>? existing,
    String? device,
    DateTime? at,
  }) {
    final record = <String, Object?>{
      for (final MapEntry(:key, :value) in body.entries)
        if (key != '_baseUpdatedAt' &&
            key != 'updated_at' &&
            key != 'deleted_at')
          key: value,
      'id': id,
      'device_id': has(Fault.deviceWrong) ? 'server' : device,
      'updated_at': at ?? _stamp(),
      'deleted_at': null,
    };
    final delayed =
        has(Fault.lateCommit) && existing == null && (_writes++).isOdd;
    if (delayed) {
      // Stamped now, committed a while later: the rows written meanwhile
      // carry later versions and are paged first.
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 300), () {
          _kind(kind)[id] = record;
          _tell(kind, id, device);
        }),
      );
      return record;
    }
    _kind(kind)[id] = record;
    _tell(kind, id, device);
    return record;
  }

  (int, Object?) _delete(
    String kind,
    String id, {
    String? base,
    bool force = false,
    String? device,
    DateTime? at,
  }) {
    final existing = _kind(kind)[id];
    if (existing == null) {
      return has(Fault.missingDelete410)
          ? (410, {'error': 'gone'})
          : (404, {'error': 'not found'});
    }
    if (force && has(Fault.forceDeleteRefused)) return _conflict(existing);
    if (!force &&
        base != null &&
        !has(Fault.deleteIgnoresBase) &&
        !_isVersion(existing, base)) {
      return _conflict(existing);
    }
    if (has(Fault.hardDelete)) {
      _kind(kind).remove(id);
    } else if (existing['deleted_at'] == null) {
      final stamp = at ?? _stamp();
      existing['deleted_at'] = stamp;
      if (!has(Fault.deleteKeepsVersion)) existing['updated_at'] = stamp;
      existing['device_id'] = has(Fault.deviceWrong) ? 'server' : device;
    }
    _tell(kind, id, device);
    return (204, null);
  }

  (int, Object?, Map<String, String>) _read(String kind, String id) {
    final record = _kind(kind)[id];
    if (record == null) {
      return has(Fault.fetchMissing200)
          ? (200, <String, Object?>{}, const {})
          : (404, {'error': 'not found'}, const {});
    }
    return (200, _wire(record), const {});
  }

  Map<String, Object?> _list(String kind, Map<String, String> query) {
    final since =
        DateTime.tryParse(query['updatedSince'] ?? '') ?? DateTime.utc(1970);
    final afterId = query['afterId'];
    final limit = int.tryParse(query['limit'] ?? '') ?? 500;
    final includeDeleted =
        query['includeDeleted'] != 'false' || has(Fault.includeDeletedIgnored);
    bool after(Map<String, Object?> record) {
      final at = record['updated_at']! as DateTime;
      final id = record['id']! as String;
      if (afterId == null) {
        return has(Fault.sinceExclusive)
            ? at.isAfter(since)
            : !at.isBefore(since);
      }
      if (has(Fault.afterIdIgnoredInclusive)) return !at.isBefore(since);
      if (has(Fault.afterIdIgnoredExclusive)) return at.isAfter(since);
      return at.isAfter(since) ||
          (at.isAtSameMomentAs(since) && id.compareTo(afterId) > 0);
    }

    var rows =
        [
          for (final record in _kind(kind).values)
            if ((includeDeleted && !has(Fault.tombstonesHidden)) ||
                record['deleted_at'] == null)
              if (after(record)) record,
        ]..sort((a, b) {
          final byTime = (a['updated_at']! as DateTime).compareTo(
            b['updated_at']! as DateTime,
          );
          if (has(Fault.unsorted)) {
            return (b['id']! as String).compareTo(a['id']! as String);
          }
          return byTime != 0
              ? byTime
              : (a['id']! as String).compareTo(b['id']! as String);
        });
    var offset = 0;
    if (has(Fault.offsetToken)) {
      offset = int.tryParse(query['pageToken'] ?? '') ?? 0;
      rows = rows.skip(offset).toList();
    }
    final take = has(Fault.limitIgnored) ? limit + 2 : limit;
    final page = rows.take(take).toList();
    final more = rows.length > take;
    Object? next;
    if (more) {
      next = has(Fault.offsetToken)
          ? '${offset + page.length}'
          : page.last['id'];
      if (has(Fault.tokenNotAString)) next = page.length;
    }
    return {
      'items': [for (final record in page) _wire(record, inPage: true)],
      'nextPageToken': next,
    };
  }

  (int, Object?, Map<String, String>) _batch(HttpRequest request, String body) {
    final Object? json;
    try {
      json = jsonDecode(body);
    } on FormatException {
      return (400, {'error': 'not JSON'}, const {});
    }
    final ops = json is Map ? json['ops'] : null;
    if (ops is! List) return (400, {'error': 'no ops'}, const {});
    if (has(Fault.batchLimit50) && ops.length > 50) {
      return (413, {'error': 'at most 50 operations'}, const {});
    }
    final device = request.headers.value('x-device-id');
    final at = _stamp();
    final results = <Map<String, Object?>>[];
    for (final op in ops.cast<Map<String, Object?>>()) {
      final opId = op['opId']! as String;
      final kind = op['kind']! as String;
      final id = op['id']! as String;
      if (has(Fault.batchKindNotServed)) {
        results.add({
          'opId': opId,
          'statusCode': 404,
          'error': {'error': 'no such kind'},
        });
        continue;
      }
      final base = _readBase(op['baseUpdatedAt']);
      if (base == _unreadable) {
        results.add({
          'opId': opId,
          'statusCode': 400,
          'error': {'error': 'baseUpdatedAt is not a time'},
        });
        continue;
      }
      final (status, answer) = _keyed(
        opId,
        () => op['type'] == 'delete'
            ? _delete(kind, id, base: base, device: device, at: at)
            : _upsert(
                kind,
                id,
                (op['payload'] as Map<String, Object?>?) ?? const {},
                base: has(Fault.batchAppliesStale) ? null : base,
                device: device,
                at: at,
              ),
        current: () => _kind(kind)[id],
      );
      final result = <String, Object?>{'opId': opId};
      if (!has(Fault.batchWithoutStatusCode)) result['statusCode'] = status;
      if (status < 300) {
        result['data'] = answer;
      } else {
        result['error'] = has(Fault.batchErrorNotObject) ? 'conflict' : answer;
      }
      results.add(result);
    }
    if (has(Fault.batchDropsResults) && results.length > 1) {
      results.removeLast();
    }
    return (200, {'results': results}, const {});
  }

  // ---------------------------------------------------------------------
  // The live feed
  // ---------------------------------------------------------------------

  void _tell(String kind, String id, String? device) {
    if (has(Fault.feedNoWake)) return;
    final change = {'kind': kind, 'id': id, 'device': ?device};
    for (final socket in _wsApps) {
      socket.add(jsonEncode({'type': 'changed', ...change}));
    }
    for (final socket in _ioApps) {
      socket.add('42${jsonEncode(['sync:wake', change])}');
    }
  }

  Future<void> _ws(HttpRequest request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    final good = request.uri.queryParameters['token'] == token;
    if (!good && !has(Fault.feedAcceptsAnyToken)) {
      await socket.close(
        has(Fault.feedRefusesWith1000) ? 1000 : 4401,
        'Sign in first',
      );
      return;
    }
    _wsApps.add(socket);
    socket.add(jsonEncode({'type': 'hello', 'clients': _wsApps.length}));
    socket.listen((_) {}, onDone: () => _wsApps.remove(socket));
  }

  Future<void> _socketIo(HttpRequest request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    socket.add(
      '0${jsonEncode({'sid': 'engine-${_ioApps.length}', 'upgrades': <String>[], 'pingInterval': 25000, 'pingTimeout': 20000, 'maxPayload': 1000000})}',
    );
    socket.listen((message) {
      if (message is! String || !message.startsWith('40')) return;
      final payload = message.length > 2
          ? jsonDecode(message.substring(2))
          : null;
      final given = payload is Map ? payload['token'] : null;
      if (given != token && !has(Fault.feedAcceptsAnyToken)) {
        socket.add('44${jsonEncode({'message': 'Sign in first'})}');
        return;
      }
      socket.add('40${jsonEncode({'sid': 'socket-${_ioApps.length}'})}');
      _ioApps.add(socket);
    }, onDone: () => _ioApps.remove(socket));
  }
}
