import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';
import 'package:test/test.dart';

import 'fake_server.dart';

/// A [FakeServer] with [faults], started for the test and closed after it.
Future<FakeServer> fakeServer([Set<Fault> faults = const {}]) async {
  final server = FakeServer(faults: faults);
  await server.start();
  addTearDown(server.close);
  return server;
}

/// The checks [only] against [server] (every check when empty).
Future<ConformanceReport> runAgainst(
  FakeServer server, {
  Set<String> only = const {},
  String kind = 'todos',
  Map<String, Object?>? sample,
  FeedKind feed = FeedKind.none,
  ThrottleHook? throttle,
}) => ConformanceRun(
  ConformanceOptions(
    baseUrl: server.baseUrl,
    token: FakeServer.token,
    kind: kind,
    sample: sample,
    only: only,
    feed: feed,
    throttle: throttle,
  ),
).run();

/// The check [id] against a fake server with [faults].
Future<CheckResult> checkWith(
  String id, [
  Set<Fault> faults = const {},
  FeedKind feed = FeedKind.none,
  ThrottleHook? throttle,
]) async {
  final server = await fakeServer(faults);
  final report = await runAgainst(
    server,
    only: {id},
    feed: feed,
    throttle: throttle,
  );
  return report.results.singleWhere((result) => result.id == id);
}

/// A [CheckResult] with [outcome] whose evidence contains every one of
/// [saying].
Matcher outcome(Outcome outcome, [List<String> saying = const []]) =>
    isA<CheckResult>()
        .having((result) => result.outcome, 'outcome', outcome)
        .having(
          (result) => result.evidence,
          'evidence',
          allOf([for (final text in saying) contains(text)]),
        );

Matcher passes([List<String> saying = const []]) =>
    outcome(Outcome.pass, saying);
Matcher fails([List<String> saying = const []]) =>
    outcome(Outcome.fail, saying);
Matcher skips([List<String> saying = const []]) =>
    outcome(Outcome.skip, saying);
