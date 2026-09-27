import 'package:drift/drift.dart';

/// A small key/value table: what has to survive a reload and belongs to one
/// database — the theme, who signed in last on this device, a user's sync
/// preferences.
///
/// Every database of the app has one, so no extra package or platform
/// channel is needed to remember a choice.
class AppSettings extends Table {
  TextColumn get key => text()();

  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}
