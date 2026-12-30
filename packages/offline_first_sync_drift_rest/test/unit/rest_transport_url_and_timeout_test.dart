// Regression tests for RestTransport defects:
//  * entity ids were interpolated into the URL without encoding, so ids such
//    as `a#b`, `a?b`, `a/b` or `..` addressed a different resource;
//  * no request was ever bounded by a timeout, so a stalled connection hung
//    pull/push/health forever;
//  * a timed-out request was given up on but not aborted: its connection
//    stayed open, one more socket for every timeout;
//  * the HTTP client the transport created was never closed.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

/// `http.Response(String)` encodes as latin1 and throws for ids like "şehir".
http.Response jsonResponse(Object? body, [int status = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  RestTransport buildTransport(
    http.Client client, {
    Uri? base,
    int maxRetries = 0,
    Duration? requestTimeout = const Duration(seconds: 30),
  }) => RestTransport(
    base: base ?? Uri.parse('https://api.example.com/v1'),
    token: () async => 'Bearer test-token',
    client: client,
    backoffMin: const Duration(milliseconds: 1),
    backoffMax: const Duration(milliseconds: 5),
    maxRetries: maxRetries,
    requestTimeout: requestTimeout,
  );

  UpsertOp upsert(String id) => UpsertOp(
    opId: 'op-$id',
    kind: 'todos',
    id: id,
    localTimestamp: DateTime.utc(2024),
    payloadJson: {'id': id, 'title': 'T'},
  );

  DeleteOp delete(String id) => DeleteOp(
    opId: 'op-$id',
    kind: 'todos',
    id: id,
    localTimestamp: DateTime.utc(2024),
  );

  group('entity ids in request URLs', () {
    for (final id in ['a#b', 'a?b', 'a/b', 'a b', 'şehir', '100%', 'a&b=c']) {
      test('upsert sends id "$id" as exactly one path segment', () async {
        final seen = <Uri>[];
        final transport = buildTransport(
          MockClient((req) async {
            seen.add(req.url);
            return jsonResponse({'id': id});
          }),
        );

        final result = await transport.push([upsert(id)]);

        expect(result.results.single.result, isA<PushSuccess>());
        final url = seen.single;
        expect(url.pathSegments, ['v1', 'todos', id]);
        expect(url.fragment, isEmpty);
        expect(url.hasQuery, isFalse);
      });

      test('delete and fetch address id "$id" as one path segment', () async {
        final seen = <Uri>[];
        final transport = buildTransport(
          MockClient((req) async {
            seen.add(req.url);
            return req.method == 'DELETE'
                ? http.Response('', 204)
                : jsonResponse({'id': id});
          }),
        );

        await transport.push([delete(id)]);
        await transport.fetch(kind: 'todos', id: id);

        expect(seen, hasLength(2));
        for (final url in seen) {
          expect(url.pathSegments, ['v1', 'todos', id]);
          expect(url.fragment, isEmpty);
        }
      });
    }

    test('delete keeps _baseUpdatedAt as the only query parameter', () async {
      Uri? seen;
      final transport = buildTransport(
        MockClient((req) async {
          seen = req.url;
          return http.Response('', 204);
        }),
      );

      await transport.push([
        DeleteOp(
          opId: 'op',
          kind: 'todos',
          id: 'a?b',
          localTimestamp: DateTime.utc(2024),
          baseUpdatedAt: DateTime.utc(2024, 1, 2),
        ),
      ]);

      expect(seen!.pathSegments, ['v1', 'todos', 'a?b']);
      expect(seen!.queryParameters, {
        '_baseUpdatedAt': '2024-01-02T00:00:00.000Z',
      });
    });

    for (final id in ['..', '.']) {
      test('id "$id" is rejected without sending a request', () async {
        var requests = 0;
        final transport = buildTransport(
          MockClient((req) async {
            requests++;
            return http.Response('', 204);
          }),
        );

        final pushed = await transport.push([upsert(id), delete(id)]);
        final fetched = await transport.fetch(kind: 'todos', id: id);

        expect(requests, 0, reason: 'dot segments resolve to another resource');
        for (final item in pushed.results) {
          expect(
            item.result,
            isA<PushError>().having(
              (e) => e.error,
              'error',
              isA<TransportException>(),
            ),
          );
        }
        expect(fetched, isA<FetchError>());
      });
    }

    test('delete and fetch reject an empty id instead of hitting the '
        'collection', () async {
      var requests = 0;
      final transport = buildTransport(
        MockClient((req) async {
          requests++;
          return http.Response('', 204);
        }),
      );

      final pushed = await transport.push([delete('')]);
      final fetched = await transport.fetch(kind: 'todos', id: '');

      expect(requests, 0);
      expect(pushed.results.single.result, isA<PushError>());
      expect(fetched, isA<FetchError>());
    });

    test('upsert with an empty id still POSTs to the collection', () async {
      http.BaseRequest? seen;
      final transport = buildTransport(
        MockClient((req) async {
          seen = req;
          return http.Response(jsonEncode({'id': 'new'}), 201);
        }),
      );

      await transport.push([upsert('')]);

      expect(seen!.method, 'POST');
      expect(seen!.url.pathSegments, ['v1', 'todos']);
    });

    test('a query string on the base URL is kept on every request', () async {
      final seen = <Uri>[];
      final transport = buildTransport(
        MockClient((req) async {
          seen.add(req.url);
          return http.Response(
            jsonEncode({'items': <Map<String, Object?>>[], 'id': 'x'}),
            200,
          );
        }),
        base: Uri.parse('https://api.example.com/v1?tenant=acme'),
      );

      await transport.pull(
        kind: 'todos',
        updatedSince: DateTime.utc(2024),
        pageSize: 10,
      );
      await transport.push([upsert('x')]);

      expect(seen[0].pathSegments, ['v1', 'todos']);
      expect(seen[0].queryParameters['tenant'], 'acme');
      expect(seen[0].queryParameters['limit'], '10');
      expect(seen[1].pathSegments, ['v1', 'todos', 'x']);
      expect(seen[1].queryParameters, {'tenant': 'acme'});
    });
  });

  group('request timeout', () {
    // A connection that accepts the request and then never answers.
    http.Client stalled() =>
        MockClient((_) => Completer<http.Response>().future);

    // Guards the suite: before the fix these calls never completed.
    const guard = Duration(seconds: 5);
    const short = Duration(milliseconds: 40);

    test('pull fails with NetworkException instead of hanging', () async {
      final transport = buildTransport(stalled(), requestTimeout: short);

      await expectLater(
        transport
            .pull(kind: 'todos', updatedSince: DateTime.utc(2024), pageSize: 10)
            .timeout(guard),
        throwsA(
          isA<NetworkException>().having(
            (e) => e.cause,
            'cause',
            isA<TimeoutException>(),
          ),
        ),
      );
    });

    test('push reports a per-op PushError instead of hanging', () async {
      final transport = buildTransport(stalled(), requestTimeout: short);

      final result = await transport.push([upsert('a')]).timeout(guard);

      expect(result.results.single.result, isA<PushError>());
    });

    test('fetch returns FetchError instead of hanging', () async {
      final transport = buildTransport(stalled(), requestTimeout: short);

      final result = await transport
          .fetch(kind: 'todos', id: 'a')
          .timeout(guard);

      expect(result, isA<FetchError>());
    });

    test('health returns false instead of hanging', () async {
      final transport = buildTransport(stalled(), requestTimeout: short);

      expect(await transport.health().timeout(guard), isFalse);
    });

    test(
      'a timed-out attempt is retried like any other network failure',
      () async {
        var attempts = 0;
        final transport = buildTransport(
          MockClient((_) {
            attempts++;
            if (attempts == 1) return Completer<http.Response>().future;
            return Future.value(
              http.Response(jsonEncode({'items': <Object?>[]}), 200),
            );
          }),
          maxRetries: 1,
          requestTimeout: short,
        );

        final page = await transport
            .pull(kind: 'todos', updatedSince: DateTime.utc(2024), pageSize: 10)
            .timeout(guard);

        expect(attempts, 2);
        expect(page.items, isEmpty);
      },
    );

    test('the timeout covers reading the body, not just the headers: a body '
        'that stops arriving is cut', () async {
      final transport = buildTransport(
        _StalledBodyClient(),
        requestTimeout: short,
      );

      final result = await transport.push([upsert('a')]).timeout(guard);

      expect(result.results.single.result, isA<PushError>());
    });

    // F-12 of the edge-case round (2026-10-02): requestTimeout bounded the
    // whole attempt, so a page or a write longer than it never got through
    // a slow link that kept delivering. It bounds a silence now.
    test('a body that keeps coming is not cut, though it takes longer than '
        'requestTimeout: the bound starts again with every part', () async {
      final transport = buildTransport(
        MockClient.streaming((request, body) async {
          await body.drain<void>();
          return http.StreamedResponse(
            Stream.periodic(
              const Duration(milliseconds: 15),
              (i) => utf8.encode(i == 0 ? '{"items": [' : (i < 9 ? ' ' : ']}')),
            ).take(10),
            200,
          );
        }),
        requestTimeout: short,
      );

      final clock = Stopwatch()..start();
      final page = await transport
          .pull(kind: 'todos', updatedSince: DateTime.utc(2024), pageSize: 10)
          .timeout(guard);

      expect(page.items, isEmpty);
      expect(clock.elapsed, greaterThan(short * 2));
    });

    test(
      'a timeout of a request whose connection was there does not stop '
      'the rest of the push: the op waits for the next sync, under its key',
      () async {
        final sent = <String>[];
        final transport = buildTransport(
          MockClient((request) {
            sent.add(request.url.pathSegments.last);
            if (request.url.pathSegments.last == 'a') {
              return Completer<http.Response>().future;
            }
            return Future.value(jsonResponse({'id': 'x'}));
          }),
          requestTimeout: short,
        );

        final result = await transport
            .push([upsert('a'), upsert('b'), upsert('c')])
            .timeout(guard);

        expect(sent, ['a', 'b', 'c']);
        final first = result.results[0].result;
        expect(
          first,
          isA<PushError>().having(
            (e) => e.error,
            'error',
            isA<NetworkException>().having(
              (e) => e.cause,
              'cause',
              isA<TimeoutException>(),
            ),
          ),
        );
        expect(
          SyncErrorInfo.fromError((first as PushError).error).isEnvironmental,
          isTrue,
        );
        expect(result.results[1].result, isA<PushSuccess>());
        expect(result.results[2].result, isA<PushSuccess>());
      },
    );

    test('a request that gets no connection within requestTimeout stops the '
        'rest of the push: the network may be gone', () async {
      final client = _NeverConnects();
      final transport = buildTransport(client, requestTimeout: short);

      final result = await transport
          .push([upsert('a'), upsert('b')])
          .timeout(guard);

      expect(client.sent, ['a']);
      expect(result.results[1].result, same(result.results[0].result));
      expect(
        (result.results[0].result as PushError).error,
        isA<NetworkException>(),
      );
    });

    test('requestTimeout: null disables the bound', () async {
      final transport = buildTransport(
        MockClient((_) async {
          await Future<void>.delayed(short * 3);
          return http.Response(jsonEncode({'items': <Object?>[]}), 200);
        }),
        requestTimeout: null,
      );

      final page = await transport
          .pull(kind: 'todos', updatedSince: DateTime.utc(2024), pageSize: 10)
          .timeout(guard);

      expect(page.items, isEmpty);
    });

    test('defaults to 30 seconds', () {
      final transport = RestTransport(
        base: Uri.parse('https://api.example.com'),
        token: () async => '',
        client: stalled(),
      );
      expect(transport.requestTimeout, const Duration(seconds: 30));
    });

    test('streaming a 50-chunk pull allocates <= 2 watchdog timers', () async {
      final payload = utf8.encode(
        jsonEncode({
          'items': [
            for (var i = 0; i < 20; i++)
              {
                'id': 'row-$i',
                'updated_at': '2026-01-01T00:00:00.000Z',
                'title': 'Item $i with enough text to split across chunks',
              },
          ],
          'nextPageToken': null,
        }),
      );
      const chunkCount = 50;
      final chunkSize = (payload.length / chunkCount).ceil();
      final chunks = <List<int>>[
        for (var i = 0; i < payload.length; i += chunkSize)
          payload.sublist(
            i,
            i + chunkSize > payload.length ? payload.length : i + chunkSize,
          ),
      ];
      expect(chunks.length, greaterThanOrEqualTo(45));

      final client = MockClient.streaming(
        (request, bodyStream) async => http.StreamedResponse(
          Stream<List<int>>.fromIterable(chunks),
          200,
          headers: const {'content-type': 'application/json'},
        ),
      );
      final transport = buildTransport(client);
      addTearDown(client.close);
      addTearDown(transport.close);

      var createdTimers = 0;
      final page = await runZoned(
        () => transport.pull(
          kind: 'todos',
          updatedSince: DateTime.utc(2026),
          pageSize: 50,
        ),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, f) {
            createdTimers++;
            return parent.createTimer(zone, duration, f);
          },
        ),
      );

      expect(page.items, hasLength(20));
      expect(createdTimers, lessThanOrEqualTo(2));
    });
  });

  group('connections', () {
    test('a timed-out attempt is aborted: its connection is closed', () async {
      final server = await _SocketServer.start();
      addTearDown(server.stop);
      final transport = RestTransport(
        base: server.url,
        token: () async => 'Bearer test-token',
        backoffMin: const Duration(milliseconds: 1),
        backoffMax: const Duration(milliseconds: 2),
        maxRetries: 2,
        requestTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(transport.close);

      final result = await transport.push([upsert('a')]);

      expect(result.results.single.result, isA<PushError>());
      expect(server.connections, hasLength(3));
      // Each of them stayed open after the transport had given up on it,
      // until the client was closed.
      await Future.wait(server.connections).timeout(const Duration(seconds: 2));
    });

    test('close() closes the connections of the client the transport '
        'created', () async {
      final server = await _SocketServer.start(
        answer:
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: application/json\r\n'
            'Content-Length: 15\r\n'
            '\r\n'
            '{"status":"ok"}',
      );
      addTearDown(server.stop);
      final transport = RestTransport(
        base: server.url,
        token: () async => 'Bearer test-token',
      );

      expect(await transport.health(), isTrue);
      transport.close();

      // Kept for the next request otherwise, for as long as the client lives.
      expect(server.connections, hasLength(1));
      await Future.wait(server.connections).timeout(const Duration(seconds: 2));
    });

    test('close() leaves a client that was passed in open: it is the '
        'caller\'s', () {
      var closed = false;

      RestTransport(
        base: Uri.parse('https://api.example.com'),
        token: () async => '',
        client: _ClosingSpy(() => closed = true),
      ).close();

      expect(closed, isFalse);
    });

    test('close() cancels pending retry backoff timer and prevents post-close '
        'HTTP attempts', () {
      fakeAsync((async) {
        var attempts = 0;
        final client = MockClient((request) async {
          attempts++;
          return http.Response('{"error":"unavailable"}', 503);
        });
        final transport = RestTransport(
          base: Uri.parse('https://api.example.com/v1'),
          token: () => 'Bearer ok',
          client: client,
          maxRetries: 3,
          backoffMin: const Duration(seconds: 10),
          backoffMax: const Duration(minutes: 1),
        );
        try {
          unawaited(
            transport
                .pull(
                  kind: 'todos',
                  updatedSince: DateTime.utc(2026),
                  pageSize: 10,
                )
                .catchError((Object _) => const PullPage(items: [])),
          );
          async.flushMicrotasks();

          expect(attempts, 1);
          expect(async.pendingTimers, hasLength(1));

          transport.close();
          async.flushMicrotasks();

          final timersAfterClose = async.pendingTimers.length;
          async.elapse(const Duration(seconds: 15));

          expect(timersAfterClose, 0);
          expect(attempts, 1);
        } finally {
          transport.close();
          client.close();
        }
      });
    });

    test('close() during pending refreshToken throws closed NetworkException '
        'instead of surfacing stale 401', () async {
      final refreshStarted = Completer<void>();
      final releaseRefresh = Completer<String>();
      var attempts = 0;
      final client = MockClient((_) async {
        attempts++;
        return http.Response('unauthorized', 401);
      });
      addTearDown(client.close);

      final transport = RestTransport(
        base: Uri.parse('https://api.example.com/v1'),
        token: () => 'Bearer expired',
        refreshToken: () {
          refreshStarted.complete();
          return releaseRefresh.future;
        },
        client: client,
        maxRetries: 0,
      );
      addTearDown(transport.close);

      final pullFuture = transport.pull(
        kind: 'todos',
        updatedSince: DateTime.utc(2026),
        pageSize: 10,
      );
      await refreshStarted.future;

      transport.close();
      releaseRefresh.completeError(StateError('aborted'));

      await expectLater(
        pullFuture,
        throwsA(
          isA<NetworkException>().having(
            (e) => e.message,
            'message',
            'RestTransport is closed',
          ),
        ),
      );
      expect(attempts, 1);
    });
  });
}

/// A server on bare sockets, so that a test sees when the client closes a
/// connection.
///
/// It answers the first request of a connection with [answer], a raw HTTP
/// response, and keeps the connection open; without an answer it never
/// answers.
class _SocketServer {
  _SocketServer._(this._server, String? answer) {
    _server.listen((socket) {
      _sockets.add(socket);
      final closed = Completer<void>();
      _connections.add(closed.future);
      void close([Object? _]) {
        if (!closed.isCompleted) closed.complete();
      }

      var answered = false;
      socket.listen(
        (_) {
          if (answer == null || answered) return;
          answered = true;
          socket.write(answer);
        },
        onDone: close,
        onError: close,
        cancelOnError: true,
      );
    });
  }

  static Future<_SocketServer> start({String? answer}) async => _SocketServer._(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    answer,
  );

  final ServerSocket _server;
  final List<Socket> _sockets = [];
  final List<Future<void>> _connections = [];

  Uri get url => Uri.parse('http://${_server.address.host}:${_server.port}');

  /// One future per connection accepted so far, completed when the client
  /// closed it.
  List<Future<void>> get connections => List.unmodifiable(_connections);

  Future<void> stop() async {
    for (final socket in _sockets) {
      socket.destroy();
    }
    await _server.close();
  }
}

/// A client that only reports being closed.
class _ClosingSpy extends http.BaseClient {
  _ClosingSpy(this._onClose);

  final void Function() _onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      throw UnimplementedError();

  @override
  void close() => _onClose();
}

/// A client that never gets a connection: it neither reads the request's
/// body nor answers.
class _NeverConnects extends http.BaseClient {
  /// The entity of every request it was handed.
  final List<String> sent = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sent.add(request.url.pathSegments.last);
    return Completer<http.StreamedResponse>().future;
  }
}

/// Sends the response headers immediately, then never delivers the body.
class _StalledBodyClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(StreamController<List<int>>().stream, 200);
}
