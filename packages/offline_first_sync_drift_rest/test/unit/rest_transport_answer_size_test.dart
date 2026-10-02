// An answer too large to hold — a hostile or broken server, a proxy that
// streams something else — the security pass of 2026-10-02. The transport
// read every answer into memory whole, however long it ran: a body that
// never ended was read until the app ran out of memory.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

void main() {
  const limit = 1 << 20;
  const guard = Duration(seconds: 20);

  /// A body of 64 kB parts without end, and how much of it was sent.
  ({Stream<List<int>> body, int Function() sent}) endless() {
    var sent = 0;
    final part = Uint8List(64 * 1024)..fillRange(0, 64 * 1024, 0x20);
    late final StreamController<List<int>> controller;
    controller = StreamController<List<int>>(
      onListen: () async {
        controller.add(utf8.encode('{"items": ['));
        while (!controller.isClosed && sent < 64 * limit) {
          // One part at a time, as the reader takes them.
          await Future<void>.delayed(Duration.zero);
          if (controller.isClosed || controller.isPaused) continue;
          controller.add(part);
          sent += part.length;
        }
      },
      onCancel: () => controller.close(),
    );
    return (body: controller.stream, sent: () => sent);
  }

  RestTransport transport(http.Client client, {int? maxResponseBytes}) =>
      RestTransport(
        base: Uri.parse('https://api.example.com'),
        token: () async => 'Bearer t',
        client: client,
        maxRetries: 3,
        backoffMin: const Duration(milliseconds: 1),
        backoffMax: const Duration(milliseconds: 5),
        maxResponseBytes: maxResponseBytes,
      );

  test('a page that never ends is cut at maxResponseBytes: the pull fails '
      'with a TransportException, and is not tried again', () async {
    var requests = 0;
    late int Function() sent;
    final rest = transport(
      MockClient.streaming((request, body) async {
        requests++;
        final answer = endless();
        sent = answer.sent;
        return http.StreamedResponse(answer.body, 200);
      }),
      maxResponseBytes: limit,
    );

    final failure = await rest
        .pull(kind: 'todos', updatedSince: DateTime.utc(2024), pageSize: 10)
        .then<Object?>((_) => null, onError: (Object error) => error)
        .timeout(guard);

    expect(failure, isA<TransportException>());
    expect('$failure', contains('maxResponseBytes'));
    expect(requests, 1, reason: 'the same request gets the same answer');
    expect(sent(), lessThan(4 * limit), reason: 'not read on to the end');
  });

  test(
    'a Content-Length over the limit is refused before the body is read',
    () async {
      final rest = transport(
        MockClient.streaming(
          (request, body) async => http.StreamedResponse(
            // What it says it will send, not what it sends: the header is
            // enough to know.
            Stream.value(utf8.encode('{"items": []}')),
            200,
            contentLength: limit + 1,
          ),
        ),
        maxResponseBytes: limit,
      );

      await expectLater(
        rest.pull(
          kind: 'todos',
          updatedSince: DateTime.utc(2024),
          pageSize: 10,
        ),
        throwsA(isA<TransportException>()),
      );
    },
  );

  test('a write whose answer is too large fails that op alone', () async {
    final rest = transport(
      MockClient.streaming((request, body) async {
        await body.drain<void>();
        return http.StreamedResponse(endless().body, 200);
      }),
      maxResponseBytes: limit,
    );

    final result = await rest
        .push([
          UpsertOp(
            opId: 'op-1',
            kind: 'todos',
            id: 'a',
            localTimestamp: DateTime.utc(2024),
            payloadJson: const {'id': 'a', 'title': 'A'},
          ),
        ])
        .timeout(guard);

    expect(
      result.results.single.result,
      isA<PushError>().having(
        (error) => error.error,
        'error',
        isA<TransportException>(),
      ),
    );
  });

  test('an answer within the limit is read as before', () async {
    final rest = transport(
      MockClient(
        (request) async => http.Response(
          jsonEncode({
            'items': [
              {'id': 'a', 'updated_at': '2024-01-01T00:00:00Z'},
            ],
          }),
          200,
        ),
      ),
      maxResponseBytes: limit,
    );

    final page = await rest.pull(
      kind: 'todos',
      updatedSince: DateTime.utc(2024),
      pageSize: 10,
    );

    expect(page.items, hasLength(1));
  });

  test('defaults to 32 MiB; null reads any size', () {
    final client = MockClient((_) async => http.Response('', 200));
    expect(
      RestTransport(
        base: Uri.parse('https://api.example.com'),
        token: () async => 't',
        client: client,
      ).maxResponseBytes,
      32 * 1024 * 1024,
    );
    expect(transport(client).maxResponseBytes, isNull);
  });
}
