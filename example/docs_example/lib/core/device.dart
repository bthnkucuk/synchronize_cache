import 'package:docs_example/config/env/env.dart';
import 'package:flutter/foundation.dart' show immutable;

/// Which device this app instance pretends to be.
///
/// Two browser tabs on `?device=A` and `?device=B` are two *devices*: each
/// gets its own local databases, but they talk to the same backend — the
/// only honest way to show what sync does. Without this, the second tab
/// would share the first one's IndexedDB and nothing would ever have to
/// travel through the server.
@immutable
final class Device {
  const new(this.id);

  /// Reads the device the way a URL gives it, defaulting to `A`.
  ///
  /// [pageUrl] is the page's own URL in a browser — `?device=B` before the
  /// `#` of a hash URL, where the browser keeps it however the app
  /// navigates. [initialRoute] is the route the app was opened at —
  /// `#/app?device=B`, or the whole path and query with path URLs. Natively
  /// neither says anything, and `--dart-define=DEVICE=B` ([define]) decides.
  factory from({Uri? pageUrl, Uri? initialRoute, String define = Env.device}) {
    for (final candidate in [
      pageUrl?.queryParameters['device'],
      initialRoute?.queryParameters['device'],
      define,
    ]) {
      if (candidate != null && candidate.trim().isNotEmpty) {
        return Device(_normalize(candidate));
      }
    }
    return const Device('A');
  }

  /// The device [raw] names — `?device=b` is device B — or `null` for a
  /// value that names none (missing, empty, nothing but punctuation).
  static Device? tryParse(String? raw) {
    if (raw == null) return null;
    final id = raw.trim().toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    return id.isEmpty ? null : Device(_normalize(id));
  }

  /// A short identifier such as `A` or `B`: letters and digits only, so it
  /// can sit between the underscores of a database name without being
  /// mistaken for part of a user id.
  final String id;

  /// What the app bar shows.
  String get label => 'Device $id';

  /// The database of [userId] on this device: `docs_example_<device>_<user>`.
  ///
  /// Every user has a database of their own on every device — see the
  /// "Users" chapter of the sync engine's documentation for why — and it
  /// shares nothing with any other except the server.
  String databaseNameFor(String userId) =>
      'docs_example_${id.toLowerCase()}_$userId';

  /// The database of this device's own things — its settings, who signed in,
  /// the docs index — which belongs to no user.
  ///
  /// `__device` cannot collide with a user's database: a user id never
  /// starts with `_`, and the device id holds no `_` of its own.
  String get settingsDatabaseName => 'docs_example_${id.toLowerCase()}__device';

  /// Keeps the id usable as part of a database name — letters and digits
  /// only — and short enough for an app bar.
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
