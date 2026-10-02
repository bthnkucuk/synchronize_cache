/// Checks a backend against the sync contract of `offline_first_sync_drift`
/// (`docs/backend-transport.md`): the HTTP contract request by request, then
/// the real client — `RestTransport` and `SyncEngine` — and the live feed.
///
/// ```dart
/// final report = await ConformanceRun(
///   ConformanceOptions(
///     baseUrl: Uri.parse('http://localhost:8080'),
///     token: token,
///   ),
/// ).run();
/// print(markdownReport(report));
/// ```
library;

export 'src/check.dart' show Check, CheckResult, Layer, Outcome, Tier;
export 'src/options.dart' show ConformanceOptions, FeedKind, ThrottleHook;
export 'src/report.dart'
    show CleanUp, ConformanceReport, jsonReport, markdownReport;
export 'src/run.dart' show ConformanceRun, allChecks, checkGroups;
export 'src/wire.dart' show Exchange;
