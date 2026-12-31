import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

import '../e2e/helpers/test_database.dart';

final _base = Uri.parse('https://api.example.com');

UpsertOp _op(String id, [Map<String, Object?>? data, String kind = 'events']) =>
    UpsertOp(
      opId: 'op-$id',
      kind: kind,
      id: id,
      localTimestamp: DateTime.utc(2026, 10, 1, 12),
      payloadJson: data ?? {'id': id, 'msg': 'hello'},
    );

String _decodeBody(http.Request r) => r.headers['Content-Encoding'] == 'gzip'
    ? utf8.decode(gzip.decode(r.bodyBytes))
    : utf8.decode(r.bodyBytes);

List<Map<String, Object?>> _opsIn(String json) =>
    ((jsonDecode(json) as Map)['ops'] as List).cast<Map<String, Object?>>();

http.Response _batchOk(http.Request r) => http.Response(
  jsonEncode({
    'results': [
      for (final op in _opsIn(_decodeBody(r)))
        {'opId': op['opId'], 'statusCode': 200},
    ],
  }),
  200,
  headers: {'content-type': 'application/json'},
);

RestTransport _transport(
  MockClientHandler handler, {
  bool batch = false,
  int batchSize = 100,
  int? maxBytes,
  int concurrency = 1,
  bool compress = false,
  int threshold = 1024,
  AuthTokenProvider? token,
  AuthTokenProvider? refresh,
}) => RestTransport(
  base: _base,
  token: token ?? () async => 'Bearer test',
  refreshToken: refresh,
  client: MockClient(handler),
  backoffMin: const Duration(milliseconds: 1),
  backoffMax: const Duration(milliseconds: 5),
  maxRetries: 3,
  pushConcurrency: concurrency,
  enableBatch: batch,
  batchSize: batchSize,
  maxBatchBytes: maxBytes,
  compressRequests: compress,
  compressionThresholdBytes: threshold,
);

void main() {
  group('RestTransport gzip compression', () {
    test('rejects invalid threshold and maxBatchBytes', () {
      Future<String> tok() async => 'Bearer t';
      for (final make in [
        () => RestTransport(
          base: _base,
          token: tok,
          compressionThresholdBytes: -1,
        ),
        () => RestTransport(base: _base, token: tok, maxBatchBytes: 0),
        () => RestTransport(base: _base, token: tok, maxBatchBytes: -10),
      ]) {
        expect(make, throwsArgumentError);
      }
    });

    test('PUT compresses above threshold and skips otherwise', () async {
      final seen = <http.Request>[];
      Future<http.Response> ok(http.Request r) async {
        seen.add(r);
        return http.Response('{}', 200);
      }

      final note = 'compressible-text-' * 40;
      final t = _transport(ok, compress: true, threshold: 128);
      final op = _op('1', {'id': '1', 'n': note});
      expect((await t.push([op])).allSuccess, isTrue);

      final req = seen.last;
      final raw = jsonEncode(op.payloadJson);
      expect((req.method, req.headers['Content-Encoding']), ('PUT', 'gzip'));
      expect(utf8.decode(gzip.decode(req.bodyBytes)), raw);
      expect(req.bodyBytes.length, lessThan(utf8.encode(raw).length));

      for (final (compress, threshold, plainOp) in [
        (true, 1024, _op('small')),
        (true, 0, _op('tiny', {'a': 1})),
        (false, 1, _op('plain', {'id': 'plain', 'v': 'x' * 5000})),
      ]) {
        await _transport(
          ok,
          compress: compress,
          threshold: threshold,
        ).push([plainOp]);
        expect(seen.last.headers.containsKey('Content-Encoding'), isFalse);
        expect(jsonDecode(seen.last.body), plainOp.payloadJson);
      }
    });

    test(
      'batch compresses sync (<32 KiB) and Isolate.run (>=32 KiB)',
      () async {
        final seen = <http.Request>[];
        final t = _transport(
          (r) async {
            seen.add(r);
            return _batchOk(r);
          },
          batch: true,
          compress: true,
          threshold: 256,
        );

        final small = [
          for (var i = 0; i < 10; i++)
            _op('s-$i', {'id': 's-$i', 'v': 'a' * 90}),
        ];
        expect((await t.push(small)).allSuccess, isTrue);
        expect(seen.last.headers['Content-Encoding'], 'gzip');
        expect(_opsIn(_decodeBody(seen.last)), hasLength(10));

        final blob = 'telemetry-payload-segment-' * 2000;
        final big = _op('b', {'id': 'b', 'v': blob});
        expect((await t.push([big])).allSuccess, isTrue);
        final req = seen.last;
        expect(req.headers['Content-Encoding'], 'gzip');
        final raw = utf8.decode(gzip.decode(req.bodyBytes));
        expect(utf8.encode(raw).length, greaterThan(32 * 1024));
        expect(req.bodyBytes.length, lessThan(utf8.encode(raw).length));
        expect((_opsIn(raw).single['payload']! as Map)['v'], blob);
      },
    );

    test(
      'retries and 401 refresh reuse gzip bytes and idempotency key',
      () async {
        final seen =
            <({String? enc, String? auth, String? key, Uint8List bytes})>[];
        var calls = 0;
        final t = _transport(
          (r) async {
            seen.add((
              enc: r.headers['Content-Encoding'],
              auth: r.headers['Authorization'],
              key: r.headers['X-Idempotency-Key'],
              bytes: Uint8List.fromList(r.bodyBytes),
            ));
            return switch (++calls) {
              1 => http.Response('unauth', 401),
              2 => http.Response('busy', 503),
              _ => http.Response('{}', 200),
            };
          },
          compress: true,
          threshold: 64,
          token: () async => 'Bearer old',
          refresh: () async => 'Bearer fresh',
        );

        String? plainKey;
        final plain = _transport((r) async {
          plainKey = r.headers['X-Idempotency-Key'];
          return http.Response('{}', 200);
        });

        final op = _op('r1', {'id': 'r1', 'd': 'abc' * 60});
        expect(await plain.forcePush(op), isA<PushSuccess>());
        expect(await t.forcePush(op), isA<PushSuccess>());
        expect(seen.map((a) => a.auth), [
          'Bearer old',
          'Bearer fresh',
          'Bearer fresh',
        ]);
        for (final a in seen) {
          expect((a.enc, a.key), ('gzip', plainKey));
          expect(a.bytes, seen.first.bytes);
        }

        // Same-origin 308 redirect preserves Content-Encoding: gzip & bytes.
        final redirected = <({Uri url, String? enc, Uint8List bytes})>[];
        final redir = _transport(
          (r) async {
            redirected.add((
              url: r.url,
              enc: r.headers['Content-Encoding'],
              bytes: Uint8List.fromList(r.bodyBytes),
            ));
            if (redirected.length == 1) {
              return http.Response(
                '',
                308,
                headers: {'location': '/v2${r.url.path}'},
              );
            }
            return http.Response('{}', 200);
          },
          compress: true,
          threshold: 64,
        );
        expect((await redir.push([op])).allSuccess, isTrue);
        expect(redirected, hasLength(2));
        expect(redirected[1].url.path, '/v2/events/r1');
        expect(redirected[1].enc, 'gzip');
        expect(redirected[1].bytes, redirected[0].bytes);
      },
    );
  });

  group('RestTransport maxBatchBytes', () {
    Future<List<String>> pushBodies(
      List<Op> ops, {
      int batchSize = 10,
      int? maxBytes,
    }) async {
      final bodies = <String>[];
      final t = _transport(
        (r) async {
          bodies.add(r.body);
          return _batchOk(r);
        },
        batch: true,
        batchSize: batchSize,
        maxBytes: maxBytes,
      );
      expect((await t.push(ops)).allSuccess, isTrue);
      return bodies;
    }

    test('UTF-8 byte boundary and batchSize limit', () async {
      final pair = [
        _op('1', {'id': '1', 't': 'şğüöçı🚀'}),
        _op('2', {'id': '2', 't': 'şğüöçı🚀'}),
      ];
      final exact = utf8.encode((await pushBodies(pair)).single).length;
      expect(await pushBodies(pair, maxBytes: exact), hasLength(1));

      final split = await pushBodies(pair, maxBytes: exact - 1);
      expect(split, hasLength(2));
      for (final b in split) {
        expect(utf8.encode(b).length, lessThanOrEqualTo(exact - 1));
      }

      final byCount = await pushBodies(
        [
          for (var i = 0; i < 4; i++) _op('c-$i'),
          DeleteOp(
            opId: 'op-del',
            kind: 'events',
            id: 'del-1',
            localTimestamp: DateTime.utc(2026, 10, 1, 12),
            baseUpdatedAt: DateTime.utc(2026, 10, 1, 11),
          ),
        ],
        batchSize: 2,
        maxBytes: 100 * 1024,
      );
      expect([for (final b in byCount) _opsIn(b).length], [2, 2, 1]);
      final delJson = _opsIn(byCount.last).single;
      expect(delJson['type'], 'delete');
      expect(delJson['baseUpdatedAt'], '2026-10-01T11:00:00.000Z');
    });

    test('oversized op, deterministic concurrency, and per-op bad JSON', () async {
      final chunks = <List<String>>[];
      final singleBig = _transport(
        (r) async {
          chunks.add([for (final o in _opsIn(r.body)) o['opId']! as String]);
          return _batchOk(r);
        },
        batch: true,
        batchSize: 50,
        maxBytes: 220,
      );
      final bigRes = await singleBig.push([
        _op('s1', {'id': 's1'}),
        _op('big', {'id': 'big', 'blob': 'X' * 600}),
        _op('s2', {'id': 's2'}),
      ]);
      expect(bigRes.allSuccess, isTrue);
      expect(bigRes.results.map((r) => r.opId), ['op-s1', 'op-big', 'op-s2']);
      expect(chunks, [
        ['op-s1'],
        ['op-big'],
        ['op-s2'],
      ]);

      // Deterministic barrier: release once 2 concurrent chunks are in flight.
      var active = 0;
      var peak = 0;
      final twoInFlight = Completer<void>();
      final par = _transport(
        (r) async {
          if (++active > peak) peak = active;
          if (active >= 2 && !twoInFlight.isCompleted) twoInFlight.complete();
          await twoInFlight.future.timeout(const Duration(seconds: 5));
          active--;
          return _batchOk(r);
        },
        batch: true,
        maxBytes: 260,
        concurrency: 3,
      );
      final ops = [
        for (var i = 0; i < 6; i++) _op('p-$i', {'id': 'p-$i', 'p': 'v' * 60}),
      ];
      final parRes = await par.push(ops);
      expect(parRes.allSuccess, isTrue);
      expect(parRes.results.map((r) => r.opId), [
        for (var i = 0; i < 6; i++) 'op-p-$i',
      ]);
      expect(peak, greaterThanOrEqualTo(2));

      // Per-op unencodable JSON in multi-chunk batch preserves chunk 1 & 2 and
      // returns a non-environmental PushError(TransportException) in order.
      final sentChunks = <List<String>>[];
      final badBatch = _transport(
        (r) async {
          sentChunks.add([
            for (final o in _opsIn(r.body)) o['opId']! as String,
          ]);
          return _batchOk(r);
        },
        batch: true,
        batchSize: 2,
      );
      final res = await badBatch.push([
        _op('ok1'),
        _op('ok2'),
        _op('bad', {'id': 'bad', 'cycle': Object()}),
        _op('ok3'),
      ]);
      expect(sentChunks, [
        ['op-ok1', 'op-ok2'],
        ['op-ok3'],
      ]);
      expect(res.results.map((r) => r.opId), [
        'op-ok1',
        'op-ok2',
        'op-bad',
        'op-ok3',
      ]);
      expect(res.results[0].isSuccess, isTrue);
      expect(res.results[1].isSuccess, isTrue);
      expect(res.results[3].isSuccess, isTrue);
      final badErr = (res.results[2].result as PushError).error;
      expect(badErr, isA<TransportException>());
      expect(SyncErrorInfo.fromError(badErr).isEnvironmental, isFalse);
    });
  });

  test(
    'RestTransport + SyncEngine wire batch, byte budget & gzip options',
    () async {
      final reqs = <http.Request>[];
      final db = TestDatabase();
      addTearDown(db.close);

      final transport = RestTransport(
        base: _base,
        token: () async => 'Bearer telemetry',
        client: MockClient((r) async {
          reqs.add(r);
          return _batchOk(r);
        }),
        enableBatch: true,
        maxBatchBytes: 400,
        compressRequests: true,
        compressionThresholdBytes: 64,
        maxRetries: 0,
      );
      addTearDown(transport.close);
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: transport,
        outboxOnlyKinds: const {'telemetry'},
        config: const SyncConfig(pullEnabled: false),
      );
      addTearDown(engine.dispose);

      for (var i = 0; i < 4; i++) {
        await db.outbox.enqueue(
          _op('t-$i', {'id': 't-$i', 'e': 'clear_' * 15}, 'telemetry'),
        );
      }
      final stats = await engine.sync();
      expect((stats.pushed, stats.pulled, stats.errors), (4, 0, 0));
      expect(await db.outbox.take(), isEmpty);
      expect(await db.cursors.getLastFullResync(), isNull);
      expect(reqs.length, greaterThan(1));
      for (final r in reqs) {
        expect(
          (r.method, r.url.path, r.headers['Content-Encoding']),
          ('POST', '/batch', 'gzip'),
        );
        expect(utf8.encode(_decodeBody(r)).length, lessThanOrEqualTo(400));
      }
    },
  );
}
