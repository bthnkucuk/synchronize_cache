import 'package:meta/meta.dart';

/// Parses a timestamp received from a server into UTC.
///
/// Accepts a [DateTime]; an [int], read as **milliseconds since the epoch**
/// (`1777636801000`) — what an API that hands out `Date.now()` or keeps a
/// `BIGINT` column sends; or anything whose `toString()` is an ISO-8601
/// string. A string **without** a zone designator (`2024-01-01T10:00:00`,
/// common with naive SQL drivers) is read as UTC. `DateTime.parse` would read
/// it as the device's local time, shifting it by the UTC offset — west of UTC
/// that moves a pull cursor into the future and rows in the gap are skipped.
///
/// An integer used to be read as a string and refused: a pull of such a
/// server never moved its cursor, and pulled the same rows at every sync.
/// Seconds since the epoch are not told apart from milliseconds: send those
/// as an ISO-8601 string.
///
/// Throws a [FormatException] when the value cannot be parsed — also for an
/// integer outside the range of a [DateTime].
DateTime parseServerTimestamp(Object value) {
  if (value is DateTime) return value.isUtc ? value : value.toUtc();

  if (value is int) {
    if (value.abs() > _maxMillisecondsSinceEpoch) {
      throw FormatException(
        'Not a timestamp: $value milliseconds since the epoch is out of '
        'range',
        value,
      );
    }
    return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
  }

  final parsed = DateTime.parse(value.toString());
  // `DateTime.parse` yields a UTC value whenever the string carried `Z` or an
  // explicit offset; only zone-less input comes back as local time.
  if (parsed.isUtc) return parsed;

  return DateTime.utc(
    parsed.year,
    parsed.month,
    parsed.day,
    parsed.hour,
    parsed.minute,
    parsed.second,
    parsed.millisecond,
    parsed.microsecond,
  );
}

/// Parses [value] with [parseServerTimestamp], returning `null` when [value]
/// is `null` or cannot be parsed as a timestamp.
@internal
DateTime? tryParseServerTimestamp(Object? value) {
  if (value == null) return null;
  try {
    return parseServerTimestamp(value);
  } on FormatException {
    return null;
  }
}

/// The most milliseconds a [DateTime] reaches either side of the epoch:
/// 100,000,000 days.
const _maxMillisecondsSinceEpoch = 8640000000000000;
