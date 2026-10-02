import 'dart:convert';
import 'dart:io';

import 'package:soak/src/orchestrator/convergence.dart';
import 'package:soak/src/stats.dart';

/// A PASS or a FAIL, with the numbers that decided it.
final class const Verdict({
  required final String check,
  required final bool passed,
  required final String evidence,
}) {
  Map<String, Object?> toJson() => {
    'check': check,
    'passed': passed,
    'evidence': evidence,
  };
}

/// What a run measured, written as `report.json` and `summary.md`.
final class SoakReport {
  new({
    required this.scenario,
    required this.parameters,
    required this.startedAt,
  });

  final String scenario;
  final Map<String, Object?> parameters;
  final DateTime startedAt;
  Duration took = Duration.zero;

  /// Each device's samples, as they came.
  final Map<String, List<Map<String, Object?>>> deviceSamples = {};

  /// Each device's mission result.
  final Map<String, Map<String, Object?>> deviceResults = {};

  /// `(seconds, bytes)` of the backend's server process.
  final List<Point> backendRss = [];

  /// `(seconds, load average over a minute)` of the machine: what else ran.
  final List<Point> load = [];

  final List<Convergence> convergence = [];
  final List<Map<String, Object?>> timeline = [];
  final List<Verdict> verdicts = [];

  /// Anything else a scenario measured, by name.
  final Map<String, Object?> extra = {};

  void note(double seconds, String what) =>
      timeline.add({'t': seconds, 'what': what});

  // ---------------------------------------------------------------------------
  // Summaries
  // ---------------------------------------------------------------------------

  /// Warm-up ignored when judging growth: a process grows while it starts.
  double get warmUp {
    final seconds = took.inSeconds;
    return seconds < 120 ? seconds * 0.1 : (seconds * 0.1).clamp(60, 900);
  }

  List<Point> series(
    String device,
    double? Function(Map<String, Object?> sample) read,
  ) => [
    for (final sample
        in deviceSamples[device] ?? const <Map<String, Object?>>[])
      if (read(sample) case final value?)
        ((sample['t']! as num).toDouble(), value),
  ];

  static double? _num(Object? value) => value is num ? value.toDouble() : null;

  Map<String, Object?> deviceSummary(String device) {
    final samples = deviceSamples[device] ?? const [];
    final last = samples.isEmpty ? const <String, Object?>{} : samples.last;
    final rss = SeriesSummary.of(
      series(device, (s) => _num(s['rss'])),
      warmUp: warmUp,
    );
    final dbBytes = SeriesSummary.of(
      series(device, (s) => _num((s['db'] as Map?)?['bytes'])),
      warmUp: warmUp,
    );
    final outbox = SeriesSummary.of(
      series(device, (s) => _num(s['outbox'])),
      warmUp: warmUp,
    );
    final timers = SeriesSummary.of(
      series(device, (s) => _num((s['timers'] as Map?)?['alive'])),
      warmUp: warmUp,
    );
    final runs = <String, List<num>>{};
    final requests = <String, List<num>>{};
    for (final sample in samples) {
      for (final MapEntry(:key, :value)
          in ((sample['runLatencies'] as Map?) ?? const {}).entries) {
        (runs['$key'] ??= []).addAll((value as List).cast<num>());
      }
      for (final MapEntry(:key, :value)
          in ((sample['requestLatencies'] as Map?) ?? const {}).entries) {
        (requests['$key'] ??= []).addAll((value as List).cast<num>());
      }
    }
    final allRuns = [for (final values in runs.values) ...values];
    return {
      'rss': rss.toJson(),
      'dbBytes': dbBytes.toJson(),
      'outbox': outbox.toJson(),
      'timersAlive': timers.toJson(),
      'heap': heapSummary(device),
      'syncLatency': Latencies.of(allRuns).toJson(),
      'syncLatencyByTrigger': {
        for (final MapEntry(:key, :value) in runs.entries)
          key: Latencies.of(value).toJson(),
      },
      'requestLatency': {
        for (final MapEntry(:key, :value) in requests.entries)
          key: Latencies.of(value).toJson(),
      },
      'wire': last['wire'],
      'wireReadings': last['wireReadings'],
      'runs': last['runs'],
      'events': last['events'],
      'errors': last['errors'],
      'writes': last['writes'],
      'feed': last['feed'],
      'renewals': last['renewals'],
      'rows': last['rows'],
      'db': last['db'],
      'timers': last['timers'],
      'lastError': last['lastError'],
    };
  }

  /// The heap census: each watched class's count in the first census after
  /// the warm-up and in the last one, with the heap's size.
  Map<String, Object?> heapSummary(String device) {
    final censuses = [
      for (final sample
          in deviceSamples[device] ?? const <Map<String, Object?>>[])
        if (sample['heap'] case final Map<String, Object?> heap
            when heap['instances'] != null)
          (t: (sample['t']! as num).toDouble(), heap: heap),
    ];
    if (censuses.isEmpty) return const {};
    final settled = censuses.where((c) => c.t >= warmUp).toList();
    final first = (settled.length >= 2 ? settled : censuses).first;
    final last = censuses.last;
    final firstCounts = first.heap['instances']! as Map<String, Object?>;
    final lastCounts = last.heap['instances']! as Map<String, Object?>;
    return {
      'censuses': censuses.length,
      'fromSeconds': first.t,
      'toSeconds': last.t,
      'heapUsed': [first.heap['heapUsed'], last.heap['heapUsed']],
      'instances': {
        for (final name in {...firstCounts.keys, ...lastCounts.keys})
          name: [firstCounts[name] ?? 0, lastCounts[name] ?? 0],
      },
    };
  }

  Map<String, Object?> toJson() => {
    'scenario': scenario,
    'parameters': parameters,
    'machine': machine(),
    'startedAt': startedAt.toIso8601String(),
    'tookSeconds': took.inMilliseconds / 1000,
    'verdicts': [for (final verdict in verdicts) verdict.toJson()],
    'devices': {
      for (final device in deviceSamples.keys)
        device: {
          'summary': deviceSummary(device),
          'result': deviceResults[device],
          'samples': deviceSamples[device],
        },
      for (final device in deviceResults.keys)
        if (!deviceSamples.containsKey(device))
          device: {'result': deviceResults[device]},
    },
    'backend': {
      'rss': SeriesSummary.of(backendRss, warmUp: warmUp).toJson(),
      'samples': [
        for (final (t, rss) in backendRss) [t, rss],
      ],
    },
    'load': {
      'summary': SeriesSummary.of(load).toJson(),
      'samples': [
        for (final (t, value) in load) [t, value],
      ],
    },
    'convergence': [for (final check in convergence) check.toJson()],
    'timeline': timeline,
    'extra': extra,
  };

  static Map<String, Object?> machine() => {
    'os': Platform.operatingSystem,
    'osVersion': Platform.operatingSystemVersion,
    'cpus': Platform.numberOfProcessors,
    'dart': Platform.version.split(' ').first,
    'host': Platform.localHostname,
  };

  // ---------------------------------------------------------------------------
  // Markdown
  // ---------------------------------------------------------------------------

  String markdown() {
    final out = StringBuffer()
      ..writeln('# Soak: $scenario')
      ..writeln()
      ..writeln(
        'Started ${startedAt.toIso8601String()}, took '
        '${(took.inMilliseconds / 60000).toStringAsFixed(1)} min on '
        '${Platform.operatingSystem} (${Platform.numberOfProcessors} cores), '
        'Dart ${Platform.version.split(' ').first}.',
      )
      ..writeln()
      ..writeln(
        'Parameters: ${parameters.entries.map((e) => '`${e.key}=${e.value}`').join(', ')}',
      )
      ..writeln();
    if (load.isNotEmpty) {
      final values = [for (final (_, value) in load) value]..sort();
      out
        ..writeln(
          'Load average (1 min) during the run: min '
          '${values.first.toStringAsFixed(1)}, median '
          '${values[values.length ~/ 2].toStringAsFixed(1)}, max '
          '${values.last.toStringAsFixed(1)} on '
          '${Platform.numberOfProcessors} cores — what else ran on the '
          'machine is part of every time measured.',
        )
        ..writeln();
    }

    if (verdicts.isNotEmpty) {
      out
        ..writeln('## Verdicts')
        ..writeln()
        ..writeln('| Check | Result | Evidence |')
        ..writeln('|---|---|---|');
      for (final verdict in verdicts) {
        out.writeln(
          '| ${verdict.check} | ${verdict.passed ? 'PASS' : '**FAIL**'} | '
          '${_cell(verdict.evidence)} |',
        );
      }
      out.writeln();
    }

    if (deviceSamples.isNotEmpty) {
      out
        ..writeln('## Devices')
        ..writeln()
        ..writeln(
          '| Device | RSS first → last (max) | RSS / h | DB file | pages (free) '
          '| outbox max / end | timers alive first → last (max) | requests | '
          'bytes out / in | sync p50 / p95 / max | errors |',
        )
        ..writeln('|---|---|---|---|---|---|---|---|---|---|---|');
      for (final device in deviceSamples.keys) {
        final s = deviceSummary(device);
        final rss = s['rss']! as Map<String, Object?>;
        final outbox = s['outbox']! as Map<String, Object?>;
        final timers = s['timersAlive']! as Map<String, Object?>;
        final db = (s['db'] as Map<String, Object?>?) ?? const {};
        final wire = (s['wire'] as Map<String, Object?>?) ?? const {};
        final requests =
            (wire['requests'] as Map<String, Object?>?)?.values.fold<num>(
              0,
              (sum, n) => sum + (n! as num),
            ) ??
            0;
        final errors = (s['errors'] as Map<String, Object?>?) ?? const {};
        final errorCount = errors.values.fold<num>(
          0,
          (sum, n) => sum + (n! as num),
        );
        final latency = s['syncLatency']! as Map<String, Object?>;
        out.writeln(
          '| $device | ${megabytes(rss['first'] as num?)} → '
          '${megabytes(rss['last'] as num?)} (${megabytes(rss['max'] as num?)}) '
          '| ${_perHour(rss['slopePerHour'] as num?)} '
          '| ${megabytes(db['bytes'] as num?)} '
          '| ${db['pages'] ?? '—'} (${db['freePages'] ?? '—'}) '
          '| ${_n(outbox['max'])} / ${_n(outbox['last'])} '
          '| ${_n(timers['first'])} → ${_n(timers['last'])} (${_n(timers['max'])}) '
          '| $requests '
          '| ${megabytes(wire['bytesOut'] as num?)} / ${megabytes(wire['bytesIn'] as num?)} '
          '| ${_latencyCell(latency)} '
          '| $errorCount |',
        );
      }
      out.writeln();

      for (final device in deviceSamples.keys) {
        final s = deviceSummary(device);
        out
          ..writeln('### $device')
          ..writeln()
          ..writeln('- Writes: `${jsonEncode(s['writes'])}`')
          ..writeln('- Rows held: `${jsonEncode(s['rows'])}`')
          ..writeln('- Runs: `${jsonEncode(s['runs'])}`')
          ..writeln(
            '- Sync latency by trigger: ${_byTrigger(s['syncLatencyByTrigger'])}',
          )
          ..writeln(
            '- Requests: `${jsonEncode((s['wire'] as Map?)?['requests'])}`, '
            'answers `${jsonEncode((s['wire'] as Map?)?['statuses'])}`, '
            'failures `${jsonEncode((s['wire'] as Map?)?['failures'])}`',
          )
          ..writeln('- Request latency: ${_byTrigger(s['requestLatency'])}')
          ..writeln('- Errors: `${jsonEncode(s['errors'])}`')
          ..writeln('- Events: `${jsonEncode(s['events'])}`')
          ..writeln(
            '- Feed: `${jsonEncode(s['feed'])}`, renewals ${s['renewals']}',
          )
          ..writeln('- Timers: `${jsonEncode(s['timers'])}`');
        final heap = s['heap']! as Map<String, Object?>;
        if (heap.isNotEmpty) {
          final instances = heap['instances']! as Map<String, Object?>;
          final used = heap['heapUsed']! as List<Object?>;
          out.writeln(
            '- Heap census (${heap['censuses']} censuses, '
            '${_n(heap['fromSeconds'])} s → ${_n(heap['toSeconds'])} s): heap '
            '${megabytes(used.first as num?)} → ${megabytes(used.last as num?)}; '
            '${[for (final MapEntry(:key, :value) in instances.entries)
              if ((value! as List).any((n) => n != 0)) '$key ${(value as List).join(' → ')}'].join(', ')}',
          );
        }
        if (s['lastError'] != null) {
          out.writeln('- Last error: `${_cell('${s['lastError']}')}`');
        }
        out.writeln();
      }
    }

    if (backendRss.isNotEmpty) {
      final rss = SeriesSummary.of(backendRss, warmUp: warmUp);
      out
        ..writeln('## Backend')
        ..writeln()
        ..writeln(
          'Server RSS ${megabytes(rss.first)} → ${megabytes(rss.last)} (max '
          '${megabytes(rss.max)}; first-quarter median '
          '${megabytes(rss.firstQuarterMedian)}, last-quarter '
          '${megabytes(rss.lastQuarterMedian)}; ${_perHour(rss.slopePerHour)}).',
        )
        ..writeln();
    }

    if (convergence.isNotEmpty) {
      out
        ..writeln('## Convergence')
        ..writeln()
        ..writeln('| At | Kind | Server live (deleted) | Devices | Converged |')
        ..writeln('|---|---|---|---|---|');
      for (final check in convergence) {
        for (final kind in check.kinds) {
          out.writeln(
            '| ${(check.atSeconds / 60).toStringAsFixed(1)} min | ${kind.kind} '
            '| ${kind.server.live} (${kind.server.deleted}) '
            '| ${[for (final MapEntry(:key, :value) in kind.devices.entries) '$key ${value.live}${value.hash == kind.server.hash ? '' : ' ≠'}'].join(', ')} '
            '| ${kind.converged ? 'yes' : '**no**'} |',
          );
        }
      }
      out.writeln();
      for (final check in convergence) {
        for (final kind in check.kinds) {
          for (final difference in kind.differences) {
            if (difference.none) continue;
            out.writeln(
              '- ${(check.atSeconds / 60).toStringAsFixed(1)} min, '
              '${kind.kind}, ${difference.device}: missing '
              '${difference.missing.length} ${difference.missing.take(5).toList()}, '
              'extra ${difference.extra.length} ${difference.extra.take(5).toList()}, '
              'different ${difference.different.length} '
              '${difference.different.take(5).toList()}',
            );
          }
        }
        if (check.samples.isNotEmpty) {
          out.writeln('- Samples: `${_cell(jsonEncode(check.samples))}`');
        }
      }
      out.writeln();
    }

    if (deviceResults.isNotEmpty) {
      out
        ..writeln('## Results')
        ..writeln();
      for (final MapEntry(key: device, value: result)
          in deviceResults.entries) {
        out
          ..writeln('### $device')
          ..writeln()
          ..writeln('```json')
          ..writeln(const JsonEncoder.withIndent('  ').convert(result))
          ..writeln('```')
          ..writeln();
      }
    }

    if (extra.isNotEmpty) {
      out
        ..writeln('## Other measurements')
        ..writeln()
        ..writeln('```json')
        ..writeln(const JsonEncoder.withIndent('  ').convert(extra))
        ..writeln('```')
        ..writeln();
    }

    if (timeline.isNotEmpty) {
      out
        ..writeln('## Timeline')
        ..writeln();
      for (final entry in timeline) {
        out.writeln(
          '- ${((entry['t']! as num) / 60).toStringAsFixed(2)} min: '
          '${entry['what']}',
        );
      }
      out.writeln();
    }
    return out.toString();
  }

  static String _n(Object? value) => switch (value) {
    null => '—',
    final double d =>
      d == d.roundToDouble() ? '${d.round()}' : d.toStringAsFixed(1),
    _ => '$value',
  };

  static String _perHour(num? bytesPerHour) => bytesPerHour == null
      ? '—'
      : '${bytesPerHour >= 0 ? '+' : ''}'
            '${(bytesPerHour / (1024 * 1024)).toStringAsFixed(1)} MB/h';

  static String _latencyCell(Map<String, Object?> latency) =>
      latency['count'] == 0
      ? '—'
      : '${latency['p50']} / ${latency['p95']} / ${latency['max']} ms '
            '(${latency['count']})';

  static String _byTrigger(Object? byTrigger) {
    if (byTrigger is! Map || byTrigger.isEmpty) return '—';
    return [
      for (final MapEntry(:key, :value) in byTrigger.entries)
        '$key ${_latencyCell(value as Map<String, Object?>)}',
    ].join('; ');
  }

  static String _cell(String text) =>
      text.replaceAll('|', r'\|').replaceAll('\n', ' ');

  /// Writes `report.json` and `summary.md` into [directory].
  Future<void> write(String directory) async {
    await Directory(directory).create(recursive: true);
    await File('$directory/report.json')
        .writeAsString(const JsonEncoder.withIndent(' ').convert(toJson()));
    await File('$directory/summary.md').writeAsString(markdown());
  }
}
