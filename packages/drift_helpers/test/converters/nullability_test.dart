import 'dart:convert';

import 'package:drift/drift.dart' show JsonTypeConverter2;
import 'package:drift_helpers/drift_helpers.dart';
import 'package:test/test.dart';

/// None of the converters maps null: on a `.nullable()` column drift_dev wraps
/// each in `JsonTypeConverter2.asNullable` — it does so for every converter
/// whose Dart and SQL types are both non-nullable — so null is SQL NULL and
/// JSON null in both directions, and the converter only ever sees values.
void main() {
  void wrapped<D extends Object>(
    String name,
    JsonTypeConverter2<D, String, Object?> converter,
    D value,
    D empty,
    String emptySql,
  ) {
    final nullable = JsonTypeConverter2.asNullable(converter);

    group('$name wrapped for a nullable column', () {
      test('null is SQL NULL, both ways (K2-37)', () {
        expect(nullable.toSql(null), isNull);
        expect(nullable.fromSql(null), isNull);
      });

      test('null is JSON null, both ways', () {
        expect(nullable.toJson(null), isNull);
        expect(nullable.fromJson(null), isNull);
      });

      test('an empty value is not null', () {
        expect(nullable.toSql(empty), emptySql);
        expect(nullable.fromSql(emptySql), allOf(isNotNull, equals(empty)));
        expect(nullable.fromJson(nullable.toJson(empty)), equals(empty));
      });

      test('a value goes through the converter', () {
        final sql = nullable.toSql(value);
        expect(sql, converter.toSql(value));
        expect(nullable.fromSql(sql), equals(value));
        // Through the wire, as a pull would hand it over.
        final json = jsonDecode(jsonEncode(nullable.toJson(value)));
        expect(nullable.fromJson(json), equals(value));
      });

      test('bad data is still rejected', () {
        expect(() => nullable.fromSql('not json'), throwsFormatException);
        expect(() => nullable.fromJson(true), throwsFormatException);
      });
    });
  }

  wrapped<Map<String, Object?>>(
    'JsonConverter',
    const JsonConverter(),
    {
      'a': 1,
      'b': [true, null],
    },
    {},
    '{}',
  );
  wrapped<List<Map<String, Object?>>>(
    'JsonListConverter',
    const JsonListConverter(),
    [
      {'a': 1},
      {'b': null},
    ],
    [],
    '[]',
  );
  wrapped<List<int>>(
    'IntListConverter',
    const IntListConverter(),
    [1, 2],
    [],
    '[]',
  );
  wrapped<List<String>>(
    'StringListConverter',
    const StringListConverter(),
    ['a', 'b'],
    [],
    '[]',
  );
}
