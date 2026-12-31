import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/harness.dart';

/// `health`, `auth.401`, `upsert.*`, `fetch.*`, `delete.*`: each PASSes
/// against the fake server, and FAILs (or SKIPs) against the fault that
/// breaks what it checks.
void main() {
  group('health', () {
    test('PASS: 200', () async {
      expect(await checkWith('health'), passes(['answered 200']));
    });
    test('SKIP: no /health', () async {
      expect(
        await checkWith('health', {Fault.noHealth}),
        skips(['no GET /health']),
      );
    });
    test('FAIL: a 500', () async {
      expect(await checkWith('health', {Fault.health500}), fails(['500']));
    });
  });

  group('auth.401', () {
    test('PASS: 401 three times, nothing stored', () async {
      expect(await checkWith('auth.401'), passes(['401 each']));
    });
    test('FAIL: any token is taken — and the write stored', () async {
      expect(
        await checkWith('auth.401', {Fault.anyToken}),
        fails(['was accepted', 'was stored']),
      );
    });
    test('FAIL: a 403 for an unknown token', () async {
      final result = await checkWith('auth.401', {Fault.forbiddenFor401});
      expect(result, fails(['answered 403', 'never renews']));
      expect(result.decisive?.status, 403);
    });
  });

  group('upsert.create', () {
    test('PASS: the record, and a pull brings it; a second creation of the '
        'id is said', () async {
      expect(
        await checkWith('upsert.create'),
        passes([
          'answered 201 with the record',
          'a pull brings it',
          'A second creation of that id (a PUT without _baseUpdatedAt) was '
              'applied (200): the last creation wins.',
        ]),
      );
    });
    test('FAIL: {"ok": true} instead of the record', () async {
      expect(
        await checkWith('upsert.create', {Fault.createAnswersOk}),
        fails(['not the record', 'without a version']),
      );
    });
  });

  group('fetch.record', () {
    test('PASS: the record at its version; 404 for an unknown id', () async {
      expect(await checkWith('fetch.record'), passes(['an unknown id 404']));
    });
    test('FAIL: an unknown id answered 200', () async {
      expect(
        await checkWith('fetch.record', {Fault.fetchMissing200}),
        fails(['not 404', 'dropStuckOperations()']),
      );
    });
  });

  group('fetch.encoded-id', () {
    test('PASS: the id comes back as it was', () async {
      expect(
        await checkWith('fetch.encoded-id'),
        passes(['key%20a+b:%C3%A7', 'came back as it was']),
      );
    });
    test('FAIL: the id kept percent-encoded', () async {
      expect(
        await checkWith('fetch.encoded-id', {Fault.idsNotDecoded}),
        fails(['key%20a+b:%C3%A7']),
      );
    });
  });

  group('upsert.fresh-base', () {
    test('PASS: the base the client writes back is accepted', () async {
      expect(await checkWith('upsert.fresh-base'), passes(['answered 200']));
    });
    test('FAIL: versions compared as strings (+00:00 against .000Z)', () async {
      expect(
        await checkWith('upsert.fresh-base', {Fault.versionsAsStrings}),
        fails(['409', 'compares the two as strings']),
      );
    });
  });

  group('upsert.stale-base', () {
    test('PASS: 409 with the record, nothing applied', () async {
      expect(
        await checkWith('upsert.stale-base'),
        passes(['409 with the record', 'Nothing was applied']),
      );
    });
    test('FAIL: the stale write applied', () async {
      expect(
        await checkWith('upsert.stale-base', {Fault.staleApplied}),
        fails(['was applied', 'a version the server never had']),
      );
    });
    test('FAIL: a 409 without the record', () async {
      expect(
        await checkWith('upsert.stale-base', {Fault.conflictWithoutRecord}),
        fails(['carries no record']),
      );
    });
  });

  group('upsert.force', () {
    test('PASS: the force push, under its own key, is applied', () async {
      expect(
        await checkWith('upsert.force'),
        passes([':force:', 'is what the server holds']),
      );
    });
    test('FAIL: X-Force-Update refused', () async {
      expect(
        await checkWith('upsert.force', {Fault.forceRefused}),
        fails(['answered 409']),
      );
    });
    test('FAIL: the key cut at its colon replays the 409', () async {
      expect(
        await checkWith('upsert.force', {Fault.keysCutAtColon}),
        fails(['answered 409']),
      );
    });
    test('SKIP: no conflict to resolve', () async {
      expect(
        await checkWith('upsert.force', {Fault.staleApplied}),
        skips(['was not a conflict']),
      );
    });
  });

  group('upsert.unreadable-base', () {
    test('PASS: "not-a-date", 12345 and a DELETE\'s "not-a-date": 400 each, '
        'nothing changed', () async {
      expect(
        await checkWith('upsert.unreadable-base'),
        passes([
          'PUT with _baseUpdatedAt "not-a-date": 400',
          'PUT with _baseUpdatedAt 12345 (a number): 400',
          'DELETE ?_baseUpdatedAt=not-a-date: 400',
          'the record is as it was',
        ]),
      );
    });
    test('FAIL: an unreadable base taken for none — the demo backend\'s '
        'first answer', () async {
      final result = await checkWith('upsert.unreadable-base', {
        Fault.unreadableBaseApplied,
      });
      expect(
        result,
        fails([
          'a PUT with _baseUpdatedAt "not-a-date" was applied (200), as if no '
              'base had been sent',
          'a PUT with _baseUpdatedAt 12345 (a number) was applied',
          'a DELETE with ?_baseUpdatedAt=not-a-date was applied (204)',
        ]),
      );
      expect(result.decisive?.method, 'PUT');
    });
  });

  group('delete.tombstone', () {
    test('PASS: a tombstone pages out from the record\'s position', () async {
      expect(
        await checkWith('delete.tombstone'),
        passes(['answered 204', 'with deleted_at']),
      );
    });
    test('FAIL: deleted for good', () async {
      expect(
        await checkWith('delete.tombstone', {Fault.hardDelete}),
        fails(['deleted for good']),
      );
    });
    test('FAIL: deleted_at set, updated_at left', () async {
      expect(
        await checkWith('delete.tombstone', {Fault.deleteKeepsVersion}),
        fails(['left updated_at', 'never pulls the tombstone']),
      );
    });
  });

  group('delete.stale-base', () {
    test('PASS: 409 with the record, not deleted', () async {
      expect(
        await checkWith('delete.stale-base'),
        passes(['409 with the record', 'not deleted']),
      );
    });
    test('FAIL: the base in the query is ignored', () async {
      expect(
        await checkWith('delete.stale-base', {Fault.deleteIgnoresBase}),
        fails(['answered 204', 'thrown away']),
      );
    });
  });

  group('delete.force', () {
    test('PASS: deleted under {opId}:force:<sha256 of empty body>', () async {
      expect(
        await checkWith('delete.force'),
        passes([
          ':force:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        ]),
      );
    });
    test('FAIL: X-Force-Delete refused', () async {
      expect(
        await checkWith('delete.force', {Fault.forceDeleteRefused}),
        fails(['answered 409']),
      );
    });
    test('SKIP: no conflict to resolve', () async {
      expect(
        await checkWith('delete.force', {Fault.deleteIgnoresBase}),
        skips(['was not a conflict']),
      );
    });
  });

  group('delete.missing', () {
    test('PASS: 404', () async {
      expect(await checkWith('delete.missing'), passes(['answered 404']));
    });
    test('FAIL: 410 Gone', () async {
      expect(
        await checkWith('delete.missing', {Fault.missingDelete410}),
        fails(['410', 'stuck']),
      );
    });
  });

  test('a check whose set-up fails is a SKIP that says why', () async {
    final result = await checkWith('fetch.record', {Fault.createAnswersOk});
    expect(result, skips(['Could not set up', 'PUT of a new record']));
    expect(result.outcome, Outcome.skip);
  });
}
