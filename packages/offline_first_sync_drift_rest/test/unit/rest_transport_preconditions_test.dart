// K2-17: a server that checks versions with HTTP preconditions answers a
// stale write `412 Precondition Failed`, or `428 Precondition Required`
// when the precondition is missing. They are conflicts like a `409` — one
// classifier reads the status of a push, a delete and a batch item alike —
// and `If-Match` carries the base version when `sendIfMatch` is on.
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

const _current = {
  'id': 'id-1',
  'title': 'theirs',
  'updated_at': '2026-01-03T00:00:00.000Z',
};

void main() {
  final base = DateTime.utc(2026, 1, 2, 3, 4, 5, 6);

  UpsertOp upsert({DateTime? baseUpdatedAt}) => UpsertOp(
    opId: 'op-1',
    kind: 'todos',
    id: 'id-1',
    localTimestamp: DateTime.utc(2026),
    payloadJson: const {'id': 'id-1', 'title': 'mine'},
    baseUpdatedAt: baseUpdatedAt,
  );

  DeleteOp delete({DateTime? baseUpdatedAt}) => DeleteOp(
    opId: 'op-1',
    kind: 'todos',
    id: 'id-1',
    localTimestamp: DateTime.utc(2026),
    baseUpdatedAt: baseUpdatedAt,
  );

  /// A transport whose every request is answered by [answer]; the requests
  /// it sent.
  (RestTransport, List<http.BaseRequest>) transport(
    http.Response Function(http.BaseRequest request) answer, {
    bool sendIfMatch = false,
    bool sendIfNoneMatch = true,
    bool enableBatch = false,
  }) {
    final requests = <http.BaseRequest>[];
    final client = MockClient((request) async {
      requests.add(request);
      return answer(request);
    });
    return (
      RestTransport(
        base: Uri.parse('https://api.example.com'),
        token: () async => 'Bearer t',
        client: client,
        maxRetries: 0,
        sendIfMatch: sendIfMatch,
        sendIfNoneMatch: sendIfNoneMatch,
        enableBatch: enableBatch,
      ),
      requests,
    );
  }

  group('a precondition that failed is a conflict', () {
    for (final status in [409, 412, 428]) {
      test('$status for an upsert', () async {
        final (t, _) = transport(
          (_) => http.Response(jsonEncode({'current': _current}), status),
        );

        final result = (await t.push([upsert(baseUpdatedAt: base)]))
            .results
            .single
            .result;

        expect(result, isA<PushConflict>());
        expect((result as PushConflict).serverData['title'], 'theirs');
      });

      test('$status for a delete', () async {
        final (t, _) = transport(
          (_) => http.Response(jsonEncode({'current': _current}), status),
        );

        final result = (await t.push([delete(baseUpdatedAt: base)]))
            .results
            .single
            .result;

        expect(result, isA<PushConflict>());
      });

      test('$status for a batch item', () async {
        final (t, _) = transport(
          (_) => http.Response(
            jsonEncode({
              'results': [
                {
                  'opId': 'op-1',
                  'statusCode': status,
                  'error': {'current': _current},
                },
              ],
            }),
            200,
          ),
          enableBatch: true,
        );

        final result = (await t.push([upsert(baseUpdatedAt: base)]))
            .results
            .single
            .result;

        expect(result, isA<PushConflict>());
      });
    }

    test('without the server\'s record it is an error of that op, as a 409 '
        'without one is', () async {
      final (t, _) = transport((_) => http.Response('', 412));

      final result = (await t.push([upsert(baseUpdatedAt: base)]))
          .results
          .single
          .result;

      final error = (result as PushError).error;
      expect(
        error,
        isA<TransportException>().having((e) => e.statusCode, 'status', 412),
      );
      expect(SyncErrorInfo.fromError(error).isEnvironmental, isFalse);
    });
  });

  group('a delete answered with any 2xx is done', () {
    for (final status in [200, 202, 204]) {
      test('$status', () async {
        final (t, _) = transport((_) => http.Response('', status));

        final result = (await t.push([delete()])).results.single.result;

        expect(result, isA<PushSuccess>());
      });
    }
  });

  group('If-Match', () {
    test('is not sent unless asked for', () async {
      final (t, requests) = transport((_) => http.Response('', 204));

      await t.push([upsert(baseUpdatedAt: base), delete(baseUpdatedAt: base)]);

      for (final request in requests) {
        expect(
          request.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('if-match')),
        );
      }
    });

    test('carries the base version of an upsert and of a delete', () async {
      final (t, requests) = transport(
        (_) => http.Response('', 204),
        sendIfMatch: true,
      );

      await t.push([upsert(baseUpdatedAt: base)]);
      await t.push([delete(baseUpdatedAt: base)]);

      for (final request in requests) {
        expect(request.headers['If-Match'], '"${base.toIso8601String()}"');
      }
    });

    test('is not sent without a base version, nor with a force push', () async {
      final (t, requests) = transport(
        (_) => http.Response('', 204),
        sendIfMatch: true,
      );

      await t.push([upsert()]);
      await t.forcePush(upsert(baseUpdatedAt: base));
      await t.forcePush(delete(baseUpdatedAt: base));

      for (final request in requests) {
        expect(request.headers['If-Match'], isNull);
      }
    });
  });

  // F-5 of the edge-case round (2026-10-02): a creation carried no version,
  // so one id created on two devices — an id made from the date, a natural
  // key — was a silent overwrite of the first. It says what it is now.
  group('If-None-Match on a creation', () {
    test('a creation — an upsert without a base version — carries '
        'If-None-Match: *', () async {
      final (t, requests) = transport(
        (_) => http.Response(jsonEncode(_current), 200),
      );

      await t.push([upsert()]);

      expect(requests.single.method, 'PUT');
      expect(requests.single.headers['If-None-Match'], '*');
    });

    test('an edit — an upsert with a base — does not, nor does it with '
        'sendIfMatch on', () async {
      for (final sendIfMatch in [false, true]) {
        final (t, requests) = transport(
          (_) => http.Response(jsonEncode(_current), 200),
          sendIfMatch: sendIfMatch,
        );

        await t.push([upsert(baseUpdatedAt: base)]);

        expect(requests.single.headers['If-None-Match'], isNull);
      }
    });

    test('nor a force push, a delete, a POST without an id or a batch '
        'request', () async {
      final (t, requests) = transport((request) {
        if (request.url.path == '/batch') {
          return http.Response(
            jsonEncode({
              'results': [
                {'opId': 'op-1', 'statusCode': 200},
              ],
            }),
            200,
          );
        }
        return http.Response('', 204);
      });
      final (batch, batchRequests) = transport(
        (_) => http.Response(
          jsonEncode({
            'results': [
              {'opId': 'op-1', 'statusCode': 200},
            ],
          }),
          200,
        ),
        enableBatch: true,
      );

      await t.forcePush(upsert());
      await t.push([delete()]);
      await t.push([
        UpsertOp(
          opId: 'op-2',
          kind: 'todos',
          id: '',
          localTimestamp: DateTime.utc(2026),
          payloadJson: const {'title': 'new'},
        ),
      ]);
      await batch.push([upsert()]);

      expect([for (final r in requests) r.method], ['PUT', 'DELETE', 'POST']);
      for (final request in [...requests, ...batchRequests]) {
        expect(
          request.headers['If-None-Match'],
          isNull,
          reason: '${request.method} ${request.url}',
        );
      }
    });

    test('is not sent with sendIfNoneMatch: false', () async {
      final (t, requests) = transport(
        (_) => http.Response(jsonEncode(_current), 200),
        sendIfNoneMatch: false,
      );

      await t.push([upsert()]);

      expect(requests.single.headers['If-None-Match'], isNull);
    });

    for (final status in [409, 412]) {
      test('a creation answered $status with the record the server holds is '
          'a conflict over that record', () async {
        final (t, _) = transport(
          (_) => http.Response(
            jsonEncode({'error': 'conflict', 'current': _current}),
            status,
          ),
        );

        final result = (await t.push([upsert()])).results.single.result;

        expect(
          result,
          isA<PushConflict>().having(
            (c) => c.serverData,
            'serverData',
            _current,
          ),
        );
      });
    }
  });
}
