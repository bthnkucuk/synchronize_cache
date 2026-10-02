@Tags(['e2e'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';
import 'package:test/test.dart';

import 'backend_server.dart';

/// The demo backend (`example/backend`) is the reference: it passes every
/// check of the kit. Started with `dart_frog dev` on a free port, signed in
/// as a user of this run's own, checked for `todos` and for `readings` (a
/// kind of the generic store), over `/ws` and socket.io, its throttle hook
/// named for `retry-after` — and once through the CLI, as a process.
void main() {
  final server = BackendServer(
    backendPath: BackendServer.pathFrom(Directory.current.path),
  );
  late String token;

  setUpAll(() async {
    await server.start();
    final user =
        'conformance-e2e-${Random().nextInt(1 << 32).toRadixString(16)}';
    final login = await http.post(
      server.baseUrl.replace(path: '/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'user': user}),
    );
    expect(login.statusCode, 200, reason: login.body);
    token = (jsonDecode(login.body) as Map<String, dynamic>)['token'] as String;
  });

  tearDownAll(server.stop);

  /// The checks the demo backend skips, and why: it does not check
  /// If-Match (the body's _baseUpdatedAt decides).
  const skippedByDesign = {'if-match'};

  Future<ConformanceReport> check(ConformanceOptions options) async {
    final report = await ConformanceRun(options).run();
    for (final result in report.results) {
      // The evidence, for the round's report.
      // ignore: avoid_print
      print(
        '[conformance] ${result.outcome.label} ${result.id} — ${result.evidence}',
      );
    }
    // ignore: avoid_print
    print('[conformance] ${report.totals}; records ${report.cleanUp.toJson()}');
    return report;
  }

  void expectReference(ConformanceReport report) {
    final failed = [
      for (final result in report.results)
        if (result.outcome == Outcome.fail) '${result.id}: ${result.evidence}',
    ];
    expect(failed, isEmpty);
    final skipped = {
      for (final result in report.results)
        if (result.outcome == Outcome.skip) result.id,
    };
    expect(skipped.difference(skippedByDesign), isEmpty);
    expect(report.cleanUp.left, isEmpty);
  }

  test('todos: every check, the feed over /ws, the throttle hook', () async {
    final report = await check(
      ConformanceOptions(
        baseUrl: server.baseUrl,
        token: token,
        feed: FeedKind.ws,
        throttle: ThrottleHook.parse(
          'POST /simulate/throttle {"requests":1,"retryAfter":1}',
        ),
      ),
    );
    expectReference(report);
    expect(report.results, hasLength(allChecks.length));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('readings, a kind of the generic store: every check, the feed over '
      'socket.io', () async {
    final report = await check(
      ConformanceOptions(
        baseUrl: server.baseUrl,
        token: token,
        kind: 'readings',
        sample: const {'sensor': 'conformance', 'value': 21.5},
        feed: FeedKind.socketio,
        throttle: ThrottleHook.parse(
          'POST /simulate/throttle {"requests":1,"retryAfter":1}',
        ),
      ),
    );
    expectReference(report);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('the CLI, as a process: exit 0, the reports written', () async {
    final directory = await Directory.systemTemp.createTemp('conformance_e2e');
    addTearDown(() => directory.delete(recursive: true));
    final markdown = '${directory.path}/report.md';
    final json = '${directory.path}/report.json';
    final result = await Process.run(
      Platform.resolvedExecutable,
      [
        'run',
        'bin/offline_first_sync_conformance.dart',
        '--base-url',
        server.baseUrl.toString(),
        '--only',
        'health,auth,upsert,paging',
        '--report',
        markdown,
        '--json',
        json,
      ],
      environment: {'CONFORMANCE_TOKEN': token},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(await File(markdown).readAsString(), contains('0 FAIL'));
    final decoded =
        jsonDecode(await File(json).readAsString()) as Map<String, dynamic>;
    expect(decoded['passed'], isTrue);
    expect((decoded['checks'] as List).length, greaterThanOrEqualTo(10));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
