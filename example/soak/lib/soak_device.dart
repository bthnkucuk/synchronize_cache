/// What a soak device's host needs: the device, its configuration and
/// database, and the feed it is handed. Plain Dart; the host
/// (`device/host_test.dart`) adds the wake listener, which is Flutter's.
library;

export 'src/device/device.dart' show SoakDevice;
export 'src/device/device_config.dart';
export 'src/device/device_database.dart' show DeviceDatabase;
export 'src/device/feed.dart';
