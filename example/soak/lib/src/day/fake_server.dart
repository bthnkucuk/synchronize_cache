import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A sync server in memory, on a clock of the caller's: the contract of
/// `docs/backend-transport.md` — paging by `(updated_at, id)`, versions it
/// stamps, `409` with the current record, tokens that expire — and the
/// faults a day brings, each on that clock: an outage (every request
/// refused, as a server that is down), a window of `429` with a
/// `Retry-After` of a day, tokens that last [tokenLifetime].
///
/// For the `day` scenario, which drives days of a device on a fake clock:
/// nothing here waits for anything.
final class FakeSyncServer {
  new({
    required this.now,
    this.tokenLifetime = const Duration(hours: 1),
    this.down = _never,
    this.throttled = _never,
    this.retryAfter = const Duration(days: 1),
  });

  /// The clock of the server — the fake one of the run.
  final DateTime Function() now;

  /// How long a token is good for after it was handed out.
  final Duration tokenLifetime;

  /// Whether the server is down at a time: every request fails as a refused
  /// connection does.
  final bool Function(DateTime now) down;

  /// Whether a write is answered `429` with [retryAfter] at a time.
  final bool Function(DateTime now) throttled;

  final Duration retryAfter;

  static bool _never(DateTime _) => false;

  /// Records by kind, then by id.
  final Map<String, Map<String, Map<String, Object?>>> records = {};

  /// Every token handed out, and when.
  final Map<String, DateTime> _tokens = {};
  var _issued = 0;
  DateTime _lastVersion = DateTime.utc(1970);

  /// What was asked: `METHOD kind status`, by count.
  final Map<String, int> requests = {};
  var logins = 0;
  var refusedConnections = 0;

  /// The `(time, what)` of every request, for the timeline of a run.
  final List<(DateTime, String)> log = [];

  http.Client client() => MockClient(_handle);

  void _count(String what) {
    requests[what] = (requests[what] ?? 0) + 1;
    log.add((now(), what));
  }

  Future<http.Response> _handle(http.Request request) async {
    final at = now();
    final segments = request.url.pathSegments;
    final kind = segments.isEmpty ? '' : segments.first;
    if (down(at)) {
      refusedConnections++;
      _count('${request.method} $kind refused');
      throw http.ClientException('Connection refused (fake outage)');
    }
    if (kind == 'auth') return _login(request);
    final token = _bearer(request.headers['authorization']);
    final issued = token == null ? null : _tokens[token];
    if (issued == null || at.difference(issued) >= tokenLifetime) {
      _count('${request.method} $kind 401');
      return _json(401, {'error': 'token expired'});
    }
    return switch ((request.method, segments.length)) {
      ('GET', 1) => _list(kind, request.url.queryParameters),
      ('PUT', 2) => _put(kind, segments[1], request.body, at),
      _ => _json(404, {'error': 'no such route'}),
    };
  }

  http.Response _login(http.Request request) {
    logins++;
    final token = 'token-${_issued++}';
    _tokens[token] = now();
    _count('POST auth 200');
    return _json(200, {'userId': 'day', 'token': token});
  }

  /// A token the device can ask for itself — what its session holds.
  String issueToken() {
    final token = 'token-${_issued++}';
    _tokens[token] = now();
    logins++;
    return token;
  }

  http.Response _list(String kind, Map<String, String> query) {
    final since = DateTime.parse(query['updatedSince']!);
    final afterId = query['afterId'];
    final limit = int.parse(query['limit'] ?? '500').clamp(1, 1000);
    final rows = (records[kind] ?? const {}).values.where((row) {
      final version = DateTime.parse(row['updated_at']! as String);
      if (version.isAfter(since)) return true;
      if (!version.isAtSameMomentAs(since)) return false;
      return afterId == null || (row['id']! as String).compareTo(afterId) > 0;
    }).toList()..sort(_byPosition);
    final page = rows.take(limit).toList();
    final more = rows.length > limit;
    _count('GET $kind 200');
    return _json(200, {
      'items': page,
      if (more) 'nextPageToken': page.last['id'],
    });
  }

  http.Response _put(String kind, String id, String body, DateTime at) {
    if (throttled(at)) {
      _count('PUT $kind 429');
      return http.Response(
        jsonEncode({'error': 'slow down'}),
        429,
        // Lower case, as package:http's clients hand headers over (and as
        // RestTransport reads them).
        headers: {
          'content-type': 'application/json',
          'retry-after': '${retryAfter.inSeconds}',
        },
      );
    }
    final json = jsonDecode(body) as Map<String, Object?>;
    final base = json.remove('_baseUpdatedAt') as String?;
    final current = records[kind]?[id];
    if (current != null &&
        base != null &&
        !DateTime.parse(current['updated_at']! as String)
            .isAtSameMomentAs(DateTime.parse(base))) {
      _count('PUT $kind 409');
      return _json(409, {'error': 'conflict', 'current': current});
    }
    final version = _nextVersion(at);
    final stored = <String, Object?>{
      ...json,
      'id': id,
      'user_id': 'day',
      'updated_at': version.toIso8601String(),
      'deleted_at': null,
    };
    (records[kind] ??= {})[id] = stored;
    _count('PUT $kind 200');
    return _json(200, stored);
  }

  DateTime _nextVersion(DateTime at) {
    final ms = DateTime.fromMillisecondsSinceEpoch(
      at.millisecondsSinceEpoch,
      isUtc: true,
    );
    _lastVersion = ms.isAfter(_lastVersion)
        ? ms
        : _lastVersion.add(const Duration(milliseconds: 1));
    return _lastVersion;
  }

  static int _byPosition(Map<String, Object?> a, Map<String, Object?> b) {
    final byTime = DateTime.parse(a['updated_at']! as String)
        .compareTo(DateTime.parse(b['updated_at']! as String));
    return byTime != 0
        ? byTime
        : (a['id']! as String).compareTo(b['id']! as String);
  }

  static String? _bearer(String? header) =>
      header != null && header.startsWith('Bearer ')
      ? header.substring('Bearer '.length)
      : null;

  static http.Response _json(int status, Map<String, Object?> body) =>
      http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
      );
}
