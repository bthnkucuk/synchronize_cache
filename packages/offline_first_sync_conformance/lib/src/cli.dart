import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_conformance/src/options.dart';
import 'package:offline_first_sync_conformance/src/report.dart';
import 'package:offline_first_sync_conformance/src/run.dart';

/// The exit code of a usage error (`EX_USAGE`).
const usageError = 64;

ArgParser _parser() => ArgParser(usageLineLength: 80)
  ..addOption(
    'base-url',
    help:
        'The API\'s base URL, e.g. http://localhost:8080: every path is '
        'resolved below it.',
    valueHelp: 'url',
  )
  ..addOption(
    'token',
    help:
        'The bearer token of a test user ("Bearer " is added unless the '
        'value names its scheme). Default: \$CONFORMANCE_TOKEN.',
  )
  ..addOption('kind', help: 'The kind to write and pull.', defaultsTo: 'todos')
  ..addOption(
    'sample',
    help:
        'One record the kind accepts, as JSON, without id and versions. '
        'Default: {"title": "Conformance check"}.',
  )
  ..addOption(
    'device',
    help: 'The X-Device-Id of the kit\'s writes.',
    defaultsTo: 'conformance',
  )
  ..addOption('report', help: 'Write the report as Markdown to this file.')
  ..addOption('json', help: 'Write the report as JSON to this file.')
  ..addOption(
    'only',
    help:
        'Run only these groups or check ids, comma-separated (--list shows '
        'them).',
  )
  ..addOption(
    'feed',
    help: 'Also check the live feed.',
    allowed: ['none', 'ws', 'socketio'],
    defaultsTo: 'none',
  )
  ..addOption(
    'feed-path',
    help:
        'Where the feed is below the origin. Default: /ws, or /socket_io for '
        'socket.io (a stock socket.io server is at /socket.io).',
  )
  ..addOption(
    'throttle',
    help:
        'A request of the server\'s own that makes its next write answer 429 '
        'or 503, for the retry-after check: \'<METHOD> <path> [json]\' — the '
        'demo backend: \'POST /simulate/throttle {"requests":1,"retryAfter":1}\'.',
  )
  ..addFlag('verbose', abbr: 'v', help: 'Print every request as it is made.')
  ..addFlag('list', help: 'List the checks and their groups, and exit.')
  ..addFlag('help', abbr: 'h', help: 'Show this help.', negatable: false);

/// Runs the kit as the command line asks, writes to [out] and [err], and
/// returns the exit code: 0 when no check FAILed, 1 when one did,
/// [usageError] for arguments it cannot use.
Future<int> runCli(
  List<String> arguments, {
  required StringSink out,
  required StringSink err,
  Map<String, String>? environment,
  http.Client? client,
}) async {
  final parser = _parser();
  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (error) {
    err
      ..writeln(error.message)
      ..writeln()
      ..writeln(_usage(parser));
    return usageError;
  }
  if (args.flag('help')) {
    out.writeln(_usage(parser));
    return 0;
  }
  if (args.flag('list')) {
    for (final check in allChecks) {
      out.writeln(
        '${check.id.padRight(28)} ${check.group.padRight(12)} ${check.title}',
      );
    }
    return 0;
  }

  final (options, problem) = _optionsOf(
    args,
    environment ?? Platform.environment,
  );
  if (options == null) {
    err
      ..writeln(problem)
      ..writeln()
      ..writeln(_usage(parser));
    return usageError;
  }

  final verbose = args.flag('verbose');
  final run = ConformanceRun(
    options,
    client: client,
    onResult: (result) => out.writeln(
      '  ${result.outcome.label.padRight(4)}  ${result.id.padRight(26)} '
      '${_short(result.evidence)}',
    ),
    onExchange: verbose
        ? (exchange) => out.writeln(
            '        ${exchange.requestLine} → ${_short(exchange.statusLine, 100)} '
            '(${exchange.took.inMilliseconds} ms)',
          )
        : null,
  );
  out.writeln(
    'Checking ${options.baseUrl}, kind "${options.kind}" — run '
    '${run.runId}, records conformance-${run.runId}-…',
  );
  final report = await run.run();
  out
    ..writeln()
    ..writeln(
      '${report.totals} in '
      '${(report.took.inMilliseconds / 1000).toStringAsFixed(1)} s.',
    );
  final fixFirst = report.fixFirst;
  if (fixFirst.isNotEmpty) {
    out.writeln('What to fix first:');
    for (final (index, result) in fixFirst.indexed) {
      out.writeln('  ${index + 1}. ${result.id} (${result.tier.label})');
    }
  }
  final left = report.cleanUp.left;
  out.writeln(
    'Records: ${report.cleanUp.written} written, ${report.cleanUp.deleted} '
    'deleted at the end${left.isEmpty ? '.' : ', ${left.length} left (the '
              'server refused their delete).'}',
  );
  for (final (option, render) in [
    ('report', markdownReport),
    ('json', jsonReport),
  ]) {
    final path = args.option(option);
    if (path == null) continue;
    await File(path).writeAsString(render(report));
    out.writeln('Wrote $path.');
  }
  return report.passed ? 0 : 1;
}

/// The options [args] ask for, or why there are none.
(ConformanceOptions?, String?) _optionsOf(
  ArgResults args,
  Map<String, String> environment,
) {
  final baseUrl = Uri.tryParse(args.option('base-url') ?? '');
  if (baseUrl == null || !baseUrl.hasScheme || baseUrl.host.isEmpty) {
    return (null, '--base-url is required: http(s)://host[:port][/path].');
  }
  final token = args.option('token') ?? environment['CONFORMANCE_TOKEN'];
  if (token == null || token.trim().isEmpty) {
    return (null, '--token (or \$CONFORMANCE_TOKEN) is required.');
  }
  Map<String, Object?>? sample;
  final rawSample = args.option('sample');
  if (rawSample != null) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawSample);
    } on FormatException catch (error) {
      return (null, '--sample is not JSON: ${error.message}');
    }
    if (decoded is! Map<String, Object?>) {
      return (null, '--sample must be a JSON object.');
    }
    sample = decoded;
  }
  ThrottleHook? throttle;
  final rawThrottle = args.option('throttle');
  if (rawThrottle != null) {
    try {
      throttle = ThrottleHook.parse(rawThrottle);
    } on FormatException catch (error) {
      return (null, '--throttle: ${error.message}');
    }
  }
  final only = {
    for (final name in (args.option('only') ?? '').split(','))
      if (name.trim().isNotEmpty) name.trim(),
  };
  final known = {...checkGroups, for (final check in allChecks) check.id};
  final unknown = only.difference(known);
  if (unknown.isNotEmpty) {
    return (
      null,
      '--only names no check: ${unknown.join(', ')}. The groups: '
          '${checkGroups.join(', ')}.',
    );
  }
  return (
    ConformanceOptions(
      baseUrl: baseUrl,
      token: token,
      kind: args.option('kind')!,
      sample: sample,
      device: args.option('device')!,
      only: only,
      feed: FeedKind.values.byName(args.option('feed')!),
      feedPath: args.option('feed-path'),
      throttle: throttle,
    ),
    null,
  );
}

String _usage(ArgParser parser) =>
    'Checks a backend against the sync contract of offline_first_sync_drift.\n'
    '\n'
    'Usage: offline_first_sync_conformance --base-url <url> --token <bearer> '
    '[options]\n'
    '\n'
    '${parser.usage}';

String _short(String text, [int max = 140]) {
  final line = text.replaceAll('\n', ' ');
  return line.length <= max ? line : '${line.substring(0, max)}…';
}
