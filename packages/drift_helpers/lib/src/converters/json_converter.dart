import 'dart:convert' show jsonEncode;

import 'package:drift/drift.dart';
import 'package:drift_helpers/src/converters/json_decoding.dart';
import 'package:meta/meta.dart';

const _name = 'JsonConverter';

/// Maps a JSON object, `Map<String, Object?>`, to a TEXT column that holds
/// its JSON text, and to the same object in the data class's JSON.
///
/// It maps values only, never null. On a `.nullable()` column drift_dev wraps
/// it in `JsonTypeConverter2.asNullable`, so null is SQL NULL and JSON null,
/// and `{}` stays an empty object:
///
/// ```dart
/// TextColumn get settings =>
///     text().map(const JsonConverter()).withDefault(const Constant('{}'))();
/// TextColumn get extra => text().map(const JsonConverter()).nullable()();
/// ```
///
/// Reading anything but a JSON object — text that is not JSON, an array, a
/// string, a number, a boolean, the text `null` — throws a [FormatException]
/// that names this converter and the type it found, never the content. A
/// pulled row that throws is skipped and reported by the sync engine
/// (`skipInvalidPulledRows`) instead of being stored altered.
///
/// The object is returned as it was decoded or given, not copied or frozen:
/// treat it as read-only, like the row it is part of, and copy it to edit.
@immutable
final class const JsonConverter()
    extends TypeConverter<Map<String, Object?>, String>
    with JsonTypeConverter2<Map<String, Object?>, String, Object?> {
  // ---------- SQL <-> Dart ----------
  @override
  Map<String, Object?> fromSql(String fromDb) =>
      fromJson(decodeStoredJson(fromDb, _name));

  @override
  String toSql(Map<String, Object?> value) => jsonEncode(value);

  // ---------- JSON <-> Dart ----------
  @override
  Map<String, Object?> fromJson(Object? json) => expectJsonObject(json, _name);

  @override
  Object? toJson(Map<String, Object?> value) => value;
}
