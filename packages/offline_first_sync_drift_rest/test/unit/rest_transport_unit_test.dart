// Focused unit tests for RestTransport HTTP status branches and response
// parsing edge cases. These tests complement the existing rest_transport_test
// (happy paths) and the e2e tests (full sync flows) by pinning behavior at
// each request/response boundary.
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

void main() {
  RestTransport buildTransport(
    MockClient client, {
    int pushConcurrency = 1,
    bool enableBatch = false,
    int batchSize = 100,
    int maxRetries = 3,
    Uri? base,
    Duration backoffMax = const Duration(milliseconds: 5),
  }) => RestTransport(
    base: base ?? Uri.parse('https://api.example.com'),
    token: () async => 'Bearer test-token',
    client: client,
    backoffMin: const Duration(milliseconds: 1),
    backoffMax: backoffMax,
    maxRetries: maxRetries,
    pushConcurrency: pushConcurrency,
    enableBatch: enableBatch,
    batchSize: batchSize,
  );

  // F-3 of the edge-case round (2026-10-02): a server that keeps
  // nanoseconds (Go's time.Now(), Java's Instant.now()) hands out versions no
  // client can send back — Dart keeps microseconds — so every edit was a
  // conflict with its own base and every pull read the last row again,
  // silently. The pull says so now.
  group('Pull: a version finer than a microsecond', () {
    Future<Object?> pullOf(List<Map<String, Object?>> items) async {
      final transport = buildTransport(
        MockClient(
          (req) async => http.Response(
            jsonEncode({'items': items}),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
        maxRetries: 0,
      );
      try {
        return await transport.pull(
          kind: 'thing',
          updatedSince: DateTime.utc(2026),
          pageSize: 10,
        );
      } on Object catch (error) {
        return error;
      }
    }

    for (final field in ['updated_at', 'updatedAt']) {
      test('fails the pull with a TransportException that names the '
          'precision ($field)', () async {
        const version = '2026-10-02T12:00:01.123456796Z';

        final result = await pullOf([
          {'id': 'a', field: '2026-10-02T12:00:00.000Z'},
          {'id': 'b', field: version},
        ]);

        expect(
          result,
          isA<TransportException>()
              .having((e) => e.statusCode, 'statusCode', 0)
              .having(
                (e) => e.message,
                'message',
                allOf(
                  contains('"b"'),
                  contains(version),
                  contains('finer than a microsecond'),
                ),
              ),
        );
      });
    }

    for (final version in [
      '2026-10-02T12:00:01.1234560Z',
      '2026-10-02T12:00:01.123456000+00:00',
      '2026-10-02T12:00:01.123456Z',
      '2026-10-02T12:00:01.123Z',
      '2026-10-02T12:00:01Z',
      '2026-10-02 12:00:01.5',
    ]) {
      test(
        '$version is no finer than a microsecond: the page arrives',
        () async {
          final result = await pullOf([
            {'id': 'a', 'updated_at': version},
          ]);

          expect(result, isA<PullPage>());
          expect((result! as PullPage).items, hasLength(1));
        },
      );
    }

    test('a version that is not a string is not this check\'s', () async {
      final result = await pullOf([
        {'id': 'a', 'updated_at': 1777636801000},
      ]);

      expect(result, isA<PullPage>());
    });
  });

  group('Pull parsing edge cases', () {
    test(
      'malformed JSON body on 200 surfaces as TransportException (parseError)',
      () async {
        // Updated expectation: parse failures on a 2xx body are now reported
        // as TransportException (a SyncException subtype) rather than the
        // raw dart:convert FormatException — callers can catch SyncException
        // uniformly. parseError uses statusCode == 0 as a sentinel meaning
        // "no status; parse failed" and preserves the raw body + cause.
        final client = MockClient(
          (req) async => http.Response('not-json{', 200),
        );
        final transport = buildTransport(client);

        try {
          await transport.pull(
            kind: 'thing',
            updatedSince: DateTime.utc(2024),
            pageSize: 10,
          );
          fail('expected TransportException');
        } on TransportException catch (e) {
          expect(e.statusCode, 0);
          expect(e.responseBody, 'not-json{');
          expect(e.cause, isA<FormatException>());
        }
      },
    );

    test('body missing items field returns empty list', () async {
      final client = MockClient(
        (req) async => http.Response(jsonEncode({'nextPageToken': 'tok'}), 200),
      );
      final transport = buildTransport(client);

      final page = await transport.pull(
        kind: 'thing',
        updatedSince: DateTime.utc(2024),
        pageSize: 10,
      );

      expect(page.items, isEmpty);
      expect(page.nextPageToken, 'tok');
    });

    test('explicit null nextPageToken parses to null', () async {
      final client = MockClient(
        (req) async => http.Response(
          jsonEncode({
            'items': <Map<String, Object?>>[],
            'nextPageToken': null,
          }),
          200,
        ),
      );
      final transport = buildTransport(client);

      final page = await transport.pull(
        kind: 'thing',
        updatedSince: DateTime.utc(2024),
        pageSize: 10,
      );

      expect(page.nextPageToken, isNull);
    });

    test('includeDeleted=false propagates as query parameter', () async {
      String? sawIncludeDeleted;
      final client = MockClient((req) async {
        sawIncludeDeleted = req.url.queryParameters['includeDeleted'];
        return http.Response(
          jsonEncode({'items': <Map<String, Object?>>[]}),
          200,
        );
      });
      final transport = buildTransport(client);

      await transport.pull(
        kind: 'thing',
        updatedSince: DateTime.utc(2024),
        pageSize: 10,
        includeDeleted: false,
      );

      expect(sawIncludeDeleted, 'false');
    });

    test(
      '4xx (400) propagates as TransportException with status + body',
      () async {
        final client = MockClient(
          (req) async => http.Response('bad query', 400),
        );
        final transport = buildTransport(client);

        try {
          await transport.pull(
            kind: 'thing',
            updatedSince: DateTime.utc(2024),
            pageSize: 10,
          );
          fail('expected TransportException');
        } on TransportException catch (e) {
          expect(e.statusCode, 400);
          expect(e.responseBody, 'bad query');
        }
      },
    );

    test('base URL trailing slash is normalised, no double slash', () async {
      Uri? sawUri;
      final client = MockClient((req) async {
        sawUri = req.url;
        return http.Response(
          jsonEncode({'items': <Map<String, Object?>>[]}),
          200,
        );
      });
      final transport = buildTransport(
        client,
        base: Uri.parse('https://api.example.com/'),
      );

      await transport.pull(
        kind: 'thing',
        updatedSince: DateTime.utc(2024),
        pageSize: 10,
      );

      expect(sawUri!.path, '/thing');
    });
  });

  group('Push single (non-batch) parsing edge cases', () {
    test('upsert 2xx with empty body still returns PushSuccess', () async {
      final client = MockClient(
        (req) async => http.Response('', 200, headers: {'etag': 'v7'}),
      );
      final transport = buildTransport(client);

      final res = await transport.push([
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
        ),
      ]);

      expect(res.results[0].isSuccess, isTrue);
      final ok = res.results[0].result as PushSuccess;
      expect(ok.serverData, isNull);
      expect(ok.serverVersion, 'v7');
    });

    // A 2xx whose body is not JSON is not the API's answer: a captive
    // portal's sign-in page, a proxy's error page, a static host that serves
    // its index.html at every path. It used to be a success without a
    // version: the op left the queue, and the server never had it (F-1 of
    // the edge-case round, 2026-10-02).
    group('a 2xx that is not the API\'s answer', () {
      UpsertOp upsertOp([int n = 1]) => UpsertOp(
        opId: 'op-$n',
        kind: 'thing',
        id: 'e$n',
        localTimestamp: DateTime.now().toUtc(),
        payloadJson: const {'name': 'x'},
      );

      DeleteOp deleteOp() => DeleteOp(
        opId: 'op-1',
        kind: 'thing',
        id: 'e1',
        localTimestamp: DateTime.now().toUtc(),
      );

      /// The error of [result]: environmental, with the answer's status and
      /// body in its cause.
      void expectNotTheApi(
        PushResult result, {
        required int status,
        required String body,
      }) {
        expect(
          result,
          isA<PushError>().having(
            (r) => r.error,
            'error',
            isA<NetworkException>().having(
              (e) => e.cause,
              'cause',
              isA<TransportException>()
                  .having((e) => e.statusCode, 'statusCode', status)
                  .having((e) => e.responseBody, 'responseBody', body),
            ),
          ),
        );
        final error = (result as PushError).error;
        expect(SyncErrorInfo.fromError(error).isEnvironmental, isTrue);
      }

      test('upsert 2xx with a body that is not JSON is an environmental '
          'PushError that keeps the status and the body', () async {
        final transport = buildTransport(
          MockClient((req) async => http.Response('not-json', 201)),
        );

        final res = await transport.push([upsertOp()]);

        expectNotTheApi(
          res.results.single.result,
          status: 201,
          body: 'not-json',
        );
      });

      // The label does not decide: PHP's `echo json_encode(…)`, Django's
      // `HttpResponse(json.dumps(…))`, a Flask view returning a string and
      // Express's `res.send(string)` label JSON `text/html`, and a pull of
      // the same server takes it (decisions review, 2026-10-03, §2).
      test('JSON labelled text/html is the API\'s answer, to a write as to a '
          'delete', () async {
        final transport = buildTransport(
          MockClient(
            (req) async => http.Response.bytes(
              utf8.encode('{"id": "e1", "name": "Café"}'),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            ),
          ),
        );

        final upsert = await transport.push([upsertOp()]);
        final delete = await transport.push([deleteOp()]);

        expect((upsert.results.single.result as PushSuccess).serverData, {
          'id': 'e1',
          'name': 'Café',
        });
        expect(delete.results.single.result, isA<PushSuccess>());
      });

      // What is not JSON fails as loudly as it did, its label in the message.
      for (final (what, page) in [
        (
          "a captive portal's sign-in page",
          '<!doctype html><html><head><title>Sign in to the Wi-Fi</title>'
              '</head><body><form action="/login"></form></body></html>',
        ),
        (
          "a proxy's error page",
          '<html><head><title>Access denied</title></head><body><h1>Access '
              'denied</h1><p>The request was blocked by the proxy.</p>'
              '</body></html>',
        ),
        (
          "a static host's index.html",
          '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">'
              '<script type="module" src="/assets/index.js"></script></head>'
              '<body><div id="root"></div></body></html>',
        ),
      ]) {
        test('$what labelled text/html is not taken, and the message names '
            'the label', () async {
          final transport = buildTransport(
            MockClient(
              (req) async => http.Response(
                page,
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              ),
            ),
          );

          final res = await transport.push([upsertOp()]);

          expectNotTheApi(res.results.single.result, status: 200, body: page);
          expect(
            '${(res.results.single.result as PushError).error}',
            allOf(
              contains('not JSON'),
              contains('labelled text/html; charset=utf-8'),
            ),
          );
        });
      }

      test('JSON behind a byte order mark is JSON', () async {
        final transport = buildTransport(
          MockClient(
            (req) async => http.Response.bytes(
              [0xEF, 0xBB, 0xBF, ...utf8.encode('{"id": "e1"}')],
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ),
        );

        final res = await transport.push([upsertOp()]);

        expect((res.results.single.result as PushSuccess).serverData, {
          'id': 'e1',
        });
      });

      test('an empty 2xx is a success, whatever it is labelled', () async {
        final transport = buildTransport(
          MockClient(
            (req) async =>
                http.Response('', 200, headers: {'content-type': 'text/html'}),
          ),
        );

        final res = await transport.push([upsertOp()]);

        expect(res.results.single.result, isA<PushSuccess>());
      });

      test('the ops behind it are not sent: every request would get the '
          'same page', () async {
        final sent = <String>[];
        final transport = buildTransport(
          MockClient((req) async {
            sent.add(req.url.path);
            return http.Response(
              '<!doctype html><title>Sign in</title>',
              200,
              headers: {'content-type': 'text/html'},
            );
          }),
        );

        final res = await transport.push([upsertOp(), upsertOp(2)]);

        expect(sent, ['/thing/e1']);
        expect(res.results[1].result, same(res.results[0].result));
      });

      test('a delete answered 2xx with a body that is not JSON is not taken '
          'either', () async {
        const page = '<html><body>Sign in to the Wi-Fi</body></html>';
        final transport = buildTransport(
          MockClient(
            (req) async => http.Response(
              page,
              200,
              headers: {'content-type': 'text/html'},
            ),
          ),
        );

        final res = await transport.push([deleteOp()]);

        expectNotTheApi(res.results.single.result, status: 200, body: page);
      });

      test('a delete answered 200 with JSON is done', () async {
        final transport = buildTransport(
          MockClient(
            (req) async => http.Response(
              '{"id": "e1", "deleted_at": "2026-01-01T00:00:00Z"}',
              200,
              headers: {'content-type': 'application/json'},
            ),
          ),
        );

        final res = await transport.push([deleteOp()]);

        expect(res.results.single.result, isA<PushSuccess>());
      });
    });

    // The engine writes `serverData` into the local row. Anything that is not
    // a record used to be handed over as one: the engine could not read it,
    // the acknowledgement of the batch was rolled back, and the kind's push
    // (and with it its pull) failed on every sync from then on.
    for (final (label, body) in [
      ('an acknowledgement', '{"ok": true}'),
      ('an envelope around the record', '{"data": {"id": "e1"}}'),
      ('an empty object', '{}'),
      ('a JSON array', '[{"id": "e1"}]'),
      ('a JSON string', '"saved"'),
    ]) {
      test('upsert 2xx with $label is a success without a version', () async {
        final transport = buildTransport(
          MockClient((req) async => http.Response(body, 200)),
        );

        final res = await transport.push([
          UpsertOp(
            opId: 'op-1',
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'name': 'x'},
          ),
        ]);

        final ok = res.results.single.result as PushSuccess;
        expect(ok.serverData, isNull);
      });
    }

    test('upsert 2xx with a record hands the record over', () async {
      final record = {'id': 'e1', 'name': 'x', 'updated_at': '2024-06-01'};
      final transport = buildTransport(
        MockClient((req) async => http.Response(jsonEncode(record), 200)),
      );

      final res = await transport.push([
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
        ),
      ]);

      expect((res.results.single.result as PushSuccess).serverData, record);
    });

    test('upsert sets X-Idempotency-Key header from opId', () async {
      String? sawKey;
      final client = MockClient((req) async {
        sawKey = req.headers['X-Idempotency-Key'];
        return http.Response('{}', 200);
      });
      final transport = buildTransport(client);

      await transport.push([
        UpsertOp(
          opId: 'unique-op-123',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
        ),
      ]);

      expect(sawKey, 'unique-op-123');
    });

    test('upsert with empty id uses POST to /{kind}', () async {
      String? sawMethod;
      String? sawPath;
      final client = MockClient((req) async {
        sawMethod = req.method;
        sawPath = req.url.path;
        return http.Response(jsonEncode({'id': 'srv-1'}), 201);
      });
      final transport = buildTransport(client);

      await transport.push([
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: '',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
        ),
      ]);

      expect(sawMethod, 'POST');
      expect(sawPath, '/thing');
    });

    test('upsert 5xx (after retries exhausted) returns PushError', () async {
      final client = MockClient((req) async => http.Response('boom', 500));
      final transport = buildTransport(client);

      final res = await transport.push([
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
        ),
      ]);

      expect(res.results[0].isError, isTrue);
      final err = res.results[0].result as PushError;
      // 500 is not "exceptional" enough to throw — once retries are spent
      // _parseResponse turns it into a PushError that keeps the status.
      expect(
        err.error,
        isA<TransportException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.responseBody, 'responseBody', 'boom'),
      );
    });

    test('upsert 400 returns PushError (no retry)', () async {
      var attempts = 0;
      final client = MockClient((req) async {
        attempts++;
        return http.Response('bad', 400);
      });
      final transport = buildTransport(client);

      final res = await transport.push([
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
        ),
      ]);

      expect(attempts, 1, reason: '4xx must not be retried');
      expect(res.results[0].isError, isTrue);
    });

    test('upsert includes _baseUpdatedAt in payload when set', () async {
      Map<String, Object?>? sawPayload;
      final client = MockClient((req) async {
        sawPayload = jsonDecode(req.body) as Map<String, Object?>;
        return http.Response('{}', 200);
      });
      final transport = buildTransport(client);

      final base = DateTime.utc(2024, 6, 1, 12);
      await transport.push([
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
          baseUpdatedAt: base,
        ),
      ]);

      expect(sawPayload!['_baseUpdatedAt'], base.toIso8601String());
    });

    test(
      'forcePush upsert omits _baseUpdatedAt and sends X-Force-Update',
      () async {
        Map<String, Object?>? sawPayload;
        Map<String, String>? sawHeaders;
        final client = MockClient((req) async {
          sawPayload = jsonDecode(req.body) as Map<String, Object?>;
          sawHeaders = req.headers;
          return http.Response('{}', 200);
        });
        final transport = buildTransport(client);

        await transport.forcePush(
          UpsertOp(
            opId: 'op-1',
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'name': 'x'},
            baseUpdatedAt: DateTime.utc(2024),
          ),
        );

        expect(sawPayload!.containsKey('_baseUpdatedAt'), isFalse);
        expect(sawHeaders!['X-Force-Update'], 'true');
      },
    );
  });

  group('Push conflict (409) parsing edge cases', () {
    // A 409 must carry the server's record. The transport used to invent one
    // — `serverData: {}` stamped with `DateTime.now()` — which made the server
    // look unconditionally newer: `serverWins` / `lastWriteWins` then wrote an
    // EMPTY entity over the local row, and `autoPreserve` force-pushed a merge
    // built from local data only, discarding whatever the server really held.
    UpsertOp conflictingOp() => UpsertOp(
      opId: 'op-1',
      kind: 'thing',
      id: 'e1',
      localTimestamp: DateTime.now().toUtc(),
      payloadJson: const {'name': 'x'},
    );

    Matcher isHttp409Error() => isA<PushError>().having(
      (e) => e.error,
      'error',
      isA<TransportException>().having((e) => e.statusCode, 'statusCode', 409),
    );

    for (final (label, body) in [
      ('an empty body', ''),
      ('a malformed JSON body', 'not-json{'),
      ('a JSON array', '[1, 2]'),
      ('an error envelope without the record', '{"error": "version mismatch"}'),
      ('an empty `current`', '{"error": "conflict", "current": {}}'),
    ]) {
      test(
        '409 with $label is a push error, not an invented conflict',
        () async {
          final transport = buildTransport(
            MockClient((req) async => http.Response(body, 409)),
          );

          final res = await transport.push([conflictingOp()]);

          expect(res.results.single.result, isHttp409Error());
        },
      );
    }

    test('409 whose whole body IS the record is still a conflict', () async {
      // Documented fallback (docs/backend-transport.md): `body` as a whole.
      final transport = buildTransport(
        MockClient(
          (req) async => http.Response(
            jsonEncode({
              'id': 'e1',
              'name': 'server',
              'updated_at': '2024-06-05T10:00:00.000Z',
            }),
            409,
          ),
        ),
      );

      final res = await transport.push([conflictingOp()]);

      final conflict = res.results.single.result as PushConflict;
      expect(conflict.serverData['name'], 'server');
      expect(conflict.serverTimestamp, DateTime.utc(2024, 6, 5, 10));
    });

    for (final (label, current) in [
      ('no timestamp', '{"id": "e1", "name": "server"}'),
      ('an unparseable timestamp', '{"id": "e1", "updated_at": "yesterday"}'),
    ]) {
      test('409 whose record has $label is a conflict against that record, '
          'timestamped now', () async {
        final before = DateTime.now().toUtc();
        final transport = buildTransport(
          MockClient(
            (req) async => http.Response('{"current": $current}', 409),
          ),
        );

        final res = await transport.push([conflictingOp()]);

        final conflict = res.results.single.result as PushConflict;
        expect(conflict.serverData['id'], 'e1');
        expect(conflict.serverTimestamp.isBefore(before), isFalse);
      });
    }

    test('409 reads a zone-less server timestamp as UTC', () async {
      final transport = buildTransport(
        MockClient(
          (req) async => http.Response(
            jsonEncode({
              'current': {'id': 'e1', 'updated_at': '2024-06-05T10:00:00.000'},
            }),
            409,
          ),
        ),
      );

      final res = await transport.push([conflictingOp()]);

      final conflict = res.results.single.result as PushConflict;
      expect(conflict.serverTimestamp, DateTime.utc(2024, 6, 5, 10));
    });

    test('batch: a 409 item without the record is a push error', () async {
      final transport = buildTransport(
        MockClient(
          (req) async => http.Response(
            jsonEncode({
              'results': [
                {
                  'opId': 'op-1',
                  'statusCode': 409,
                  'error': {'error': 'version mismatch'},
                },
              ],
            }),
            200,
          ),
        ),
        enableBatch: true,
      );

      final res = await transport.push([conflictingOp()]);

      expect(res.results.single.result, isHttp409Error());
    });

    test('409 prefers `current` over `serverData` when both present', () async {
      final client = MockClient(
        (req) async => http.Response(
          jsonEncode({
            'current': {'id': 'e1', 'name': 'current-wins'},
            'serverData': {'id': 'e1', 'name': 'should-not-win'},
          }),
          409,
        ),
      );
      final transport = buildTransport(client);

      final res = await transport.push([
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
        ),
      ]);

      final c = res.results[0].result as PushConflict;
      expect(c.serverData['name'], 'current-wins');
    });

    test(
      '409 with neither current nor serverData uses raw body as serverData',
      () async {
        final client = MockClient(
          (req) async => http.Response(
            jsonEncode({
              'id': 'e1',
              'name': 'flat-doc',
              'updated_at': '2024-01-15T12:00:00Z',
            }),
            409,
          ),
        );
        final transport = buildTransport(client);

        final res = await transport.push([
          UpsertOp(
            opId: 'op-1',
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'name': 'x'},
          ),
        ]);

        final c = res.results[0].result as PushConflict;
        expect(c.serverData['name'], 'flat-doc');
        expect(
          c.serverTimestamp,
          DateTime.parse('2024-01-15T12:00:00Z').toUtc(),
        );
      },
    );

    test(
      '409 reads ETag header for serverVersion when body lacks one',
      () async {
        final client = MockClient(
          (req) async => http.Response(
            jsonEncode({
              'current': {'id': 'e1', 'name': 'x'},
            }),
            409,
            headers: {'etag': 'W/"42"'},
          ),
        );
        final transport = buildTransport(client);

        final res = await transport.push([
          UpsertOp(
            opId: 'op-1',
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'name': 'x'},
          ),
        ]);

        final c = res.results[0].result as PushConflict;
        expect(c.serverVersion, 'W/"42"');
      },
    );

    test(
      '409 falls back to updated_at (snake) when serverTimestamp missing',
      () async {
        final client = MockClient(
          (req) async => http.Response(
            jsonEncode({
              'current': {'id': 'e1', 'updated_at': '2024-03-04T05:06:07Z'},
            }),
            409,
          ),
        );
        final transport = buildTransport(client);

        final res = await transport.push([
          UpsertOp(
            opId: 'op-1',
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'name': 'x'},
          ),
        ]);

        final c = res.results[0].result as PushConflict;
        expect(
          c.serverTimestamp,
          DateTime.parse('2024-03-04T05:06:07Z').toUtc(),
        );
      },
    );
  });

  group('Delete operation branches', () {
    test('delete 200 returns PushSuccess', () async {
      final client = MockClient((req) async => http.Response('', 200));
      final transport = buildTransport(client);

      final res = await transport.push([
        DeleteOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
        ),
      ]);

      expect(res.results[0].isSuccess, isTrue);
    });

    test('delete unexpected 418 returns PushError', () async {
      final client = MockClient((req) async => http.Response('teapot', 418));
      final transport = buildTransport(client);

      final res = await transport.push([
        DeleteOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
        ),
      ]);

      expect(res.results[0].isError, isTrue);
      expect(
        (res.results[0].result as PushError).error,
        isA<TransportException>().having(
          (e) => e.statusCode,
          'statusCode',
          418,
        ),
      );
    });

    test('delete includes _baseUpdatedAt as query param when set', () async {
      String? sawBase;
      String? sawMethod;
      final client = MockClient((req) async {
        sawMethod = req.method;
        sawBase = req.url.queryParameters['_baseUpdatedAt'];
        return http.Response('', 204);
      });
      final transport = buildTransport(client);

      final base = DateTime.utc(2024, 6, 1, 12);
      await transport.push([
        DeleteOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          baseUpdatedAt: base,
        ),
      ]);

      expect(sawMethod, 'DELETE');
      expect(sawBase, base.toIso8601String());
    });

    test(
      'forcePush delete omits _baseUpdatedAt and sends X-Force-Delete',
      () async {
        Map<String, String>? sawQuery;
        Map<String, String>? sawHeaders;
        final client = MockClient((req) async {
          sawQuery = req.url.queryParameters;
          sawHeaders = req.headers;
          return http.Response('', 204);
        });
        final transport = buildTransport(client);

        await transport.forcePush(
          DeleteOp(
            opId: 'op-1',
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.now().toUtc(),
            baseUpdatedAt: DateTime.utc(2024),
          ),
        );

        expect(sawQuery!.containsKey('_baseUpdatedAt'), isFalse);
        expect(sawHeaders!['X-Force-Delete'], 'true');
      },
    );
  });

  group('Batch push parsing edge cases', () {
    test('batch missing op result yields PushError for that opId', () async {
      final client = MockClient(
        (req) async => http.Response(
          jsonEncode({
            'results': [
              {'opId': 'op-1', 'statusCode': 200},
            ],
          }),
          200,
        ),
      );
      final transport = buildTransport(client, enableBatch: true);

      final ops = [
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'a'},
        ),
        UpsertOp(
          opId: 'op-2',
          kind: 'thing',
          id: 'e2',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'b'},
        ),
      ];
      final res = await transport.push(ops);

      expect(res.results.length, 2);
      expect(res.results[0].isSuccess, isTrue);
      expect(res.results[1].isError, isTrue);
      expect(
        (res.results[1].result as PushError).error.toString(),
        contains('No result for op op-2'),
      );
    });

    test('batch item with 404 returns PushNotFound', () async {
      final client = MockClient(
        (req) async => http.Response(
          jsonEncode({
            'results': [
              {'opId': 'op-1', 'statusCode': 404},
            ],
          }),
          200,
        ),
      );
      final transport = buildTransport(client, enableBatch: true);

      final res = await transport.push([
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
        ),
      ]);

      expect(res.results[0].isNotFound, isTrue);
    });

    test(
      'batch item with 409 + nested error.current parses conflict',
      () async {
        final client = MockClient(
          (req) async => http.Response(
            jsonEncode({
              'results': [
                {
                  'opId': 'op-1',
                  'statusCode': 409,
                  'error': {
                    'current': {
                      'id': 'e1',
                      'name': 'server-version',
                      'updated_at': '2024-02-02T02:02:02Z',
                    },
                    'version': 'v9',
                  },
                },
              ],
            }),
            200,
          ),
        );
        final transport = buildTransport(client, enableBatch: true);

        final res = await transport.push([
          UpsertOp(
            opId: 'op-1',
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'name': 'local'},
          ),
        ]);

        expect(res.results[0].isConflict, isTrue);
        final c = res.results[0].result as PushConflict;
        expect(c.serverData['name'], 'server-version');
        expect(c.serverVersion, 'v9');
      },
    );

    test('batch item with 500 statusCode → PushError', () async {
      final client = MockClient(
        (req) async => http.Response(
          jsonEncode({
            'results': [
              {'opId': 'op-1', 'statusCode': 500},
            ],
          }),
          200,
        ),
      );
      final transport = buildTransport(client, enableBatch: true);

      final res = await transport.push([
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
        ),
      ]);

      expect(res.results[0].isError, isTrue);
      expect(
        (res.results[0].result as PushError).error.toString(),
        contains('500'),
      );
    });

    // `statusCode` is the one field that says what became of the op. A result
    // without it used to count as a 200: the op was acknowledged and left the
    // queue whether the server had applied it or not.
    for (final (label, statusCode) in [
      ('no statusCode', null),
      ('a statusCode that is a string', '200'),
      ('a statusCode that is not an integer', 200.5),
    ]) {
      test('a batch result with $label is that op\'s parse failure, '
          'not a success', () async {
        final client = MockClient(
          (req) async => http.Response(
            jsonEncode({
              'results': [
                {
                  'opId': 'op-1',
                  'statusCode': ?statusCode,
                  'data': {'id': 'e1', 'name': 'ok'},
                  'version': 'v1',
                },
                {'opId': 'op-2', 'statusCode': 200},
              ],
            }),
            200,
          ),
        );
        final transport = buildTransport(client, enableBatch: true);

        final res = await transport.push([
          for (final n in [1, 2])
            UpsertOp(
              opId: 'op-$n',
              kind: 'thing',
              id: 'e$n',
              localTimestamp: DateTime.now().toUtc(),
              payloadJson: const {'name': 'x'},
            ),
        ]);

        final error = (res.results[0].result as PushError).error;
        expect(
          error,
          isA<TransportException>()
              .having((e) => e.statusCode, 'statusCode', 0)
              .having((e) => e.cause, 'cause', isA<FormatException>()),
        );
        // Counted against the op's retry budget: the server's answer is at
        // fault, not the network.
        expect(SyncErrorInfo.fromError(error).isEnvironmental, isFalse);
        expect(res.results[1].isSuccess, isTrue);
      });
    }

    for (final (label, data) in [
      ('an acknowledgement', {'ok': true}),
      ('a string', 'saved'),
      ('a list', [1, 2]),
    ]) {
      test('a batch success whose data is $label is a success without a '
          'version, for that op alone', () async {
        final client = MockClient(
          (req) async => http.Response(
            jsonEncode({
              'results': [
                {'opId': 'op-1', 'statusCode': 200, 'data': data},
                {
                  'opId': 'op-2',
                  'statusCode': 200,
                  'data': {'id': 'e2'},
                },
              ],
            }),
            200,
          ),
        );
        final transport = buildTransport(client, enableBatch: true);

        final res = await transport.push([
          for (final n in [1, 2])
            UpsertOp(
              opId: 'op-$n',
              kind: 'thing',
              id: 'e$n',
              localTimestamp: DateTime.now().toUtc(),
              payloadJson: const {'name': 'x'},
            ),
        ]);

        expect((res.results[0].result as PushSuccess).serverData, isNull);
        expect((res.results[1].result as PushSuccess).serverData, {'id': 'e2'});
      });
    }

    test('batch version coerces non-string (int) to string', () async {
      final client = MockClient(
        (req) async => http.Response(
          jsonEncode({
            'results': [
              {'opId': 'op-1', 'statusCode': 200, 'version': 42},
            ],
          }),
          200,
        ),
      );
      final transport = buildTransport(client, enableBatch: true);

      final res = await transport.push([
        UpsertOp(
          opId: 'op-1',
          kind: 'thing',
          id: 'e1',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: const {'name': 'x'},
        ),
      ]);

      final ok = res.results[0].result as PushSuccess;
      expect(ok.serverVersion, '42');
    });

    test(
      'batch response missing `results` key returns PushError per op',
      () async {
        final client = MockClient(
          (req) async => http.Response(jsonEncode({}), 200),
        );
        final transport = buildTransport(client, enableBatch: true);

        final res = await transport.push([
          UpsertOp(
            opId: 'op-1',
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'name': 'x'},
          ),
        ]);

        expect(res.results[0].isError, isTrue);
        expect(
          (res.results[0].result as PushError).error.toString(),
          contains('No result for op'),
        );
      },
    );

    test('batch malformed JSON wraps to NetworkException PushError', () async {
      final client = MockClient((req) async => http.Response('not-json{', 200));
      final transport = buildTransport(client, enableBatch: true);

      // _pushBatchChunk catches non-SyncException errors and rethrows as
      // NetworkException. That propagates out of push() (no per-op result
      // wrapping for batch failures), so expect the throw.
      await expectLater(
        transport.push([
          UpsertOp(
            opId: 'op-1',
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'name': 'x'},
          ),
        ]),
        throwsA(isA<NetworkException>()),
      );
    });

    test('batch non-2xx (after retries) throws TransportException', () async {
      final client = MockClient((req) async => http.Response('bad', 400));
      final transport = buildTransport(client, enableBatch: true);

      await expectLater(
        transport.push([
          UpsertOp(
            opId: 'op-1',
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: const {'name': 'x'},
          ),
        ]),
        throwsA(
          isA<TransportException>().having(
            (e) => e.statusCode,
            'statusCode',
            400,
          ),
        ),
      );
    });

    test('batchSize below 1 is rejected when the transport is made', () {
      // Chunks of no operations never got to the end of the queue: the push
      // looped forever, collecting empty chunks.
      for (final size in [0, -1]) {
        expect(
          () => buildTransport(
            MockClient((req) async => http.Response('', 200)),
            enableBatch: true,
            batchSize: size,
          ),
          throwsArgumentError,
        );
      }
    });

    test('batch chunks larger payloads by batchSize', () async {
      final chunkSizes = <int>[];
      final client = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, Object?>;
        final ops = body['ops'] as List;
        chunkSizes.add(ops.length);
        return http.Response(
          jsonEncode({
            'results': ops
                .cast<Map<String, Object?>>()
                .map((op) => {'opId': op['opId'], 'statusCode': 200})
                .toList(),
          }),
          200,
        );
      });
      final transport = buildTransport(client, enableBatch: true, batchSize: 2);

      final ops = List.generate(
        5,
        (i) => UpsertOp(
          opId: 'op-$i',
          kind: 'thing',
          id: 'e$i',
          localTimestamp: DateTime.now().toUtc(),
          payloadJson: {'i': i},
        ),
      );
      final res = await transport.push(ops);

      expect(res.results.length, 5);
      expect(chunkSizes, [2, 2, 1]);
    });
  });

  group('Fetch parsing edge cases', () {
    test('fetch malformed JSON body returns FetchError(TransportException), '
        'not FetchError(NetworkException)', () async {
      // Updated expectation: malformed bodies on 200 are a server-side
      // data-shape problem, not a network failure. They must be reported
      // as TransportException (parseError factory), so callers debugging
      // "why is the network flaky?" don't get a misleading signal.
      final client = MockClient((req) async => http.Response('not-json{', 200));
      final transport = buildTransport(client);

      final res = await transport.fetch(kind: 'thing', id: 'e1');

      expect(res, isA<FetchError>());
      final err = (res as FetchError).error;
      expect(err, isA<TransportException>());
      expect(err, isNot(isA<NetworkException>()));
      final te = err as TransportException;
      expect(te.statusCode, 0);
      expect(te.responseBody, 'not-json{');
      expect(te.cause, isA<FormatException>());
    });

    test('fetch 5xx returns FetchError(TransportException)', () async {
      final client = MockClient((req) async => http.Response('boom', 500));
      final transport = buildTransport(client);

      final res = await transport.fetch(kind: 'thing', id: 'e1');

      expect(res, isA<FetchError>());
      final err = res as FetchError;
      expect(err.error, isA<TransportException>());
      expect((err.error as TransportException).statusCode, 500);
    });

    test('fetch 400 returns FetchError(TransportException)', () async {
      final client = MockClient((req) async => http.Response('bad', 400));
      final transport = buildTransport(client);

      final res = await transport.fetch(kind: 'thing', id: 'e1');

      expect(res, isA<FetchError>());
      expect(((res as FetchError).error as TransportException).statusCode, 400);
    });

    test('fetch surfaces ETag as version on success', () async {
      final client = MockClient(
        (req) async => http.Response(
          jsonEncode({'id': 'e1', 'name': 'x'}),
          200,
          headers: {'etag': 'W/"3"'},
        ),
      );
      final transport = buildTransport(client);

      final res = await transport.fetch(kind: 'thing', id: 'e1');

      expect(res, isA<FetchSuccess>());
      expect((res as FetchSuccess).version, 'W/"3"');
    });
  });

  group('Retry behavior', () {
    test('Retry-After header (seconds) is honored', () async {
      var attempts = 0;
      final delays = <Duration>[];
      Stopwatch? sw;
      final client = MockClient((req) async {
        attempts++;
        if (sw != null) delays.add(sw!.elapsed);
        sw = Stopwatch()..start();
        if (attempts < 2) {
          return http.Response('slow down', 429, headers: {'retry-after': '0'});
        }
        return http.Response(
          jsonEncode({'items': <Map<String, Object?>>[]}),
          200,
        );
      });
      final transport = buildTransport(client);

      final page = await transport.pull(
        kind: 'thing',
        updatedSince: DateTime.utc(2024),
        pageSize: 10,
      );

      expect(page.items, isEmpty);
      expect(attempts, 2);
    });

    // RFC 9110 lets `Retry-After` be a date as well. It was read as seconds
    // only: a date was ignored and the retry went out after the shortest
    // backoff, however long the server had asked to wait. A wait longer than
    // backoffMax is not waited out inside the call (RT-2): the request fails
    // at once and carries it, for the engine to come back then.
    for (final (label, headers) in [
      (
        'measured from the response\'s own Date',
        () => {
          // A server clock far from the device's: only the difference counts.
          'date': 'Sun, 06 Nov 1994 08:49:37 GMT',
          'retry-after': 'Sun, 06 Nov 1994 08:50:37 GMT',
        },
      ),
      (
        'measured from the device clock without a Date',
        () => {
          'retry-after': HttpDate.format(
            DateTime.now().add(const Duration(minutes: 1)),
          ),
        },
      ),
    ]) {
      test('Retry-After as an HTTP-date is honoured, $label', () async {
        final waited = Stopwatch();
        var attempts = 0;
        final client = MockClient((req) async {
          attempts++;
          if (attempts == 1) {
            waited.start();
            return http.Response('slow down', 429, headers: headers());
          }
          waited.stop();
          return http.Response(jsonEncode({'items': <Object?>[]}), 200);
        });
        final transport = buildTransport(
          client,
          maxRetries: 1,
          backoffMax: const Duration(milliseconds: 300),
        );

        final error = await transport
            .pull(kind: 'thing', updatedSince: DateTime.utc(2024), pageSize: 10)
            .then<Object?>((_) => null, onError: (Object e) => e);

        // The minute it asked for — neither cut to backoffMax nor waited out.
        expect(attempts, 1);
        expect(
          error,
          isA<TransportException>()
              .having((e) => e.statusCode, 'statusCode', 429)
              .having(
                (e) => e.retryAfter?.inSeconds,
                'retryAfter',
                inInclusiveRange(58, 60),
              ),
        );
      });
    }

    group('RT-2: a Retry-After longer than backoffMax', () {
      test('fails the request at once, carrying the wait, on a push', () async {
        var attempts = 0;
        final client = MockClient((req) async {
          attempts++;
          return http.Response(
            'down for maintenance',
            503,
            headers: {'retry-after': '120'},
          );
        });
        final transport = buildTransport(
          client,
          maxRetries: 3,
          backoffMax: const Duration(seconds: 1),
        );

        final result = await transport.push([
          UpsertOp.create(
            kind: 'thing',
            id: 'e1',
            localTimestamp: DateTime.utc(2024),
            payloadJson: const {'id': 'e1'},
          ),
        ]);

        expect(attempts, 1, reason: 'not asked again before it allows');
        final error = (result.results.single.result as PushError).error;
        expect(
          error,
          isA<TransportException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having(
                (e) => e.retryAfter,
                'retryAfter',
                const Duration(seconds: 120),
              ),
        );
        expect(SyncErrorInfo.fromError(error).isEnvironmental, isTrue);
      });

      test(
        'with the retries used up, the error carries a shorter one too',
        () async {
          final client = MockClient(
            (req) async =>
                http.Response('slow down', 429, headers: {'retry-after': '2'}),
          );
          final transport = buildTransport(
            client,
            maxRetries: 0,
            backoffMax: const Duration(seconds: 5),
          );

          final error = await transport
              .fetch(kind: 'thing', id: 'e1')
              .then((result) => (result as FetchError).error);

          expect(
            (error as TransportException).retryAfter,
            const Duration(seconds: 2),
          );
        },
      );

      test('a shorter one is waited for, and the request sent again', () async {
        var attempts = 0;
        final waited = Stopwatch();
        final client = MockClient((req) async {
          attempts++;
          if (attempts == 1) {
            waited.start();
            return http.Response(
              'slow down',
              503,
              headers: {'retry-after': '1'},
            );
          }
          waited.stop();
          return http.Response(jsonEncode({'items': <Object?>[]}), 200);
        });
        final transport = buildTransport(
          client,
          maxRetries: 2,
          backoffMax: const Duration(seconds: 2),
        );

        await transport.pull(
          kind: 'thing',
          updatedSince: DateTime.utc(2024),
          pageSize: 10,
        );

        expect(attempts, 2);
        expect(
          waited.elapsed,
          greaterThanOrEqualTo(const Duration(seconds: 1)),
        );
      });
    });

    test('network failure exhausts retries → throws NetworkException with attempt count', () async {
      var attempts = 0;
      final client = MockClient((req) async {
        attempts++;
        throw http.ClientException('boom');
      });
      final transport = buildTransport(client, maxRetries: 2);

      try {
        await transport.pull(
          kind: 'thing',
          updatedSince: DateTime.utc(2024),
          pageSize: 10,
        );
        fail('expected NetworkException');
      } on NetworkException catch (e) {
        expect(e.message, contains('Request failed after'));
      }
      // initial + 2 retries == 3
      expect(attempts, 3);
    });

    test(
      'TransportException.parseError carries body, cause, and sentinel status',
      () async {
        // Pin the contract of the new parse-error factory so future changes
        // can't silently flip its shape. statusCode == 0 is the agreed
        // sentinel meaning "no HTTP status; parse failed".
        const cause = FormatException('bad json');
        final ex = TransportException.parseError('raw-body', cause);
        expect(ex.statusCode, 0);
        expect(ex.responseBody, 'raw-body');
        expect(ex.cause, same(cause));
        expect(ex, isA<SyncException>());
      },
    );

    test(
      'pull parse error is a SyncException (catchable as the unified base)',
      () async {
        // Parity check with httpError: both flavors of TransportException
        // must be catchable via the SyncException base, so callers wrapping
        // sync logic in one try/catch don't have to special-case parse
        // failures vs HTTP failures.
        final client = MockClient(
          (req) async => http.Response('not-json{', 200),
        );
        final transport = buildTransport(client);

        try {
          await transport.pull(
            kind: 'thing',
            updatedSince: DateTime.utc(2024),
            pageSize: 10,
          );
          fail('expected SyncException');
        } on SyncException catch (e) {
          expect(e, isA<TransportException>());
        }
      },
    );

    test('5xx retried until budget exhausted then propagated', () async {
      var attempts = 0;
      final client = MockClient((req) async {
        attempts++;
        return http.Response('boom', 503);
      });
      final transport = buildTransport(client, maxRetries: 2);

      await expectLater(
        transport.pull(
          kind: 'thing',
          updatedSince: DateTime.utc(2024),
          pageSize: 10,
        ),
        throwsA(isA<TransportException>()),
      );

      // initial + 2 retries = 3
      expect(attempts, 3);
    });

    test('503 labelled charset=ascii with non-ASCII bytes still throws '
        'TransportException(503) instead of FormatException', () async {
      final client = MockClient(
        (req) async => http.Response.bytes(
          const [0x43, 0x61, 0x66, 0xE9], // "Caf" + 0xE9 (non-ASCII)
          503,
          headers: const {'content-type': 'text/html; charset=ascii'},
        ),
      );
      final transport = buildTransport(client, maxRetries: 0);

      await expectLater(
        transport.pull(
          kind: 'thing',
          updatedSince: DateTime.utc(2024),
          pageSize: 10,
        ),
        throwsA(
          isA<TransportException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.responseBody, 'responseBody', isNotNull),
        ),
      );
    });
  });
}
