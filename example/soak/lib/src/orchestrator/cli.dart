import 'dart:io';

import 'package:soak/src/orchestrator/options.dart';
import 'package:soak/src/orchestrator/run_context.dart';
import 'package:soak/src/orchestrator/scenarios/day.dart';
import 'package:soak/src/orchestrator/scenarios/scale.dart';
import 'package:soak/src/orchestrator/scenarios/soak.dart';
import 'package:soak/src/orchestrator/scenarios/wakes.dart';

/// `fvm dart run soak [scenario] [options]`; see the package's README.
Future<int> runCli(List<String> arguments) async {
  final SoakOptions options;
  try {
    options = SoakOptions.parse(arguments);
  } on FormatException catch (error) {
    stderr
      ..writeln(error.message)
      ..writeln()
      ..writeln(_usage());
    return 64;
  }
  if (options.help) {
    stdout.writeln(_usage());
    return 0;
  }
  final run = await RunContext.create(options);
  try {
    await switch (options.scenario) {
      'soak' => runSoak(run),
      'pull' => runPull(run),
      'push' => runPush(run),
      'big-rows' => runBigRows(run),
      'pages' => runPages(run),
      'wakes' => runWakes(run),
      'storm' => runStorm(run),
      'big-db' => runBigDb(run),
      'day' => runDayScenario(run),
      final other => throw StateError('No scenario $other'),
    };
  } on Object catch (error, stackTrace) {
    stderr
      ..writeln('The run failed: $error')
      ..writeln(stackTrace);
    try {
      run.report.note(run.seconds, 'the run failed: $error');
      await run.close();
    } on Object catch (closing) {
      stderr.writeln('Closing failed too: $closing');
    }
    return 1;
  }
  final failed = run.report.verdicts.where((v) => !v.passed).toList();
  for (final verdict in run.report.verdicts) {
    stdout.writeln(
      '${verdict.passed ? 'PASS' : 'FAIL'} ${verdict.check}: '
      '${verdict.evidence}',
    );
  }
  return failed.isEmpty ? 0 : 1;
}

String _usage() {
  final out = StringBuffer()
    ..writeln('fvm dart run soak [scenario] [options]')
    ..writeln()
    ..writeln('Scenarios:');
  for (final MapEntry(:key, :value) in scenarios.entries) {
    out.writeln('  ${key.padRight(10)} $value');
  }
  out
    ..writeln()
    ..writeln(SoakOptions.parser().usage);
  return out.toString();
}
