import 'package:docs_example/database/device_database.drift.dart';
import 'package:docs_example/database/tables/app_settings.dart';
import 'package:docs_example/database/tables/docs.dart';
import 'package:docs_example/database/tables/logs.dart';
import 'package:docs_example/database/tables/logs.drift.dart';
import 'package:docs_example/database/web_options.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:search_engine/search_engine.dart';

export 'package:docs_example/database/tables/app_settings.drift.dart';
export 'package:docs_example/database/tables/docs.drift.dart';
export 'package:docs_example/database/tables/logs.drift.dart';

/// The one database on a device that belongs to no user.
///
/// What has to be there before anybody signs in lives here: who signed in
/// last and who has signed in at all, and the recent searches
/// ([AppSettings]); the documentation's search index ([Docs] with the
/// search engine's tables); and the app's log ([Logs]), indexed by the same
/// engine. The pages are public, and the search answers without a session —
/// so their index cannot be in a user's database, which only exists while
/// that user is signed in; the log is the device's, whoever uses it.
@DriftDatabase(
  include: {'package:search_engine/src/tables/search_tables.drift'},
  tables: [AppSettings, Docs, Logs],
)
class DeviceDatabase extends $DeviceDatabase with SearchDatabaseMixin {
  new(super.executor);

  /// Opens the device's database, `Device.settingsDatabaseName`.
  static DeviceDatabase open({required String name}) =>
      DeviceDatabase(driftDatabase(name: name, web: webDatabaseOptions));

  /// 2 added the log ([Logs]).
  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(logs);
        await m.createIndex(idxLogsTime);
      }
    },
  );
}
