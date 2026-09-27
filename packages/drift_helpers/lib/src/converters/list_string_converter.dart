import 'dart:convert' show jsonEncode;

import 'package:drift/drift.dart';
import 'package:drift_helpers/src/converters/json_decoding.dart';
import 'package:meta/meta.dart';

const _name = 'StringListConverter';

/// Maps a `List<String>` to a TEXT column that holds it as a JSON array, and
/// to the same array in the data class's JSON.
///
/// It maps values only, never null. On a `.nullable()` column drift_dev wraps
/// it in `JsonTypeConverter2.asNullable`, so null is SQL NULL and JSON null,
/// and `[]` stays an empty list:
///
/// ```dart
/// TextColumn get tags => text()
///     .map(const StringListConverter())
///     .withDefault(const Constant('[]'))();
/// ```
///
/// Every element must be a string: a number, a boolean, null or an object
/// throws a [FormatException] that names this converter, the element and the
/// type found, never the content. So does a value that is not an array — a
/// single string is not a list of one.
///
/// The list is unmodifiable.
@immutable
final class const StringListConverter()
    extends TypeConverter<List<String>, String>
    with JsonTypeConverter2<List<String>, String, Object?> {
  // ---------- SQL <-> Dart ----------
  @override
  List<String> fromSql(String fromDb) =>
      fromJson(decodeStoredJson(fromDb, _name));

  @override
  String toSql(List<String> value) => jsonEncode(value);

  // ---------- JSON <-> Dart ----------
  @override
  List<String> fromJson(Object? json) {
    final list = expectJsonArray(json, _name);
    for (var i = 0; i < list.length; i++) {
      final element = list[i];
      if (element is! String) {
        throw rejection(
          _name,
          'a string',
          '${element.runtimeType}',
          element: i,
        );
      }
    }
    return List<String>.unmodifiable(list);
  }

  @override
  Object toJson(List<String> value) => value;
}
