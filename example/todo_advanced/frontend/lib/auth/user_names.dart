/// The users the app offers by name. The backend takes any name, and so does
/// the sign-in screen; these three are there so that switching between two
/// users is one tap.
const demoUsers = ['alice', 'bob', 'carol'];

final _validName = RegExp(r'^[a-z0-9][a-z0-9_-]{0,31}$');

/// [name] as the user id it signs in as — trimmed and lower-cased, the way
/// the backend's `POST /auth/login` reads it — or `null` when the backend
/// would refuse it.
///
/// Checked here as well because a user id becomes part of a database name,
/// and a name the server refuses must not leave a database behind.
String? normalizeUserName(String name) {
  final userId = name.trim().toLowerCase();
  return _validName.hasMatch(userId) ? userId : null;
}

/// What the sign-in screen says about a name [normalizeUserName] refused.
const userNameRule =
    '1–32 letters, digits, "-" or "_", starting with a letter or a digit';
