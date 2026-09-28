/// The conflict-strategy cases' kinds: one small synced table per strategy
/// the demo's todos (`manual`) and notes (`autoPreserve`) do not use —
/// [Tags] (`serverWins`), [Preferences] (`clientWins`), [Progress]
/// (`lastWriteWins`) and [Counters] (`merge`).
///
/// Every one is a synced table like `Todos` ([SyncColumns], a client-made
/// `id`, the owner, the device stamp) and none is searchable: they are here
/// for what happens when two devices change the same record, which each of
/// them settles its own way (`caseConflictConfigs`). `docs/cases.md` walks
/// through each.
library;

import 'dart:convert';

import 'package:docs_example/features/cases/model/case_records.dart';
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// `tags` — case "serverWins": labels the server keeps; a local rename
/// loses to the server's version on a conflict.
@UseRowClass(Tag, generateInsertable: true)
class Tags extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get name => text().withLength(min: 1, max: Tag.maxNameLength)();
  TextColumn get color => text().withDefault(const Constant('yellow'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// `preferences` — case "clientWins": one row per device, whose own
/// version is forced onto the server on a conflict.
@UseRowClass(Preference, generateInsertable: true)
class Preferences extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get theme => text().withDefault(const Constant('system'))();
  BoolColumn get compact => boolean().withDefault(const Constant(false))();
  BoolColumn get notifications => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// `progress` — case "lastWriteWins": a reading position, where the later
/// write wins as the clocks say.
@UseRowClass(ReadingProgress, generateInsertable: true)
class Progress extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get title => text()();
  IntColumn get page => integer().withDefault(const Constant(0))();
  IntColumn get pages => integer().withDefault(const Constant(1))();

  @override
  Set<Column> get primaryKey => {id};
}

/// `counters` — case "merge": a tally in per-device slots, which the
/// table's merge function combines slot by slot.
@UseRowClass(Counter, generateInsertable: true)
class Counters extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get userId => text().nullable()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get name => text()();

  /// Each device's count, as a JSON object.
  TextColumn get counts => text()
      .map(const DeviceCountsConverter())
      .withDefault(const Constant('{}'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// A [Counter]'s slots as the JSON object `{"A": 3, "LAB": 2}`.
final class DeviceCountsConverter
    extends TypeConverter<Map<String, int>, String> {
  const new();

  @override
  Map<String, int> fromSql(String fromDb) {
    final decoded = jsonDecode(fromDb);
    if (decoded is! Map) return const {};
    return {
      for (final MapEntry(:key, :value) in decoded.entries)
        if (value is num) '$key': value.toInt(),
    };
  }

  @override
  String toSql(Map<String, int> value) => jsonEncode(value);
}
