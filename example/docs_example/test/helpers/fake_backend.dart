import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The example backend (`example/todo_advanced/backend`) in memory, as far
/// as the tests need it: sign-in, sign-out, `401` without a valid token, the
/// attachments, and the sync API of `todos` and `notes` — pull with
/// `updatedSince` / `limit` / `pageToken`, upsert and delete with the
/// `_baseUpdatedAt` version check (`409` with the `current` record), the
/// force headers, tombstones. Every record belongs to the user whose token
/// wrote it, and nobody else sees it.
///
/// [client] answers every request and records it in [requests].
final class FakeBackend {
  new() {
    client = MockClient(_answer);
  }

  late final http.Client client;

  /// Every request, in order.
  final List<http.Request> requests = [];

  /// Token → user.
  final Map<String, String> tokens = {};

  /// Stored records by `kind/id`, as the server returned them.
  final Map<String, Map<String, Object?>> records = {};

  /// While false, every request fails the way a missing network does.
  bool reachable = true;

  /// While set, every request waits for it before it is answered: a sync
  /// that stays under way as long as a test needs.
  Future<void>? hold;

  /// The server's clock: every write is stamped a second after the last.
  DateTime _clock = DateTime.utc(2026, 9, 28, 12);

  var _issued = 0;

  /// The users the tokens of these requests belonged to, in order — `null`
  /// for a request that carried none the server knew.
  List<String?> callersOf(String pathPrefix) => [
    for (final request in requests)
      if (request.url.path.startsWith(pathPrefix)) tokens[_token(request)],
  ];

  /// Writes [record] of [kind] as another device of [userId] would: the
  /// server stamps a new version on it. Returns what it stored.
  Map<String, Object?> write(
    String kind,
    Map<String, Object?> record, {
    required String userId,
  }) {
    final stored = {
      ...record,
      'user_id': userId,
      'updated_at': _tick().toIso8601String(),
    };
    records['$kind/${record['id']}'] = stored;
    return stored;
  }

  Future<http.Response> _answer(http.Request request) async {
    final hold = this.hold;
    if (hold != null) await hold;
    if (!reachable) {
      throw http.ClientException('No route to the fake backend', request.url);
    }
    requests.add(request);
    final path = request.url.path;
    final segments = request.url.pathSegments;

    if (path == '/auth/login') {
      final user = (jsonDecode(request.body) as Map<String, dynamic>)['user'];
      final token = 'token-${++_issued}';
      tokens[token] = user as String;
      return _json({'userId': user, 'token': token});
    }
    if (path == '/health') return _json({'status': 'ok'});

    final caller = tokens[_token(request)];
    if (caller == null) return _json({'error': 'sign in first'}, 401);

    if (path == '/auth/logout') {
      tokens.remove(_token(request));
      return http.Response('', 204);
    }
    if (path == '/auth/me') return _json({'userId': caller});
    if (segments.first == 'attachments' && segments.length == 2) {
      return http.Response(
        'The transcript of ${segments[1]} mentions kestanelik.',
        200,
        headers: {'content-type': 'text/plain; charset=utf-8'},
      );
    }
    if (!const {'todos', 'notes'}.contains(segments.first)) {
      return _json({'error': 'not found'}, 404);
    }
    final kind = segments.first;
    return switch ((segments.length, request.method)) {
      (1, 'GET') => _list(kind, caller, request.url.queryParameters),
      (2, 'GET') => _read(kind, segments[1], caller),
      (2, 'PUT') => _upsert(kind, segments[1], caller, request),
      (2, 'DELETE') => _delete(kind, segments[1], caller, request),
      _ => _json({'error': 'not found'}, 404),
    };
  }

  http.Response _list(String kind, String caller, Map<String, String> query) {
    final since = DateTime.tryParse(query['updatedSince'] ?? '');
    final limit = int.tryParse(query['limit'] ?? '') ?? 500;
    final includeDeleted = query['includeDeleted'] != 'false';
    var sorted =
        [
          for (final MapEntry(:key, :value) in records.entries)
            if (key.startsWith('$kind/') &&
                value['user_id'] == caller &&
                (includeDeleted || value['deleted_at'] == null) &&
                (since == null || _versionOf(value).isAfter(since)))
              value,
        ]..sort((a, b) {
          final byVersion = _versionOf(a).compareTo(_versionOf(b));
          return byVersion != 0
              ? byVersion
              : (a['id']! as String).compareTo(b['id']! as String);
        });
    final pageToken = query['pageToken'];
    if (pageToken != null) {
      final at = sorted.indexWhere((record) => record['id'] == pageToken);
      if (at != -1) sorted = sorted.sublist(at + 1);
    }
    final page = sorted.take(limit).toList();
    return _json({
      'items': page,
      if (sorted.length > limit) 'nextPageToken': page.last['id'],
    });
  }

  http.Response _read(String kind, String id, String caller) {
    final record = _find(kind, id, caller);
    if (record == null || record['deleted_at'] != null) {
      return _json({'error': 'not found'}, 404);
    }
    return _json(record);
  }

  http.Response _upsert(
    String kind,
    String id,
    String caller,
    http.Request request,
  ) {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    final base = DateTime.tryParse('${body.remove('_baseUpdatedAt')}');
    final current = records['$kind/$id'];
    if (current != null && current['user_id'] != caller) {
      return _json({'error': 'not found'}, 404);
    }
    final force = request.headers['X-Force-Update'] == 'true';
    if (current != null &&
        !force &&
        base != null &&
        !_versionOf(current).isAtSameMomentAs(base)) {
      return _json({'error': 'conflict', 'current': current}, 409);
    }
    final stored = {
      ...body,
      'id': id,
      'user_id': caller,
      'updated_at': _tick().toIso8601String(),
    };
    records['$kind/$id'] = stored;
    return _json(stored);
  }

  http.Response _delete(
    String kind,
    String id,
    String caller,
    http.Request request,
  ) {
    final current = _find(kind, id, caller);
    if (current == null) return _json({'error': 'not found'}, 404);
    final base = DateTime.tryParse(
      request.url.queryParameters['_baseUpdatedAt'] ?? '',
    );
    final force = request.headers['X-Force-Delete'] == 'true';
    if (!force && base != null && !_versionOf(current).isAtSameMomentAs(base)) {
      return _json({'error': 'conflict', 'current': current}, 409);
    }
    final now = _tick().toIso8601String();
    records['$kind/$id'] = {...current, 'updated_at': now, 'deleted_at': now};
    return http.Response('', 204);
  }

  Map<String, Object?>? _find(String kind, String id, String caller) {
    final record = records['$kind/$id'];
    return record?['user_id'] == caller ? record : null;
  }

  DateTime _tick() => _clock = _clock.add(const Duration(seconds: 1));

  static DateTime _versionOf(Map<String, Object?> record) =>
      DateTime.parse(record['updated_at']! as String);

  static String? _token(http.BaseRequest request) {
    final header = request.headers['Authorization'] ?? '';
    return header.startsWith('Bearer ') ? header.substring(7) : null;
  }

  static http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );
}
