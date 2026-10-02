import 'dart:async';

import 'package:soak/src/orchestrator/fleet.dart';
import 'package:soak/src/orchestrator/report.dart';
import 'package:soak/src/orchestrator/run_context.dart';
import 'package:soak/src/orchestrator/scenarios/scale.dart' show seed;
import 'package:soak/src/stats.dart';

/// `soak`: [RunContext.options] devices writing, editing and syncing for
/// the run's minutes — the live feed on, the automatic sync, fault windows
/// and convergence checks when asked, a convergence check at the end.
Future<void> runSoak(RunContext run) async {
  final options = run.options;
  await run.open();
  // `--rows`: a server with data already, which each device's first sync
  // pulls before it starts writing.
  if (options.rowsGiven) await seed(run, options.kinds, options.rows);
  final links = await run.launch([
    for (var i = 0; i < options.devices; i++)
      run.deviceConfig(i, mission: 'soak'),
  ]);
  await Future.wait([
    for (final link in links)
      link.next('started', timeout: const Duration(minutes: 10)),
  ]);
  run.report.note(run.seconds, 'every device started writing');
  run.log('Running for ${options.minutes.inSeconds} s …');

  final start = run.seconds;
  final end = start + options.minutes.inMilliseconds / 1000;
  final checkEvery = options.checkEvery;
  var nextCheck = checkEvery == null
      ? double.infinity
      : start + checkEvery.inMilliseconds / 1000;
  final faults = options.faults;
  var nextFault = faults == null
      ? double.infinity
      : start + faults.$1.inMilliseconds / 1000;
  final windows = <Future<void>>[];
  var lastProgress = start;

  while (run.seconds < end) {
    await Future<void>.delayed(const Duration(seconds: 1));
    final now = run.seconds;
    if (faults != null && now >= nextFault && now < end - 60) {
      windows.add(faultWindow(run, faults.$2));
      nextFault += faults.$1.inMilliseconds / 1000;
    }
    if (now >= nextCheck && now < end - 60) {
      // Not inside a fault window: a device cannot drain while the server
      // fails its writes, and a check that cannot drain says nothing about
      // convergence.
      await Future.wait(windows);
      await run.check(links, resume: true);
      nextCheck += checkEvery!.inMilliseconds / 1000;
    }
    if (now - lastProgress >= 300) {
      lastProgress = now;
      run.log(_progress(run, links));
    }
  }
  await Future.wait(windows);
  await run.check(links, resume: false);
  await run.close(judge: (report) => judgeSoak(report, links));
}

/// A line of progress: the minute, and per device its memory and outbox.
String _progress(RunContext run, List<DeviceLink> links) {
  final parts = [
    for (final link in links)
      if (link.samples.isNotEmpty)
        '${link.name} ${megabytes(link.samples.last['rss'] as num?)} '
            'outbox ${link.samples.last['outbox']}',
  ];
  return '  ${(run.seconds / 60).toStringAsFixed(1)} min: ${parts.join(', ')}';
}

/// One fault window of [length]: the run's user's requests are slowed
/// (`/simulate/delay`, 2 s for the next 5 requests) and its writes fail
/// (`/simulate/fail_writes`, 503 for the next 5), armed again every 5 s,
/// and disarmed at the end.
Future<void> faultWindow(RunContext run, Duration length) async {
  final started = run.seconds;
  run.report.note(
    started,
    'fault window: delay + fail_writes for '
    '${length.inSeconds} s',
  );
  run.log('  fault window at ${(started / 60).toStringAsFixed(1)} min');
  final until = started + length.inMilliseconds / 1000;
  var armed = 0;
  try {
    while (run.seconds < until) {
      await run.api.simulate('delay', {'milliseconds': 2000, 'requests': 5});
      await run.api.simulate('fail_writes', {'status': 503, 'requests': 5});
      armed++;
      await Future<void>.delayed(const Duration(seconds: 5));
    }
  } on Object catch (error) {
    run.report.note(run.seconds, 'fault window failed: $error');
  } finally {
    try {
      await run.api.simulate('delay', {'milliseconds': 0, 'requests': 0});
      await run.api.simulate('fail_writes', {'status': 503, 'requests': 0});
    } on Object catch (error) {
      run.report.note(run.seconds, 'disarming failed: $error');
    }
  }
  run.report.note(run.seconds, 'fault window over (armed $armed times)');
}

/// The verdicts of a soak: convergence, memory, timers, the heap census,
/// errors nobody caught.
void judgeSoak(SoakReport report, List<DeviceLink> links) {
  for (final check in report.convergence) {
    report.verdicts.add(
      Verdict(
        check: 'converged at ${(check.atSeconds / 60).toStringAsFixed(1)} min',
        passed: check.converged,
        evidence: [
          for (final kind in check.kinds)
            '${kind.kind}: server ${kind.server.live} live '
                '(${kind.server.deleted} deleted); '
                '${[for (final MapEntry(:key, :value) in kind.devices.entries) '$key ${value.live}${value.hash == kind.server.hash ? ' =' : ' ≠'}'].join(', ')}',
        ].join(' · '),
      ),
    );
  }
  for (final link in links) {
    final summary = report.deviceSummary(link.name);
    final rss = summary['rss']! as Map<String, Object?>;
    final from = rss['firstQuarterMedian'] as num?;
    final to = rss['lastQuarterMedian'] as num?;
    if (from != null && to != null) {
      final allowed = (from * 0.10).clamp(16 * 1048576, double.infinity);
      report.verdicts.add(
        Verdict(
          check: '${link.name} memory flat',
          passed: to - from <= allowed,
          evidence:
              'RSS first-quarter median ${megabytes(from)}, last-quarter '
              '${megabytes(to)} (allowed +${megabytes(allowed)}); max '
              '${megabytes(rss['max'] as num?)}, slope '
              '${((rss['slopePerHour'] as num? ?? 0) / 1048576).toStringAsFixed(1)} MB/h',
        ),
      );
    }
    final timers = summary['timersAlive']! as Map<String, Object?>;
    final timersFrom = timers['firstQuarterMedian'] as num?;
    final timersTo = timers['lastQuarterMedian'] as num?;
    if (timersFrom != null && timersTo != null) {
      report.verdicts.add(
        Verdict(
          check: '${link.name} timers flat',
          passed: timersTo <= timersFrom + 5,
          evidence:
              'timers alive: first-quarter median $timersFrom, last-quarter '
              '$timersTo, max ${timers['max']}',
        ),
      );
    }
    final heap = summary['heap']! as Map<String, Object?>;
    if (heap['instances'] case final Map<String, Object?> instances) {
      final grown = <String>[];
      for (final MapEntry(:key, :value) in instances.entries) {
        final pair = value! as List<Object?>;
        final first = pair.first! as num;
        final last = pair.last! as num;
        final allowed = (first * 0.2).clamp(10, double.infinity);
        if (last - first > allowed) grown.add('$key $first → $last');
      }
      report.verdicts.add(
        Verdict(
          check: '${link.name} heap census flat',
          passed: grown.isEmpty,
          evidence: grown.isEmpty
              ? 'no watched class grew by more than 20 % (or 10) between '
                    '${heap['fromSeconds']} s and ${heap['toSeconds']} s'
              : 'grew: ${grown.join(', ')}',
        ),
      );
    }
    final errors = (summary['errors'] as Map<String, Object?>?) ?? const {};
    final uncaught = {
      for (final MapEntry(:key, :value) in errors.entries)
        if (key.startsWith('uncaught:')) key: value,
    };
    report.verdicts.add(
      Verdict(
        check: '${link.name} no uncaught error',
        passed: uncaught.isEmpty,
        evidence: uncaught.isEmpty ? 'none' : '$uncaught',
      ),
    );
  }
}
