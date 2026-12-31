// Edge cases of RestTransport under SyncEngine, review round 2026-10-02 (the
// catalogue and its findings: .claude/reviews/2026-10-02/edge_cases.md):
// what a sync makes of a write that the API did not answer — a 200 HTML page
// (FA4c), a redirect (FA12; what the transport alone returns is in
// test/unit/rest_transport_edge_test.dart). Every test asserts what should
// happen and carries what it measured in the reasons of its expectations
// (and prints it); a test skipped as a finding fails with `--run-skipped`.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

import 'e2e/helpers/test_database.dart';

/// What a test measured, in its output as well as in its reasons.
// ignore: avoid_print
void _report(String line) => print(line);

/// An engine for the test database's one table, disposed after the test.
SyncEngine<TestDatabase> _engineFor(
  TestDatabase db,
  RestTransport transport, {
  SyncConfig config = const SyncConfig(),
}) {
  final engine = SyncEngine(
    db: db,
    transport: transport,
    tables: [
      SyncableTable<TestEntity>(
        kind: 'test_entity',
        table: db.testEntities,
        fromJson: TestEntity.fromJson,
        toJson: (item) => item.toJson(),
        toInsertable: (item) => item.toInsertable(),
      ),
    ],
    config: config,
  );
  addTearDown(engine.dispose);
  return engine;
}

/// A test database, closed after the test.
TestDatabase _database() {
  final db = TestDatabase();
  addTearDown(db.close);
  return db;
}

/// An edit made on this device, queued for the server.
UpsertOp _localEdit() => UpsertOp(
  opId: 'op-1',
  kind: 'test_entity',
  id: 'e-1',
  localTimestamp: DateTime.now().toUtc(),
  payloadJson: const {'id': 'e-1', 'name': 'Written offline'},
);

String _outbox(List<OutboxEntry> entries) => entries.isEmpty
    ? 'empty'
    : [
        for (final e in entries)
          '${e.opId} (tryCount ${e.tryCount}${e.stuck ? ', stuck' : ''}'
              '${e.lastError == null ? '' : ', lastError: ${e.lastError}'})',
      ].join(', ');

void main() {
  test('FA4c a write answered 200 text/html — an SPA fallback, a proxy or '
      'captive-portal page — is not taken as pushed: the op stays '
      'queued', () async {
    const page =
        '<!doctype html><html><head><title>Sign in to the Wi-Fi</title>'
        '</head><body><form action="/login"></form></body></html>';
    final requests = <String>[];
    final transport = RestTransport(
      base: Uri.parse('https://api.example.com'),
      token: () async => 'Bearer test-token',
      client: MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        return request.method == 'GET'
            ? http.Response(
                jsonEncode({'items': <Object?>[]}),
                200,
                headers: const {'content-type': 'application/json'},
              )
            : http.Response(
                page,
                200,
                headers: const {'content-type': 'text/html'},
              );
      }),
      backoffMin: const Duration(milliseconds: 1),
      backoffMax: const Duration(milliseconds: 2),
      maxRetries: 1,
    );
    final db = _database();
    final engine = _engineFor(db, transport);
    await db.outbox.enqueue(_localEdit());
    final queued = await db.outbox.getEntries();

    final stats = await engine.sync();
    final outbox = await db.outbox.getEntries();

    final evidence =
        'every write answered 200 text/html (${page.length} bytes), every '
        'list an empty page; outbox before the sync: ${_outbox(queued)}; '
        'requests: $requests; $stats; outbox after the sync: '
        '${_outbox(outbox)}';
    _report('FA4c: $evidence');
    expect(stats.pushed, 0, reason: evidence);
    expect(outbox.map((e) => e.opId), ['op-1'], reason: evidence);
    // Not the op's fault: no attempt of its budget is used up.
    expect(outbox.single.tryCount, 0, reason: evidence);
  });

  for (final status in [
    HttpStatus.permanentRedirect,
    HttpStatus.movedPermanently,
  ]) {
    test('FA12 a write answered $status at every sync is not parked as stuck: '
        'the API moved, the op did nothing wrong — a 308 on the same origin is '
        'followed, a 301 waits', () async {
      final server = await _RedirectServer.start(status);
      addTearDown(server.stop);
      final transport = RestTransport(
        base: server.url,
        token: () async => 'Bearer test-token',
        backoffMin: const Duration(milliseconds: 1),
        backoffMax: const Duration(milliseconds: 2),
        maxRetries: 1,
        requestTimeout: const Duration(seconds: 5),
      );
      addTearDown(transport.close);
      const config = SyncConfig();
      final db = _database();
      final engine = _engineFor(db, transport, config: config);
      await db.outbox.enqueue(_localEdit());

      // One sync more than the op's budget: the last one shows what a parked
      // op gets.
      final rounds = <String>[];
      var stuck = <Op>[];
      var outbox = <OutboxEntry>[];
      for (var sync = 1; sync <= config.maxOutboxTryCount + 1; sync++) {
        final before = server.requests.length;
        final stats = await engine.sync();
        outbox = await db.outbox.getEntries(stuckAt: config.maxOutboxTryCount);
        stuck = await engine.getStuckOperations();
        final sent = server.requests.sublist(before);
        rounds.add(
          'sync $sync: ${sent.where((r) => r.startsWith('PUT')).length} PUT, '
          '$stats, tryCount '
          '${outbox.isEmpty ? '-' : outbox.single.tryCount}, '
          '${stuck.length} stuck',
        );
      }

      final writes = [
        for (final request in server.requests)
          if (!request.startsWith('GET')) request,
      ];
      final evidence =
          'maxOutboxTryCount ${config.maxOutboxTryCount}; every PUT answered '
          '$status with Location ${server.url.replace(path: '/moved/...')}; '
          '${rounds.join('; ')}; outbox at the end: ${_outbox(outbox)}; the '
          'server saw $writes';
      _report('FA12 engine: $evidence');
      expect(stuck, isEmpty, reason: evidence);
      expect(
        outbox.isEmpty ? 0 : outbox.single.tryCount,
        0,
        reason: 'a redirect costs the op no attempt: $evidence',
      );
      if (status == HttpStatus.permanentRedirect) {
        // Followed at the first sync, and done.
        expect(outbox, isEmpty, reason: evidence);
        expect(writes.take(2), [
          'PUT /test_entity/e-1',
          'PUT /moved/test_entity/e-1',
        ], reason: evidence);
      } else {
        // Not followed: still queued, sent again at every sync.
        expect(outbox.map((e) => e.opId), ['op-1'], reason: evidence);
        expect(
          writes,
          hasLength(config.maxOutboxTryCount + 1),
          reason: evidence,
        );
      }
    });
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
