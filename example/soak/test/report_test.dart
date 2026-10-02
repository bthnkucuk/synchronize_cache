import 'dart:convert';
import 'dart:io';

import 'package:soak/src/orchestrator/convergence.dart';
import 'package:soak/src/orchestrator/report.dart';
import 'package:test/test.dart';

/// A device's sample at [t] seconds, as a device sends it.
Map<String, Object?> sample(double t, {required int rss, int timers = 4}) => {
  'type': 'sample',
  'name': 'D1',
  't': t,
  'rss': rss,
  'db': {'bytes': 4096, 'pages': 1, 'freePages': 0},
  'outbox': 0,
  'rows': {'todos': 3},
  'timers': {'alive': timers},
  'wire': {
    'requests': {'GET todos': 2, 'PUT todos': 1},
    'statuses': {'200': 3},
    'failures': <String, Object?>{},
    'bytesOut': 100,
    'bytesIn': 200,
  },
  'requestLatencies': {
    'GET todos': [3, 5],
  },
  'runLatencies': {
    'auto': [10, 30],
    'wake': [20],
  },
  'runs': {'started': 3, 'completed': 3, 'failed': 0},
  'events': {'SyncCompleted': 3},
  'errors': <String, Object?>{},
  'writes': {'created': 3},
  'heap': t == 0 || t == 100
      ? {
          'heapUsed': 1000,
          'instances': {'_Timer': t == 0 ? 10 : 11},
        }
      : null,
};

void main() {
  SoakReport report() {
    final report =
        SoakReport(
            scenario: 'soak',
            parameters: const {'devices': '1'},
            startedAt: DateTime.utc(2026, 10, 2),
          )
          ..took = const Duration(seconds: 100)
          ..deviceSamples['D1'] = [
            for (var t = 0; t <= 100; t += 10)
              sample(t.toDouble(), rss: 100 * 1048576 + t * 1048576),
          ]
          ..backendRss.addAll([(0, 1e8), (100, 1.1e8)])
          ..convergence.add(
            Convergence.compare(
              atSeconds: 100,
              server: {
                'todos': Holding.fromCanonical({'a': '1'}),
              },
              devices: {
                'D1': {
                  'todos': Holding.fromCanonical({'a': '1'}),
                },
              },
            ),
          )
          ..verdicts.add(
            const Verdict(check: 'converged', passed: true, evidence: 'yes'),
          )
          ..note(50, 'a fault window');
    return report;
  }

  test('a device\'s summary: memory, latencies, the heap census', () {
    final summary = report().deviceSummary('D1');
    final rss = summary['rss']! as Map<String, Object?>;
    expect(rss['first'], 100 * 1048576);
    expect(rss['last'], 200 * 1048576);
    // A megabyte a second: 3600 MB an hour.
    expect(rss['slopePerHour'] as double, closeTo(3600 * 1048576, 1));
    final latency = summary['syncLatency']! as Map<String, Object?>;
    expect(latency['count'], 33);
    expect(latency['max'], 30);
    final byTrigger = summary['syncLatencyByTrigger']! as Map<String, Object?>;
    expect(byTrigger.keys, containsAll(['auto', 'wake']));
    final heap = summary['heap']! as Map<String, Object?>;
    expect((heap['instances']! as Map)['_Timer'], [10, 11]);
  });

  test('the JSON and the Markdown are written, and say the same', () async {
    final directory = await Directory.systemTemp.createTemp('soak_report');
    addTearDown(() => directory.delete(recursive: true));
    await report().write(directory.path);
    final json = jsonDecode(
      File('${directory.path}/report.json').readAsStringSync(),
    ) as Map<String, Object?>;
    expect(json['scenario'], 'soak');
    expect(
      (json['convergence']! as List).single,
      containsPair('converged', true),
    );
    expect((json['verdicts']! as List).single, containsPair('passed', true));
    final markdown = File('${directory.path}/summary.md').readAsStringSync();
    expect(markdown, contains('| converged | PASS | yes |'));
    expect(markdown, contains('| D1 | 100.0 MB → 200.0 MB'));
    expect(markdown, contains('| 1.7 min | todos | 1 (0) | D1 1 | yes |'));
    expect(markdown, contains('a fault window'));
    expect(markdown, contains('Heap census'));
  });
}
