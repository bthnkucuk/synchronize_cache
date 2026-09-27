import 'dart:convert';

import 'package:http/http.dart' as http;

/// The backend refused a sign-in, with its reason in [message].
final class const AuthRefused(
  /// What the server said, meant for the person signing in.
  final String message,
) implements Exception {
  @override
  String toString() => 'AuthRefused: $message';
}

/// The backend's `/auth` endpoints.
///
/// Users are names in this example, so signing in is one request with the
/// name and no password: what the app has to get right is not proving who
/// the user is, but keeping each user's data apart once it knows.
final class AuthClient {
  AuthClient({
    required this.backendUrl,
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 10),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  final Uri backendUrl;

  /// How long one request may take. A sign-in that hangs would hold a
  /// switch of user for as long, so it fails like no connection instead.
  final Duration requestTimeout;
  final http.Client _client;
  final bool _ownsClient;

  /// Signs [userId] in and returns a fresh token for it.
  ///
  /// Throws [AuthRefused] when the server refuses the name, and whatever the
  /// connection throws when there is none — a caller that is offline keeps
  /// working with the data it has and signs in when it can.
  Future<String> login(String userId) async {
    final response = await _client
        .post(
          _url('/auth/login'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'user': userId}),
        )
        .timeout(requestTimeout);
    final body = _decode(response);
    if (response.statusCode != 200) {
      throw AuthRefused(
        body?['error'] as String? ??
            'The server refused to sign "$userId" in (HTTP '
                '${response.statusCode}).',
      );
    }
    return body!['token']! as String;
  }

  /// The user [token] belongs to, or `null` when the server does not accept
  /// it any more.
  Future<String?> userOf(String token) async {
    final response = await _client
        .get(_url('/auth/me'), headers: {'Authorization': 'Bearer $token'})
        .timeout(requestTimeout);
    if (response.statusCode != 200) return null;
    return _decode(response)?['userId'] as String?;
  }

  /// Makes the server forget [token]: every later request with it is `401`.
  Future<void> logout(String token) async {
    final response = await _client
        .post(_url('/auth/logout'), headers: {'Authorization': 'Bearer $token'})
        .timeout(requestTimeout);
    if (response.statusCode != 204 && response.statusCode != 401) {
      throw AuthRefused(
        'Signing out failed (HTTP ${response.statusCode}): ${response.body}',
      );
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }

  Uri _url(String path) => backendUrl.replace(path: path);

  static Map<String, dynamic>? _decode(http.Response response) {
    try {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}
