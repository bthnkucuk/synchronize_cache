import 'dart:convert' show jsonEncode;

import 'package:drift/drift.dart';
import 'package:drift_helpers/src/converters/json_decoding.dart';
import 'package:meta/meta.dart';

const _name = 'IntListConverter';

/// 2^63. A double at or beyond it has no int: the VM's `toInt()` saturates.
const _intRange = 9223372036854775808.0;

/// Maps a `List<int>` to a TEXT column that holds it as a JSON array, and to
/// the same array in the data class's JSON.
///
/// It maps values only, never null. On a `.nullable()` column drift_dev wraps
/// it in `JsonTypeConverter2.asNullable`, so null is SQL NULL and JSON null,
/// and `[]` stays an empty list.
///
/// An element is an int, or a double that is one (`2.0`, `1e3`), since JSON
/// does not tell the two apart. Anything else — a fraction, a double beyond
/// the int range, null, a string — throws a [FormatException] that names this
/// converter, the element and the type found, never the content; so does a
/// value that is not an array.
///
/// The list is unmodifiable.
@immutable
final class const IntListConverter()
    extends TypeConverter<List<int>, String>
    with JsonTypeConverter2<List<int>, String, Object?> {
  @override
  List<int> fromSql(String fromDb) => fromJson(decodeStoredJson(fromDb, _name));

  @override
  String toSql(List<int> value) => jsonEncode(value);

  @override
  List<int> fromJson(Object? json) {
    final list = expectJsonArray(json, _name);
    return List.unmodifiable([
      for (var i = 0; i < list.length; i++) _intAt(list, i),
    ]);
  }

  @override
  Object toJson(List<int> value) => value;
}

/// Element [i] of [list] as an int, or a rejection: never truncated, clamped
/// or dropped.
int _intAt(List<Object?> list, int i) {
  final element = list[i];
  if (element is int) return element;
  if (element is double &&
      element == element.truncateToDouble() &&
      element.abs() < _intRange) {
    return element.toInt();
  }
  throw rejection(
    _name,
    'an integer',
    element is double
        ? 'double (not a whole number in the int range)'
        : '${element.runtimeType}',
    element: i,
  );
}
