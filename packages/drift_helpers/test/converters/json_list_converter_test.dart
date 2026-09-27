import 'package:drift/drift.dart' show JsonTypeConverter2;
import 'package:drift_helpers/drift_helpers.dart';
import 'package:test/test.dart';

import '../support/rejection.dart';

void main() {
  const c = JsonListConverter();
  const name = 'JsonListConverter';

  group('JsonListConverter', () {
    test('maps non-null values only, so drift can wrap it for a nullable '
        'column and a NOT NULL column can use it (DH-6)', () {
      expect(
        c,
        isA<JsonTypeConverter2<List<Map<String, Object?>>, String, Object?>>(),
      );
    });

    test('fromSql valid list of maps', () {
      expect(
        c.fromSql('[{"a":1},{"b":2}]'),
        equals([
          {'a': 1},
          {'b': 2},
        ]),
      );
    });

    test('fromSql empty array', () {
      expect(c.fromSql('[]'), isEmpty);
    });

    test('fromSql rejects text that is not JSON without repeating it', () {
      expect(
        () => c.fromSql('[{"token":"secret-abc123"}'),
        throwsRejection(
          name,
          mentions: ['not valid JSON'],
          never: ['secret-abc123'],
        ),
      );
      expect(
        () => c.fromSql(''),
        throwsRejection(name, mentions: ['not valid JSON']),
      );
    });

    test('fromSql rejects JSON that is not an array', () {
      expect(
        () => c.fromSql('{}'),
        throwsRejection(name, mentions: ['expected a JSON array', 'Map']),
      );
      // A NULL column is SQL NULL, not the text "null".
      expect(
        () => c.fromSql('null'),
        throwsRejection(name, mentions: ['expected a JSON array', 'Null']),
      );
    });

    test('rejects an element that is not an object instead of dropping it '
        '(DH-1)', () {
      // P3: five elements in, one out, and the write-back made it permanent.
      expect(
        () => c.fromSql('[{"a":1},2,"x",null,[1]]'),
        throwsRejection(
          name,
          mentions: ['element 1', 'expected a JSON object', 'int'],
        ),
      );
      expect(
        () => c.fromJson([
          {'a': 1},
          {'token': 'secret-abc123'},
          'secret-abc123',
        ]),
        throwsRejection(
          name,
          mentions: ['element 2', 'String'],
          never: ['secret-abc123'],
        ),
      );
    });

    test('rejects a stored value exactly like a pulled one', () {
      for (final text in const [
        '[{"a":1},2]',
        '[null]',
        '[[1]]',
        '{"a":1}',
        '"x"',
      ]) {
        expectRejectedAlike(
          name,
          text,
          fromSql: c.fromSql,
          fromJson: c.fromJson,
        );
      }
    });

    test('toSql value', () {
      expect(c.toSql([]), equals('[]'));
      expect(
        c.toSql([
          {'x': 1},
        ]),
        equals('[{"x":1}]'),
      );
    });

    test('fromJson rejects null: null belongs to the nullable wrapper', () {
      expect(
        () => c.fromJson(null),
        throwsRejection(name, mentions: ['expected a JSON array', 'Null']),
      );
    });

    test('fromJson valid list of maps', () {
      expect(
        c.fromJson([
          {'a': 1},
        ]),
        equals([
          {'a': 1},
        ]),
      );
    });

    test('fromJson keeps each JSON object as it is, without a copy (DH-8)', () {
      final element = <String, Object?>{'a': 1};
      expect(c.fromJson([element]).single, same(element));
    });

    test('fromJson rejects anything that is not an array', () {
      expect(
        () => c.fromJson('x'),
        throwsRejection(name, mentions: ['expected a JSON array', 'String']),
      );
      expect(
        () => c.fromJson({'a': 1}),
        throwsRejection(name, mentions: ['expected a JSON array', 'Map']),
      );
    });

    test('returns an unmodifiable list, empty or not (K2-40)', () {
      for (final maps in [
        c.fromSql('[{"a":1}]'),
        c.fromSql('[]'),
        c.fromJson([<String, Object?>{}]),
      ]) {
        expect(() => maps.add({}), throwsUnsupportedError);
        expect(maps.clear, throwsUnsupportedError);
      }
    });

    test('toJson passes through', () {
      final list = <Map<String, dynamic>>[
        {'a': 1},
      ];
      expect(c.toJson(list), same(list));
    });
  });
}
