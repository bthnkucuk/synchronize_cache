import 'dart:convert';

import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/database/settings_store.dart';

/// What a device remembers that belongs to no user: who its users are —
/// not their data, which is in their own databases — and the searches of
/// the docs that led somewhere. (The theme is the `ThemeModeCubit`'s own,
/// in its hydrated storage.)
///
/// Kept in the device's own database ([DeviceDatabase]): it is read before
/// anybody is signed in, and it outlives every user's session.
final class DeviceSettings {
  new(DeviceDatabase db) : _settings = SettingsStore(db, db.appSettings);

  final SettingsStore _settings;

  static const _lastUser = 'session.last_user';
  static const _knownUsers = 'session.known_users';
  static const _recentSearches = 'search.recent';

  /// How many searches [recentSearches] keeps.
  static const recentSearchesKept = 8;

  /// The searches of the docs that led somewhere on this device — a result
  /// was opened — the last one first, at most [recentSearchesKept].
  Future<List<String>> recentSearches() async {
    final raw = await _settings.read(_recentSearches);
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final text in jsonDecode(raw) as List<Object?>)
          if (text is String && text.trim().isNotEmpty) text,
      ];
    } on FormatException {
      return const [];
    }
  }

  /// [text] led somewhere: it goes first — once, whatever its case was
  /// before — and the oldest beyond [recentSearchesKept] go. Returns the
  /// list as it is now.
  Future<List<String>> rememberSearch(String text) async {
    final search = text.trim();
    final before = await recentSearches();
    if (search.isEmpty) return before;
    final next = [
      search,
      for (final other in before)
        if (other.toLowerCase() != search.toLowerCase()) other,
    ].take(recentSearchesKept).toList();
    await _settings.write(_recentSearches, jsonEncode(next));
    return next;
  }

  /// Forgets every recent search.
  Future<void> clearRecentSearches() => _settings.remove(_recentSearches);

  /// The user who was signed in when the app last ran, signed in again at
  /// startup; `null` after a sign-out.
  Future<String?> lastUser() => _settings.read(_lastUser);

  /// Every user who signed in on this device and was not forgotten since,
  /// in the order they first did.
  Future<List<String>> knownUsers() async {
    final raw = await _settings.read(_knownUsers);
    if (raw == null || raw.isEmpty) return const [];
    // A user id never contains a comma: `normalizeUserName` allows letters,
    // digits, `-` and `_` only.
    return raw.split(',');
  }

  /// [userId] signed in: they are the one to sign in again at startup, and
  /// one of the users this device knows.
  Future<void> rememberSignIn(String userId) async {
    await _settings.write(_lastUser, userId);
    final known = await knownUsers();
    if (!known.contains(userId)) {
      await _settings.write(_knownUsers, [...known, userId].join(','));
    }
  }

  /// Nobody is to be signed in at startup. The users stay known, and their
  /// databases stay where they are.
  Future<void> forgetLastUser() => _settings.remove(_lastUser);

  /// [userId] is not known on this device any more — what "Forget this user"
  /// does after their database is gone.
  Future<void> forgetUser(String userId) async {
    if (await lastUser() == userId) await forgetLastUser();
    final known = await knownUsers();
    await _settings.write(
      _knownUsers,
      [
        for (final user in known)
          if (user != userId) user,
      ].join(','),
    );
  }
}
