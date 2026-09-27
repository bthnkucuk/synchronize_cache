import 'package:drift/drift.dart' show JsonTypeConverter2;
import 'package:drift_helpers/drift_helpers.dart';
import 'package:test/test.dart';

import '../support/rejection.dart';

void main() {
  const converter = JsonConverter();
  const name = 'JsonConverter';

  group('JsonConverter', () {
    test('maps non-null values only, so drift can wrap it for a nullable '
        'column and a NOT NULL column can use it (DH-6)', () {
      expect(
        converter,
        isA<JsonTypeConverter2<Map<String, Object?>, String, Object?>>(),
      );
    });

    group('fromSql', () {
      test('decodes a JSON object', () {
        final result = converter.fromSql('{"key": "value", "number": 123}');
        expect(result, equals({'key': 'value', 'number': 123}));
      });

      test('keeps nested values as they are', () {
        expect(
          converter.fromSql('{"a":{"b":[1,2.5,null]},"t":true,"n":null}'),
          equals({
            'a': {
              'b': [1, 2.5, null],
            },
            't': true,
            'n': null,
          }),
        );
      });

      test('rejects text that is not JSON without repeating it (K2-39)', () {
        expect(
          () => converter.fromSql('{"token":"secret-abc123"'),
          throwsRejection(
            name,
            mentions: ['not valid JSON'],
            never: ['secret-abc123'],
          ),
        );
      });

      test('rejects the empty string: it is not JSON', () {
        expect(
          () => converter.fromSql(''),
          throwsRejection(name, mentions: ['not valid JSON']),
        );
      });

      test('rejects JSON that is not an object (DH-5)', () {
        // P2: an array was read as null, and written back as {}.
        for (final (text, type) in const [
          ('[1, 2, 3]', 'List'),
          ('"text"', 'String'),
          ('42', 'int'),
          ('4.2', 'double'),
          ('true', 'bool'),
        ]) {
          expect(
            () => converter.fromSql(text),
            throwsRejection(name, mentions: ['expected a JSON object', type]),
            reason: text,
          );
        }
      });

      test('rejects the text "null": a NULL column is SQL NULL', () {
        expect(
          () => converter.fromSql('null'),
          throwsRejection(name, mentions: ['expected a JSON object', 'Null']),
        );
      });

      test('rejects a stored value exactly like a pulled one', () {
        for (final text in const [
          '[1, 2, 3]',
          '"text"',
          '42',
          'true',
          'null',
        ]) {
          expectRejectedAlike(
            name,
            text,
            fromSql: converter.fromSql,
            fromJson: converter.fromJson,
          );
        }
      });
    });

    group('toSql', () {
      test('encodes an empty map as {}', () {
        expect(converter.toSql({}), equals('{}'));
      });

      test('returns JSON string for valid map', () {
        expect(converter.toSql({'key': 'value'}), equals('{"key":"value"}'));
      });
    });

    group('fromJson', () {
      test('rejects null: null belongs to the nullable wrapper', () {
        expect(
          () => converter.fromJson(null),
          throwsRejection(name, mentions: ['expected a JSON object', 'Null']),
        );
      });

      test('returns map for map input', () {
        expect(converter.fromJson({'key': 'value'}), equals({'key': 'value'}));
      });

      test('returns a JSON object as it is, without a copy (DH-8)', () {
        final map = <String, Object?>{'key': 'value'};
        expect(converter.fromJson(map), same(map));
      });

      test('accepts a map with string keys whatever its static type', () {
        expect(
          converter.fromJson(<Object?, Object?>{'a': 1}),
          equals({'a': 1}),
        );
      });

      test('rejects anything that is not a JSON object (DH-5)', () {
        for (final (value, type) in const <(Object, String)>[
          (<Object?>[1, 2], 'List'),
          ('string', 'String'),
          (42, 'int'),
          (true, 'bool'),
        ]) {
          expect(
            () => converter.fromJson(value),
            throwsRejection(name, mentions: ['expected a JSON object', type]),
            reason: '$value',
          );
        }
      });

      test('rejects a map with a key that is not a string', () {
        expect(
          () => converter.fromJson(<Object?, Object?>{'a': 1, 2: 'b'}),
          throwsRejection(name, mentions: ['expected a JSON object', 'int']),
        );
      });
    });

    group('toJson', () {
      test('returns value as is', () {
        final map = {'key': 'value'};
        expect(converter.toJson(map), equals(map));
      });
    });
  });
}
