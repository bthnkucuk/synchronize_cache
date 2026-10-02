import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:soak/src/device/device_config.dart';
import 'package:soak/src/device/device_database.dart';

/// The live feed of a device: something that wakes its engine when the
/// server says a kind changed. The device host makes it
/// (`device/host_test.dart`): a `SocketWakeListener` on the backend's `/ws`
/// or `/socket_io/` — Flutter code, which is why it is handed in.
abstract interface class SoakFeed {
  Future<void> start();

  Future<void> stop();

  /// What happened on it so far: connections, drops, refusals, wakes.
  Map<String, Object?> stats();
}

/// What a feed needs from its device.
final class const FeedContext({
  required final DeviceConfig config,
  required final SyncEngine<DeviceDatabase> engine,

  /// The token of the device's sign-in, as it is now.
  required final Future<String> Function() token,

  /// Signs in again and returns the new token — after the server refused
  /// the old one (a restarted backend forgets every token). With
  /// `rejected`, only when that is still the token: the sync's own requests
  /// may have renewed it already.
  required final Future<String> Function({String? rejected}) renewToken,

  /// Reports an error the feed met, by what it was.
  required final void Function(String kind) onError,
});

/// Makes the feed of a device.
typedef FeedFactory = SoakFeed Function(FeedContext context);
