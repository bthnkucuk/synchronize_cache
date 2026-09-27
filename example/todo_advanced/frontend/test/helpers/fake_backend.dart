import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Just enough of the example backend for the session tests, in memory:
/// sign-in, and a sync API that answers `401` without a valid token.
///
/// [client] answers every request and records it in [requests].
final class FakeBackend {
  FakeBackend() {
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

  var _issued = 0;

  /// The users the tokens of these requests belonged to, in order — `null`
  /// for a request that carried none the server knew.
  List<String?> callersOf(String pathPrefix) => [
    for (final request in requests)
      if (request.url.path.startsWith(pathPrefix)) tokens[_token(request)],
  ];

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
    if (caller == null) {
      return _json({'error': 'sign in first'}, status: 401);
    }

    if (path == '/auth/logout') {
      tokens.remove(_token(request));
      return http.Response('', 204);
    }
    if (path == '/auth/me') return _json({'userId': caller});
    if (segments.first == 'attachments') {
      return http.Response(
        'The transcript of ${segments[1]} mentions kestanelik.',
        200,
        headers: {'content-type': 'text/plain; charset=utf-8'},
      );
    }

    if (segments.length == 1 && request.method == 'GET') {
      return _json({
        'items': [
          for (final MapEntry(:key, :value) in records.entries)
            if (key.startsWith('${segments.first}/') &&
                value['user_id'] == caller)
              value,
        ],
      });
    }
    if (segments.length == 2 && request.method == 'PUT') {
      final body = jsonDecode(request.body) as Map<String, Object?>
        ..remove('_baseUpdatedAt');
      final stored = {
        ...body,
        'id': segments[1],
        'user_id': caller,
        'updated_at': DateTime.utc(
          2026,
          9,
          27,
          12,
          0,
          records.length,
        ).toIso8601String(),
      };
      records[path.substring(1)] = stored;
      return _json(stored);
    }
    return _json({'error': 'not found'}, status: 404);
  }

  static String? _token(http.BaseRequest request) {
    final header = request.headers['Authorization'] ?? '';
    return header.startsWith('Bearer ') ? header.substring(7) : null;
  }

  static http.Response _json(Object body, {int status = 200}) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );
}
