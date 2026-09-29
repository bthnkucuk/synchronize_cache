import 'dart:math';

/// A name nobody can sign in with. The message is what `POST /auth/login`
/// answers in `{"error": …}`.
final class const InvalidUserName(final String message) implements Exception {
  @override
  String toString() => 'InvalidUserName: $message';
}

/// What `POST /auth/login` hands out: who signed in, and the token that says
/// so from now on.
typedef Credentials = ({String userId, String token});

/// Who is who: the names that signed in, and the tokens they were given.
///
/// A showcase, not an identity provider: a user is a name, and signing in
/// takes nothing but the name. What the example needs from users is what a
/// real backend does with the answer — every record belongs to the user
/// whose token wrote it, and nobody sees anyone else's — and that part is
/// real. Tokens are opaque random strings, kept in memory like everything
/// else here, so a server restart signs everybody out.
final class UserDirectory {
  UserDirectory({Random? random}) : _random = random ?? Random.secure();

  /// Who the test hooks act for when nobody has signed in yet.
  static const fallbackUser = 'alice';

  static final _validName = RegExp(r'^[a-z0-9][a-z0-9_-]{0,31}$');

  final Random _random;

  /// Token → user id.
  final Map<String, String> _users = {};

  String? _firstUser;

  /// The user the `/simulate/*` hooks act for when a request does not name
  /// one: the first user that ever signed in, or [fallbackUser].
  ///
  /// Signing out does not change it — the hooks are for demos and tests,
  /// and a default that moved with every sign-in would make them act on
  /// somebody else's rows at random.
  String get defaultUser => _firstUser ?? fallbackUser;

  /// Signs [name] in and returns a fresh token for it.
  ///
  /// The name is trimmed and lower-cased — `Alice` and `alice` are one user
  /// — and must then be 1–32 letters, digits, `-` or `_`, starting with a
  /// letter or digit: it ends up in the client's database name. Throws
  /// [InvalidUserName] otherwise. Every call issues a new token; the older
  /// ones stay valid until they are signed out.
  Credentials login(String name) {
    final userId = normalizeUserName(name);
    final token = _newToken();
    _users[token] = userId;
    _firstUser ??= userId;
    return (userId: userId, token: token);
  }

  /// The user [token] belongs to, or `null` when it is missing, unknown or
  /// signed out.
  String? userOf(String? token) => token == null ? null : _users[token];

  /// Invalidates [token]. Returns whether it was valid.
  bool logout(String token) => _users.remove(token) != null;

  /// [name] as the user id it signs in as, or throws [InvalidUserName].
  static String normalizeUserName(String name) {
    final userId = name.trim().toLowerCase();
    if (!_validName.hasMatch(userId)) {
      throw const InvalidUserName(
        'user must be 1-32 characters: letters, digits, "-" or "_", '
        'starting with a letter or a digit',
      );
    }
    return userId;
  }

  String _newToken() {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    return [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')]
        .join();
  }
}

/// The user a `/simulate/*` hook was told to act for: `null` when [raw] is
/// absent, the user id when it names one. Throws [InvalidUserName] for
/// anything else.
String? optionalUser(Object? raw) => switch (raw) {
  null => null,
  final String name => UserDirectory.normalizeUserName(name),
  _ => throw const InvalidUserName('user must be a string'),
};
