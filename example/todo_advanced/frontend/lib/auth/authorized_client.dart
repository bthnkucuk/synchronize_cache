import 'package:http/http.dart' as http;

import 'user_credentials.dart';

/// An [http.Client] that sends the signed-in user's token with every
/// request, and signs in again when the server answers `401`.
///
/// For the requests that do not go through the sync transport — the
/// attachment downloads of the search engine, the lab's "another device"
/// actions — and need the same token. The `401` itself is passed on: the
/// caller decides whether to retry, and its next request carries the new
/// token.
final class AuthorizedClient extends http.BaseClient {
  AuthorizedClient(this._credentials, {http.Client? inner})
    : _inner = inner ?? http.Client(),
      _ownsInner = inner == null;

  final UserCredentials _credentials;
  final http.Client _inner;
  final bool _ownsInner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final sent = _credentials.token;
    final authorization = await _credentials.authorization();
    if (authorization.isNotEmpty) {
      request.headers['Authorization'] = authorization;
    }
    final response = await _inner.send(request);
    if (response.statusCode == 401) {
      await _credentials.renewAfterRejecting(sent);
    }
    return response;
  }

  @override
  void close() {
    if (_ownsInner) _inner.close();
  }
}
