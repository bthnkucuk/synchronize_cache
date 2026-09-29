import 'package:docs_example/database/durable_commits.dart';
import 'package:docs_example/database/web_options.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// The connection to the database [name] where the platform keeps
/// databases — a file natively, IndexedDB or OPFS in a browser, there with
/// every transaction made durable at once ([DurableCommits]).
///
/// A library of its own, for both databases: the device's opens with the
/// page, the user's with the demo, a deferred part — the device's database
/// importing the user's would pull the whole demo schema into the main
/// unit (it did, for a moment of this round: +1.1 MB of `main.dart.js`).
QueryExecutor openDatabaseConnection(String name) {
  final connection = driftDatabase(name: name, web: webDatabaseOptions);
  return kIsWeb ? connection.interceptWith(DurableCommits()) : connection;
}
