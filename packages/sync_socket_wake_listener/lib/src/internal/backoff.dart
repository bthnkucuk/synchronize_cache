import 'dart:math' as math;

/// Exponential backoff with jitter: [min], twice that, four times … capped
/// at [max], each spread by ±[randomizationFactor] — socket.io's formula,
/// so the retries the listener owns look like the ones socket.io owns.
final class Backoff {
  Backoff({
    required this.min,
    required this.max,
    this.randomizationFactor = 0.5,
    math.Random? random,
  }) : _random = random ?? math.Random();

  final Duration min;
  final Duration max;

  /// 0 turns the jitter off.
  final double randomizationFactor;

  final math.Random _random;
  int _attempts = 0;

  /// How many delays were handed out since the last [reset].
  int get attempts => _attempts;

  /// The delay before the next attempt.
  Duration next() {
    // Capped before it is spread, so the exponent cannot overflow a delay.
    final exponent = math.min(_attempts++, 30);
    var micros = math.min(
      min.inMicroseconds * math.pow(2, exponent),
      max.inMicroseconds.toDouble(),
    );
    if (randomizationFactor > 0) {
      micros += micros * randomizationFactor * (2 * _random.nextDouble() - 1);
    }
    return Duration(
      microseconds: micros.clamp(0, max.inMicroseconds.toDouble()).round(),
    );
  }

  /// Back to [min]: the last connection held.
  void reset() => _attempts = 0;
}
