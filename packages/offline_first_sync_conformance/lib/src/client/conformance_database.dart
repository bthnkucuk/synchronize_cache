import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:offline_first_sync_conformance/src/client/conformance_database.drift.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// The kit's one synced table: the records of whatever kind the run checks.
///
/// The fields a record has beyond its id and its versions live in [data],
/// a JSON object as TEXT, so any `--sample` fits with its types intact; the
/// sync columns are the library's ([SyncColumns]).
class ConformanceRecords extends Table with SyncColumns {
  TextColumn get id => text()();

  /// The record's other fields, as a JSON object.
  TextColumn get data => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// An in-memory database with the sync tables and [ConformanceRecords].
@DriftDatabase(
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
  tables: [ConformanceRecords],
)
class ConformanceDatabase extends $ConformanceDatabase with SyncDatabaseMixin {
  ConformanceDatabase(super.e);

  /// A database that lives as long as the check that opened it.
  factory ConformanceDatabase.memory() =>
      ConformanceDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;
}

/// The fields of a pulled record that are not [ConformanceRecord.data]'s.
const _syncFields = {
  ...SyncFields.idFields,
  ...SyncFields.updatedAtFields,
  ...SyncFields.deletedAtFields,
};

/// A record the server sent, as a row: its id, its versions read as the
/// client reads them, the rest in `data`.
///
/// Throws for a record without an id or a readable `updated_at`: the engine
/// skips it and reports it, as it would for an app's model.
ConformanceRecord recordFromJson(Map<String, dynamic> json) {
  final id = idOf(json);
  final updatedAt = rawUpdatedAtOf(json);
  final deletedAt = rawDeletedAtOf(json);
  if (id == null || updatedAt == null) {
    throw FormatException('A record without id or updated_at', json);
  }
  return ConformanceRecord(
    id: id,
    data: jsonEncode({
      for (final MapEntry(:key, :value) in json.entries)
        if (!_syncFields.contains(key)) key: value,
    }),
    updatedAt: parseServerTimestamp(updatedAt),
    deletedAt: deletedAt == null ? null : parseServerTimestamp(deletedAt),
  );
}

/// [row] as the push sends it: its id and the fields of [fields] it has —
/// what the run's sample says the kind accepts.
Map<String, dynamic> recordToJson(ConformanceRecord row, Set<String> fields) {
  final data = jsonDecode(row.data) as Map<String, dynamic>;
  return {
    'id': row.id,
    for (final field in fields)
      if (data.containsKey(field)) field: data[field],
  };
}

/// [db]'s table registered for [kind]: the push sends `id` and [fields].
SyncableTable<ConformanceRecord> conformanceTable(
  ConformanceDatabase db, {
  required String kind,
  required Set<String> fields,
}) => SyncableTable<ConformanceRecord>(
  kind: kind,
  table: db.conformanceRecords,
  fromJson: recordFromJson,
  toJson: (row) => recordToJson(row, fields),
  getId: (row) => row.id,
  getUpdatedAt: (row) => row.updatedAt,
);
