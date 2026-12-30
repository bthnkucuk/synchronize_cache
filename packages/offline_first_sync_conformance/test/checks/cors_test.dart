import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/harness.dart';

/// `cors.*`, `retry-after`, `if-match`.
void main() {
  final hook = ThrottleHook.parse('POST /hook/throttle');

  group('cors.preflight', () {
    test('PASS', () async {
      expect(await checkWith('cors.preflight'), passes(['answered 204']));
    });
    test('SKIP: no CORS at all', () async {
      expect(
        await checkWith('cors.preflight', {Fault.noCors}),
        skips(['sends no CORS headers']),
      );
    });
    test('FAIL: X-Idempotency-Key not allowed', () async {
      expect(
        await checkWith('cors.preflight', {Fault.corsWithoutIdempotencyHeader}),
        fails(['lacks X-Idempotency-Key']),
      );
    });
    test('FAIL: If-None-Match not allowed', () async {
      expect(
        await checkWith('cors.preflight', {Fault.corsWithoutIfNoneMatch}),
        fails(['lacks If-None-Match']),
      );
    });
    test('FAIL: "*" does not cover Authorization', () async {
      expect(
        await checkWith('cors.preflight', {Fault.corsWildcardHeaders}),
        fails(['lacks Authorization', 'does not cover Authorization']),
      );
    });
  });

  group('cors.expose', () {
    test('PASS', () async {
      expect(
        await checkWith('cors.expose'),
        passes(['Retry-After, Date and ETag readable']),
      );
    });
    test('SKIP: no CORS at all', () async {
      expect(
        await checkWith('cors.expose', {Fault.noCors}),
        skips(['sends no CORS headers']),
      );
    });
    test('FAIL: Date and ETag not exposed', () async {
      expect(
        await checkWith('cors.expose', {Fault.exposeWithoutDateEtag}),
        fails(['lacks Date, ETag']),
      );
    });
  });

  group('cors.errors', () {
    test('PASS', () async {
      expect(
        await checkWith('cors.errors'),
        passes(['the 401 of an unknown token and the 409']),
      );
    });
    test('SKIP: no CORS at all', () async {
      expect(
        await checkWith('cors.errors', {Fault.noCors}),
        skips(['sends no CORS headers']),
      );
    });
    test('FAIL: CORS on successes only', () async {
      expect(
        await checkWith('cors.errors', {Fault.corsOnlyOnSuccess}),
        fails([
          'the 401 carries no Access-Control-Allow-Origin',
          'the 409 carries no',
        ]),
      );
    });
  });

  group('retry-after', () {
    test('SKIP without a hook, saying how the demo provokes one', () async {
      expect(
        await checkWith('retry-after'),
        skips(['--throttle', 'POST /simulate/throttle']),
      );
    });
    test('PASS: seconds', () async {
      expect(
        await checkWith('retry-after', {}, FeedKind.none, hook),
        passes(['Retry-After: 1 (seconds)', 'answered 200']),
      );
    });
    test('PASS: an IMF-fixdate', () async {
      expect(
        await checkWith(
          'retry-after',
          {Fault.retryAfterDate},
          FeedKind.none,
          hook,
        ),
        passes(['an IMF-fixdate, measured from the answer\'s Date']),
      );
    });
    test('FAIL: no Retry-After', () async {
      expect(
        await checkWith(
          'retry-after',
          {Fault.retryAfterMissing},
          FeedKind.none,
          hook,
        ),
        fails(['says no Retry-After']),
      );
    });
    test('FAIL: a value the client cannot read', () async {
      expect(
        await checkWith(
          'retry-after',
          {Fault.retryAfterGarbage},
          FeedKind.none,
          hook,
        ),
        fails(['"soon"', 'neither seconds nor an IMF-fixdate']),
      );
    });
    test('SKIP: the hook answers 404', () async {
      expect(
        await checkWith(
          'retry-after',
          {},
          FeedKind.none,
          ThrottleHook.parse('POST /no/such/hook'),
        ),
        skips(['answered 405']),
      );
    });
  });

  group('if-match', () {
    test('SKIP: the server does not check If-Match', () async {
      final server = await fakeServer();
      final report = await runAgainst(server, only: {'if-match'});
      expect(report.results.single, skips(['does not check If-Match']));
      expect(report.advice, [contains('sendIfMatch: false')]);
    });
    test('PASS: checked, and the client\'s form taken', () async {
      expect(
        await checkWith('if-match', {Fault.ifMatchChecked}),
        passes(['The server checks If-Match', 'answered 412']),
      );
    });
    test('FAIL: entity tags of its own refuse the client\'s', () async {
      expect(
        await checkWith('if-match', {Fault.ifMatchOwnTags}),
        fails(['answered 412', 'every write of such a client']),
      );
    });
    test('FAIL: a 412 without the record', () async {
      expect(
        await checkWith('if-match', {Fault.ifMatchWithoutRecord}),
        fails(['without the record']),
      );
    });
  });
}
