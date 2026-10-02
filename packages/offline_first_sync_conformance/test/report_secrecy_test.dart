import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';
import 'package:test/test.dart';

import 'support/fake_server.dart';
import 'support/harness.dart';

/// No report holds the token (README, "Run it") — the security pass of
/// 2026-10-02 found one that did.
void main() {
  test('a feed whose handshake is answered with an error: the verdicts and '
      'the reports name the failure, never the run\'s token', () async {
    final server = await fakeServer();
    // Not the feed's path: the server answers the upgrade with an error, and
    // dart:io says "Connection to 'http://…/nope?token=…' was not
    // upgraded".
    final report = await ConformanceRun(
      ConformanceOptions(
        baseUrl: server.baseUrl,
        token: FakeServer.token,
        only: const {'feed'},
        feed: FeedKind.ws,
        feedPath: '/nope',
      ),
    ).run();

    final wake = report.results.singleWhere((r) => r.id == 'feed.wake');
    expect(wake.outcome, Outcome.fail);
    expect(
      wake.evidence,
      contains('was not upgraded'),
      reason: 'still says what happened',
    );
    for (final (what, text) in [
      ('feed.wake', wake.evidence),
      ('the Markdown report', markdownReport(report)),
      ('the JSON report', jsonReport(report)),
    ]) {
      expect(text, isNot(contains(FakeServer.token)), reason: what);
    }
  });
}
