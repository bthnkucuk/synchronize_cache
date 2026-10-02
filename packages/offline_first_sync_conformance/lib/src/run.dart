import 'dart:async';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/checks/basics.dart';
import 'package:offline_first_sync_conformance/src/checks/batch.dart';
import 'package:offline_first_sync_conformance/src/checks/cors.dart';
import 'package:offline_first_sync_conformance/src/checks/idempotency.dart';
import 'package:offline_first_sync_conformance/src/checks/paging.dart';
import 'package:offline_first_sync_conformance/src/checks/timestamps.dart';
import 'package:offline_first_sync_conformance/src/client/client_checks.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/feed.dart';
import 'package:offline_first_sync_conformance/src/fixtures.dart';
import 'package:offline_first_sync_conformance/src/options.dart';
import 'package:offline_first_sync_conformance/src/report.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// Every check, in the order a run makes them: the endpoints of one record,
/// paging, idempotency, batch, versions, what browsers need — then the real
/// client and the live feed.
const allChecks = <Check>[
  ...basicChecks,
  ...pagingChecks,
  ...idempotencyChecks,
  ...batchChecks,
  ...timestampChecks,
  ...corsChecks,
  ...clientChecks,
  ...feedChecks,
];

/// The groups `--only` knows, in run order.
List<String> get checkGroups => [
  ...{for (final check in allChecks) check.group},
];

/// One run of the kit against a server: the selected checks, one after the
/// other, then the clean-up of the kit's records.
final class ConformanceRun {
  /// [client] is closed by [run] only when the run made it; [runId] names
  /// the run's records (8 hex digits by default); [onResult] and
  /// [onExchange] are told as checks finish and requests complete.
  ConformanceRun(
    this.options, {
    http.Client? client,
    String? runId,
    this.onResult,
    this.onExchange,
    this.checkTimeout = const Duration(minutes: 5),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       runId = runId ?? _newRunId();

  final ConformanceOptions options;
  final String runId;
  final void Function(CheckResult result)? onResult;
  final void Function(Exchange exchange)? onExchange;

  /// The longest one check may take.
  final Duration checkTimeout;
  final http.Client _client;
  final bool _ownsClient;

  Future<ConformanceReport> run() async {
    final startedAt = DateTime.now().toUtc();
    final watch = Stopwatch()..start();
    final wire = Wire(
      base: options.baseUrl,
      authorization: options.authorization,
      kind: options.kind,
      client: _client,
      device: options.device,
      timeout: options.requestTimeout,
    )..onExchange = onExchange;
    final fixtures = Fixtures(
      run: runId,
      wire: wire,
      sample: options.sampleRecord,
    );
    final context = CheckContext(
      options: options,
      wire: wire,
      fixtures: fixtures,
      client: _client,
    );
    try {
      final results = <CheckResult>[];
      for (final check in allChecks) {
        if (!options.selects(check.id, check.group)) continue;
        final result = await _make(check, context);
        results.add(result);
        onResult?.call(result);
      }
      final cleanUp = await _cleanUp(wire, fixtures);
      return ConformanceReport(
        baseUrl: options.baseUrl,
        kind: options.kind,
        runId: runId,
        startedAt: startedAt,
        took: watch.elapsed,
        results: results,
        advice: context.advice,
        cleanUp: cleanUp,
        notes: [
          if (options.droppedSampleFields.isNotEmpty)
            'The sample\'s ${options.droppedSampleFields.join(', ')} were left '
                'out: the id is the kit\'s, the versions are the server\'s.',
        ],
      );
    } finally {
      if (_ownsClient) _client.close();
    }
  }

  Future<CheckResult> _make(Check check, CheckContext context) async {
    final from = context.wire.exchanges.length;
    final watch = Stopwatch()..start();
    Verdict verdict;
    try {
      verdict = await check.run(context).timeout(checkTimeout);
    } on SetupFailure catch (failure) {
      verdict = Verdict.skip(
        'Could not set up: ${failure.reason}.',
        decisive: failure.exchange,
      );
    } on TimeoutException {
      verdict = Verdict.fail(
        'The check did not finish within ${checkTimeout.inSeconds} s.',
      );
    } on Object catch (error) {
      verdict = Verdict.fail('The check could not finish: $error');
    }
    final exchanges = context.wire.exchanges.sublist(from);
    return CheckResult(
      id: check.id,
      group: check.group,
      layer: check.layer,
      title: check.title,
      contract: check.contract,
      section: check.section,
      why: check.why,
      tier: verdict.tier ?? check.tier,
      outcome: verdict.outcome,
      evidence: verdict.evidence,
      exchanges: exchanges,
      decisive: verdict.decisive ?? (exchanges.isEmpty ? null : exchanges.last),
      took: watch.elapsed,
    );
  }

  /// Deletes every record the kit wrote — `X-Force-Delete`, a key of its
  /// own — eight at a time.
  Future<CleanUp> _cleanUp(Wire wire, Fixtures fixtures) async {
    final ids = fixtures.written.toList();
    var deleted = 0;
    var absent = 0;
    final left = <String, String>{};
    for (var from = 0; from < ids.length; from += 8) {
      await Future.wait([
        for (final id in ids.skip(from).take(8))
          wire.delete(id, key: fixtures.key(), force: true).then((answer) {
            if (answer.ok) {
              deleted++;
            } else if (answer.status == 404) {
              absent++;
            } else {
              left[id] = answer.statusLine;
            }
          }),
      ]);
    }
    return CleanUp(
      written: ids.length,
      deleted: deleted,
      absent: absent,
      left: left,
    );
  }

  static String _newRunId() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 4; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }
}
