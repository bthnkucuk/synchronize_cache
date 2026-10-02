// Edge cases of RestTransport, review round 2026-10-02 (the catalogue and
// its findings: .claude/reviews/2026-10-02/edge_cases.md). Every test
// asserts what should happen and carries what it measured in the reasons of
// its expectations (and prints it); a test skipped as a finding fails with
// `--run-skipped`.
//
//  * SP4, SP5 — a slow link that keeps delivering: a pull page and an upload
//    that take longer than `requestTimeout`, against a real HttpServer.
//  * FA4a, FA4b — a pull answered 200 with JSON that is not the documented
//    page: a top-level list, a numeric `nextPageToken`.
//  * FA5 — a connection that drops after the headers of a 200 (a bare
//    socket).
//  * FA9 — a host that does not resolve and a port that refuses.
//  * FA12 — a write answered with a redirect; the engine's side of it, and
//    FA4c, are in test/rest_edge_engine_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max, min;
import 'dart:typed_data' show BytesBuilder;

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

/// What a test measured, in its output as well as in its reasons.
// ignore: avoid_print
void _report(String line) => print(line);

UpsertOp _upsert(int n, {Map<String, Object?>? payload}) => UpsertOp(
  opId: 'op-$n',
  kind: 'todos',
  id: 'id-$n',
  localTimestamp: DateTime.utc(2026),
  payloadJson: payload ?? {'id': 'id-$n', 'title': 'T$n'},
);

String _oneLine(Object? error) => error is SyncException
    ? '$error'.replaceAll('\n', ' | ')
    : '${error.runtimeType}: $error'.replaceAll('\n', ' | ');

String _describe(PushResult result) => switch (result) {
  PushSuccess(:final serverData) =>
    'PushSuccess(serverData: ${serverData == null ? 'none' : 'a record'})',
  PushError(:final error) => 'PushError(${_oneLine(error)})',
  PushConflict() => 'PushConflict',
  PushNotFound() => 'PushNotFound',
};

/// What each op of a push got.
String _results(List<OpPushResult> results) =>
    [for (final r in results) '${r.opId}: ${_describe(r.result)}'].join('; ');

/// Whether the ops after the first got the very result of the first: the
/// rest of the push was not sent.
bool _carried(List<OpPushResult> results) =>
    results.skip(1).every((r) => identical(r.result, results.first.result));

/// A pull page of [rows] valid records, about 230 bytes each.
List<int> _pageOf(int rows) => utf8.encode(
  jsonEncode({
    'items': [
      for (var i = 0; i < rows; i++)
        {
          'id': 'row-${i.toString().padLeft(4, '0')}',
          'updated_at': '2026-01-01T00:00:00.000Z',
          'name': 'x' * 160,
        },
    ],
    'nextPageToken': null,
  }),
);

/// Waits until [done] holds — what a server does after the client gave up
/// on it happens a little later — but not longer than [atMost].
Future<void> _settle(
  bool Function() done, {
  Duration atMost = const Duration(seconds: 3),
}) async {
  final waited = Stopwatch()..start();
  while (!done() && waited.elapsed < atMost) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// The value of the header [name] in a request [head], or null.
String? _header(String head, String name) {
  for (final line in head.split('\r\n').skip(1)) {
    final colon = line.indexOf(':');
    if (colon > 0 && line.substring(0, colon).trim().toLowerCase() == name) {
      return line.substring(colon + 1).trim();
    }
  }
  return null;
}

/// The offset just past the blank line that ends the request head at the
/// start of [bytes], or -1 while it is incomplete.
int _endOfHead(List<int> bytes) {
  for (var i = 3; i < bytes.length; i++) {
    if (bytes[i - 3] == 13 &&
        bytes[i - 2] == 10 &&
        bytes[i - 1] == 13 &&
        bytes[i] == 10) {
      return i + 1;
    }
  }
  return -1;
}

void main() {
  // ---------------------------------------------------------------------------
  // SP4 — a slow link: a pull page that takes longer than requestTimeout.
  // ---------------------------------------------------------------------------

  const slowTimeout = Duration(milliseconds: 500);
  const pageRows = 900;
  const chunkSize = 4096;
  final page = _pageOf(pageRows);
  // About 2 s for the whole page, a chunk every few dozen milliseconds: the
  // bytes never stop flowing for long.
  final chunks = (page.length / chunkSize).ceil();
  final chunkPause = Duration(milliseconds: 2000 ~/ chunks);

  RestTransport pullTransport(Uri base, {Duration? timeout = slowTimeout}) {
    final transport = RestTransport(
      base: base,
      token: () async => 'Bearer test-token',
      requestTimeout: timeout,
      maxRetries: 1,
      backoffMin: const Duration(milliseconds: 10),
      backoffMax: const Duration(milliseconds: 20),
    );
    addTearDown(transport.close);
    return transport;
  }

  Future<PullPage> pullFrom(RestTransport transport) => transport.pull(
    kind: 'test_kind',
    updatedSince: DateTime.utc(2026),
    pageSize: pageRows,
  );

  test('SP4 control: the same page sent at once arrives within '
      'requestTimeout (500 ms)', () async {
    final server = await _SlowPageServer.start(
      page,
      chunkSize: page.length,
      pause: Duration.zero,
    );
    addTearDown(server.stop);
    final transport = pullTransport(server.url);

    final clock = Stopwatch()..start();
    final result = await pullFrom(transport);
    clock.stop();
    await _settle(() => server.answers.every((a) => a.endedMs != null));

    final evidence =
        '${page.length} bytes sent at once: ${result.items.length} rows in '
        '${clock.elapsedMilliseconds} ms, ${server.answers.length} '
        'request(s): ${server.answers.join('; ')}';
    _report('SP4 control (at once): $evidence');
    expect(result.items, hasLength(pageRows), reason: evidence);
    expect(server.answers, hasLength(1), reason: evidence);
  });

  test('SP4 control: the slow link delivers — without requestTimeout the '
      'page streams in for about 2 s and arrives', () async {
    final server = await _SlowPageServer.start(
      page,
      chunkSize: chunkSize,
      pause: chunkPause,
    );
    addTearDown(server.stop);
    final transport = pullTransport(server.url, timeout: null);

    server.restartClock();
    final clock = Stopwatch()..start();
    final result = await pullFrom(transport);
    clock.stop();
    await _settle(() => server.answers.every((a) => a.endedMs != null));

    final evidence =
        '${page.length} bytes in $chunks chunks of $chunkSize, '
        '${chunkPause.inMilliseconds} ms apart: ${result.items.length} rows '
        'in ${clock.elapsedMilliseconds} ms; ${server.answers.join('; ')}';
    _report('SP4 control (slow, no requestTimeout): $evidence');
    expect(result.items, hasLength(pageRows), reason: evidence);
    expect(clock.elapsed, greaterThan(slowTimeout * 2), reason: evidence);
  }, timeout: const Timeout(Duration(seconds: 30)));

  test(
    'SP4 a pull page that streams steadily for about 2 s arrives, '
    'although that is longer than requestTimeout (500 ms)',
    () async {
      final server = await _SlowPageServer.start(
        page,
        chunkSize: chunkSize,
        pause: chunkPause,
      );
      addTearDown(server.stop);
      final transport = pullTransport(server.url);

      server.restartClock();
      final clock = Stopwatch()..start();
      PullPage? result;
      Object? failure;
      try {
        result = await pullFrom(transport);
      } on Object catch (error) {
        failure = error;
      }
      clock.stop();
      await _settle(() => server.answers.every((a) => a.endedMs != null));

      final outcome = failure == null
          ? 'arrived: ${result!.items.length} rows'
          : 'failed: ${_oneLine(failure)}';
      final attempts = [
        for (final (i, answer) in server.answers.indexed) '#${i + 1} $answer',
      ];
      final evidence =
          'requestTimeout ${slowTimeout.inMilliseconds} ms, maxRetries 1; '
          '${page.length} bytes in $chunks chunks, '
          '${chunkPause.inMilliseconds} ms apart; $outcome after '
          '${clock.elapsedMilliseconds} ms; ${attempts.length} attempt(s): '
          '${attempts.join('; ')}';
      _report('SP4 slow page: $evidence');
      expect(failure, isNull, reason: evidence);
      expect(result!.items, hasLength(pageRows), reason: evidence);
    },
    timeout: const Timeout(Duration(seconds: 30)),
    skip:
        'Finding SP4 (.claude/reviews/2026-10-02/edge_cases.md): '
        'requestTimeout bounds the whole attempt, body included: each attempt '
        'is cut off at 500 ms after 53 KB of the 205 KB page, the pull fails '
        'with NetworkException after 2 attempts',
  );

  // ---------------------------------------------------------------------------
  // SP5 — a slow link on a push.
  // ---------------------------------------------------------------------------

  test(
    'SP5 a slow link on a push: the two small ops behind a big one that '
    'cannot be uploaded within requestTimeout still get through',
    () async {
      const bytesPerSecond = 1024 * 1024;
      final server = await _SlowReadServer.start(
        bytesPerSecond: bytesPerSecond,
      );
      addTearDown(server.stop);
      final transport = RestTransport(
        base: server.url,
        token: () async => 'Bearer test-token',
        requestTimeout: slowTimeout,
        maxRetries: 1,
        backoffMin: const Duration(milliseconds: 10),
        backoffMax: const Duration(milliseconds: 20),
      );
      addTearDown(transport.close);
      final big = _upsert(
        1,
        payload: {'id': 'id-1', 'title': 'x' * (2 * 1024 * 1024)},
      );

      server.restartClock();
      final clock = Stopwatch()..start();
      final pushed = await transport.push([big, _upsert(2), _upsert(3)]);
      clock.stop();
      await _settle(() => server.log.length == server.requested.length);

      final results = pushed.results;
      final evidence =
          'requestTimeout ${slowTimeout.inMilliseconds} ms, maxRetries 1, '
          'pushConcurrency 1; the server reads '
          '${bytesPerSecond ~/ 1024} KiB/s; op-1 carries '
          '${utf8.encode(jsonEncode(big.payloadJson)).length} bytes; push '
          'took ${clock.elapsedMilliseconds} ms; ${_results(results)}; op-2 '
          'and op-3 carry the very result of op-1: ${_carried(results)}; '
          'the server saw ${server.requested.length} request(s) '
          '${server.requested}: ${server.log.join('; ')}';
      _report('SP5: $evidence');
      expect(server.requested, containsAll(['id-2', 'id-3']), reason: evidence);
      expect(results[1].result, isA<PushSuccess>(), reason: evidence);
      expect(results[2].result, isA<PushSuccess>(), reason: evidence);
    },
    timeout: const Timeout(Duration(seconds: 30)),
    skip:
        'Finding SP5 (.claude/reviews/2026-10-02/edge_cases.md): op-1 times '
        'out twice (NetworkException) and _firstBlocking hands that error to '
        'op-2 and op-3 unsent; the server saw only [id-1, id-1]',
  );

  // ---------------------------------------------------------------------------
  // FA4 — a pull answered 200 with JSON that is not the documented page.
  // ---------------------------------------------------------------------------

  RestTransport mockTransport(MockClient client) => RestTransport(
    base: Uri.parse('https://api.example.com'),
    token: () async => 'Bearer test-token',
    client: client,
    maxRetries: 0,
    backoffMin: const Duration(milliseconds: 1),
    backoffMax: const Duration(milliseconds: 2),
  );

  for (final body in ['[]', '[{"id":"a"}]']) {
    test(
      'FA4a a pull answered 200 with a top-level JSON list ($body) fails '
      'with a TransportException the app can read, not a TypeError',
      () async {
        final transport = mockTransport(
          MockClient(
            (_) async => http.Response(
              body,
              200,
              headers: const {'content-type': 'application/json'},
            ),
          ),
        );

        Object? thrown;
        try {
          await transport.pull(
            kind: 'todos',
            updatedSince: DateTime.utc(2026),
            pageSize: 10,
          );
        } on Object catch (error) {
          thrown = error;
        }

        final evidence = thrown == null
            ? 'pull returned a page'
            : 'pull threw ${_oneLine(thrown)}';
        _report('FA4a body $body: $evidence');
        expect(
          thrown,
          isA<TransportException>().having(
            (e) => e.responseBody,
            'responseBody',
            body,
          ),
          reason: evidence,
        );
      },
    );
  }

  test('FA4b a numeric nextPageToken is read as the token "2"', () async {
    final transport = mockTransport(
      MockClient(
        (_) async => http.Response(
          '{"items":[{"id":"a","updated_at":"2026-01-01T00:00:00.000Z"}],'
          '"nextPageToken":2}',
          200,
          headers: const {'content-type': 'application/json'},
        ),
      ),
    );

    PullPage? result;
    Object? thrown;
    try {
      result = await transport.pull(
        kind: 'todos',
        updatedSince: DateTime.utc(2026),
        pageSize: 1,
      );
    } on Object catch (error) {
      thrown = error;
    }

    final evidence = thrown == null
        ? 'page of ${result!.items.length} row(s), nextPageToken '
              '${jsonEncode(result.nextPageToken)}'
        : 'pull threw ${_oneLine(thrown)}';
    _report('FA4b: $evidence');
    expect(thrown, isNull, reason: evidence);
    expect(result!.items, hasLength(1), reason: evidence);
    expect(result.nextPageToken, '2', reason: evidence);
  });

  for (final (label, body) in [
    ('"items" that is an object', '{"items":{"id":"a"}}'),
    ('a "nextPageToken" that is an object', '{"items":[],"nextPageToken":{}}'),
  ]) {
    test('FA4a a page with $label fails with a TransportException the app '
        'can read, not a TypeError', () async {
      final transport = mockTransport(
        MockClient((_) async => http.Response(body, 200)),
      );

      Object? thrown;
      try {
        await transport.pull(
          kind: 'todos',
          updatedSince: DateTime.utc(2026),
          pageSize: 10,
        );
      } on Object catch (error) {
        thrown = error;
      }

      final evidence = thrown == null
          ? 'pull returned a page'
          : 'pull threw ${_oneLine(thrown)}';
      _report('FA4a $label: $evidence');
      expect(
        thrown,
        isA<TransportException>().having(
          (e) => e.responseBody,
          'responseBody',
          body,
        ),
        reason: evidence,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // FA5 — a connection dropped after the headers.
  // ---------------------------------------------------------------------------

  Future<(_HalfAnswerServer, RestTransport)> halfAnswered() async {
    final server = await _HalfAnswerServer.start();
    addTearDown(server.stop);
    final transport = RestTransport(
      base: server.url,
      token: () async => 'Bearer test-token',
      maxRetries: 2,
      backoffMin: const Duration(milliseconds: 1),
      backoffMax: const Duration(milliseconds: 2),
      requestTimeout: const Duration(seconds: 5),
    );
    addTearDown(transport.close);
    return (server, transport);
  }

  test('FA5 a push whose 200 is cut off after the headers is a network '
      'failure: retried, every attempt with the same X-Idempotency-Key, and '
      'not counted against the op', () async {
    final (server, transport) = await halfAnswered();

    final clock = Stopwatch()..start();
    final result = (await transport.push([_upsert(1)])).results.single.result;
    clock.stop();

    final keys = [
      for (final head in server.heads) _header(head, 'x-idempotency-key'),
    ];
    final error = result is PushError ? result.error : null;
    final environmental = error == null
        ? '-'
        : '${SyncErrorInfo.fromError(error).isEnvironmental}';
    final evidence =
        'maxRetries 2: ${_describe(result)} after '
        '${clock.elapsedMilliseconds} ms; environmental: $environmental; '
        '${server.heads.length} request(s) '
        '${[for (final head in server.heads) head.split('\r\n').first]}; '
        'X-Idempotency-Key per attempt: $keys';
    _report('FA5 push: $evidence');
    expect(
      result,
      isA<PushError>().having((e) => e.error, 'error', isA<NetworkException>()),
      reason: evidence,
    );
    expect(
      SyncErrorInfo.fromError(error!).isEnvironmental,
      isTrue,
      reason: evidence,
    );
    expect(server.heads, hasLength(3), reason: evidence);
    expect(keys, ['op-1', 'op-1', 'op-1'], reason: evidence);
  });

  test('FA5 a pull whose 200 is cut off after the headers fails with a '
      'NetworkException, after its retries', () async {
    final (server, transport) = await halfAnswered();

    final clock = Stopwatch()..start();
    Object? thrown;
    try {
      await transport.pull(
        kind: 'todos',
        updatedSince: DateTime.utc(2026),
        pageSize: 10,
      );
    } on Object catch (error) {
      thrown = error;
    }
    clock.stop();

    final evidence =
        'maxRetries 2: pull threw ${_oneLine(thrown)} after '
        '${clock.elapsedMilliseconds} ms; ${server.heads.length} request(s) '
        '${[for (final head in server.heads) head.split('\r\n').first]}';
    _report('FA5 pull: $evidence');
    expect(thrown, isA<NetworkException>(), reason: evidence);
    expect(
      SyncErrorInfo.fromError(thrown!).isEnvironmental,
      isTrue,
      reason: evidence,
    );
    expect(server.heads, hasLength(3), reason: evidence);
  });

  // ---------------------------------------------------------------------------
  // FA9 — a DNS failure and a refused connection.
  // ---------------------------------------------------------------------------

  /// Pulls from and pushes three ops to [base], which cannot be reached.
  Future<void> unreachable(String label, Uri base) async {
    final inner = http.Client();
    addTearDown(inner.close);
    final client = _CountingClient(inner);
    final transport = RestTransport(
      base: base,
      token: () async => 'Bearer test-token',
      client: client,
      maxRetries: 1,
      backoffMin: const Duration(milliseconds: 1),
      backoffMax: const Duration(milliseconds: 2),
      requestTimeout: const Duration(seconds: 5),
    );

    final pullClock = Stopwatch()..start();
    Object? pullError;
    try {
      await transport.pull(
        kind: 'todos',
        updatedSince: DateTime.utc(2026),
        pageSize: 10,
      );
    } on Object catch (error) {
      pullError = error;
    }
    pullClock.stop();
    final pullRequests = [...client.sent];
    client.sent.clear();

    final pushClock = Stopwatch()..start();
    final results = (await transport.push([_upsert(1), _upsert(2), _upsert(3)]))
        .results;
    pushClock.stop();

    final first = results.first.result;
    final evidence =
        '$label ($base), maxRetries 1: pull threw ${_oneLine(pullError)} '
        'in ${pullClock.elapsedMilliseconds} ms after requests $pullRequests; '
        'push of 3 ops in ${pushClock.elapsedMilliseconds} ms, requests '
        '${client.sent}: ${_results(results)}; op-2 and op-3 carry the very '
        'result of op-1: ${_carried(results)}';
    _report('FA9: $evidence');
    expect(pullError, isA<NetworkException>(), reason: evidence);
    expect(
      SyncErrorInfo.fromError(pullError!).isEnvironmental,
      isTrue,
      reason: evidence,
    );
    expect(
      first,
      isA<PushError>().having((e) => e.error, 'error', isA<NetworkException>()),
      reason: evidence,
    );
    expect(
      SyncErrorInfo.fromError((first as PushError).error).isEnvironmental,
      isTrue,
      reason: evidence,
    );
    expect(results[1].result, same(first), reason: evidence);
    expect(results[2].result, same(first), reason: evidence);
    expect(client.sent, [
      'PUT /todos/id-1',
      'PUT /todos/id-1',
    ], reason: evidence);
  }

  test('FA9 a DNS failure (.invalid) is a network failure: the pull throws '
      'NetworkException, the push stops after the first op', () async {
    await unreachable('DNS failure', Uri.parse('http://edge-case-dns.invalid'));
  });

  test('FA9 a refused connection is a network failure: the pull throws '
      'NetworkException, the push stops after the first op', () async {
    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = closed.port;
    await closed.close();

    await unreachable(
      'connection refused',
      Uri.parse('http://${InternetAddress.loopbackIPv4.address}:$port'),
    );
  });

  // ---------------------------------------------------------------------------
  // FA12 — a write answered with a redirect: what the transport returns.
  // ---------------------------------------------------------------------------

  for (final status in [
    HttpStatus.permanentRedirect,
    HttpStatus.movedPermanently,
  ]) {
    test(
      'FA12 a PUT answered $status (the API moved) is followed, or fails '
      'in a way that costs the op no attempt',
      () async {
        final server = await _RedirectServer.start(status);
        addTearDown(server.stop);
        final transport = RestTransport(
          base: server.url,
          token: () async => 'Bearer test-token',
          maxRetries: 1,
          backoffMin: const Duration(milliseconds: 1),
          backoffMax: const Duration(milliseconds: 2),
          requestTimeout: const Duration(seconds: 5),
        );
        addTearDown(transport.close);

        final result = (await transport.push([_upsert(1)]))
            .results
            .single
            .result;

        final environmental = result is PushError
            ? ', environmental: '
                  '${SyncErrorInfo.fromError(result.error).isEnvironmental}'
            : '';
        final evidence =
            'PUT answered $status with Location '
            '${server.url.replace(path: '/moved/todos/id-1')}: '
            '${_describe(result)}$environmental; '
            'the server saw ${server.requests} (followed: '
            '${server.requests.any((r) => r.contains('/moved/'))})';
        _report('FA12 transport: $evidence');
        final costsNoAttempt = switch (result) {
          PushSuccess() => true,
          PushError(:final error) => SyncErrorInfo.fromError(
            error,
          ).isEnvironmental,
          _ => false,
        };
        expect(costsNoAttempt, isTrue, reason: evidence);
      },
      skip:
          'Finding FA12 (.claude/reviews/2026-10-02/edge_cases.md): the '
          'redirect of a PUT is not followed and comes back as '
          'TransportException(status 3xx), which is not environmental: the op '
          'is charged an attempt',
    );
  }
}

/// How a [_SlowPageServer] answered one request.
final class _Answer(final int startedMs) {
  /// When the connection ended: the client hung up, or read the whole page.
  int? endedMs;
  int bytesSent = 0;
  int longestPauseMs = 0;
  bool completed = false;

  @override
  String toString() =>
      '$startedMs..${endedMs ?? '?'} ms, $bytesSent body bytes sent, '
      '${completed ? 'complete' : 'the client hung up'}, longest pause '
      'between chunks $longestPauseMs ms';
}

/// A server on a bare socket — so that it sees when a client hangs up —
/// whose answer to every request is a `200` with the pull page [_page] as
/// its body, written in chunks of [chunkSize] bytes, [pause] apart: a slow
/// link that keeps delivering, not a dead one.
final class _SlowPageServer(
  final ServerSocket _server,
  final List<int> _page, {
  required final int chunkSize,
  required final Duration pause,
}) {
  this {
    _server.listen(_accept);
  }

  static Future<_SlowPageServer> start(
    List<int> page, {
    required int chunkSize,
    required Duration pause,
  }) async => _SlowPageServer(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    page,
    chunkSize: chunkSize,
    pause: pause,
  );

  final _clock = Stopwatch()..start();
  final List<Socket> _sockets = [];

  /// One per request, in the order they came in.
  final List<_Answer> answers = [];

  Uri get url => Uri.parse('http://${_server.address.host}:${_server.port}');

  /// Measures from now on.
  void restartClock() => _clock.reset();

  void _accept(Socket socket) {
    _sockets.add(socket);
    // A write that meets a connection the client closed fails there: that is
    // the case under test, not a failure of the server.
    unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
    final received = BytesBuilder();
    _Answer? answer;
    void ended() => answer?.endedMs ??= _clock.elapsedMilliseconds;
    socket.listen(
      (data) {
        if (answer != null) return;
        received.add(data);
        if (_endOfHead(received.toBytes()) < 0) return;
        final current = answer = _Answer(_clock.elapsedMilliseconds);
        answers.add(current);
        unawaited(_send(socket, current));
      },
      onDone: ended,
      onError: (Object _) => ended(),
      cancelOnError: true,
    );
  }

  Future<void> _send(Socket socket, _Answer answer) async {
    socket.add(
      latin1.encode(
        'HTTP/1.1 200 OK\r\n'
        'Content-Type: application/json\r\n'
        'Content-Length: ${_page.length}\r\n'
        'Connection: close\r\n'
        '\r\n',
      ),
    );
    var last = answer.startedMs;
    for (var start = 0; start < _page.length; start += chunkSize) {
      if (start > 0 && pause > Duration.zero) {
        await Future<void>.delayed(pause);
      }
      // The client hung up.
      if (answer.endedMs != null) return;
      final end = min(start + chunkSize, _page.length);
      socket.add(_page.sublist(start, end));
      answer.bytesSent = end;
      final now = _clock.elapsedMilliseconds;
      answer.longestPauseMs = max(answer.longestPauseMs, now - last);
      last = now;
    }
    answer.completed = true;
    unawaited(socket.close());
  }

  Future<void> stop() async {
    for (final socket in _sockets) {
      socket.destroy();
    }
    await _server.close();
  }
}

/// An HTTP server that reads every request body at [bytesPerSecond] — an
/// upload over a slow link — and answers a write with its record once it has
/// read all of it.
final class _SlowReadServer(
  final HttpServer _server, {
  required final int bytesPerSecond,
}) {
  this {
    _server.listen(_serve);
  }

  static Future<_SlowReadServer> start({required int bytesPerSecond}) async =>
      _SlowReadServer(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        bytesPerSecond: bytesPerSecond,
      );

  final _clock = Stopwatch()..start();

  /// The entity id of every request, in the order they came in.
  final List<String> requested = [];

  /// What became of every request, once the server knows.
  final List<String> log = [];

  Uri get url => Uri.parse('http://${_server.address.host}:${_server.port}');

  /// Measures from now on.
  void restartClock() => _clock.reset();

  Future<void> _serve(HttpRequest request) async {
    final id = request.uri.pathSegments.last;
    final started = _clock.elapsedMilliseconds;
    requested.add(id);
    final body = BytesBuilder(copy: false);
    // Null when the whole body was read; what cut it off otherwise.
    final read = Completer<Object?>();
    late final StreamSubscription<List<int>> subscription;
    subscription = request.listen(
      (chunk) {
        body.add(chunk);
        subscription.pause();
        Timer(
          Duration(
            microseconds:
                chunk.length * Duration.microsecondsPerSecond ~/ bytesPerSecond,
          ),
          subscription.resume,
        );
      },
      onError: (Object error) {
        if (!read.isCompleted) read.complete(error);
      },
      onDone: () {
        if (!read.isCompleted) read.complete(null);
      },
      cancelOnError: true,
    );
    final cutOff = await read.future;
    await subscription.cancel();
    final took = _clock.elapsedMilliseconds - started;
    if (cutOff != null) {
      log.add(
        '$id: started at $started ms, cut off after $took ms with '
        '${body.length} bytes read (${_oneLine(cutOff)})',
      );
      return;
    }
    log.add(
      '$id: started at $started ms, all ${body.length} bytes read after '
      '$took ms, then answered 200',
    );
    final response = request.response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'id': id, 'updated_at': '2026-01-01T00:00:00.000Z'}));
    await response.close();
  }

  Future<void> stop() => _server.close(force: true);
}

/// A server on a bare socket that reads a request, answers with the head of
/// a `200` and the first bytes of its 500-byte body, and drops the
/// connection.
final class _HalfAnswerServer(final ServerSocket _server) {
  this {
    _server.listen(_accept);
  }

  static Future<_HalfAnswerServer> start() async => _HalfAnswerServer(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
  );

  static const _halfAnswer =
      'HTTP/1.1 200 OK\r\n'
      'Content-Type: application/json\r\n'
      'Content-Length: 500\r\n'
      '\r\n'
      '{"id":';

  /// The head of every request it read, in the order they came in.
  final List<String> heads = [];

  final List<Socket> _sockets = [];

  Uri get url => Uri.parse('http://${_server.address.host}:${_server.port}');

  void _accept(Socket socket) {
    _sockets.add(socket);
    final received = BytesBuilder();
    var answered = false;
    socket.listen(
      (data) {
        if (answered) return;
        received.add(data);
        final bytes = received.toBytes();
        final headEnd = _endOfHead(bytes);
        if (headEnd < 0) return;
        final head = latin1.decode(bytes.sublist(0, headEnd - 4));
        final length = int.tryParse(_header(head, 'content-length') ?? '') ?? 0;
        // The whole request first: unread bytes would turn the close into a
        // reset, and the client might never see the head of the answer.
        if (bytes.length < headEnd + length) return;
        answered = true;
        heads.add(head);
        socket.add(latin1.encode(_halfAnswer));
        unawaited(
          socket.flush().whenComplete(socket.destroy).catchError((Object _) {}),
        );
      },
      onError: (Object _) {},
      cancelOnError: true,
    );
  }

  Future<void> stop() async {
    for (final socket in _sockets) {
      socket.destroy();
    }
    await _server.close();
  }
}

/// A client that writes down every request it sends, then sends it.
final class _CountingClient(final http.Client _inner) extends http.BaseClient {
  /// `METHOD /path` of every request, in the order they were sent.
  final List<String> sent = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sent.add('${request.method} ${request.url.path}');
    return _inner.send(request);
  }
}

/// An HTTP server whose API moved: a write is answered [status] with the new
/// address in `Location`, `/moved/...`, where it is answered `200` with its
/// record; a pull gets an empty page.
final class _RedirectServer(final HttpServer _server, final int status) {
  this {
    _server.listen(_serve);
  }

  static Future<_RedirectServer> start(int status) async => _RedirectServer(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    status,
  );

  /// `METHOD /path` of every request, in the order they came in.
  final List<String> requests = [];

  Uri get url => Uri.parse('http://${_server.address.host}:${_server.port}');

  Future<void> _serve(HttpRequest request) async {
    final path = request.uri.path;
    requests.add('${request.method} $path');
    final body = await utf8.decoder.bind(request).join();
    final response = request.response;
    if (request.method == 'GET') {
      response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'items': <Object?>[]}));
    } else if (path.startsWith('/moved/')) {
      final record = jsonDecode(body) as Map<String, Object?>;
      response
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({...record, 'updated_at': '2026-01-01T00:00:00.000Z'}),
        );
    } else {
      response
        ..statusCode = status
        ..headers.set(
          HttpHeaders.locationHeader,
          url.replace(path: '/moved$path').toString(),
        );
    }
    await response.close();
  }

  Future<void> stop() => _server.close(force: true);
}
