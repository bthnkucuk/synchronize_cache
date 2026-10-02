import 'package:offline_first_sync_drift/src/server_timestamp.dart';
import 'package:test/test.dart';

void main() {
  group('parseServerTimestamp', () {
    final expected = DateTime.utc(2024, 1, 1, 10, 0, 0, 123, 456);

    test('reads a zone-less ISO string as UTC, in every device time zone', () {
      final parsed = parseServerTimestamp('2024-01-01T10:00:00.123456');
      expect(parsed.isUtc, isTrue);
      expect(parsed, equals(expected));
    });

    test('keeps the instant of a Z-suffixed string', () {
      expect(parseServerTimestamp('2024-01-01T10:00:00.123456Z'), expected);
    });

    test('applies an explicit offset', () {
      expect(
        parseServerTimestamp('2024-01-01T13:00:00.123456+03:00'),
        equals(expected),
      );
    });

    test('converts a local DateTime by its own zone', () {
      final local = expected.toLocal();
      final parsed = parseServerTimestamp(local);
      expect(parsed.isUtc, isTrue);
      expect(parsed.isAtSameMomentAs(expected), isTrue);
    });

    test('returns a UTC DateTime unchanged', () {
      expect(parseServerTimestamp(expected), same(expected));
    });

    test('throws FormatException for an unparseable value', () {
      expect(() => parseServerTimestamp('yesterday'), throwsFormatException);
    });

    // Edge-cases round, PR3: an integer was read as a string and refused.
    test('reads an integer as milliseconds since the epoch', () {
      final parsed = parseServerTimestamp(1777636801123);
      expect(parsed.isUtc, isTrue);
      expect(parsed, DateTime.utc(2026, 5, 1, 12, 0, 1, 123));
      expect(parseServerTimestamp(0), DateTime.utc(1970));
    });

    test('an integer outside the range of a DateTime is a FormatException, '
        'not a RangeError', () {
      expect(
        () => parseServerTimestamp(8640000000000001),
        throwsFormatException,
      );
    });

    test('seconds as a decimal number, or digits in a string, are not read '
        'as a time', () {
      expect(() => parseServerTimestamp(1777636801.0), throwsFormatException);
      expect(
        () => parseServerTimestamp('1777636801000'),
        throwsFormatException,
      );
    });
  });
}
