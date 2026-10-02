import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/harness.dart';

/// `client.*` (RestTransport + SyncEngine on the generic table) and `feed.*`
/// (the live feed over `/ws` and socket.io).
void main() {
  group('client.push', () {
    test('PASS: pushed, on the server, re-based', () async {
      expect(
        await checkWith('client.push'),
        passes(['pushed 3', 'carries the server\'s version']),
      );
    });
    test(
      'FAIL: answers without the record leave the rows unversioned',
      () async {
        expect(
          await checkWith('client.push', {Fault.createAnswersOk}),
          fails(['did not give it the server\'s version']),
        );
      },
    );
  });

  group('client.conflict', () {
    test('PASS: the 409, then the force push', () async {
      expect(
        await checkWith('client.conflict'),
        passes(['conflicts 1 (1 resolved)', 'this device\'s change']),
      );
    });
    test('FAIL: the stale push applied, no conflict — its curl is the '
        'engine\'s PUT', () async {
      final result = await checkWith('client.conflict', {Fault.staleApplied});
      expect(result, fails(['met no conflict']));
      expect(result.decisive?.method, 'PUT');
      expect(result.decisive?.requestBody, contains('_baseUpdatedAt'));
      expect(result.decisive?.status, 200);
    });
    test('FAIL: the force push refused', () async {
      expect(
        await checkWith('client.conflict', {Fault.forceRefused}),
        fails(['not resolved']),
      );
    });
  });

  group('client.tombstone', () {
    test('PASS: the tombstone stored', () async {
      expect(
        await checkWith('client.tombstone'),
        passes(['stored the tombstone', 'CacheUpdateEvent.deletes 1']),
      );
    });
    test('FAIL: tombstones never paged', () async {
      expect(
        await checkWith('client.tombstone', {Fault.tombstonesHidden}),
        fails(['without deleted_at']),
      );
    });
  });

  group('client.paged-pull', () {
    test('PASS: 25 rows, 7 a page', () async {
      expect(
        await checkWith('client.paged-pull'),
        passes(['pulled 25', '4 page(s)', 'Every row is here']),
      );
    });
    test('FAIL: an offset token skips rows', () async {
      expect(
        await checkWith('client.paged-pull', {Fault.offsetToken}),
        fails(['Not here']),
      );
    });
  });

  group('client.batch-push', () {
    test('PASS: 25 rows in 3 POST /batch', () async {
      expect(
        await checkWith('client.batch-push'),
        passes(['pushed 25', 'in 3 POST /batch']),
      );
    });
    test('SKIP: no POST /batch', () async {
      expect(
        await checkWith('client.batch-push', {Fault.noBatch}),
        skips(['has no POST /batch']),
      );
    });
    test('FAIL: results without statusCode', () async {
      expect(
        await checkWith('client.batch-push', {Fault.batchWithoutStatusCode}),
        fails(['pushed 0']),
      );
    });
  });

  group('client.full-resync', () {
    test('PASS: the rows as the server has them', () async {
      expect(
        await checkWith('client.full-resync'),
        passes(['the deleted one as a tombstone']),
      );
    });
    test('FAIL: the deleted row left live', () async {
      expect(
        await checkWith('client.full-resync', {Fault.tombstonesHidden}),
        fails(['still there without deleted_at']),
      );
    });
  });

  for (final feed in [FeedKind.ws, FeedKind.socketio]) {
    group('feed over ${feed.name}', () {
      test('SKIP without --feed', () async {
        expect(await checkWith('feed.wake'), skips(['No live feed']));
      });
      test('PASS: refused readably; a write wakes within a second', () async {
        expect(
          await checkWith('feed.refuse', {}, feed),
          passes(['read as a refusal']),
        );
        expect(
          await checkWith('feed.wake', {}, feed),
          passes(['naming the record and the device']),
        );
      });
      test('FAIL: any token taken', () async {
        expect(
          await checkWith('feed.refuse', {Fault.feedAcceptsAnyToken}, feed),
          fails(['takes any token']),
        );
      });
      test('FAIL: no wake', () async {
        expect(
          await checkWith('feed.wake', {Fault.feedNoWake}, feed),
          fails(['no wake for "todos"']),
        );
      });
    });
  }

  test(
    'FAIL: /ws refuses with 1000, which reads as a lost connection',
    () async {
      expect(
        await checkWith('feed.refuse', {
          Fault.feedRefusesWith1000,
        }, FeedKind.ws),
        fails(['closed with 1000', 'lost connection']),
      );
    },
  );
}
