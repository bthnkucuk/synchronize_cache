import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/harness.dart';

/// `idempotency.*` and `batch.*`: a request sent again under its key, and
/// `POST /batch`.
void main() {
  group('idempotency.replay', () {
    test('PASS: the same answer, one version', () async {
      expect(
        await checkWith('idempotency.replay'),
        passes(['the same version']),
      );
    });
    test('FAIL: no idempotency — the resend meets its own write', () async {
      expect(
        await checkWith('idempotency.replay', {Fault.noIdempotency}),
        fails(['answered 409', 'its own first send']),
      );
    });
  });

  group('idempotency.replay-later', () {
    test('PASS: the answer it got then; the later write kept', () async {
      expect(
        await checkWith('idempotency.replay-later'),
        passes(['the version it made then']),
      );
    });
    test('FAIL: answered with the record as it is now', () async {
      expect(
        await checkWith('idempotency.replay-later', {
          Fault.replayAnswersCurrent,
        }),
        fails(['the record as it is now', 'without a conflict']),
      );
    });
    test('FAIL: no idempotency — a 409', () async {
      expect(
        await checkWith('idempotency.replay-later', {Fault.noIdempotency}),
        fails(['answered 409']),
      );
    });
  });

  group('idempotency.delete-replay', () {
    test('PASS: done', () async {
      expect(
        await checkWith('idempotency.delete-replay'),
        passes(['answered 204']),
      );
    });
    test('FAIL: the resent delete meets its own tombstone', () async {
      expect(
        await checkWith('idempotency.delete-replay', {Fault.noIdempotency}),
        fails(['409', 'a conflict with itself']),
      );
    });
  });

  group('batch.envelope', () {
    test('PASS: a result per op, an integer statusCode', () async {
      expect(
        await checkWith('batch.envelope'),
        passes(['one result each', 'the record in "data"']),
      );
    });
    test('SKIP: no POST /batch', () async {
      expect(
        await checkWith('batch.envelope', {Fault.noBatch}),
        skips(['has no POST /batch', 'enableBatch: false']),
      );
    });
    test('SKIP: the kind is not batched', () async {
      expect(
        await checkWith('batch.envelope', {Fault.batchKindNotServed}),
        skips(['does not batch this kind']),
      );
    });
    test('FAIL: results without statusCode', () async {
      expect(
        await checkWith('batch.envelope', {Fault.batchWithoutStatusCode}),
        fails(['no integer statusCode']),
      );
    });
    test('FAIL: a result missing', () async {
      expect(
        await checkWith('batch.envelope', {Fault.batchDropsResults}),
        fails(['no result for']),
      );
    });
  });

  group('batch.mixed', () {
    test('PASS: 201, 200, 409, 204, 404, and their effects', () async {
      expect(
        await checkWith('batch.mixed'),
        passes(['answered 201, 200, 409, 204, 404']),
      );
    });
    test('FAIL: the stale op applied', () async {
      expect(
        await checkWith('batch.mixed', {Fault.batchAppliesStale}),
        fails(['based on the version before was applied']),
      );
    });
    test('FAIL: a 409 whose error is a string', () async {
      expect(
        await checkWith('batch.mixed', {Fault.batchErrorNotObject}),
        fails(['that is not an object']),
      );
    });
    test('SKIP: no POST /batch', () async {
      expect(
        await checkWith('batch.mixed', {Fault.noBatch}),
        skips(['has no POST /batch']),
      );
    });
  });

  group('batch.replay', () {
    test('PASS: the same answers, nothing twice', () async {
      expect(await checkWith('batch.replay'), passes(['answered as before']));
    });
    test('FAIL: no idempotency — the update meets its own write', () async {
      expect(
        await checkWith('batch.replay', {Fault.noIdempotency}),
        fails(['then 409', 'its own first send']),
      );
    });
  });

  group('batch.size', () {
    test('PASS: 100 ops, 100 results', () async {
      expect(
        await checkWith('batch.size'),
        passes(['100 results, each a 2xx']),
      );
    });
    test('PASS, with a setting: the server takes 50', () async {
      final server = await fakeServer({Fault.batchLimit50});
      final report = await runAgainst(server, only: {'batch.size'});
      expect(
        report.results.single,
        passes(['was refused (413', 'batchSize: 50 at most']),
      );
      expect(report.advice, [contains('RestTransport(batchSize: 50)')]);
    });
    test('FAIL: a result missing of 100', () async {
      expect(
        await checkWith('batch.size', {Fault.batchDropsResults}),
        fails(['answered 99 results']),
      );
    });
  });
}
