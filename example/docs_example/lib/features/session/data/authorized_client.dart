import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:http/http.dart' as http;

/// An [http.Client] that sends the signed-in user's token with every
/// request, and signs in again when the server answers `401`.
///
/// Everything a session sends to the backend goes through one: the sync —
/// it is the transport's client — and the attachment downloads of the
/// search index, which are as private as their notes. The `401` itself is
/// passed on: the caller decides whether to try again, and its next request
/// carries the new token. That is the whole refresh story; `RestTransport`
/// never counts a `401` against an operation, so nothing is lost meanwhile.
final class AuthorizedClient extends http.BaseClient {
  /// Requests go through [inner]; without one, a client of its own, which
  /// [close] closes.
  new(this._credentials, {http.Client? inner})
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
      // A token that another request renewed meanwhile is not renewed again.
      await _credentials.renewAfterRejecting(sent);
    }
    return response;
  }

  @override
  void close() {
    if (_ownsInner) _inner.close();
  }
}
