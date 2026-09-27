import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Just enough of the example backend for the session tests, in memory:
/// sign-in, sign-out, and `401` without a valid token.
final class FakeBackend {
  FakeBackend() {
    client = MockClient(_answer);
  }

  late final http.Client client;

  /// Every request, in order.
  final List<http.Request> requests = [];

  /// Token → user.
  final Map<String, String> tokens = {};

  /// While false, every request fails the way a missing network does.
  bool reachable = true;

  var _issued = 0;

  Future<http.Response> _answer(http.Request request) async {
    if (!reachable) {
      throw http.ClientException('No route to the fake backend', request.url);
    }
    requests.add(request);
    final path = request.url.path;
    if (path == '/auth/login') {
      final user = (jsonDecode(request.body) as Map<String, dynamic>)['user'];
      final token = 'token-${++_issued}';
      tokens[token] = user as String;
      return _json({'userId': user, 'token': token});
    }
    final header = request.headers['Authorization'] ?? '';
    final token = header.startsWith('Bearer ') ? header.substring(7) : null;
    if (tokens[token] == null) return _json({'error': 'sign in first'}, 401);
    if (path == '/auth/logout') {
      tokens.remove(token);
      return http.Response('', 204);
    }
    return _json({'error': 'not found'}, 404);
  }

  static http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );
}
