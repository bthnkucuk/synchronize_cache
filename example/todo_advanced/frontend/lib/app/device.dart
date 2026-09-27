import 'package:flutter/foundation.dart' show kIsWeb, immutable;

/// Which device this app instance pretends to be.
///
/// Two browser tabs on `?device=A` and `?device=B` are two *devices*: each
/// gets its own local databases but they talk to the same backend, which is
/// the only honest way to show what sync actually does. Without this the
/// second tab would share the first one's IndexedDB and nothing would ever
/// have to travel through the server.
@immutable
class Device {
  const Device(this.id);

  /// Reads the device from the URL on the web (`?device=B`) and from
  /// `--dart-define=DEVICE=B` natively, defaulting to `A`.
  factory Device.fromEnvironment() {
    if (kIsWeb) {
      // `Uri.base` is the page URL in a browser (and the working directory
      // on the VM, where it carries no `device` parameter).
      final fromUrl = Uri.base.queryParameters['device'];
      if (fromUrl != null && fromUrl.trim().isNotEmpty) {
        return Device(_normalize(fromUrl));
      }
    }
    const fromDefine = String.fromEnvironment('DEVICE');
    return Device(fromDefine.isEmpty ? 'A' : _normalize(fromDefine));
  }

  /// A short identifier such as `A` or `B`: letters and digits only, so that
  /// it can sit between the underscores of a database name without being
  /// mistaken for part of a user id.
  final String id;

  /// What the app bar shows.
  String get label => 'Device $id';

  /// The database of [userId] on this device: `todo_advanced_<device>_<user>`.
  ///
  /// Every user has a database of their own on every device — see the
  /// "Users" chapter of `docs/sync-engine.md` for why — and it shares
  /// nothing with any other except the server.
  String databaseNameFor(String userId) =>
      'todo_advanced_${id.toLowerCase()}_$userId';

  /// The database of this device's own settings — who signed in last, who
  /// has signed in here at all — which belongs to no user.
  ///
  /// `__device` cannot collide with a user's database: a user id never
  /// starts with `_`, and the device id holds no `_` of its own, so nothing
  /// else produces two underscores in a row. It is not `todo_advanced_a`
  /// either, the name a database from before users had.
  String get settingsDatabaseName =>
      'todo_advanced_${id.toLowerCase()}__device';

  /// Keeps the id usable as part of a database name — letters and digits
  /// only, see [id] — and short enough to fit in an app bar.
  static String _normalize(String raw) {
    final cleaned = raw.trim().toUpperCase().replaceAll(
      RegExp('[^A-Z0-9]'),
      '',
    );
    if (cleaned.isEmpty) return 'A';
    return cleaned.length <= 8 ? cleaned : cleaned.substring(0, 8);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is Device && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'Device($id)';
}
