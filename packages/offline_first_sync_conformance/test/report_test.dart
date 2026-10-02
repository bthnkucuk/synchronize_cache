import 'dart:convert';

import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';
import 'package:test/test.dart';

import 'support/fake_server.dart';
import 'support/harness.dart';

/// The report: a table per layer, what to fix first, the curl of every
/// FAIL, the settings the server needs, what the run left — and the token
/// in none of it.
void main() {
  late ConformanceReport report;

  setUpAll(() async {
    final server = FakeServer(
      faults: {
        Fault.anyToken,
        Fault.conflictWithoutRecord,
        Fault.exposeWithoutDateEtag,
        Fault.batchLimit50,
      },
    );
    await server.start();
    report = await runAgainst(
      server,
      only: {'auth', 'upsert', 'cors.expose', 'batch.size', 'client.push'},
    );
    await server.close();
  });

  test('what to fix first: the costliest FAIL first, then in run order', () {
    expect(
      [for (final result in report.fixFirst) result.id],
      ['auth.401', 'upsert.stale-base', 'cors.expose'],
    );
    expect(report.fixFirst.first.tier, Tier.nothingSyncs);
  });

  test('Markdown: the totals, a table per layer, the fixes in order, a '
      'curl per FAIL, the settings, the records', () {
    final markdown = markdownReport(report);
    expect(markdown, contains('# Backend conformance: '));
    expect(markdown, contains(report.totals));
    expect(markdown, contains('## The HTTP contract'));
    expect(markdown, contains('## The real client'));
    expect(markdown, contains('| `upsert.stale-base` | **FAIL** |'));
    final fixes = markdown.indexOf('## What to fix first');
    expect(
      markdown.indexOf('1. **`auth.401`** (Nothing syncs)', fixes),
      greaterThan(fixes),
    );
    expect(markdown, contains('## The curl of every FAIL'));
    expect(markdown, contains('### `cors.expose`'));
    expect(markdown, contains('curl -sS -i'));
    expect(
      markdown,
      contains(r'-H "Authorization: Bearer $CONFORMANCE_TOKEN"'),
    );
    expect(markdown, contains('RestTransport(batchSize: 50) at most'));
    expect(markdown, contains('## What the kit left on the server'));
    expect(markdown, contains('> '));
  });

  test('the token is in no report', () {
    expect(markdownReport(report), isNot(contains(FakeServer.token)));
    expect(jsonReport(report), isNot(contains(FakeServer.token)));
  });

  test('JSON: the totals, the order of the fixes, every check with its '
      'decisive request and its curl', () {
    final json = jsonDecode(jsonReport(report)) as Map<String, dynamic>;
    expect(json['passed'], isFalse);
    expect(json['totals'], {
      'pass': report.count(Outcome.pass),
      'fail': 3,
      'skip': report.count(Outcome.skip),
    });
    expect(json['fixFirst'], ['auth.401', 'upsert.stale-base', 'cors.expose']);
    final checks = (json['checks'] as List).cast<Map<String, dynamic>>();
    final stale = checks.firstWhere((c) => c['id'] == 'upsert.stale-base');
    expect(stale['outcome'], 'fail');
    expect(stale['contract'], contains('409 Conflict'));
    expect(
      (stale['decisive'] as Map)['curl'],
      startsWith('curl -sS -i -X PUT'),
    );
    expect(
      ((stale['decisive'] as Map)['request'] as Map)['headers'],
      containsPair('Authorization', '<redacted>'),
    );
  });

  test(
    'a check with hundreds of requests keeps 30 of them in the JSON',
    () async {
      final server = await fakeServer();
      final many = await runAgainst(
        server,
        only: {'batch.size', 'paging.walk'},
      );
      final json = jsonDecode(jsonReport(many)) as Map<String, dynamic>;
      for (final check
          in (json['checks'] as List).cast<Map<String, dynamic>>()) {
        expect((check['exchanges'] as List).length, lessThanOrEqualTo(30));
      }
    },
  );

  test('a curl quotes what the shell would read otherwise', () {
    final exchange = Exchange(
      method: 'PUT',
      url: Uri.parse('http://localhost/todos/it%27s'),
      requestHeaders: const {
        'Authorization': 'Token abc',
        'X-Idempotency-Key': 'k',
      },
      requestBody: '{"title":"it\'s"}',
      took: Duration.zero,
    );
    expect(
      exchange.curl(),
      'curl -sS -i -X PUT \'http://localhost/todos/it%27s\' '
      '-H "Authorization: Token \$CONFORMANCE_TOKEN" '
      "-H 'X-Idempotency-Key: k' "
      "--data-raw '{\"title\":\"it'\\''s\"}'",
    );
  });
}
