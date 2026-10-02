import 'dart:io';

import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';
import 'package:test/test.dart';

import 'support/fake_server.dart';
import 'support/harness.dart';

/// A whole run: every check against a server that keeps the contract, the
/// kit's records and nobody else's, what it calls, and the clean-up.
void main() {
  test('a server that keeps the contract passes every check; what it does '
      'not offer is a SKIP that says so', () async {
    final server = await fakeServer();
    final report = await runAgainst(
      server,
      feed: FeedKind.ws,
      throttle: ThrottleHook.parse('POST /hook/throttle'),
    );
    expect(report.results, hasLength(allChecks.length));
    expect(
      [
        for (final result in report.results)
          if (result.outcome != Outcome.pass)
            '${result.id}: ${result.evidence}',
      ],
      [startsWith('if-match: The server does not check If-Match')],
    );
    expect(report.passed, isTrue);
    expect(report.fixFirst, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('the kit writes only records of its own, leaves the others alone, '
      'and deletes its own at the end', () async {
    final server = await fakeServer();
    server.records['todos'] = {
      'someone-elses': {
        'id': 'someone-elses',
        'title': 'Not the kit\'s',
        'updated_at': DateTime.utc(2026, 1, 1),
        'deleted_at': null,
      },
    };
    final report = await runAgainst(
      server,
      only: {'upsert', 'delete', 'paging', 'batch', 'client'},
    );
    final prefix = 'conformance-${report.runId}-';
    final others = server.records['todos']!.keys
        .where((id) => !id.startsWith(prefix))
        .toList();
    expect(others, ['someone-elses']);
    expect(server.records['todos']!['someone-elses']!['deleted_at'], isNull);
    final live = [
      for (final MapEntry(:key, :value) in server.records['todos']!.entries)
        if (key.startsWith(prefix) && value['deleted_at'] == null) key,
    ];
    expect(live, isEmpty, reason: 'every record of the kit is deleted');
    expect(report.cleanUp.left, isEmpty);
    expect(report.cleanUp.deleted, greaterThan(100));
    // Writes and deletes of the run name the kit's records only.
    final touched = [
      for (final (line, _) in server.requests)
        if (line.startsWith('PUT') || line.startsWith('DELETE')) line,
    ];
    expect(touched, isNotEmpty);
    expect(
      touched.where(
        (line) => !line.contains('/todos/conformance-${report.runId}-'),
      ),
      isEmpty,
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('the kit calls nothing but the contract\'s endpoints — and the hook '
      'it was given', () async {
    final server = await fakeServer();
    await runAgainst(
      server,
      throttle: ThrottleHook.parse('POST /hook/throttle'),
    );
    final paths = {
      for (final (line, _) in server.requests)
        Uri.parse(line.split(' ')[1]).pathSegments.firstOrNull ?? '',
    };
    expect(paths, {'health', 'todos', 'batch', 'hook'});
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('what the server refuses to delete is said, not hidden', () async {
    final server = await fakeServer({Fault.forceDeleteRefused});
    final report = await runAgainst(server, only: {'upsert.create'});
    expect(report.cleanUp.left, hasLength(1));
    expect(report.cleanUp.left.values.single, startsWith('409'));
    expect(markdownReport(report), contains('1 were refused'));
  });

  test('--only selects groups and check ids', () async {
    final server = await fakeServer();
    final report = await runAgainst(server, only: {'health', 'paging.walk'});
    expect(
      [for (final result in report.results) result.id],
      ['health', 'paging.walk'],
    );
  });

  test('a server that does not answer: every check FAILs or SKIPs, the run '
      'ends', () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final report = await ConformanceRun(
      ConformanceOptions(
        baseUrl: Uri.parse('http://127.0.0.1:$port'),
        token: 'nobody',
        only: const {'health', 'auth', 'upsert', 'paging'},
      ),
    ).run();
    expect(report.passed, isFalse);
    expect(
      report.results.where((result) => result.outcome == Outcome.pass),
      isEmpty,
    );
    expect(
      report.results.firstWhere((r) => r.id == 'upsert.create').evidence,
      contains('no answer'),
    );
  });

  test(
    'a sample\'s id and versions are left out, and the report says so',
    () async {
      final server = await fakeServer();
      final report = await runAgainst(
        server,
        only: {'upsert.create'},
        sample: {'id': 'mine', 'updated_at': 'now', 'title': 'Kept'},
      );
      expect(report.results.single.outcome, Outcome.pass);
      expect(report.notes.single, contains('id, updated_at were left out'));
      expect(server.records['todos']!.keys, isNot(contains('mine')));
    },
  );
}
