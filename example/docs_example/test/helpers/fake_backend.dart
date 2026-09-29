import 'dart:async';
import 'dart:convert';

import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The example backend (`example/todo_advanced/backend`) in memory, as far
/// as the tests need it: sign-in, sign-out, `401` without a valid token, the
/// attachments, and the sync API of `todos`, `notes` and the cases' kinds
/// (`CaseKinds.all`) — pull with
/// `updatedSince` / `limit` / `pageToken`, upsert and delete with the
/// `_baseUpdatedAt` version check (`409` with the `current` record), the
/// force headers, tombstones. Every record belongs to the user whose token
/// wrote it, and nobody else sees it.
///
/// `POST /reset` forgets what the caller wrote, and an attachment is as
/// private as its note. And the lab's `/simulate/*` hooks, per user: `state`, `fail_writes`
/// (every write, or one record's), `delay` (armed and used up, but the fake
/// answers at once), `fail_attachments`, `fail_lists`, and the other
/// device's `prioritize`, `edit_note`, `attach`, `edit` (any kind) and
/// `seed` (many records at once).
///
/// Every record says which device wrote it (`device_id`): the request's
/// `X-Device-Id`, else the body's `device_id`; a tombstone the device that
/// deleted it; a hook's change the device it names, else `SERVER`.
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

  /// While true, an armed `/simulate/delay` makes the request that uses it
  /// up wait that long — the lab's slow server, for real — rather than
  /// answer at once.
  bool delaysForReal = false;

  /// What each user has armed with `/simulate/*`: hook → what is left of
  /// it, in the shape of the body that armed it.
  final Map<String, Map<String, Map<String, Object?>>> armed = {};

  /// The texts `/simulate/attach` stored, by note id.
  final Map<String, String> attachments = {};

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
    // A hook acts for the user of the token, or else the user it names.
    if (segments.first == 'simulate' && segments.length == 2) {
      final named = request.method == 'POST'
          ? (jsonDecode(request.body) as Map<String, dynamic>)['user']
          : request.url.queryParameters['user'];
      final acting = caller ?? named as String?;
      if (acting == null) return _json({'error': 'sign in first'}, 401);
      return _simulate(segments[1], acting, request);
    }
    if (caller == null) return _json({'error': 'sign in first'}, 401);

    if (path == '/auth/logout') {
      tokens.remove(_token(request));
      return http.Response('', 204);
    }
    if (path == '/auth/me') return _json({'userId': caller});
    if (path == '/reset' && request.method == 'POST') {
      // What the caller wrote, armed and attached goes; nobody else's.
      records.removeWhere((_, record) => record['user_id'] == caller);
      armed.remove(caller);
      return _json({'message': 'reset'});
    }
    if (segments.first == 'attachments' && segments.length == 2) {
      // As private as its note: another user's is not found.
      final note = records['notes/${segments[1]}'];
      if (note != null && note['user_id'] != caller) {
        return _json({'error': 'not found'}, 404);
      }
      if (_useUp(caller, 'fail_attachments') case final status?) {
        return _json({'error': 'simulated'}, status);
      }
      _useUp(caller, 'delay', target: 'attachments');
      return http.Response(
        attachments[segments[1]] ??
            'The transcript of ${segments[1]} mentions kestanelik.',
        200,
        headers: {'content-type': 'text/plain; charset=utf-8'},
      );
    }
    if (!_kinds.contains(segments.first)) {
      return _json({'error': 'not found'}, 404);
    }
    final kind = segments.first;
    final delay = _take(caller, 'delay', target: 'api')?['milliseconds'];
    if (delaysForReal && delay is int && delay > 0) {
      await Future<void>.delayed(Duration(milliseconds: delay));
    }
    if (segments.length == 2 &&
        (request.method == 'PUT' || request.method == 'DELETE')) {
      if (_useUp(caller, 'fail_writes', id: segments[1]) case final status?) {
        return _json({'error': 'simulated failure'}, status);
      }
    }
    if (segments.length == 1 && request.method == 'GET') {
      if (_useUp(caller, 'fail_lists', lists: true, kind: kind)
          case final status?) {
        return _json({'error': 'simulated $status'}, status);
      }
    }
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
      ...body..remove('deleted_at_local'),
      'id': id,
      'user_id': caller,
      'device_id': _deviceOf(request, body['device_id']),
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
    records['$kind/$id'] = {
      ...current,
      'updated_at': now,
      'deleted_at': now,
      'device_id': _deviceOf(request, current['device_id']),
    };
    return http.Response('', 204);
  }

  http.Response _simulate(String hook, String caller, http.Request request) {
    if (hook == 'state' && request.method == 'GET') {
      return _json({'user': caller, 'armed': armed[caller] ?? const {}});
    }
    if (request.method != 'POST') return _json({'error': 'not found'}, 404);
    final body = (jsonDecode(request.body) as Map<String, dynamic>)
        .cast<String, Object?>();
    final slots = armed.putIfAbsent(caller, () => {});
    switch (hook) {
      case 'fail_lists':
        if (body['requests'] == 0) {
          slots.remove(hook);
        } else {
          slots[hook] = {
            'status': body['status'] ?? 503,
            'requests': body['requests'] ?? 1,
            'after': body['after'] ?? 0,
            if (body['kind'] != null) 'kind': body['kind'],
          };
        }
        return _json({'message': 'armed'});
      case 'fail_writes' || 'fail_attachments':
        if (body['requests'] == 0) {
          slots.remove(hook);
        } else {
          slots[hook] = {
            'status': body['status'],
            'requests': body['requests'] ?? 1,
            if (body['id'] != null) 'id': body['id'],
          };
        }
        return _json({'message': 'armed'});
      case 'delay':
        if (body['requests'] == 0) {
          slots.remove(hook);
        } else {
          slots[hook] = {
            'milliseconds': body['milliseconds'],
            'requests': body['requests'] ?? 1,
            'target': body['target'] ?? 'api',
          };
        }
        return _json({'message': 'armed'});
      case 'prioritize':
        return _change('todos', body, caller, request, {
          'priority': body['priority'],
        });
      case 'edit_note':
        return _change('notes', body, caller, request, {
          if (body['title'] != null) 'title': body['title'],
          if (body['body'] != null) 'body': body['body'],
        });
      case 'attach':
        attachments['${body['id']}'] = '${body['text']}';
        return _change('notes', body, caller, request, {
          'attachment_url': 'http://backend.test/attachments/${body['id']}',
        });
      case 'edit':
        final kind = '${body['kind']}';
        if (!_kinds.contains(kind)) return _json({'error': 'not found'}, 404);
        return _change(
          kind,
          body,
          caller,
          request,
          (body['fields']! as Map).cast<String, Object?>(),
        );
      case 'seed':
        final kind = '${body['kind']}';
        if (!_kinds.contains(kind)) return _json({'error': 'not found'}, 404);
        final count = body['count']! as int;
        final template = (body['fields'] as Map?)?.cast<String, Object?>();
        final prefix = body['prefix'] as String? ?? 'seed';
        for (var i = 1; i <= count; i++) {
          final id = '$prefix-$i';
          records['$kind/$id'] = {
            ...?template,
            'id': id,
            'name': '${template?['name'] ?? prefix} $i',
            'user_id': caller,
            'device_id': _deviceOf(request, body['device']) ?? 'SERVER',
            'updated_at': _tick().toIso8601String(),
            'deleted_at': null,
          };
        }
        return _json({'kind': kind, 'count': count});
    }
    return _json({'error': 'not found'}, 404);
  }

  /// Another device of [caller] changes [fields] of the record [body]
  /// names.
  http.Response _change(
    String kind,
    Map<String, Object?> body,
    String caller,
    http.Request request,
    Map<String, Object?> fields,
  ) {
    final current = _find(kind, '${body['id']}', caller);
    if (current == null || current['deleted_at'] != null) {
      return _json({'error': 'not found'}, 404);
    }
    final stored = {
      ...current,
      ...fields,
      'device_id': _deviceOf(request, body['device']) ?? 'SERVER',
      'updated_at': _tick().toIso8601String(),
    };
    records['$kind/${body['id']}'] = stored;
    return _json(stored);
  }

  /// Uses up one request of [caller]'s [hook], when it is armed — for
  /// [id], if the hook names a record; of [target], if it names one — and
  /// returns its status. With [lists], the hook's `after` lists go through
  /// first (`fail_lists`) — of [kind] only, when the hook names one, as
  /// the backend counts them.
  int? _useUp(
    String caller,
    String hook, {
    String? id,
    String? target,
    bool lists = false,
    String? kind,
  }) {
    if (lists) {
      final slot = armed[caller]?[hook];
      final only = slot?['kind'];
      if (only != null && only != kind) return null;
      final after = slot?['after'] as int? ?? 0;
      if (slot != null && after > 0) {
        slot['after'] = after - 1;
        return null;
      }
    }
    final slot = _take(caller, hook, id: id, target: target);
    return slot == null ? null : slot['status'] as int? ?? 0;
  }

  /// The kinds the fake serves.
  static const _kinds = {'todos', 'notes', ...CaseKinds.all};

  /// The device [request] comes from: its `X-Device-Id`, else [named].
  static String? _deviceOf(http.BaseRequest request, Object? named) =>
      request.headers['X-Device-Id'] ?? (named is String ? named : null);

  /// Uses up one request of [caller]'s [hook], as [_useUp] does, and
  /// returns the slot it came from.
  Map<String, Object?>? _take(
    String caller,
    String hook, {
    String? id,
    String? target,
  }) {
    final slots = armed[caller];
    final slot = slots?[hook];
    if (slots == null || slot == null) return null;
    if (slot['id'] != null && slot['id'] != id) return null;
    if (target != null && slot['target'] != target) return null;
    final left = (slot['requests']! as int) - 1;
    if (left <= 0) {
      slots.remove(hook);
    } else {
      slot['requests'] = left;
    }
    return slot;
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
