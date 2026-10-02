import 'dart:math' as math;

/// The [p]th percentile (0–100) of [values], nearest rank; null when there
/// are none.
num? percentile(Iterable<num> values, double p) {
  final sorted = values.toList()..sort();
  if (sorted.isEmpty) return null;
  final rank = (p / 100 * sorted.length).ceil().clamp(1, sorted.length);
  return sorted[rank - 1];
}

/// p50, p95, p99 and max of a set of durations in milliseconds, and how many.
final class const Latencies({
  required final int count,
  required final num? p50,
  required final num? p95,
  required final num? p99,
  required final num? max,
}) {
  factory of(Iterable<num> millis) {
    final values = millis.toList();
    return Latencies(
      count: values.length,
      p50: percentile(values, 50),
      p95: percentile(values, 95),
      p99: percentile(values, 99),
      max: values.isEmpty ? null : values.reduce(math.max),
    );
  }

  Map<String, Object?> toJson() => {
    'count': count,
    'p50': p50,
    'p95': p95,
    'p99': p99,
    'max': max,
  };

  /// `p50 / p95 / max ms (n)`, for a table cell.
  String get cell =>
      count == 0 ? '—' : '${_ms(p50)} / ${_ms(p95)} / ${_ms(max)} ms ($count)';

  static String _ms(num? value) =>
      value == null ? '—' : value.toStringAsFixed(value < 10 ? 1 : 0);
}

/// One measured value over time: `(seconds since the start, value)`.
typedef Point = (double, double);

/// What a series did: where it started and ended, its extremes, the medians
/// of its first and last quarter (after [warmUp]), and its slope per hour by
/// least squares — the numbers that say whether something grows.
final class const SeriesSummary({
  required final int count,
  required final double? first,
  required final double? last,
  required final double? min,
  required final double? max,
  required final double? firstQuarterMedian,
  required final double? lastQuarterMedian,
  required final double? slopePerHour,
}) {
  /// Summarises [points], ignoring those before [warmUp] seconds for the
  /// quarters and the slope (a process grows while it starts).
  factory of(List<Point> points, {double warmUp = 0}) {
    if (points.isEmpty) {
      return const SeriesSummary(
        count: 0,
        first: null,
        last: null,
        min: null,
        max: null,
        firstQuarterMedian: null,
        lastQuarterMedian: null,
        slopePerHour: null,
      );
    }
    final values = [for (final (_, v) in points) v];
    final settled = [
      for (final point in points)
        if (point.$1 >= warmUp) point,
    ];
    final use = settled.length >= 4 ? settled : points;
    final quarter = math.max(1, use.length ~/ 4);
    double median(List<Point> part) {
      final sorted = [for (final (_, v) in part) v]..sort();
      return sorted[sorted.length ~/ 2];
    }

    return SeriesSummary(
      count: points.length,
      first: values.first,
      last: values.last,
      min: values.reduce(math.min),
      max: values.reduce(math.max),
      firstQuarterMedian: median(use.sublist(0, quarter)),
      lastQuarterMedian: median(use.sublist(use.length - quarter)),
      slopePerHour: _slopePerHour(use),
    );
  }

  /// Growth from the first quarter to the last, as a fraction of the first.
  double? get growth {
    final from = firstQuarterMedian;
    final to = lastQuarterMedian;
    if (from == null || to == null || from == 0) return null;
    return (to - from) / from;
  }

  Map<String, Object?> toJson() => {
    'count': count,
    'first': first,
    'last': last,
    'min': min,
    'max': max,
    'firstQuarterMedian': firstQuarterMedian,
    'lastQuarterMedian': lastQuarterMedian,
    'slopePerHour': slopePerHour,
    'growth': growth,
  };

  static double? _slopePerHour(List<Point> points) {
    if (points.length < 2) return null;
    final n = points.length;
    var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    for (final (x, y) in points) {
      sx += x;
      sy += y;
      sxx += x * x;
      sxy += x * y;
    }
    final denominator = n * sxx - sx * sx;
    if (denominator == 0) return null;
    final perSecond = (n * sxy - sx * sy) / denominator;
    return perSecond * 3600;
  }
}

/// [bytes] as `12.3 MB`.
String megabytes(num? bytes) =>
    bytes == null ? '—' : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
