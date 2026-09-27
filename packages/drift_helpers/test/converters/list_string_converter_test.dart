import 'package:drift_helpers/drift_helpers.dart';
import 'package:test/test.dart';

import '../support/rejection.dart';

void main() {
  const converter = StringListConverter();
  const name = 'StringListConverter';

  group('StringListConverter', () {
    group('fromSql', () {
      test('returns list of strings for valid JSON array', () {
        expect(converter.fromSql('["a", "b"]'), equals(['a', 'b']));
      });

      test('returns an empty list for an empty array', () {
        expect(converter.fromSql('[]'), isEmpty);
      });

      test('rejects an element that is not a string instead of printing it '
          '(DH-2)', () {
        // P5a: null was read as "null", {"a":1} as "{a: 1}" — and written back.
        expect(
          () => converter.fromSql('["a",null]'),
          throwsRejection(name, mentions: ['element 1', 'Null']),
        );
        expect(
          () => converter.fromSql('[1,null,true,{"a":1}]'),
          throwsRejection(name, mentions: ['element 0', 'int']),
        );
        expect(
          () => converter.fromSql('["a",{"token":"secret-abc123"}]'),
          throwsRejection(
            name,
            mentions: ['element 1', 'Map'],
            never: ['secret-abc123'],
          ),
        );
      });

      test('rejects text that is not JSON without repeating it', () {
        expect(
          () => converter.fromSql('invalid'),
          throwsRejection(name, mentions: ['not valid JSON']),
        );
        expect(
          () => converter.fromSql(''),
          throwsRejection(name, mentions: ['not valid JSON']),
        );
      });

      test('rejects JSON that is not an array', () {
        expect(
          () => converter.fromSql('{"key": "value"}'),
          throwsRejection(name, mentions: ['expected a JSON array', 'Map']),
        );
        expect(
          () => converter.fromSql('"a"'),
          throwsRejection(name, mentions: ['expected a JSON array', 'String']),
        );
      });

      test('rejects a stored value exactly like a pulled one', () {
        for (final text in const ['["a",null]', '[1]', '"a"', '{"a":1}']) {
          expectRejectedAlike(
            name,
            text,
            fromSql: converter.fromSql,
            fromJson: converter.fromJson,
          );
        }
      });
    });

    test('returns an unmodifiable list, empty or not (K2-40)', () {
      for (final strings in [
        converter.fromSql('["a"]'),
        converter.fromSql('[]'),
        converter.fromJson(['a']),
      ]) {
        expect(() => strings.add('b'), throwsUnsupportedError);
        expect(strings.clear, throwsUnsupportedError);
      }
    });

    group('toSql', () {
      test('returns JSON array string for list', () {
        expect(converter.toSql(['a', 'b']), equals('["a","b"]'));
      });
    });

    group('fromJson', () {
      test('returns list of strings for list input', () {
        expect(converter.fromJson(['a', 'b']), equals(['a', 'b']));
      });

      test('does not wrap a single value into a list (DH-2)', () {
        // P5b: 'a' was read as ['a'], 123 as ['123'], {a: 1} as ['{a: 1}'].
        for (final (value, type) in const <(Object, String)>[
          ('a', 'String'),
          (123, 'int'),
          (<String, Object?>{'a': 1}, 'Map'),
        ]) {
          expect(
            () => converter.fromJson(value),
            throwsRejection(name, mentions: ['expected a JSON array', type]),
            reason: '$value',
          );
        }
      });

      test('rejects null: null belongs to the nullable wrapper', () {
        expect(
          () => converter.fromJson(null),
          throwsRejection(name, mentions: ['expected a JSON array', 'Null']),
        );
      });

      test('rejects an element that is not a string', () {
        expect(
          () => converter.fromJson(['a', 1]),
          throwsRejection(name, mentions: ['element 1', 'int']),
        );
      });
    });

    group('toJson', () {
      test('returns value as is', () {
        final list = ['a', 'b'];
        expect(converter.toJson(list), equals(list));
      });
    });
  });
}
