// What RestTransport reports when a push does not go through, and when it
// stops sending the rest of a batch.
//
//  * An HTTP failure used to come back as `http.ClientException('Push failed
//    401')`: the status only existed inside a string, so the engine could not
//    tell an expired token or a server outage from a rejected operation.
//  * With the network gone every op of the batch was still sent, each one
//    running through all of its retries and timeouts first.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

    test('POST creation (empty id) answered 303 via dart:io IOClient fails '
        'with NetworkException instead of following as GET', () async {
      final seen = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        await req.drain<void>();
        seen.add('${req.method} ${req.uri.path}');
        if (req.method == 'POST' && req.uri.path == '/todos') {
          req.response
            ..statusCode = 303
            ..headers.set('location', '/todos');
          await req.response.close();
          return;
        }
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write('{"items":[]}');
        await req.response.close();
      });

      final transport = RestTransport(
        base: Uri.parse('http://127.0.0.1:${server.port}'),
        token: () => 'Bearer tok',
        maxRetries: 0,
      );
      addTearDown(transport.close);

      final createOp = UpsertOp(
        opId: 'op-create',
        kind: 'todos',
        id: '',
        localTimestamp: DateTime.utc(2026),
        payloadJson: const {'id': '', 'title': 'T'},
      );
      final res = await transport.push([createOp]);

      expectNotFollowed(res.results.single.result, 303);
      expect(seen, ['POST /todos']);
    });

    test('POST /batch answered 303 via dart:io IOClient does not follow '
        'cross-origin redirect as GET', () async {
      final otherOriginSeen = <String>[];
      final otherOrigin = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => otherOrigin.close(force: true));
      otherOrigin.listen((req) async {
        await req.drain<void>();
        otherOriginSeen.add('${req.method} ${req.uri.path}');
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write('{}');
        await req.response.close();
      });

      final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => api.close(force: true));
      api.listen((req) async {
        await req.drain<void>();
        req.response
          ..statusCode = 303
          ..headers.set(
            'location',
            'http://127.0.0.1:${otherOrigin.port}/hijacked',
          );
        await req.response.close();
      });

      final transport = RestTransport(
        base: Uri.parse('http://127.0.0.1:${api.port}'),
        token: () => 'Bearer secret',
        enableBatch: true,
        maxRetries: 0,
      );
      addTearDown(transport.close);

      await expectLater(
        transport.push([upsert(1)]),
        throwsA(
          isA<NetworkException>().having(
            (e) => e.cause,
            'cause',
            isA<TransportException>().having(
              (e) => e.statusCode,
              'status',
              303,
            ),
          ),
        ),
      );
      expect(otherOriginSeen, isEmpty);
    });
  });

  group('401 token renewal', () {
    test('concurrent 401 on newer token (T2) while older token (T1) renewal '
        'is in flight still refreshes T2 to T3', () async {
      final refreshStart = Completer<void>();
      final releaseFirstRefresh = Completer<void>();
      final t2Received = Completer<void>();
      var tokenCall = 0;
      var refreshCall = 0;

      final client = MockClient((req) async {
        final auth = req.headers['Authorization'];
        if (auth == 'Bearer T2' && !t2Received.isCompleted) {
          t2Received.complete();
        }
        if (auth == 'Bearer T3') {
          return http.Response(jsonEncode({'items': <Object?>[]}), 200);
        }
        return http.Response('unauthorized', 401);
      });
      addTearDown(client.close);

      final transport = RestTransport(
        base: Uri.parse('https://api.example.com'),
        client: client,
        token: () => ++tokenCall == 1 ? 'Bearer T1' : 'Bearer T2',
        refreshToken: () async {
          if (++refreshCall == 1) {
            refreshStart.complete();
            await releaseFirstRefresh.future;
            return 'Bearer T2';
          }
          return 'Bearer T3';
        },
        maxRetries: 0,
      );
      addTearDown(transport.close);

      final reqA = transport.pull(
        kind: 'kind_a',
        updatedSince: DateTime.utc(2026),
        pageSize: 10,
      );
      await refreshStart.future;

      final reqB = transport.pull(
        kind: 'kind_b',
        updatedSince: DateTime.utc(2026),
        pageSize: 10,
      );
      await t2Received.future;
      await pumpEventQueue();

      final reqAExpect = expectLater(reqA, throwsA(isA<TransportException>()));
      releaseFirstRefresh.complete();

      final (_, pageB) = await (reqAExpect, reqB).wait;
      expect(pageB.items, isEmpty);
      expect(refreshCall, 2);
    });

    test('after two rotations (T1 -> T2 -> T3) in one push(), subsequent ops '
        'send T3 without replaying T1', () async {
      final sentAuths = <String>[];
      var activeToken = 'Bearer T2';
      var refreshCalls = 0;

      final client = MockClient((req) async {
        final auth = req.headers['Authorization']!;
        sentAuths.add(auth);
        if (req.url.path.endsWith('/id-2') && auth == 'Bearer T2') {
          activeToken = 'Bearer T3';
          return http.Response('expired T2', 401);
        }
        if (auth == activeToken) {
          return http.Response(
            jsonEncode({'id': req.url.pathSegments.last}),
            200,
          );
        }
        return http.Response('unauthorized', 401);
      });
      addTearDown(client.close);

      final transport = RestTransport(
        base: Uri.parse('https://api.example.com'),
        client: client,
        token: () => 'Bearer T1',
        refreshToken: () {
          refreshCalls++;
          return activeToken;
        },
        maxRetries: 0,
      );
      addTearDown(transport.close);

      final res = await transport.push([upsert(1), upsert(2), upsert(3)]);

      expect(res.allSuccess, isTrue);
      expect(sentAuths, [
        'Bearer T1',
        'Bearer T2',
        'Bearer T2',
        'Bearer T3',
        'Bearer T3',
      ]);
      expect(refreshCalls, 2);
    });

    test('interleaved pushes carrying different stale tokens (T1 and T2) keep '
        'both mapped to T3 without ping-pong refreshes', () async {
      final sentAuths = <String>[];
      var tokenCalls = 0;
      var refreshCalls = 0;
      final push1Refreshed = Completer<void>();
      final push2Refreshed = Completer<void>();

      final client = MockClient((req) async {
        final auth = req.headers['Authorization']!;
        final id = req.url.pathSegments.last;
        sentAuths.add('$id:$auth');
        if (auth != 'Bearer T3') {
          return http.Response('unauthorized', 401);
        }
        if (id == 'id-1' && !push1Refreshed.isCompleted) {
          push1Refreshed.complete();
          await push2Refreshed.future;
        } else if (id == 'id-3' && !push2Refreshed.isCompleted) {
          push2Refreshed.complete();
        }
        return http.Response(jsonEncode({'id': id}), 200);
      });
      addTearDown(client.close);

      final transport = RestTransport(
        base: Uri.parse('https://api.example.com'),
        client: client,
        token: () => ++tokenCalls == 1 ? 'Bearer T1' : 'Bearer T2',
        refreshToken: () {
          refreshCalls++;
          return 'Bearer T3';
        },
        maxRetries: 0,
      );
      addTearDown(transport.close);

      // Start p1 (T1 -> 401 -> refresh #1 -> T3), then start p2 (T2 -> 401 ->
      // refresh #2 -> T3) while p1 is still mid-batch. Neither push may wipe
      // the other's stale token mapping.
      final p1 = transport.push([upsert(1), upsert(2)]);
      await push1Refreshed.future;
      final p2 = transport.push([upsert(3), upsert(4)]);
      final (r1, r2) = await (p1, p2).wait;

      expect(r1.allSuccess, isTrue);
      expect(r2.allSuccess, isTrue);
      expect(refreshCalls, 2);
      expect(sentAuths.where((entry) => entry.startsWith('id-2:')), [
        'id-2:Bearer T3',
      ]);
      expect(sentAuths.where((entry) => entry.startsWith('id-4:')), [
        'id-4:Bearer T3',
      ]);
    });
  });
}
