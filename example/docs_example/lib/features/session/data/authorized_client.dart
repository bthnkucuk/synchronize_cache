import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:http/http.dart' as http;

/// An [http.Client] that sends the signed-in user's token with every
/// request to the backend — and to nothing else — and signs in again when
/// the backend answers `401`.
///
/// What a session sends through one: the attachment downloads of the search
/// index, which are as private as their notes, and the lab's requests. The
/// token goes only to the backend's origin ([backendUrl]: its scheme, host
/// and port): an attachment's address is whatever its note says, and a
/// note can point anywhere. The `401` itself is passed on: the caller
/// decides whether to try again, and its next request carries the new
/// token. The sync renews its own, inside the request (`RestTransport`'s
/// `refreshToken`).
final class AuthorizedClient extends http.BaseClient {
  /// Requests go through [inner]; without one, a client of its own, which
  /// [close] closes.
  new(this._credentials, {required this.backendUrl, http.Client? inner})
    : _inner = inner ?? http.Client(),
      _ownsInner = inner == null;

  /// The backend: the only origin the token is sent to.
  final Uri backendUrl;

  final UserCredentials _credentials;
  final http.Client _inner;
  final bool _ownsInner;

  /// Whether [url] is the backend's: the same scheme, host and port.
  bool isBackend(Uri url) =>
      url.scheme == backendUrl.scheme &&
      url.host == backendUrl.host &&
      url.port == backendUrl.port;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!isBackend(request.url)) {
      // Never somebody else's to read: not the token, not whatever a
      // caller put there.
      request.headers.remove('Authorization');
      return _inner.send(request);
    }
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
