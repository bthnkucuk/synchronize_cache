import 'dart:convert' show jsonEncode;

import 'package:drift/drift.dart';
import 'package:drift_helpers/src/converters/json_decoding.dart';
import 'package:meta/meta.dart';

const _name = 'JsonListConverter';

/// Maps a JSON array of objects, `List<Map<String, Object?>>`, to a TEXT
/// column that holds its JSON text, and to the same array in the data class's
/// JSON.
///
/// It maps values only, never null. On a `.nullable()` column drift_dev wraps
/// it in `JsonTypeConverter2.asNullable`, so null is SQL NULL and JSON null,
/// and `[]` stays an empty list.
///
/// Reading throws a [FormatException] for anything but an array of JSON
/// objects: an element that is not an object is an error, not something to
/// drop. The message names this converter, the element and the type found,
/// never the content.
///
/// The list is unmodifiable. Its objects are the ones decoded or given, not
/// copied or frozen: treat them as read-only too.
@immutable
final class const JsonListConverter()
    extends TypeConverter<List<Map<String, Object?>>, String>
    with JsonTypeConverter2<List<Map<String, Object?>>, String, Object?> {
  @override
  List<Map<String, Object?>> fromSql(String fromDb) =>
      fromJson(decodeStoredJson(fromDb, _name));

  @override
  String toSql(List<Map<String, Object?>> value) => jsonEncode(value);

  @override
  List<Map<String, Object?>> fromJson(Object? json) {
    final list = expectJsonArray(json, _name);
    return List.unmodifiable([
      for (var i = 0; i < list.length; i++)
        expectJsonObject(list[i], _name, element: i),
    ]);
  }

  @override
  Object? toJson(List<Map<String, Object?>> value) => value;
}
