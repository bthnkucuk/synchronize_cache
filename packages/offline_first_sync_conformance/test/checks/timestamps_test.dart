import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/harness.dart';

/// `device.id` and `timestamps.*`.
void main() {
  group('device.id', () {
    test('PASS: X-Device-Id comes back as device_id', () async {
      expect(await checkWith('device.id'), passes(['device_id "conformance"']));
    });
    test('SKIP: the server keeps no device', () async {
      expect(
        await checkWith('device.id', {Fault.deviceIgnored}),
        skips(['carries no device_id']),
      );
    });
    test('FAIL: a device_id that is not the header', () async {
      expect(
        await checkWith('device.id', {Fault.deviceWrong}),
        fails(['"server"']),
      );
    });
  });

  group('timestamps.format', () {
    test('PASS: Z everywhere', () async {
      expect(
        await checkWith('timestamps.format'),
        passes(['each parses, with Z or an offset']),
      );
    });
    test('PASS, said: UTC without a zone', () async {
      expect(
        await checkWith('timestamps.format', {Fault.timestampsZoneless}),
        passes(['carry no zone', 'say it with a Z']),
      );
    });
    test('FAIL: local time without a zone', () async {
      expect(
        await checkWith('timestamps.format', {Fault.timestampsLocal}),
        fails(['180 minutes off', 'writes its local time']),
      );
    });
    test('PASS, said: integers, milliseconds since the epoch', () async {
      expect(
        await checkWith('timestamps.format', {Fault.timestampsNumbers}),
        passes(['integers: milliseconds since the epoch', 'ISO 8601 text']),
      );
    });
  });

  group('timestamps.precision', () {
    test('PASS: milliseconds', () async {
      expect(
        await checkWith('timestamps.precision'),
        passes(['Versions carry milliseconds']),
      );
    });
    test('PASS: microseconds, compared at milliseconds', () async {
      expect(
        await checkWith('timestamps.precision', {
          Fault.microsecondVersions,
          Fault.microsecondsComparedAtMs,
        }),
        passes(['6 fraction digits', 'compares at millisecond precision']),
      );
    });
    test('FAIL: microseconds, compared exactly', () async {
      expect(
        await checkWith('timestamps.precision', {Fault.microsecondVersions}),
        fails(['6 fraction digits', 'answered 409']),
      );
    });
  });

  group('timestamps.versions', () {
    test('PASS: six later versions', () async {
      expect(
        await checkWith('timestamps.versions'),
        passes(['six later versions']),
      );
    });
    test('PASS: integer milliseconds since the epoch', () async {
      expect(
        await checkWith('timestamps.versions', {Fault.timestampsNumbers}),
        passes(['to the millisecond']),
      );
    });
    test(
      'FAIL: whole seconds — later each time, but no milliseconds',
      () async {
        expect(
          await checkWith('timestamps.versions', {Fault.secondsPrecision}),
          fails([
            'no version keeps milliseconds',
            'Keep milliseconds at least',
          ]),
        );
      },
    );
    test('PASS, said: six fraction digits', () async {
      expect(
        await checkWith('timestamps.versions', {Fault.microsecondVersions}),
        passes(['to the 6-digit fraction']),
      );
    });
    test(
      'FAIL: two writes of a record in one second share a version',
      () async {
        expect(
          await checkWith('timestamps.versions', {Fault.sameVersionTwice}),
          fails(['write 2 got', 'without a conflict']),
        );
      },
    );
  });

  group('timestamps.commit-order', () {
    test(
      'PASS: every row of a burst reaches a client paging meanwhile',
      () async {
        expect(
          await checkWith('timestamps.commit-order'),
          passes(['Every row reached it']),
        );
      },
    );
    test('FAIL: writes stamped early and committed late', () async {
      expect(
        await checkWith('timestamps.commit-order', {Fault.lateCommit}),
        fails(['never reached it', 'behind the cursor']),
      );
    });
  });
}
