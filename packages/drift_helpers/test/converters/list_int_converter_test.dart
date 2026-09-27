import 'package:drift_helpers/drift_helpers.dart';
import 'package:test/test.dart';

import '../support/rejection.dart';

void main() {
  const c = IntListConverter();
  const name = 'IntListConverter';

  group('IntListConverter', () {
    test('fromSql valid', () {
      expect(c.fromSql('[1,2,3]'), equals([1, 2, 3]));
    });

    test('fromSql empty array', () {
      expect(c.fromSql('[]'), isEmpty);
    });

    test('accepts whole-valued doubles as ints', () {
      final ints = c.fromSql('[1.0, 2e3, -0.0, -7.0]');
      expect(ints, equals([1, 2000, 0, -7]));
      expect(ints, everyElement(isA<int>()));
      expect(c.fromJson([1, 2.0]), equals([1, 2]));
    });

    test('rejects a fraction instead of truncating it (DH-3)', () {
      // P4a: [1.9, 2.5] was read as [1, 2]; P4f: fromJson([1.9]) as [1].
      expect(
        () => c.fromSql('[1.9,2.5]'),
        throwsRejection(name, mentions: ['element 0', 'double']),
      );
      expect(
        () => c.fromJson([1, 2.5]),
        throwsRejection(name, mentions: ['element 1', 'double']),
      );
    });

    test('rejects a double an int cannot hold instead of clamping it', () {
      // The VM's double.toInt() saturates: 1e300 would become 2^63 - 1.
      expect(
        () => c.fromSql('[1e300]'),
        throwsRejection(name, mentions: ['element 0', 'double']),
      );
      expect(
        () => c.fromJson([double.infinity]),
        throwsRejection(name, mentions: ['element 0', 'double']),
      );
      expect(
        () => c.fromJson([1, double.nan]),
        throwsRejection(name, mentions: ['element 1', 'double']),
      );
    });

    test('rejects an element that is not a number instead of emptying the '
        'list (DH-3)', () {
      // P4b: [1,"2",3] was read as [].
      expect(
        () => c.fromSql('[1,"2",3]'),
        throwsRejection(name, mentions: ['element 1', 'String']),
      );
    });

    test('rejects a stored value exactly like a pulled one (K2-38)', () {
      // P4c/P4d: fromSql('[1,null,3]') gave [], fromJson threw a TypeError.
      for (final (text, mentions) in const [
        ('[1,null,3]', ['element 1', 'Null']),
        ('[1,"2"]', ['element 1', 'String']),
        ('[1.9]', ['element 0', 'double']),
        ('{}', ['expected a JSON array']),
        ('"1,2"', ['expected a JSON array', 'String']),
      ]) {
        expectRejectedAlike(
          name,
          text,
          fromSql: c.fromSql,
          fromJson: c.fromJson,
          mentions: mentions,
        );
      }
    });

    test('rejects text that is not JSON without repeating it', () {
      expect(
        () => c.fromSql('bad'),
        throwsRejection(name, mentions: ['not valid JSON']),
      );
      expect(
        () => c.fromSql(''),
        throwsRejection(name, mentions: ['not valid JSON']),
      );
      expect(
        () => c.fromSql('[1, "secret-abc123"'),
        throwsRejection(
          name,
          mentions: ['not valid JSON'],
          never: ['secret-abc123'],
        ),
      );
    });

    test('fromJson rejects null: null belongs to the nullable wrapper', () {
      expect(
        () => c.fromJson(null),
        throwsRejection(name, mentions: ['expected a JSON array', 'Null']),
      );
    });

    test('fromJson rejects a value that is not an array', () {
      expect(
        () => c.fromJson('x'),
        throwsRejection(name, mentions: ['expected a JSON array', 'String']),
      );
    });

    test('returns an unmodifiable list, empty or not (K2-40)', () {
      // P6: '' gave an unmodifiable const [], a valid array a growable list.
      for (final ints in [
        c.fromSql('[1,2]'),
        c.fromSql('[]'),
        c.fromJson([1]),
      ]) {
        expect(() => ints.add(3), throwsUnsupportedError);
        expect(ints.clear, throwsUnsupportedError);
      }
    });

    test('toSql encodes', () {
      expect(c.toSql([1, 2]), equals('[1,2]'));
    });

    test('toJson passes through', () {
      final list = [1, 2];
      expect(c.toJson(list), same(list));
    });
  });
}
