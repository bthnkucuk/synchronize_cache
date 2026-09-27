import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:search_engine/search_engine.dart';

import 'package:docs_example/database/device_database.drift.dart';
import 'package:docs_example/database/tables/app_settings.dart';
import 'package:docs_example/database/tables/docs.dart';
import 'package:docs_example/database/web_options.dart';

export 'package:docs_example/database/tables/app_settings.drift.dart';
export 'package:docs_example/database/tables/docs.drift.dart';

/// The one database on a device that belongs to no user.
///
/// What has to be there before anybody signs in lives here: the theme, who
/// signed in last and who has signed in at all ([AppSettings]), and the
/// documentation's search index ([Docs] with the search engine's tables).
/// The pages are public, and `/docs/search` answers without a session — so
/// their index cannot be in a user's database, which only exists while that
/// user is signed in.
@DriftDatabase(
  include: {'package:search_engine/src/tables/search_tables.drift'},
  tables: [AppSettings, Docs],
)
class DeviceDatabase extends $DeviceDatabase with SearchDatabaseMixin {
  DeviceDatabase(super.executor);

  /// Opens the device's database, `Device.settingsDatabaseName`.
  static DeviceDatabase open({required String name}) =>
      DeviceDatabase(driftDatabase(name: name, web: webDatabaseOptions));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration =>
      MigrationStrategy(onCreate: (m) => m.createAll());
}
