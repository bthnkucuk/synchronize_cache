import 'package:flutter/material.dart' show ThemeMode;

import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/database/settings_store.dart';

/// What a device remembers that belongs to no user: the theme it shows, and
/// who its users are — not their data, which is in their own databases.
///
/// Kept in the device's own database ([DeviceDatabase]): it is read before
/// anybody is signed in, and it outlives every user's session.
final class DeviceSettings {
  DeviceSettings(DeviceDatabase db)
    : _settings = SettingsStore(db, db.appSettings);

  final SettingsStore _settings;

  static const _lastUser = 'session.last_user';
  static const _knownUsers = 'session.known_users';
  static const _themeMode = 'app.theme_mode';

  /// The theme this device chose; the system's until one was chosen.
  Future<ThemeMode> themeMode() async =>
      ThemeMode.values.asNameMap()[await _settings.read(_themeMode)] ??
      ThemeMode.system;

  Future<void> setThemeMode(ThemeMode mode) =>
      _settings.write(_themeMode, mode.name);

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
