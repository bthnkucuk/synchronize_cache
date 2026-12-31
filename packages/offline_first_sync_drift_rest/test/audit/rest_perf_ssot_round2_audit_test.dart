// Deterministic batch partial-progress, clock SSOT, and zero-copy/URI-caching
// regression suite for `offline_first_sync_drift_rest` (SC-18..SC-19).
//
// Guards all verified invariants with zero wall-clock timing flakiness.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

final _baseUri = Uri.parse('https://api.example.com/v1');
final _fixedNow = DateTime.utc(2020, 1, 1, 12);

UpsertOp _upsert(String id) => UpsertOp(
  opId: 'op-$id',
  kind: 'todos',
  id: id,
  localTimestamp: _fixedNow,
  payloadJson: {
    'id': id,
    'name': 'Todo $id',
    'updated_at': _fixedNow.toIso8601String(),
  },
);

/// Observes direct [JsonUtf8Encoder] consumption vs eager `Map.from` copying:
/// `Map.from` / `{...m}` only invokes `forEach`/`keys` (0 `isEmpty`/`length`
/// reads on the source map), whereas direct `JsonUtf8Encoder.convert(m)` reads
/// `m.isEmpty` and `m.length` directly on [op.payloadJson].
final class _DirectEncodeProbeMap extends MapBase<String, Object?> {
  _DirectEncodeProbeMap(this._inner);

  final Map<String, Object?> _inner;
  int isEmptyReads = 0;
  int lengthReads = 0;
  int mutations = 0;

  @override
  bool get isEmpty {
    isEmptyReads++;
    return _inner.isEmpty;
  }

  @override
  int get length {
    lengthReads++;
    return _inner.length;
  }

  @override
  Object? operator [](Object? key) => _inner[key];

  @override
  void operator []=(String key, Object? value) {
    mutations++;
    _inner[key] = value;
  }

  @override
  void clear() {
    mutations++;
    _inner.clear();
  }

  @override
  Iterable<String> get keys => _inner.keys;

  @override
  Object? remove(Object? key) {
    mutations++;
    return _inner.remove(key);
  }
}

/// Wraps a [Uri] to count repeated `pathSegments` and `queryParameters`
/// getter invocations across multiple requests.
final class _CountingUri implements Uri {
  _CountingUri(this._inner);

  final Uri _inner;
  int pathSegmentsReads = 0;
  int queryParametersReads = 0;

  @override
  List<String> get pathSegments {
    pathSegmentsReads++;
    return _inner.pathSegments;
  }

  @override
  Map<String, String> get queryParameters {
    queryParametersReads++;
    return _inner.queryParameters;
  }

  @override
  String get authority => _inner.authority;

  @override
  UriData? get data => _inner.data;

  @override
  String get fragment => _inner.fragment;

  @override
  bool get hasAbsolutePath => _inner.hasAbsolutePath;

  @override
  bool get hasAuthority => _inner.hasAuthority;

  @override
  bool get hasEmptyPath => _inner.hasEmptyPath;

  @override
  bool get hasFragment => _inner.hasFragment;

  @override
  bool get hasPort => _inner.hasPort;

  @override
  bool get hasQuery => _inner.hasQuery;

  @override
  bool get hasScheme => _inner.hasScheme;

  @override
  String get host => _inner.host;

  @override
  bool get isAbsolute => _inner.isAbsolute;

  @override
  bool isScheme(String scheme) => _inner.isScheme(scheme);

  @override
  Uri normalizePath() => _inner.normalizePath();

  @override
  String get origin => _inner.origin;

  @override
  String get path => _inner.path;

  @override
  int get port => _inner.port;

  @override
  String get query => _inner.query;

  @override
  Map<String, List<String>> get queryParametersAll => _inner.queryParametersAll;

  @override
  Uri removeFragment() => _inner.removeFragment();

  @override
  Uri replace({
    String? scheme,
    String? userInfo,
    String? host,
    int? port,
    String? path,
    Iterable<String>? pathSegments,
    String? query,
    Map<String, dynamic>? queryParameters,
    String? fragment,
  }) => _inner.replace(
    scheme: scheme,
    userInfo: userInfo,
    host: host,
    port: port,
    path: path,
    pathSegments: pathSegments,
    query: query,
    queryParameters: queryParameters,
    fragment: fragment,
  );

  @override
  Uri resolve(String reference) => _inner.resolve(reference);

  @override
  Uri resolveUri(Uri reference) => _inner.resolveUri(reference);

  @override
  String get scheme => _inner.scheme;

  @override
  String toFilePath({bool? windows}) => _inner.toFilePath(windows: windows);

  @override
  String get userInfo => _inner.userInfo;

  @override
  String toString() => _inner.toString();
}

void main() {
  group('SC-18: RestTransport._pushBatch discards already-succeeded chunks on '
      'later chunk failure', () {
    test('when chunk 1 succeeds (200 OK) and chunk 2 fails (503), push() '
        'preserves chunk 1 PushSuccess results instead of throwing and '
        'forcing re-upload of already-applied ops', () async {
      var chunkCall = 0;
      final client = MockClient((request) async {
        chunkCall++;
        if (chunkCall == 1) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'results': [
                  {
                    'opId': 'op-1',
                    'statusCode': 200,
                    'data': {
                      'id': '1',
                      'updated_at': _fixedNow.toIso8601String(),
                    },
                  },
                  {
                    'opId': 'op-2',
                    'statusCode': 200,
                    'data': {
                      'id': '2',
                      'updated_at': _fixedNow.toIso8601String(),
                    },
                  },
                ],
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('Service Unavailable', 503);
      });
      addTearDown(client.close);

      final transport = RestTransport(
        base: _baseUri,
        token: () => 'Bearer ok',
        client: client,
        enableBatch: true,
        batchSize: 2,
        maxRetries: 0,
      );
      addTearDown(transport.close);

      // Single-op mode returns BatchPushResult([Success, Success, Error, Error])
      // so PushService immediately acks op-1 & op-2. Batch mode throws and
      // discards op-1 & op-2's already-committed server responses.
      BatchPushResult? result;
      Object? thrown;
      try {
        result = await transport.push([
          _upsert('1'),
          _upsert('2'),
          _upsert('3'),
          _upsert('4'),
        ]);
      } on Object catch (error) {
        thrown = error;
      }

      expect(
        thrown,
        isNull,
        reason:
            'Chunk 1 already committed op-1 & op-2 on the server, but '
            '_pushBatch threw $thrown and discarded their PushSuccess '
            'results (forcing PushService to re-upload them next sync).',
      );
      expect(result!.results[0].isSuccess, isTrue);
      expect(result.results[1].isSuccess, isTrue);
      expect(result.results[2].isError, isTrue);
      expect(result.results[3].isError, isTrue);
    });
  });

  group(
    'SC-19: RestTransport clock SSOT bypass & redundant per-request work',
    () {
      test('SC-19a: HTTP-date Retry-After without Date header uses clock.now() '
          'instead of wall-clock DateTime.now()', () {
        FakeAsync(initialTime: _fixedNow).run((async) {
          var attempts = 0;
          final client = MockClient((_) async {
            attempts++;
            if (attempts == 1) {
              // 5 seconds ahead of clock.now() (2020-01-01T12:00:00Z),
              // without a `Date` response header.
              return http.Response(
                'busy',
                503,
                headers: {'retry-after': 'Wed, 01 Jan 2020 12:00:05 GMT'},
              );
            }
            return http.Response.bytes(
              utf8.encode(jsonEncode({'items': <Object?>[]})),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          });
          final transport = RestTransport(
            base: _baseUri,
            token: () => 'Bearer ok',
            client: client,
            backoffMin: const Duration(seconds: 1),
            backoffMax: const Duration(seconds: 30),
            maxRetries: 1,
          );
          try {
            PullPage? completedPage;
            unawaited(
              transport
                  .pull(kind: 'todos', updatedSince: _fixedNow, pageSize: 10)
                  .then((page) => completedPage = page),
            );
            async
              ..flushMicrotasks()
              ..elapse(const Duration(seconds: 2))
              ..flushMicrotasks();

            // At t = 2s, a 5s Retry-After must NOT have retried yet.
            expect(
              attempts,
              1,
              reason:
                  '_retryAfter uses DateTime.now().toUtc() instead of '
                  'clock.now().toUtc(); against the past fixed clock, '
                  'until.difference(DateTime.now()) became negative (0s) and '
                  'retried immediately (attempts at t=2s: $attempts).',
            );

            // Advance remaining 3s so the scheduled retry finishes cleanly
            // before `transport.close()` in `finally` (avoiding unhandled
            // `_closedError` rejections once SC-19a is fixed).
            async
              ..elapse(const Duration(seconds: 3))
              ..flushMicrotasks();
            expect(attempts, 2);
            expect(completedPage?.items, isEmpty);
          } finally {
            transport.close();
            client.close();
          }
        });
      });

      test('SC-19b: timestamp-less 409 conflict stamps serverTimestamp from '
          'clock.now() instead of wall-clock DateTime.now()', () async {
        final client = MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(jsonEncode({'id': '1', 'name': 'from-server'})),
            409,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        );
        addTearDown(client.close);

        final transport = RestTransport(
          base: _baseUri,
          token: () => 'Bearer ok',
          client: client,
          maxRetries: 0,
        );
        addTearDown(transport.close);

        final result = await withClock(
          Clock.fixed(_fixedNow),
          () => transport.push([_upsert('1')]),
        );
        final conflict = result.results.single.result as PushConflict;

        expect(
          conflict.serverTimestamp,
          _fixedNow,
          reason:
              '_parseConflictMap falls back to DateTime.now().toUtc() instead '
              'of clock.now().toUtc() (actual: ${conflict.serverTimestamp}).',
        );
      });

      test(
        'SC-19c: RestTransport avoids unconditional Map.from copy on creates/'
        'force-push and caches immutable base Uri pathSegments/queryParameters',
        () async {
          final countingBase = _CountingUri(
            Uri.parse('https://api.example.com/v1?tenant=acme'),
          );
          final client = MockClient(
            (_) async => http.Response.bytes(
              utf8.encode(jsonEncode({'items': <Object?>[]})),
              200,
              headers: const {
                'content-type': 'application/json; charset=utf-8',
              },
            ),
          );
          addTearDown(client.close);

          final transport = RestTransport(
            base: countingBase,
            token: () => 'Bearer ok',
            client: client,
            maxRetries: 0,
          );
          addTearDown(transport.close);

          // 1. Behavioral direct-encode detection on create (baseUpdatedAt == null):
          // Without an eager `Map.from` copy, `JsonUtf8Encoder` reads `isEmpty`
          // and `length` directly on `op.payloadJson`; with `Map.from`, both
          // remain 0 because `JsonUtf8Encoder` only sees the cloned map.
          final createPayload = _DirectEncodeProbeMap({
            'id': '1',
            'name': 'Todo 1',
            'updated_at': _fixedNow.toIso8601String(),
          });
          final createRes = await transport.push([
            UpsertOp(
              opId: 'op-create',
              kind: 'todos',
              id: '1',
              localTimestamp: _fixedNow,
              payloadJson: createPayload,
            ),
          ]);
          expect(createRes.results.single.result, isA<PushSuccess>());

          // 2. Same behavioral check on forcePush (baseUpdatedAt ignored):
          final forcePayload = _DirectEncodeProbeMap({
            'id': '1',
            'name': 'Todo 1',
            'updated_at': _fixedNow.toIso8601String(),
          });
          final forceRes = await transport.forcePush(
            UpsertOp(
              opId: 'op-force',
              kind: 'todos',
              id: '1',
              localTimestamp: _fixedNow,
              baseUpdatedAt: _fixedNow,
              payloadJson: forcePayload,
            ),
          );
          expect(forceRes, isA<PushSuccess>());

          // 3. When baseUpdatedAt IS attached (non-force update), payloadJson
          // must still NOT be mutated in place.
          final updatePayload = _DirectEncodeProbeMap({
            'id': '1',
            'name': 'Todo 1',
            'updated_at': _fixedNow.toIso8601String(),
          });
          final updateRes = await transport.push([
            UpsertOp(
              opId: 'op-update',
              kind: 'todos',
              id: '1',
              localTimestamp: _fixedNow,
              baseUpdatedAt: _fixedNow,
              payloadJson: updatePayload,
            ),
          ]);
          expect(updateRes.results.single.result, isA<PushSuccess>());
          expect(updatePayload.mutations, 0);
          expect(updatePayload.containsKey('_baseUpdatedAt'), isFalse);

          // 4. Behavioral base Uri caching across 5 pulls:
          for (var i = 0; i < 5; i++) {
            await transport.pull(
              kind: 'todos',
              updatedSince: _fixedNow,
              pageSize: 10,
            );
          }

          expect(
            createPayload.lengthReads,
            greaterThan(0),
            reason:
                '_pushUpsert eagerly copied op.payloadJson via Map.from on a '
                'create (baseUpdatedAt == null) instead of passing it directly '
                'to JsonUtf8Encoder (createPayload.lengthReads='
                '${createPayload.lengthReads}, forcePayload.lengthReads='
                '${forcePayload.lengthReads}, base.pathSegments reads='
                '${countingBase.pathSegmentsReads}, base.queryParameters reads='
                '${countingBase.queryParametersReads}).',
          );
          expect(createPayload.isEmptyReads, greaterThan(0));
          expect(forcePayload.lengthReads, greaterThan(0));
          expect(forcePayload.isEmptyReads, greaterThan(0));
          expect(countingBase.pathSegmentsReads, lessThanOrEqualTo(1));
          expect(countingBase.queryParametersReads, lessThanOrEqualTo(1));
        },
      );
    },
  );
}
