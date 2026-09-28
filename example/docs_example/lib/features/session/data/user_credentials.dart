import 'dart:async';

import 'package:docs_example/features/session/data/auth_client.dart';

/// The signed-in user of one session, and the token that proves it.
///
/// The token is asked for per request — `RestTransport` calls its `token`
/// function before every pull and push — so a token renewed here is the one
/// the very next request carries. That is the whole refresh story of the
/// transport, and all this class adds is *when*: after the server said `401`.
final class UserCredentials {
  new({required this.userId, required this._auth, this._token});

  /// Who is signed in.
  final String userId;

  final AuthClient _auth;
  String? _token;
  Future<bool>? _renewing;

  /// The current token, `null` while none could be obtained — the device
  /// was offline when the user signed in, or the server refused the name.
  String? get token => _token;

  /// The `Authorization` header value for the next request: `Bearer <token>`,
  /// or empty while there is no token, which the server answers with `401`
  /// — and a `401` is what makes the session sign in again.
  Future<String> authorization() async {
    final token = _token;
    return token == null ? '' : 'Bearer $token';
  }

  /// Signs in again and keeps the new token. Returns whether there is one.
  ///
  /// Called when the server refused the current token: it expired, was
  /// signed out, or the server restarted and forgot it. Calls that overlap
  /// share one request, so a batch of pushes that all got `401` signs in
  /// once. A failure — no connection — keeps the old token and returns
  /// `false`; the next `401` tries again.
  Future<bool> renew() =>
      _renewing ??= _signIn().whenComplete(() => _renewing = null);

  /// Signs in again and returns the `Authorization` header that follows —
  /// what the sync's transport asks for when a request was answered `401`
  /// (`RestTransport.refreshToken`), and sends that request again with. Off
  /// line, the header stays what it was, and the request is not sent twice.
  Future<String> renewedAuthorization() async {
    await renew();
    return authorization();
  }

  /// Like [renew], but only when [rejected] is still the current token: a
  /// `401` that arrives after another request already renewed it is about a
  /// token that is gone.
  Future<bool> renewAfterRejecting(String? rejected) async {
    if (rejected != _token) return _token != null;
    return renew();
  }

  /// Makes the server forget the current token, as far as it can be
  /// reached. The session is over either way.
  Future<void> signOut() async {
    final token = _token;
    _token = null;
    if (token == null) return;
    try {
      await _auth.logout(token);
    } on Object {
      // Offline: the token stays valid on the server until it restarts.
      // Nothing on this device can use it any more, which is what matters.
    }
  }

  Future<bool> _signIn() async {
    try {
      _token = await _auth.login(userId);
      return true;
    } on Object {
      return false;
    }
  }
}
