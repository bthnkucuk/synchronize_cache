import 'package:soak/src/stats.dart';
import 'package:test/test.dart';

void main() {
  group('percentile', () {
    test('nearest rank', () {
      final values = [for (var i = 1; i <= 100; i++) i];
      expect(percentile(values, 50), 50);
      expect(percentile(values, 95), 95);
      expect(percentile(values, 100), 100);
      expect(percentile([7], 99), 7);
    });

    test('none of nothing', () => expect(percentile(const [], 50), isNull));
  });

  group('SeriesSummary', () {
    test('a flat series has no slope and no growth', () {
      final summary = SeriesSummary.of([
        for (var t = 0; t < 100; t++) (t.toDouble(), 10.0),
      ]);
      expect(summary.slopePerHour, closeTo(0, 1e-9));
      expect(summary.growth, 0);
      expect(summary.first, 10);
      expect(summary.max, 10);
    });

    test('a series that grows by one a second grows by 3600 an hour', () {
      final summary = SeriesSummary.of([
        for (var t = 0; t < 100; t++) (t.toDouble(), t.toDouble()),
      ]);
      expect(summary.slopePerHour, closeTo(3600, 1e-6));
      expect(summary.firstQuarterMedian, 12);
      expect(summary.lastQuarterMedian, 87);
    });

    test('the warm-up is left out of the quarters and the slope', () {
      // A jump at the start, flat afterwards: no growth once warm.
      final summary = SeriesSummary.of([
        for (var t = 0; t < 10; t++) (t.toDouble(), t * 10.0),
        for (var t = 10; t < 100; t++) (t.toDouble(), 100.0),
      ], warmUp: 10);
      expect(summary.slopePerHour, closeTo(0, 1e-9));
      expect(summary.growth, 0);
      expect(summary.min, 0);
    });

    test('nothing to summarise', () {
      final summary = SeriesSummary.of(const []);
      expect(summary.count, 0);
      expect(summary.growth, isNull);
    });
  });

  test('Latencies', () {
    final latencies = Latencies.of([5, 1, 3, 2, 4]);
    expect(latencies.toJson(), {
      'count': 5,
      'p50': 3,
      'p95': 5,
      'p99': 5,
      'max': 5,
    });
    expect(latencies.cell, '3.0 / 5.0 / 5.0 ms (5)');
    expect(Latencies.of(const []).cell, '—');
  });
}
