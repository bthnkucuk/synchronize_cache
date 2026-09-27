import '../database/device_database.dart';
import '../repositories/settings_repository.dart';

/// What a device remembers about its users: not their data — that is in
/// their own databases — but who they are.
///
/// Kept in the device's own database ([DeviceDatabase]), because it has to
/// be read before anybody is signed in, and it outlives every user's
/// session.
final class DeviceSettings {
  DeviceSettings(DeviceDatabase db)
    : _settings = SettingsRepository.of(db, db.appSettings);

  final SettingsRepository _settings;

  static const _lastUser = 'session.last_user';
  static const _knownUsers = 'session.known_users';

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
