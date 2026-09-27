// The `X-Idempotency-Key` of every request RestTransport sends.
//
// A force push used to carry the key of the request that had just been
// rejected. A server that stores its answers by key — as the IETF
// Idempotency-Key draft and Stripe do, 409s included — answered it with the
// stored 409: the conflict could never be resolved, and every sync sent the
// same requests again without an event saying so.
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

void main() {
  /// A transport whose every request is answered by the next of [statuses]
  /// (the last one from then on), and the keys it sent, in order.
  (RestTransport, List<String?>) recording({
    List<int> statuses = const [200],
    int maxRetries = 0,
  }) {
    final keys = <String?>[];
    final client = MockClient((req) async {
      keys.add(req.headers['X-Idempotency-Key']);
      final status = statuses[(keys.length - 1).clamp(0, statuses.length - 1)];
      return http.Response(status == 204 ? '' : '{"id": "id-1"}', status);
    });
    final transport = RestTransport(
      base: Uri.parse('https://api.example.com'),
      token: () async => 'Bearer test-token',
      client: client,
      backoffMin: const Duration(milliseconds: 1),
      backoffMax: const Duration(milliseconds: 2),
      maxRetries: maxRetries,
    );
    return (transport, keys);
  }

  UpsertOp upsert([Map<String, Object?> payload = const {'title': 'T'}]) =>
      UpsertOp(
        opId: 'op-1',
        kind: 'todos',
        id: 'id-1',
        localTimestamp: DateTime.utc(2026),
        payloadJson: payload,
        baseUpdatedAt: DateTime.utc(2026, 1, 2),
      );

  DeleteOp delete() => DeleteOp(
    opId: 'op-1',
    kind: 'todos',
    id: 'id-1',
    localTimestamp: DateTime.utc(2026),
    baseUpdatedAt: DateTime.utc(2026, 1, 2),
  );

  group('a force push is a request of its own', () {
    test('upsert: its key is not the one the rejected push carried', () async {
      final (transport, keys) = recording();

      await transport.push([upsert()]);
      await transport.forcePush(upsert());

      expect(keys.first, 'op-1');
      expect(keys.last, isNot('op-1'));
      expect(keys.last, startsWith('op-1:force:'));
    });

    test('delete: its key is not the one the rejected push carried', () async {
      final (transport, keys) = recording(statuses: [204]);

      await transport.push([delete()]);
      await transport.forcePush(delete());

      expect(keys.first, 'op-1');
      expect(keys.last, isNot('op-1'));
      expect(keys.last, startsWith('op-1:force:'));
    });

    test('a merge with another body is another request, the same body is '
        'the same request — also for another transport', () async {
      final (first, keys) = recording();
      final (second, keysOfSecond) = recording();

      await first.forcePush(upsert({'title': 'merged once'}));
      await first.forcePush(upsert({'title': 'merged again'}));
      await second.forcePush(upsert({'title': 'merged once'}));

      expect(keys[0], isNot(keys[1]));
      expect(keysOfSecond.single, keys[0]);
    });
  });

  group('a retry keeps the key of its request', () {
    for (final (label, send) in [
      ('push', (RestTransport t) => t.push([upsert()])),
      ('force push', (RestTransport t) => t.forcePush(upsert())),
      ('force delete', (RestTransport t) => t.forcePush(delete())),
    ]) {
      test(label, () async {
        final (transport, keys) = recording(
          statuses: [503, 503, 200],
          maxRetries: 2,
        );

        await send(transport);

        expect(keys, hasLength(3));
        expect(keys.toSet(), hasLength(1));
      });
    }
  });
}
