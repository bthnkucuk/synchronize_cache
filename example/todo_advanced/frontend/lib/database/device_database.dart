import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'database.dart';
import 'device_database.drift.dart';
import 'tables/app_settings.dart';

/// The one database on a device that belongs to no user.
///
/// Everything a user owns is in their own database, which is opened when
/// they sign in and closed when they leave. What has to be known *before*
/// anybody signs in — who signed in last, who has signed in here at all — is
/// kept here, in the same key/value table the users' databases have.
@DriftDatabase(tables: [AppSettings])
class DeviceDatabase extends $DeviceDatabase {
  DeviceDatabase(super.executor);

  /// Opens the device's database, `Device.settingsDatabaseName`.
  static DeviceDatabase open({required String name}) =>
      DeviceDatabase(driftDatabase(name: name, web: AppDatabase.webOptions));

  @override
  int get schemaVersion => 1;
}
