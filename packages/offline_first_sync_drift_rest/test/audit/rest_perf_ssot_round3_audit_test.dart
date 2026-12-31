// Deterministic REST discarded error-body streaming/truncation and
// response-shape classification regression suite for
// `offline_first_sync_drift_rest` (SC-23..SC-24).
//
// Guards all verified invariants with zero wall-clock timing flakiness.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

final _baseUri = Uri.parse('https://api.example.com/v1');
final _fixedNow = DateTime.utc(2026, 6, 1, 12);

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

void main() {
  group('SC-23: RestTransport buffers full up-to-32 MiB error bodies on '
      'discarded retry attempts & retains untruncated responseBody', () {
    test('SC-23a: retryable 503 attempt that will be retried does not buffer '
        'a 1 MiB error body into memory only to discard it', () async {
      const chunkSize = 64 * 1024;
      const chunkCount = 16; // 1 MiB total
      final chunk = Uint8List(chunkSize)..fillRange(0, chunkSize, 0x45);

      var attempt = 0;
      var bytesStreamedOnDiscarded503 = 0;

      final client = MockClient.streaming((request, body) async {
        attempt++;
        if (attempt == 1) {
          Stream<List<int>> errorBody() async* {
            for (var i = 0; i < chunkCount; i++) {
              bytesStreamedOnDiscarded503 += chunk.length;
              yield chunk;
            }
          }

          return http.StreamedResponse(
            errorBody(),
            503,
            headers: const {'retry-after': '0', 'content-type': 'text/html'},
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode('{"items":[]}')),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);

      final transport = RestTransport(
        base: _baseUri,
        token: () => 'Bearer ok',
        client: client,
        maxRetries: 2,
        backoffMin: Duration.zero,
        backoffMax: const Duration(seconds: 5),
      );
      addTearDown(transport.close);

      final page = await transport.pull(
        kind: 'todos',
        updatedSince: _fixedNow,
        pageSize: 10,
      );
      expect(page.items, isEmpty);
      expect(attempt, 2);

      // On attempt 1 (`503`, `attempt <= maxRetries`, `Retry-After: 0 <=
      // backoffMax`), `_withRetry` reads only `statusCode` and `retry-after`
      // and immediately discards `res.body`, yet `_attempt` buffers all
      // 1,048,576 bytes into a `BytesBuilder` + `Uint8List`.
      expect(
        bytesStreamedOnDiscarded503,
        lessThanOrEqualTo(chunkSize),
        reason:
            'RestTransport._attempt buffered $bytesStreamedOnDiscarded503 '
            'bytes of a discarded 503 error response on attempt 1 even '
            'though _withRetry only inspects statusCode and Retry-After '
            'before retrying.',
      );
    });

    test('SC-23b: retryable 503 with Content-Length > maxResponseBytes '
        'still retries instead of aborting with TransportException', () async {
      const cap = 64 * 1024;
      var attempts = 0;

      final client = MockClient.streaming((request, body) async {
        attempts++;
        if (attempts == 1) {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            503,
            contentLength: cap + 1,
            headers: const {'retry-after': '0', 'content-type': 'text/html'},
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode('{"items":[]}')),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);

      final transport = RestTransport(
        base: _baseUri,
        token: () => 'Bearer ok',
        client: client,
        maxRetries: 2,
        backoffMin: Duration.zero,
        backoffMax: const Duration(seconds: 5),
        maxResponseBytes: cap,
      );
      addTearDown(transport.close);

      // `_attempt` throws `TransportException('larger than maxResponseBytes')`
      // before `_withRetry` sees status 503, and `_withRetry` rethrows every
      // `TransportException`, aborting retries on a transient 503 error page.
      final page = await transport.pull(
        kind: 'todos',
        updatedSince: _fixedNow,
        pageSize: 10,
      );
      expect(page.items, isEmpty);
      expect(attempts, 2);
    });

    test('SC-23c: final 503 TransportException.responseBody is bounded '
        'rather than retaining a 1 MiB error string verbatim', () async {
      final largeErrorHtml = 'E' * (1 << 20); // 1 MiB

      final client = MockClient(
        (_) async => http.Response(
          largeErrorHtml,
          503,
          headers: const {'content-type': 'text/html; charset=utf-8'},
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

      TransportException? caught;
      try {
        await transport.pull(
          kind: 'todos',
          updatedSince: _fixedNow,
          pageSize: 10,
        );
      } on TransportException catch (e) {
        caught = e;
      }

      expect(caught, isNotNull);
      expect(caught!.statusCode, 503);
      expect(
        caught.responseBody?.length ?? 0,
        lessThanOrEqualTo(64 * 1024),
        reason:
            'TransportException.responseBody retained '
            '${caught.responseBody?.length} characters verbatim from a 503 '
            'HTML response instead of capping to a bounded diagnostic snippet '
            '(up to 32 MiB raw / 64 MiB UTF-16 can stay pinned in '
            'SyncErrorEvent / OperationFailedEvent).',
      );
    });
  });

  group('SC-24: RestTransport.fetch & _pushBatchChunk lack pull() JSON shape '
      'guards, misclassifying schema TypeErrors as environmental '
      'NetworkException', () {
    test('SC-24a: fetch() 200 OK returning JSON array [] reports '
        'non-environmental TransportException.parseError, not '
        'NetworkException', () async {
      final client = MockClient(
        (_) async => http.Response(
          '[]',
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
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

      final result = await transport.fetch(kind: 'todos', id: '1');
      expect(result, isA<FetchError>());
      final error = (result as FetchError).error;
      final info = SyncErrorInfo.fromError(error);

      expect(
        error,
        isA<TransportException>(),
        reason:
            'fetch() casts `jsonDecode(text) as Map<String, Object?>`, so a '
            '200 OK JSON array throws TypeError and falls into '
            '`catch (e, st) => FetchError(NetworkException.fromError(e, st))`. '
            'Actual error: ${error.runtimeType} ($error).',
      );
      expect(info.isEnvironmental, isFalse);
      expect(info.retryable, isFalse);
    });

    test('SC-24b: _pushBatchChunk 200 OK returning wrong-shape JSON '
        'reports non-environmental TransportException.parseError, not '
        'retryable NetworkException', () async {
      final client = MockClient(
        (_) async => http.Response(
          // Valid JSON, wrong schema: missing `opId` in batch item.
          jsonEncode({
            'results': [
              {'statusCode': 200},
            ],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      addTearDown(client.close);

      final transport = RestTransport(
        base: _baseUri,
        token: () => 'Bearer ok',
        client: client,
        enableBatch: true,
        maxRetries: 0,
      );
      addTearDown(transport.close);

      Object? thrown;
      try {
        await transport.push([_upsert('1')]);
      } on Object catch (e) {
        thrown = e;
      }

      expect(thrown, isNotNull);
      final info = SyncErrorInfo.fromError(thrown!);

      // `_parseBatchItem` casts `item['opId'] as String`, throwing `TypeError`,
      // which `_pushBatch` catches and wraps as `NetworkException`
      // (`isEnvironmental: true`, `retryable: true`) — causing SyncEngine to
      // schedule infinite automatic retries on a deterministic schema mismatch.
      expect(
        thrown,
        isA<TransportException>(),
        reason:
            '_pushBatchChunk / _parseBatchItem should validate JSON shape and '
            'throw TransportException.parseError (like pull()), not wrap '
            'TypeError in environmental NetworkException. '
            'Actual error: ${thrown.runtimeType} ($thrown).',
      );
      expect(info.isEnvironmental, isFalse);
      expect(info.retryable, isFalse);
    });
  });
}
