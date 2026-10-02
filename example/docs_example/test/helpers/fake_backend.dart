import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:docs_example/database/database.dart' show Reading;
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The example backend (`example/backend`) in memory, as far
/// as the tests need it: sign-in, sign-out, `401` without a valid token, the
/// attachments, and the sync API of `todos`, `notes`, the cases' kinds
/// (`CaseKinds.all`) and the feature tables' (`FeatureKinds.all`: a
/// checklist's delete tombstones its items) — pull with
/// `updatedSince` / `limit` / `pageToken`, upsert and delete with the
/// `_baseUpdatedAt` version check (`409` with the `current` record), a
/// creation's `If-None-Match: *` (`409` over a live record), the force
/// headers, tombstones. Every record belongs to the user whose token
/// wrote it, and nobody else sees it.
///
/// `POST /reset` forgets what the caller wrote, and an attachment is as
/// private as its note. And the lab's `/simulate/*` hooks, per user: `state`, `fail_writes`
/// (every write, or one record's), `delay` (armed and used up, but the fake
/// answers at once), `fail_attachments`, `fail_lists`, and the other
/// device's `prioritize`, `edit_note`, `attach`, `edit` (any kind) and
/// `seed` (many records at once); `throttle` (`429` with `Retry-After`),
/// `purge_tombstones` (the caller's deletes forgotten), `refuse_feed` (the
/// feed's next handshakes: [takeFeedRefusal]).
/// `POST /batch` answers its operations one by one, as the backend does.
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

  /// Stored records by `kind/id`, as the server returned them. Every record
  /// stored is announced to [onChanged].
  late final Map<String, Map<String, Object?>> records = _AnnouncedRecords(
    _announce,
  );

  /// Told of every record stored — a write, a delete's tombstone, a hook's
  /// change — as the backend's change hub is told of every write: its kind,
  /// its id, its user, its version and the device that wrote it. A test's
  /// socket.io feed listens (`SocketIoTestServer`); `null`, nobody does.
  void Function({
    required String kind,
    required String id,
    required String userId,
    required DateTime at,
    String? device,
  })?
  onChanged;

  void _announce(String key, Map<String, Object?> record) {
    final onChanged = this.onChanged;
    final slash = key.indexOf('/');
    final user = record['user_id'];
    final at = DateTime.tryParse('${record['updated_at']}');
    if (onChanged == null || slash < 0 || user is! String || at == null) {
      return;
    }
    final device = record['device_id'];
    onChanged(
      kind: key.substring(0, slash),
      id: key.substring(slash + 1),
      userId: user,
      at: at,
      device: device is String ? device : null,
    );
  }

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
      _appliedKeys.removeWhere((key) => key.startsWith('$caller\u0000'));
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
    if (path == '/batch' && request.method == 'POST') {
      return _batch(caller, request);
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
      if (_throttle(caller, {kind}) case final wait?) return _tooMany(wait);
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

  /// The `X-Idempotency-Key`s of the writes applied, per user (`user` NUL
  /// `key`): a write sent again under its key is answered with the record as
  /// it is, as the backend's `SyncRepository` answers it — before any check,
  /// so that a creation sent again after it went through does not meet its
  /// own `If-None-Match: *`.
  final Set<String> _appliedKeys = {};

  String? _appliedKey(String caller, http.Request request) {
    final key = request.headers['X-Idempotency-Key'];
    return key == null ? null : '$caller\u0000$key';
  }

  http.Response _upsert(
    String kind,
    String id,
    String caller,
    http.Request request,
  ) {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    if (_refused(kind, body) case final why?) {
      return _json({'error': why}, 400);
    }
    final rawBase = body.remove('_baseUpdatedAt');
    final base = _baseOf(rawBase);
    if (rawBase != null && base == null) {
      return _json({'error': _unreadableBase(rawBase)}, 400);
    }
    final current = records['$kind/$id'];
    if (current != null && current['user_id'] != caller) {
      return _json({'error': 'not found'}, 404);
    }
    final key = _appliedKey(caller, request);
    if (key != null && _appliedKeys.contains(key)) {
      return current == null
          ? _json({'error': 'not found'}, 404)
          : _json(current);
    }
    final force = request.headers['X-Force-Update'] == 'true';
    // A creation (`If-None-Match: *`) over a live record: another device
    // created one under this id, and it is not written over.
    final onlyIfNew = request.headers['If-None-Match'] == '*';
    if (current != null &&
        !force &&
        onlyIfNew &&
        current['deleted_at'] == null) {
      return _json({'error': 'conflict', 'current': current}, 409);
    }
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
    if (key != null) _appliedKeys.add(key);
    return _json(stored);
  }

  http.Response _delete(
    String kind,
    String id,
    String caller,
    http.Request request,
  ) {
    final key = _appliedKey(caller, request);
    if (key != null && _appliedKeys.contains(key)) {
      return http.Response('', 204);
    }
    final current = _find(kind, id, caller);
    if (current == null) return _json({'error': 'not found'}, 404);
    final rawBase = request.url.queryParameters['_baseUpdatedAt'];
    final base = _baseOf(rawBase);
    if (rawBase != null && base == null) {
      return _json({'error': _unreadableBase(rawBase)}, 400);
    }
    final force = request.headers['X-Force-Delete'] == 'true';
    if (!force && base != null && !_versionOf(current).isAtSameMomentAs(base)) {
      return _json({'error': 'conflict', 'current': current}, 409);
    }
    _tombstone(kind, current, device: _deviceOf(request, current['device_id']));
    if (key != null) _appliedKeys.add(key);
    return http.Response('', 204);
  }

  /// [current] of [kind], deleted by [device]; a checklist's items with it.
  void _tombstone(
    String kind,
    Map<String, Object?> current, {
    required String? device,
  }) {
    final now = _tick().toIso8601String();
    records['$kind/${current['id']}'] = {
      ...current,
      'updated_at': now,
      'deleted_at': now,
      'device_id': device,
    };
    if (kind != FeatureKinds.checklists) return;
    for (final MapEntry(:key, :value) in records.entries.toList()) {
      if (key.startsWith('${FeatureKinds.checklistItems}/') &&
          value['user_id'] == current['user_id'] &&
          value['checklist_id'] == current['id'] &&
          value['deleted_at'] == null) {
        _tombstone(FeatureKinds.checklistItems, value, device: device);
      }
    }
  }

  /// `POST /batch`: every operation answered on its own, in order — the
  /// version check, `fail_writes` for the one it names — or the whole
  /// request refused by an armed `throttle`.
  http.Response _batch(String caller, http.Request request) {
    final ops = [
      for (final op
          in (jsonDecode(request.body) as Map<String, dynamic>)['ops'] as List)
        (op as Map).cast<String, Object?>(),
    ];
    if (_throttle(caller, {for (final op in ops) '${op['kind']}'})
        case final wait?) {
      return _tooMany(wait);
    }
    final device = _deviceOf(request, null);
    Map<String, Object?> answer(Map<String, Object?> op) {
      final (opId, kind, id) = (op['opId'], '${op['kind']}', '${op['id']}');
      if (!_kinds.contains(kind)) {
        return {'opId': opId, 'statusCode': 404};
      }
      if (_useUp(caller, 'fail_writes', id: id) case final status?) {
        return {
          'opId': opId,
          'statusCode': status,
          'error': {'error': 'simulated $status'},
        };
      }
      final current = records['$kind/$id'];
      if (current != null && current['user_id'] != caller) {
        return {'opId': opId, 'statusCode': 404};
      }
      final rawBase = op['baseUpdatedAt'];
      final base = _baseOf(rawBase);
      if (rawBase != null && base == null) {
        return {
          'opId': opId,
          'statusCode': 400,
          'error': {'error': _unreadableBase(rawBase)},
        };
      }
      if (current != null &&
          base != null &&
          !_versionOf(current).isAtSameMomentAs(base)) {
        return {
          'opId': opId,
          'statusCode': 409,
          'error': {'error': 'conflict', 'current': current},
        };
      }
      if (op['type'] == 'delete') {
        if (current == null) return {'opId': opId, 'statusCode': 404};
        _tombstone(
          kind,
          current,
          device: device ?? current['device_id'] as String?,
        );
        return {'opId': opId, 'statusCode': 200};
      }
      final payload = (op['payload']! as Map).cast<String, Object?>();
      if (_refused(kind, payload) case final why?) {
        return {
          'opId': opId,
          'statusCode': 400,
          'error': {'error': why},
        };
      }
      final stored = {
        ...payload..remove('deleted_at_local'),
        'id': id,
        'user_id': caller,
        'device_id': device ?? payload['device_id'],
        'updated_at': _tick().toIso8601String(),
        'deleted_at': null,
      };
      records['$kind/$id'] = stored;
      return {'opId': opId, 'statusCode': 200, 'data': stored};
    }

    return _json({
      'results': [for (final op in ops) answer(op)],
    });
  }

  /// Why the backend's checks refuse [body] of [kind], or `null`: only the
  /// readings' range is checked here — what a test of the batch needs.
  static String? _refused(String kind, Map<String, Object?> body) {
    final value = body['value'];
    if (kind == FeatureKinds.readings &&
        (value is! num || value < Reading.lowest || value > Reading.highest)) {
      return 'value must be between -100 and 100';
    }
    return null;
  }

  /// The `Retry-After` of an armed `throttle` for a write of [kinds].
  int? _throttle(String caller, Set<String> kinds) {
    final slot = armed[caller]?['throttle'];
    if (slot == null) return null;
    if (slot['kind'] != null && !kinds.contains(slot['kind'])) return null;
    return _take(caller, 'throttle')?['retryAfter'] as int? ?? 2;
  }

  static http.Response _tooMany(int wait) => http.Response(
    jsonEncode({'error': 'Too many requests: try again in $wait s'}),
    429,
    headers: {'content-type': 'application/json', 'retry-after': '$wait'},
  );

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
      case 'purge_tombstones':
        final kind = body['kind'] as String?;
        final purged = <String, int>{};
        records.removeWhere((key, record) {
          final recordKind = key.split('/').first;
          final gone =
              record['user_id'] == caller &&
              record['deleted_at'] != null &&
              (kind == null || recordKind == kind);
          if (gone) purged[recordKind] = (purged[recordKind] ?? 0) + 1;
          return gone;
        });
        return _json({'purged': purged});
      case 'refuse_feed':
        final handshakes = body['handshakes'] as int? ?? 1;
        if (handshakes == 0) {
          slots.remove(hook);
        } else {
          slots[hook] = {'handshakes': handshakes};
        }
        return _json({'message': 'armed', 'handshakes': handshakes});
      case 'throttle':
        if (body['requests'] == 0) {
          slots.remove(hook);
        } else {
          slots[hook] = {
            'requests': body['requests'] ?? 1,
            'retryAfter': body['retryAfter'] ?? 2,
            'kind': ?body['kind'],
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
        final named = switch (kind) {
          'progress' || 'checklists' || 'checklist_items' => 'title',
          'readings' => 'sensor',
          _ => 'name',
        };
        for (var i = 1; i <= count; i++) {
          final id = '$prefix-$i';
          records['$kind/$id'] = {
            ...?template,
            'id': id,
            named: '${template?[named] ?? prefix} $i',
            if (kind == 'checklist_items') 'position': i,
            if (kind == 'readings') 'value': template?['value'] ?? i,
            if (kind == 'readings')
              'taken_at': template?['taken_at'] ?? _clock.toIso8601String(),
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
  static const _kinds = {
    'todos',
    'notes',
    ...CaseKinds.all,
    ...FeatureKinds.all,
  };

  /// The device [request] comes from: its `X-Device-Id`, else [named].
  static String? _deviceOf(http.BaseRequest request, Object? named) =>
      request.headers['X-Device-Id'] ?? (named is String ? named : null);

  /// Uses up one request of [caller]'s [hook], as [_useUp] does, and
  /// returns the slot it came from.
  /// Whether [user]'s live feed handshake is to be refused
  /// (`/simulate/refuse_feed`), using up one — what the backend's `/ws` and
  /// `/socket_io/` ask; a test's feed stands in for the socket
  /// (`SocketIoTestServer` asks it of a CONNECT).
  bool takeFeedRefusal(String user) {
    final slots = armed[user];
    final slot = slots?['refuse_feed'];
    if (slots == null || slot == null) return false;
    final left = (slot['handshakes']! as int) - 1;
    if (left <= 0) {
      slots.remove('refuse_feed');
    } else {
      slot['handshakes'] = left;
    }
    return true;
  }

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

/// The backend's records, which tell [_stored] of every one put in.
final class _AnnouncedRecords extends MapBase<String, Map<String, Object?>> {
  new(this._stored);

  final void Function(String key, Map<String, Object?> record) _stored;
  final Map<String, Map<String, Object?>> _records = {};

  @override
  Map<String, Object?>? operator [](Object? key) => _records[key];

  @override
  void operator []=(String key, Map<String, Object?> value) {
    _records[key] = value;
    _stored(key, value);
  }

  @override
  void clear() => _records.clear();

  @override
  Iterable<String> get keys => _records.keys;

  @override
  Map<String, Object?>? remove(Object? key) => _records.remove(key);
}

/// The version a write is based on, as the demo backend reads it: an
/// ISO-8601 string, or null when none was sent — or when it cannot be read,
/// which the caller answers `400` (a word, a number: the demo backend's
/// `readBase`, the edge-cases round's P40).
DateTime? _baseOf(Object? raw) => raw is String ? DateTime.tryParse(raw) : null;

String _unreadableBase(Object? raw) =>
    '_baseUpdatedAt must be an ISO-8601 timestamp, not ${jsonEncode(raw)}';
