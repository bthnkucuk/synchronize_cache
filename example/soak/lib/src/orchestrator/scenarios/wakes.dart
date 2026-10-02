import 'dart:async';

import 'package:soak/src/device/kinds.dart';
import 'package:soak/src/orchestrator/report.dart';
import 'package:soak/src/orchestrator/run_context.dart';
import 'package:soak/src/orchestrator/scenarios/soak.dart';

/// `wakes`: D1 writes at the run's rate with `pushOnEnqueue` and no feed;
/// D2 writes nothing, syncs by itself never, and listens to the feed. How
/// many wakes D2 hears, how many runs they make, and how far behind it is
/// when D1 stops.
Future<void> runWakes(RunContext run) async {
  final options = run.options;
  await run.open();
  final writer = run.deviceConfig(
    0,
    mission: 'soak',
    feed: 'none',
    noAutoSync: true,
    noEdits: true,
    pushOnEnqueue: true,
  );
  final listener = run.deviceConfig(
    1,
    mission: 'soak',
    feed: options.feed == 'none' ? 'ws' : options.feed,
    noAutoSync: true,
    noEdits: true,
    writesPerSecond: 0,
  );
  // The listener first: the writer starts writing as soon as it is up, and
  // a wake sent before the listener is connected is not sent again.
  final [d2, d1] = await run.launch([listener, writer]);
  final links = [d1, d2];
  await Future.wait([for (final link in links) link.next('started')]);
  final started = run.seconds;
  run.report.note(started, 'D1 writes at ${options.writesPerSecond}/s');
  await Future<void>.delayed(options.minutes);
  await d1.next('paused', command: {'type': 'pause'});
  final stopped = run.seconds;
  run.report.note(stopped, 'D1 stopped writing');
  await d1.next('drained', command: {'type': 'drain'});
  final drained = run.seconds;

  // How long D2 needs to hold every row: the server's count against D2's,
  // read from its samples (every second in this scenario).
  final server = await run.api.canonical(const TodoKind());
  final total = server.live.length;
  double? caughtUp;
  final deadline = run.seconds + 120;
  while (run.seconds < deadline) {
    final rows = d2.samples.isEmpty
        ? null
        : (d2.samples.last['rows'] as Map?)?['todos'] as int?;
    if (rows == total) {
      caughtUp = run.seconds;
      break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  run.report.note(
    run.seconds,
    caughtUp == null
        ? 'D2 did not catch up within 120 s of D1 draining'
        : 'D2 holds all $total rows '
              '${(caughtUp - stopped).toStringAsFixed(1)} s after D1 stopped '
              '(${(caughtUp - drained).toStringAsFixed(1)} s after its last '
              'push)',
  );
  run.collect();
  final summary = run.report.deviceSummary(d2.name);
  final feed = (summary['feed'] as Map<String, Object?>?) ?? const {};
  final runs =
      (summary['syncLatencyByTrigger'] as Map<String, Object?>?) ?? const {};
  final wakeRuns = (runs['wake'] as Map<String, Object?>?)?['count'];
  run.report.extra['wakes'] = {
    'written': total,
    'wakesHeard': feed['wakes'],
    'wakeRuns': wakeRuns,
    'wakeRunLatency': runs['wake'],
    'requests': (summary['wire'] as Map?)?['requests'],
    'catchUpSecondsAfterStop': caughtUp == null ? null : caughtUp - stopped,
    'catchUpSecondsAfterLastPush': caughtUp == null ? null : caughtUp - drained,
  };
  run.report.verdicts.add(
    Verdict(
      check: 'wakes: the listener keeps up',
      passed: caughtUp != null && caughtUp - drained < 5,
      evidence:
          '$total rows written in ${(stopped - started).toStringAsFixed(0)} s; '
          'D2 heard ${feed['wakes']} wakes and ran $wakeRuns wake syncs '
          '(${runs['wake']}); requests ${(summary['wire'] as Map?)?['requests']}; '
          'caught up ${caughtUp == null ? 'never' : '${(caughtUp - drained).toStringAsFixed(1)} s after D1\'s last push'}',
    ),
  );
  await run.check(links, resume: false);
  await run.close(judge: (report) => judgeSoak(report, links));
}

/// `storm`: the run's devices write and sync while the backend restarts
/// every [SoakOptions.restartEvery] for the run's minutes. A restart loses
/// every row and every token: with `--reseed` (the default) the devices
/// drain before each restart and the server's rows are written back after
/// it, so that what is measured is the reconnects; with `--no-reseed` what
/// a device with a cursor does about the loss.
Future<void> runStorm(RunContext run) async {
  final options = run.options;
  await run.open();
  final links = await run.launch([
    for (var i = 0; i < options.devices; i++)
      run.deviceConfig(i, mission: 'soak'),
  ]);
  await Future.wait([for (final link in links) link.next('started')]);
  final backend = run.backend;
  if (backend == null) {
    throw StateError('storm restarts the backend: run it with --backend auto');
  }
  final end = run.seconds + options.minutes.inMilliseconds / 1000;
  final restarts = <Map<String, Object?>>[];
  while (run.seconds + options.restartEvery.inSeconds < end) {
    await Future<void>.delayed(options.restartEvery);
    Map<String, List<Map<String, dynamic>>>? snapshot;
    if (options.reseed) {
      await Future.wait([
        for (final link in links)
          link.next('paused', command: {'type': 'pause'}),
      ]);
      await Future.wait([
        for (final link in links)
          link.next('drained', command: {'type': 'drain'}),
      ]);
      snapshot = {
        for (final kind in links.first.config.kinds)
          kind: await run.api.readAll(kind),
      };
    }
    final at = run.seconds;
    final took = await backend.restart();
    await run.api.login();
    var reseeded = 0;
    if (snapshot != null) {
      for (final MapEntry(key: kind, value: rows) in snapshot.entries) {
        final live = [
          for (final row in rows)
            if (row['deleted_at'] == null) row,
        ];
        reseeded += await run.api.put(kind, live);
      }
      await Future.wait([
        for (final link in links)
          link.next('resumed', command: {'type': 'resume'}),
      ]);
    }
    final restart = {
      'at': at,
      'downMs': took.inMilliseconds,
      'reseeded': reseeded,
    };
    restarts.add(restart);
    run.report.note(
      run.seconds,
      'backend restarted in ${took.inMilliseconds} ms'
      '${snapshot == null ? '' : ', $reseeded rows written back'}',
    );
    run.log('  restart ${restarts.length}: ${took.inMilliseconds} ms');
  }
  run.report.extra['restarts'] = restarts;
  // How long after the last restart every feed is connected again: the
  // listener's retry delay grows to its maximum (30 s here, as in the demo)
  // and comes back to its start only once a connection has held that long,
  // which in a storm none does.
  final lastRestart = restarts.isEmpty
      ? run.seconds
      : restarts.last['at']! as double;
  double? feedsBack;
  while (run.seconds - lastRestart < 120) {
    for (final link in links) {
      link.send({'type': 'sample'});
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    final connected = links.every(
      (link) =>
          link.samples.isNotEmpty &&
          (link.samples.last['feed'] as Map?)?['state'] == 'connected',
    );
    if (connected) {
      feedsBack = run.seconds - lastRestart;
      break;
    }
  }
  run.report.extra['feedsBackSecondsAfterLastRestart'] = feedsBack;
  run.report.note(
    run.seconds,
    feedsBack == null
        ? 'a feed was still not connected 120 s after the last restart'
        : 'every feed connected ${feedsBack.toStringAsFixed(1)} s after the '
              'last restart began',
  );
  if (!options.reseed) {
    // What the devices hold that the server forgot, before anything is
    // done about it — then a full resync that clears the tables.
    await run.check(links, resume: false);
    final resynced = await Future.wait([
      for (final link in links)
        link.next(
          'resynced',
          command: {'type': 'fullResync', 'clearData': true},
        ),
    ]);
    run.report.note(run.seconds, 'full resyncs (clearData): $resynced');
  }
  await run.check(links, resume: false);
  run.collect();
  // Whether each feed is connected again is said by the last sample before
  // the devices stop (a stopping device closes its feed).
  final feeds = {
    for (final link in links) link.name: run.report.deviceSummary(link.name),
  };
  await run.close(
    judge: (report) {
      judgeSoak(report, links);
      for (final MapEntry(key: name, value: summary) in feeds.entries) {
        report.verdicts.add(
          Verdict(
            check: '$name feed back after the storm',
            passed:
                feedsBack != null &&
                (summary['feed'] as Map?)?['state'] == 'connected',
            evidence:
                'connected ${feedsBack?.toStringAsFixed(1) ?? 'never'} s after '
                'the last restart began; feed ${summary['feed']}, renewals '
                '${summary['renewals']}, errors ${summary['errors']}',
          ),
        );
      }
    },
  );
}
