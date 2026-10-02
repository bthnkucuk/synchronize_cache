// What RestTransport reports when a push does not go through, and when it
// stops sending the rest of a batch.
//
//  * An HTTP failure used to come back as `http.ClientException('Push failed
//    401')`: the status only existed inside a string, so the engine could not
//    tell an expired token or a server outage from a rejected operation.
//  * With the network gone every op of the batch was still sent, each one
//    running through all of its retries and timeouts first.
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

void main() {
  RestTransport buildTransport(
    http.Client client, {
    int pushConcurrency = 1,
    bool enableBatch = false,
  }) => RestTransport(
    base: Uri.parse('https://api.example.com'),
    token: () async => 'Bearer expired',
    client: client,
    backoffMin: const Duration(milliseconds: 1),
    backoffMax: const Duration(milliseconds: 2),
    maxRetries: 1,
    pushConcurrency: pushConcurrency,
    enableBatch: enableBatch,
  );

  UpsertOp upsert(int n, {Map<String, Object?>? payload}) => UpsertOp(
    opId: 'op-$n',
    kind: 'todos',
    id: 'id-$n',
    localTimestamp: DateTime.utc(2026),
    payloadJson: payload ?? {'id': 'id-$n', 'title': 'T$n'},
  );

  DeleteOp delete(int n) => DeleteOp(
    opId: 'op-$n',
    kind: 'todos',
    id: 'id-$n',
    localTimestamp: DateTime.utc(2026),
  );

  Object errorOf(OpPushResult result) => (result.result as PushError).error;

  group('an HTTP failure keeps its status', () {
    for (final status in [400, 401, 403, 413, 422]) {
      test('upsert $status', () async {
        final transport = buildTransport(
          MockClient((_) async => http.Response('{"why":"$status"}', status)),
        );

        final result = await transport.push([upsert(1)]);

        expect(
          errorOf(result.results.single),
          isA<TransportException>()
              .having((e) => e.statusCode, 'statusCode', status)
              .having((e) => e.responseBody, 'body', '{"why":"$status"}'),
        );
      });

      test('delete $status', () async {
        final transport = buildTransport(
          MockClient((_) async => http.Response('', status)),
        );

        final result = await transport.push([delete(1)]);

        expect(
          errorOf(result.results.single),
          isA<TransportException>().having(
            (e) => e.statusCode,
            'statusCode',
            status,
          ),
        );
      });
    }

    test('so the engine can tell what kind of failure it was', () async {
      SyncErrorInfo infoFor(int status) =>
          SyncErrorInfo.fromError(TransportException.httpError(status));
      final transport = buildTransport(
        MockClient((_) async => http.Response('', 401)),
      );

      final result = await transport.push([upsert(1)]);
      final info = SyncErrorInfo.fromError(errorOf(result.results.single));

      expect(info.category, SyncErrorCategory.auth);
      expect(info.statusCode, 401);
      expect(info.isEnvironmental, isTrue);
      expect(infoFor(422).isEnvironmental, isFalse);
    });

    test('a failed op of a batch response', () async {
      final transport = buildTransport(
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'results': [
                {
                  'opId': 'op-1',
                  'statusCode': 422,
                  'error': {'title': 'too long'},
                },
                {'opId': 'op-2', 'statusCode': 503},
              ],
            }),
            200,
          ),
        ),
        enableBatch: true,
      );

      final result = await transport.push([upsert(1), upsert(2)]);

      expect(
        errorOf(result.results[0]),
        isA<TransportException>()
            .having((e) => e.statusCode, 'statusCode', 422)
            .having((e) => e.responseBody, 'body', '{"title":"too long"}'),
      );
      expect(
        errorOf(result.results[1]),
        isA<TransportException>().having((e) => e.statusCode, 'status', 503),
      );
    });

    test('an op the batch response does not mention', () async {
      final transport = buildTransport(
        MockClient(
          (_) async => http.Response(jsonEncode({'results': <Object>[]}), 200),
        ),
        enableBatch: true,
      );

      final result = await transport.push([upsert(1)]);

      expect(errorOf(result.results.single), isA<TransportException>());
    });
  });

  group('the rest of a batch is not sent', () {
    test('once the network is gone', () async {
      final requested = <String>[];
      final transport = buildTransport(
        MockClient((req) async {
          requested.add(req.url.pathSegments.last);
          throw http.ClientException('Connection refused');
        }),
      );

      final result = await transport.push([
        for (var n = 1; n <= 5; n++) upsert(n),
      ]);

      // Only the first op went out (with its one retry).
      expect(requested, ['id-1', 'id-1']);
      expect(result.results.map((r) => r.opId), [
        'op-1',
        'op-2',
        'op-3',
        'op-4',
        'op-5',
      ]);
      for (final item in result.results) {
        expect(errorOf(item), isA<NetworkException>());
      }
    });

    test('once the token was rejected (401)', () async {
      var requests = 0;
      final transport = buildTransport(
        MockClient((_) async {
          requests++;
          return http.Response('', 401);
        }),
      );

      final result = await transport.push([upsert(1), delete(2), upsert(3)]);

      expect(requests, 1);
      for (final item in result.results) {
        expect(
          errorOf(item),
          isA<TransportException>().having((e) => e.statusCode, 'status', 401),
        );
      }
    });

    test('with pushConcurrency > 1, after the chunk that found out', () async {
      var requests = 0;
      final transport = buildTransport(
        MockClient((_) async {
          requests++;
          return http.Response('', 401);
        }),
        pushConcurrency: 2,
      );

      final result = await transport.push([
        for (var n = 1; n <= 6; n++) upsert(n),
      ]);

      expect(requests, 2);
      expect(result.results, hasLength(6));
      expect(result.results.every((r) => r.result is PushError), isTrue);
    });
  });

  group('the batch goes on', () {
    for (final status in [403, 422, 500]) {
      test('after a $status: it may be about that one op', () async {
        final requested = <String>[];
        final transport = buildTransport(
          MockClient((req) async {
            requested.add(req.url.pathSegments.last);
            return req.url.pathSegments.last == 'id-1'
                ? http.Response('', status)
                : http.Response(jsonEncode({'id': 'x'}), 200);
          }),
        );

        final result = await transport.push([upsert(1), upsert(2), upsert(3)]);

        expect(requested.toSet(), {'id-1', 'id-2', 'id-3'});
        expect(result.results[0].result, isA<PushError>());
        expect(result.results[1].result, isA<PushSuccess>());
        expect(result.results[2].result, isA<PushSuccess>());
      });
    }

    test('after a payload that cannot be encoded: no request, no retries, '
        'and it is that op\'s problem', () async {
      final requested = <String>[];
      final transport = buildTransport(
        MockClient((req) async {
          requested.add(req.url.pathSegments.last);
          return http.Response(jsonEncode({'id': 'x'}), 200);
        }),
      );

      final result = await transport.push([
        upsert(1, payload: {'id': 'id-1', 'when': DateTime.utc(2026)}),
        upsert(2),
      ]);

      expect(requested, ['id-2']);
      final error = errorOf(result.results[0]);
      expect(error, isA<TransportException>());
      expect(SyncErrorInfo.fromError(error).isEnvironmental, isFalse);
      expect(result.results[1].result, isA<PushSuccess>());
    });
  });

  // F-15 of the edge-case round (2026-10-02): dart:io follows no redirect of
  // a PUT or a DELETE, and a 3xx was an error of the op — five syncs, and
  // every write queued behind an API that moved was parked as stuck.
  group('a write answered with a redirect', () {
    /// A transport whose every request is answered by [answer]; what it
    /// sent, as `METHOD url`.
    (RestTransport, List<http.Request>) redirected(
      http.Response Function(http.Request request) answer, {
      String base = 'https://api.example.com/v1',
      bool enableBatch = false,
    }) {
      final sent = <http.Request>[];
      final transport = RestTransport(
        base: Uri.parse(base),
        token: () async => 'Bearer token',
        client: MockClient((request) async {
          sent.add(request);
          return answer(request);
        }),
        backoffMin: const Duration(milliseconds: 1),
        backoffMax: const Duration(milliseconds: 2),
        maxRetries: 1,
        sendIfMatch: true,
        enableBatch: enableBatch,
      );
      return (transport, sent);
    }

    http.Response moved(int status, String location) =>
        http.Response('', status, headers: {'location': location});

    http.Response record(http.Request request) => http.Response(
      jsonEncode({'id': 'id-1', 'updated_at': '2026-01-02T00:00:00.000Z'}),
      200,
      headers: {'content-type': 'application/json'},
    );

    final base = DateTime.utc(2026, 1, 1);

    /// The error of [result]: environmental, a 3xx in its cause.
    void expectNotFollowed(PushResult result, int status) {
      final error = (result as PushError).error;
      expect(
        error,
        isA<NetworkException>().having(
          (e) => e.cause,
          'cause',
          isA<TransportException>().having(
            (e) => e.statusCode,
            'status',
            status,
          ),
        ),
      );
      expect(SyncErrorInfo.fromError(error).isEnvironmental, isTrue);
    }

    for (final status in [307, 308]) {
      test('$status on the same origin is followed with the write\'s method, '
          'body, key and If-Match', () async {
        final (transport, sent) = redirected(
          (request) => request.url.path.startsWith('/v2/')
              ? record(request)
              : moved(status, '/v2/todos/id-1'),
        );

        final result = await transport.push([
          UpsertOp(
            opId: 'op-1',
            kind: 'todos',
            id: 'id-1',
            localTimestamp: DateTime.utc(2026),
            payloadJson: const {'id': 'id-1', 'title': 'T'},
            baseUpdatedAt: base,
          ),
        ]);

        expect(result.results.single.result, isA<PushSuccess>());
        expect(
          [for (final r in sent) '${r.method} ${r.url}'],
          [
            'PUT https://api.example.com/v1/todos/id-1',
            'PUT https://api.example.com/v2/todos/id-1',
          ],
        );
        final (first, second) = (sent[0], sent[1]);
        expect(second.body, first.body);
        expect(second.body, contains('_baseUpdatedAt'));
        for (final header in [
          'x-idempotency-key',
          'if-match',
          'authorization',
          'content-type',
        ]) {
          expect(second.headers[header], first.headers[header], reason: header);
        }
      });
    }

    test('a delete answered 308 on the same origin is followed', () async {
      final (transport, sent) = redirected(
        (request) => request.url.path.startsWith('/v2/')
            ? http.Response('', 204)
            : moved(308, 'https://api.example.com/v2/todos/id-1'),
      );

      final result = await transport.push([delete(1)]);

      expect(result.results.single.result, isA<PushSuccess>());
      expect(
        [for (final r in sent) '${r.method} ${r.url.path}'],
        ['DELETE /v1/todos/id-1', 'DELETE /v2/todos/id-1'],
      );
    });

    for (final (label, location) in [
      ('another host', 'https://elsewhere.example.com/todos/id-1'),
      ('another port', 'https://api.example.com:8443/todos/id-1'),
      ('http, from https', 'http://api.example.com/v2/todos/id-1'),
    ]) {
      test(
        'a 308 to $label is not followed — the credentials stay where '
        'they were sent: environmental, and the rest of the push held',
        () async {
          final (transport, sent) = redirected((_) => moved(308, location));

          final result = await transport.push([upsert(1), upsert(2)]);

          expect(sent, hasLength(1));
          expectNotFollowed(result.results[0].result, 308);
          expect(result.results[1].result, same(result.results[0].result));
        },
      );
    }

    for (final status in [301, 302, 303]) {
      test('a $status is not followed — a write that follows it may change '
          'its method — and costs the op no attempt', () async {
        final (transport, sent) = redirected(
          (_) => moved(status, '/v2/todos/id-1'),
        );

        final result = await transport.push([upsert(1)]);

        expect(sent, hasLength(1));
        expectNotFollowed(result.results.single.result, status);
      });
    }

    test('a 307 without a Location is not followed', () async {
      final (transport, sent) = redirected((_) => http.Response('', 307));

      final result = await transport.push([upsert(1)]);

      expect(sent, hasLength(1));
      expectNotFollowed(result.results.single.result, 307);
    });

    test('redirects are followed five times at most', () async {
      final (transport, sent) = redirected(
        (request) => moved(307, '${request.url.path}/again'),
      );

      final result = await transport.push([upsert(1)]);

      expect(sent, hasLength(6));
      expectNotFollowed(result.results.single.result, 307);
    });

    test('a batch answered 307 on the same origin is followed', () async {
      final (transport, sent) = redirected(
        (request) => request.url.path == '/v2/batch'
            ? http.Response(
                jsonEncode({
                  'results': [
                    {'opId': 'op-1', 'statusCode': 200},
                  ],
                }),
                200,
                headers: {'content-type': 'application/json'},
              )
            : moved(307, '/v2/batch'),
        enableBatch: true,
      );

      final result = await transport.push([upsert(1)]);

      expect(result.results.single.result, isA<PushSuccess>());
      expect(
        [for (final r in sent) '${r.method} ${r.url.path}'],
        ['POST /v1/batch', 'POST /v2/batch'],
      );
      expect(sent[1].body, sent[0].body);
    });
  });
}
