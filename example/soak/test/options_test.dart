import 'package:soak/src/orchestrator/options.dart';
import 'package:test/test.dart';

void main() {
  test('the defaults are a smoke of two devices for a minute', () {
    final options = SoakOptions.parse(const []);
    expect(options.scenario, 'soak');
    expect(options.devices, 2);
    expect(options.minutes, const Duration(minutes: 1));
    expect(options.kinds, ['todos']);
    expect(options.writesPerSecond, 1);
    expect(options.editEvery, const Duration(seconds: 5));
    expect(options.autoSync, const Duration(seconds: 5));
    expect(options.feed, 'ws');
    expect(options.faults, isNull);
    expect(options.checkEvery, isNull);
  });

  test('the command line of the brief', () {
    final options = SoakOptions.parse(const [
      '--devices', '4', '--kinds', '3', '--rows', '100000', //
      '--minutes', '30', '--rate', '1/s', '--feed', 'ws', //
      '--backend', 'auto', '--report', 'out',
    ]);
    expect(options.devices, 4);
    expect(options.kinds, ['todos', 'notes', 'tags']);
    expect(options.rows, 100000);
    expect(options.minutes, const Duration(minutes: 30));
    expect(options.report, 'out');
    // A soak seeds the server only when told how many rows.
    expect(options.rowsGiven, isTrue);
    expect(SoakOptions.parse(const []).rowsGiven, isFalse);
  });

  test('a scenario is the first word', () {
    final options = SoakOptions.parse(const ['push', '--rows', '10']);
    expect(options.scenario, 'push');
    expect(options.rows, 10);
    expect(() => SoakOptions.parse(const ['nope']), throwsFormatException);
  });

  test('rates, durations and fault windows', () {
    expect(SoakOptions.parse(const ['--rate', '20/s']).writesPerSecond, 20);
    expect(SoakOptions.parse(const ['--rate', '30/m']).writesPerSecond, 0.5);
    expect(parseDuration('500ms'), const Duration(milliseconds: 500));
    expect(parseDuration('1m30s'), const Duration(seconds: 90));
    expect(parseDuration('2h'), const Duration(hours: 2));
    expect(parseDuration('off'), isNull);
    expect(SoakOptions.parse(const ['--faults', '15m:60s']).faults, (
      const Duration(minutes: 15),
      const Duration(seconds: 60),
    ));
    expect(SoakOptions.parse(const ['--kinds', 'notes,readings']).kinds, [
      'notes',
      'readings',
    ]);
  });

  test('what a run cannot use fails before anything starts', () {
    expect(
      () => SoakOptions.parse(const ['--rate', 'fast']),
      throwsFormatException,
    );
    expect(
      () => SoakOptions.parse(const ['--minutes', '0']),
      throwsFormatException,
    );
    expect(
      () => SoakOptions.parse(const ['--sample', '5 s']),
      throwsFormatException,
    );
    expect(
      () => SoakOptions.parse(const ['--kinds', 'cats']),
      throwsFormatException,
    );
    expect(
      () => SoakOptions.parse(const ['--faults', '15m']),
      throwsFormatException,
    );
  });
}
