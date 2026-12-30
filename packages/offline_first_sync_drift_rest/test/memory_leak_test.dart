import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leak_tracker/leak_tracker.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

final _baseUri = Uri.parse('https://api.example.com/v1');
final _epoch = DateTime.utc(2026);
const _tenSeconds = Duration(seconds: 10);
const _halfSecond = Duration(milliseconds: 500);
const _todoRow = {'id': 't1', 'updated_at': '2026-01-01T00:00:00Z'};
const _todoPage = {
  'items': [_todoRow],
};

final _isTimeoutNetworkError = isA<NetworkException>().having(
  (error) => error.cause,
  'cause',
  isA<TimeoutException>(),
);
final _allSuccess = everyElement(isA<PushSuccess>());
final _allErrors = everyElement(isA<PushError>());

Future<void> _expectCollected(
  Iterable<(WeakReference<Object>, String)> trackedRefs,
) async {
  await forceGC(fullGcCycles: defaultNumberOfGcCycles, timeout: _tenSeconds);
  for (final (ref, label) in trackedRefs) {
    String? retainingPath;
    if (ref.target != null) {
      try {
        retainingPath = await formattedRetainingPath(ref);
      } on Object {
        // VM service is unavailable under standard `dart test`.
      }
    }
    expect(
      ref.target,
      isNull,
      reason: retainingPath ?? '$label was not garbage collected',
    );
  }
}

/// Runs [work] in its own stack frame so the SUT is unreachable before GC.
Future<WeakReference<RestTransport>> _runIsolated(
  RestTransport Function() create,
  Future<void> Function(RestTransport transport) work,
) async {
  final transport = create();
  try {
    await work(transport);
    return WeakReference(transport);
  } finally {
    transport.close();
  }
}

UpsertOp _upsert(String id) => UpsertOp(
  opId: 'upsert-$id',
  kind: 'todos',
  id: id,
  localTimestamp: _epoch,
  payloadJson: {'id': id},
);

List<Op> _opsBatch(String prefix) => [
  for (var i = 0; i < 4; i++) _upsert('$prefix$i'),
];

http.Response _jsonResponse(Object? body, [int statusCode = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), statusCode);

Future<PullPage> _pullTodos(RestTransport transport) =>
    transport.pull(kind: 'todos', updatedSince: _epoch, pageSize: 10);

Object? Function() _capturePullError(RestTransport transport) {
  Object? capturedError;
  unawaited(
    _pullTodos(transport)
        .then<void>((_) {}, onError: (Object error) => capturedError = error),
  );
  return () => capturedError;
}

Iterable<PushResult> _resultsOf(BatchPushResult batch) =>
    batch.results.map((entry) => entry.result);

RestTransport _createTransport({
  Uri? base,
  http.Client? client,
  bool withAuthRenewal = false,
  AuthTokenProvider? token,
  AuthTokenProvider? refreshToken,
  int maxRetries = 0,
  int? pushConcurrency,
  bool enableBatch = false,
  Duration backoffMin = const Duration(milliseconds: 1),
  Duration? requestTimeout = const Duration(seconds: 30),
  int? maxResponseBytes = 32 * 1024 * 1024,
}) => RestTransport(
  base: base ?? _baseUri,
  token: token ?? () async => withAuthRenewal ? 'Bearer expired' : 'Bearer ok',
  refreshToken:
      refreshToken ?? (withAuthRenewal ? () async => 'Bearer fresh' : null),
  client: client,
  backoffMin: backoffMin,
  backoffMax: _tenSeconds,
  maxRetries: maxRetries,
  pushConcurrency: pushConcurrency ?? (withAuthRenewal ? 2 : 1),
  enableBatch: enableBatch,
  requestTimeout: requestTimeout,
  maxResponseBytes: maxResponseBytes,
);

final class _StubApiClient extends http.BaseClient {
  int requestCount = 0;
  bool isClosed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestCount++;
    final bodyBytes = await request.finalize().toBytes();
    final path = request.url.path;
    final response = switch (request.method) {
      _ when path.endsWith('/health') => _jsonResponse({'ok': true}),
      _ when request.headers['Authorization'] != 'Bearer fresh' =>
        _jsonResponse({}, 401),
      'POST' when path.endsWith('/batch') => _jsonResponse({
        'results': [
          for (final op
              in (jsonDecode(utf8.decode(bodyBytes)) as Map)['ops'] as List)
            {'opId': (op as Map)['opId'], 'statusCode': 200, 'data': _todoRow},
        ],
      }),
      'GET' when path.endsWith('/todos') => _jsonResponse(_todoPage),
      'GET' when path.endsWith('/missing') => http.Response('', 404),
      'DELETE' => http.Response('', 204),
      _ => _jsonResponse(_todoRow),
    };
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
    );
  }

  @override
  void close() {
    isClosed = true;
    super.close();
  }
}

final class _StreamingClient extends http.BaseClient {
  _StreamingClient(this._sendHandler);

  factory _StreamingClient.withBody({
    int? contentLength,
    void Function(StreamController<List<int>> controller)? onListen,
  }) {
    late final _StreamingClient client;
    return client = _StreamingClient((request) async {
      await request.finalize().drain<void>();
      return http.StreamedResponse(
        client.openBodyStream(onListen),
        200,
        contentLength: contentLength,
      );
    });
  }

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _sendHandler;
  final List<StreamController<List<int>>> _controllers = [];
  bool wasAborted = false;
  int cancelCount = 0;

  Stream<List<int>> openBodyStream([
    void Function(StreamController<List<int>> controller)? onListen,
  ]) {
    late final StreamController<List<int>> controller;
    controller = StreamController<List<int>>(
      onListen: onListen == null ? null : () => onListen(controller),
      onCancel: () {
        cancelCount++;
        return controller.close();
      },
    );
    _controllers.add(controller);
    return controller.stream;
  }

  void addChunk(List<int> data) => _controllers.last.add(data);
  bool get hasListener => _controllers.last.hasListener;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request case final http.Abortable abortable) {
      unawaited(abortable.abortTrigger?.then((_) => wasAborted = true));
    }
    return _sendHandler(request);
  }

  @override
  void close() {
    for (final controller in _controllers) {
      if (!controller.isClosed) {
        unawaited(controller.close());
      }
    }
    super.close();
  }
}

Future<List<(WeakReference<Object>, String)>> _exerciseSharedClient(
  _StubApiClient client,
) async {
  final refreshTag = Object();
  var currentToken = 'Bearer expired';
  final singleRef = await _runIsolated(
    () => _createTransport(
      client: client,
      withAuthRenewal: true,
      maxRetries: 1,
      token: () async => currentToken,
      refreshToken: () async {
        expect(refreshTag, isNotNull);
        currentToken = 'Bearer fresh';
        return currentToken;
      },
    ),
    (transport) async {
      final deleteOp = DeleteOp(
        opId: 'delete-3',
        kind: 'todos',
        id: '3',
        localTimestamp: _epoch,
      );
      expect((await _pullTodos(transport)).items, hasLength(1));
      expect(
        _resultsOf(
          await transport.push([_upsert('1'), _upsert('2'), deleteOp]),
        ),
        _allSuccess,
      );
      expect(await transport.forcePush(_upsert('4')), isA<PushSuccess>());
      expect(
        await transport.fetch(kind: 'todos', id: 't1'),
        isA<FetchSuccess>(),
      );
      expect(
        await transport.fetch(kind: 'todos', id: 'missing'),
        isA<FetchNotFound>(),
      );
      expect(await transport.health(), isTrue);
    },
  );
  final batchRef = await _runIsolated(
    () => _createTransport(
      client: client,
      withAuthRenewal: true,
      maxRetries: 1,
      enableBatch: true,
    ),
    (transport) async {
      final batchResult = await transport.push([_upsert('b1'), _upsert('b2')]);
      expect(_resultsOf(batchResult), _allSuccess);
    },
  );
  return [
    (singleRef, 'single RestTransport'),
    (batchRef, 'batch RestTransport'),
    (WeakReference(refreshTag), 'refresh closure tag'),
  ];
}

void main() {
  test('GC: shared client stays alive while transports GC', () async {
    final client = _StubApiClient();
    addTearDown(client.close);
    await _expectCollected(await _exerciseSharedClient(client));
    expect(client.isClosed, isFalse);
    expect(client.requestCount, greaterThan(0));
  });

  test('GC: owned default client transport GCs after close()', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final subscription = server.listen((request) async {
      await request.drain<void>();
      final body = request.uri.path.endsWith('/todos') ? _todoPage : _todoRow;
      await (request.response..write(jsonEncode(body))).close();
    });
    addTearDown(subscription.cancel);

    final serverUri = Uri.parse('http://${server.address.host}:${server.port}');
    final transportRef = await _runIsolated(
      () => _createTransport(base: serverUri),
      (transport) async {
        expect(await transport.health(), isTrue);
        expect((await _pullTodos(transport)).items, hasLength(1));
        expect(_resultsOf(await transport.push([_upsert('1')])), _allSuccess);
        expect(
          await transport.fetch(kind: 'todos', id: 't1'),
          isA<FetchSuccess>(),
        );
      },
    );
    await _expectCollected([(transportRef, 'owned RestTransport')]);
  });

  test('GC: 10x transport churn on shared client collects all', () async {
    final client = _StubApiClient();
    addTearDown(client.close);

    Future<WeakReference<RestTransport>> exerciseOne(int index) => _runIsolated(
      () => _createTransport(client: client, withAuthRenewal: true),
      (transport) async {
        await _pullTodos(transport);
        await transport.push([_upsert('c$index-1'), _upsert('c$index-2')]);
        await transport.health();
      },
    );

    final refs = [
      for (var i = 0; i < 10; i++) (await exerciseOne(i), 'transport#$i'),
    ];
    await _expectCollected(refs);
    expect(client.isClosed, isFalse);
  });

  test('maxResponseBytes: stream overflow cancels, aborts, GCs', () async {
    final client = _StreamingClient.withBody(
      onListen: (controller) {
        controller.add(Uint8List(100));
        scheduleMicrotask(() {
          if (!controller.isClosed) {
            controller.add(Uint8List(100));
          }
        });
      },
    );
    addTearDown(client.close);

    final transportRef = await _runIsolated(
      () => _createTransport(client: client, maxResponseBytes: 128),
      (transport) => expectLater(
        _pullTodos(transport),
        throwsA(isA<TransportException>()),
      ),
    );
    await pumpEventQueue();
    expect(client.cancelCount, 1);
    expect(client.wasAborted, isTrue);
    expect(client.hasListener, isFalse);
    await _expectCollected([(transportRef, 'RestTransport after overflow')]);
  });

  test('maxResponseBytes: Content-Length cancels stream (fakeAsync)', () {
    fakeAsync((async) {
      final client = _StreamingClient.withBody(contentLength: 1024);
      final transport = _createTransport(client: client, maxResponseBytes: 128);
      try {
        final readError = _capturePullError(transport);
        async.flushMicrotasks();
        expect(readError(), isA<TransportException>());
        expect(client.cancelCount, 1);
        expect(client.wasAborted, isTrue);
        expect(client.hasListener, isFalse);
        expect(async.pendingTimers, isEmpty);
      } finally {
        transport.close();
        client.close();
      }
    });
  });

  test('requestTimeout: stalled connect times out & cancels late', () {
    fakeAsync((async) {
      final responseCompleter = Completer<http.StreamedResponse>();
      final client = _StreamingClient((_) => responseCompleter.future);
      final transport = _createTransport(
        client: client,
        requestTimeout: _tenSeconds,
      );
      try {
        final readError = _capturePullError(transport);
        async.flushMicrotasks();
        expect(async.pendingTimers, hasLength(1));

        async.elapse(_tenSeconds);
        expect(readError(), _isTimeoutNetworkError);
        expect(client.wasAborted, isTrue);
        expect(async.pendingTimers, isEmpty);

        responseCompleter.complete(
          http.StreamedResponse(client.openBodyStream(), 200),
        );
        async.elapse(const Duration(hours: 1));
        expect(client.cancelCount, 1);
        expect(client.hasListener, isFalse);
        expect(async.pendingTimers, isEmpty);
      } finally {
        transport.close();
        client.close();
      }
    });
  });

  test('requestTimeout: stalled body resets on chunk & times out', () {
    fakeAsync((async) {
      final client = _StreamingClient.withBody();
      final transport = _createTransport(
        client: client,
        requestTimeout: _tenSeconds,
      );
      try {
        final readError = _capturePullError(transport);
        async
          ..flushMicrotasks()
          ..elapse(const Duration(seconds: 6));
        expect(readError(), isNull);

        client.addChunk(utf8.encode('{"items":['));
        async
          ..flushMicrotasks()
          ..elapse(const Duration(seconds: 6));
        expect(readError(), isNull);
        expect(async.pendingTimers, hasLength(1));

        async.elapse(const Duration(seconds: 4));
        expect(readError(), _isTimeoutNetworkError);
        expect(client.cancelCount, 1);
        expect(client.wasAborted, isTrue);
        expect(client.hasListener, isFalse);

        async.elapse(const Duration(hours: 1));
        expect(async.pendingTimers, isEmpty);
      } finally {
        transport.close();
        client.close();
      }
    });
  });

  test('requestTimeout: real timeout cancels late stream & GCs', () async {
    final responseCompleter = Completer<http.StreamedResponse>();
    final client = _StreamingClient((_) => responseCompleter.future);
    addTearDown(client.close);

    final transportRef = await _runIsolated(
      () => _createTransport(
        client: client,
        requestTimeout: const Duration(milliseconds: 30),
      ),
      (transport) =>
          expectLater(_pullTodos(transport), throwsA(_isTimeoutNetworkError)),
    );
    await pumpEventQueue();
    expect(client.wasAborted, isTrue);

    responseCompleter.complete(
      http.StreamedResponse(client.openBodyStream(), 200),
    );
    await pumpEventQueue();
    expect(client.cancelCount, 1);
    expect(client.hasListener, isFalse);
    await _expectCollected([(transportRef, 'RestTransport after timeout')]);
  });

  test('401: concurrent renewals clear _renewing on ok & error', () {
    fakeAsync((async) {
      var expectedToken = 'Bearer f1';
      var currentToken = 'Bearer e1';
      var refreshCount = 0;
      var shouldFail = false;

      final client = MockClient((request) async {
        final authorized = request.headers['Authorization'] == expectedToken;
        return authorized ? _jsonResponse(_todoRow) : _jsonResponse({}, 401);
      });
      final transport = _createTransport(
        client: client,
        pushConcurrency: 4,
        token: () async => currentToken,
        refreshToken: () async {
          refreshCount++;
          await Future<void>.delayed(_halfSecond);
          if (shouldFail) {
            throw StateError('auth service down');
          }
          currentToken = expectedToken;
          return currentToken;
        },
      );
      try {
        final waves = [
          (1, 'a', 'Bearer f1', false, _allSuccess),
          (2, 'b', 'Bearer f2', true, _allErrors),
          (3, 'c', 'Bearer f2', false, _allSuccess),
        ];
        for (final (waveCount, prefix, nextToken, failWave, matcher) in waves) {
          expectedToken = nextToken;
          shouldFail = failWave;
          BatchPushResult? batchResult;
          unawaited(
            transport.push(_opsBatch(prefix)).then((res) => batchResult = res),
          );
          async
            ..flushMicrotasks()
            ..elapse(_halfSecond);
          expect(_resultsOf(batchResult!), matcher);
          expect(refreshCount, waveCount);
          expect(async.pendingTimers, isEmpty);
        }
        async.elapse(const Duration(days: 1));
        expect(async.pendingTimers, isEmpty);
      } finally {
        transport.close();
        client.close();
      }
    });
  });

  test('backoff: retry exhaustion leaves zero pending timers', () {
    fakeAsync((async) {
      var attemptCount = 0;
      final client = MockClient((_) async {
        attemptCount++;
        return http.Response('unavailable', 503);
      });
      final transport = _createTransport(
        client: client,
        backoffMin: const Duration(seconds: 1),
        maxRetries: 3,
      );
      try {
        final readError = _capturePullError(transport);
        async
          ..flushMicrotasks()
          ..elapse(const Duration(seconds: 7));
        expect(attemptCount, 4);
        expect(async.pendingTimers, isEmpty);
        expect(
          readError(),
          isA<TransportException>().having(
            (error) => error.statusCode,
            'statusCode',
            503,
          ),
        );
        async.elapse(const Duration(days: 1));
        expect(async.pendingTimers, isEmpty);
      } finally {
        transport.close();
        client.close();
      }
    });
  });

  test('401: transport GCs after failure + recovery churn', () async {
    final client = _StubApiClient();
    addTearDown(client.close);
    var shouldFail = true;
    var generation = 0;

    final transportRef = await _runIsolated(
      () => _createTransport(
        client: client,
        pushConcurrency: 4,
        token: () async => 'Bearer expired-$generation',
        refreshToken: () async {
          await Future<void>.delayed(const Duration(milliseconds: 2));
          if (shouldFail) {
            throw StateError('refresh failed');
          }
          return 'Bearer fresh';
        },
      ),
      (transport) async {
        expect(_resultsOf(await transport.push(_opsBatch('r'))), _allErrors);
        shouldFail = false;
        generation++;
        expect(_resultsOf(await transport.push(_opsBatch('s'))), _allSuccess);
      },
    );
    await _expectCollected([(transportRef, 'RestTransport after 401 churn')]);
    expect(client.isClosed, isFalse);
  });
}
